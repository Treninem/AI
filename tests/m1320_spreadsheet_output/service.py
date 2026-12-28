"""Actual Pydantic request + production analyze()/cache, no HTTP server."""
import sys,json,hashlib
from pathlib import Path
sys.path.append('/usr/lib/python3/dist-packages')
sys.path.insert(0,str(Path(sys.argv[1])/'file_intelligence'))
import file_service as f
folder=Path(sys.argv[2]).resolve()
checks=[]
for path in [folder/'small.xlsx',folder/'small.xls']:
    for cells,rows in [(1,1),(3,2),(7,3),(50000,10000)]:
        f.MAX_SPREADSHEET_CELLS=cells
        f.MAX_XLS_ROWS=rows
        for limit in [1,7,31,45,46,47,63,512]:
            request=f.AnalyzeRequest(path=str(path),question="",visual=False,max_chars=limit)
            a=f.analyze(request)
            b=f.analyze(request)
            assert a['ok'] and b['ok'] and not a['cached'] and b['cached']
            assert len(a['content'])<=limit
            for result in (a,b):
                del result['elapsed_ms']; del result['cached']
            assert a==b
            a['content']=hashlib.sha256(a['content'].encode()).hexdigest()
            checks.append([path.name,cells,rows,limit,a])
print(json.dumps(checks,sort_keys=True,ensure_ascii=False))
