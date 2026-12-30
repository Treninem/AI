"""Owner-authorized same-run Windows overlay publication. No signing key access."""
import argparse, hashlib, json, os, pathlib, shutil, subprocess, time, urllib.error, urllib.parse, urllib.request, zipfile
import manifest_preflight as meta
import prepare
REPO='Treninem/AI'
TAG='v1.6.0.1'
PRIOR='v1.6.0.0'
API='https://api.github.com/repos/'+REPO
UPLOAD='https://uploads.github.com/repos/'+REPO
FEED='https://github.com/'+REPO+'/releases/'
ASSETS=('update.json','update.sig',meta.ZIP,meta.ZIP+'.chunk-000')
TITLE='TRENVOQ AI 1.6.0.1 (Windows)'
BODY='''Обновление TRENVOQ AI 1.6.0.1 для Windows.

Исправлен запуск графического движка и сохранено использование прежней локальной модели. Добавлен отдельный точный расчёт простых арифметических задач, дробей и углов. Проверены установка предыдущей версии, подписанное обновление, откат, сохранение истории и модели в отдельной среде Windows. Это не выпуск экспериментальной версии 2.0; Android не изменён.

В настройках нажмите «Проверить обновления сейчас», затем «Обновить». Поддерживаются прямые обновления с 1.5.1.0–1.5.1.5 и 1.6.0.0 при совпадении исходных файлов. Модель не скачивается повторно. Для чистой установки пока используйте полный установщик 1.6.0.0, затем обновите приложение через настройки. Отдельный полный установщик 1.6.0.1 не входит в этот пакет. Пользовательский ПК и физический микрофон не проверялись.'''
def require(v,msg):
    if not v: raise ValueError(msg)
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*a,**kw): return None

def api(method,url,token,data=None,content_type='application/json',allow404=False):
    u=urllib.parse.urlsplit(url)
    require(u.scheme=='https' and u.netloc in ('api.github.com','uploads.github.com') and u.path.startswith('/repos/'+REPO+'/'),'API destination scope')
    if isinstance(data,dict): data=json.dumps(data,ensure_ascii=False).encode('utf-8')
    h={'Accept':'application/vnd.github+json','X-GitHub-Api-Version':'2022-11-28','User-Agent':'TRENVOQ-release-pipeline','Content-Type':content_type}
    if token: h['Authorization']='Bearer '+token
    req=urllib.request.Request(url,method=method,data=data,headers=h)
    try:
        with urllib.request.build_opener(NoRedirect()).open(req,timeout=300) as f:
            raw=f.read(4<<20); return json.loads(raw)
    except urllib.error.HTTPError as ex:
        if ex.code==404 and allow404: return None
        raise RuntimeError(f'GitHub {method} returned HTTP {ex.code}; inspect release state before retrying') from None

def validate_local(offer,source,prior,expected_manifest):
    require(offer.is_dir() and source.is_dir(),'missing exact local inputs')
    old=meta.read_prior(prior)
    mpath=offer/'update.json'; sig=offer/'update.sig'; zpath=offer/meta.ZIP
    for p in (mpath,sig,zpath): require(p.is_file() and not p.is_symlink(),'missing or linked asset')
    require(prepare.measure(mpath)[1]==expected_manifest and sig.stat().st_size==512,'same-job signed manifest identity')
    env={k:v for k,v in os.environ.items() if k not in ('GH_TOKEN','UPDATE_KEY_B64')}
    subprocess.run(['openssl','dgst','-sha256','-verify',str(source/'update/release_public.pub'),'-signature',str(sig),str(mpath)],check=True,env=env)
    require(prepare.measure(source/'update/release_public.pub')[1]==meta.KEY_SHA,'public identity')
    with zipfile.ZipFile(zpath) as z: size,sha=prepare.measure_member(z)
    zsize,zsha=prepare.measure(zpath)
    require(0<zsize<=64<<20,'overlay bound')
    manifest=json.loads(mpath.read_bytes())
    exact=meta.manifest(old,sha,size,zsha,zsize)
    require(manifest==exact,'full signed manifest reconstruction mismatch')
    require(manifest['windows_components']['descriptor']['target_commit']==meta.SOURCE,'target commit')
    chunk=offer/(meta.ZIP+'.chunk-000')
    require(not chunk.exists(),'chunk collision')
    with zpath.open('rb') as f,chunk.open('xb') as g: shutil.copyfileobj(f,g,1<<20)
    require(prepare.measure(chunk)==(zsize,zsha),'chunk bytes differ')
    pins={name:prepare.measure(offer/name) for name in ASSETS}
    print(f'M3910_SAME_JOB_SIGNED_ASSETS_OK source={meta.SOURCE} exe_sha256={sha} overlay_sha256={zsha} manifest_sha256={expected_manifest}',flush=True)
    return pins

def verify_release(r,pins,expect_draft):
    require(type(r.get('id')) is int and r.get('tag_name')==TAG and r.get('target_commitish')==meta.SOURCE and r.get('draft') is expect_draft and r.get('prerelease') is False,'release scope or state mismatch')
    assets=r.get('assets');require(type(assets) is list and len(assets)==len(pins),'release assets count')
    require({a.get('name') for a in assets}==set(pins),'unexpected asset names')
    for a in assets:
        name=a['name'];size,sha=pins[name]
        require(a.get('state')=='uploaded' and a.get('size')==size and a.get('digest')=='sha256:'+sha,'uploaded asset digest mismatch: '+name)
        require(a.get('browser_download_url')==FEED+'download/'+TAG+'/'+name,'asset URL mismatch')
    return r['id']

def fetch_public_file(url,pin):
    require(url.startswith(FEED+('latest/download/' if 'latest/download/' in url else 'download/'+TAG+'/')),'public asset destination')
    size,sha=pin; h=hashlib.sha256(); n=0
    with urllib.request.urlopen(urllib.request.Request(url,headers={'User-Agent':'TRENVOQ-public-verification','Cache-Control':'no-cache'}),timeout=120) as f:
        require(urllib.parse.urlsplit(f.geturl()).scheme=='https','non-HTTPS final file')
        while b:=f.read(1<<20):
            n+=len(b);require(n<=size,'public asset oversized');h.update(b)
    require((n,h.hexdigest())==pin,'public asset byte mismatch')

def publish(offer,pins,token):
    require(api('GET',API+'/releases/latest',token)['tag_name']==PRIOR,'latest release changed; do not overwrite')
    require(api('GET',API+'/git/ref/tags/'+TAG,token,allow404=True) is None,'tag already exists')
    require(api('GET',API+'/releases/tags/'+TAG,token,allow404=True) is None,'release already exists')
    require(not any(r.get('tag_name')==TAG for r in api('GET',API+'/releases?per_page=100',token)),'draft already exists')
    r=api('POST',API+'/releases',token,{'tag_name':TAG,'target_commitish':meta.SOURCE,'name':TITLE,'body':BODY,'draft':True,'prerelease':False})
    require(r.get('draft') is True and r.get('tag_name')==TAG and r.get('target_commitish')==meta.SOURCE and type(r.get('id')) is int and not r.get('assets'),'new draft identity')
    rid=r['id'];print(f'M3910_DRAFT_CREATED id={rid}',flush=True)
    for name in ASSETS:
        p=offer/name;require(prepare.measure(p)==pins[name],'asset changed before upload')
        u=UPLOAD+f'/releases/{rid}/assets?'+urllib.parse.urlencode({'name':name})
        a=api('POST',u,token,p.read_bytes(),'application/octet-stream')
        require(a.get('name')==name and a.get('size')==pins[name][0] and a.get('digest')=='sha256:'+pins[name][1] and a.get('state')=='uploaded','upload receipt mismatch')
        print(f'M3910_DRAFT_ASSET_OK {name} sha256={pins[name][1]} bytes={pins[name][0]}',flush=True)
    require(verify_release(api('GET',API+f'/releases/{rid}',token),pins,True)==rid,'draft ID mismatch')
    require(api('GET',API+'/releases/latest',token)['tag_name']==PRIOR,'latest changed before publish')
    tag=api('GET',API+'/git/ref/tags/'+TAG,token,allow404=True)
    require(tag is None or tag['object']=={'type':'commit','sha':meta.SOURCE,'url':API+'/git/commits/'+meta.SOURCE},'tag created unexpectedly')
    print('M3910_DRAFT_ALL_BYTES_VERIFIED',flush=True)
    require(verify_release(api('PATCH',API+f'/releases/{rid}',token,{'draft':False,'make_latest':'true'}),pins,False)==rid,'publication receipt')
    print(f'M3910_PUBLISHED id={rid} source={meta.SOURCE}',flush=True)
    # No credentials on public readback. Retry transient CDNs, not mutation.
    for attempt in range(6):
        try:
            require(verify_release(api('GET',API+'/releases/latest',None),pins,False)==rid,'public latest mismatch')
            tag=api('GET',API+'/git/ref/tags/'+TAG,None)['object'];require(tag['type']=='commit' and tag['sha']==meta.SOURCE,'public tag mismatch')
            for name in ASSETS: fetch_public_file(FEED+'download/'+TAG+'/'+name,pins[name])
            for name in ('update.json','update.sig'): fetch_public_file(FEED+'latest/download/'+name,pins[name])
            print('M3910_PUBLIC_LATEST_TAG_SIGNATURE_AND_FOUR_ASSETS_READBACK_OK',flush=True);return
        except (ValueError,RuntimeError,urllib.error.URLError,TimeoutError):
            if attempt==5: raise RuntimeError('Published but public readback not confirmed; inspect before retry') from None
            time.sleep(20)

def main():
    a=argparse.ArgumentParser();[a.add_argument(n,type=pathlib.Path) for n in ('offer','source','prior')];args=a.parse_args()
    require(os.name=='nt' and os.environ.get('RUNNER_ENVIRONMENT')=='github-hosted' and os.environ.get('GITHUB_REPOSITORY')==REPO and os.environ.get('GITHUB_EVENT_NAME')=='push' and os.environ.get('GITHUB_REF')=='refs/heads/work/trenvoq-v1601-final-m3890','exact job guard')
    require(not os.environ.get('UPDATE_KEY_B64') and bool(os.environ.get('GH_TOKEN')),'scoped release token required, signing key forbidden')
    require(args.offer.resolve().is_relative_to(pathlib.Path(os.environ['RUNNER_TEMP']).resolve()) and args.offer.name=='closed-offer' and args.source.resolve().is_relative_to(pathlib.Path(os.environ['RUNNER_TEMP']).resolve()),'owned input scope')
    pins=validate_local(args.offer,args.source,args.prior,os.environ['TQ_UNSIGNED_MANIFEST_SHA'])
    publish(args.offer,pins,os.environ['GH_TOKEN'])
if __name__=='__main__': main()
