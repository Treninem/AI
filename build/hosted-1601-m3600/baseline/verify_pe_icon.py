#!/usr/bin/env python3
"""Read-only PE resource brand icon verifier, standard library."""
import argparse, hashlib, pathlib, struct, sys
u16=lambda b,o:struct.unpack_from('<H',b,o)[0]
u32=lambda b,o:struct.unpack_from('<I',b,o)[0]
def digest(b):return hashlib.sha256(b).hexdigest()
def resource_leaves(b):
    pe=u32(b,0x3c);assert b[pe:pe+4]==b'PE\0\0'
    n=u16(b,pe+6); opt=pe+24; size=u16(b,pe+20)
    magic=u16(b,opt); assert magic in (0x10b,0x20b)
    data=opt+(112 if magic==0x20b else 96)
    rva=u32(b,data+16); rsize=u32(b,data+20); assert rva and rsize
    sections=[]
    for i in range(n):
        o=opt+size+i*40
        virtual,addr,rawlen,raw=struct.unpack_from('<IIII',b,o+8)
        sections.append((addr,max(virtual,rawlen),raw,rawlen))
    def file_offset(a,count=1):
        for lo,extent,raw,rawlen in sections:
            if lo<=a and a+count<=lo+extent:
                d=a-lo;assert d+count<=rawlen and raw+d+count<=len(b)
                return raw+d
        raise ValueError(f'Unmapped RVA {a:x}')
    base=file_offset(rva)
    out={}
    def walk(off,path):
        assert len(path)<=3 and 0<=off<=rsize-16
        h=base+off; cnt=u16(b,h+12)+u16(b,h+14)
        assert off+16+8*cnt<=rsize
        for i in range(cnt):
            name,target=struct.unpack_from('<II',b,h+16+8*i)
            if name&0x80000000:
                no=name&0x7fffffff;ln=u16(b,base+no); name=b[base+no+2:base+no+2+2*ln].decode('utf-16le')
            else: name=name&0xffff
            if target&0x80000000:walk(target&0x7fffffff,path+(name,))
            else:
                loc=base+target;assert 0<=target<=rsize-16
                a,l=struct.unpack_from('<II',b,loc);p=file_offset(a,l)
                assert path+(name,) not in out
                out[path+(name,)]=b[p:p+l]
    walk(0,())
    return out
def ico_entries(b):
    assert u16(b,0)==0 and u16(b,2)==1
    n=u16(b,4);assert n>0 and 6+16*n<=len(b)
    out=[]
    for i in range(n):
        p=6+i*16;w,h,c,z,planes,depth,ln,pos=struct.unpack_from('<BBBBHHII',b,p)
        assert pos+ln<=len(b) and ln
        out.append(((w or 256,h or 256),b[pos:pos+ln],(c,z,planes,depth)))
    return out
def group_icons(resources):
    for k,g in resources.items():
        if len(k)!=3 or k[0]!=14:continue
        assert u16(g,0)==0 and u16(g,2)==1
        n=u16(g,4);assert n>0 and len(g)>=6+14*n
        out=[]
        for i in range(n):
            p=6+i*14;w,h,c,z,planes,depth,ln,id=struct.unpack_from('<BBBBHHIH',g,p)
            key=(3,id,k[2]);assert key in resources, f'Group {k} no icon {key}'
            blob=resources[key];assert len(blob)==ln
            out.append(((w or 256,h or 256),blob,(c,z,planes,depth)))
        yield k,out
def mkico(entries):
    off=6+16*len(entries); d=bytearray(struct.pack('<HHH',0,1,len(entries))); data=bytearray()
    for (w,h),blob,(c,z,p,bits) in entries:
        d+=struct.pack('<BBBBHHII',w%256,h%256,c,z,p,bits,len(blob),off+len(data));data+=blob
    return bytes(d+data)
def main():
    a=argparse.ArgumentParser()
    a.add_argument('exe',type=pathlib.Path);a.add_argument('expected_ico',type=pathlib.Path);a.add_argument('--extract',type=pathlib.Path)
    x=a.parse_args()
    exe=x.exe.read_bytes(); expected=ico_entries(x.expected_ico.read_bytes())
    expect={size:digest(blob) for size,blob,_ in expected}
    assert len(expect)==len(expected)
    icons=list(group_icons(resource_leaves(exe)));print('EXE_SHA256',digest(exe));print('EXPECTED_ICON_SHA256',digest(x.expected_ico.read_bytes()));print('EXPECTED_SIZES',sorted(expect))
    hits=[]
    for key,entries in icons:
        actual={size:digest(blob) for size,blob,_ in entries}
        same=actual==expect and len(entries)==len(expected)
        print('GROUP',key,'SIZES',sorted(actual),'EXACT',same,'MATCHING',sum(expect.get(k)==v for k,v in actual.items()))
        for size,sha in sorted(actual.items()): print('ICON',size,sha)
        if x.extract:
            dest=x.extract.with_name(x.extract.stem+'-'+str(key[1])+'-'+str(key[2])+'.ico')
            dest.write_bytes(mkico(entries))
        hits.append(same)
    if len(icons)!=1 or not all(hits):
        print('BRAND_ICON_NOT_EXACT',file=sys.stderr); return 2
    print('BRAND_ICON_RESOURCE_EXACT');return 0
if __name__=='__main__':sys.exit(main())
