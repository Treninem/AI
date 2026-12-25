"""No network. Only exact pinned Windows archive, plain scratch extraction.
Independent stronger early probe before expensive weight transfers.
"""
from pathlib import Path
import hashlib,json,os,re,stat,sys,zipfile
LEAF=re.compile(r"[A-Za-z0-9._-]{1,128}\Z")
RESERVED={"CON","PRN","AUX","NUL",*(f"COM{i}" for i in range(1,10)),*(f"LPT{i}" for i in range(1,10))}
ENGINE_BYTES=27446602
ENGINE_SHA="6ddc1b22f4d41c191097cb1474e6ccc64d76f006c2b178cb04c61e64cddc103f"
def req(v,why):
    if not v:raise RuntimeError(why)
def component(x):
    return bool(LEAF.fullmatch(x)) and x not in (".","..") and not x.endswith(".") and x.split(".",1)[0].upper() not in RESERVED
def safe_member(info):
    raw=info.filename
    req(raw==info.orig_filename and "\\" not in raw and not raw.startswith("/") and "\x00" not in raw,"raw zip path")
    bits=raw[:-1].split("/") if info.is_dir() else raw.split("/")
    req(1<=len(bits)<=5 and all(component(x) for x in bits),"raw zip component")
    req(not info.flag_bits&1,"encrypted zip member")
    mode=(info.external_attr>>16)&0xffff
    typ=stat.S_IFMT(mode)
    req(typ in (0,stat.S_IFDIR if info.is_dir() else stat.S_IFREG),"special zip member")
    req(not info.external_attr&0x400,"reparse zip attribute")
    return tuple(bits)
def inspect_infos(infos):
    req(0<len(infos)<=256,"entry count")
    entries=[];seen=set();total=0
    for info in infos:
        bits=safe_member(info);key="/".join(bits).casefold();req(key not in seen,"duplicate/case-fold collision");seen.add(key)
        if info.is_dir():continue
        total+=info.file_size
        req(info.file_size>0 and total<=256*1024**2,"archive expansion cap")
        entries.append((bits,info))
    req(0<len(entries)<=128,"regular entry count")
    servers=[bits for bits,_ in entries if bits[-1]=="llama-server.exe"]
    req(len(servers)==1,"one exact server")
    parent=servers[0][:-1]
    req(all(bits[:-1]==parent for bits,_ in entries),"flat payload required")
    req(any(bits[-1].lower().startswith("license") for bits,_ in entries),"engine license file present")
    return entries
def safe_path(p,leaf_file=False):
    for x in (p,*p.parents):
        st=x.lstat();req(not x.is_symlink() and not (getattr(st,"st_file_attributes",0)&getattr(stat,"FILE_ATTRIBUTE_REPARSE_POINT",0x400)),"reparse path")
    st=p.lstat()
    if leaf_file:req(stat.S_ISREG(st.st_mode) and st.st_nlink==1,"non-plain leaf")
    else:req(stat.S_ISDIR(st.st_mode),"non-directory")
def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def run():
    req(sys.platform=="win32" and os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ARCH")=="X64" and os.environ.get("P3C_APPROVED_REAL_FIXTURE")=="1","only approved disposable Windows x64 hosted runner")
    req(len(sys.argv)==2 and os.environ.get("RUNNER_TEMP"),"scratch argument")
    temp=Path(os.environ["RUNNER_TEMP"]).absolute();work=Path(sys.argv[1]).absolute()
    safe_path(temp);safe_path(work)
    req(work.parent.resolve()==temp.resolve() and re.fullmatch(r"trenvoq-p3c-proof-[a-f0-9]{32}",work.name),"scratch identity")
    archive=work/"inputs"/"engine.zip";safe_path(archive,True)
    req(archive.stat().st_size==ENGINE_BYTES and sha(archive)==ENGINE_SHA,"exact archive")
    output=work/"engine-probe";inventory=work/"engine-probe-inventory.json"
    req(not output.exists() and not inventory.exists(),"fresh output")
    with zipfile.ZipFile(archive) as z:
        entries=inspect_infos(z.infolist());output.mkdir()
        rows=[]
        for bits,info in sorted(entries,key=lambda x:x[0][-1]):
            dest=output/bits[-1];count=0
            with z.open(info) as r,dest.open("xb") as w:
                for block in iter(lambda:r.read(1024*1024),b""):
                    count+=len(block);req(count<=info.file_size,"expansion")
                    w.write(block)
                w.flush();os.fsync(w.fileno())
            req(count==info.file_size,"entry size");safe_path(dest,True)
            rows.append({"name":dest.name,"bytes":count,"sha256":sha(dest)})
    with inventory.open("x",encoding="ascii",newline="\n") as f:json.dump(rows,f,separators=(",",":"));f.flush();os.fsync(f.fileno())
    print("P3C_ENGINE_PROBE_ARCHIVE_PASS files="+str(len(rows))+" exact_archive=true")
if __name__=="__main__":run()
