#!/usr/bin/env python3
"""Publish only the verified 1.6.0.0 asset assembly; never overwrite existing releases."""
import os, json, subprocess, hashlib, time, shutil
from pathlib import Path
REPO="Treninem/AI"
TAG="v1.6.0.0"
SOURCE="62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647"
BRANCH="work/trenvoq-v1600-release-publish"
BASE=494427878
FULL="TRENVOQ-1.6.0.0-Windows-Full-Setup.exe"
MNT="TRENVOQ-1.6.0.0-Windows-Maintenance.exe"
ZIP="TRENVOQ-AI-Windows-components.zip"
OFFER={
"update.json":(10599,"a0f705da786d10f62c82695b7236dc97355b61bbcf00a350035d97c6dda27250"),
"update.sig":(512,"f7398efe54810c60c0d51e8f890f89939d3ab8b5797faf1c782da79f99d43678"),
ZIP:(47668385,"8627d7f72c2bfbe7503e27c939440d126724925c9ce4ffb474055f9282b14c56"),
ZIP+".chunk-000":(47668385,"8627d7f72c2bfbe7503e27c939440d126724925c9ce4ffb474055f9282b14c56")}
ASSETS={**OFFER,
MNT:(38382660,"7026fa0209f8a258a75ee2cf46878e5a9c982a8c869cfd765d642175aa522d19"),
MNT+".sha256":(107,"dbac0cb8691cbd20392cd1233abeb5115220da5dd6568dfad8e6d8e15121fd6f"),
FULL+".part-00":(1572864000,"db368e67bf4d85af48980979e0a842e7c443bbdeee4caa2a67165e82d1a26985"),
FULL+".part-01":(1182803052,"219066d2ccf6bffef0b296834dbced928c08032e4f4996e100cd08b704c4deda"),
FULL+".sha256":(331,"20ebd32e1b19ac5f7541896154e70c51b9a66bb897954e7ab8470f29cbd74436"),
"Join-TRENVOQ-Setup.ps1":(2138,"fdbb045a2889e0c5039f2227d752aed8e50a65d201646904e5c644f5a4bdae35")}
NOTES="""TRENVOQ AI 1.6.0.0 для Windows.
Переработана структура настроек и навигация, сохранены ранее существовавшие параметры. Подписанный пакет содержит только обновление приложения, модель при обновлении не скачивается повторно. Проверены 23 сценария установки, обновления и отката на изолированном стенде, контрольные суммы и сборка полного установщика. По решению владельца визуальную проверку внешнего вида на обычном Windows-ПК выполняем после выпуска; она пока не подтверждена. Фактическое нажатие кнопки на публичном канале также ещё не проверено. Android и экспериментальная версия 2.0 не меняются.

Обновление с 1.5.1.0–1.5.1.5: в настройках нажмите «Проверить обновления сейчас», затем «Обновить». Для полного установщика скачайте две части, SHA256 и Join-TRENVOQ-Setup.ps1 в одну папку; скрипт собирает и проверяет EXE, не запускает его."""
def need(ok,msg):
    if not ok: raise RuntimeError(msg)
def load(raw):
    def pairs(xs):
        d={}
        for k,v in xs:
            need(k not in d,"duplicate JSON key");d[k]=v
        return d
    return json.loads(raw,object_pairs_hook=pairs)
def api(path,method="GET",body=None):
    cmd=["gh","api","--method",method,"repos/"+REPO+path]
    inp=None
    if body is not None:
        cmd+=["--input","-"];inp=json.dumps(body).encode()
    return load(subprocess.run(cmd,input=inp,check=True,capture_output=True,timeout=120).stdout)
def sha(p):
    with p.open("rb") as f:return hashlib.file_digest(f,"sha256").hexdigest()
def pin(p,r):
    need(p.is_file() and not p.is_symlink() and (p.stat().st_size,sha(p))==r,"bad asset "+p.name)
def old_latest():
    x=api("/releases/latest")
    need(x.get("id")==BASE and x.get("tag_name")=="v1.5.1.5" and x.get("draft") is False and x.get("prerelease") is False,"previous latest changed")
def matching_tags():
    x=api("/git/matching-refs/tags/"+TAG)
    need(type(x) is list,"invalid ref list")
    return [r for r in x if r.get("ref")=="refs/tags/"+TAG]
def verify_tag():
    x=matching_tags()
    need(len(x)==1 and x[0].get("object",{}).get("type")=="commit" and x[0].get("object",{}).get("sha")==SOURCE,"tag points elsewhere")
def exact_release(x,rid,draft):
    need(x.get("id")==rid and x.get("tag_name")==TAG and x.get("target_commitish")==SOURCE and x.get("draft") is draft and x.get("prerelease") is False,"release identity mismatch")
def exact_assets(rid):
    rows=api("/releases/"+str(rid)+"/assets?per_page=100")
    need(type(rows) is list and len(rows)==len(ASSETS) and {a.get("name") for a in rows}==set(ASSETS),"asset set mismatch")
    for a in rows:
        n=a["name"];s,d=ASSETS[n]
        need(a.get("state")=="uploaded" and a.get("size")==s and a.get("digest")=="sha256:"+d,"remote asset mismatch "+n)
    return rows
def main():
    need(os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted" and os.environ.get("GITHUB_REPOSITORY")==REPO and os.environ.get("GITHUB_REF")=="refs/heads/"+BRANCH and os.environ.get("RUNNER_OS")=="Linux","wrong runner")
    tmp=Path(os.environ["RUNNER_TEMP"]).resolve()
    root=tmp/("tq1600-assembly-"+os.environ["GITHUB_RUN_ID"]);out=root/"assets"
    need(root.parent==tmp and root.is_dir() and not root.is_symlink() and out.is_dir() and not out.is_symlink(),"missing assembly")
    proof=load((root/"proof/assembly-proof.json").read_bytes())
    need(proof.get("status")=="ASSEMBLY_ONLY_PASS_NOT_PUBLISHED" and proof.get("source")==SOURCE and proof.get("qualification_gates")==23 and proof.get("join_executed") is True and proof.get("published") is False,"assembly proof")
    need(proof.get("assets")=={n:{"size":s,"sha256":d} for n,(s,d) in ASSETS.items()},"assembly pin set")
    need(set(p.name for p in out.iterdir())==set(ASSETS),"exact asset set")
    for n,r in ASSETS.items():pin(out/n,r)
    key=Path(__file__).resolve().parents[3]/"update/release_public.pub"
    need(sha(key)=="32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36","public key identity")
    subprocess.run(["openssl","dgst","-sha256","-verify",str(key),"-signature",str(out/"update.sig"),str(out/"update.json")],check=True)
    old_latest()
    need(not matching_tags(),"target already tagged")
    releases=api("/releases?per_page=100&page=1")
    need(type(releases) is list and len(releases)<100 and not any(x.get("tag_name")==TAG for x in releases),"target release exists or paging required")
    c=api("/git/commits/"+SOURCE)
    need(c.get("sha")==SOURCE and c.get("tree",{}).get("sha")=="0ee76bb83716b96eede6fc4eeead60d05724e806","source tree")
    # Only now create a private draft: previous stable must stay untouched throughout upload.
    r=api("/releases","POST",{"tag_name":TAG,"target_commitish":SOURCE,"name":"TRENVOQ AI 1.6.0.0","body":NOTES,"draft":True,"prerelease":False,"generate_release_notes":False,"make_latest":"false"})
    rid=r.get("id");need(type(rid) is int and rid>0 and rid!=BASE,"draft id")
    exact_release(r,rid,True);need(not r.get("assets"),"draft not empty")
    print("DRAFT_CREATED",rid,flush=True)
    # No clobber and no retry on failed/ambiguous upload. All data verified again before publication.
    for name in sorted(ASSETS):
        subprocess.run(["gh","release","upload",TAG,str(out/name),"--repo",REPO],check=True,timeout=1800)
        print("DRAFT_ASSET_UPLOADED",name,flush=True)
    exact_release(api("/releases/"+str(rid)),rid,True)
    rows=exact_assets(rid);old_latest()
    tags=matching_tags()
    if not tags:
        # GITHUB_TOKEN-generated tag events do not start other workflows. Only exact source commit.
        r=api("/git/refs","POST",{"ref":"refs/tags/"+TAG,"sha":SOURCE})
        need(r.get("ref")=="refs/tags/"+TAG and r.get("object",{}).get("sha")==SOURCE,"tag creation mismatch")
    verify_tag()
    exact_release(api("/releases/"+str(rid)),rid,True);exact_assets(rid);old_latest()
    print("DRAFT_EXACT_10_ASSETS_VERIFIED",rid,flush=True)
    pub=api("/releases/"+str(rid),"PATCH",{"draft":False,"prerelease":False,"make_latest":"true"})
    exact_release(pub,rid,False)
    print("RELEASE_PUBLISHED",rid,flush=True)
    # Verify latest and exact tag/release after publication; allow only bounded read retries.
    for i in range(12):
        last=api("/releases/latest")
        if last.get("id")==rid:break
        time.sleep(5)
    exact_release(last,rid,False)
    verify_tag();rows=exact_assets(rid)
    print("PUBLIC_LATEST_AND_10_ASSETS_VERIFIED",rid,flush=True)
    # Public unauthenticated update URLs, both latest channel and pinned release.
    receipts=[]
    for base in ["https://github.com/"+REPO+"/releases/latest/download/","https://github.com/"+REPO+"/releases/download/"+TAG+"/"]:
        for n,r in OFFER.items():
            dest=root/"public-download"
            for attempt in range(4):
                if dest.exists():dest.unlink()
                res=subprocess.run(["curl","--fail","--silent","--show-error","--location","--proto","=https","--max-time","180","--output",str(dest),base+n])
                if res.returncode==0:break
                time.sleep(8)
            need(res.returncode==0,"public feed unavailable "+n);pin(dest,r);dest.unlink()
            receipts.append(base+n)
    result={"release":rid,"tag":TAG,"source":SOURCE,"prior":BASE,"assets":{a["name"]:{"size":a["size"],"digest":a["digest"],"id":a["id"]} for a in rows},"public_offer_verified":receipts,"visual_accepted":False,"actual_button":False}
    (root/"proof/release-publication.json").write_text(json.dumps(result,sort_keys=True,indent=2)+"\n")
    print("PUBLIC_FEED_8_DOWNLOADS_VERIFIED visual_accepted=false actual_button=false",flush=True)
if __name__=="__main__":main()
