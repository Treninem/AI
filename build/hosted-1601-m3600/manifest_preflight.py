"""Read-only qualification manifest construction/preflight; no signing or network."""
import argparse, copy, hashlib, json, pathlib, re, subprocess
SOURCE='4c66f4471d90efe9abd04a5051af5b8d4b24a39b'
PRIOR='22ea3b90dbffb808548764eadeb3d4f37248c54b'
OLD_SHA='02f8df4385494aa4ceb6ee7cb1232b04d1eca8b14ba789d29b7123a4639c9703'
SIG_SHA='2b3da4866060973cd2cbb40f5cac055f537c37390d0453beca87eddcc1d4b0e2'
KEY_SHA='32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36'
VERSIONS=['1.5.1.'+str(i) for i in range(6)]+['1.6.0.0','1.6.0.1']
ZIP='TRENVOQ-AI-Windows-components.zip'
PREFIX='https://github.com/Treninem/AI/releases/download/v1.6.0.2/'
def check(ok,why):
    if not ok: raise ValueError(why)
def sha(b): return hashlib.sha256(b).hexdigest()
def digest_ok(s): return type(s) is str and bool(re.fullmatch('[a-f0-9]{64}',s)) and s!='0'*64
def row_ok(r): return set(r)=={'path','size','sha256'} and type(r['size']) is int and r['size']>0 and digest_ok(r['sha256'])
def inventory(rows):
    check(len(rows)==3 and all(row_ok(r) for r in rows) and {r['path'] for r in rows}=={'AuroraFox.exe','core_runtime/engine/aurorafox-core.gguf','core_runtime/engine/llama-server.exe'},'wrong inventory')
    return sha(('trenvoq.windows.inventory.v1\n'+''.join(f'{r["path"]}\t{r["size"]}\t{r["sha256"]}\n' for r in sorted(rows,key=lambda a:a['path'].lower()))).encode('ascii'))
def read_prior(root):
    files=[root/n for n in ('update.json','update.sig','release_public.pub')]
    for p,h in zip(files,(OLD_SHA,SIG_SHA,KEY_SHA)): check(sha(p.read_bytes())==h,'prior byte mismatch '+p.name)
    subprocess.run(['openssl','dgst','-sha256','-verify',str(files[2]),'-signature',str(files[1]),str(files[0])],check=True,capture_output=True)
    return json.loads(files[0].read_bytes())
def manifest(old,exe_sha,exe_size,zip_sha,zip_size):
    check(digest_ok(exe_sha) and type(exe_size) is int and exe_size>0 and digest_ok(zip_sha) and type(zip_size) is int and zip_size>0,'candidate pins')
    check(set(old)=={'version','channel','windows_components','windows_component_variants'} and old['version']=='1.6.0.1' and old['channel']=='stable','prior identity')
    prev=[old['windows_components']]+old['windows_component_variants']
    check(len(prev)==7,'prior count')
    check([r['descriptor']['base_version'] for r in prev]==['1.6.0.0']+VERSIONS[:6],'prior canonical order')
    prev=prev[1:]+prev[:1]
    prior_target=prev[0]['descriptor']['files']; inv=inventory(prior_target)
    check(prior_target[0]=={'path':'AuroraFox.exe','size':115264792,'sha256':'87b8de9e60c707f3a214f7a843921a0935bb784c2e2257988815ef7a9625c482'},'prior executable')
    check(exe_sha!=prior_target[0]['sha256'],'unchanged executable')
    target=copy.deepcopy(prior_target); target[0].update(size=exe_size,sha256=exe_sha)
    check(target[1:]==prior_target[1:],'unchanged engine and model')
    target_inv=inventory(target)
    bases=[]
    for i,r in enumerate(prev):
        d=r['descriptor']; b=r['base_files']
        check(d['schema']=='trenvoq.windows.components.v1' and d['base_version']==VERSIONS[i] and d['target_version']=='1.6.0.1' and d['target_commit']==PRIOR,'prior identity/lineage')
        check(d['files']==prior_target and d['target_inventory_sha256']==inv and d['base_inventory_sha256']==inventory(b) and b[1:]==prior_target[1:],'prior inventory')
        bases.append(copy.deepcopy(b))
    bases.append(copy.deepcopy(prior_target)); chunk=ZIP+'.chunk-000'
    asset={'url':PREFIX+ZIP,'size':zip_size,'sha256':zip_sha,'parts':[{'name':chunk,'url':PREFIX+chunk,'size':zip_size,'sha256':zip_sha}]}
    records=[]
    for v,b in zip(VERSIONS,bases):
        records.append({'asset':copy.deepcopy(asset),'base_files':b,'descriptor':{'schema':'trenvoq.windows.components.v1','base_version':v,'target_version':'1.6.0.2','target_commit':SOURCE,'base_inventory_sha256':inventory(b),'target_inventory_sha256':target_inv,'files':copy.deepcopy(target),'overlay':{'size':zip_size,'sha256':zip_sha}}})
    # Canonical latest baseline and seven direct older variants. No publication occurs.
    return {'version':'1.6.0.2','channel':'stable','windows_components':records[-1],'windows_component_variants':records[:-1]}

def selftest(root):
    old=read_prior(root); args=('1'*64,108231304,'2'*64,49000000)
    m=manifest(old,*args); rs=[m['windows_components']]+m['windows_component_variants']
    checks=0
    for r,v in zip(rs,['1.6.0.1']+VERSIONS[:-1]):
        d=r['descriptor']; assert d['base_version']==v; assert inventory(r['base_files'])==d['base_inventory_sha256']; assert inventory(d['files'])==d['target_inventory_sha256']; assert d['files'][1:]==r['base_files'][1:]; assert d['files'][0]['sha256']==args[0]; assert r['asset']['parts'][0]['sha256']==r['asset']['sha256']==d['overlay']['sha256']; checks+=6
    for transform in (lambda x:x.update(version='1.5.1.5'),lambda x:x['windows_component_variants'].pop(),lambda x:x['windows_components']['descriptor'].update(target_commit='bad'),lambda x:x['windows_component_variants'][0]['base_files'][1].update(size=2),lambda x:x['windows_components']['descriptor']['files'][1].update(size=2)):
        bad=copy.deepcopy(old); transform(bad)
        try: manifest(bad,*args)
        except ValueError: checks+=1
        else: raise AssertionError('bad prior accepted')
    for invalid in [('0'*64,3,'2'*64,9),('abc',3,'2'*64,9),('1'*64,False,'2'*64,9),('1'*64,3,'2'*64,0)]:
        try: manifest(old,*invalid)
        except ValueError: checks+=1
        else: raise AssertionError('bad candidate accepted')
    print(f'M3540_UNSIGNED_METADATA_SELFTEST_OK checks={checks} direct_variants=8 prior_signature_verified=true synthetic_candidate=true no_signing=true no_published_files=true')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('prior',type=pathlib.Path);a=p.parse_args();selftest(a.prior)
