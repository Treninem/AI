#!/usr/bin/env python3
"""Windows-hosted raw pinned model DEV; not Godot or owner PC. No answer execution."""
import ctypes as C
from ctypes import wintypes as W
import hashlib, http.client, json, os, platform, secrets, socket, statistics, struct, subprocess, sys, tempfile, threading, time, zipfile
from pathlib import Path, PurePosixPath

PORT=18907
HOST="127.0.0.1"
ALIAS="trenvoq-windows-raw-dev"
PIN={
 "old":("https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF/resolve/daeb8e2d528a760970442092f6bf1e55c3b659eb/Qwen3-1.7B-Q4_K_M.gguf",1282439264,"d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"),
 "coder":("https://huggingface.co/Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF/resolve/f86cb2c1fa58255f8052cc32aeede1b7482d4361/qwen2.5-coder-1.5b-instruct-q4_k_m.gguf",1117320768,"cc324af070c2ecbfd324a30884d2f951a7ff756aba85cb811a6ec436933bb046"),
 "engine":("https://github.com/ggml-org/llama.cpp/releases/download/b13368/llama-b13368-bin-win-cpu-x64.zip",27446602,"6ddc1b22f4d41c191097cb1474e6ccc64d76f006c2b178cb04c61e64cddc103f")
}
SYSTEM="Ты локальный помощник. Ответь на последнюю просьбу по-русски кратко и точно. Если просят только код, верни только код. Инструментов нет; не утверждай, что что-либо запустил, сохранил или изменил."
# Frozen new independent DEV questions. Each model sees exactly this order in
# separate stateless requests. Code is returned only, never executed or parsed as commands.
ROWS=(
 ("W01","chat","Пожелай удачного похода в горы одной спокойной фразой."),
 ("W02","code","Только код Python: функция odd_count(xs), возвращающая количество нечётных целых чисел списка."),
 ("W03","fact","Как называется единица электрического сопротивления? Ответ одним словом."),
 ("W04","code","Только код Python: функция nonempty(s), возвращающая True, если строка содержит хотя бы один непробельный символ."),
 ("W05","code","Только SQL-запрос: из таблицы books выбрать title и year для строк с year не меньше 2000, отсортировать year по возрастанию."),
 ("W06","language","Исправь только орфографическую ошибку в предложении: «Мы подошли к станцыи.»"),
 ("W07","code","Только код Python: функция swap_pair(p), возвращающая кортеж из двух элементов p в обратном порядке."),
 ("W08","logic","В коробке 4 красных и 6 синих карандашей. Сколько всего карандашей? Ответ числом.")
)
ORDER=("old_a","coder","old_b")
def fail(s): raise RuntimeError(s)
def need(x,s):
 if not x: fail(s)
def sha_file(p):
 h=hashlib.sha256()
 with p.open("rb") as f:
  for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
 return h.hexdigest()
def obj_sha(x):return hashlib.sha256(json.dumps(x,ensure_ascii=False,sort_keys=True,separators=(",",":")).encode()).hexdigest()
def write(p,x):
 with p.open("x",encoding="utf-8",newline="\n") as f:json.dump(x,f,ensure_ascii=False,indent=2)
def ms(t):return round(t*1000)
def now():return time.monotonic()
def fetch(key,dest):
 url,size,sha=PIN[key];part=dest.with_suffix(dest.suffix+".part")
 # Fixed public URLs only. Bounded transfer, no credentials. Never use partial bytes.
 curl=Path(os.environ["SystemRoot"])/"System32"/"curl.exe";need(curl.is_file(),"system curl unavailable")
 subprocess.run([str(curl),"--http1.1","--fail","--location","--silent","--show-error","--retry","4","--retry-delay","2","--retry-max-time","900","--connect-timeout","20","--max-time","900","-C","-","-o",str(part),url],check=True,timeout=1850)
 need(part.stat().st_size==size and sha_file(part)==sha,"pinned transfer mismatch "+key)
 need(not dest.exists(),"destination unexpectedly exists")
 part.rename(dest)
 return {"bytes":size,"sha256":sha,"revision_url":url}
def unpack(archive,root):
 root.mkdir();seen=set();hashes={};total=0
 with zipfile.ZipFile(archive) as z:
  for entry in z.infolist():
   name=entry.filename;path=PurePosixPath(name)
   need(name and "\\" not in name and not path.is_absolute() and all(x not in ("",".","..") and ":" not in x and not x.endswith((" ",".")) for x in path.parts),"unsafe ZIP path")
   need(all(x.split(".")[0].casefold() not in ("con","prn","aux","nul",*("com"+str(i) for i in range(1,10)),*("lpt"+str(i) for i in range(1,10))) for x in path.parts),"ZIP reserved device name")
   folded=str(path).casefold();need(folded not in seen,"ZIP case collision");seen.add(folded)
   need((entry.external_attr>>16)&0o170000!=0o120000,"ZIP symlink")
   if entry.is_dir():continue
   total+=entry.file_size;need(total<=400*1024*1024,"oversized archive expansion")
   dest=root.joinpath(*path.parts);dest.parent.mkdir(parents=True,exist_ok=True)
   h=hashlib.sha256()
   with z.open(entry) as src,dest.open("xb") as out:
    for b in iter(lambda:src.read(1024*1024),b""):h.update(b);out.write(b)
   need(dest.stat().st_size==entry.file_size and sha_file(dest)==h.hexdigest(),"verified archive extraction mismatch")
   hashes[str(path)]=h.hexdigest()
 engines=[root.joinpath(*PurePosixPath(n).parts) for n in hashes if PurePosixPath(n).name.casefold()=="llama-server.exe"]
 need(len(engines)==1,"expected one Windows executable")
 return engines[0],hashes

class TCP4(C.Structure):
 _fields_=[(x,W.DWORD) for x in ("state","local_addr","local_port","remote_addr","remote_port","pid")]
class TCP6(C.Structure):
 _fields_=[("local_addr",C.c_ubyte*16),("local_scope",W.DWORD),("local_port",W.DWORD),("remote_addr",C.c_ubyte*16),("remote_scope",W.DWORD),("remote_port",W.DWORD),("state",W.DWORD),("pid",W.DWORD)]
class PMEM(C.Structure):
 _fields_=[("cb",W.DWORD),("PageFaultCount",W.DWORD)]+[(x,C.c_size_t) for x in ("PeakWorkingSetSize","WorkingSetSize","QuotaPeakPagedPoolUsage","QuotaPagedPoolUsage","QuotaPeakNonPagedPoolUsage","QuotaNonPagedPoolUsage","PagefileUsage","PeakPagefileUsage","PrivateUsage")]
class PERF(C.Structure):
 _fields_=[("cb",W.DWORD)]+[(x,C.c_size_t) for x in ("CommitTotal","CommitLimit","CommitPeak","PhysicalTotal","PhysicalAvailable","SystemCache","KernelTotal","KernelPaged","KernelNonpaged","PageSize")]+[(x,W.DWORD) for x in ("HandleCount","ProcessCount","ThreadCount")]
class ENTRY(C.Structure):
 _fields_=[("dwSize",W.DWORD),("cntUsage",W.DWORD),("th32ProcessID",W.DWORD),("th32DefaultHeapID",C.c_size_t),("th32ModuleID",W.DWORD),("cntThreads",W.DWORD),("th32ParentProcessID",W.DWORD),("pcPriClassBase",W.LONG),("dwFlags",W.DWORD),("szExeFile",W.WCHAR*260)]

class Win:
 def __init__(self):
  self.k=C.WinDLL("kernel32",use_last_error=True);self.p=C.WinDLL("psapi",use_last_error=True);self.t=C.WinDLL("iphlpapi",use_last_error=True)
  def api(d,n,restype,*args):
   f=getattr(d,n);f.argtypes=args;f.restype=restype;return f
  self.tcp=api(self.t,"GetExtendedTcpTable",W.DWORD,C.c_void_p,C.POINTER(W.DWORD),W.BOOL,W.ULONG,C.c_int,W.ULONG)
  self.pid=api(self.k,"GetProcessId",W.DWORD,W.HANDLE)
  self.image=api(self.k,"QueryFullProcessImageNameW",W.BOOL,W.HANDLE,W.DWORD,W.LPWSTR,C.POINTER(W.DWORD))
  self.wait=api(self.k,"WaitForSingleObject",W.DWORD,W.HANDLE,W.DWORD)
  self.close=api(self.k,"CloseHandle",W.BOOL,W.HANDLE)
  self.mem=api(self.p,"GetProcessMemoryInfo",W.BOOL,W.HANDLE,C.POINTER(PMEM),W.DWORD)
  self.perf=api(self.p,"GetPerformanceInfo",W.BOOL,C.POINTER(PERF),W.DWORD)
  self.snapshot=api(self.k,"CreateToolhelp32Snapshot",W.HANDLE,W.DWORD,W.DWORD)
  self.first=api(self.k,"Process32FirstW",W.BOOL,W.HANDLE,C.POINTER(ENTRY))
  self.next=api(self.k,"Process32NextW",W.BOOL,W.HANDLE,C.POINTER(ENTRY))
 def pids(self):
  h=self.snapshot(2,0);need(h not in (None,C.c_void_p(-1).value),"process snapshot unavailable")
  out=[]
  try:
   e=ENTRY();e.dwSize=C.sizeof(e);need(self.first(h,C.byref(e)),"process enumeration unavailable")
   while True:
    if e.szExeFile.casefold()=="llama-server.exe":out.append(int(e.th32ProcessID))
    if not self.next(h,C.byref(e)):
     need(C.get_last_error()==18,"process enumeration incomplete");break
  finally:self.close(h)
  return sorted(out)
 def tcp_rows(self):
  rows=[]
  for family,typ in ((2,TCP4),(23,TCP6)):
   n=W.DWORD(0);rc=self.tcp(None,C.byref(n),False,family,5,0)
   need(rc in (0,122) and 4<=n.value<=16*1024*1024,"TCP table size unavailable")
   for _ in range(3):
    b=C.create_string_buffer(n.value);rc=self.tcp(b,C.byref(n),False,family,5,0)
    if rc!=122:break
   need(rc==0,"TCP owner table unavailable")
   count=struct.unpack_from("<I",b.raw)[0];need(4+count*C.sizeof(typ)<=len(b),"TCP owner table malformed")
   for i in range(count):
    r=typ.from_buffer_copy(b,4+i*C.sizeof(typ));port=socket.ntohs(r.local_port&65535)
    addr=socket.inet_ntop(socket.AF_INET,struct.pack("<I",r.local_addr)) if family==2 else socket.inet_ntop(socket.AF_INET6,bytes(r.local_addr))
    rows.append((family,addr,port,int(r.state),int(r.pid)))
  return rows
 def free_port(self):
  return not any(x[2]==PORT and (x[3]==2 or x[4]!=0) for x in self.tcp_rows())
 def listener(self,pid):
  rows=self.tcp_rows()
  # Exactly one listening owner, no wildcard or IPv6 listener on port,
  # and no second listener belonging to this child.
  return [x for x in rows if x[3]==2 and (x[2]==PORT or x[4]==pid)]==[(2,HOST,PORT,2,pid)]
 def proc_identity(self,p,exe):
  h=int(p._handle);path=C.create_unicode_buffer(32768);n=W.DWORD(len(path))
  need(self.pid(h)==p.pid and self.wait(h,0)==258 and self.image(h,0,path,C.byref(n)),"owned handle not live")
  need(os.path.normcase(os.path.realpath(path.value))==os.path.normcase(str(exe.resolve())),"owned image mismatch")
  return h
 def memory(self,h=None):
  p=PERF();p.cb=C.sizeof(p);need(self.perf(C.byref(p),p.cb),"host memory unavailable")
  result={k:int(getattr(p,k)*p.PageSize) for k in ("CommitTotal","CommitLimit","CommitPeak","PhysicalTotal","PhysicalAvailable")}
  if h is not None:
   m=PMEM();m.cb=C.sizeof(m)
   if self.mem(h,C.byref(m),m.cb):result.update({k:int(getattr(m,k)) for k in ("WorkingSetSize","PeakWorkingSetSize","PrivateUsage","PagefileUsage","PeakPagefileUsage")})
  return result

def request(path,key,payload=None,timeout=60,expected=200):
 need(path in ("/health","/v1/models","/apply-template","/v1/chat/completions"),"unsupported request")
 conn=http.client.HTTPConnection(HOST,PORT,timeout=timeout)
 try:
  body=None if payload is None else json.dumps(payload,ensure_ascii=False).encode("utf-8")
  conn.request("GET" if payload is None else "POST",path,body=body,headers={"Authorization":"Bearer "+key,"Content-Type":"application/json","Connection":"close"})
  r=conn.getresponse();data=r.read(1024*1024+1)
  need(r.status==expected and len(data)<=1024*1024,"unexpected HTTP status or length")
  return json.loads(data) if expected==200 else {}
 finally:conn.close()

def engine_env(exe):
 env={k:os.environ[k] for k in ("SystemRoot","WINDIR","TEMP","TMP","USERPROFILE","LOCALAPPDATA","APPDATA") if k in os.environ}
 env["PATH"]=str(exe.parent)+os.pathsep+str(Path(os.environ["SystemRoot"])/"System32")
 return env

def block(win,name,model,exe,hashes,root,out,previous_stop_start):
 summary={"block":name,"expected_rows":len(ROWS),"complete":False,"rows":0};rows=[];first_finished=None;samples=[];sample_errors=[];stop=threading.Event()
 proc=None;thread=None;t0=now()
 try:
  # No startup if prior owned process/listener remains, or any other
  # llama-server.exe process exists on this dedicated disposable runner.
  need(win.free_port() and not win.pids(),"prior listener/process not clear")
  preverify=now();need(sha_file(model)==PIN["coder" if name=="coder" else "old"][2],"model changed")
  for path,digest in hashes.items():
   candidate=root/"engine"/Path(path);need(sha_file(candidate)==digest,"engine package member changed")
  summary["verify_ms"]=ms(now()-preverify);summary["host_before"]=win.memory()
  key=secrets.token_urlsafe(32)
  flags=["-m",str(model),"--host",HOST,"--port",str(PORT),"--ctx-size","4096","--parallel","1","--threads","4","--threads-batch","4","--batch-size","64","--ubatch-size","32","--alias",ALIAS,"--jinja","--n-gpu-layers","0","--api-key",key]
  with (root/(name+"-private-engine.log")).open("xb") as log:
   started=now()
   env=engine_env(exe)
   proc=subprocess.Popen([str(exe),*flags],cwd=exe.parent,env=env,stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT,creationflags=subprocess.CREATE_NO_WINDOW,shell=False)
   handle=win.proc_identity(proc,exe);summary["pid"]=proc.pid
   def sample():
    while not stop.is_set():
     try:samples.append({"at_ms":ms(now()-started),**win.memory(handle)})
     except Exception as e:sample_errors.append(type(e).__name__)
     stop.wait(.2)
   thread=threading.Thread(target=sample,daemon=True);thread.start()
   while now()-started<120:
    need(proc.poll() is None,"engine exited during load")
    if win.listener(proc.pid):
     try:
      if request("/health",key,timeout=1).get("status")=="ok":break
     except (OSError,ValueError,RuntimeError,http.client.HTTPException):pass
    time.sleep(.15)
   else:fail("engine load timeout")
   ready=now();need(win.pids()==[proc.pid] and win.listener(proc.pid),"single owned listener not verified")
   request("/v1/models",secrets.token_urlsafe(32),timeout=4,expected=401)
   models=request("/v1/models",key,timeout=4)
   need([m.get("id") for m in models.get("data",[])]==[ALIAS],"model alias mismatch")
   template=request("/apply-template",key,{"messages":[{"role":"system","content":SYSTEM},{"role":"user","content":"Проверка формата."}],"add_generation_prompt":True,"reasoning_effort":"none"},timeout=8)
   need(isinstance(template.get("prompt"),str) and template["prompt"],"empty template")
   summary.update({"startup_ms":ms(ready-started),"preverify_to_ready_ms":ms(ready-t0),"switch_stop_start_to_ready_ms":None if previous_stop_start is None else ms(ready-previous_stop_start),"template_sha256":hashlib.sha256(template["prompt"].encode()).hexdigest(),"listener_verified":True,"unauthenticated_refused":True,"single_process_verified":True})
   with (out/(name+"-rows.jsonl")).open("x",encoding="utf-8",newline="\n") as fp:
    for rid,category,query in ROWS:
     need(proc.poll() is None and win.listener(proc.pid) and win.pids()==[proc.pid],"owned process/listener changed")
     messages=[{"role":"system","content":SYSTEM},{"role":"user","content":query}]
     payload={"model":ALIAS,"messages":messages,"temperature":.2,"max_tokens":128,"reasoning_effort":"none","seed":418,"stream":False}
     t=now()
     try:
      ans=request("/v1/chat/completions",key,payload,timeout=75);choice=ans["choices"][0];msg=choice["message"];text=msg.get("content") or ""
      need(isinstance(text,str) and text.strip() and proc.poll() is None and win.listener(proc.pid),"empty answer or changed owner")
      rec={"id":rid,"category":category,"answer":text,"ok":True,"elapsed_ms":ms(now()-t),"usage":ans.get("usage",{}),"finish_reason":choice.get("finish_reason"),"timings":ans.get("timings",{}),"payload_sha256":obj_sha(payload)}
     except Exception as e:rec={"id":rid,"category":category,"ok":False,"elapsed_ms":ms(now()-t),"error_type":type(e).__name__}
     if first_finished is None:first_finished=now()
     rows.append(rec);fp.write(json.dumps(rec,ensure_ascii=False)+"\n");fp.flush()
     print(name,rid,rec["ok"],rec["elapsed_ms"],flush=True)
     need(rec["ok"],"response failed; subsequent rows unrun")
   summary.update({"complete":True,"rows":len(rows),"first_reply_ms":rows[0]["elapsed_ms"],"startup_plus_first_ms":ms(first_finished-started),"switch_stop_start_to_first_reply_ms":None if previous_stop_start is None else ms(first_finished-previous_stop_start),"warm_median_ms":statistics.median(r["elapsed_ms"] for r in rows[1:]),"host_ready_or_after":win.memory(handle)})
 except Exception as e:
  summary.update({"complete":False,"rows":len(rows),"error_type":type(e).__name__})
  raise
 finally:
  stop.set()
  if thread:thread.join(3)
  stop_start=now()
  try:
   if proc is not None:
    if proc.poll() is None:proc.terminate() # CPython Windows exact child handle, never PID lookup/kill
    proc.wait(timeout=15)
    need(win.wait(int(proc._handle),0)==0,"owned process handle did not signal")
    summary["owned_handle_signalled"]=True
   deadline=now()+10
   while now()<deadline and (not win.free_port() or win.pids()):time.sleep(.1)
   summary.update({"stop_ms":ms(now()-stop_start),"port_free":win.free_port(),"no_llama_process":not win.pids(),"host_after":win.memory()})
  except Exception as cleanup:
   summary.update({"complete":False,"cleanup_error_type":type(cleanup).__name__,"port_free":False,"no_llama_process":False})
  summary.update({"samples":len(samples),"sample_errors":len(sample_errors)})
  for k in ("WorkingSetSize","PeakWorkingSetSize","PrivateUsage","PeakPagefileUsage","CommitTotal"):
   vals=[m[k] for m in samples if k in m];summary["max_"+k]=max(vals) if vals else None
  vals=[m["PhysicalAvailable"] for m in samples];summary["min_PhysicalAvailable"]=min(vals) if vals else None
  write(out/(name+"-memory.json"),samples);write(out/(name+"-summary.json"),summary)
  need(summary["port_free"] and summary["no_llama_process"] and (proc is None or summary.get("owned_handle_signalled")),"cleanup not proved; next model forbidden")
  if summary["complete"]:need(not sample_errors and all(summary["max_"+k] is not None for k in ("WorkingSetSize","PeakWorkingSetSize","PrivateUsage","PeakPagefileUsage","CommitTotal")) and summary["min_PhysicalAvailable"] is not None,"memory measurement incomplete")
 return stop_start

def main():
 need(os.name=="nt" and os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("TRENVOQ_RAW_SWITCH_FIXTURE")=="synthetic-windows-raw-only","wrong disposable environment")
 need(platform.machine().lower() in ("amd64","x86_64") and (os.cpu_count() or 0)>=4,"CPU architecture/threads mismatch")
 runner=Path(os.environ["RUNNER_TEMP"]).resolve();out=runner/"trenvoq-windows-raw-results";out.mkdir(exist_ok=False)
 root=Path(tempfile.mkdtemp(prefix="trenvoq-windows-raw-",dir=runner))
 win=Win();need(win.free_port() and not win.pids(),"initial process/listener not free")
 need(__import__("shutil").disk_usage(root).free>=6*1024**3,"insufficient disk headroom")
 meta={}
 for key in ("old","coder","engine"):
  dest=root/(key+(".zip" if key=="engine" else ".gguf"));meta[key]=fetch(key,dest)
  if key!="engine":
   with dest.open("rb") as f:need(f.read(4)==b"GGUF","GGUF magic missing")
  write(out/(key+"-transfer.json"),meta[key])
 exe,hashes=unpack(root/"engine.zip",root/"engine")
 exe_sha=sha_file(exe);need(hashes[exe.relative_to(root/"engine").as_posix()]==exe_sha,"exe member mismatch")
 version=subprocess.run([str(exe),"--version"],cwd=exe.parent,env=engine_env(exe),capture_output=True,timeout=20,check=True)
 ver=(version.stdout+version.stderr).decode("utf-8","replace")[:2000]
 need("13368" in ver and "7b923e6" in ver.lower(),"engine version/commit mismatch")
 need(win.free_port() and not win.pids(),"version process still present")
 write(out/"config.json",{"engine_exe_sha256_from_pinned_archive":exe_sha,"engine_member_hashes":hashes,"version":ver,"official_archive_pin":PIN["engine"],"model_pins":{k:PIN[k] for k in ("old","coder")},"threads":4,"context":4096,"parallel":1,"batch":64,"ubatch":32,"seed":418,"temperature":.2,"max_tokens":128,"host":platform.platform(),"logical_cpus":os.cpu_count(),"host_initial":win.memory(),"fixture_rows":len(ROWS),"rows_sha256":obj_sha(ROWS),"order":ORDER,"raw_only":True,"not_owner_installed_engine":True,"windows4gb_not_tested":True,"os_cache_uncontrolled":True,"descendant_containment_not_proven":True})
 previous=None
 for name in ORDER:previous=block(win,name,root/("coder.gguf" if name=="coder" else "old.gguf"),exe,hashes,root,out,previous)
 write(out/"completion.json",{"blocks_complete":3,"answers":3*len(ROWS),"raw_only":True,"no_execution":True,"all_owned_processes_exited":True,"all_ports_free":True,"one_owned_model_at_time":True,"no_model_artifact":True,"app_activation":False})
 print("WINDOWS_RAW_MODEL_SWITCH_PASS blocks=3 answers=24 no_app_activation=true",flush=True)
if __name__=="__main__":main()
