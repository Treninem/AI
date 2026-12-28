"""Actual extracted service endpoint against only temporary synthetic cache."""
import ast, tempfile, threading, pathlib, os, typing, logging, stat, types, unittest.mock as mock
from pathlib import Path
src=Path(__file__).resolve().parents[1]/"file_intelligence/file_service.py"
tree=ast.parse(src.read_text())
node=next(x for x in tree.body if isinstance(x,ast.FunctionDef) and x.name=="clear_cache")
node.decorator_list=[]
lock=threading.Lock()
ns={"Any":typing.Any,"_ANALYSIS_LOCK":lock,"os":os,"stat":stat,"Path":Path,"logging":logging,"log":logging.getLogger("fixture")}
exec(compile(ast.Module(body=[node],type_ignores=[]),str(src),"exec"),ns)
clear=ns["clear_cache"]
checks=[]
def check(ok,label):
    checks.append(bool(ok)); print("PASS" if ok else "FAIL",label)
def call():
    try:return clear()
    except Exception as e:return {"raised":type(e).__name__}
with tempfile.TemporaryDirectory() as d:
    root=Path(d); cache=root/"cache";cache.mkdir();ns["CACHE_DIR"]=cache
    original=root/"original.docx";original.write_bytes(b"synthetic document")
    history=root/"chat.json";history.write_bytes(b"synthetic history")
    a=cache/"a.json";a.write_bytes(b"a")
    b=cache/"b.json";b.write_bytes(b"b")
    unrelated=cache/"keep.txt";unrelated.write_bytes(b"keep")
    nested=cache/"nested";nested.mkdir();(nested/"inside.json").write_bytes(b"inside")
    lock.acquire()
    try:
        r=call()
        check(r.get("ok") is False and r.get("busy") is True,"busy analysis refuses clear")
        check(a.exists() and b.exists(),"busy preserves cache")
    finally:lock.release()
    a.write_bytes(b"a");b.write_bytes(b"b")
    r=call()
    check(r.get("ok") is True and r.get("removed")==2,"normal exact count")
    check(not a.exists() and not b.exists(),"normal deletes only cached entries")
    check(unrelated.read_bytes()==b"keep" and (nested/"inside.json").read_bytes()==b"inside" and original.read_bytes()==b"synthetic document" and history.read_bytes()==b"synthetic history","unrelated source/history/nested preserved")
    check(call().get("removed")==0,"empty repeat zero")
    a.write_bytes(b"a");b.write_bytes(b"b")
    real=Path.unlink
    def fail_one(p,*args,**kwargs):
        if p==b:raise PermissionError("fixture")
        return real(p,*args,**kwargs)
    with mock.patch.object(Path,"unlink",fail_one):r=call()
    check(r.get("ok") is False and r.get("removed")==1 and r.get("failed")==1,"partial removal receipt")
    check(not a.exists() and b.exists(),"partial remaining exact")
    check(not lock.locked(),"lock released on partial")
    check(call().get("ok") is True and not b.exists(),"retry only remaining")
    a.write_bytes(b"a")
    def already_removed(p,*args,**kwargs):
        real(p)
        return real(p,*args,**kwargs)
    with mock.patch.object(Path,"unlink",already_removed):r=call()
    check(r.get("ok") is True and r.get("removed")==0,"already absent not counted")
    dirjson=cache/"directory.json";dirjson.mkdir();(dirjson/"inside").write_bytes(b"secret")
    a.write_bytes(b"a");r=call()
    check(r.get("ok") is False and r.get("removed")==1 and r.get("failed")==1,"directory not deleted, partial reported")
    check((dirjson/"inside").read_bytes()==b"secret","directory contents untouched")
    (dirjson/"inside").unlink();dirjson.rmdir()
    ns["CACHE_DIR"]=root/"absent"
    r=call();check(r.get("ok") is False and r.get("removed")==0,"missing cache directory not success")
    target=root/"other";target.mkdir();(target/"outside.json").write_bytes(b"outside")
    link=root/"linked";link.symlink_to(target,target_is_directory=True);ns["CACHE_DIR"]=link
    r=call();check(r.get("ok") is False and (target/"outside.json").read_bytes()==b"outside","symlink cache root refused")
    ns["CACHE_DIR"]=cache
    a.write_bytes(b"a")
    original_lstat=Path.lstat
    def reparse(p,*args,**kwargs):
        if p==cache:return types.SimpleNamespace(st_mode=stat.S_IFDIR,st_file_attributes=stat.FILE_ATTRIBUTE_REPARSE_POINT)
        return original_lstat(p,*args,**kwargs)
    with mock.patch.object(Path,"lstat",reparse):
        r=call()
    check(r.get("ok") is False and a.exists(),"simulated Windows 3.11 reparse attribute refuses clear")
    a.unlink()
    alias=cache/"alias.json";alias.symlink_to(original)
    r=call();check(r.get("ok") is True and r.get("removed")==1 and original.read_bytes()==b"synthetic document" and not alias.is_symlink(),"cached symlink removed without following source")
    check(not lock.locked(),"no lost lock")
print(f"CACHE_SERVICE {sum(checks)}/{len(checks)}")
raise SystemExit(0 if all(checks) else 1)
