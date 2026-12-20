"""Local deterministic input builder for the disposable owned candidate review.
No runtime key, launch, file installation, URL access, or publication.
"""
import hashlib
import json
import os
import pathlib
import re
import stat
import struct
from dataclasses import dataclass

ROW_PATHS=("AuroraFox.exe","api/install_api.ps1","computer/install_computer.ps1")
FIXTURE_VERSION="1.5.0.9"
PART_BYTES=16*1024*1024

def sha(buf):
    return hashlib.sha256(buf).hexdigest()

def exact_ascii(value, n):
    return isinstance(value,str) and re.fullmatch(r"[a-f0-9]{"+str(n)+"}",value) is not None

def plain_bytes(path, maximum):
    path=pathlib.Path(path)
    if path.is_symlink() or any(p.is_symlink() for p in path.absolute().parents):
        raise ValueError("fixture source must not follow symlinks")
    with path.open("rb") as f:
        a=os.fstat(f.fileno())
        if not stat.S_ISREG(a.st_mode) or a.st_nlink!=1 or not 1<=a.st_size<=maximum:
            raise ValueError("fixture source must be bounded and plain")
        data=f.read(a.st_size+1)
        b=os.fstat(f.fileno())
        if len(data)!=a.st_size or (a.st_dev,a.st_ino,a.st_size,a.st_mtime_ns)!=(b.st_dev,b.st_ino,b.st_size,b.st_mtime_ns):
            raise ValueError("fixture source changed while read")
        return data

def executable_x64(data):
    if len(data)<64 or data[:2]!=b"MZ":
        raise ValueError("fixture candidate/source is not a PE")
    at=struct.unpack_from("<I",data,60)[0]
    if not 64<=at<=len(data)-26 or data[at:at+4]!=b"PE\0\0":
        raise ValueError("fixture PE header invalid")
    machine,sections,_,_,_,optional,characteristics=struct.unpack_from("<HHIIIHH",data,at+4)
    if machine!=0x8664 or not 1<=sections<=96 or not(characteristics & 2) or (characteristics & 0x2000) or optional<112:
        raise ValueError("fixture must be a Win64 executable, not a DLL")
    if at+24+optional+sections*40>len(data) or struct.unpack_from("<H",data,at+24)[0]!=0x20b:
        raise ValueError("fixture Win64 optional/section header truncated")
    entry=struct.unpack_from("<I",data,at+40)[0]
    if entry==0:
        raise ValueError("missing fixture PE entry")
    return data

def serialize(obj):
    return json.dumps(obj,sort_keys=True,ensure_ascii=True,separators=(",",":")).encode("ascii")

@dataclass(frozen=True)
class ReviewOfferInput:
    target_raw: bytes
    ticket_raw: bytes
    changed_candidate: bytes

def build_review_input(owner_pe, reviewed_candidate_pe, aux_root, target_commit, session_nonce):
    """Inputs come from the already reviewed local fixture exporter, not IPC."""
    if not exact_ascii(target_commit,40) or not exact_ascii(session_nonce,64) or not int(session_nonce,16):
        raise ValueError("missing exact fixture source/nonce")
    owner=executable_x64(plain_bytes(owner_pe,256*1024*1024))
    candidate=executable_x64(plain_bytes(reviewed_candidate_pe,256*1024*1024))
    if sha(owner)==sha(candidate):
        raise ValueError("fixture candidate must differ from its predecessor")
    payloads=(candidate,*(plain_bytes(pathlib.Path(aux_root)/p,8*1024*1024) for p in ROW_PATHS[1:]))
    rows=[{"path":p,"size":len(b),"sha256":sha(b)} for p,b in zip(ROW_PATHS,payloads)]
    blobs={}
    for b,row in zip(payloads,rows):
        digest=row["sha256"]
        if digest in blobs:continue
        parts=[]
        for index,pos in enumerate(range(0,len(b),PART_BYTES)):
            part=b[pos:pos+PART_BYTES]
            name=f"tq-v2-{digest}.part-{index:03d}"
            parts.append({"name":name,"size":len(part),"sha256":sha(part),
                          "url":f"https://github.com/Treninem/AI/releases/download/v{FIXTURE_VERSION}/{name}"})
        blobs[digest]={"release_ref":"v"+FIXTURE_VERSION,"parts":parts}
    manifest=serialize({"schema_version":2,"version":FIXTURE_VERSION,"channel":"stable",
           "windows_managed":{"schema":"trenvoq.windows.managed.v2","layout":"trenvoq.windows.managed-core.v1",
            "target_version":FIXTURE_VERSION,"target_commit":target_commit,"min_compatible_version":"1.5.0.5",
            "managed_files":rows,"blobs":blobs}})
    ticket=serialize({"schema":"trenvoq.fixture-owned-main-ticket.v1","scope":"private-disposable-no-live",
        "owner_sha256":sha(owner),"candidate_sha256":sha(candidate),"target_manifest_sha256":sha(manifest),
        "target_version":FIXTURE_VERSION,"session_nonce":session_nonce})
    return ReviewOfferInput(manifest,ticket,candidate)

def verify_fixed_aux_unchanged(expected_rows, install_aux_hashes):
    """Deliberately one-app-file mode; a different aux requires a new reviewed plan."""
    if len(expected_rows)!=3 or tuple(x["path"] for x in expected_rows)!=ROW_PATHS:
        raise ValueError("fixture scope changed")
    if any(install_aux_hashes.get(row["path"])!=(row["sha256"],row["size"]) for row in expected_rows[1:]):
        raise ValueError("nonidentical auxiliary fixture inputs")

def cli():
    import argparse
    parser=argparse.ArgumentParser()
    for flag in ['owner','candidate','aux','commit','nonce','output']:
        parser.add_argument('--'+flag,required=True)
    opt=parser.parse_args()
    result=build_review_input(opt.owner,opt.candidate,opt.aux,opt.commit,opt.nonce)
    out=pathlib.Path(opt.output)
    out.mkdir(mode=0o700,parents=False,exist_ok=False)
    for name,payload in [('target.json',result.target_raw),('ticket.json',result.ticket_raw)]:
        with (out/name).open('xb') as f:f.write(payload)
if __name__=='__main__':cli()
