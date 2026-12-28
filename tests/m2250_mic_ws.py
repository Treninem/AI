"""Actual websocket_endpoint coroutine and MicMonitor methods; in-memory WS."""
import ast,asyncio,logging,pathlib,queue,threading,types,time
P=pathlib.Path(__file__).resolve().parents[1]/"voice/python/aurora_voice_server.py"
ref=P.parents[2]/"tests/m2250_mic_pending.py"
scope=dict(ast=ast,logging=logging,pathlib=pathlib,queue=queue,threading=threading,types=types,P=P)
scope["node"]=next(x for x in ast.parse(P.read_text()).body if isinstance(x,ast.ClassDef) and x.name=="MicMonitor")
helper=next(x for x in ast.parse(ref.read_text()).body if isinstance(x,ast.FunctionDef) and x.name=="harness")
exec(compile(ast.Module(body=[helper],type_ignores=[]),str(ref),"exec"),scope)
class Disconnect(Exception): pass
class Wire:
    def __init__(self): self.rx=asyncio.Queue();self.tx=asyncio.Queue()
    async def receive_json(self):
        value=await self.rx.get()
        if value is None: raise Disconnect()
        return value
    async def send_json(self,value):await self.tx.put(value)
    async def next(self):return await asyncio.wait_for(self.tx.get(),3)
class Hub:
    def __init__(self):self.clients=set()
    async def add(self,ws):self.clients.add(ws)
def command(mode,session,req):return dict(command="set_mode",mode=mode,session_id=session,request_id=req)
total=fail=0
def ck(label,ok):
    global total,fail
    total+=1;fail+=not bool(ok);print(label,"PASS" if ok else "FAIL")
async def main():
    m,entered,release,opened=scope["harness"]()
    hub=Hub()
    handler=next(x for x in ast.parse(P.read_text()).body if isinstance(x,ast.AsyncFunctionDef) and x.name=="websocket_endpoint")
    handler.decorator_list=[]
    env=dict(asyncio=asyncio,WebSocket=Wire,WebSocketDisconnect=Disconnect,mic=m,hub=hub,DEVICE="fixture",time=time)
    exec(compile(ast.Module(body=[handler],type_ignores=[]),str(P),"exec"),env)
    a=Wire();b=Wire()
    ta=asyncio.create_task(env["websocket_endpoint"](a));tb=asyncio.create_task(env["websocket_endpoint"](b))
    ck("two independent ready",(await a.next())["capture_protocol"]==1 and (await b.next())["capture_protocol"]==1)
    await a.rx.put(command("continuous","new","a1"))
    assert await asyncio.to_thread(entered.wait,2)
    await b.rx.put(command("off","retired","b1"))
    r=await b.next()
    ck("foreign busy receipt correlation",r==dict(event="mode_result",request_id="b1",session_id="retired",ok=False,mode="off"))
    release.set()
    r=await a.next()
    ck("owned start receipt",r==dict(event="mode_result",request_id="a1",session_id="new",ok=True,mode="continuous"))
    ck("one native stream substitute",len(opened)==1 and not opened[0].closed)
    await b.rx.put(None);await tb
    ck("foreign disconnect no stop",m.mode=="continuous")
    await a.rx.put(command("off","new","a2"))
    r=await a.next()
    ck("owned stop receipt",r==dict(event="mode_result",request_id="a2",session_id="new",ok=True,mode="off"))
    ck("stream closed",len(opened)==1 and opened[0].closed and m.stream is None and m.thread is None)
    await a.rx.put(None);await ta
    ck("connections cleaned",not hub.clients)
    m.stop()
asyncio.run(main())
print(f"RESULT {total-fail}/{total}")
raise SystemExit(bool(fail))
