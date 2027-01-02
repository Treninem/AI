"""Read exact public v1.6.0.0 split installer; no credentials, no extra part files."""
import argparse
import hashlib
import os
import pathlib
import shutil
import urllib.parse
import urllib.request

BASE='https://github.com/Treninem/AI/releases/download/v1.6.0.0/'
NAME='TRENVOQ-1.6.0.0-Windows-Full-Setup.exe'
PARTS=((NAME+'.part-00',1572864000,'db368e67bf4d85af48980979e0a842e7c443bbdeee4caa2a67165e82d1a26985'),(NAME+'.part-01',1182803052,'219066d2ccf6bffef0b296834dbced928c08032e4f4996e100cd08b704c4deda'))
TOTAL=2755667052
DIGEST='9b41b9124daa1c6816265f9d260fe3d03ee629bbf5429cefacfc8e0dd249dc94'
HOSTS=frozenset(('github.com','release-assets.githubusercontent.com','objects.githubusercontent.com'))

def valid_url(url):
    p=urllib.parse.urlsplit(url)
    return p.scheme=='https' and p.hostname in HOSTS and p.port in (None,443) and p.username is None and p.password is None

class StrictRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,req,fp,code,msg,headers,newurl):
        if not valid_url(newurl):
            raise ValueError('Unapproved redirect')
        return super().redirect_request(req,fp,code,msg,headers,newurl)

def append_verified(stream,out,size,digest,total_hash):
    h=hashlib.sha256(); count=0
    while True:
        b=stream.read(min(1024*1024,size-count+1))
        if not b: break
        count+=len(b)
        if count>size: raise ValueError('Part longer than pinned size')
        out.write(b); h.update(b); total_hash.update(b)
    if count!=size or h.hexdigest()!=digest: raise ValueError('Part size or SHA256 mismatch')
    return count

def acquire(root):
    root=pathlib.Path(root)
    if os.name!='nt' or os.environ.get('RUNNER_ENVIRONMENT')!='github-hosted' or os.environ.get('GITHUB_REPOSITORY')!='Treninem/AI' or os.environ.get('GITHUB_REF')!='refs/heads/work/trenvoq-v1610-completion-observation-qualification': raise ValueError('Owned Windows runner only')
    target=pathlib.Path(os.environ['RUNNER_TEMP']).resolve()/'tq-full-prior-m3750'
    if root.resolve()!=target or not root.is_dir() or root.is_symlink() or any(root.iterdir()): raise ValueError('Owned empty root only')
    if shutil.disk_usage(root).free<10*1024**3: raise ValueError('Insufficient free disk for full installer and extraction')
    if sum(z[1] for z in PARTS)!=TOTAL: raise ValueError('Invalid pins')
    out=root/NAME; partial=root/(NAME+'.partial')
    opener=urllib.request.build_opener(StrictRedirect())
    total=hashlib.sha256(); count=0
    try:
        with partial.open('xb') as f:
            for name,size,digest in PARTS:
                url=BASE+name
                if not valid_url(url): raise ValueError('Unapproved source')
                request=urllib.request.Request(url,headers={'User-Agent':'TRENVOQ-closed-install-check','Accept-Encoding':'identity'})
                with opener.open(request,timeout=60) as response:
                    if response.status!=200 or not valid_url(response.geturl()): raise ValueError('Unexpected HTTP source/status')
                    declared=response.headers.get('Content-Length')
                    if declared is not None and int(declared)!=size: raise ValueError('Unexpected content length')
                    count+=append_verified(response,f,size,digest,total)
                print(f'M3750_PART_VERIFIED name={name} bytes={size} sha256={digest}',flush=True)
            f.flush(); os.fsync(f.fileno())
        if count!=TOTAL or total.hexdigest()!=DIGEST or partial.stat().st_size!=TOTAL: raise ValueError('Joined file verification failed')
        if out.exists(): raise ValueError('Existing output')
        partial.rename(out)
        print(f'M3750_JOINED_FULL_SETUP_VERIFIED bytes={TOTAL} sha256={DIGEST}',flush=True)
    finally:
        if partial.exists(): partial.unlink()

if __name__=='__main__':
    p=argparse.ArgumentParser(); p.add_argument('root'); acquire(p.parse_args().root)
