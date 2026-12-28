param(
    [switch]$SkipHeavyModels,
    [switch]$EnableXtts,
    [switch]$AcceptXttsCpml,
    [string]$XttsSpeakerWav = "",
    [string]$StateFile = "",
    [string]$CancelFile = ""
)

$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
$runtimeRoot = Join-Path $projectRoot 'runtime\windows'
$ensureUv = Join-Path $projectRoot 'runtime\ensure_uv.ps1'
$uv = Join-Path $runtimeRoot 'uv\uv.exe'
$venv = Join-Path $PSScriptRoot '.venv'
$python = Join-Path $venv 'Scripts\python.exe'
$models = Join-Path $PSScriptRoot 'models'
$modelCache = Join-Path $models 'cache'
$hfHome = Join-Path $modelCache 'huggingface'
$torchHome = Join-Path $modelCache 'torch'
$voskDir = Join-Path $models 'vosk-model-small-ru-0.22'
$voskZip = Join-Path ([IO.Path]::GetTempPath()) ('trenvoq-vosk-' + [Guid]::NewGuid().ToString('N') + '.zip')
$voiceConfigPath = Join-Path $PSScriptRoot 'config\voice_config.json'
$xttsRequirements = Join-Path $PSScriptRoot 'requirements_xtts.txt'
$xttsSpeakerTarget = Join-Path $models 'xtts_speaker.wav'
$prepareFfmpeg = Join-Path $PSScriptRoot 'prepare_ffmpeg.ps1'
$ffmpegBin = Join-Path $PSScriptRoot 'runtime\ffmpeg\bin'
$xttsAgreementMarker = Join-Path $PSScriptRoot 'runtime\xtts_cpml_accepted.txt'
$voicePythonDir = Join-Path $PSScriptRoot 'python'

function Write-AtomicText([string]$Path, [string]$Text) {
    $tmp = "$Path.$([Guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($tmp, $Text, (New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, $null) }
        else { [IO.File]::Move($tmp, $Path) }
    } finally {
        if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }
    }
}

function Set-Stage([string]$Name, [int]$Progress, [string]$Message) {
    if ($Name -notin @('error','ready') -and $CancelFile -and (Test-Path -LiteralPath $CancelFile)) {
        throw [System.OperationCanceledException]::new('Подготовка отменена.')
    }
    Write-Host ("[{0,3}%] {1}: {2}" -f $Progress, $Name, $Message) -ForegroundColor Cyan
    if ($StateFile) {
        $parent = Split-Path -Parent $StateFile
        if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        $payload = @{
            stage = $Name
            progress = $Progress
            message = $Message
            time = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        } | ConvertTo-Json -Compress
        Write-AtomicText $StateFile $payload
    }
}

$xttsCandidateConfig = ""
$xttsCandidateSample = ""
$xttsCommitted = $false
function Configure-Xtts([string]$SpeakerPath) {
    if (-not (Test-Path -LiteralPath $voiceConfigPath)) { throw 'Конфигурация голосового модуля не найдена.' }
    $config = Get-Content -LiteralPath $voiceConfigPath -Raw | ConvertFrom-Json
    if ($null -eq $config.xtts) { throw 'Конфигурация XTTS не найдена.' }
    $nonce = [Guid]::NewGuid().ToString('N')
    $relative = "models/xtts_speaker_$nonce.wav"
    $script:xttsCandidateSample = Join-Path $PSScriptRoot $relative
    $script:xttsCandidateConfig = Join-Path (Split-Path -Parent $voiceConfigPath) "voice_config.$nonce.candidate.json"
    Copy-Item -LiteralPath $SpeakerPath -Destination $script:xttsCandidateSample
    $config.xtts.enabled = $true
    $config.xtts.model = 'tts_models/multilingual/multi-dataset/xtts_v2'
    $config.xtts.speaker_wav = $relative
    $config.xtts.language = 'ru'
    $config.quality = 'quality'
    Write-AtomicText $script:xttsCandidateConfig (($config | ConvertTo-Json -Depth 20) + "`n")
}

$installHash = [Security.Cryptography.SHA256]::Create()
try { $installKey = ([BitConverter]::ToString($installHash.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($projectRoot).ToLowerInvariant())))).Replace('-', '') }
finally { $installHash.Dispose() }
$installMutex = [Threading.Mutex]::new($false, "Local\TRENVOQ-install-$installKey")
$ownsInstall = $false
try {
    try { $ownsInstall = $installMutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $ownsInstall = $true }
    if (-not $ownsInstall) { throw 'Другой модуль уже подготавливается.' }
    if ($EnableXtts -and (-not $AcceptXttsCpml -or $SkipHeavyModels)) {
        throw 'Для XTTS требуется явное согласие и полная проверка модели.'
    }
    Set-Stage 'components' 5 'Подготовка локальной среды Python'
    if (-not (Test-Path -LiteralPath $ensureUv)) { throw 'runtime/ensure_uv.ps1 was not found.' }
    & powershell -NoProfile -ExecutionPolicy Bypass -File $ensureUv -RuntimeRoot $runtimeRoot | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $uv)) { throw 'Failed to prepare the local uv/Python runtime.' }

    $env:UV_PYTHON_INSTALL_DIR = Join-Path $runtimeRoot 'python'
    $env:UV_CACHE_DIR = Join-Path $runtimeRoot 'cache'
    $env:UV_PYTHON_PREFERENCE = 'only-managed'

    if (-not (Test-Path -LiteralPath $python)) {
        & $uv venv --python 3.11 $venv
        if ($LASTEXITCODE -ne 0) { throw 'Failed to create the Aurora Voice environment.' }
    }

    Set-Stage 'dependencies' 18 'Проверка и подготовка зависимостей'
    & $uv pip install --python $python -r (Join-Path $PSScriptRoot 'requirements.txt')
    if ($LASTEXITCODE -ne 0) { throw 'Failed to install Aurora Voice dependencies.' }

    New-Item -ItemType Directory -Force -Path $models,$modelCache,$hfHome,$torchHome | Out-Null

    if ($EnableXtts) {
        if (-not $AcceptXttsCpml) {
            throw 'XTTS-v2 requires explicit CPML/TOS acceptance. Re-run with -AcceptXttsCpml after reviewing the Coqui Public Model License.'
        }
        if ([string]::IsNullOrWhiteSpace($XttsSpeakerWav)) {
            throw 'EnableXtts requires -XttsSpeakerWav with an authorized speaker reference WAV.'
        }
        $speaker = (Resolve-Path -LiteralPath $XttsSpeakerWav).Path
        if ([IO.Path]::GetExtension($speaker).ToLowerInvariant() -ne '.wav') {
            throw 'XTTS speaker reference must be a WAV file.'
        }

        Set-Stage 'ffmpeg' 25 'Подготовка FFmpeg для XTTS'
        if (-not (Test-Path -LiteralPath $prepareFfmpeg)) { throw 'voice/prepare_ffmpeg.ps1 is missing.' }
        & powershell -NoProfile -ExecutionPolicy Bypass -File $prepareFfmpeg | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'Failed to prepare the AuroraFox shared FFmpeg runtime.' }
        if (-not (Test-Path -LiteralPath (Join-Path $ffmpegBin 'ffmpeg.exe'))) {
            throw 'AuroraFox shared FFmpeg runtime was not produced.'
        }
        if (@(Get-ChildItem -LiteralPath $ffmpegBin -Filter 'avcodec-*.dll' -File -ErrorAction SilentlyContinue).Count -eq 0) {
            throw 'AuroraFox FFmpeg runtime does not contain shared avcodec DLLs.'
        }
        $env:AURORAFOX_FFMPEG_BIN = $ffmpegBin
        $env:PATH = "$ffmpegBin;$env:PATH"

        Set-Stage 'xtts_dependencies' 32 'Подготовка XTTS-v2'
        if (-not (Test-Path -LiteralPath $xttsRequirements)) { throw 'voice/requirements_xtts.txt is missing.' }
        & $uv pip install --python $python -r $xttsRequirements
        if ($LASTEXITCODE -ne 0) { throw 'Failed to install XTTS-v2 dependencies.' }

        Configure-Xtts $speaker
        $env:COQUI_TOS_AGREED = '1'
        $env:AURORAFOX_VOICE_PYTHON_DIR = $voicePythonDir
        & $python -c "import os,sys; sys.path.insert(0, os.environ['AURORAFOX_VOICE_PYTHON_DIR']); import tts_engine; from TTS.api import TTS; import torchcodec; print('XTTS_IMPORT_OK', tts_engine.LOCAL_FFMPEG_BIN)"
        if ($LASTEXITCODE -ne 0) { throw 'XTTS-v2/TorchCodec/FFmpeg import validation failed.' }
    }

    Set-Stage 'wake_word' 42 'Проверка модели голосовой активации'
    if (-not (Test-Path $voskDir)) {
        Invoke-WebRequest -Uri 'https://alphacephei.com/vosk/models/vosk-model-small-ru-0.22.zip' -OutFile $voskZip
        Expand-Archive -Path $voskZip -DestinationPath $models -Force
        Remove-Item $voskZip -Force -ErrorAction SilentlyContinue
    }
    $env:TRENVOQ_VOSK_DIR = $voskDir
    & $python -c "import os; from vosk import Model; Model(os.environ['TRENVOQ_VOSK_DIR']); print('VOSK_READY')"
    if ($LASTEXITCODE -ne 0) { throw 'Модель активации повреждена; требуется восстановление.' }

    $env:HF_HOME = $hfHome
    $env:HUGGINGFACE_HUB_CACHE = Join-Path $hfHome 'hub'
    $env:TORCH_HOME = $torchHome

    if (-not $SkipHeavyModels) {
        Set-Stage 'stt_model' 58 'Подготовка Whisper small для распознавания речи'
        $sttCode = @(
            'from transformers import pipeline',
            'import torch',
            'pipeline(',
            "    'automatic-speech-recognition',",
            "    model='openai/whisper-small',",
            '    torch_dtype=torch.float32,',
            '    device=-1,',
            ')',
            "print('WHISPER_READY')"
        ) -join "`n"
        & $python -c $sttCode
        if ($LASTEXITCODE -ne 0) { throw 'Failed to prepare Whisper.' }

        Set-Stage 'tts_model' 75 'Подготовка базового голоса Silero'
        $ttsCode = @(
            'from silero import silero_tts',
            "model, _ = silero_tts(language='ru', speaker='v5_5_ru')",
            "print('SILERO_READY')"
        ) -join "`n"
        & $python -c $ttsCode
        if ($LASTEXITCODE -ne 0) { throw 'Failed to prepare Silero TTS.' }

        if ($EnableXtts) {
            Set-Stage 'xtts_model' 87 'Проверка XTTS-v2'
            $env:AURORAFOX_VOICE_PYTHON_DIR = $voicePythonDir
            $env:AURORAFOX_VOICE_CONFIG = $xttsCandidateConfig
            $xttsCode = @(
                'import json, os, sys',
                "sys.path.insert(0, os.environ['AURORAFOX_VOICE_PYTHON_DIR'])",
                'import tts_engine',
                "cfg = json.load(open(os.environ['AURORAFOX_VOICE_CONFIG'], encoding='utf-8'))",
                "engine = tts_engine.XTTSVoiceEngine(cfg['xtts'], 'cpu')",
                'assert engine.available(), engine.diagnostics()',
                'engine._load()',
                "audio, sr = engine.synthesize('Проверка голоса.', 'neutral', 0.0, 1.0)",
                'assert len(audio) > 0 and sr > 0 and __import__("numpy").isfinite(audio).all()',
                "print('XTTS_MODEL_READY', engine.diagnostics())"
            ) -join "`n"
            & $python -c $xttsCode
            if ($LASTEXITCODE -ne 0) { throw 'Failed to prepare XTTS-v2 model.' }
        }
    }

    Set-Stage 'microphone' 95 'Проверка аудиобиблиотеки (без записи)'
    $audioCode = @(
        'import sounddevice as sd',
        "print('AUDIO_DEVICES', len(sd.query_devices()))"
    ) -join "`n"
    & $python -c $audioCode
    if ($LASTEXITCODE -ne 0) { throw 'Audio library initialization failed.' }

    Set-Stage 'verify' 98 'Проверка подготовленных компонентов'
    if ($EnableXtts) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $xttsAgreementMarker) | Out-Null
        Write-AtomicText $xttsAgreementMarker "XTTS-v2 CPML/TOS explicitly accepted by the local user via -AcceptXttsCpml."
        Write-AtomicText $voiceConfigPath ([IO.File]::ReadAllText($xttsCandidateConfig))
        $xttsCommitted = $true
    }
    if ($StateFile) { Write-AtomicText (Join-Path $PSScriptRoot 'runtime_repair_managed.ok') 'managed-v1' }
    Set-Stage 'ready' 100 'Компоненты подготовлены; требуется контрольный запуск' 
    Write-Host ''
    Write-Host 'AuroraFox Voice installation checks passed.' -ForegroundColor Green
    Write-Host 'System Python is not required; AuroraFox uses managed Python 3.11.'
    Write-Host 'Wake word, VAD, STT and local TTS dependencies are prepared.'
    if ($EnableXtts) {
        Write-Host 'XTTS-v2 is enabled with the supplied local speaker reference and AuroraFox-local shared FFmpeg runtime.' -ForegroundColor Green
    } else {
        Write-Host 'XTTS-v2 is optional and remains disabled by default.'
        Write-Host 'To enable it, review CPML and run: install_voice.ps1 -EnableXtts -AcceptXttsCpml -XttsSpeakerWav <authorized.wav>'
    }
} catch {
    Set-Stage 'error' 0 $_.Exception.Message
    throw
} finally {
    if ($xttsCandidateConfig -and (Test-Path -LiteralPath $xttsCandidateConfig -PathType Leaf)) { Remove-Item -LiteralPath $xttsCandidateConfig -Force -ErrorAction SilentlyContinue }
    if (-not $xttsCommitted -and $xttsCandidateSample -and (Test-Path -LiteralPath $xttsCandidateSample -PathType Leaf)) { Remove-Item -LiteralPath $xttsCandidateSample -Force -ErrorAction SilentlyContinue }
    if ($voskZip -and (Test-Path -LiteralPath $voskZip -PathType Leaf)) { Remove-Item -LiteralPath $voskZip -Force -ErrorAction SilentlyContinue }
    if ($ownsInstall) { $installMutex.ReleaseMutex() }
    $installMutex.Dispose()
}
