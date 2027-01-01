"""Verify the released 1600 -> 1602 -> exact candidate transition, without signing.
No journal synthesis: the runtime harness must perform both actual helper commits.
"""
import argparse, copy, json, pathlib, shutil, subprocess
import manifest_preflight as meta
import prepare

PINS1600=('a0f705da786d10f62c82695b7236dc97355b61bbcf00a350035d97c6dda27250',
          'f7398efe54810c60c0d51e8f890f89939d3ab8b5797faf1c782da79f99d43678',meta.KEY_SHA)
COMMIT1600='62e2ebc9cd3c14c54c06ef38b6416ce47ca5a647'
NAMES=('update.json','update.sig','release_public.pub')

def read_1600(root):
    paths=[root/n for n in NAMES]
    for p,pin in zip(paths,PINS1600):
        meta.check(meta.sha(p.read_bytes())==pin,'1600 signed input bytes '+p.name)
    subprocess.run(['openssl','dgst','-sha256','-verify',str(paths[2]),'-signature',str(paths[1]),str(paths[0])],check=True,capture_output=True)
    return json.loads(paths[0].read_bytes())

def check_chain(old,bridge,candidate):
    p=old['windows_components']; c=candidate['windows_components']
    variants=[r for r in bridge['windows_component_variants'] if r['descriptor']['base_version']=='1.6.0.0']
    meta.check(len(variants)==1,'unique 1600 direct bridge'); b=variants[0]
    pd,bd,cd=(r['descriptor'] for r in (p,b,c))
    meta.check([x['version'] for x in (old,bridge,candidate)]==['1.6.0.0','1.6.0.3','1.6.1.0'],'chain versions')
    meta.check([d['target_version'] for d in (pd,bd,cd)]==['1.6.0.0','1.6.0.3','1.6.1.0'] and [d['target_commit'] for d in (pd,bd,cd)]==[COMMIT1600,meta.PRIOR,meta.SOURCE],'chain commits')
    meta.check([bd['base_version'],cd['base_version']]==['1.6.0.0','1.6.0.3'],'chain bases')
    for r in (p,b,c):
        d=r['descriptor']
        meta.check(d['base_inventory_sha256']==meta.inventory(r['base_files']) and d['target_inventory_sha256']==meta.inventory(d['files']),'chain inventory digest')
        meta.check(r['base_files'][1:]==d['files'][1:],'model or engine changed')
    meta.check(pd['files']==b['base_files'] and bd['files']==c['base_files'],'non-contiguous signed inventories')
    meta.check(bd['overlay']=={'size':prepare.PRIOR_ZIP_SIZE,'sha256':prepare.PRIOR_ZIP_SHA},'bridge package identity')
    meta.check(bd['files'][0]=={'path':'AuroraFox.exe','size':prepare.PRIOR_EXE_SIZE,'sha256':prepare.PRIOR_EXE_SHA},'bridge executable identity')
    return b,c

def preserve(prior1600,prior1603,oldzip,offer):
    old=read_1600(prior1600); bridge=meta.read_prior(prior1603)
    candidate=json.loads((offer/'update.json').read_bytes())
    check_chain(old,bridge,candidate)
    prepare.verify_zip(oldzip,prepare.PRIOR_ZIP_SIZE,prepare.PRIOR_ZIP_SHA,(prepare.PRIOR_EXE_SIZE,prepare.PRIOR_EXE_SHA))
    target=offer/'published1603-bridge'; target.mkdir(exist_ok=False)
    for n in NAMES:
        with (prior1603/n).open('rb') as src,(target/n).open('xb') as dst: shutil.copyfileobj(src,dst)
    with oldzip.open('rb') as src,(target/meta.ZIP).open('xb') as dst: shutil.copyfileobj(src,dst,1<<20)
    meta.read_prior(target)
    prepare.verify_zip(target/meta.ZIP,prepare.PRIOR_ZIP_SIZE,prepare.PRIOR_ZIP_SHA,(prepare.PRIOR_EXE_SIZE,prepare.PRIOR_EXE_SHA))
    print('TQ1610_SEQUENTIAL_BRIDGE_INPUT_VERIFIED 1600_1603_1610 EXACT_SIGNED_PREDECESSORS NO_NATIVE_COMMIT_YET')

def selftest(prior1600,prior1603):
    if not meta.digest_ok(meta.SOURCE+"0"*24): meta.SOURCE="a"*40 # synthetic only
    old=read_1600(prior1600); bridge=meta.read_prior(prior1603); candidate=meta.manifest(bridge,'1'*64,108231304,'2'*64,49000000)
    check_chain(old,bridge,candidate); checks=1
    mutations=[(0,lambda x:x.update(version='1.5.1.5')),(1,lambda x:next(r for r in x['windows_component_variants'] if r['descriptor']['base_version']=='1.6.0.0')['descriptor'].update(base_version='1.5.1.5')),(1,lambda x:next(r for r in x['windows_component_variants'] if r['descriptor']['base_version']=='1.6.0.0')['descriptor']['overlay'].update(size=1)),(2,lambda x:x['windows_components']['descriptor'].update(target_commit='f'*40)),(2,lambda x:x['windows_components']['base_files'][0].update(sha256='3'*64)),(2,lambda x:x['windows_components']['descriptor']['files'][1].update(size=5)),(0,lambda x:x['windows_components']['descriptor']['files'][0].update(size=5))]
    for i,mutate in mutations:
        copies=copy.deepcopy([old,bridge,candidate]); mutate(copies[i])
        try: check_chain(*copies)
        except ValueError: checks+=1
        else: raise AssertionError('modified chain accepted')
    print(f'TQ1610_SEQUENTIAL_BRIDGE_STATIC_OK checks={checks} real_prior_signatures=2 synthetic_candidate=true no_native_commit=true')
if __name__=='__main__':
    p=argparse.ArgumentParser(); p.add_argument('prior1600',type=pathlib.Path); p.add_argument('prior1603',type=pathlib.Path); p.add_argument('--oldzip',type=pathlib.Path); p.add_argument('--offer',type=pathlib.Path); a=p.parse_args()
    if a.oldzip is None and a.offer is None: selftest(a.prior1600,a.prior1603)
    elif a.oldzip is not None and a.offer is not None: preserve(a.prior1600,a.prior1603,a.oldzip,a.offer)
    else: p.error('supply both --oldzip and --offer')
