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

# A native worker can outlive successful stream.close().
m,e,r,opened,s,t=build("none")
worker_enter=threading.Event(); worker_release=threading.Event()
def worker():
    worker_enter.set()
    assert worker_release.wait(5)
m._worker=worker
assert m.start("continuous",session_id="owner") and worker_enter.wait(2)
ck("stalled worker stop unconfirmed",not m.start("off",session_id="owner"))
ck("stream closed worker still alive",m.stream is None and m.thread is not None and m.thread.is_alive())
t[0]=1200; ck("stalled worker pins idle",not s.expired())
worker_release.set(); m.thread.join(2)
ck("explicit retirement succeeds",m.start("off",session_id="owner") and m.thread is None)
t[0]+=1199; ck("post worker grace",not s.expired())
t[0]+=1; ck("post worker expiry",s.expired())
# Worker exception leaves stream requiring retirement, even though mode is off.
logging.disable(logging.CRITICAL)
m,e,r,opened,s,t=build("none")
def fail(): raise RuntimeError("fixture worker error")
m._worker=fail
assert m.start("continuous",session_id="owner")
m.thread.join(2)
ck("worker failure state",m.mode=="off" and m.stream is not None and not m.thread.is_alive())
t[0]=1200;ck("failed worker stream pins idle",not s.expired())
ck("retire failed worker",m.start("off",session_id="owner") and m.stream is None)
t[0]+=1199; ck("failed worker grace",not s.expired())
t[0]+=1; ck("failed worker expiry",s.expired())
print(f"RESULT {N-F}/{N}");raise SystemExit(bool(F))
