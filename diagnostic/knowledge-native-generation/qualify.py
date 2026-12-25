"""Portable preflight OR explicitly authorized disposable Windows fixture.
No native operation during --preflight. No engine/model/network/artifact upload.
"""
from pathlib import Path
import ast,base64,hashlib,json,os,sys,platform,time,uuid,multiprocessing as mp,stat,atexit
BASE=Path(__file__).resolve().parent
A='user://knowledge-staging-fixture/records.jsonl'
B='user://knowledge-staging-fixture/other.txt'
def sha(b):return hashlib.sha256(b).hexdigest()
def need(v,reason):
 if not v:raise AssertionError(reason)
def load_artifacts():
 pins=json.loads((BASE/'artifact-pins.json').read_text(encoding='utf-8'))
 artifacts={name:(BASE/'artifacts'/f'{name}.json').read_bytes() for name in pins}
 need(set(pins)=={'A-v1','A-v2','B-v1'},'fixture set')
 for name,pin in pins.items():
  raw=artifacts[name];need(sha(raw)==pin['artifact_sha256'],'artifact hash')
  j=json.loads(raw);q=j['capture']['projection'];c=j['capture']
  need(j['source']==pin['source'] and j['revision']==pin['revision'] and j['independent_input_sha256']==pin['source_sha256'],'artifact binding')
  need(sha(c['text'].encode())==pin['source_sha256'] and c['source_bytes_sha256']==pin['source_sha256'],'input SHA')
  need(j['godot_result']['ok'] is False and j['godot_result']['durable'] is False,'not durable')
  for kind in ['normalized','structured']:
   wire=base64.b64decode(q[kind+'_wire_b64'],validate=True)
   rows=[json.loads(line) for line in wire.splitlines()]
   need(rows==q[kind],'exact wire projection')
  need(len(q['normalized'])==(1 if name=='B-v1' else 2) and len(q['structured'])==(0 if name=='B-v1' else 2),'fixture row counts')
 return pins,artifacts
def preflight():
 # AST parse only, does not import candidate modules or call Win32.
 pins=json.loads((BASE/'SOURCE-PINS.json').read_text(encoding='utf-8'))
 for relative,digest in pins.items():
  p=BASE/relative
  need(p.resolve().is_relative_to(BASE.resolve()) and sha(p.read_bytes())==digest,'source pin '+relative)
 for name in ['native.py','win_protocol.py','bridge_win.py','qualify.py']:
  ast.parse((BASE/name).read_text(encoding='utf-8'),filename=name)
 native=(BASE/'native.py').read_bytes()
 need(sha(native)=='b3efdaa44592261bbb00c0025aac834003a6c47d1c84f08eca937b9763527f65','exact native source')
 s=(BASE/'bridge_win.py').read_text(encoding='utf-8')
 need('from win_protocol import *' in s and 'protocol_base' not in s and 'os.rename(' not in s and 'os.replace(' not in s and 'fsync_dir(' not in s,'no POSIX bypass')
 load_artifacts()
 print(json.dumps({'status':'PORTABLE_SOURCE_AND_WIRE_PREFLIGHT_PASS','native_execution':False,'native_abi_qualified':False,'owner_authorized':False},sort_keys=True),flush=True)
def native_guard():
 need(os.name=='nt' and sys.maxsize>2**32,'Windows x64 only')
 need(sys.getwindowsversion().build==20348,'Windows Server 2022 build20348 only')
 need(os.environ.get('RUNNER_ENVIRONMENT')=='github-hosted' and os.environ.get('GITHUB_ACTIONS')=='true','disposable hosted runner only')
 need(os.environ.get('GITHUB_REPOSITORY')=='Treninem/AI' and os.environ.get('GITHUB_REF')=='refs/heads/work/trenvoq-knowledge-native-generation-probe-r4','exact scope')
 need(os.environ.get('TQ_KNOWLEDGE_NATIVE_DIAGNOSTIC_APPROVED')=='1','explicit fixture approval')
 need(os.environ.get('RUNNER_TEMP'),'runner temp required')
def snapshot(root):
 out={}
 for directory,dirs,files in os.walk(root,followlinks=False):
  # Don't traverse symlink/junction/reparse points, even inside fixture.
  dirs[:]=[d for d in dirs if not (getattr((Path(directory)/d).lstat(),'st_file_attributes',0)&0x400)]
  for name in files:
   p=Path(directory)/name;s=p.lstat()
   if getattr(s,'st_file_attributes',0)&0x400:
    out[str(p.relative_to(root))]=['reparse',s.st_size,s.st_mtime_ns];continue
   if stat.S_ISREG(s.st_mode):out[str(p.relative_to(root))]=[sha(p.read_bytes()),s.st_size,s.st_mtime_ns]
 return out
def worker(root,pins,expected,epoch,proposal,start,ready,q,hold=None):
 from bridge_win import attach,publish_lane,current
 attach(root,pins)
 if hold=='pointer_after_move_before_flush':
  # Instrument exact native call only within synthetic child. No source edit.
  k=current().api.k;actual=k.MoveFileExW
  def hooked(src,dst,flags):
   result=actual(src,dst,flags)
   if result and Path(dst).name=='pointer.json':
    ready.set();time.sleep(60)
   return result
  k.MoveFileExW=hooked
 def checkpoint(phase):
  if phase==hold:ready.set();time.sleep(60)
 if start is not None:need(start.wait(10),'worker start')
 q.put(publish_lane(root,expected,epoch,proposal,checkpoint))
def reader(root,pins,token,history,ready,release,q):
 from bridge_win import attach,lookup_lane
 attach(root,pins)
 def checkpoint(phase):
  if phase=='reader_pinned':ready.set();need(release.wait(10),'reader release')
 q.put(lookup_lane(root,A,token,'маркер',history,checkpoint))
def locker(root,pins,ready,release,q):
 from bridge_win import attach,lease
 attach(root,pins)
 with lease(root,True):
  ready.set();need(release.wait(10),'lock release')
 q.put(True)
def native_tests():
 native_guard();preflight()
 import ctypes as C
 from native import (WinApi,NativeFixture,NativeError,OVERLAPPED,SECURITY_ATTRIBUTES,BY_HANDLE_FILE_INFORMATION,
   SID_AND_ATTRIBUTES,ACCESS_ALLOWED_ACE,ACE_HEADER,ACL_SIZE_INFORMATION,VOID,DWORD,READ_CONTROL,
   GENERIC_READ,FILE_SHARE_READ,SYSTEM_SID)
 from bridge_win import (initialize_lane,issue,revoke,publish_lane,lookup_lane,list_lane,slot_path,lane_manifest,
   pointer,lease,current,attach,Refuse,SHARD_CAP)
 # ABI size checks on actual native Python runtime; SDK documentation review remains separate.
 expect={OVERLAPPED:32,SECURITY_ATTRIBUTES:24,BY_HANDLE_FILE_INFORMATION:52,SID_AND_ATTRIBUTES:16,ACCESS_ALLOWED_ACE:12,ACE_HEADER:4,ACL_SIZE_INFORMATION:12}
 abi={typ.__name__:C.sizeof(typ) for typ in expect}
 need(all(C.sizeof(t)==v for t,v in expect.items()) and C.sizeof(DWORD)==4 and C.sizeof(C.c_void_p)==8,'ABI sizes')
 api=WinApi() # binds actual installed functions
 parent=Path(os.environ['RUNNER_TEMP']).absolute()/('trenvoq-knowledge-native-lane-'+uuid.uuid4().hex)
 parent.mkdir()
 pins,art=load_artifacts();ctx=mp.get_context('spawn');results=[];blocked=[];owned=[]
 def cleanup_owned():
  for child in owned:
   if child.is_alive():child.kill();child.join(5)
 atexit.register(cleanup_owned)
 def start_owned(child):
  child.start();owned.append(child)
 def add(id,**e):
  results.append({'id':id,**e});print('KN_NATIVE '+json.dumps(results[-1],ensure_ascii=False,sort_keys=True),flush=True)
 def no_write(root,call):
  before=snapshot(root);r=call();need(snapshot(root)==before,'read/denied operation mutated fixture')
  return r
 def must(r,status):
  need(r.get('status')==status,str(r))
  if not r.get('ok'):need(not r.get('results',r.get('records',[])),'partial output')
 def proposals(auth,names):return {pins[n]['source']:(art[n],auth['grants'][pins[n]['source']]['write_token']) for n in names}
 def fresh():
  return parent/('trenvoq-knowledge-generation-win-fixture-'+uuid.uuid4().hex)
 def seed():
  root=fresh();fp,boundary=initialize_lane(root)
  a=issue(root,[pins['A-v1'],pins['B-v1']])
  r=publish_lane(root,None,a['epoch'],proposals(a,['A-v1','B-v1']))
  must(r,'fixture_published_visibility_only')
  need(r['pointer_evidence']['power_loss_qualified'] is False,'power loss overclaim')
  return root,fp,r['pointer'],a,r
 def next_grant(root,history=False):return issue(root,[pins['A-v2']],history)
 def token(a,source=A):return a['grants'][source]['read_token']
 def finish(q,p):
  r=q.get(timeout=15);p.join(15);need(p.exitcode==0,'owned child exit')
  return r
 def kill(p):
  p.kill();p.join(10);need(p.exitcode not in (0,None),'owned child termination')
 def raw_wires(root,p,names):
  m=lane_manifest(root,p,[]);out=[]
  for n in names:
   j=json.loads(art[n]);source=j['source'];q=j['capture']['projection']
   for kind in ['normalized','structured']:
    expected=base64.b64decode(q[kind+'_wire_b64']);path=slot_path(root,p,source,kind)
    actual=path.read_bytes() if path.exists() else b''
    need(actual==expected and sha(actual)==m['sources'][source][kind]['sha256'],'exact committed wire')
    out.append({'fixture':n,'kind':kind,'bytes':len(actual),'sha256':sha(actual)})
  return out
 add('F00',abi=abi,root_scope='disposable_runner_temp',native_functions_bound=True,sdk_review_required=True)
 root,fp,p1,a,w=seed()
 # R3: no owner SID emitted; validate all new object kinds with strict protected DACL.
 adapter=current(root);from native import FILE_READ_ATTRIBUTES,FILE_SHARE_WRITE,FILE_SHARE_DELETE,identity
 for target,is_dir in [(root/'lock',False),(root/'generations',True),(slot_path(root,p1,A,'normalized'),False),(slot_path(root,p1,A,'normalized').parent,True)]:
  with adapter._open_checked(target,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=is_dir) as h:
   adapter.api.check_acl(h,adapter.sid,root=True)
 add('R3-F01-owner',fresh_objects=4,owner_matches_token_user=True,protected_dacl=True)
 # Distinct fixture: duplicate creation must not overwrite/repair an existing object.
 extra_root=fresh();_,_=initialize_lane(extra_root);extra=current(extra_root)
 with lease(extra_root,True):
  sample=extra_root/('pointer.'+uuid.uuid4().hex+'.tmp');extra.write_new(sample,b'fixture duplicate sentinel')
 # A whole-root snapshot includes the lock's first byte: never read it via
 # another handle during the exclusive LockFileEx lease. This fixture has
 # no children or concurrent writers, and both snapshots include the lock.
 def observe_duplicate_targets():
  found=[]
  for target,is_dir in [(sample,False),(extra_root/'generations',True)]:
   with extra._open_checked(target,READ_CONTROL|FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=is_dir) as h:
    info=extra.api.info(h);extra.api.check_acl(h,extra.sid,root=True)
    found.append((identity(info),int(info.ftLastWriteTime.dwHighDateTime),int(info.ftLastWriteTime.dwLowDateTime)))
  return found
 before=snapshot(extra_root);old_targets=observe_duplicate_targets()
 with lease(extra_root,True):
  for call in [lambda:extra.write_new(sample,b'other data'),lambda:extra.make_directory(extra_root/'generations')]:
   try:call();raise AssertionError('duplicate creation accepted')
   except NativeError as e:need(e.code in (80,183),'duplicate native error')
 need(snapshot(extra_root)==before,'duplicate creation wrote fixture')
 need(observe_duplicate_targets()==old_targets,'duplicate changed target identity or mtime')
 add('R3-F01-duplicate',file_and_directory_refused=True,unchanged=True,whole_fixture_snapshots_outside_lease=True)
 attach(root,fp)
 r=no_write(root,lambda:lookup_lane(root,A,token(a),'маркер'));must(r,'fixture_current_at_final_check')
 need(len(r['results'])==1 and 'первая версия' in r['results'][0]['excerpt'] and all('B-' not in x['path'] and not x['path'].endswith('A-structured.jsonl') for x in r['trace']),'selected only')
 listing=no_write(root,lambda:list_lane(root,{A:token(a)}));must(listing,'fixture_metadata_observed');need(len(listing['records'])==1 and all(not x['path'].endswith('.jsonl') for x in listing['trace']),'metadata-only')
 add('F01',wire=raw_wires(root,p1,['A-v1','B-v1']),read=r,listing=listing,publication=w)
 # Independent synthetic grant and CAS denials.
 a2=next_grant(root)
 r=no_write(root,lambda:publish_lane(root,p1,a2['epoch'],{A:(art['A-v1'],a2['grants'][A]['write_token'])}));must(r,'artifact_digest')
 wrong=no_write(root,lambda:publish_lane(root,p1,a2['epoch'],{A:(art['A-v2'],'wrong-token')}));must(wrong,'write_grant_denied')
 epoch=no_write(root,lambda:publish_lane(root,p1,a['epoch'],proposals(a2,['A-v2'])));must(epoch,'authorization_changed')
 deny=no_write(root,lambda:lookup_lane(root,B,token(a2),'маркер'));must(deny,'read_grant_denied')
 add('F02a',stale=r,wrong=wrong,epoch=epoch,selected_denied=deny)
 # Concurrent writers; cross-process stable native lock.
 start=ctx.Event();qs=[ctx.Queue(),ctx.Queue()]
 ps=[ctx.Process(target=worker,args=(root,fp,p1,a2['epoch'],proposals(a2,['A-v2']),start,None,qs[i])) for i in range(2)]
 for p in ps:start_owned(p)
 start.set();r1,r2=[finish(q,p) for q,p in zip(qs,ps)]
 need(sorted([r1['status'],r2['status']])==['cas_conflict','fixture_published_visibility_only'],'single CAS winner')
 p2=pointer(root,[]);need(p2['seq']==2,'v2 pointer')
 stale=no_write(root,lambda:publish_lane(root,p2,a2['epoch'],proposals(a2,['A-v2'])));must(stale,'source_revision_conflict')
 add('F03a',winner=r1,loser=r2,wire=raw_wires(root,p2,['A-v2','B-v1']),stale_revision=stale)
 ready=ctx.Event();release=ctx.Event();q=ctx.Queue();p=ctx.Process(target=locker,args=(root,fp,ready,release,q));start_owned(p);need(ready.wait(10),'lock ready')
 started=time.monotonic();lock_status=None
 try:
  with lease(root,False,timeout_ms=150):lock_status='unexpected'
 except Refuse as e:lock_status=str(e)
 finally:release.set()
 need('lock_denied_or_timeout' in lock_status and time.monotonic()-started<3,'bounded lock refusal')
 need(finish(q,p) is True,'lock holder exited')
 with lease(root,False):pass
 add('F03b',lock_status=lock_status)
 # Sharing violation: hold native pointer file handle without share-delete.
 root,fp,p1,a,w=seed();a2=next_grant(root)
 old=(root/'pointer.json').read_bytes()
 with current(root)._open_checked(root/'pointer.json',GENERIC_READ|READ_CONTROL,FILE_SHARE_READ):
  failure=publish_lane(root,p1,a2['epoch'],proposals(a2,['A-v2']))
 need(not failure['ok'] and (root/'pointer.json').read_bytes()==old,'sharing failure old pointer intact')
 need('pointer_move_failed' in failure['status'],'expected native rename sharing refusal')
 add('F04',failure=failure,old_pointer_exact=True)
 # Real owned process TerminateProcess, visibility proof only.
 for phase in ['generation_moved_before_pointer','pointer_after_move_before_flush','pointer_visible_post_file_flush']:
  root,fp,p1,a,w=seed();a2=next_grant(root)
  ready=ctx.Event();q=ctx.Queue();p=ctx.Process(target=worker,args=(root,fp,p1,a2['epoch'],proposals(a2,['A-v2']),None,ready,q,phase));start_owned(p)
  try:need(ready.wait(12),'crash checkpoint reached: '+phase)
  finally:
   if p.is_alive():kill(p)
  active=pointer(root,[]);need(active['seq']==(1 if phase=='generation_moved_before_pointer' else 2),'observed crash pointer')
  rr=no_write(root,lambda:lookup_lane(root,A,token(a2),'маркер'));must(rr,'fixture_current_at_final_check')
  add('F05-'+phase,exitcode=p.exitcode,pointer=active,wire=raw_wires(root,active,['A-v1' if active['seq']==1 else 'A-v2','B-v1']),read=rr)
 # Pinned read, current/history/revocation.
 for mode in ['current','history','revoked','epoch-aba']:
  root,fp,p1,a,w=seed();a2=next_grant(root,history=mode=='history')
  ready=ctx.Event();release=ctx.Event();q=ctx.Queue();p=ctx.Process(target=reader,args=(root,fp,token(a2),mode=='history',ready,release,q));start_owned(p)
  try:
   need(ready.wait(10),'reader pin ready')
   if mode=='revoked':revoke(root,A)
   elif mode=='epoch-aba':revoke(root,A);revoke(root,A,True)
   else:must(publish_lane(root,p1,a2['epoch'],proposals(a2,['A-v2'])),'fixture_published_visibility_only')
   before=snapshot(root)
  finally:release.set()
  r=finish(q,p);need(snapshot(root)==before,'pinned reader write')
  must(r,{'current':'generation_changed','history':'fixture_historical_pin','revoked':'authorization_changed','epoch-aba':'authorization_changed'}[mode])
  add('F06-'+mode,read=r)
 # Corrupt source/pointer fixtures deliberately, never production files.
 root,fp,p1,a,w=seed()
 slot_path(root,p1,B,'normalized').write_bytes(b'corrupt other fixture')
 r=no_write(root,lambda:lookup_lane(root,A,token(a),'маркер'));must(r,'fixture_current_at_final_check');need(not r['whole_generation_verified_at_read'],'whole generation not certified')
 path=slot_path(root,p1,A,'normalized');path.write_bytes(path.read_bytes().replace(b'ALPHA',b'OMEGA'))
 bad=no_write(root,lambda:lookup_lane(root,A,token(a),'маркер'));must(bad,'shard_digest')
 (root/'pointer.json').write_bytes(b'{invalid')
 ptr=no_write(root,lambda:lookup_lane(root,A,token(a),'маркер'));must(ptr,'malformed_json')
 add('F02b',unselected_damage=r,selected_damage=bad,pointer_damage=ptr)
 # Short read and disk/flush fault injection, no actual disk fill.
 root,fp,p1,a,w=seed();a2=next_grant(root);k=current(root).api.k;old=(root/'pointer.json').read_bytes()
 original_flush=k.FlushFileBuffers
 def flush_fault(_h):
  C.set_last_error(112);return False
 try:
  k.FlushFileBuffers=flush_fault
  fail=publish_lane(root,p1,a2['epoch'],proposals(a2,['A-v2']))
 finally:k.FlushFileBuffers=original_flush
 need(not fail['ok'] and (root/'pointer.json').read_bytes()==old,'flush fault old pointer')
 original_read=k.ReadFile
 def short_read(h,buf,wanted,got,ov):
  result=original_read(h,buf,wanted,got,ov)
  if result and wanted>0:C.cast(got,C.POINTER(DWORD)).contents.value=wanted-1
  return result
 def short_checkpoint(phase):
  if phase=='reader_pinned':k.ReadFile=short_read
 try:r=no_write(root,lambda:lookup_lane(root,A,token(a2),'маркер',checkpoint=short_checkpoint))
 finally:k.ReadFile=original_read
 need(not r['ok'] and 'short_read' in r['status'] and not r['results'],'short read denied')
 add('F08-faults',flush=fail,short_read=r)
 # Native path constraints and actual hardlink test.
 root,fp,p1,a,w=seed();adapter=current(root);target=slot_path(root,p1,A,'normalized')
 link=root/'extra-hardlink';os.link(target,link)
 r=no_write(root,lambda:lookup_lane(root,A,token(a),'маркер'))
 need(not r['ok'] and 'hardlink_refused' in r['status'],'hardlink refused')
 add('F07-hardlink',read=r)
 root,fp,p1,a,w=seed();adapter=current(root);target=slot_path(root,p1,A,'normalized')
 # Symlink privilege may be missing; never change settings. Distinct test root.
 try:
  link=root/'file-reparse';os.symlink(target,link)
  before=snapshot(root)
  try:adapter.read(link,SHARD_CAP,[]);raise AssertionError('file reparse accepted')
  except NativeError as e:need('reparse' in e.reason or 'file_type' in e.reason,'file reparse refusal');status=e.reason
  need(snapshot(root)==before,'file reparse denial write')
  linkdir=root/'dir-reparse';os.symlink(target.parent,linkdir,target_is_directory=True)
  before=snapshot(root)
  try:adapter.read(linkdir/target.name,SHARD_CAP,[]);raise AssertionError('ancestor reparse accepted')
  except NativeError as e:need('reparse' in e.reason or 'file_type' in e.reason,'ancestor reparse refusal');status2=e.reason
  need(snapshot(root)==before,'ancestor reparse denial write')
  add('F07-reparse',file=status,ancestor=status2)
 except OSError as e:
  blocked.append('reparse creation unavailable: '+str(e))
  add('F07-reparse',status='BLOCKED',reason=str(e))
 # ACL adversarial fresh root only; no existing ACL modified.
 badroot=fresh();sid=api.user_sid();sd=VOID()
 from native import SECURITY_ATTRIBUTES
 sddl=f'O:{sid}D:P(A;OICI;FA;;;{sid})(A;OICI;FA;;;SY)(A;OICI;FR;;;WD)'
 api.check(api.a.ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl,1,C.byref(sd),None),'adversarial sddl')
 try:
  sa=SECURITY_ATTRIBUTES(C.sizeof(SECURITY_ATTRIBUTES),sd,False)
  api.check(api.k.CreateDirectoryW(str(badroot),C.byref(sa)),'adversarial fresh ACL root')
 finally:api.k.LocalFree(sd)
 before=snapshot(badroot)
 os.environ['TRENVOQ_WINDOWS_FIXTURE_PARENT']=str(parent);os.environ['TRENVOQ_WINDOWS_FIXTURE_NONCE']=badroot.name.removeprefix('trenvoq-knowledge-generation-win-fixture-')
 try:NativeFixture(badroot,root_pin=(0,0,0),lock_pin=(0,0,0));raise AssertionError('broad ACL accepted')
 except NativeError as e:need(e.reason=='foreign_or_unexpected_ace','ACL denial before identity pin');add('F07-acl',status=e.reason)
 need(snapshot(badroot)==before,'ACL denial wrote fixture')
 add('F08-summary',status='BLOCKED' if blocked else 'NATIVE_PROCESS_VISIBILITY_CASES_COMPLETED',blocked=blocked,
     native_atomicity_qualified=False,power_loss_qualified=False,production_owner_authorized=False,
     no_automatic_cleanup=True,fixture_root=str(parent))
 return 2 if blocked else 0
if __name__=='__main__':
 if sys.argv[1:]==['--preflight']:preflight()
 elif sys.argv[1:]==['--native']:raise SystemExit(native_tests())
 else:raise SystemExit('Explicit --preflight or --native required')
