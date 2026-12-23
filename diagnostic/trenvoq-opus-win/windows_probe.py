"""Actual isolated Windows CPU worker IPC qualification; no app/owner profile."""
import argparse,ctypes as C, ctypes.wintypes as W,hashlib,json,os,platform,sys,threading,time
from pathlib import Path
import adapter,protect
assert os.name=='nt' and C.sizeof(C.c_void_p)==8
K=C.WinDLL('kernel32',use_last_error=True);P=C.WinDLL('psapi',use_last_error=True)
SZ=C.c_size_t
class PMC(C.Structure):
 _fields_=[('cb',W.DWORD),('PageFaultCount',W.DWORD)]+[(s,SZ)for s in ('PeakWorkingSetSize','WorkingSetSize','QuotaPeakPagedPoolUsage','QuotaPagedPoolUsage','QuotaPeakNonPagedPoolUsage','QuotaNonPagedPoolUsage','PagefileUsage','PeakPagefileUsage','PrivateUsage')]
class PERF(C.Structure):
 _fields_=[('cb',W.DWORD)]+[(s,SZ)for s in ('CommitTotal','CommitLimit','CommitPeak','PhysicalTotal','PhysicalAvailable','SystemCache','KernelTotal','KernelPaged','KernelNonpaged','PageSize')]+[(s,W.DWORD)for s in ('HandleCount','ProcessCount','ThreadCount')]
K.OpenProcess.argtypes=[W.DWORD,W.BOOL,W.DWORD];K.OpenProcess.restype=W.HANDLE
K.CloseHandle.argtypes=[W.HANDLE];K.CloseHandle.restype=W.BOOL
P.GetProcessMemoryInfo.argtypes=[W.HANDLE,C.POINTER(PMC),W.DWORD];P.GetProcessMemoryInfo.restype=W.BOOL
P.GetPerformanceInfo.argtypes=[C.POINTER(PERF),W.DWORD];P.GetPerformanceInfo.restype=W.BOOL
def process(pid):
 h=K.OpenProcess(0x410,False,pid)
 if not h:return None
 try:
  x=PMC();x.cb=C.sizeof(x)
  if not P.GetProcessMemoryInfo(h,C.byref(x),x.cb):return None
  return {'working_set_bytes':x.WorkingSetSize,'peak_working_set_bytes':x.PeakWorkingSetSize,'private_bytes':x.PrivateUsage}
 finally:K.CloseHandle(h)
def system():
 x=PERF();x.cb=C.sizeof(x);assert P.GetPerformanceInfo(C.byref(x),x.cb)
 return {k:x.PageSize*getattr(x,v)for k,v in [('commit_bytes','CommitTotal'),('commit_limit_bytes','CommitLimit'),('physical_total_bytes','PhysicalTotal'),('physical_available_bytes','PhysicalAvailable')]}
def ms():return round(time.monotonic()*1000)
def write(path,obj):path.write_text(json.dumps(obj,ensure_ascii=False,indent=2),encoding='utf8')
def append(path,obj):
 with path.open('a',encoding='utf8')as f:f.write(json.dumps(obj,ensure_ascii=False)+'\n')
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--root',type=Path,required=True);ap.add_argument('--cases',type=Path,required=True);ap.add_argument('--out',type=Path,required=True);a=ap.parse_args();a.out.mkdir(exist_ok=True)
 cases=json.loads(a.cases.read_text(encoding='utf8'));assert len(cases)==20 and len({c['id']for c in cases})==20
 import ctranslate2,sentencepiece,importlib.metadata as md
 versions={k:md.version(k)for k in ('ctranslate2','sentencepiece','numpy','PyYAML','setuptools')}
 assert versions=={'ctranslate2':'4.8.0','sentencepiece':'0.2.1','numpy':'2.2.6','PyYAML':'6.0.2','setuptools':'80.9.0'}
 types=sorted(ctranslate2.get_supported_compute_types('cpu'));assert 'int8'in types or 'int8_float32'in types
 write(a.out/'environment.json',{'windows':platform.platform(),'native_x64':True,'python':sys.version,'versions':versions,'cpu_compute_types':types,'logical_cpu':os.cpu_count(),'threads':min(4,os.cpu_count()or 1),'system_initial':system(),'cases_sha256':hashlib.sha256(a.cases.read_bytes()).hexdigest()})
 # Use the actual reference IPC adapter, only wrap factory for test telemetry.
 workers=[];starts=[];peak=0;observations=[];stop=threading.Event()
 orig=adapter.make_factory(a.root,min(4,os.cpu_count()or 1))
 def start(d,m,deadline):
  nonlocal peak
  assert not any(w.proc.poll()is None for w in workers),'worker overlap'
  w=orig(d,m,deadline);workers.append(w);starts.append({'pid':w.proc.pid,'direction':d,'mode':m,'time_ms':ms()})
  peak=max(peak,sum(w.proc.poll()is None for w in workers));return w
 app=adapter.Adapter._test_only(start)
 def sample():
  while not stop.is_set():
   try:
    active=[w.proc.pid for w in list(workers)if w.proc.poll()is None]
    observations.append({'time_ms':ms(),'adapter_process':process(os.getpid()),'workers':[{'pid':pid,'memory':process(pid)}for pid in active],'system':system()})
   except Exception as e:observations.append({'sample_error':type(e).__name__})
   stop.wait(.025)
 sampler=threading.Thread(target=sample,daemon=True);sampler.start()
 rows=[];retired=[];cancels=[]
 try:
  for direction in adapter.DIRECTIONS:
   for c in [c for c in cases if c['direction']==direction]:
    before=len(starts);old=app.worker;t=ms();spans=protect.extract(c['text']);assert bool(spans)==(c['mode']=='protected')
    result=app.translate(direction,c['text'],c['mode'],timeout_ms=15000)
    row={**c,**result,'elapsed_ms':ms()-t,'starts_before':before,'starts_after':len(starts),'pid':app.worker.proc.pid if app.worker else None,'cold_or_switch':before!=len(starts),'prior_worker_retired':old is None or old is app.worker or old.proc.poll()is not None,'span_parity':protect.parity(spans,result['answer'])if spans and result['answer']else None}
    append(a.out/'rows.jsonl',row);rows.append(row)
    assert row['prior_worker_retired'] and len(starts)-before<=1 and not result['semantic_verified']
    assert result['status'] in (('protected_verified','abstained')if spans else ('ok',)),row
    assert (result['answer']is None)==(result['status']=='abstained')
    if spans and result['answer']:assert row['span_parity']
   # Real warm inference, 100ms deadline deliberately shorter than long translation.
   # Not UI Stop; if actual inference unusually fast, record deadline not exercised.
   w=app.worker;assert w is not None and w.proc.poll()is None
   before=len(starts);t=ms()
   text=('На берегу реки растут высокие деревья, а на другом берегу видна небольшая деревня. 'if direction=='ru-en'else 'The children explored the forest and collected fallen leaves before returning to their school. ')*18
   r=app.translate(direction,text,'protected',timeout_ms=100)
   cancel={'direction':direction,'elapsed_ms':ms()-t,'status':r['status'],'worker_pid':w.proc.pid,'worker_exited':w.proc.poll()is not None,'no_retry':len(starts)==before,'answer_exposed':r['answer']is not None}
   cancels.append(cancel);append(a.out/'deadline.jsonl',cancel)
   assert r['status']=='timeout' and cancel['worker_exited'] and cancel['no_retry'] and not cancel['answer_exposed'],cancel
   t=ms();assert app.close();retired.append({'direction':direction,'close_ms':ms()-t,'all_retired':all(w.proc.poll()is not None for w in workers)})
 finally:
  closed=app.close();stop.set();sampler.join(timeout=3)
  for o in observations:append(a.out/'memory.jsonl',o)
  write(a.out/'summary.json',{'rows':len(rows),'starts':starts,'peak_alive':peak,'all_retired':all(w.proc.poll()is not None for w in workers) and closed,'retirement':retired,'deadline':cancels,'sample_count':len(observations),'system_final':system(),'limitations':'Windows hosted, not 4GB whole OS or owner PC. Deadline cancellation, not asynchronous UI Stop. Native base CPython process, no network by module code; not OS enforced sandbox.'})
 assert len(rows)==20 and len(starts)==4 and peak==1 and all(w.proc.poll()is not None for w in workers)
 assert len(cancels)==2 and all(r['all_retired']for r in retired)
 assert observations and any(o.get('workers')for o in observations) and not any('sample_error'in o for o in observations)
if __name__=='__main__':main()
