#!/usr/bin/env python3
"""Future hosted Windows private native qualification acquisition. No local dispatch."""
import argparse, hashlib, json, os, re, shutil, stat, subprocess, zipfile
from pathlib import Path
REPO="Treninem/AI"
SOURCE="62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647"
LEGACY="8416684be47e8a3c97cfbb86a5b03957854226d064cb57e952b8993ba32df108"
DIRECT="e5ac91c089a8dec32777df2da9cfe13164318da7c4b3accc72fe577ee04afaa0"
OFFER="TRENVOQ-1600-Private-Signed-Offer-Not-Published"
FILES={"update.json","update.sig","TRENVOQ-AI-Windows-components.zip","TRENVOQ-AI-Windows-components.zip.chunk-000"}
PRIOR=[
 {"asset_id":927443157,"name":"update.json","size":12033,"sha256":"75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377"},
 {"asset_id":927443154,"name":"update.sig","size":512,"sha256":"bc8cbd6c3873fff113b4efc1da2e27ec6b9d184eba24212fdbfe0c8f7cd2121e"}]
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
def validate_signed(p):
    need(type(p) is dict and set(p)=={"run_id","commit","tree","artifact_id","artifact_name","artifact_size","artifact_sha256","job_names","files","target_size","target_sha256"},"bind exact signed pin document")
    need(positive(p["run_id"]) and positive(p["artifact_id"]) and positive(p["artifact_size"],200*1024*1024) and positive(p["target_size"],200*1024*1024),"signed pin integer bounds")
    need(hexed(p["commit"],40) and hexed(p["tree"],40) and hexed(p["artifact_sha256"]) and hexed(p["target_sha256"]) and p["artifact_name"]==OFFER,"signed pin identity")
    need(type(p["job_names"]) is list and p["job_names"] and all(type(n) is str and 0<len(n)<=128 for n in p["job_names"]) and len(set(p["job_names"]))==len(p["job_names"]),"exact signed job names")
    need(type(p["files"]) is dict and set(p["files"])==FILES,"exact offer file pins")
    for n,r in p["files"].items():
        need(type(r) is dict and set(r)=={"size","sha256"} and positive(r["size"],64*1024*1024) and hexed(r["sha256"]),"offer member pin")
    need(p["files"]["update.sig"]["size"]==512 and p["files"]["update.json"]["size"]<=8*1024*1024 and p["files"]["TRENVOQ-AI-Windows-components.zip"]==p["files"]["TRENVOQ-AI-Windows-components.zip.chunk-000"],"signed offer shape")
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
def check_signed(p):
    run,_=metadata("/actions/runs/"+str(p["run_id"]))
    jobs,_=metadata("/actions/runs/"+str(p["run_id"])+"/jobs?per_page=100")
    commit,_=metadata("/git/commits/"+p["commit"])
    a,_=metadata("/actions/artifacts/"+str(p["artifact_id"]))
    need(run.get("id")==p["run_id"] and run.get("head_sha")==p["commit"] and run.get("head_branch")=="work/trenvoq-v1600-signed-qualification" and run.get("status")=="completed" and run.get("conclusion")=="success","signed run metadata")
    need(commit.get("sha")==p["commit"] and commit.get("tree",{}).get("sha")==p["tree"] and [x.get("sha") for x in commit.get("parents",[])]==[SOURCE],"signed run source lineage")
    need(jobs.get("total_count")==len(jobs.get("jobs",[])) and sorted(j.get("name") for j in jobs["jobs"])==sorted(p["job_names"]) and all(j.get("head_sha")==p["commit"] and j.get("status")=="completed" and j.get("conclusion")=="success" for j in jobs["jobs"]),"exact signed jobs must be green")
    need(a.get("id")==p["artifact_id"] and a.get("name")==p["artifact_name"] and a.get("size_in_bytes")==p["artifact_size"] and a.get("digest")=="sha256:"+p["artifact_sha256"] and a.get("expired") is False and a.get("workflow_run",{}).get("id")==p["run_id"] and a.get("workflow_run",{}).get("head_sha")==p["commit"],"exact signed artifact")
def unpack_offer(p,archive,out):
    need(archive.stat().st_size==p["artifact_size"] and sha(archive)==p["artifact_sha256"],"signed artifact ZIP sha/size")
    out.mkdir()
    with zipfile.ZipFile(archive) as z:
        infos=z.infolist()
        need(len(infos)==4 and {i.filename for i in infos}==FILES,"signed ZIP exact four members")
        for i in infos:
            r=p["files"][i.filename]
            need(not i.is_dir() and not(i.flag_bits&1) and stat.S_IFMT(i.external_attr>>16) in (0,stat.S_IFREG) and i.file_size==r["size"],"signed ZIP entry")
            dest=out/i.filename
            with z.open(i) as src,dest.open("xb") as dst: shutil.copyfileobj(src,dst,1024*1024)
            pin(dest,r)
    m=load((out/"update.json").read_bytes());recipes=[m["windows_components"]]+m["windows_component_variants"]
    need(m["version"]=="1.6.0.0" and m["channel"]=="stable" and len(recipes)==6 and [r["descriptor"]["base_version"] for r in recipes]==["1.5.1."+str(i) for i in range(6)],"signed offer six recipes")
    for r in recipes:
        d=r["descriptor"];f=[x for x in d["files"] if x["path"]=="AuroraFox.exe"]
        need(d["target_commit"]==SOURCE and d["target_version"]=="1.6.0.0" and len(f)==1 and f[0]["size"]==p["target_size"] and f[0]["sha256"]==p["target_sha256"],"signed target identity")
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
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base",choices=["1.5.1."+str(i) for i in range(6)],required=True)
    for n in ("legacy-pins","direct-pins","signed-pins","root"):parser.add_argument("--"+n,type=Path,required=True)
    parser.add_argument("--signed-pins-sha",required=True)
    a=parser.parse_args()
    need(os.name=="nt" and os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted" and os.environ.get("GITHUB_REPOSITORY")==REPO and os.environ.get("GITHUB_REF")=="refs/heads/work/trenvoq-v1600-native-qualification","exact hosted Windows qualification only")
    tmp=Path(os.environ["RUNNER_TEMP"]).resolve()
    need(a.root.resolve().parent==tmp and not a.root.exists(),"new fixture root under runner temp")
    need(shutil.disk_usage(tmp).free>=11*1024**3,"11 GiB free required before downloads")
    need(sha(a.legacy_pins)==LEGACY and sha(a.direct_pins)==DIRECT and hexed(a.signed_pins_sha) and sha(a.signed_pins)==a.signed_pins_sha,"actual frozen pin documents")
    p=load(a.signed_pins.read_bytes());validate_signed(p);check_signed(p)
    # Validate all release metadata before acquiring any bytes.
    legacy=a.base in ("1.5.1.0","1.5.1.1","1.5.1.2")
    if legacy:
        l=load(a.legacy_pins.read_bytes());roles=["part00","part01","sums","maint1510"]
        if a.base!="1.5.1.0":roles.append("maint1511")
        if a.base=="1.5.1.2":roles.append("maint1512")
        rows=[r for r in l["assets"] if r["role"] in roles];need(len(rows)==len(roles),"legacy roles")
        acquired=[]
        for r in rows:acquired+=check_release(r["tag"],r["release_id"],[r])
        prior=check_release("v1.5.1.5",494427878,PRIOR)
    else:
        ds=load(a.direct_pins.read_bytes());bases=[b for b in ds["bases"] if b["tag"]=="v"+a.base];need(len(bases)==1,"direct exact base");base=bases[0]
        acquired=check_release(base["tag"],base["release_id"],base["assets"])
        prior=[]
    a.root.mkdir();input_dir=a.root/"input";input_dir.mkdir();prior_dir=a.root/"prior";prior_dir.mkdir()
    archive=a.root/"offer.zip";get_bytes("/actions/artifacts/"+str(p["artifact_id"])+"/zip",archive)
    unpack_offer(p,archive,a.root/"offer")
    for r,release_raw,asset_raw in acquired:
        if legacy:
            (input_dir/(r["role"]+".release.json")).write_bytes(release_raw)
            (input_dir/(r["role"]+".asset.json")).write_bytes(asset_raw)
        dest=input_dir/r["name"];get_bytes("/releases/assets/"+str(r["asset_id"]),dest,True);pin(dest,r)
    for r,_,_ in prior:
        dest=prior_dir/r["name"];get_bytes("/releases/assets/"+str(r["asset_id"]),dest,True);pin(dest,r)
    if not legacy:assemble_direct(base,input_dir)
    print("PRIVATE_1600_NATIVE_INPUTS_VERIFIED base="+a.base+" exact_assets=true no_launch=true")
if __name__=="__main__":main()
