"""Acquire exact existing artifact, verify and stage only installer in runner-owned dir."""
import hashlib, json, os, pathlib, shutil, sys, urllib.error, urllib.parse, urllib.request, zipfile
from verify_archive import OUTER_SIZE, OUTER_SHA, FILES, digest, outer_entries, verify
API='https://api.github.com/repos/Treninem/AI/actions/artifacts/17196518936/zip'
class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs): return None
def allowed(url):
    p=urllib.parse.urlsplit(url)
    h=p.hostname or ''
    return p.scheme=='https' and p.port in (None,443) and not p.username and not p.password and not p.fragment and (h.endswith('.blob.core.windows.net') or h.endswith('.actions.githubusercontent.com') or h.endswith('.githubusercontent.com'))
def acquire(root):
    root=pathlib.Path(root)
    if not root.is_dir() or root.is_symlink() or any(root.iterdir()): raise ValueError('root must be new, empty, owned directory')
    if shutil.disk_usage(root).free < OUTER_SIZE + max(x[0] for x in FILES.values()) + 1024**3: raise ValueError('insufficient disk headroom for archive verification')
    opener=urllib.request.build_opener(NoRedirect())
    token=os.environ.pop('BENCH_READ_TOKEN')
    req=urllib.request.Request(API,headers={'Authorization':'Bearer '+token,'Accept':'application/vnd.github+json','X-GitHub-Api-Version':'2022-11-28','User-Agent':'TRENVOQ-closed-benchmark'})
    try:
        try:
            with opener.open(req,timeout=60): raise ValueError('expected artifact redirect')
        except urllib.error.HTTPError as e:
            if e.code not in (301,302,303,307,308): raise ValueError('GitHub API status '+str(e.code)) from None
            url=e.headers.get('Location','')
            e.close()
    finally: del token,req
    if not allowed(url): raise ValueError('unexpected artifact redirect host')
    target=root/'outer.zip'
    try:
        with opener.open(urllib.request.Request(url,headers={'User-Agent':'TRENVOQ-closed-benchmark','Accept-Encoding':'identity'}),timeout=120) as r,target.open('xb') as f:
            if r.status!=200:raise ValueError('artifact status')
            if r.headers.get('Content-Length') and int(r.headers['Content-Length'])!=OUTER_SIZE:raise ValueError('artifact size header mismatch')
            if digest(r,f,OUTER_SIZE)!=(OUTER_SIZE,OUTER_SHA):raise ValueError('artifact hash mismatch')
    except Exception as e:raise ValueError('artifact download failed: '+type(e).__name__) from None
    proof=verify(target,root/'portable-verification')
    setup=next(n for n in FILES if n.endswith('.exe'))
    with zipfile.ZipFile(target) as z:
        entries=outer_entries(z,FILES,True)
        with z.open(entries[setup]) as stream,(root/setup).open('xb') as out:
            if digest(stream,out,FILES[setup][0])!=FILES[setup]:raise ValueError('setup staging hash mismatch')
    target.unlink()
    print('M4270_EXACT_ARTIFACT_VERIFIED '+json.dumps(proof,sort_keys=True),flush=True)
    (root/'proof.json').write_text(json.dumps(proof,sort_keys=True),encoding='utf-8')
if __name__=='__main__':
    try: acquire(sys.argv[1])
    except Exception as e:
        # Never print a signed redirect URL, token, or an exception repr containing a URL.
        print('M4270_ACQUISITION_FAILED '+type(e).__name__+': '+str(e)[:200] if isinstance(e,ValueError) else 'M4270_ACQUISITION_FAILED '+type(e).__name__,file=sys.stderr)
        sys.exit(1)
