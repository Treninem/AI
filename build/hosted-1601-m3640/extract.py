import hashlib, pathlib, shutil, struct, sys, zipfile
def text_hash(p):
    with open(p,"rb") as f:
        assert f.read(2)==b"MZ"
        f.seek(60); where=int.from_bytes(f.read(4),"little")
        assert 64<=where<1048576
        f.seek(where)
        sig,machine,n,_,_,_,opt,_=struct.unpack("<4sHHIIIHH",f.read(24))
        assert sig==b"PE\0\0" and machine==0x8664 and 0<n<=32
        f.seek(where+24+opt)
        match=[]
        for _ in range(n):
            name,_,_,size,offset,*_=struct.unpack("<8sIIIIIIHHI",f.read(40))
            if name.rstrip(b"\0")==b".text": match.append((size,offset))
        assert len(match)==1
        size,where=match[0]
        assert 0<size<536870912 and where>0
        f.seek(where); h=hashlib.sha256()
        while size:
            b=f.read(min(size,1048576)); assert b
            h.update(b); size-=len(b)
        return h.hexdigest()
mode,*args=sys.argv[1:]
if mode=="extract":
    src,dest=args
    with zipfile.ZipFile(src) as z:
        hits=[i for i in z.infolist() if i.filename=="templates/windows_release_x86_64.exe"]
        assert len(hits)==1 and 1048576<hits[0].file_size<536870912
        with z.open(hits[0]) as source, open(dest,"xb") as target:
            shutil.copyfileobj(source,target,1048576)
    assert pathlib.Path(dest).stat().st_size==hits[0].file_size
    print(text_hash(dest))
elif mode=="compare":
    t=[text_hash(p) for p in args]; assert len(set(t))==1,t
    print(t[0])
else:
    raise ValueError(mode)
