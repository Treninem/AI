"""Approved future Windows fixture only. NO network or downloading.
Accepts verified resources at fixed scratch paths; generates exact build pins.
Never called by compile-only workflow, never run on owner or product.
"""
from pathlib import Path, PurePosixPath
import hashlib, os, re, shutil, stat, sys, zipfile

ENGINE=("engine.zip",27446602,"6ddc1b22f4d41c191097cb1474e6ccc64d76f006c2b178cb04c61e64cddc103f")
MODELS=[("qwen3.gguf",1282439264,"d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"),
        ("hy-mt2.gguf",1133080448,"dc5f44fcf1fa496ee7ad725982c0c8c553a4de00259b53af84c4b89fb0c06699")]
LICENSES=[("Qwen3-LICENSE.txt",11343,"832dd9e00a68dd83b3c3fb9f5588dad7dcf337a0db50f7d9483f310cd292e92e"),
          ("Hy-MT2-LICENSE.txt",11639,"a1d52d448f81c584a47c583e19dfab2d3851c7c84431b07baee093c1113ed114")]
LEAF=re.compile(r"[A-Za-z0-9._-]{1,128}\Z")
def require(v,why):
    if not v:raise RuntimeError(why)
def safe_path(p,leaf_file=False):
    for x in (p,*p.parents):
        st=x.lstat()
        require(not x.is_symlink() and not (getattr(st,"st_file_attributes",0)&stat.FILE_ATTRIBUTE_REPARSE_POINT),"reparse path")
    st=p.lstat()
    if leaf_file:require(stat.S_ISREG(st.st_mode) and st.st_nlink==1,"non-plain leaf")
    else:require(stat.S_ISDIR(st.st_mode),"non-directory")
def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def verify(root,spec,gguf=False):
    name,size,digest=spec;p=root/name
    safe_path(p,True);require(p.stat().st_size==size and sha(p)==digest,"asset size/hash mismatch: "+name)
    if gguf:
        with p.open("rb") as f:require(f.read(4)==b"GGUF","GGUF magic")
    return p
def run():
    require(sys.platform=="win32" and os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ARCH")=="X64" and os.environ.get("P3C_APPROVED_REAL_FIXTURE")=="1","only explicitly enabled disposable Windows x64 hosted runner")
    require(len(sys.argv)==2 and os.environ.get("RUNNER_TEMP"),"exact scratch argument")
    temp=Path(os.environ["RUNNER_TEMP"]).absolute();work=Path(sys.argv[1]).absolute()
    safe_path(temp);safe_path(work)
    require(work.parent.resolve()==temp.resolve() and re.fullmatch(r"trenvoq-p3c-proof-[a-f0-9]{32}",work.name),"scratch identity")
    inputs=work/"inputs";assets=work/"p3real-assets";models=assets/"models";engine=assets/"engine"
    for folder in (inputs,assets,models):safe_path(folder)
    require(not engine.exists() and not (work/"real_asset_manifest.hpp").exists(),"fresh generated inventory")
    # All model inputs MUST already exist; no copy/download/overwrite.
    archive=verify(inputs,ENGINE)
    for spec in LICENSES:verify(inputs,spec)
    for spec in MODELS:verify(models,spec,True)
    require({p.name for p in models.iterdir()}=={m[0] for m in MODELS},"exact two model files")
    require(shutil.disk_usage(work).free>=1024**3,"minimum free scratch after staged model inputs")
    with zipfile.ZipFile(archive) as z:
        files=[];seen=set();total=0
        for info in z.infolist():
            pp=PurePosixPath(info.filename)
            require(not pp.is_absolute() and "\\" not in info.filename and all(x not in (".","..") and LEAF.fullmatch(x) and not x.endswith(".") for x in pp.parts),"unsafe archive path")
            require(not info.flag_bits&1 and not stat.S_ISLNK(info.external_attr>>16),"encrypted/link archive entry")
            if info.is_dir():continue
            key=str(pp).casefold();require(key not in seen,"duplicate archive path");seen.add(key)
            total+=info.file_size;require(info.file_size>0 and total<=256*1024**2,"archive expansion cap")
            files.append((pp,info))
        require(0<len(files)<=128,"archive entry cap")
        servers=[p for p,_ in files if p.name=="llama-server.exe"]
        require(len(servers)==1,"one exact server")
        source_parent=servers[0].parent
        require(all(p.parent==source_parent for p,_ in files),"flat engine payload required; no silent selection")
        require(any(p.name.lower().startswith("license") for p,_ in files),"engine license file present")
        engine.mkdir()
        inventory=[]
        for pp,info in sorted(files,key=lambda x:x[0].name):
            dest=engine/pp.name
            with z.open(info) as r,dest.open("xb") as w:
                count=0
                while True:
                    b=r.read(1024*1024)
                    if not b:break
                    count+=len(b);require(count<=info.file_size,"archive bytes exceeded")
                    w.write(b)
                w.flush();os.fsync(w.fileno())
            require(count==info.file_size,"archive bytes mismatch")
            safe_path(dest,True)
            inventory.append((pp.name,count,sha(dest)))
    out=work/"real_asset_manifest.hpp"
    lines=["#pragma once","#include <array>","#include <cstdint>","namespace p3c_assets {",
           "struct AssetSpec {const wchar_t* name;std::uint64_t size;const char* sha256;};",
           "inline constexpr bool enabled=true;",
           f"inline constexpr std::array<AssetSpec,{len(inventory)}> engine={{{{"]
    lines.extend(f'    {{L"{name}",{size}ull,"{digest}"}},' for name,size,digest in inventory)
    lines.extend(["}};","} // namespace p3c_assets",""])
    with out.open("x",encoding="ascii",newline="\n") as f:f.write("\n".join(lines));f.flush();os.fsync(f.fileno())
    print("P3C_ASSETS_PREPARED exact_archive=true exact_models=2 manifest_sha256="+sha(out)+" engine_files="+str(len(inventory))+" no_download=true")
if __name__=="__main__":run()
