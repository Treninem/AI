"""Windows-only adapter for exact P2 fixture bridge; no product integration."""
from pathlib import Path
import os,json,hashlib,contextlib,uuid,re
from native import NativeFixture,NativeError
BASE=Path(__file__).resolve().parent
AUTH_CAP=4096;POINTER_CAP=1024;MAN_CAP=8192
class Refuse(Exception):pass
def need(v,reason):
 if not v:raise Refuse(reason)
def sha(b):return hashlib.sha256(b).hexdigest()
def digest(s):return isinstance(s,str) and re.fullmatch('[a-f0-9]{64}',s) is not None
def exact_int(v,lo,hi):return type(v) is int and lo<=v<=hi
def encode(v):return json.dumps(v,ensure_ascii=False,sort_keys=True,separators=(',',':')).encode('utf-8')
def decode(b):
 try:
  def pairs(p):
   d={}
   for k,v in p:
    if k in d:raise ValueError('duplicate')
    d[k]=v
   return d
  return json.loads(b.decode('utf-8'),object_pairs_hook=pairs,parse_constant=lambda k:(_ for _ in ()).throw(ValueError(k)))
 except (UnicodeError,ValueError):raise Refuse('malformed_json')
_CURRENT=None
def attach(root,pins=None,create=False):
 global _CURRENT
 root=Path(root).absolute()
 nonce=root.name.removeprefix('trenvoq-knowledge-generation-win-fixture-')
 os.environ['TRENVOQ_KNOWLEDGE_WIN_FIXTURE']='1'
 os.environ['TRENVOQ_WINDOWS_FIXTURE_NONCE']=nonce
 os.environ['TRENVOQ_WINDOWS_FIXTURE_PARENT']=str(root.parent)
 try:
  _CURRENT=NativeFixture(root,create=create,root_pin=(pins or {}).get('root_identity'),lock_pin=(pins or {}).get('lock_identity'))
  return _CURRENT.pins()
 except NativeError as e:raise Refuse(str(e)) from e
def current(root=None):
 need(_CURRENT is not None,'native_fixture_not_attached')
 if root is not None:need(Path(root).absolute()==_CURRENT.root,'native_fixture_root_mismatch')
 return _CURRENT
def invoke(method,*args,**kwargs):
 try:return method(*args,**kwargs)
 except NativeError as e:raise Refuse(str(e)) from e
def safe(p):return invoke(current().safe,p)
def read(p,cap,trace):return invoke(current().read,p,cap,trace)
def write_new(p,b):return invoke(current().write_new,p,b)
def make_directory(p):return invoke(current().make_directory,p)
def directory_boundary(p):return invoke(current().directory_boundary,p)
def move_generation(stage,target):return invoke(current().move_generation,stage,target)
def publish_pointer(tmp,target,raw,replace):return invoke(current().publish_pointer,tmp,target,raw,replace)
def replace_json(p,v):
 tmp=p.with_name(p.stem+'.'+uuid.uuid4().hex+'.tmp')
 raw=encode(v);write_new(tmp,raw)
 return publish_pointer(tmp,p,raw,p.exists())
@contextlib.contextmanager
def lease(root,exclusive,timeout_ms=2000):
 try:
  with current(root).lease(exclusive,timeout_ms=timeout_ms):yield
 except NativeError as e:raise Refuse(str(e)) from e
def pointer(root,trace,allow_initial=False):
 if allow_initial and not (root/'pointer.json').exists():return None
 p=decode(read(root/'pointer.json',POINTER_CAP,trace))
 need(isinstance(p,dict) and set(p)=={'seq','manifest_sha256'} and exact_int(p.get('seq'),1,2147483647) and digest(p.get('manifest_sha256')),'pointer_invalid')
 return p
def generation(root,p):return root/'generations'/p['manifest_sha256']
