import pathlib,sys,struct,hashlib
from verify_pe_icon import resource_leaves,ico_entries,group_icons
a,b,ico=map(pathlib.Path,sys.argv[1:4])
before,after=a.read_bytes(),b.read_bytes()
def text_hash(x):
    p=struct.unpack_from('<I',x,0x3c)[0];n=struct.unpack_from('<H',x,p+6)[0];o=p+24+struct.unpack_from('<H',x,p+20)[0]
    matches=[]
    for i in range(n):
        s=o+i*40
        if x[s:s+8].split(b'\0')[0]==b'.text':
            size,start=struct.unpack_from('<II',x,s+16)
            matches.append(hashlib.sha256(x[start:start+size]).hexdigest())
    assert len(matches)==1
    return matches[0]
rb,ra=resource_leaves(before),resource_leaves(after)
nb={k:hashlib.sha256(v).hexdigest() for k,v in rb.items() if k[0] not in (3,14)}
na={k:hashlib.sha256(v).hexdigest() for k,v in ra.items() if k[0] not in (3,14)}
assert nb==na and text_hash(before)==text_hash(after)
assert (10,21585,1033) in na and (16,1,0) in na and (16,1,1033) in na
actual=list(group_icons(ra)); expected=ico_entries(ico.read_bytes())
assert len(actual)==1 and actual[0][0]==(14,'GODOT_ICON',1033)
assert actual[0][1]==expected
assert {k for k in ra if k[0]==3}=={(3,i,1033) for i in range(1,8)}
print('TRENVOQ_BRAND_ICON_PE_FIXTURE_OK seven_icon_images=true unchanged_dispatcher=true unchanged_versions=true unchanged_text=true not_shipping_build=true')
