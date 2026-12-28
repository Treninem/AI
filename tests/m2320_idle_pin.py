"""Actual sidecar idle callback, supervisor and microphone class; inert native fixture."""
import ast,asyncio,logging,pathlib,queue,threading,time,types
P=pathlib.Path(__file__).resolve().parents[1]/"voice/python/aurora_voice_server.py"
tree=ast.parse(P.read_text())
classes=[x for x in tree.body if isinstance(x,ast.ClassDef) and x.name in ("MicMonitor","DesktopVoiceIdleSupervisor")]
pins=[x for x in ast.walk(tree) if isinstance(x,ast.FunctionDef) and x.name=="voice_pinned"]
assert len(pins)==1
N=F=0
def ck(label,ok):
    global N,F
    N+=1; F+=not bool(ok); print(label,"PASS" if ok else "FAIL")
def build(block="load",failure=False):
    enter=threading.Event(); release=threading.Event(); opened=[]
    def pause(name):
        if name==block:
            enter.set(); assert release.wait(5)
    class Stream:
        def __init__(self,**kw):opened.append(self);self.closed=False
        def start(self):pause("start")
        def stop(self):pause("stop")
        def close(self):
            if failure:raise RuntimeError("synthetic close error")
            self.closed=True
    def load(**kw):pause("load");return object()
    env=dict(asyncio=asyncio,time=time,queue=queue,threading=threading,np=types.SimpleNamespace(ndarray=object,clip=lambda x,a,b:max(a,min(x,b))),
             VOICE_LIMITS=types.SimpleNamespace(mic_queue_chunks=4),CONFIG={"vad":{"threshold":.5,"min_silence_ms":300},"wake":{"vosk_model":"no-fixture-model"}},ROOT=P.parent,
             sd=types.SimpleNamespace(InputStream=Stream),log=logging.getLogger("fixture"),hub=types.SimpleNamespace(emit=lambda *a,**k:None),VADIterator=lambda *a,**k:object(),load_silero_vad=load,Model=lambda *a:None,DESKTOP_IDLE_SECONDS=1200)
    exec(compile(ast.Module(body=classes+pins,type_ignores=[]),str(P),"exec"),env)
    m=env["MicMonitor"]();env["mic"]=m;m._worker=lambda:m.stop_event.wait(5)
    ticks=[0.0]
    async def app(*args):pass
    supervisor=env["DesktopVoiceIdleSupervisor"](app,env["voice_pinned"],clock=lambda:ticks[0])
    return m,enter,release,opened,supervisor,ticks
def phase(block):
    m,enter,release,opened,s,t=build(block)
    run=[]
    th=threading.Thread(target=lambda:run.append(m.start("continuous",session_id="owner")))
    th.start();assert enter.wait(2)
    t[0]=1200
    ck(block+" pending not idle",not s.expired())
    ck(block+" not active yet",m.mode=="off")
    t[0]+=7200
    ck(block+" long start protected",not s.expired())
    ck(block+" wrong stop refused",m.start("off",session_id="another") is False)
    ck(block+" exact cancellation busy",m.start("off",session_id="owner") is False)
    t[0]+=1200
    ck(block+" canceled native operation still protected",not s.expired())
    release.set();th.join(2)
    ck(block+" settled",run==[False] and not th.is_alive() and m.stream is None and m.thread is None)
    t[0]+=1199
    ck(block+" full grace",not s.expired())
    t[0]+=1
    ck(block+" eligible after grace",s.expired())
for name in ("load","start"):phase(name)
m,e,r,opened,s,t=build("stop")
assert m.start("continuous",session_id="owner")
t[0]=1200
ck("capture pin",not s.expired())
run=[]; th=threading.Thread(target=lambda:run.append(m.start("off",session_id="owner")));th.start();assert e.wait(2)
t[0]+=1200
ck("stop native pending pin",not s.expired() and m.mode=="off")
r.set();th.join(2);ck("stop settled",run==[True] and opened[0].closed)
t[0]+=1199;ck("stop grace",not s.expired())
t[0]+=1;ck("stop expires",s.expired())
logging.disable(logging.CRITICAL)
m,e,r,opened,s,t=build("none",failure=True);assert m.start("continuous",session_id="owner")
assert not m.start("off",session_id="owner")
t[0]=1200
ck("uncertain cleanup remains protected",not s.expired() and m._cleanup_uncertain)
ck("uncertain cleanup not reported active",m.mode=="off")
m,e,r,opened,s,t=build("none");t[0]=1200
ck("no capture idle",s.expired())
m.set_tts_state(True);ck("playback protected",not s.expired())
m.set_tts_state(False);t[0]+=1199;ck("playback grace",not s.expired())
t[0]+=1;ck("playback ends expiry",s.expired())
m.start("push_to_talk");t[0]+=1200;ck("idle PTT no pin",s.expired())
print(f"RESULT {N-F}/{N}");raise SystemExit(bool(F))
