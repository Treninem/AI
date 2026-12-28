from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import queue
import sys
import threading
import time
from difflib import SequenceMatcher
from pathlib import Path

import numpy as np
import sounddevice as sd
import soundfile as sf
import torch
from fastapi import FastAPI, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.responses import Response
from pydantic import BaseModel, Field
from silero_vad import VADIterator, load_silero_vad
from transformers import pipeline
from vosk import KaldiRecognizer, Model

from emotion_parser import detect_emotion
from personality import AuroraPersonality
from processor import AuroraVoiceProcessor, amplitude_envelope, prepare_for_speech
from tts_engine import EngineRouter
from voice_resource_policy import VoiceResourceLimits

ROOT = Path(sys.executable).resolve().parent if getattr(sys, "frozen", False) else Path(__file__).resolve().parents[1]
CONFIG_DIR = ROOT / "config"
USER_DIR = Path(os.getenv("AURORAFOX_USER_DIR", str(ROOT))).resolve()
CACHE_DIR = USER_DIR / "voice_cache"
LOG_DIR = USER_DIR / "logs"
CACHE_DIR.mkdir(parents=True, exist_ok=True)
LOG_DIR.mkdir(parents=True, exist_ok=True)

CONFIG = json.loads((CONFIG_DIR / "voice_config.json").read_text(encoding="utf-8-sig"))
# Current bundled configuration calls the assistant by its role, not by the
# retired product nickname. Never interpolate unchecked input into a grammar.
WAKE_PHRASES = ("эй помощник",)
VOICE_LIMITS = VoiceResourceLimits.from_environment(CONFIG)
EMOTIONS = json.loads((CONFIG_DIR / "emotions.json").read_text(encoding="utf-8"))
PERSONALITY = AuroraPersonality(CONFIG_DIR / "personality.json")

logging.basicConfig(
    filename=LOG_DIR / "aurora_voice.log",
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
    encoding="utf-8",
)
log = logging.getLogger("aurora_voice")

HOST = os.getenv("AURORAFOX_VOICE_HOST", "127.0.0.1")
PORT = int(os.getenv("AURORAFOX_VOICE_PORT", "8765"))
DEVICE = "cuda" if torch.cuda.is_available() else "cpu"

app = FastAPI(title="AuroraFox Voice", version="1.1.0")
processor_config = dict(CONFIG.get("processor", {}))
processor_config["stft_n_fft"] = VOICE_LIMITS.stft_n_fft
processor_config["stft_hop_length"] = VOICE_LIMITS.stft_hop_length
CONFIG["processor"] = processor_config  # Cache identity follows the effective DSP profile.
processor = AuroraVoiceProcessor(processor_config)
router = EngineRouter(CONFIG, DEVICE)
_stt_pipe = None


class SayRequest(BaseModel):
    text: str = Field(min_length=1, max_length=VOICE_LIMITS.tts_input_chars or None)
    emotion: str = "auto"
    intensity: float = Field(default=0.5, ge=0.0, le=1.0)
    speed: float | None = None
    pitch: float | None = None
    mechanical_amount: float | None = None
    user_speed: float | None = Field(default=None, ge=0.82, le=1.20)
    user_mechanical: float | None = Field(default=None, ge=0.0, le=0.1)
    backend: str = "auto"
    read_code: bool = False


class PathRequest(BaseModel):
    path: str = Field(min_length=1, max_length=VOICE_LIMITS.path_chars or None)


class ModeRequest(BaseModel):
    mode: str
    device: int | None = None
    sensitivity: float = Field(default=0.5, ge=0.0, le=1.0)
    noise_suppression: bool = True


class TTSStateRequest(BaseModel):
    playing: bool
    text: str = ""


class EventHub:
    def __init__(self):
        self.clients: set[WebSocket] = set()
        self.loop: asyncio.AbstractEventLoop | None = None

    async def add(self, ws: WebSocket):
        await ws.accept()
        self.clients.add(ws)
        self.loop = asyncio.get_running_loop()

    def emit(self, event: str, **data):
        payload = {"event": event, "time": time.time(), **data}
        if not self.loop or not self.clients:
            return
        asyncio.run_coroutine_threadsafe(self._broadcast(payload), self.loop)

    async def _broadcast(self, payload: dict):
        dead = []
        for ws in list(self.clients):
            try:
                await ws.send_json(payload)
            except Exception:
                dead.append(ws)
        for ws in dead:
            self.clients.discard(ws)


hub = EventHub()


def get_stt():
    global _stt_pipe
    if _stt_pipe is None:
        model = CONFIG.get("stt", {}).get("model", "openai/whisper-small")
        dtype = torch.float16 if DEVICE == "cuda" else torch.float32
        log.info("loading STT model=%s device=%s", model, DEVICE)
        _stt_pipe = pipeline(
            "automatic-speech-recognition",
            model=model,
            torch_dtype=dtype,
            device=0 if DEVICE == "cuda" else -1,
        )
    return _stt_pipe


def transcribe_array(audio: np.ndarray, sr: int = 16000) -> str:
    result = get_stt()(
        {"array": audio.astype(np.float32), "sampling_rate": sr},
        generate_kwargs={"language": "ru", "task": "transcribe"},
    )
    return str(result.get("text", "")).strip()


def transcribe_path(path: str) -> str:
    p = Path(path).expanduser().resolve()
    if not p.is_file():
        raise HTTPException(404, "Audio file not found")
    audio, sr = sf.read(p, dtype="float32", always_2d=False)
    if np.ndim(audio) > 1:
        audio = np.mean(audio, axis=1)
    if sr != 16000:
        idx = np.linspace(0, len(audio) - 1, max(1, int(len(audio) * 16000 / sr)))
        audio = np.interp(idx, np.arange(len(audio)), audio).astype(np.float32)
    return transcribe_array(audio, 16000)


def cache_key(req: SayRequest, clean: str, engine: str) -> str:
    payload = json.dumps(
        {
            "text": clean,
            "engine": engine,
            "emotion": req.emotion,
            "intensity": req.intensity,
            "speed": req.speed,
            "pitch": req.pitch,
            "mechanical": req.mechanical_amount,
            **({"user_controls": [getattr(req, "user_speed", None), getattr(req, "user_mechanical", None), 1]}
               if getattr(req, "user_speed", None) is not None or getattr(req, "user_mechanical", None) is not None else {}),
            "voice_defaults": {
                "speed": CONFIG.get("speed", 1.0),
                "pitch": CONFIG.get("pitch", 1.0),
                "mechanical_amount": CONFIG.get("mechanical_amount", 0.035),
                "emotionality": CONFIG.get("emotionality", 0.78),
            },
            "emotions": EMOTIONS,
            "processor": CONFIG.get("processor", {}),
        },
        ensure_ascii=False,
        sort_keys=True,
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def trim_cache():
    limit = VOICE_LIMITS.cache_bytes
    if limit == 0:
        return
    files = sorted(CACHE_DIR.glob("*.wav"), key=lambda p: p.stat().st_mtime)
    total = sum(p.stat().st_size for p in files)
    while files and total > limit:
        p = files.pop(0)
        total -= p.stat().st_size
        p.unlink(missing_ok=True)
        p.with_suffix(".json").unlink(missing_ok=True)


def synthesize(req: SayRequest) -> dict:
    clean = prepare_for_speech(req.text, req.read_code)
    if not clean:
        raise HTTPException(400, "Nothing suitable for speech")
    emo = detect_emotion(req.text) if req.emotion == "auto" else {"emotion": req.emotion, "intensity": req.intensity}
    emotion = emo["emotion"] if emo["emotion"] in EMOTIONS else "neutral"
    intensity = float(req.intensity if req.emotion != "auto" else emo["intensity"])
    profile = EMOTIONS.get(emotion, EMOTIONS["neutral"])
    emotionality = float(CONFIG.get("emotionality", 0.78))
    power = float(np.clip(intensity * emotionality, 0.0, 1.0))

    base_speed = float(CONFIG.get("speed", 1.0))
    profile_speed = float(profile.get("speed", 1.0))
    speed = float(
        req.speed
        if req.speed is not None
        else base_speed * (1.0 + (profile_speed - 1.0) * power)
    )

    base_pitch = float(CONFIG.get("pitch", 1.0))
    profile_pitch = float(profile.get("pitch", 1.0))
    pitch = float(
        req.pitch
        if req.pitch is not None
        else base_pitch * (1.0 + (profile_pitch - 1.0) * power) - 1.0
    )

    base_mech = float(CONFIG.get("mechanical_amount", 0.035))
    profile_mech = float(profile.get("mechanical", base_mech))
    mech = float(
        req.mechanical_amount
        if req.mechanical_amount is not None
        else base_mech + (profile_mech - base_mech) * power
    )
    selected = router.choose(req.backend).name
    key = cache_key(req, clean, selected)
    wav_path = CACHE_DIR / f"{key}.wav"
    meta_path = CACHE_DIR / f"{key}.json"
    if wav_path.is_file() and meta_path.is_file():
        os.utime(wav_path, None)
        return json.loads(meta_path.read_text(encoding="utf-8")) | {"cached": True}
    try:
        user_speed = getattr(req, "user_speed", None)
        user_mechanical = getattr(req, "user_mechanical", None)
        engine_speed = speed if user_speed is None else float(user_speed)
        audio, sr, engine, fallback = router.synthesize(clean, emotion, intensity, engine_speed, req.backend)
        # Native XTTS implements its numeric speed. Silero does not. Only an
        # explicit non-default user speed requests pitch-preserving stretching;
        # do not re-enable the historical automatic prosody DSP.
        dsp_authority = bool(CONFIG.get("processor", {}).get("prosody_dsp", False))
        if user_speed is not None and engine == "silero" and not dsp_authority and abs(user_speed - 1.0) > 0.008:
            audio = processor.apply_user_speed(audio, sr, float(user_speed))
        processor_speed = engine_speed if user_speed is not None and dsp_authority else speed
        if user_mechanical is None:
            audio = processor.process(audio, sr, emotion, intensity, mech, pitch, processor_speed)
        else:
            audio = processor.process(audio, sr, emotion, intensity, mech, pitch, processor_speed,
                                      user_mechanical=float(user_mechanical))
        sf.write(wav_path, audio, sr, subtype="PCM_16")
        meta = {
            "ok": True,
            "path": str(wav_path),
            "emotion": emotion,
            "intensity": intensity,
            "engine": engine,
            "fallback_error": fallback,
            "sample_rate": sr,
            "duration": float(len(audio) / sr),
            "amplitude": amplitude_envelope(audio),
            "cached": False,
            "spoken_text": clean,
        }
        meta_path.write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
        trim_cache()
        if fallback:
            log.warning("TTS fallback: %s", fallback)
        return meta
    except Exception as exc:
        log.exception("TTS generation failed")
        raise HTTPException(500, f"TTS failed: {exc}") from exc


def _normalized_words(text: str) -> str:
    return " ".join("".join(ch.lower() if ch.isalnum() else " " for ch in (text or "")).split())


def _echo_similarity(recognized: str, spoken: str) -> float:
    a = _normalized_words(recognized)
    b = _normalized_words(spoken)
    if not a or not b:
        return 0.0
    if a in b or b in a:
        return min(1.0, min(len(a), len(b)) / max(4.0, float(max(len(a), len(b)))) + 0.35)
    return SequenceMatcher(None, a, b).ratio()


class MicMonitor:
    def __init__(self):
        self.mode = "off"
        self.device = None
        self.sensitivity = 0.5
        self.noise_suppression = True
        self.q: queue.Queue[np.ndarray] = queue.Queue(maxsize=VOICE_LIMITS.mic_queue_chunks)
        self.dropped_chunks = 0
        self.stream = None
        self.thread = None
        self.stop_event = threading.Event()
        self._control_lock = threading.Lock()
        self._state_lock = threading.Lock()
        self._cleanup_uncertain = False
        self._operation_epoch = 0
        # Pending control identity is assigned before any model/native work.
        self._control_session = None
        self.session_id = ""
        self.tts_playing = False
        self.last_tts_text = ""
        self.ignore_wake_until = 0.0
        self.conversation_until = 0.0
        self.noise_floor = 0.006
        self.vad_model = None
        self.vad = None
        self.vosk_model = None

    def start(self, mode: str, device=None, sensitivity: float = 0.5, noise_suppression: bool = True, session_id: str = ""):
        if not isinstance(session_id, str):
            return self._mode_error("Некорректный идентификатор сеанса микрофона")
        epoch = self._begin_control(cancel_if_busy=mode in {"off", "push_to_talk"}, session_id=session_id)
        if epoch is None:
            return self._mode_error("Микрофон занят другой операцией")
        try:
            ok = self._start_owned(mode, device, sensitivity, noise_suppression, epoch, session_id)
        except BaseException:
            self._finish_control(epoch, False)
            raise
        return self._finish_control(epoch, ok)

    def _finish_control(self, epoch, ok):
        # Release atomically with the final epoch observation; a later stop then
        # obtains the control lock and owns cleanup itself.
        with self._state_lock:
            if self._operation_epoch == epoch:
                self._control_session = None
                self._control_lock.release()
                return ok
        try:
            self._stop_owned()
            return False
        finally:
            with self._state_lock:
                self._control_session = None
                self._control_lock.release()

    def _start_owned(self, mode, device, sensitivity, noise_suppression, epoch, session_id):
        if mode not in {"off", "push_to_talk", "continuous", "wake_word"}:
            return self._mode_error("Неизвестный режим микрофона")
        sensitivity = float(np.clip(sensitivity, 0.0, 1.0))
        noise_suppression = bool(noise_suppression)
        with self._state_lock:
            if self._operation_epoch != epoch:
                return False
            # A session-tagged microphone cannot be replaced or stopped by
            # a different/legacy session while the native owner is unresolved.
            if self.session_id and self.session_id != session_id and (
                    self.thread is not None or self.stream is not None or self._cleanup_uncertain):
                return False
            if (mode in {"continuous", "wake_word"} and self.mode == mode
                    and self.session_id == session_id
                    and self.device == device and self.sensitivity == sensitivity
                    and self.noise_suppression == noise_suppression
                    and self.thread is not None and self.thread.is_alive()
                    and self.stream is not None and not self.stop_event.is_set()
                    and not self._cleanup_uncertain):
                return True
        if not self._stop_owned():
            return self._mode_error("Предыдущий сеанс микрофона ещё не завершён")
        self.device = device
        self.sensitivity = sensitivity
        self.noise_suppression = noise_suppression
        if mode in {"off", "push_to_talk"}:
            with self._state_lock:
                if self._operation_epoch != epoch:
                    return False
                self.mode = mode
            return True
        try:
            base_threshold = float(CONFIG["vad"]["threshold"])
            threshold = float(np.clip(base_threshold + (0.5 - self.sensitivity) * 0.22, 0.35, 0.78))
            self.vad_model = load_silero_vad(onnx=True)
            self.vad = VADIterator(
                self.vad_model,
                threshold=threshold,
                sampling_rate=16000,
                min_silence_duration_ms=int(CONFIG["vad"]["min_silence_ms"]),
            )
            vosk_path = (ROOT.parent / CONFIG["wake"]["vosk_model"]).resolve()
            if vosk_path.is_dir():
                self.vosk_model = Model(str(vosk_path))
            with self._state_lock:
                if self._operation_epoch != epoch:
                    return False
                self.stop_event = threading.Event()
                self.session_id = session_id
                self.q = queue.Queue(maxsize=VOICE_LIMITS.mic_queue_chunks)
                event, audio_queue = self.stop_event, self.q
            self.conversation_until = 0.0
            self.stream = sd.InputStream(
                samplerate=16000, channels=1, dtype="float32", blocksize=512,
                device=device,
                callback=lambda *args: self._callback(*args, event=event, audio_queue=audio_queue),
            )
            if event.is_set():
                self._stop_owned()
                return False
            self.stream.start()
            self.thread = threading.Thread(target=self._worker_owned, daemon=True, name="AuroraVoiceMic")
            canceled = False
            with self._state_lock:
                if self._operation_epoch != epoch:
                    canceled = True
                else:
                    self.mode = mode
                try:
                    if not canceled:
                        self.thread.start()
                except Exception:
                    self.mode = "off"
                    event.set()
                    raise
            if canceled:
                self._stop_owned()
                return False
            log.info("microphone monitor started mode=%s device=%s threshold=%.3f", mode, device, threshold)
            return True
        except Exception:
            log.exception("microphone monitor failed")
            self._stop_owned()
            return self._mode_error("Не удалось запустить микрофон")

    def _mode_error(self, message):
        hub.emit("microphone_error", message=message)
        return False

    def _begin_control(self, *, cancel_if_busy, session_id=None):
        with self._state_lock:
            if not self._control_lock.acquire(blocking=False):
                # The last completed capture ID can be stale during model load.
                # Only the pending operation's session (or internal shutdown)
                # may cancel it. A busy result never confirms a stop.
                if cancel_if_busy and (session_id is None or session_id == self._control_session):
                    self._operation_epoch += 1
                    self.stop_event.set()
                    self.mode = "off"
                return None
            # Refuse a different session before publishing a pending identity:
            # even a simultaneous stop from that caller must not cancel the
            # current native owner. None is reserved for internal shutdown.
            if (session_id is not None and self.session_id
                    and self.session_id != session_id
                    and (self.thread is not None or self.stream is not None or self._cleanup_uncertain)):
                self._control_lock.release()
                return None
            self._control_session = session_id
            return self._operation_epoch

    def stop(self):
        if self._begin_control(cancel_if_busy=True) is None:
            return self._mode_error("Микрофон занят другой операцией")
        try:
            return self._stop_owned()
        finally:
            with self._state_lock:
                self._control_session = None
                self._control_lock.release()

    def _stop_owned(self):
        with self._state_lock:
            self.stop_event.set()
            self.mode = "off"
        if self.stream is not None and not self._cleanup_uncertain:
            ok = True
            try:
                self.stream.stop()
            except Exception:
                log.exception("microphone stream stop failed")
                ok = False
            try:
                self.stream.close()
            except Exception:
                log.exception("microphone stream close failed")
                ok = False
            if ok:
                self.stream = None
            else:
                self._cleanup_uncertain = True
        if self.thread is not None:
            if self.thread.is_alive():
                self.thread.join(timeout=0.25)
            if not self.thread.is_alive():
                self.thread = None
        if self.thread is not None or self._cleanup_uncertain:
            return False
        while not self.q.empty():
            try:
                self.q.get_nowait()
            except queue.Empty:
                break
        return True

    def _worker_owned(self):
        with self._state_lock:
            if self.stop_event.is_set():
                return
        try:
            self._worker()
        except Exception:
            log.exception("microphone worker failed")
            with self._state_lock:
                if not self.stop_event.is_set():
                    self.stop_event.set()
                    self.mode = "off"
                    hub.emit("microphone_error", session_id=self.session_id, message="Работа микрофона прервана")

    def _emit_current(self, event_name, *, conversation_until=None, **data):
        with self._state_lock:
            if self.stop_event.is_set():
                return False
            if conversation_until is not None:
                self.conversation_until = conversation_until
            hub.emit(event_name, session_id=self.session_id, **data)
            return True

    def idle_pinned(self) -> bool:
        # A cold start or native retirement can be in flight while mode is off.
        # Do not let the desktop idle supervisor retire an unresolved owner.
        with self._state_lock:
            return (self.mode in {"continuous", "wake_word"} or self.tts_playing
                    or self._control_lock.locked() or self.stream is not None
                    or self._cleanup_uncertain
                    or (self.thread is not None and self.thread.is_alive()))

    def set_tts_state(self, playing: bool, text: str = ""):
        self.tts_playing = bool(playing)
        if text:
            self.last_tts_text = text
        if not playing:
            # Prevent the end of AuroraFox's own acoustic output from being treated as wake audio.
            self.ignore_wake_until = time.time() + 1.15

    def _callback(self, indata, frames, timing, status, *, event=None, audio_queue=None):
        # Native callback is always bound to its session closure; defaults are
        # retained for direct queue-accounting diagnostics.
        event = self.stop_event if event is None else event
        audio_queue = self.q if audio_queue is None else audio_queue
        if event.is_set():
            return
        if status:
            log.debug("audio status %s", status)
        try:
            audio_queue.put_nowait(np.asarray(indata[:, 0], dtype=np.float32).copy())
        except queue.Full:
            self.dropped_chunks += 1

    def _soft_noise_gate(self, chunk: np.ndarray) -> np.ndarray:
        if not self.noise_suppression:
            return chunk
        gate = max(0.0025, self.noise_floor * 1.35)
        magnitude = np.abs(chunk)
        gain = np.clip((magnitude - gate * 0.35) / max(gate * 1.7, 1e-5), 0.18, 1.0)
        return (chunk * gain).astype(np.float32)

    def _wake_text(self, audio: np.ndarray) -> str:
        if self.vosk_model is None:
            return ""
        grammar = json.dumps([*WAKE_PHRASES, "[unk]"], ensure_ascii=False)
        rec = KaldiRecognizer(self.vosk_model, 16000, grammar)
        pcm = np.clip(audio * 32767.0, -32768, 32767).astype(np.int16).tobytes()
        rec.AcceptWaveform(pcm)
        data = json.loads(rec.FinalResult())
        return str(data.get("text", "")).lower().strip()

    def _worker(self):
        chunks: list[np.ndarray] = []
        started = False
        started_during_tts = False
        start_time = 0.0
        max_rms = 0.0
        while not self.stop_event.is_set():
            try:
                raw = self.q.get(timeout=0.2)
            except queue.Empty:
                continue
            if self.stop_event.is_set():
                break
            raw_rms = float(np.sqrt(np.mean(np.square(raw))))
            if not started and not self.tts_playing:
                self.noise_floor = self.noise_floor * 0.995 + min(raw_rms, 0.03) * 0.005
            chunk = self._soft_noise_gate(raw)
            event = self.vad(torch.from_numpy(chunk), return_seconds=False) if self.vad else None
            if event and "start" in event:
                started = True
                started_during_tts = self.tts_playing
                start_time = time.time()
                max_rms = raw_rms
                chunks = [chunk]
                self._emit_current("user_speech_started", rms=raw_rms)
            elif started:
                chunks.append(chunk)
                max_rms = max(max_rms, raw_rms)

            if not (event and "end" in event and started):
                continue

            audio = np.concatenate(chunks) if chunks else np.zeros(0, dtype=np.float32)
            duration_ms = float(len(audio) / 16.0)
            started = False
            chunks = []
            self._emit_current("user_speech_finished", duration=float(len(audio) / 16000))
            if len(audio) < int(16000 * 0.20):
                continue

            now = time.time()
            # Any segment that began while AuroraFox was speaking is never allowed into wake-word logic.
            # It can become a barge-in only after STT proves it differs from AuroraFox's own sentence.
            if started_during_tts:
                limit = max(
                    float(CONFIG["vad"]["barge_in_rms"]),
                    self.noise_floor * float(CONFIG["vad"]["noise_multiplier"]),
                )
                if duration_ms >= float(CONFIG["vad"]["barge_in_min_ms"]) and max_rms >= limit:
                    try:
                        text = transcribe_array(audio)
                        similarity = _echo_similarity(text, self.last_tts_text)
                        if text and similarity < 0.62:
                            self._emit_current("barge_in", conversation_until=now + float(CONFIG["wake"]["conversation_window_sec"]), rms=max_rms, echo_similarity=similarity)
                            self._emit_current("transcript", text=text)
                        else:
                            log.info("suppressed probable self-echo similarity=%.3f", similarity)
                    except Exception:
                        log.exception("barge-in STT failed")
                started_during_tts = False
                continue

            if self.mode == "wake_word" and now > self.conversation_until:
                if now <= self.ignore_wake_until:
                    continue
                wake = self._wake_text(audio)
                if " ".join(wake.split()) in WAKE_PHRASES:
                    self._emit_current("wake_detected", conversation_until=now + float(CONFIG["wake"]["conversation_window_sec"]), text=wake)
                continue

            if self.mode == "continuous" or now <= self.conversation_until:
                try:
                    text = transcribe_array(audio)
                    if text:
                        # Final echo guard also protects the conversational window after a spoken wake response.
                        similarity = _echo_similarity(text, self.last_tts_text) if now <= self.ignore_wake_until else 0.0
                        if similarity >= 0.68:
                            log.info("suppressed conversational self-echo similarity=%.3f", similarity)
                            continue
                        self._emit_current("transcript", conversation_until=time.time() + float(CONFIG["wake"]["conversation_window_sec"]), text=text)
                except Exception as exc:
                    log.exception("continuous STT failed")
                    self._emit_current("stt_error", message=str(exc))


mic = MicMonitor()


@app.on_event("startup")
async def startup():
    log.info("backend start device=%s", DEVICE)


@app.on_event("shutdown")
async def shutdown_event():
    stopped = await asyncio.to_thread(mic.stop)
    log.info("backend stop microphone_clean=%s", stopped)


@app.websocket("/ws")
async def websocket_endpoint(ws: WebSocket):
    await hub.add(ws)
    own_session = ""
    try:
        await ws.send_json({"event": "backend_ready", "device": DEVICE, "capture_protocol": 1})
        while True:
            data = await ws.receive_json()
            cmd = data.get("command")
            if cmd == "set_mode":
                mode = data.get("mode", "off")
                request_id = data.get("request_id", "")
                session_id = data.get("session_id", "")
                ok = False
                # These IDs correlate and isolate local capture lifetimes;
                # they are not an account credential or remote authorization.
                if (isinstance(mode, str) and isinstance(request_id, str)
                        and len(request_id) <= 128 and isinstance(session_id, str)
                        and len(session_id) <= 128
                        and (not session_id or not own_session or session_id == own_session)):
                    try:
                        if session_id and mode in ("continuous", "wake_word"):
                            own_session = session_id
                        ok = await asyncio.to_thread(
                            mic.start, mode, data.get("device"),
                            float(data.get("sensitivity", 0.5)),
                            bool(data.get("noise_suppression", True)), session_id,
                        )
                        if ok and mode == "off":
                            own_session = ""
                    except (TypeError, ValueError):
                        ok = False
                await ws.send_json({"event": "mode_result",
                                    "request_id": request_id if isinstance(request_id, str) and len(request_id) <= 128 else "",
                                    "session_id": session_id if isinstance(session_id, str) and len(session_id) <= 128 else "",
                                    "ok": ok, "mode": mic.mode})
            elif cmd == "tts_state":
                mic.set_tts_state(bool(data.get("playing", False)), str(data.get("text", "")))
            elif cmd == "ping":
                await ws.send_json({"event": "pong", "time": time.time()})
    except WebSocketDisconnect:
        pass
    finally:
        hub.clients.discard(ws)
        if own_session:
            await asyncio.to_thread(mic.start, "off", None, 0.5, True, own_session)


@app.get("/health")
def health():
    return {
        "ok": True,
        "device": DEVICE,
        "backend": "AuroraVoice",
        "mode": mic.mode,
        "mic_queue_chunks": mic.q.qsize(),
        "mic_queue_limit": mic.q.maxsize,
        "mic_dropped_chunks": mic.dropped_chunks,
        "tts": {name: eng.available() for name, eng in router.engines.items()},
        "vad": mic.vad_model is not None,
        "wake_model": mic.vosk_model is not None,
        "stt_loaded": _stt_pipe is not None,
    }


@app.post("/setup_probe")
def setup_probe():
    # Fixed local non-user phrase, bypass cache, never opens the microphone.
    try:
        phrase = "Проверка голоса."
        if VOICE_LIMITS.tts_input_chars and len(phrase) > VOICE_LIMITS.tts_input_chars:
            return {"ok": False, "backend": "AuroraVoice", "error": "Контрольная фраза превышает выбранный предел озвучивания."}
        selected = router.choose("auto").name
        if CONFIG.get("xtts", {}).get("enabled") and CONFIG.get("quality") == "quality" and selected != "xtts":
            return {"ok": False, "backend": "AuroraVoice", "error": "Выбранный XTTS не готов."}
        audio, sr, engine, fallback = router.synthesize(phrase, "neutral", 0.0, 1.0, "auto")
        audio = processor.process(audio, sr, "neutral", 0.0, 0.0, 0.0, 1.0)
        if (engine != selected or fallback or sr <= 0 or len(audio) == 0
                or len(audio) > sr * 15 or not np.isfinite(audio).all()
                or float(np.max(np.abs(audio))) <= 0.00001):
            return {"ok": False, "backend": "AuroraVoice", "error": "Контрольный синтез не подтверждён."}
        return {"ok": True, "backend": "AuroraVoice", "probe": "tts_v1",
                "engine": engine, "samples": len(audio), "runtime_kind": "portable" if getattr(sys, "frozen", False) else "managed",
                "microphone_checked": False}
    except Exception:
        log.exception("voice setup probe failed")
        return {"ok": False, "backend": "AuroraVoice", "error": "Ошибка контрольного синтеза."}


@app.get("/devices")
def devices():
    result = []
    for i, d in enumerate(sd.query_devices()):
        if int(d.get("max_input_channels", 0)) > 0:
            result.append({"id": i, "name": str(d.get("name", i)), "channels": int(d.get("max_input_channels", 0))})
    return {"ok": True, "devices": result}


@app.post("/mode")
def set_mode(req: ModeRequest):
    ok = mic.start(req.mode, req.device, req.sensitivity, req.noise_suppression)
    return {"ok": ok, "mode": mic.mode}


@app.post("/tts_state")
def tts_state(req: TTSStateRequest):
    mic.set_tts_state(req.playing, req.text)
    return {"ok": True}


@app.post("/say")
def say(req: SayRequest):
    return synthesize(req)


@app.post("/tts")
def legacy_tts(req: SayRequest):
    meta = synthesize(req)
    return Response(content=Path(meta["path"]).read_bytes(), media_type="audio/wav")


@app.post("/stt_path")
def stt_path(req: PathRequest):
    try:
        return {"ok": True, "text": transcribe_path(req.path), "language": "ru"}
    finally:
        p = Path(req.path)
        if "aurorafox_voice_input" in p.name:
            try:
                p.unlink(missing_ok=True)
            except Exception:
                pass


@app.get("/emotion")
def emotion(text: str):
    return {"ok": True, **detect_emotion(text)}


@app.get("/phrase/{category}")
def phrase(category: str):
    return {"ok": True, "text": PERSONALITY.choose(category)}


@app.post("/cache/clear")
def clear_cache():
    for p in CACHE_DIR.glob("*"):
        if p.is_file():
            p.unlink(missing_ok=True)
    return {"ok": True}


@app.post("/shutdown")
def shutdown():
    def die():
        time.sleep(0.15)
        os._exit(0)
    threading.Thread(target=die, daemon=True).start()
    return {"ok": True}


DESKTOP_IDLE_SECONDS = 20 * 60


class DesktopVoiceIdleSupervisor:
    """Track actual HTTP work, plus explicitly active capture or playback."""

    def __init__(self, app, pinned, idle_seconds=DESKTOP_IDLE_SECONDS, clock=time.monotonic):
        self.app = app
        self.pinned = pinned
        self.idle_seconds = idle_seconds
        self.clock = clock
        self.active = 0
        self.last_work = clock()

    async def __call__(self, scope, receive, send):
        # A standby settings/health probe or an open WebSocket is not work.
        work = scope["type"] == "http" and scope.get("path") != "/health"
        if work:
            self.active += 1
        try:
            await self.app(scope, receive, send)
        finally:
            if work:
                self.active -= 1
                self.last_work = self.clock()

    def expired(self) -> bool:
        if self.active or self.pinned():
            self.last_work = self.clock()
            return False
        return self.clock() - self.last_work >= self.idle_seconds


async def run_desktop_voice(supervisor, server) -> None:
    task = asyncio.create_task(server.serve())
    while not task.done():
        await asyncio.wait({task}, timeout=1.0)
        if not task.done() and server.started and supervisor.expired():
            # Uvicorn drains active requests and runs the normal audio cleanup.
            server.should_exit = True
            break
    await task


if __name__ == "__main__":
    import uvicorn
    # PyInstaller has no console; never probe sys.stdout.isatty() here.
    options = dict(host=HOST, port=PORT, log_level="warning", log_config=None,
                   access_log=False, use_colors=False)
    if "--desktop-idle" in sys.argv[1:]:
        def voice_pinned():
            return mic.idle_pinned()

        managed = DesktopVoiceIdleSupervisor(app, voice_pinned)
        asyncio.run(run_desktop_voice(managed, uvicorn.Server(uvicorn.Config(managed, **options))))
    else:
        uvicorn.run(app, **options)
