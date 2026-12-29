"""Read-only, pinned V1.5.0.3 artifact verification; no executable launch."""
import hashlib, json, os, pathlib, re, shutil, stat, sys, zipfile

OUTER_SIZE=5883506488
OUTER_SHA='40b01fae4ed571a8985ecba3852e985da70991f4ccbaa88f73d99db4a98f44ac'
FILES={
 'AuroraFox-V1.5.0.3-Setup-Windows.exe':(2757649323,'ebf2a9b91157d880c9110be3831a8bc1e37934c346bf76ae86d5196a7b61522b'),
 'AuroraFox-V1.5.0.3-Windows-Portable.zip':(3140898268,'0acfd93cfb5bacbc5728d54704aae75369853c8083f6659fcfc4e732a0490ac2')
}
MODEL_SHA='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'
MODEL_SIZE=1282439264
MODEL_PATH='core_runtime/engine/aurorafox-core.gguf'
EXE_PATH='AuroraFox.exe'
CHUNK=1024*1024
def digest(stream, out=None, cap=None):
    h=hashlib.sha256(); n=0
    while True:
        b=stream.read(CHUNK)
        if not b: break
        n+=len(b)
        if cap is not None and n>cap: raise ValueError('stream exceeds bound')
        h.update(b)
        if out is not None: out.write(b)
    return n,h.hexdigest()
def normalized(info):
    p=info.filename
    # Forbid Windows ADS, traversal, backslash, reserved names, control chars,
    # trailing dot/space and collisions under Windows case-insensitivity.
    if not p or '\\' in p or p.startswith('/') or ':' in p or any(ord(x)<32 for x in p): raise ValueError('unsafe path')
    parts=p.rstrip('/').split('/')
    for x in parts:
        if not x or x in ('.','..') or x.endswith(('.', ' ')) or x.split('.')[0].upper() in {'CON','PRN','AUX','NUL',*(f'COM{i}' for i in range(1,10)),*(f'LPT{i}' for i in range(1,10))}: raise ValueError('unsafe path component')
    mode=stat.S_IFMT(info.external_attr>>16) if info.create_system==3 else 0
    if mode not in (0,stat.S_IFREG,stat.S_IFDIR) or (mode==stat.S_IFDIR and not info.is_dir()) or (mode==stat.S_IFREG and info.is_dir()): raise ValueError('nonregular archive member')
    if info.flag_bits & 1: raise ValueError('encrypted member')
    return '/'.join(parts)
def index(z):
    seen={}; keys=set()
    for i in z.infolist():
        k=normalized(i); fold=k.casefold()
        if fold in keys: raise ValueError('case-insensitive duplicate')
        keys.add(fold);seen[k]=i
    return seen
DIAGNOSTIC_ROOTS = (
    'artifacts/windows-offline-voice/',
    'artifacts/windows-offline-services/',
    'artifacts/windows-offline-knowledge-pack/',
)
def outer_entries(z, file_pins, historical):
    # The original uploader's historical job reports the repository as its
    # common root and exactly 30 files. Only three dist files are data inputs;
    # the 27 diagnostic files are intentionally never opened or extracted.
    entries=index(z)
    actual={p:i for p,i in entries.items() if not i.is_dir()}
    wanted={**file_pins,'SHA256SUMS.txt':None}
    if not historical:
        if set(actual)!=set(wanted): raise ValueError('unexpected artifact member names')
        return actual
    wanted_paths={'dist/'+p for p in wanted}
    if not wanted_paths <= set(actual) or len(actual)!=30:
        raise ValueError('historical artifact package paths or count mismatch')
    extras=set(actual)-wanted_paths
    if len(extras)!=27 or not all(any(p.startswith(r) for r in DIAGNOSTIC_ROOTS) for p in extras):
        raise ValueError('unexpected historical artifact diagnostic path')
    if not all(any(p.startswith(r) for p in extras) for r in DIAGNOSTIC_ROOTS):
        raise ValueError('missing historical diagnostic subtree')
    # Also refuse unrelated directory entries; directories only if parents
    # of known file members, never materialized.
    for p,i in entries.items():
        if i.is_dir() and not any(q.startswith(p+'/') for q in actual):
            raise ValueError('unexpected historical directory')
    return {p:actual['dist/'+p] for p in wanted}
def verify(outer, output, outer_pin=(OUTER_SIZE,OUTER_SHA), file_pins=FILES, model_pin=(MODEL_SIZE,MODEL_SHA), historical=None):
    outer=pathlib.Path(outer); output=pathlib.Path(output)
    if outer.is_symlink() or not outer.is_file() or output.exists(): raise ValueError('unsafe path / output already exists')
    if outer.stat().st_size != outer_pin[0]: raise ValueError('outer size mismatch')
    with outer.open('rb') as f:
        if digest(f,cap=outer_pin[0])!=outer_pin: raise ValueError('outer hash mismatch')
    output.mkdir()
    historical=(outer_pin==(OUTER_SIZE,OUTER_SHA)) if historical is None else historical
    result={}
    try:
        with zipfile.ZipFile(outer) as z:
            actual=outer_entries(z,file_pins,historical)
            if actual['SHA256SUMS.txt'].file_size>512: raise ValueError('manifest oversized')
            manifest=z.read(actual['SHA256SUMS.txt']).decode('utf-8-sig').splitlines()
            hashes={}
            for line in manifest:
                match=re.fullmatch(r'(SETUP|PORTABLE)\s+([0-9a-f]{64})',line.strip())
                if not match or match[1] in hashes: raise ValueError('invalid manifest')
                hashes[match[1]]=match[2]
            if hashes!={'SETUP':next(v[1] for n,v in file_pins.items() if n.endswith('.exe')),'PORTABLE':next(v[1] for n,v in file_pins.items() if n.endswith('.zip'))}:raise ValueError('manifest vs independent log pin mismatch')
            portable=next(n for n in file_pins if n.endswith('.zip'))
            for n,pin in file_pins.items():
                if actual[n].file_size!=pin[0]: raise ValueError('inner size mismatch')
                if n==portable:
                    if shutil.disk_usage(output).free < pin[0]+1024*1024*1024: raise ValueError('insufficient disk headroom')
                    with z.open(actual[n]) as inp,(output/n).open('xb') as out:
                        got=digest(inp,out,pin[0])
                else:
                    with z.open(actual[n]) as inp:got=digest(inp,cap=pin[0])
                if got!=pin: raise ValueError('inner hash mismatch')
                result[n]={'bytes':got[0],'sha256':got[1]}
        with zipfile.ZipFile(output/portable) as z:
            files=index(z)
            for name in (EXE_PATH,MODEL_PATH):
                if name not in files or files[name].is_dir(): raise ValueError('missing installed payload')
            with z.open(files[MODEL_PATH]) as stream:
                if digest(stream,cap=model_pin[0])!=model_pin: raise ValueError('model mismatch')
            with z.open(files[EXE_PATH]) as stream:
                e=digest(stream,cap=512*1024*1024)
            result['portable_exe']={'bytes':e[0],'sha256':e[1]}
            result['model']={'bytes':model_pin[0],'sha256':model_pin[1]}
        return result
    finally:
        # Only own newly-created directory; never touch historical artifact.
        shutil.rmtree(output)
if __name__=='__main__':
    if len(sys.argv)!=3: raise SystemExit('usage: verify_archive.py exact_outer_zip new_temp_directory')
    print(json.dumps(verify(sys.argv[1],sys.argv[2]),sort_keys=True))
