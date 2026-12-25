#!/usr/bin/env python3
"""Reverify exact signed release assets; retain for separate guarded draft publisher."""
import hashlib, json, os, re, shutil, stat, subprocess, zipfile, io
from pathlib import Path
REPO="Treninem/AI"
BRANCH="work/trenvoq-v1600-release-publish"
SOURCE="62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647"
TREE="0ee76bb83716b96eede6fc4eeead60d05724e806"
PKG="1e017d479dde52279a3e9e5d6741738ed52690f5"
SIGNED="35a6b0a5fc3465e26b5047e9fd947d02e713e215"
NATIVE="55bd6357a9cf6c6c1df57775086ab2f2250b863f"
COMMITTED="ad1657b972bb366239583d576be6926479a72974"
MAINT="436ead4126f103e90f874516e20f4a01e424d61e"
FULLQ="8cd7f352cf88f097a6af99ae8e42c9a19430e034"
VERSION="1.6.0.0"
PUBPEM="32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36"
PUBDER="c56aeaf050bec45fe6d6133c9d3384207a3eb07b221c4957c640e9fa7fca27b3"
JOIN="fdbb045a2889e0c5039f2227d752aed8e50a65d201646904e5c644f5a4bdae35"
OVERLAY="TRENVOQ-AI-Windows-components.zip"
TARGET=(107855664,"b36ffb566ca84abdd8e47cdf019657debb8b94a0d00668c77d98a91dacdaa3a2")
FULL="TRENVOQ-1.6.0.0-Windows-Full-Setup.exe"
MNT="TRENVOQ-1.6.0.0-Windows-Maintenance.exe"
JOIN_NAME="Join-TRENVOQ-Setup.ps1"
PARTS=[(FULL+".part-00",1572864000),(FULL+".part-01",1182803052)]
def row(size,digest): return {"size":size,"sha256":digest}
OFFER={
 "update.json":row(10599,"a0f705da786d10f62c82695b7236dc97355b61bbcf00a350035d97c6dda27250"),
 "update.sig":row(512,"f7398efe54810c60c0d51e8f890f89939d3ab8b5797faf1c782da79f99d43678"),
 OVERLAY:row(47668385,"8627d7f72c2bfbe7503e27c939440d126724925c9ce4ffb474055f9282b14c56"),
 OVERLAY+".chunk-000":row(47668385,"8627d7f72c2bfbe7503e27c939440d126724925c9ce4ffb474055f9282b14c56")}
FULL_FILES={FULL:row(2755667052,"9b41b9124daa1c6816265f9d260fe3d03ee629bbf5429cefacfc8e0dd249dc94"),FULL+".sha256":row(106,"cb1d6aade51532d642e0a45e53dbada3b2cbb411e6a32bcd94cc9b89f639b38d")}
MAINT_FILES={MNT:row(38382660,"7026fa0209f8a258a75ee2cf46878e5a9c982a8c869cfd765d642175aa522d19"),MNT+".sha256":row(107,"dbac0cb8691cbd20392cd1233abeb5115220da5dd6568dfad8e6d8e15121fd6f")}
BASES=[
 (107715992,"8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185"),
 (107720480,"8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99"),
 (107724088,"afbb033d4847c752dff70f3266a321d683aa3ad2872bfad0eb49261bf7d37254"),
 (107738080,"a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0"),
 (107835512,"5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a"),
 (107845744,"1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8")]
COMMON=[
 {"path":"core_runtime/engine/aurorafox-core.gguf",**row(1282439264,"d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5")},
 {"path":"core_runtime/engine/llama-server.exe",**row(10240,"489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2")}]
RUNS=[
 (51579787655,PKG,"674b57f7302e7900fcf6d9557220f69f92bad211","work/trenvoq-v1600-package-qualification-r3",["preflight","package (maintenance)","package (full)"]),
 (51574558585,SIGNED,"b124b715efe29f6718ad9f754ba34c3b73ba60da","work/trenvoq-v1600-signed-qualification",["prepare-and-sign"]),
 (51576501999,NATIVE,"78b080de988b67c0da57dce58a8f6ff9f476461d","work/trenvoq-v1600-native-qualification",[f"qualify (1.5.1.{i}, {m})" for i in range(6) for m in ("Commit","Rollback")]),
 (51583769350,COMMITTED,"eb12d51dc7de177fb56864761e9f4f88036d7b46","work/trenvoq-v1600-committed-qualification",[f"qualify-committed (1.5.1.{i}, {m})" for i in (3,4) for m in ("Commit","Rollback")]),
 (51585241765,MAINT,"9bf912bd08b746b558fc50c50eb9f104a6d8369c","work/trenvoq-v1600-maintenance-qualification",[f"qualify ({m})" for m in ("Default","Alternate","Blocked","CommittedBlocked")]),
 (51586304270,FULLQ,"c5ed8cf6242af0629fb3a6490978ca67ee427a8b","work/trenvoq-v1600-full-qualification",[f"qualify ({m})" for m in ("Clean","Inplace","Terminal")])]
ARTIFACTS=[
 (17762453173,"TRENVOQ-1600-Private-Signed-Offer-Not-Published",95180815,"7942bc475aa63f39f61ba485b0c9576aedcfa4752a4104820279fd8771ec77f6",51574558585,SIGNED),
 (17765487800,"TRENVOQ-1.6.0.0-Windows-Maintenance-Package-Only",38383143,"fb0c58e108f0f9ae5c212b3660ea4d3bac9a8b155a8e405d2b4da1d996677a92",51579787655,PKG),
 (17766423604,"TRENVOQ-1.6.0.0-Windows-Full-Setup-Package-Only",2755667530,"75449f6432d423c1e7ac508fa3c76a664dcf100b3a99c2105a2397fef78d9df1",51579787655,PKG)]
def need(ok,msg):
    if not ok: raise ValueError(msg)
def digest(b): return hashlib.sha256(b).hexdigest()
def sha(p):
    with p.open("rb") as f: return hashlib.file_digest(f,"sha256").hexdigest()
def unique(items):
    d={}
    for k,v in items:
        need(k not in d,"duplicate JSON key");d[k]=v
    return d
def load(raw):return json.loads(raw,object_pairs_hook=unique)
def pin(p,r):
    need(p.is_file() and not p.is_symlink() and p.stat().st_size==r["size"] and sha(p)==r["sha256"],"file pin mismatch "+p.name)
def metadata(path):
    # All API paths are constant or numeric, no external endpoints or edits.
    r=subprocess.run(["gh","api","--method","GET","repos/"+REPO+path],check=True,capture_output=True,timeout=120)
    return load(r.stdout)
def stable():
    r=metadata("/releases/latest")
    need(r.get("id")==494427878 and r.get("tag_name")=="v1.5.1.5" and r.get("draft") is False and r.get("prerelease") is False,"stable release changed; re-evaluate manually")
    refs=metadata("/git/matching-refs/tags/v1.6.0.0")
    need(type(refs) is list and not any(x.get("ref")=="refs/tags/v1.6.0.0" for x in refs),"target tag already exists; stop")
    rr=metadata("/releases?per_page=100&page=1")
    need(type(rr) is list and not any(x.get("tag_name")=="v1.6.0.0" for x in rr),"target release visible; stop")
    return {"stable_id":r["id"],"stable_tag":r["tag_name"],"target_tag_absent":True,"target_release_first_page_absent":True}
def checked_runs():
    checks=[]
    for rid,commit,tree,branch,expected in RUNS:
        run=metadata("/actions/runs/"+str(rid))
        need(run.get("id")==rid and run.get("head_sha")==commit and run.get("head_branch")==branch and run.get("status")=="completed" and run.get("conclusion")=="success","run not exact green "+str(rid))
        c=metadata("/git/commits/"+commit)
        need(c.get("sha")==commit and c.get("tree",{}).get("sha")==tree,"prerequisite tree")
        j=metadata("/actions/runs/"+str(rid)+"/jobs?per_page=100")
        jobs=j.get("jobs",[])
        need(j.get("total_count")==len(jobs)==len(expected) and sorted(x.get("name") for x in jobs)==sorted(expected) and all(x.get("head_sha")==commit and x.get("status")=="completed" and x.get("conclusion")=="success" for x in jobs),"exact green jobs "+str(rid))
        checks.append({"run":rid,"head":commit,"tree":tree,"jobs":[{"id":x["id"],"name":x["name"]} for x in jobs]})
    for aid,name,size,d,rid,commit in ARTIFACTS:
        a=metadata("/actions/artifacts/"+str(aid))
        need(a.get("id")==aid and a.get("name")==name and a.get("size_in_bytes")==size and a.get("digest")=="sha256:"+d and a.get("expired") is False and a.get("workflow_run",{}).get("id")==rid and a.get("workflow_run",{}).get("head_sha")==commit,"artifact identity "+str(aid))
    need(sum(len(x["jobs"]) for x in checks[2:])==23,"qualification gate count")
    return checks
def acquire(desc,path):
    aid,name,size,d,_,_=desc
    with path.open("xb") as f:
        subprocess.run(["gh","api","--method","GET","repos/"+REPO+"/actions/artifacts/"+str(aid)+"/zip"],stdout=f,check=True,timeout=1800)
    pin(path,row(size,d))
def check_entries(z,expected):
    infos=z.infolist()
    need(len(infos)==len(expected) and set(i.filename for i in infos)==set(expected),"ZIP exact member set")
    for i in infos:
        need(not i.is_dir() and not(i.flag_bits&1) and stat.S_IFMT(i.external_attr>>16) in (0,stat.S_IFREG) and i.file_size==expected[i.filename]["size"],"ZIP member size/type "+i.filename)
def unpack(path,out,expected):
    with zipfile.ZipFile(path) as z:
        check_entries(z,expected)
        for i in z.infolist():
            dest=out/i.filename
            with z.open(i) as s,dest.open("xb") as d:shutil.copyfileobj(s,d,1024*1024)
            pin(dest,expected[i.filename])
def check_sidecar(raw,name,expected):
    need(raw==(expected[name]["sha256"]+"  "+name+"\r\n").encode("ascii"),"private checksum sidecar bytes")
def rows(x):
    return [{"path":"AuroraFox.exe",**row(*x)}]+COMMON
def inventory(rs):
    return digest(("trenvoq.windows.inventory.v1\n"+"".join(f"{r['path']}\t{r['size']}\t{r['sha256']}\n" for r in sorted(rs,key=lambda r:r["path"].lower()))).encode("ascii"))
def verify_manifest(raw):
    d=load(raw)
    need(set(d)=={"version","channel","windows_components","windows_component_variants"} and d["version"]==VERSION and d["channel"]=="stable","signed manifest envelope")
    a=[d["windows_components"]]+d["windows_component_variants"]
    need(len(a)==6,"six direct variants")
    prefix="https://github.com/"+REPO+"/releases/download/v"+VERSION+"/"
    overlay=OFFER[OVERLAY]
    expectasset={**overlay,"url":prefix+OVERLAY,"parts":[{"name":OVERLAY+".chunk-000",**overlay,"url":prefix+OVERLAY+".chunk-000"}]}
    for i,r in enumerate(a):
        base=rows(BASES[i]);target=rows(TARGET)
        e={"schema":"trenvoq.windows.components.v1","base_version":"1.5.1."+str(i),"target_version":VERSION,"target_commit":SOURCE,"base_inventory_sha256":inventory(base),"target_inventory_sha256":inventory(target),"files":target,"overlay":overlay}
        need(r=={"descriptor":e,"asset":expectasset,"base_files":base},"exact signed variant "+str(i))
    return {"variants":6,"overlay":overlay,"target_inventory":inventory(rows(TARGET))}
def verify_overlay(path):
    with zipfile.ZipFile(path) as z:
        expected={"AuroraFox.exe":row(*TARGET)}
        check_entries(z,expected)
        with z.open("AuroraFox.exe") as f:
            need(hashlib.file_digest(f,"sha256").hexdigest()==TARGET[1],"overlay executable exact")
def split_full(archive,out):
    need(sum(s for _,s in PARTS)==FULL_FILES[FULL]["size"],"part lengths")
    result={}
    with zipfile.ZipFile(archive) as z:
        check_entries(z,FULL_FILES)
        side=z.read(FULL+".sha256")
        need(digest(side)==FULL_FILES[FULL+".sha256"]["sha256"],"private full checksum digest")
        check_sidecar(side,FULL,FULL_FILES)
        joined=hashlib.sha256()
        with z.open(FULL) as f:
            for index,(name,size) in enumerate(PARTS):
                h=hashlib.sha256()
                remain=size
                with (out/name).open("xb") as dst:
                    while remain:
                        b=f.read(min(remain,1024*1024))
                        need(bool(b),"truncated setup")
                        if index==0 and remain==size:need(b[:2]==b"MZ","setup MZ")
                        dst.write(b);h.update(b);joined.update(b);remain-=len(b)
                result[name]=row(size,h.hexdigest())
                pin(out/name,result[name])
            need(f.read(1)==b"" and joined.hexdigest()==FULL_FILES[FULL]["sha256"],"complete full setup digest")
    checksum=(FULL_FILES[FULL]["sha256"]+"  "+FULL+"\n"+"".join(result[name]["sha256"]+"  "+name+"\n" for name,_ in PARTS)).encode("ascii")
    need(len(checksum)==331,"public checksum expected size")
    (out/(FULL+".sha256")).write_bytes(checksum)
    result[FULL+".sha256"]=row(len(checksum),digest(checksum))
    return result
def main():
    need(os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted" and os.environ.get("GITHUB_REPOSITORY")==REPO and os.environ.get("GITHUB_REF")=="refs/heads/"+BRANCH and os.environ.get("RUNNER_OS")=="Linux","exact hosted diagnostic only")
    tmp=Path(os.environ["RUNNER_TEMP"]).resolve()
    root=tmp/("tq1600-assembly-"+os.environ["GITHUB_RUN_ID"])
    need(root.parent==tmp and not root.exists() and shutil.disk_usage(tmp).free>=7*1024**3,"fresh root and at least 7 GiB")
    pre=stable(); checks=checked_runs()
    here=Path(__file__).resolve().parent
    key=here.parents[2]/"update/release_public.pub"
    # Script location: build/hosted-1600/release-assembly-proof/assemble.py.
    need(sha(key)==PUBPEM,"public signing key PEM")
    der=subprocess.run(["openssl","pkey","-pubin","-in",str(key),"-outform","DER"],check=True,capture_output=True).stdout
    need(digest(der)==PUBDER,"public signing key DER")
    need(sha(here/JOIN_NAME)==JOIN,"join script pin")
    root.mkdir();out=root/"assets";out.mkdir()
    raw=root/"signed.zip";acquire(ARTIFACTS[0],raw);unpack(raw,out,OFFER);raw.unlink()
    subprocess.run(["openssl","dgst","-sha256","-verify",str(key),"-signature",str(out/"update.sig"),str(out/"update.json")],check=True)
    manifest=verify_manifest((out/"update.json").read_bytes());verify_overlay(out/OVERLAY)
    need(sha(out/OVERLAY)==sha(out/(OVERLAY+".chunk-000")),"single chunk identity")
    raw=root/"maintenance.zip";acquire(ARTIFACTS[1],raw);unpack(raw,out,MAINT_FILES);raw.unlink()
    check_sidecar((out/(MNT+".sha256")).read_bytes(),MNT,MAINT_FILES)
    with (out/MNT).open("rb") as f:need(f.read(2)==b"MZ","maintenance MZ")
    raw=root/"full.zip";acquire(ARTIFACTS[2],raw);parts=split_full(raw,out);raw.unlink()
    shutil.copyfile(here/JOIN_NAME,out/JOIN_NAME)
    expected={**OFFER,**MAINT_FILES,**parts,JOIN_NAME:row(2138,JOIN)}
    need(len(expected)==10 and {p.name for p in out.iterdir()}==set(expected),"exact ten eventual public asset names")
    for n,r in expected.items():pin(out/n,r);need(0<r["size"]<2*1024**3,"each asset below GitHub per-file cap")
    # Execute only the join utility, never an installer or candidate.
    subprocess.run(["pwsh","-NoLogo","-NoProfile","-NonInteractive","-File",str(out/JOIN_NAME)],check=True,timeout=600)
    pin(out/FULL,FULL_FILES[FULL])
    # Don't publish, upload, or preserve any large binary here.
    (out/FULL).unlink()
    need({p.name for p in out.iterdir()}==set(expected),"post-join assets identity")
    post=stable(); need(pre==post,"stable/tag state changed")
    proof={"schema":"trenvoq.release-assembly.private-proof.v1","status":"ASSEMBLY_ONLY_PASS_NOT_PUBLISHED","source":SOURCE,"tree":TREE,"candidate":TARGET[1],"qualification_gates":23,"prerequisites":checks,"artifacts":[dict(id=x[0],name=x[1],size=x[2],sha256=x[3]) for x in ARTIFACTS],"assets":expected,"manifest":manifest,"full_reconstructed":FULL_FILES[FULL],"join_executed":True,"join_platform":"Linux PowerShell","installer_executed":False,"visual_accepted":False,"actual_button":False,"published":False,"production_feed_changed":False,"stable_before":pre,"stable_after":post}
    proofdir=root/"proof";proofdir.mkdir()
    (proofdir/"assembly-proof.json").write_text(json.dumps(proof,sort_keys=True,indent=2)+"\n",encoding="ascii")
    print("ASSEMBLY_ONLY_PASS_NOT_PUBLISHED assets=10 full_join_verified=true signed_manifest_verified=true qualification_gates=23 no_installer=true no_visual=true no_button=true")
    print("EXACT_ASSETS_RETAINED_FOR_SEPARATE_DRAFT_PUBLISH")
if __name__=="__main__":main()
