"""Prepare unsigned component payload for exact 1510 -> 1511. No signing or publication."""
from pathlib import Path
import hashlib, json, shutil, stat, sys, zipfile

BASE_VERSION = '1.5.1.0'
TARGET_VERSION = '1.5.1.1'
SOURCE = 'fd3d872496a5f4ca8d0e8ffd7e3f03e6e8622315'
TREE = '48e4a485b1ca0fd7487054a8d710140838b9105c'
BASE = [
    {'path':'AuroraFox.exe','size':107715992,'sha256':'8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185'},
    {'path':'core_runtime/engine/aurorafox-core.gguf','size':1282439264,'sha256':'d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'},
    {'path':'core_runtime/engine/llama-server.exe','size':10240,'sha256':'489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'},
]
NAME = 'TRENVOQ-AI-Windows-components.zip'


def require(ok, why):
    if not ok:
        raise ValueError(why)


def sha(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f,'sha256').hexdigest()


def inventory(rows):
    h = hashlib.sha256(b'trenvoq.windows.inventory.v1\n')
    for r in sorted(rows,key=lambda a:a['path'].lower()):
        h.update(f"{r['path']}\t{r['size']}\t{r['sha256']}\n".encode('ascii'))
    return h.hexdigest()


def build_offer(target_sha, target_size, overlay_sha, overlay_size):
    require(len(target_sha)==64 and target_sha != BASE[0]['sha256'], 'not a new executable')
    require(0 < target_size <= 200_000_000 and 0 < overlay_size < 55_000_000, 'unexpected size')
    target = [{'path':'AuroraFox.exe','size':target_size,'sha256':target_sha}, *BASE[1:]]
    root = f'https://github.com/Treninem/AI/releases/download/v{TARGET_VERSION}/'
    chunk = NAME+'.chunk-000'
    return {'version':TARGET_VERSION,'channel':'stable','windows_components':{
        'base_files':BASE,
        'descriptor':{'schema':'trenvoq.windows.components.v1','base_version':BASE_VERSION,'target_version':TARGET_VERSION,
                      'target_commit':SOURCE,'base_inventory_sha256':inventory(BASE),'target_inventory_sha256':inventory(target),
                      'files':target,'overlay':{'size':overlay_size,'sha256':overlay_sha}},
        'asset':{'url':root+NAME,'size':overlay_size,'sha256':overlay_sha,'parts':[{'name':chunk,'url':root+chunk,'size':overlay_size,'sha256':overlay_sha}]}}}


def prepare(source, proof_path, expected_sha, expected_bytes, out):
    # The caller must pin the independently verified qualified artifact SHA.
    require(len(expected_sha)==64 and all(c in '0123456789abcdef' for c in expected_sha),'invalid candidate pin')
    require(source.stat().st_size==expected_bytes and sha(source)==expected_sha,'actual executable differs from verified pin')
    proof=json.loads(proof_path.read_bytes())
    require(proof.get('source_commit')==SOURCE and proof.get('source_tree')==TREE,'source identity mismatch')
    require(proof.get('win32_file_version')==TARGET_VERSION and proof.get('maintenance_revision')==TARGET_VERSION,'wrong version')
    require(proof.get('schema')=='trenvoq.windows.unsigned.hosted-review.v1' and proof.get('signed') is False and proof.get('weights_bundled') is False and proof.get('windows_custom_features')=='trenvoq_component_candidate','wrong provenance')
    require(proof.get('executable_sha256')==expected_sha and proof.get('executable_bytes')==expected_bytes,'provenance payload mismatch')
    out.mkdir()
    archive=out/NAME
    info=zipfile.ZipInfo('AuroraFox.exe',(1980,1,1,0,0,0));info.create_system=3;info.external_attr=(stat.S_IFREG|0o644)<<16;info.compress_type=zipfile.ZIP_DEFLATED;info.file_size=expected_bytes
    with zipfile.ZipFile(archive,'x') as z,z.open(info,'w') as w,source.open('rb') as r:
        shutil.copyfileobj(r,w)
    with zipfile.ZipFile(archive) as z:
        require(z.namelist()==['AuroraFox.exe'],'unexpected archive content')
        with z.open('AuroraFox.exe') as r:
            require(hashlib.file_digest(r,'sha256').hexdigest()==expected_sha,'overlay changed candidate bytes')
    size=archive.stat().st_size; digest=sha(archive)
    chunk=out/(NAME+'.chunk-000');shutil.copyfile(archive,chunk)
    require(sha(chunk)==digest,'chunk mismatch')
    offer=build_offer(expected_sha,expected_bytes,digest,size)
    (out/'update.json').write_text(json.dumps(offer,sort_keys=True,indent=2)+'\n',encoding='utf-8')
    print('UNSIGNED_COMPONENT_OFFER_1510_ONLY',size,digest)

if __name__=='__main__':
    if len(sys.argv)!=6:
        raise SystemExit('usage: prepare.py exe provenance expected_sha expected_bytes new_output_dir')
    prepare(Path(sys.argv[1]),Path(sys.argv[2]),sys.argv[3],int(sys.argv[4]),Path(sys.argv[5]))
