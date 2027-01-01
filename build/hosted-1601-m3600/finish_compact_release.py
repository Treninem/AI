"""One exact release-only job. No signing key, rebuild, delete, or old publication."""
import argparse
import copy
import hashlib
import json
import os
import pathlib
import re
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
import urllib.parse

import prepare_release_draft as draft
import prepare

SOURCE = "5b0aefae4ec635cca6d7c5542046199c1a3d4387"
TREE = "4440e9ea6bae3b70c8b28c3bd7d180980ba55656"
QUAL = "5ed6f2cbe524233aff16b25f06e8ac19cfee80b4"
QUAL_TREE = "9c9bb268d990f00229d98c47bd233fa923c63f32"
RUN, JOB = 53198007872, 164738404975
NEW_ID, OLD_ID, PRIOR_ID = 506930670, 506828376, 506698783
NEW_ALIAS = "untagged-caa63e4ee33da55baff8"
OLD_ALIAS = "untagged-2427e2fd353090c4249a"
OLD_SOURCE = "dec443db76b971a637fd38e5ebd50c351237796b"
OLD_TREE = "3f48589096e77c87c717131f87d722d96dba66b8"
TAG = "v1.6.0.3"
ARCHIVE = "v1.6.0.3-precompact-private-506828376"
BRANCH = "refs/heads/work/trenvoq-v1603-compact-finish"
QUAL_BRANCH = "work/trenvoq-v1603-compact-qualification"
H = "build/hosted-1601-m3600/"
WORKFLOW = ".github/workflows/trenvoq-1603-compact-finish.yml"
PIN_PATH = H + "compact-release-pins.json"
DELTA = {WORKFLOW,H+"finish_compact_release.py",PIN_PATH}
DEPENDENCIES = {
    "prepare_release_draft.py":"157b2bda078874ae320fe06de8bf8f49226f2354",
    "prepare.py":"5ea5bbb113555a049b7b3dacf12581a70c8e0978",
    "manifest_preflight.py":"b7696b60116e6ce83d19f69c795a407ce9670c17",
}
PIN_SHA = "102ac926ad2fdd0293cf580dd64ec8468991ca383c34384d00eb4688a61f389e"
need = draft.need
PRIOR_ASSETS = {
    "TRENVOQ-AI-Windows-components.zip": (984871501,51474484,"f71a21a1eb9e39bd3fa5fdd1b756cbe70bc454ccd9c6e0aa1be67f342e64f737"),
    "TRENVOQ-AI-Windows-components.zip.chunk-000": (984871704,51474484,"f71a21a1eb9e39bd3fa5fdd1b756cbe70bc454ccd9c6e0aa1be67f342e64f737"),
    "update.json": (984871311,14101,"b13c996eb1ee3bf894f4dd590eeb244f910a26c585d255c9960c18c8254f18e9"),
    "update.sig": (984871395,512,"9a4f71616ad52d431af81a7e9dd05f34193a97a23afedbbab4b9fc5157e6c247"),
}


def clean_env():
    return {k:v for k,v in os.environ.items() if k not in ("GH_TOKEN","GITHUB_TOKEN","UPDATE_KEY_B64","AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64")}


def git(repo,*args):
    return subprocess.check_output(["git","-C",str(repo),*args],env=clean_env()).decode().strip()


def get(path,token=None,missing=False):
    return draft.api("GET",draft.API+path,token,missing=missing)


def asset_pins(rows):
    need(type(rows) is dict and set(rows)==set(draft.ASSETS),"exact four assets")
    for name,row in rows.items():
        need(type(row) is list and len(row)==3 and type(row[0]) is int and row[0]>0 and type(row[1]) is int and row[1]>0 and re.fullmatch(r"[a-f0-9]{64}",row[2]),"asset pin "+name)
    need(len({r[0] for r in rows.values()})==4 and rows["update.sig"][1]==512 and rows[draft.meta.ZIP][1:]==rows[draft.meta.ZIP+".chunk-000"][1:],"distinct assets, exact signature and chunk")
    return {name:tuple(row) for name,row in rows.items()}


def pins(value):
    need(type(value) is dict and set(value)=={"id","alias","source","tree","exe_size","exe_sha","assets","qualification_head","qualification_tree","draft_run","draft_job","older_draft_id","older_source","older_alias","older_assets","older_archive_tag"},"exact pins schema")
    need((value["id"],value["alias"],value["source"],value["tree"],value["qualification_head"],value["qualification_tree"],value["draft_run"],value["draft_job"])==(NEW_ID,NEW_ALIAS,SOURCE,TREE,QUAL,QUAL_TREE,RUN,JOB),"exact qualification provenance")
    need((value["older_draft_id"],value["older_source"],value["older_alias"],value["older_archive_tag"])==(OLD_ID,OLD_SOURCE,OLD_ALIAS,ARCHIVE),"exact old draft preservation")
    need(type(value["exe_size"]) is int and 2<=value["exe_size"]<=200_000_000 and re.fullmatch(r"[a-f0-9]{64}",value["exe_sha"]),"exact executable pin")
    new,old=asset_pins(value["assets"]),asset_pins(value["older_assets"])
    need(not ({a[0] for a in new.values()} & {a[0] for a in old.values()}),"old/new distinct")
    return new,old


def check_assets(r,assets,public=False):
    rows=r.get("assets")
    need(type(rows) is list and len(rows)==len(assets) and {a.get("name") for a in rows}==set(assets),"release asset set")
    for a in rows:
        name=a["name"]; aid,size,sha=assets[name]
        need(a.get("id")==aid and a.get("state")=="uploaded" and a.get("size")==size and a.get("digest")=="sha256:"+sha and a.get("url")==draft.API+"/releases/assets/"+str(aid),"exact asset identity "+name)
        if public:
            need(a.get("browser_download_url")==draft.FEED+"download/"+TAG+"/"+name,"public URL propagation "+name)


def old_draft(r,assets,stage,snapshot=None):
    need(r.get("id")==OLD_ID and r.get("tag_name")==stage and r.get("target_commitish")==OLD_SOURCE and r.get("draft") is True and r.get("prerelease") is False,"old draft identity")
    check_assets(r,assets)
    aliases=set()
    prefix="/"+draft.REPO+"/releases/download/"
    for a in r["assets"]:
        u=urllib.parse.urlsplit(a["browser_download_url"])
        need(u.scheme=="https" and u.netloc=="github.com" and not u.query and not u.fragment and u.path.startswith(prefix),"old draft asset browser origin")
        parts=u.path[len(prefix):].split("/")
        need(len(parts)==2 and parts[1]==a["name"],"old draft member path")
        alias=parts[0]
        if stage==TAG: need(alias==OLD_ALIAS,"exact original private asset alias")
        else: need(alias in (OLD_ALIAS,stage,TAG) or re.fullmatch(r"untagged-[a-f0-9]+",alias),"old private archived alias")
        aliases.add(alias)
    need(len(aliases)==1,"old draft common alias")
    before={k:r.get(k) for k in ("name","body","target_commitish","draft","prerelease")}
    if snapshot is not None: need(before==snapshot,"old draft title/body/source/state changed")
    return before


def new_draft(r,assets):
    expected={n:(size,sha) for n,(_,size,sha) in assets.items()}
    need(draft.check_draft(r,expected,NEW_ID)==(NEW_ALIAS,assets),"exact corrected signed private draft changed")


def prior_release(token=None,latest=False):
    r=get("/releases/latest" if latest else "/releases/"+str(PRIOR_ID),token)
    need(r.get("id")==PRIOR_ID and r.get("tag_name")==draft.PRIOR and r.get("target_commitish")==draft.meta.PRIOR and r.get("draft") is False and r.get("prerelease") is False,"previous published release changed")
    check_assets(r,PRIOR_ASSETS)
    for a in r["assets"]:
        need(a.get("browser_download_url")==draft.FEED+"download/"+draft.PRIOR+"/"+a["name"],"prior published asset URL changed")
    tag=get("/git/ref/tags/"+draft.PRIOR,token)["object"]
    need(tag.get("type")=="commit" and tag.get("sha")==draft.meta.PRIOR,"previous tag changed")


def no_public(tag,token):
    need(get("/git/ref/tags/"+tag,token,missing=True) is None,"unexpected tag ref "+tag)
    need(get("/releases/tags/"+tag,None,missing=True) is None,"unexpected public release "+tag)


def list_relevant(token,old_stage):
    found=[]
    for page in range(1,21):
        rs=get("/releases?per_page=100&page="+str(page),token)
        need(type(rs) is list,"release pagination")
        found.extend((r.get("id"),r.get("tag_name"),r.get("draft")) for r in rs if r.get("tag_name") in (TAG,draft.TAG,ARCHIVE))
        if len(rs)<100: break
    else: raise ValueError("release listing exceeded bound")
    need(set(found)=={(OLD_ID,old_stage,True),(NEW_ID,draft.TAG,True)} and len(found)==2,"unexpected competing draft or release")


def before(token,new_assets,old_assets,old_stage,snapshot=None):
    prior_release(token,True)
    for t in (TAG,draft.TAG,ARCHIVE): no_public(t,token)
    old=get("/releases/"+str(OLD_ID),token)
    old_snapshot=old_draft(old,old_assets,old_stage,snapshot)
    new_draft(get("/releases/"+str(NEW_ID),token),new_assets)
    list_relevant(token,old_stage)
    return old_snapshot


def verify_run(token):
    run=get("/actions/runs/"+str(RUN),token)
    need((run.get("id"),run.get("head_sha"),run.get("head_branch"),run.get("status"),run.get("conclusion"),run.get("event"))==(RUN,QUAL,QUAL_BRANCH,"completed","success","push"),"exact successful native run")
    jobs=get("/actions/runs/"+str(RUN)+"/jobs?per_page=100",token)
    need(jobs.get("total_count")==1 and len(jobs.get("jobs",[]))==1,"one successful native job")
    job=jobs["jobs"][0]
    need(job.get("id")==JOB and job.get("run_id")==RUN and job.get("status")=="completed" and job.get("conclusion")=="success" and job.get("name")=="qualify","exact completed Windows qualification")


def patch_once(rid,payload,token):
    # Only the two exact owner-approved mutations, never retry uncertain PATCH.
    need((rid==OLD_ID and payload=={"tag_name":ARCHIVE}) or (rid==NEW_ID and payload=={"tag_name":TAG,"target_commitish":SOURCE,"draft":False,"make_latest":"true"}),"exact release mutation scope")
    req=urllib.request.Request(draft.API+"/releases/"+str(rid),method="PATCH",data=json.dumps(payload).encode("utf-8"),headers={"User-Agent":"TRENVOQ-finish-exact-compact","Accept":"application/vnd.github+json","X-GitHub-Api-Version":"2022-11-28","Content-Type":"application/json","Authorization":"Bearer "+token})
    try:
        with urllib.request.build_opener(draft.NoRedirect()).open(req,timeout=60) as f: return json.load(f)
    except (urllib.error.URLError,TimeoutError):
        raise RuntimeError("Exact release mutation outcome uncertain; inspect IDs, do not repeat PATCH") from None


def published(r,assets,public_urls=False):
    need(r.get("id")==NEW_ID and r.get("tag_name")==TAG and r.get("target_commitish")==SOURCE and r.get("draft") is False and r.get("prerelease") is False and r.get("name")==draft.TITLE and r.get("body")==draft.BODY,"published identity/notes")
    check_assets(r,assets,public_urls)


def public_asset(name,path,pin,latest):
    _,size,sha=pin
    url=draft.FEED+("latest/download/" if latest else "download/"+TAG+"/")+name
    for _ in range(5):
        try: response=draft.safe_open(url); break
        except urllib.error.HTTPError as ex:
            if ex.code not in (301,302,303,307,308): raise RuntimeError("public download HTTP "+str(ex.code)) from None
            url=ex.headers["Location"]
    else: raise RuntimeError("too many public redirects")
    draft.stream_asset(response,path,size,sha)


def validate(files,source,prior,info,assets):
    observed,size,sha=draft.validate_local(files,source,prior,assets["update.json"][2],False)
    need((size,sha)==(info["exe_size"],info["exe_sha"]) and observed=={n:(s,h) for n,(_,s,h) in assets.items()},"exact signed corrected component bytes")


def public_readback(info,assets,old_assets,snapshot,source,prior,root,token):
    for attempt in range(8):
        try:
            published(get("/releases/latest",None),assets,True)
            published(get("/releases/tags/"+TAG,None),assets,True)
            ref=get("/git/ref/tags/"+TAG,None)["object"]
            need(ref.get("type")=="commit" and ref.get("sha")==SOURCE,"published exact product tag")
            prior_release(None,False)
            old_draft(get("/releases/"+str(OLD_ID),token),old_assets,ARCHIVE,snapshot)
            for t in (draft.TAG,ARCHIVE): no_public(t,token)
            with tempfile.TemporaryDirectory(dir=root,prefix="public-readback-") as temp:
                for latest in (False,True):
                    p=pathlib.Path(temp)/("latest" if latest else "tag"); p.mkdir()
                    for n in draft.ASSETS: public_asset(n,p/n,assets[n],latest)
                    validate(p,source,prior,info,assets)
            print("TQ1603_COMPACT_PUBLIC_TAG_LATEST_ALL_FOUR_SIGNED_BYTES_OK",NEW_ID,SOURCE,TREE,flush=True)
            return
        except (ValueError,RuntimeError,urllib.error.URLError,TimeoutError,FileExistsError,subprocess.CalledProcessError):
            if attempt==7: raise RuntimeError("Published but public readback unconfirmed; inspect existing release, do not republish") from None
            time.sleep(20)


def main():
    a=argparse.ArgumentParser();a.add_argument("pins",type=pathlib.Path);args=a.parse_args()
    need(os.environ.get("GITHUB_REPOSITORY")==draft.REPO and os.environ.get("GITHUB_REF")==BRANCH and os.environ.get("GITHUB_EVENT_NAME")=="push" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted","exact release-only job guard")
    need(not os.environ.get("UPDATE_KEY_B64") and not os.environ.get("AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64") and bool(os.environ.get("GH_TOKEN")),"scoped token only; no signing key")
    token=os.environ.pop("GH_TOKEN");repo=pathlib.Path(os.environ["GITHUB_WORKSPACE"]).resolve()
    need(args.pins.resolve()==repo/PIN_PATH and hashlib.sha256(args.pins.read_bytes()).hexdigest()==PIN_SHA,"exact reviewed release pins")
    need(git(repo,"rev-parse","HEAD^")==QUAL and git(repo,"rev-parse","HEAD")==os.environ["GITHUB_SHA"] and git(repo,"rev-parse",QUAL+"^{tree}")==QUAL_TREE,"exact finish branch ancestry")
    need(set(git(repo,"diff","--no-renames","--name-only",QUAL,"HEAD").splitlines())==DELTA,"release-only delta")
    need(git(repo,"rev-parse",SOURCE+"^{tree}")==TREE and git(repo,"rev-parse",SOURCE+"^")==OLD_SOURCE and git(repo,"rev-parse",OLD_SOURCE+"^{tree}")==OLD_TREE,"exact reviewed product lineage")
    need(len(git(repo,"ls-tree","-r",SOURCE).splitlines())==7940,"exact product entry count")
    for rel,blob in DEPENDENCIES.items():
        need(git(repo,"rev-parse","HEAD:"+H+rel)==blob and git(repo,"hash-object","--no-filters",str(repo/H/rel))==blob,"exact verification code "+rel)
    need(not git(repo,"status","--porcelain","--untracked-files=all"),"clean exact checkout")
    info=json.loads(args.pins.read_bytes());new_assets,old_assets=pins(info)
    verify_run(token)
    snapshot=before(token,new_assets,old_assets,TAG)
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"],prefix="tq1603-compact-finish-") as td:
        root=pathlib.Path(td);source=root/"exact-product"; prior=repo/H/"prior1602"
        subprocess.run(["git","-C",str(repo),"worktree","add","--detach",str(source),SOURCE],env=clean_env(),check=True,stdout=subprocess.DEVNULL)
        try:
            files=root/"verified-draft";files.mkdir()
            for n in draft.ASSETS: draft.download(n,files/n,new_assets[n],token)
            validate(files,source,prior,info,new_assets)
            print("TQ1603_COMPACT_INDEPENDENT_DRAFT_SIGNED_BYTES_OK",NEW_ID,info["exe_sha"],flush=True)
            before(token,new_assets,old_assets,TAG,snapshot)
            # Old private draft currently occupies the intended staging name. Move only that metadata field.
            old_draft(patch_once(OLD_ID,{"tag_name":ARCHIVE},token),old_assets,ARCHIVE,snapshot)
            before(token,new_assets,old_assets,ARCHIVE,snapshot)
            print("TQ1603_OLDER_DRAFT_PRESERVED_PRIVATE",OLD_ID,ARCHIVE,flush=True)
            response=patch_once(NEW_ID,{"tag_name":TAG,"target_commitish":SOURCE,"draft":False,"make_latest":"true"},token)
            # API mutation response can retain stale browser asset aliases; exact metadata is checked now, public URLs and bytes below.
            published(response,new_assets,False)
            print("TQ1603_COMPACT_PUBLISHED",NEW_ID,SOURCE,flush=True)
            public_readback(info,new_assets,old_assets,snapshot,source,prior,root,token)
        finally:
            subprocess.run(["git","-C",str(repo),"worktree","remove","--force",str(source)],env=clean_env(),check=True)


if __name__=="__main__": main()
