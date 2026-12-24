#!/usr/bin/env python3
"""Private 1600 offer preparation; offline from explicit immutable inputs only."""
import argparse, hashlib, json, os, re, stat, subprocess, zipfile, shutil
from pathlib import Path
SOURCE="62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647"
TREE="0ee76bb83716b96eede6fc4eeead60d05724e806"
RUN=51568296559
PEM="32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36"
DER="c56aeaf050bec45fe6d6133c9d3384207a3eb07b221c4957c640e9fa7fca27b3"
PRIOR_MAN="75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377"
PRIOR_SIG="bc8cbd6c3873fff113b4efc1da2e27ec6b9d184eba24212fdbfe0c8f7cd2121e"
PRIOR_SOURCE="a4b180325ca82b3d4d18bcf3dd6344ebd750c913"
PRIOR_INV="c0dd3ac7e6077bbe4c8655ea6e1d00f1fd0178e79479ffa44df205d45c60eb2e"
VERSIONS=["1.5.1."+str(i) for i in range(6)]
BASES=[
 (107715992,"8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185"),
 (107720480,"8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99"),
 (107724088,"afbb033d4847c752dff70f3266a321d683aa3ad2872bfad0eb49261bf7d37254"),
 (107738080,"a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0"),
 (107835512,"5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a"),
 (107845744,"1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8")]
COMMON=[
 {"path":"core_runtime/engine/aurorafox-core.gguf","size":1282439264,"sha256":"d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"},
 {"path":"core_runtime/engine/llama-server.exe","size":10240,"sha256":"489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2"}]
ZIP="TRENVOQ-AI-Windows-components.zip"
def require(ok, why):
    if not ok: raise ValueError(why)
def sha(x): return hashlib.sha256(x).hexdigest()
def file_sha(p):
    with p.open("rb") as f: return hashlib.file_digest(f,"sha256").hexdigest()
def unique(pairs):
    out={}
    for k,v in pairs:
        require(k not in out,"duplicate JSON key")
        out[k]=v
    return out
def load(raw): return json.loads(raw,object_pairs_hook=unique)
def hex64(x): return type(x) is str and re.fullmatch("[0-9a-f]{64}",x) and x!="0"*64
def count(x,low,high): return type(x) is int and low<=x<=high
def rows(size,digest): return [{"path":"AuroraFox.exe","size":size,"sha256":digest}]+COMMON
def inventory(rs):
    # Identical framing and case-folded path ordering to Plan v1 and Python builder.
    return sha(("trenvoq.windows.inventory.v1\n"+"".join(f"{r['path']}\t{r['size']}\t{r['sha256']}\n" for r in sorted(rs,key=lambda r:r["path"].lower()))).encode("ascii"))
def pin_file(p, size, digest):
    require(p.is_file() and not p.is_symlink() and p.stat().st_size==size and file_sha(p)==digest,"file pin mismatch "+p.name)
def require_pins(x):
    keys={"artifact_id","artifact_name","artifact_size","artifact_sha256","executable_size","executable_sha256","provenance_size","provenance_sha256","job_names"}
    require(type(x) is dict and set(x)==keys,"bind exact eight actual candidate fields first")
    require(count(x["artifact_id"],1,10**18) and x["artifact_name"]=="TRENVOQ-1.6.0.0-Windows-Unsigned-Not-For-Release","artifact identity")
    for k in ("artifact_sha256","executable_sha256","provenance_sha256"): require(hex64(x[k]),k)
    require(count(x["artifact_size"],1,200*1024*1024) and count(x["executable_size"],1,200*1024*1024) and count(x["provenance_size"],1,1024*1024),"candidate bounds")
    require(type(x["job_names"]) is list and 1<=len(x["job_names"])<=20 and all(type(n) is str and 0<len(n)<=128 for n in x["job_names"]) and len(set(x["job_names"]))==len(x["job_names"]),"exact job names")
    require(x["executable_sha256"] not in [s for _,s in BASES],"candidate same as predecessor")
def prepare(args):
    p=load(args.pins.read_bytes()); require_pins(p)
    run=load(args.run_metadata.read_bytes()); artifact=load(args.artifact_metadata.read_bytes()); source=load(args.commit_metadata.read_bytes()); jobs=load(args.jobs_metadata.read_bytes())
    require(run.get("id")==RUN and run.get("head_sha")==SOURCE and run.get("status")=="completed" and run.get("conclusion")=="success","compile run not exact completed success")
    require(source.get("sha")==SOURCE and source.get("tree",{}).get("sha")==TREE,"source tree not exact")
    require(artifact.get("id")==p["artifact_id"] and artifact.get("name")==p["artifact_name"] and artifact.get("size_in_bytes")==p["artifact_size"] and artifact.get("digest")=="sha256:"+p["artifact_sha256"] and artifact.get("expired") is False and artifact.get("workflow_run",{}).get("id")==RUN and artifact.get("workflow_run",{}).get("head_sha")==SOURCE,"artifact metadata mismatch")
    require(type(jobs.get("jobs")) is list and jobs.get("total_count")==len(jobs["jobs"]) and sorted(j.get("name") for j in jobs["jobs"])==sorted(p["job_names"]) and all(j.get("head_sha")==SOURCE and j.get("status")=="completed" and j.get("conclusion")=="success" for j in jobs["jobs"]),"all compile jobs must be complete green")
    pin_file(args.candidate_zip,p["artifact_size"],p["artifact_sha256"])
    pin_file(args.prior_manifest,12033,PRIOR_MAN);pin_file(args.prior_signature,512,PRIOR_SIG)
    require(file_sha(args.key)==PEM,"public key PEM mismatch")
    der=subprocess.run(["openssl","pkey","-pubin","-in",str(args.key),"-outform","DER"],check=True,capture_output=True).stdout
    require(sha(der)==DER,"public key DER mismatch")
    subprocess.run(["openssl","dgst","-sha256","-verify",str(args.key),"-signature",str(args.prior_signature),str(args.prior_manifest)],check=True)
    old=load(args.prior_manifest.read_bytes())
    require(set(old)=={"version","channel","windows_components","windows_component_variants"} and old["version"]=="1.5.1.5" and old["channel"]=="stable","prior release identity")
    prior=[old["windows_components"]]+old["windows_component_variants"]
    require(len(prior)==5,"exact five prior variants")
    for i,r in enumerate(prior):
        d=r["descriptor"]
        require(d["base_version"]==VERSIONS[i] and d["target_version"]=="1.5.1.5" and d["target_commit"]==PRIOR_SOURCE and d["schema"]=="trenvoq.windows.components.v1","prior lineage")
        require(r["base_files"]==rows(*BASES[i]) and d["base_inventory_sha256"]==inventory(r["base_files"]),"prior base files/digest")
        require(d["files"]==rows(*BASES[5]) and inventory(d["files"])==d["target_inventory_sha256"]==PRIOR_INV,"prior target files/digest")
    require(not args.out.exists(),"output must be new")
    args.out.mkdir(mode=0o700)
    try:
        # ZIP entries fully bounded, no extraction of arbitrary paths or links.
        with zipfile.ZipFile(args.candidate_zip) as z:
            infos=z.infolist()
            require(len(infos)==2 and {i.filename for i in infos}=={"AuroraFox.exe","provenance.json"},"exact candidate members")
            expected={"AuroraFox.exe":(p["executable_size"],p["executable_sha256"]),"provenance.json":(p["provenance_size"],p["provenance_sha256"])}
            for i in infos:
                require(not i.is_dir() and not (i.flag_bits&1) and stat.S_IFMT(i.external_attr>>16) in (0,stat.S_IFREG) and i.file_size==expected[i.filename][0],"candidate member type/size")
            exe=z.read("AuroraFox.exe"); raw=z.read("provenance.json")
        require(len(exe)==p["executable_size"] and sha(exe)==p["executable_sha256"] and len(raw)==p["provenance_size"] and sha(raw)==p["provenance_sha256"],"candidate member sha")
        q=load(raw)
        for k,v in {"schema":"trenvoq.windows.unsigned.hosted-review.v1","source_commit":SOURCE,"source_tree":TREE,"maintenance_revision":"1.6.0.0","win32_file_version":"1.6.0.0","godot_commit":"a13da4feb8d8aefc283c3763d33a2f170a18d541","executable_bytes":p["executable_size"],"executable_sha256":p["executable_sha256"],"signed":False,"signed_installed_go":False,"product_started":False,"source_provider_ready":False,"runtime_provider_ready":"unverified","ordinary_signed_switch_rollback":"not_exercised","weights_bundled":False,"full_setup":False}.items():
            require(type(q.get(k)) is type(v) and q.get(k)==v,"candidate provenance "+k)
        info=zipfile.ZipInfo("AuroraFox.exe",(1980,1,1,0,0,0));info.create_system=3;info.external_attr=(stat.S_IFREG|0o644)<<16;info.compress_type=zipfile.ZIP_DEFLATED
        with zipfile.ZipFile(args.out/ZIP,"x",allowZip64=True) as z:z.writestr(info,exe)
        overlay=args.out/ZIP; size=overlay.stat().st_size; digest=file_sha(overlay)
        require(0<size<=64*1024*1024,"more than one part: independent review needed")
        chunk=ZIP+".chunk-000"; shutil.copyfile(overlay,args.out/chunk);pin_file(args.out/chunk,size,digest)
        prefix="https://github.com/Treninem/AI/releases/download/v1.6.0.0/"
        asset={"url":prefix+ZIP,"size":size,"sha256":digest,"parts":[{"name":chunk,"url":prefix+chunk,"size":size,"sha256":digest}]}
        target=rows(p["executable_size"],p["executable_sha256"])
        recipes=[]
        for i,v in enumerate(VERSIONS):
            base=rows(*BASES[i])
            descriptor={"schema":"trenvoq.windows.components.v1","base_version":v,"target_version":"1.6.0.0","target_commit":SOURCE,"base_inventory_sha256":inventory(base),"target_inventory_sha256":inventory(target),"files":target,"overlay":{"size":size,"sha256":digest}}
            recipes.append({"descriptor":descriptor,"asset":asset,"base_files":base})
        update={"version":"1.6.0.0","channel":"stable","windows_components":recipes[0],"windows_component_variants":recipes[1:]}
        (args.out/"update.json").write_text(json.dumps(update,sort_keys=True,separators=(",",":"))+"\n",encoding="ascii",newline="\n")
        for f in args.out.iterdir(): print(file_sha(f),f.name,f.stat().st_size)
        print("PRIVATE_1600_UNSIGNED_OFFER_PREPARED exact_six_variants=true actual_button=false")
    except BaseException:
        shutil.rmtree(args.out)
        raise
def main():
    a=argparse.ArgumentParser(description=__doc__)
    for n in ("pins","run-metadata","artifact-metadata","commit-metadata","jobs-metadata","candidate-zip","prior-manifest","prior-signature","key","out"):a.add_argument("--"+n,required=True,type=Path)
    prepare(a.parse_args())
if __name__=="__main__":main()
