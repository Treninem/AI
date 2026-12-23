import hashlib,sys,tempfile,threading,time
from pathlib import Path
import adapter
here=Path(__file__).resolve().parent
class Factory:
 def __init__(self):self.workers=[];self.calls=[];self.behavior='normal';self.peak=0
 def __call__(self,direction,mode,deadline):
  assert now()<deadline
  assert not any(w.proc.poll()is None for w in self.workers),'old process still alive'
  w=adapter.PipeWorker([sys.executable,'-I',str(here/'mock_worker.py'),'--direction',direction,'--mode',mode,'--model-sha',adapter.CATALOG[direction]['model_sha'],'--behavior',self.behavior])
  self.workers.append(w);self.calls.append((direction,mode));self.peak=max(self.peak,sum(x.proc.poll()is None for x in self.workers));return w
def now():return time.monotonic()
f=Factory();a=adapter.Adapter._test_only(f);status={}
def check(name,direction,text,mode='ordinary',want='ok',timeout=2000):
 before=len(f.calls);got=a.translate(direction,text,mode,timeout);assert got['status']==want,(name,got);status[name]=got['status']
 if want not in ('ok','protected_verified'):assert got['answer']is None
 assert not got['semantic_verified']
 return before,len(f.calls)
# Input validation and technical mode gating before any startup.
assert check('direction_invalid','de-fr','простой текст',want='input_unsupported')==(0,0)
assert check('direction_unhashable',[],'plain text',want='input_unsupported')==(0,0)
assert check('mode_invalid','ru-en','простой текст','segment',want='input_unsupported')==(0,0)
assert check('too_big','ru-en','x'*2001,want='input_unsupported')==(0,0)
assert check('bad_delimiter','ru-en','text `unclosed',want='input_unsupported')==(0,0)
assert check('technical_requires_opt_in','ru-en','Open DATA_01',want='technical_opt_in_required')==(0,0)
# Actual subprocess reuse and explicit switching.
assert check('ordinary_first','ru-en','простой текст')==(0,1)
assert check('ordinary_reuse','ru-en','другой текст')==(1,1)
assert check('direction_switch','en-ru','simple text')==(1,2)
assert check('protected_explicit','en-ru','Check DATA_01 and DATA_01','protected',want='protected_verified')==(2,3)
assert check('protected_abstention','en-ru','abstain DATA_01','protected',want='abstained')==(3,3)
assert check('tampered_claim_rejected','en-ru','tamper DATA_01','protected',want='protocol_error')==(3,3)
assert all(w.proc.poll()is not None for w in f.workers)
assert check('after_tamper_only_new_request_restarts','en-ru','simple text')==(3,4)
# Protocol failures, no silent fallback or serial retry.
assert check('wrong_request_id','en-ru','wrongid text',want='protocol_error')==(4,4)
assert check('invalid_json','en-ru','malformed text',want='protocol_error')==(4,5)
assert check('oversize_frame','en-ru','oversize text',want='protocol_error')==(5,6)
assert check('worker_exit','en-ru','exit text',want='protocol_error')==(6,7)
assert check('abstention_partial_rejected','en-ru','abstain_leak DATA_01','protected',want='protocol_error')==(7,8)
# Warm deadline and busy lock: real sleeping mock, never back-to-back automatic retry.
assert check('warm_start','ru-en','simple text')==(8,9)
results=[]
t=threading.Thread(target=lambda:results.append(a.translate('ru-en','slow text',timeout_ms=250)))
t.start();time.sleep(.06)
assert check('parallel_busy','ru-en','other text',want='busy')==(9,9)
t.join(3);assert results and results[0]['status']=='timeout'and results[0]['answer']is None
status['warm_timeout']=results[0]['status'];assert len(f.calls)==9
assert all(w.proc.poll()is not None for w in f.workers)
# Handshake mismatch fails closed and never attempts a second worker.
f.behavior='bad_hello';assert check('bad_hello','ru-en','plain text',want='protocol_error')==(9,10)
assert all(w.proc.poll()is not None for w in f.workers);assert a.close();assert f.peak==1
# Exact verifier only tiny synthetic files; actual model descriptor cannot open absent install.
with tempfile.TemporaryDirectory()as d:
 p=Path(d)/'data';p.write_bytes(b'abc')
 adapter.verify_file(p,hashlib.sha256(b'abc').hexdigest(),now()+1,size=3)
 try:adapter.verify_file(p,'0'*64,now()+1,size=3)
 except adapter.Unavailable:status['file_digest_reject']='worker_unavailable'
 else:raise AssertionError('digest mismatch accepted')
 real=adapter.Adapter(d);got=real.translate('ru-en','обычный текст');assert got['status']=='worker_unavailable'and got['answer']is None
 status['missing_approved_model']=got['status'];assert real.close()
print('PASS',len(status),'statuses',status,'starts',len(f.calls),'peak_alive',f.peak,'all_stopped',all(w.proc.poll()is not None for w in f.workers))
