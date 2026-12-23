#!/usr/bin/env python3
"""Verify dated official OPUS archives and extract only numerical model data.
No pickle, executable/script extraction, remote-code loading or weights upload.
"""
import argparse,hashlib,json,os,stat,subprocess,time,zipfile
from pathlib import Path,PurePosixPath
import numpy as np
import yaml
PROV={
 'ru-en':{'url':'https://object.pouta.csc.fi/OPUS-MT-models/ru-en/opus-2020-02-26.zip','size':284239842,'etag_md5':'ada32b5058e1d301d3af2cc99c0a041f','last_modified':'Wed, 26 Feb 2020 19:16:22 GMT','hf_revision':'fbd6dc73284f95536648512cc21d57f19191961a','hf_pytorch_pointer_sha256':'535450eb5613f3cc912f9ca3e54cfef6c14d201b319c24a88faf776a65538b5d','source_spm_git_blob':'5781b8215934ee03646a5935000a19f1233210f0','target_spm_git_blob':'ee65931d442b9dbb755f640edb9f31b78c7c27ef'},
 'en-ru':{'url':'https://object.pouta.csc.fi/OPUS-MT-models/en-ru/opus-2020-02-11.zip','size':284142010,'etag_md5':'ba812daa2e8c2df5e2fa073df2ea75b8','last_modified':'Fri, 14 Feb 2020 13:16:22 GMT','hf_revision':'bb09c99d180016eac6819df3dae68edb1690fdee','hf_pytorch_pointer_sha256':'d15fa58c6bc3efd3629c1b6b86d9aa6d15d2751a4620aa4cdd7eed7b5cbe583b','source_spm_git_blob':'ee65931d442b9dbb755f640edb9f31b78c7c27ef','target_spm_git_blob':'5781b8215934ee03646a5935000a19f1233210f0'}
}
def filehash(p,kind='sha256'):
 h=hashlib.new(kind)
 with p.open('rb') as f:
  for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
 return h.hexdigest()
def git_blob(p):
 b=p.read_bytes()
 return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
def safe_name(name):
 p=PurePosixPath(name)
 assert name and '\\' not in name and not p.is_absolute() and all(x not in ('..','.') for x in p.parts) and ':' not in name
 return p
def check_npz(p):
 # Read every NumPy member header but no arbitrary object deserialization.
 with zipfile.ZipFile(p) as z:
  entries=z.infolist();assert 1<len(entries)<1000
  assert sum(i.file_size for i in entries)<1024**3
  seen=set()
  for i in entries:
   f=PurePosixPath(i.filename) if i.filename=='special:model.yml.npy' else safe_name(i.filename);assert len(f.parts)==1 and f.suffix=='.npy' and f.name not in seen and not stat.S_ISLNK(i.external_attr>>16) and not i.is_dir()
   seen.add(f.name)
   with z.open(i) as fd:
    version=np.lib.format.read_magic(fd)
    if version==(1,0):shape,_,dtype=np.lib.format.read_array_header_1_0(fd)
    elif version==(2,0):shape,_,dtype=np.lib.format.read_array_header_2_0(fd)
    else:raise ValueError('unsupported NPY header version')
    assert not dtype.hasobject and dtype.kind in 'biufcS'
    count=1
    for s in shape:
     assert isinstance(s,int) and s>=0;count*=s
     assert count*dtype.itemsize<1024**3
    assert count*dtype.itemsize<=i.file_size
  # The converter itself calls np.load with default allow_pickle=False.
  return {'members':len(entries),'object_arrays':0,'uncompressed_bytes':sum(i.file_size for i in entries)}
def canonical_json_bytes(raw,expected_sha,expected_size):
 # Windows text-mode writer may produce CRLF rather than LF. This is the
 # ONLY permitted transform: strict UTF-8 input; reject lone CR, verify
 # exact canonical content/size and record both digests before accepting.
 canonical=raw.replace(b'\r\n',b'\n')
 record={'raw_bytes':len(raw),'raw_sha256':hashlib.sha256(raw).hexdigest(),
         'crlf_count':raw.count(b'\r\n'),'canonical_bytes':len(canonical),
         'canonical_sha256':hashlib.sha256(canonical).hexdigest(),
         'lone_cr':b'\r' in canonical}
 try:raw.decode('utf-8',errors='strict');record['valid_utf8']=True
 except UnicodeDecodeError:record['valid_utf8']=False
 record['matches_exact_pin']=record['valid_utf8'] and not record['lone_cr'] and len(canonical)==expected_size and record['canonical_sha256']==expected_sha
 return canonical,record
def prepare(direction,root,converter):
 spec=PROV[direction];archive=root/(direction+'.zip')
 assert archive.stat().st_size==spec['size']
 assert filehash(archive,'md5')==spec['etag_md5']
 original_sha=filehash(archive)
 expected={'ru-en':'0dec3116acadd21b647cbcf8455a5bea22e5242e82633c7551e4c4767e799e83','en-ru':'798027c7e4ae7ddf89fea13ce80de517b6726d7e710fa5a9b5a376316dbf1677'}
 assert original_sha==expected[direction], 'published diagnostic original archive SHA mismatch'
 # Compute SHA256 before extraction and retain it even on converter failure.
 out=root/(direction+'-original');out.mkdir()
 record={'direction':direction,**spec,'original_archive_sha256':original_sha,'license':'CC-BY-4.0','source_attribution':'Helsinki-NLP OPUS-MT, Jörg Tiedemann and Santhosh Thottingal. Original models distributed by Helsinki-NLP under CC BY 4.0. https://github.com/Helsinki-NLP/OPUS-MT-train/blob/master/models/LICENSE','original_archive_etag_is_md5_not_signature':True}
 (root/(direction+'-provenance.json')).write_text(json.dumps(record,ensure_ascii=False,indent=2),encoding="utf-8")
 with zipfile.ZipFile(archive) as z:
  entries=z.infolist();assert len(entries)<256 and sum(i.file_size for i in entries)<1536*1024**2
  by={}
  for i in entries:
   p=safe_name(i.filename)
   assert not stat.S_ISLNK(i.external_attr>>16) and p not in by and i.file_size<1024**3
   by[p]=i
  ds=[p for p in by if p.name=='decoder.yml'];assert len(ds)==1
  decoder=ds[0];assert by[decoder].file_size<65536
  raw=z.read(by[decoder]);conf=yaml.safe_load(raw)
  assert isinstance(conf,dict) and isinstance(conf.get('models'),list) and len(conf['models'])==1 and isinstance(conf.get('vocabs'),list) and 1<=len(conf['vocabs'])<=2
  needed=[decoder.name,conf['models'][0],*conf['vocabs'],'source.spm','target.spm']
  assert isinstance(conf['models'][0],str) and conf['models'][0].endswith('.npz')
  assert all(isinstance(v,str) and v.endswith(('.yml','.yaml')) for v in conf['vocabs'])
  needed=list(dict.fromkeys(needed))
  for rel in needed:
   rp=safe_name(rel);member=decoder.parent/rp
   assert member in by and not by[member].is_dir()
   target=out.joinpath(*rp.parts);target.parent.mkdir(parents=True,exist_ok=True)
   with z.open(by[member]) as source,target.open('xb') as f:
    for block in iter(lambda:source.read(1024*1024),b''):f.write(block)
  # No archive script/test/executable is extracted.
 model=out/conf['models'][0]
 record['npz_sha256']=filehash(model);record['npz_header_check']=check_npz(model)
 record['source_spm_git_blob_actual']=git_blob(out/'source.spm')
 record['target_spm_git_blob_actual']=git_blob(out/'target.spm')
 # Separate independent HF repository pointer verification for the tokenizer data.
 assert record['source_spm_git_blob_actual']==spec['source_spm_git_blob']
 assert record['target_spm_git_blob_actual']==spec['target_spm_git_blob']
 record['safe_extracted_files']=[str(x) for x in needed]
 ct=root/(direction+'-ct2')
 t=time.monotonic()
 subprocess.run([str(converter),'--model_dir',str(out),'--output_dir',str(ct),'--quantization','int8'],check=True,timeout=300)
 record['conversion_elapsed_ms']=round((time.monotonic()-t)*1000)
 record['converted_files']=[{'name':str(p.relative_to(ct)),'bytes':p.stat().st_size,'sha256':filehash(p)} for p in sorted(ct.rglob('*')) if p.is_file()]
 assert (ct/'model.bin').is_file() and (ct/'config.json').is_file()
 record['converted_total_bytes']=sum(x['bytes'] for x in record['converted_files'])
 expected_model={'ru-en':'96804810a5bdecd5e118f6b67fb979025c10670cb4bad56f887511c4fb76cd89','en-ru':'a2a719b92a1d7664497bcc655534cfb7345dfa44e91774fb831f3eeaf07a1d3d'}
 expected_files={'config.json':'152eb448f1020eb55f90971d7b95f61896abee8415d555ca51ae7897ac0a0e68','shared_vocabulary.json':'bf1812383ed402163a2ed1b553e175e7db96a54ed68b6c15566018fdf945ed99','model.bin':expected_model[direction]}
 # Preserve unmodified converter output identities first. Permit exactly
 # two UTF-8 JSON text files to normalize Windows CRLF, nothing else.
 record['raw_converted_files']=record['converted_files']
 record['raw_converted_total_bytes']=record['converted_total_bytes']
 record['json_line_ending_canonicalization']={}
 expected_sizes={'config.json':221,'shared_vocabulary.json':2300269,'model.bin':81422197}
 pending={}
 for name in ('config.json','shared_vocabulary.json'):
  canonical,evidence=canonical_json_bytes((ct/name).read_bytes(),expected_files[name],expected_sizes[name])
  pending[name]=canonical;record['json_line_ending_canonicalization'][name]=evidence
 record['raw_model_bin_pin_match']=any(x['name']=='model.bin' and x['bytes']==expected_sizes['model.bin'] and x['sha256']==expected_model[direction] for x in record['raw_converted_files'])
 record['exact_file_set']=set(x['name']for x in record['raw_converted_files'])==set(expected_files)
 (root/(direction+'-provenance.json')).write_text(json.dumps(record,ensure_ascii=False,indent=2),encoding="utf-8")
 assert record['raw_model_bin_pin_match'] and record['exact_file_set'], 'binary pin or output file set mismatch'
 assert all(x['matches_exact_pin']for x in record['json_line_ending_canonicalization'].values()), 'noncanonical generated JSON bytes'
 for name,canonical in pending.items():
  if record['json_line_ending_canonicalization'][name]['crlf_count']:(ct/name).write_bytes(canonical)
 record['converted_files']=[{'name':str(p.relative_to(ct)),'bytes':p.stat().st_size,'sha256':filehash(p)} for p in sorted(ct.rglob('*')) if p.is_file()]
 record['converted_total_bytes']=sum(x['bytes'] for x in record['converted_files'])
 record['reproducible_converted_bytes']=record['converted_total_bytes']==83722687 and {x['name']:x['sha256']for x in record['converted_files']}==expected_files
 (root/(direction+'-provenance.json')).write_text(json.dumps(record,ensure_ascii=False,indent=2),encoding="utf-8")
 assert record['reproducible_converted_bytes'], 'converted artifact SHA mismatch'
 print(direction,'prepared',record['original_archive_sha256'],record['converted_total_bytes'],record['conversion_elapsed_ms'],flush=True)
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('--root',type=Path,required=True);p.add_argument('--converter',type=Path,required=True);a=p.parse_args()
 for direction in ('ru-en','en-ru'):prepare(direction,a.root,a.converter)
