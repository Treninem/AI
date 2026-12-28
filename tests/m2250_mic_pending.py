"""Actual MicMonitor class with inert local dependencies; no device/model."""
import ast, logging, pathlib, queue, threading, types
from unittest.mock import Mock
P=pathlib.Path(__file__).resolve().parents[1]/"voice/python/aurora_voice_server.py"
tree=ast.parse(P.read_text())
node=next(x for x in tree.body if isinstance(x,ast.ClassDef) and x.name=="MicMonitor")
count=fail=0
def ck(label,ok):
    global count,fail
    count+=1
    fail+=not bool(ok)
    print(label, "PASS" if ok else "FAIL")
def harness():
    entered=threading.Event()
    release=threading.Event()
    opened=[]
    class Stream:
        def __init__(self,**kw):
            opened.append(self)
            self.closed=False
        def start(self): pass
        def stop(self): pass
        def close(self): self.closed=True
    def load(**kw):
        entered.set()
        if not release.wait(5): raise TimeoutError("fixture barrier")
        return object()
    env=dict(
        queue=queue,threading=threading,np=types.SimpleNamespace(ndarray=object,clip=lambda x,a,b:max(a,min(x,b))),
        VOICE_LIMITS=types.SimpleNamespace(mic_queue_chunks=4),CONFIG={"vad":{"threshold":.5,"min_silence_ms":300},"wake":{"vosk_model":"no-fixture-model"}},
        ROOT=P.parent,sd=types.SimpleNamespace(InputStream=Stream),log=logging.getLogger("fixture"),
        hub=types.SimpleNamespace(emit=lambda *args,**kw:None),
        VADIterator=lambda *args,**kw:object(),load_silero_vad=load,Model=lambda *args:None
    )
    exec(compile(ast.Module(body=[node],type_ignores=[]),str(P),"exec"),env)
    m=env["MicMonitor"]()
    m._worker=lambda: m.stop_event.wait(5)
    return m,entered,release,opened
def run_case(label,warm,action,should_start):
    m,entered,release,opened=harness()
    if warm:
        release.set()
        assert m.start("continuous",session_id="retired")
        assert m.start("off",session_id="retired")
        entered.clear()
        release.clear()
    before=len(opened)
    result=[]
    thread=threading.Thread(target=lambda:result.append(m.start("continuous",session_id="new")))
    thread.start()
    assert entered.wait(2)
    if action=="foreign": answer=m.start("off",session_id="stranger")
    elif action=="retired": answer=m.start("off",session_id="retired")
    elif action=="legacy": answer=m.start("off",session_id="")
    elif action=="owner": answer=m.start("off",session_id="new")
    elif action=="shutdown": answer=m.stop()
    elif action=="competing-start": answer=m.start("continuous",session_id="stranger")
    elif action=="legacy-ptt": answer=m.start("push_to_talk",session_id="")
    else: raise AssertionError(action)
    ck(label+" busy command not confirmed",answer is False)
    release.set();thread.join(3)
    ck(label+" start terminal",result==[should_start] and not thread.is_alive())
    ck(label+" stream admission",len(opened)-before==int(should_start))
    ck(label+" state",m.mode==("continuous" if should_start else "off"))
    if should_start:
        ck(label+" settled foreign off",m.start("off",session_id="stranger") is False and m.mode=="continuous")
        ck(label+" exact cleanup",m.start("off",session_id="new") is True and bool(opened) and opened[-1].closed)
    else:
        ck(label+" no live stream",m.stream is None and m.thread is None)
    ck(label+" next session",m.start("continuous",session_id="next") and m.start("off",session_id="next"))
    m.stop()
for row in [
    ("fresh foreign",False,"foreign",True),
    ("fresh legacy",False,"legacy",True),
    ("warm retired",True,"retired",True),
    ("warm foreign",True,"foreign",True),
    ("fresh exact",False,"owner",False),
    ("warm exact",True,"owner",False),
    ("warm shutdown",True,"shutdown",False),
    ("fresh concurrent start",False,"competing-start",True),
    ("fresh legacy ptt",False,"legacy-ptt",True),
]:
    run_case(*row)
print(f"RESULT {count-fail}/{count}")
raise SystemExit(bool(fail))
