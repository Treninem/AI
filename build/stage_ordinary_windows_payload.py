"""Populate a fresh offline Inno build/windows tree from a pinned, flat release ZIP."""
import argparse
import hashlib
from pathlib import Path
import re
import shutil
import stat
import zipfile

PIN=re.compile(r"[a-f0-9]{64}\Z")
PART=re.compile(r"[A-Za-z0-9_. @+(){}\[\]-]{1,120}\Z")
REQUIRED=("AuroraFox.exe","core_runtime/engine/aurorafox-core.gguf","core_runtime/engine/llama-server.exe")
RESERVED=re.compile(r"(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?\Z",re.I)

def digest(file):
    st=file.lstat()
    if not stat.S_ISREG(st.st_mode) or st.st_nlink!=1 or getattr(st,"st_file_attributes",0)&0x400:
        raise ValueError(f"non-regular input: {file}")
    with file.open("rb") as f:
        return hashlib.file_digest(f,"sha256").hexdigest()

def validate(z):
    nodes, files, kinds={}, {}, {}
    expanded=0
    for m in z.infolist():
        if len(nodes)>100000:
            raise ValueError("too many payload paths")
        name=m.filename.rstrip("/")
        bits=name.split("/")
        if not name or len(name)>240 or any(not PART.fullmatch(p) or p in (".","..") or p[-1] in ". " or RESERVED.fullmatch(p) for p in bits):
            raise ValueError("noncanonical payload path")
        if bits[0].lower() in (".tq-generations","active","owner.lease") or (
                len(bits)==1 and re.fullmatch(r"unins[0-9]{3}\.(dat|exe)",bits[0],re.I)):
            raise ValueError("reserved installed state cannot be packaged")
        mode=(m.external_attr>>16)&0xffff
        ftype=stat.S_IFMT(mode)
        if ftype not in (0, stat.S_IFDIR if m.is_dir() else stat.S_IFREG) or m.external_attr&0x400 or m.flag_bits&1:
            raise ValueError("payload member must be plain and unencrypted")
        for i in range(1,len(bits)+1):
            segment="/".join(bits[:i]); key=segment.lower()
            if key in nodes and nodes[key]!=segment:
                raise ValueError("Windows case alias")
            nodes[key]=segment
            is_dir=i!=len(bits) or m.is_dir()
            if key in kinds and kinds[key]!=is_dir:
                raise ValueError("file-directory collision")
            kinds[key]=is_dir
        if not m.is_dir():
            if name in files: raise ValueError("duplicate payload leaf")
            files[name]=m
            expanded+=m.file_size
            if expanded>16*1024**3:
                raise ValueError("payload expansion exceeds cap")
    if any(n not in files or files[n].file_size==0 for n in REQUIRED):
        raise ValueError("incomplete conventional Windows release payload")
    return files

def stage(archive, archive_pin, exe, exe_pin, output):
    if not PIN.fullmatch(archive_pin) or not PIN.fullmatch(exe_pin):
        raise ValueError("independent archive and executable pins required")
    if digest(archive)!=archive_pin or digest(exe)!=exe_pin:
        raise ValueError("independently pinned input bytes changed")
    if output.exists() or output.is_symlink() or not output.parent.is_dir():
        raise ValueError("fresh output required")
    with zipfile.ZipFile(archive) as z:
        files=validate(z)
        output.mkdir()
        for name, info in files.items():
            dest=output.joinpath(*name.split("/"))
            dest.parent.mkdir(parents=True,exist_ok=True)
            with (exe.open("rb") if name=="AuroraFox.exe" else z.open(info)) as source, dest.open("xb") as target:
                shutil.copyfileobj(source,target,1024*1024)
        if digest(output/"AuroraFox.exe")!=exe_pin or digest(archive)!=archive_pin:
            raise ValueError("package sources did not remain fixed")
    return digest(output/"core_runtime/engine/aurorafox-core.gguf")

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("archive",type=Path);p.add_argument("archive_sha256")
    p.add_argument("exe",type=Path);p.add_argument("exe_sha256");p.add_argument("output",type=Path)
    a=p.parse_args()
    print(stage(a.archive,a.archive_sha256,a.exe,a.exe_sha256,a.output))
