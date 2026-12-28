"""Fresh holdout at actual InputStream.start boundary, no native device."""
import ast, logging, pathlib, queue, threading, types
P=pathlib.Path(__file__).resolve().parents[1]/"voice/python/aurora_voice_server.py"
node=next(x for x in ast.parse(P.read_text()).body if isinstance(x,ast.ClassDef) and x.name=="MicMonitor")
count=fail=0
def ck(label,ok):
    global count,fail
    count+=1;fail+=not bool(ok);print(label,"PASS" if ok else "FAIL")
def harness():
    entered=threading.Event(); release=threading.Event(); opened=[]
    class Stream:
        def __init__(self,**kw):
            opened.append(self);self.closed=False;self.callback=kw["callback"]
        def start(self):
            entered.set()
            assert release.wait(5)
        def stop(self):pass
        def close(self):self.closed=True
    env=dict(queue=queue,threading=threading,
      np=types.SimpleNamespace(ndarray=object,clip=lambda x,a,b:max(a,min(x,b))),
      VOICE_LIMITS=types.SimpleNamespace(mic_queue_chunks=4),CONFIG={"vad":{"threshold":.5,"min_silence_ms":300},"wake":{"vosk_model":"no-fixture-model"}},
      ROOT=P.parent,sd=types.SimpleNamespace(InputStream=Stream),log=logging.getLogger("fixture"),
      hub=types.SimpleNamespace(emit=lambda *args,**kw:None),
      VADIterator=lambda *args,**kw:object(),load_silero_vad=lambda **kw:object(),Model=lambda *args:None)
    exec(compile(ast.Module(body=[node],type_ignores=[]),str(P),"exec"),env)
    m=env["MicMonitor"]();m._worker=lambda:m.stop_event.wait(5)
    return m,entered,release,opened
def run(label,owner,other,expect):
    m,entered,release,opened=harness()
    results=[]
    th=threading.Thread(target=lambda:results.append(m.start("continuous",session_id=owner)))
    th.start();assert entered.wait(2)
    ck(label+" busy off",m.start("off",session_id=other) is False)
    release.set();th.join(2)
    ck(label+" terminal",results==[expect])
    ck(label+" stream",opened[0].closed == (not expect))
    ck(label+" explicit owner cleanup",m.start("off",session_id=owner) is True and opened[0].closed)
    ck(label+" fresh next",m.start("continuous",session_id="next") and m.start("off",session_id="next"))
    m.stop()
run("late unrelated","owned","other",True)
run("late same","owned","owned",False)
run("legacy with foreign","", "foreign",True)
run("legacy exact","", "",False)
run("null not internal shutdown","owned",None,True)
m,entered,release,opened=harness();release.set()
ck("null no idle open",m.start("continuous",session_id=None) is False and not opened)
m.stop()
print(f"RESULT {count-fail}/{count}")
raise SystemExit(bool(fail))
