"""Private, same-run unsigned overlay preparation; emits no key or published data."""
import argparse, hashlib, json, pathlib, shutil, zipfile
import manifest_preflight as meta
PRIOR_EXE_SHA='87b8de9e60c707f3a214f7a843921a0935bb784c2e2257988815ef7a9625c482'
PRIOR_EXE_SIZE=115264792
PRIOR_ZIP_SHA='e23887ca3f179a5acd16489496a93a41ecc4429c72935ef18706b3a17f56cb92'
PRIOR_ZIP_SIZE=50672540
SOURCE_TREE='3f3cbb176c9a215212070b5877e6427071d05cd8'
def need(ok,msg):
    if not ok: raise ValueError(msg)
def measure(path):
    with path.open('rb') as f: return path.stat().st_size, hashlib.file_digest(f,'sha256').hexdigest()
def measure_member(z):
    infos=z.infolist()
    need(len(infos)==1 and infos[0].filename=='AuroraFox.exe' and not infos[0].is_dir(),'overlay member scope')
    i=infos[0]
    need(0<i.file_size<=200_000_000 and i.compress_type in (zipfile.ZIP_STORED,zipfile.ZIP_DEFLATED) and i.flag_bits & 1 == 0,'overlay member bounds')
    need(((i.external_attr>>16)&0o170000) in (0,0o100000) and i.external_attr&0x400==0,'overlay member type')
    with z.open(i) as f:
        need(f.read(2)==b'MZ','missing PE prefix')
        h=hashlib.sha256(b'MZ'); total=2
        while b:=f.read(1<<20):
            total+=len(b); need(total<=i.file_size,'oversized member'); h.update(b)
        need(total==i.file_size,'member length')
        return total,h.hexdigest()
def verify_zip(path,want_size,want_sha,member):
    need(measure(path)==(want_size,want_sha),'ZIP identity')
    with zipfile.ZipFile(path) as z: need(measure_member(z)==member,'ZIP executable identity')
def make_overlay(exe,out):
    expected=measure(exe)
    need(2<=expected[0]<=200_000_000,'candidate executable size')
    with exe.open('rb') as f: need(f.read(2)==b'MZ','candidate PE prefix')
    with zipfile.ZipFile(out,'x',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z: z.write(exe,'AuroraFox.exe')
    size,sha=measure(out)
    need(0<size<=64<<20,'one-chunk limit')
    verify_zip(out,size,sha,expected)
    return size,sha
def verify_candidate(source):
    target=source/'AuroraFox.exe'; p=json.loads((source/'provenance.json').read_text(encoding='utf-8-sig'))
    size,sha=measure(target)
    need(p['source_commit']==meta.SOURCE and p['source_tree']==SOURCE_TREE and p['maintenance_revision']=='1.6.0.2','candidate provenance')
    need(p['weights_bundled'] is False and p['signed'] is False and p['product_started'] is False,'candidate scope')
    need(p['executable_bytes']==size and p['executable_sha256']==sha,'candidate same-job digest')
    return target,size,sha

def prepare(source,prior_dir,prior_zip,out):
    old=meta.read_prior(prior_dir)
    target,size,sha=verify_candidate(source)
    verify_zip(prior_zip,PRIOR_ZIP_SIZE,PRIOR_ZIP_SHA,(PRIOR_EXE_SIZE,PRIOR_EXE_SHA))
    out.mkdir(exist_ok=False)
    overlay=out/meta.ZIP
    zsize,zsha=make_overlay(target,overlay)
    manifest=meta.manifest(old,sha,size,zsha,zsize)
    (out/'update.json').write_bytes((json.dumps(manifest,ensure_ascii=True,separators=(',',':'))+'\n').encode('ascii'))
    with zipfile.ZipFile(prior_zip) as z:
        with z.open('AuroraFox.exe') as i,(out/'prior.exe').open('xb') as f: shutil.copyfileobj(i,f,1<<20)
    need(measure(out/'prior.exe')==(PRIOR_EXE_SIZE,PRIOR_EXE_SHA),'extracted predecessor identity')
    print(f'M3550_UNSIGNED_EXACT_PACKAGE_READY candidate_bytes={size} candidate_sha256={sha} overlay_bytes={zsize} overlay_sha256={zsha}')
if __name__=='__main__':
    a=argparse.ArgumentParser()
    for name in ('source','prior_dir','prior_zip','out'): a.add_argument(name,type=pathlib.Path)
    args=a.parse_args(); prepare(args.source,args.prior_dir,args.prior_zip,args.out)
