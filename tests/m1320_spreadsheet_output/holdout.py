"""Independent seeded join equivalence and exact prefix test of the actual collector."""
import ast, io, random, sys
from pathlib import Path
src=Path(sys.argv[1])
node=next(n for n in ast.parse(src.read_text()).body if isinstance(n,ast.ClassDef) and n.name=="_SpreadsheetText")
ns={"io":io}
exec(compile(ast.Module(body=[node],type_ignores=[]),str(src),"exec"),ns)
Collector=ns["_SpreadsheetText"]
r=random.Random(301625); alphabet=["","\t","\n","\r"," ","abc","Ж","😀","𝄞","\u0301","\x00"]
count=0
for _ in range(260):
    parts=[(r.choice(("part","row")), [r.choice(alphabet)*r.randrange(0,8) for _ in range(r.randrange(0,8))]) for _ in range(r.randrange(0,35))]
    expected="\n".join("".join(v) if k=="part" else "\t".join(v) for k,v in parts)
    for cap in (0,1,3,7,10,26,47,len(expected),max(0,len(expected)-1),len(expected)+1,None):
        obj=Collector(cap)
        for k,v in parts:
            if k=="part": obj.append("".join(v))
            else: obj.append_row(v)
        actual=obj.getvalue()
        assert actual==expected if cap is None else actual==expected[:cap]
        count+=1
print("SPREADSHEET_PREFIX_HOLDOUT",count)
