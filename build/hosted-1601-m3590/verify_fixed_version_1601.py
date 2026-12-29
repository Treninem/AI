#!/usr/bin/env python3
"""Read-only prospective verifier of the two exact version resources. No PE execution."""
import argparse, hashlib, pathlib, struct, sys, types
HERE = pathlib.Path(__file__).resolve().parent
PARSER_PIN = '357d0d96cd5cd6f502a5f8f2a2ba160828354b4ac46f35b65136c984d3dcbc14'
KEYS = {(16, 1, 0), (16, 1, 1033)}
# Independent fixed VS_VERSION_INFO contract, numeric file and product 1.6.0.1.
EXPECTED = bytes.fromhex(
    '5c0034000000560053005f00560045005200530049004f004e005f0049004e0046004f0000000000'
    'bd04effe00000100060001000100000006000100010000003f000000000000000400040001000000000000000000000000000000')

def sha(b): return hashlib.sha256(b).hexdigest()

def parse_resources(blob):
    if not __debug__: raise ValueError('optimized Python would disable pinned parser assertions')
    path = HERE / 'baseline' / 'verify_pe_icon.py'
    source = path.read_bytes()
    if sha(source) != PARSER_PIN: raise ValueError('pinned read-only parser mismatch')
    mod = types.ModuleType('pinned_pe_reader')
    exec(compile(source, str(path), 'exec'), mod.__dict__)
    return mod.resource_leaves(blob)

def verify(blob, expected_sha):
    if sha(blob) != expected_sha: raise ValueError('EXE SHA256 mismatch')
    leaves = parse_resources(blob)
    versions = {k:v for k,v in leaves.items() if k and k[0] == 16}
    if versions.keys() != KEYS: raise ValueError('Unexpected version resource IDs or languages')
    for key, payload in versions.items():
        if payload != EXPECTED: raise ValueError(f'Fixed version payload differs at {key}')
    return {str(k): sha(v) for k,v in sorted(versions.items())}

def main():
    ap=argparse.ArgumentParser(); ap.add_argument('exe',type=pathlib.Path); ap.add_argument('--sha256',required=True); a=ap.parse_args()
    try:
        if a.exe.stat().st_size>512*1024*1024: raise ValueError('PE exceeds reviewed input bound')
        result=verify(a.exe.read_bytes(),a.sha256)
    except (ValueError, AssertionError, OSError, struct.error, IndexError, UnicodeError) as e:
        print('FIXED_VERSION_1601_REJECTED', str(e), file=sys.stderr); return 2
    for k,h in result.items(): print(k,h)
    print('FIXED_VERSION_1601_BOTH_LANGUAGES_EXACT'); return 0
if __name__ == '__main__': sys.exit(main())
