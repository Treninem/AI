"""Closed unsigned manifest/overlay prep. Exact 1514 -> 1515 EXE only. No publishing."""
import hashlib,json,stat,sys,zipfile,shutil
from pathlib import Path
TARGET='1.5.1.5'; SOURCE='a4b180325ca82b3d4d18bcf3dd6344ebd750c913'; TREE='40521110a789c07429dd21d6f924109c67fcb245'
BASE='1.5.1.4'; NAME='TRENVOQ-AI-Windows-components.zip'
BASE_EXE={'path':'AuroraFox.exe','size':107835512,'sha256':'5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a'}
PREVIOUS={'1.5.1.0':(107715992,'8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185'),'1.5.1.1':(107720480,'8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99'),'1.5.1.2':(107724088,'afbb033d4847c752dff70f3266a321d683aa3ad2872bfad0eb49261bf7d37254'),'1.5.1.3':(107738080,'a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0'),'1.5.1.4':(BASE_EXE['size'],BASE_EXE['sha256'])}
FIXED=[{'path':'core_runtime/engine/aurorafox-core.gguf','size':1282439264,'sha256':'d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'},{'path':'core_runtime/engine/llama-server.exe','size':10240,'sha256':'489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'}]
def require(ok,why):
 if not ok: raise ValueError(why)
def sha(path):
 with path.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def inv(rows):
 h=hashlib.sha256(b'trenvoq.windows.inventory.v1\n')
 for r in sorted(rows,key=lambda a:a['path'].lower()):h.update(f"{r['path']}\t{r['size']}\t{r['sha256']}\n".encode('ascii'))
 return h.hexdigest()
def manifest(target_size,target_sha,zip_size,zip_sha):
 require(0<target_size<=200_000_000 and 0<zip_size<55_000_000,'unexpected size')
 require(all(len(h)==64 and all(c in '0123456789abcdef' for c in h) for h in (target_sha,zip_sha)) and target_sha!=BASE_EXE['sha256'],'invalid candidate identity')
 new=[{'path':'AuroraFox.exe','size':target_size,'sha256':target_sha},*FIXED]
 url=f'https://github.com/Treninem/AI/releases/download/v{TARGET}/{NAME}'
 asset={'url':url,'size':zip_size,'sha256':zip_sha,'parts':[{'name':NAME+'.chunk-000','url':url+'.chunk-000','size':zip_size,'sha256':zip_sha}]}
 variants=[]
 for base,(old_size,old_sha) in PREVIOUS.items():
  require(target_sha!=old_sha,'candidate equals an old release');old=[{'path':'AuroraFox.exe','size':old_size,'sha256':old_sha},*FIXED]
  variants.append({'descriptor':{'schema':'trenvoq.windows.components.v1','base_version':base,'target_version':TARGET,'target_commit':SOURCE,'base_inventory_sha256':inv(old),'target_inventory_sha256':inv(new),'files':new,'overlay':{'size':zip_size,'sha256':zip_sha}},'base_files':old,'asset':asset})
 return {'version':TARGET,'channel':'stable','windows_components':variants[0],'windows_component_variants':variants[1:]}
def prepare(exe,proof_path,expected_sha,expected_size,out):
 require(exe.stat().st_size==expected_size and sha(exe)==expected_sha,'actual EXE differs from independently pinned candidate')
 proof=json.loads(proof_path.read_bytes()); require(proof.get('schema')=='trenvoq.windows.unsigned.hosted-review.v1' and proof.get('source_commit')==SOURCE and proof.get('source_tree')==TREE and proof.get('win32_file_version')==TARGET and proof.get('maintenance_revision')==TARGET,'provenance identity mismatch')
 require(proof.get('signed') is False and proof.get('weights_bundled') is False and proof.get('windows_custom_features')=='trenvoq_component_candidate' and proof.get('brand_icon_resource')=='exact_seven_images' and proof.get('brand_icon_sha256')=='f92f780cdd66ea8ab1aab9e48d5000eb9bdc966c960c7448665d0f7bcf197cc1','provenance scope mismatch')
 require(proof.get('executable_bytes')==expected_size and proof.get('executable_sha256')==expected_sha,'provenance payload mismatch')
 out.mkdir(); arc=out/NAME; info=zipfile.ZipInfo('AuroraFox.exe',(1980,1,1,0,0,0));info.create_system=3;info.external_attr=(stat.S_IFREG|0o644)<<16;info.compress_type=zipfile.ZIP_DEFLATED;info.file_size=expected_size
 with zipfile.ZipFile(arc,'x') as z,z.open(info,'w') as w,exe.open('rb') as r:shutil.copyfileobj(r,w)
 with zipfile.ZipFile(arc) as z:
  require(z.namelist()==['AuroraFox.exe'],'unexpected payload');require(hashlib.file_digest(z.open('AuroraFox.exe'),'sha256').hexdigest()==expected_sha,'overlay candidate mismatch')
 size=arc.stat().st_size;digest=sha(arc);chunk=out/(NAME+'.chunk-000');shutil.copyfile(arc,chunk);require(sha(chunk)==digest,'chunk mismatch')
 (out/'update.json').write_text(json.dumps(manifest(expected_size,expected_sha,size,digest),sort_keys=True,indent=2)+'\n',encoding='utf-8')
 print('UNSIGNED_1514_1515_EXE_ONLY_READY',size,digest,sha(out/'update.json'))
if __name__=='__main__':
 if len(sys.argv)!=6:raise SystemExit('usage: prepare exe provenance expected_sha expected_size output_dir')
 prepare(Path(sys.argv[1]),Path(sys.argv[2]),sys.argv[3],int(sys.argv[4]),Path(sys.argv[5]))
