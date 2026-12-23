"""Standalone DEV proof; not linked into TRENVOQ. Explicit local translator IPC."""
from __future__ import annotations
import hashlib,json,os,queue,subprocess,sys,sysconfig,threading,time,secrets
from pathlib import Path
import protect
MAX_FRAME=65536
MAX_INPUT_BYTES=8192
MAX_INPUT_CHARS=2000
MAX_OUTPUT_CHARS=4000
PROTOCOL=1
DIRECTIONS=('ru-en','en-ru')
MODES=('ordinary','protected')
MODEL_ORIGIN='Helsinki-NLP OPUS-MT / CTranslate2 INT8'
WORKER_SHA='a0cf4cfeb407330c1648894043681afed44c009f3f1b8e21c83cc925c06fa2ff'
GUARD_SHA='8cdaf7f5e2bff72c43dc1e7bf8852721f24d1b47427bfc513789e0b6428a6cce'
CONFIG_SHA='152eb448f1020eb55f90971d7b95f61896abee8415d555ca51ae7897ac0a0e68'
VOCAB_SHA='bf1812383ed402163a2ed1b553e175e7db96a54ed68b6c15566018fdf945ed99'
CATALOG={
 'ru-en':{'model_sha':'96804810a5bdecd5e118f6b67fb979025c10670cb4bad56f887511c4fb76cd89','archive_sha':'0dec3116acadd21b647cbcf8455a5bea22e5242e82633c7551e4c4767e799e83','source_blob':'5781b8215934ee03646a5935000a19f1233210f0','source_bytes':1080169,'target_blob':'ee65931d442b9dbb755f640edb9f31b78c7c27ef','target_bytes':802781},
 'en-ru':{'model_sha':'a2a719b92a1d7664497bcc655534cfb7345dfa44e91774fb831f3eeaf07a1d3d','archive_sha':'798027c7e4ae7ddf89fea13ce80de517b6726d7e710fa5a9b5a376316dbf1677','source_blob':'ee65931d442b9dbb755f640edb9f31b78c7c27ef','source_bytes':802781,'target_blob':'5781b8215934ee03646a5935000a19f1233210f0','target_bytes':1080169}
}
def now():return time.monotonic()
class ProtocolError(Exception):pass
class Unavailable(Exception):pass
def verify_file(path,wanted,deadline,*,size=None,git_blob=False):
 path=Path(path)
 if path.is_symlink()or not path.is_file():raise Unavailable('approved file missing or symlink')
 n=path.stat().st_size
 if size is not None and n!=size:raise Unavailable('approved file size mismatch')
 h=hashlib.sha1()if git_blob else hashlib.sha256()
 if git_blob:h.update(b'blob '+str(n).encode()+b'\0')
 with path.open('rb') as f:
  for chunk in iter(lambda:f.read(1024*1024),b''):
   if now()>deadline:raise TimeoutError('artifact verification deadline')
   h.update(chunk)
 if h.hexdigest()!=wanted:raise Unavailable('approved file digest mismatch')
def verify_install(root,direction,deadline):
 # Installer-approved only: fixed catalog exact file names and bytes; no arbitrary model paths.
 root=Path(root);base=root/direction;model=base/'model';spec=CATALOG[direction]
 for path in (root,base,model):
  if path.is_symlink()or not path.is_dir():raise Unavailable('approved direction directory missing or symlink')
 if {p.name for p in model.iterdir()}!={'model.bin','config.json','shared_vocabulary.json'}:raise Unavailable('unexpected model directory contents')
 verify_file(model/'model.bin',spec['model_sha'],deadline,size=81422197)
 verify_file(model/'config.json',CONFIG_SHA,deadline,size=221)
 verify_file(model/'shared_vocabulary.json',VOCAB_SHA,deadline,size=2300269)
 verify_file(base/'source.spm',spec['source_blob'],deadline,size=spec['source_bytes'],git_blob=True)
 verify_file(base/'target.spm',spec['target_blob'],deadline,size=spec['target_bytes'],git_blob=True)
 return model,base/'source.spm',base/'target.spm'
def make_factory(approved_root,threads=2):
 if not isinstance(threads,int)or not 1<=threads<=4:raise ValueError('threads')
 here=Path(__file__).resolve().parent
 def start(direction,mode,deadline):
  model,src,tgt=verify_install(Path(approved_root),direction,deadline)
  verify_file(here/'opus_worker.py',WORKER_SHA,deadline)
  verify_file(here/'protect.py',GUARD_SHA,deadline)
  if now()>=deadline:raise TimeoutError('startup deadline')
  # Explicit process, no shell/PATH lookup for executable, no caller-provided command.
  cmd=[sys.executable,'-I',str(here/'opus_worker.py'),'--direction',direction,'--mode',mode,'--model',str(model),'--source',str(src),'--target',str(tgt),'--model-sha',CATALOG[direction]['model_sha'],'--threads',str(threads)]
  if os.name=='nt':
   # CPython Windows venv launcher spawns a second process. Launch the native
   # base interpreter, isolated, with this exact venv's site-packages only.
   base=Path(sys._base_executable).resolve()
   site=Path(sysconfig.get_path('purelib')).resolve()
   if not base.is_file() or sys.prefix==sys.base_prefix or not site.is_relative_to(Path(sys.prefix).resolve()):
    raise Unavailable('Windows native venv interpreter not verified')
   bootstrap="import sys,runpy; sys.path.insert(0,sys.argv.pop(1)); sys.path.insert(0,str(__import__('pathlib').Path(sys.argv[1]).parent)); script=sys.argv.pop(1); sys.argv[0]=script; runpy.run_path(script,run_name='__main__')"
   # Remove duplicated interpreter argument; retain exact worker filename.
   cmd=[str(base),'-I','-c',bootstrap,str(site)]+cmd[2:]
  env={k:os.environ[k]for k in ('SYSTEMROOT','WINDIR','TEMP','TMP','PATH','LANG','LC_ALL','HOME','USERPROFILE')if k in os.environ}
  env.update({'OMP_NUM_THREADS':str(threads),'MKL_NUM_THREADS':str(threads),'OPENBLAS_NUM_THREADS':str(threads),'PYTHONIOENCODING':'utf-8'})
  return PipeWorker(cmd,env=env)
 return start
class PipeWorker:
 """Bounded framed stdin/stdout with reader/writer background threads.
 Works with Windows-style pipes without Unix select. No socket or network.
 """
 def __init__(self,cmd,env=None):
  self.proc=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,bufsize=0,shell=False,env=env)
  self.frames=queue.Queue(maxsize=2);self.bad=threading.Event();self.writer=None
  self.reader=threading.Thread(target=self._read,daemon=True);self.reader.start()
 def _read(self):
  try:
   while True:
    line=self.proc.stdout.readline(MAX_FRAME+1)
    if not line:self._put(None);return
    if len(line)>MAX_FRAME or not line.endswith(b'\n'):self.bad.set();self._put(None);return
    self._put(line)
  except (OSError,ValueError):self.bad.set();self._put(None)
 def _put(self,x):
  try:self.frames.put_nowait(x)
  except queue.Full:self.bad.set()
 def receive(self,deadline):
  remaining=deadline-now()
  if remaining<=0:raise TimeoutError('worker deadline')
  if self.bad.is_set():raise ProtocolError('worker frame invalid')
  try:line=self.frames.get(timeout=remaining)
  except queue.Empty:raise TimeoutError('worker deadline')
  if self.bad.is_set()or line is None:raise ProtocolError('worker closed or invalid frame')
  try:value=json.loads(line.decode('utf8'))
  except (UnicodeDecodeError,ValueError):raise ProtocolError('worker invalid JSON')
  if not isinstance(value,dict):raise ProtocolError('worker object expected')
  if self.writer is not None:
   self.writer.join(timeout=max(0,min(.1,deadline-now())))
   if self.writer.is_alive():raise ProtocolError('worker write unfinished')
  return value
 def send(self,value):
  if self.proc.poll()is not None or self.bad.is_set():raise ProtocolError('worker unavailable')
  if self.writer is not None and self.writer.is_alive():raise ProtocolError('previous write pending')
  if not self.frames.empty():raise ProtocolError('unsolicited worker frame')
  frame=json.dumps(value,ensure_ascii=False,separators=(',',':')).encode('utf8')+b'\n'
  if len(frame)>16384:raise ProtocolError('request frame too large')
  def write():
   try:
    # Raw nonbuffered pipe write can be partial.
    view=memoryview(frame)
    while view:
     n=self.proc.stdin.write(view)
     if n is None or n<=0:raise OSError('short pipe write')
     view=view[n:]
    self.proc.stdin.flush()
   except (OSError,ValueError):self.bad.set();self._put(None)
  self.writer=threading.Thread(target=write,daemon=True);self.writer.start()
 def stop(self):
  try:
   if self.proc.poll()is None:
    self.proc.terminate()
    try:self.proc.wait(timeout=.5)
    except subprocess.TimeoutExpired:self.proc.kill();self.proc.wait(timeout=1)
  except (OSError,subprocess.TimeoutExpired):return False
  if self.proc.poll()is None:return False
  for f in (self.proc.stdin,self.proc.stdout):
   try:f.close()
   except OSError:pass
  self.reader.join(timeout=.25)
  if self.writer is not None:self.writer.join(timeout=.25)
  return True
class Adapter:
 def __init__(self,approved_root,threads=2):
  self._setup(make_factory(approved_root,threads))
 def _setup(self,factory):
  self.factory=factory;self.worker=None;self.key=None;self.lock=threading.Lock()
 @classmethod
 def _test_only(cls,factory):
  # Explicit mock factory only for standalone test; not exposed as UI/API config.
  obj=cls.__new__(cls);obj._setup(factory);return obj
 def _stop(self):
  if self.worker is None:return True
  if not self.worker.stop():return False
  self.worker=None;self.key=None;return True
 def close(self):
  if not self.lock.acquire(blocking=False):return False
  try:return self._stop()
  finally:self.lock.release()
 @staticmethod
 def _result(direction,mode,status,answer=None,reason=None):
  return {'status':status,'answer':answer,'reason':reason,'direction':direction,'mode':mode,'origin':MODEL_ORIGIN,'model_sha256':CATALOG.get(direction,{}).get('model_sha') if isinstance(direction,str)else None,'semantic_verified':False}
 def translate(self,direction,text,mode='ordinary',timeout_ms=8000):
  if not isinstance(direction,str)or not isinstance(mode,str)or direction not in DIRECTIONS or mode not in MODES:return self._result(direction,mode,'input_unsupported',reason='explicit_direction_and_mode_required')
  if isinstance(timeout_ms,bool)or not isinstance(timeout_ms,int)or not 100<=timeout_ms<=15000:return self._result(direction,mode,'input_unsupported',reason='invalid_deadline')
  try:
   if not isinstance(text,str)or not text.strip()or len(text)>MAX_INPUT_CHARS or len(text.encode('utf8'))>MAX_INPUT_BYTES or '\0'in text:raise ValueError('input_size')
   spans=protect.extract(text)
  except (ValueError,UnicodeError)as e:return self._result(direction,mode,'input_unsupported',reason=str(e))
  if spans and mode=='ordinary':return self._result(direction,mode,'technical_opt_in_required',reason='protected_syntax_present')
  if not self.lock.acquire(blocking=False):return self._result(direction,mode,'busy',reason='one_request_at_a_time')
  deadline=now()+timeout_ms/1000;key=(direction,mode);model_sha=CATALOG[direction]['model_sha']
  try:
   if self.worker is not None and self.key!=key:
    if not self._stop():raise Unavailable('previous worker not stopped')
   if now()>=deadline:raise TimeoutError('deadline before startup')
   if self.worker is None:
    self.worker=self.factory(direction,mode,deadline)
    hello=self.worker.receive(deadline)
    if hello.get('type')!='ready'or hello.get('protocol')!=PROTOCOL or hello.get('direction')!=direction or hello.get('mode')!=mode or hello.get('model_sha256')!=model_sha or hello.get('compute_type') not in ('int8','int8_float32'):raise ProtocolError('worker identity mismatch')
    self.key=key
   request_id=secrets.token_hex(16)
   self.worker.send({'type':'translate','protocol':PROTOCOL,'id':request_id,'direction':direction,'mode':mode,'source':text})
   response=self.worker.receive(deadline)
   if any(response.get(k)!=v for k,v in {'type':'result','protocol':PROTOCOL,'id':request_id,'direction':direction,'mode':mode,'model_sha256':model_sha}.items()):raise ProtocolError('response identity mismatch')
   status=response.get('status');answer=response.get('answer');reason=response.get('reason')
   if status in ('abstained','input_unsupported'):
    if answer is not None:raise ProtocolError('error response exposed translation')
    allowed={'output_limit_or_empty','marker_missing_or_duplicate','marker_order_changed','unknown_or_modified_marker','protected_byte_parity_failed','empty_or_oversize_translation','input_size','input_token_budget','technical_opt_in_required','unsupported_source_size','unbalanced_code_delimiter','too_many_protected_spans','placeholder_collision'}
    if not isinstance(reason,str)or reason not in allowed:raise ProtocolError('unexpected worker reason')
    return self._result(direction,mode,status,reason=reason)
   expected='protected_verified'if spans else 'ok'
   if status!=expected or not isinstance(answer,str)or not answer.strip()or len(answer)>MAX_OUTPUT_CHARS or len(answer.encode('utf8'))>16384 or '\0'in answer:raise ProtocolError('invalid result status or body')
   if spans and not protect.parity(spans,answer):raise ProtocolError('protected byte parity failed')
   return self._result(direction,mode,status,answer=answer)
  except TimeoutError:
   stopped=self._stop();return self._result(direction,mode,'timeout'if stopped else 'worker_unavailable',reason='deadline_expired'if stopped else 'worker_failed_to_stop')
  except Unavailable as e:
   self._stop();return self._result(direction,mode,'worker_unavailable',reason=str(e)[:160])
  except (ProtocolError,OSError,ValueError,UnicodeError):
   stopped=self._stop();return self._result(direction,mode,'protocol_error'if stopped else 'worker_unavailable',reason='worker_response_rejected'if stopped else 'worker_failed_to_stop')
  finally:self.lock.release()
