#!/usr/bin/env python3
"""Private full installer qualification acquisition only; no installer execution."""
import argparse, hashlib, json, os, re, shutil, stat, subprocess, zipfile
from pathlib import Path
REPO="Treninem/AI"
LEGACY="8416684be47e8a3c97cfbb86a5b03957854226d064cb57e952b8993ba32df108"
DIRECT="e5ac91c089a8dec32777df2da9cfe13164318da7c4b3accc72fe577ee04afaa0"
def need(ok,msg):
    if not ok: raise ValueError(msg)
def sha(p):
    with p.open("rb") as f:return hashlib.file_digest(f,"sha256").hexdigest()
def pairs(items):
    d={}
    for k,v in items:
        need(k not in d,"duplicate JSON key");d[k]=v
    return d
def load(raw):return json.loads(raw,object_pairs_hook=pairs)
def pin(p,r):
    need(p.is_file() and not p.is_symlink() and p.stat().st_size==r["size"] and sha(p)==r["sha256"],"file pin mismatch "+p.name)
def positive(v,maximum=10**18):return type(v) is int and 0<v<=maximum
def hexed(x,n=64):return type(x) is str and re.fullmatch("[0-9a-f]{"+str(n)+"}",x) and x!="0"*n
def metadata(path):
    # gh stdout parsed only as JSON; no user-controlled API endpoint.
    r=subprocess.run(["gh","api","repos/"+REPO+path],check=True,capture_output=True,timeout=120)
    return load(r.stdout),r.stdout
def get_bytes(path,dest,accept=False):
    args=["gh","api"]
    if accept:args+=["-H","Accept: application/octet-stream"]
    args+=["repos/"+REPO+path]
    with dest.open("xb") as f:subprocess.run(args,stdout=f,check=True,timeout=1800)
def check_release(tag,rid,rows):
    release,raw=metadata("/releases/"+str(rid))
    need(release.get("id")==rid and release.get("tag_name")==tag and release.get("draft") is False and release.get("prerelease") is False,"exact non-draft release required")
    result=[]
    for r in rows:
        need(positive(r["asset_id"]) and positive(r["size"],2*1024*1024*1024) and hexed(r["sha256"]) and re.fullmatch("[A-Za-z0-9_][A-Za-z0-9_.-]{1,160}",r["name"]),"release pin shape")
        listed=[a for a in release.get("assets",[]) if a.get("id")==r["asset_id"]]
        m,mraw=metadata("/releases/assets/"+str(r["asset_id"]))
        def agrees(a):
            return a.get("id")==r["asset_id"] and a.get("name")==r["name"] and a.get("size")==r["size"] and a.get("digest")=="sha256:"+r["sha256"] and a.get("state")=="uploaded"
        need(len(listed)==1 and agrees(listed[0]) and agrees(m),"release asset metadata mismatch")
        result.append((r,raw,mraw))
    return result
def assemble_direct(base,folder):
    rows=base["assets"];full=base["full_setup"];name=full["name"]
    need(len(rows)==3 and rows[0]["name"]==name+".part-00" and rows[1]["name"]==name+".part-01" and rows[2]["name"]==name+".sha256" and full["size"]==rows[0]["size"]+rows[1]["size"],"direct full part layout")
    lines=(folder/rows[2]["name"]).read_text(encoding="ascii").splitlines()
    need(lines==[full["sha256"]+"  "+name,rows[0]["sha256"]+"  "+rows[0]["name"],rows[1]["sha256"]+"  "+rows[1]["name"]],"direct checksum file exact")
    dest=folder/name
    with dest.open("xb") as out:
        for r in rows[:2]:
            with (folder/r["name"]).open("rb") as src:shutil.copyfileobj(src,out,1024*1024)
    pin(dest,full)
PKG_COMMIT="1e017d479dde52279a3e9e5d6741738ed52690f5"
PKG_TREE="674b57f7302e7900fcf6d9557220f69f92bad211"
PKG_NAME="TRENVOQ-1.6.0.0-Windows-Full-Setup.exe"
PKG_FILES={PKG_NAME:{"size":2755667052,"sha256":"9b41b9124daa1c6816265f9d260fe3d03ee629bbf5429cefacfc8e0dd249dc94"},PKG_NAME+".sha256":{"size":106,"sha256":"cb1d6aade51532d642e0a45e53dbada3b2cbb411e6a32bcd94cc9b89f639b38d"}}
PKG_ZIP={"size":2755667530,"sha256":"75449f6432d423c1e7ac508fa3c76a664dcf100b3a99c2105a2397fef78d9df1"}
def check_pkg():
    run,_=metadata("/actions/runs/51579787655")
    jobs,_=metadata("/actions/runs/51579787655/jobs?per_page=100")
    commit,_=metadata("/git/commits/"+PKG_COMMIT)
    a,_=metadata("/actions/artifacts/17766423604")
    need(run.get("id")==51579787655 and run.get("head_sha")==PKG_COMMIT and run.get("head_branch")=="work/trenvoq-v1600-package-qualification-r3" and run.get("status")=="completed" and run.get("conclusion")=="success","exact package run identity")
    need(commit.get("sha")==PKG_COMMIT and commit.get("tree",{}).get("sha")==PKG_TREE,"package source")
    for jid,name in ((159418703827,"preflight"),(159418863277,"package (maintenance)"),(159418863201,"package (full)")):
        j=[x for x in jobs.get("jobs",[]) if x.get("id")==jid and x.get("name")==name]
        need(len(j)==1 and j[0].get("status")=="completed" and j[0].get("conclusion")=="success","required package job not green")
    need(a.get("id")==17766423604 and a.get("name")=="TRENVOQ-1.6.0.0-Windows-Full-Setup-Package-Only" and a.get("size_in_bytes")==PKG_ZIP["size"] and a.get("digest")=="sha256:"+PKG_ZIP["sha256"] and a.get("expired") is False and a.get("workflow_run",{}).get("id")==51579787655 and a.get("workflow_run",{}).get("head_sha")==PKG_COMMIT,"exact full artifact")
def unpack_pkg(archive,out):
    pin(archive,PKG_ZIP);out.mkdir()
    with zipfile.ZipFile(archive) as z:
        infos=z.infolist()
        need(len(infos)==2 and {i.filename for i in infos}==set(PKG_FILES),"exact full members")
        for i in infos:
            r=PKG_FILES[i.filename]
            need(not i.is_dir() and not(i.flag_bits&1) and stat.S_IFMT(i.external_attr>>16) in (0,stat.S_IFREG) and i.file_size==r["size"],"full ZIP entry")
            dest=out/i.filename
            with z.open(i) as src,dest.open("xb") as dst:shutil.copyfileobj(src,dst,1024*1024)
            pin(dest,r)
    need((out/(PKG_NAME+".sha256")).read_bytes()==(PKG_FILES[PKG_NAME]["sha256"]+"  "+PKG_NAME+"\r\n").encode("ascii"),"exact checksum content")
    with (out/PKG_NAME).open("rb") as f:need(f.read(2)==b"MZ","setup MZ")
SIGNED={
 "1511":("v1.5.1.1",493046920,2359,"98d24b59273df96ffdd41b7001a283a32257eef4646a35224f5bc7f1080031ba","191116b530b29013d93dd21a6ce53e9e448665b4bce63d514a7e29113a8964b6",47456594,"1a4b60c1f7be7c763c8901185eee32989f699417097e8a968543aa30dea0e4bd",None),
 "1515":("v1.5.1.5",494427878,12033,"75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377","bc8cbd6c3873fff113b4efc1da2e27ec6b9d184eba24212fdbfe0c8f7cd2121e",47659950,"7aceb7096693640cb47fde1a8d26790775437dcb93eca2344c2e2f3093ae0e78",[927443157,927443154,927443153,927443159])
}
def signed_rows(v,full):
    tag,rid,ms,mh,sh,osize,oh,ids=SIGNED[v]
    names=["update.json","update.sig","TRENVOQ-AI-Windows-components.zip","TRENVOQ-AI-Windows-components.zip.chunk-000"]
    sizes=[ms,512,osize,osize];shas=[mh,sh,oh,oh]
    release,_=metadata("/releases/"+str(rid))
    need(release.get("id")==rid and release.get("tag_name")==tag and release.get("draft") is False and release.get("prerelease") is False,"exact prior release")
    rows=[]
    for i in range(4 if full else 2):
        matches=[a for a in release.get("assets",[]) if a.get("name")==names[i] and a.get("size")==sizes[i] and a.get("digest")=="sha256:"+shas[i] and a.get("state")=="uploaded"]
        need(len(matches)==1 and positive(matches[0].get("id")) and (ids is None or matches[0]["id"]==ids[i]),"prior immutable asset identity")
        rows.append({"asset_id":matches[0]["id"],"name":names[i],"size":sizes[i],"sha256":shas[i]})
    return check_release(tag,rid,rows)
def acquire(rows,folder,legacy=False):
    folder.mkdir()
    for r,release_raw,asset_raw in rows:
        if legacy:
            (folder/(r["role"]+".release.json")).write_bytes(release_raw)
            (folder/(r["role"]+".asset.json")).write_bytes(asset_raw)
        dest=folder/r["name"];get_bytes("/releases/assets/"+str(r["asset_id"]),dest,True);pin(dest,r)
        print("EXACT_ASSET",r["asset_id"],r["name"],r["size"],r["sha256"])
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--mode",choices=["Clean","Inplace","Terminal"],required=True)
    for n in ("legacy-pins","direct-pins","root"):p.add_argument("--"+n,type=Path,required=True)
    a=p.parse_args()
    need(os.name=="nt" and os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted" and os.environ.get("GITHUB_REPOSITORY")==REPO and os.environ.get("GITHUB_REF")=="refs/heads/work/trenvoq-v1600-full-qualification","exact hosted Windows only")
    tmp=Path(os.environ["RUNNER_TEMP"]).resolve()
    need(a.root.resolve().parent==tmp and not a.root.exists(),"new runner-owned root")
    need(shutil.disk_usage(tmp).free>={"Clean":6,"Inplace":9,"Terminal":12}[a.mode]*1024**3,"Insufficient runner scratch space before downloads")
    need(sha(a.legacy_pins)==LEGACY and sha(a.direct_pins)==DIRECT,"exact prior pin documents")
    check_pkg()
    direct=[];base=None;old=[];s11=[];s15=[]
    if a.mode!="Clean":
        d=load(a.direct_pins.read_bytes());matches=[b for b in d["bases"] if b["tag"]=="v1.5.1.5"]
        need(len(matches)==1,"exact full base");base=matches[0]
        direct=check_release(base["tag"],base["release_id"],base["assets"])
    if a.mode=="Terminal":
        l=load(a.legacy_pins.read_bytes())
        for r in l["assets"]:
            if r["role"] in ("part00","part01","sums","maint1510"):old+=check_release(r["tag"],r["release_id"],[r])
        need(len(old)==4,"exact old chain inputs")
        s11=signed_rows("1511",True);s15=signed_rows("1515",False)
    # All metadata checked before any byte downloads.
    a.root.mkdir();zip_path=a.root/"full.zip"
    get_bytes("/actions/artifacts/17766423604/zip",zip_path);unpack_pkg(zip_path,a.root/"full");zip_path.unlink()
    if direct:
        direct_dir=a.root/"direct";acquire(direct,direct_dir);assemble_direct(base,direct_dir)
        for r in base["assets"][:2]:(direct_dir/r["name"]).unlink()
    if old:acquire(old,a.root/"legacy",True)
    if s11:acquire(s11,a.root/"offer1511")
    if s15:acquire(s15,a.root/"offer1515")
    print("FULL_INPUTS_VERIFIED mode="+a.mode+" no_launch=true")
if __name__=="__main__":main()
