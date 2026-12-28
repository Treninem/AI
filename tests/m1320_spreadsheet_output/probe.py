"""Real openpyxl/xlrd; exact production AST, local fixture data only."""
import ast, io, json, hashlib, sys, struct, tempfile, tracemalloc
from pathlib import Path
from typing import Any
from openpyxl import Workbook
import xlrd

def load(source, cells=50000, rows=10000):
    names={"_SpreadsheetText", "_text_from_xlsx", "_text_from_xls", "_truncate", "_analyze"}
    mod=ast.parse(source.read_text())
    body=[x for x in mod.body if isinstance(x,(ast.ClassDef,ast.FunctionDef)) and x.name in names]
    n=dict(Path=Path,Any=Any,io=io,MAX_SPREADSHEET_CELLS=cells,MAX_XLS_ROWS=rows,
           MAX_TEXT_CHARS=160000,TEXT_EXT=set())
    exec(compile(ast.Module(body=body,type_ignores=[]),str(source),"exec"),n)
    return n

def write_xls(path, values):
    def rec(k,d=b''): return struct.pack('<HH',k,len(d))+d
    data=bytearray(rec(9,struct.pack('<HH',2,16))+rec(0x42,struct.pack('<H',1252)))
    for r,row in enumerate(values):
        for c,v in enumerate(row):
            if v is None: continue
            b=v.encode("cp1252")
            data+=rec(4,struct.pack('<HH3sB',r,c,b'\0\0\0',len(b))+b)
    path.write_bytes(data+rec(10))

def write_xlsx(path, sheets, write_only=False):
    book=Workbook(write_only=write_only)
    if not write_only: book.remove(book.active)
    for name, rows in sheets:
        ws=book.create_sheet(name)
        for row in rows: ws.append(row)
    book.save(path); book.close()

def digest(text): return hashlib.sha256(text.encode()).hexdigest()

def analyze(n,path,limit):
    result=n["_analyze"](path,"",False,limit)
    text,outer=n["_truncate"](result["text"],limit)
    return dict(content=digest(text),chars=len(text),kind=result["kind"],
       metadata=result["metadata"],warnings=result["warnings"],
       truncated=bool(outer or result["metadata"].get("output_truncated",False))),len(result["text"])

def main():
    source=Path(sys.argv[1]); mode=sys.argv[2]; folder=Path(sys.argv[3])
    folder.mkdir(exist_ok=True,parents=True)
    small=folder/"small.xlsx"; xls=folder/"small.xls"; large=folder/"large.xlsx"
    if not small.exists():
        write_xlsx(small,[("Данные",[["",None,"x"],[None,None,None],["кириллица\n\t","😀",None],[" ",42,"suffix"]]),("B",[[None,None],["next","last"]]),("Empty",[])])
        write_xls(xls,[["first",None,"a"],[None,None,None],["longer row","",None],["end","last","x"]])
        write_xlsx(large,[("Long",(("Ж"*8000+str(i),) for i in range(2200)))],write_only=True)
    cases=[]; cap_fail=[]; semantic_checks=0
    for p in (small,xls):
        for cells,rows in ((1,1),(3,2),(7,3),(50000,10000)):
            n=load(source,cells,rows)
            fn=n["_text_from_xlsx" if p.suffix==".xlsx" else "_text_from_xls"]
            full,meta=fn(p)
            for lim in (0,1,7,31,45,46,47,63,len(full)-1,len(full),len(full)+1,100000):
                if lim<0: continue
                actual,rawlen=analyze(n,p,lim)
                want_text,outer=n["_truncate"](full,lim)
                assert actual["content"]==digest(want_text)
                assert actual["metadata"]==dict(name=p.name,extension=p.suffix,size=p.stat().st_size,**meta)
                assert actual["truncated"]==bool(outer or meta.get("output_truncated",False))
                cases.append([p.name,cells,rows,lim,actual]); semantic_checks+=1
                if rawlen>lim+1: cap_fail.append([p.name,lim,rawlen])
    n=load(source)
    tracemalloc.start()
    p,rawlen=analyze(n,large,2048)
    peak=tracemalloc.get_traced_memory()[1]; tracemalloc.stop()
    assert p["metadata"]["cells_read"]==2200 and p["truncated"]
    if rawlen>2049: cap_fail.append([large.name,2048,rawlen])
    result=dict(mode=mode,semantic_checks=semantic_checks,cap_failures=len(cap_fail),
       first_cap_failure=cap_fail[:1],large_raw_chars=rawlen,large_peak_python_bytes=peak,
       large_output=p,small_output=cases)
    print(json.dumps(result,ensure_ascii=False,sort_keys=True))
    if mode=="candidate":
        assert not cap_fail,cap_fail[:2]
        assert peak<12*1024*1024,peak

if __name__=="__main__": main()
