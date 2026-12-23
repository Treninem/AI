#!/usr/bin/env python3
import hashlib,json,re
from pathlib import Path
P=Path(__file__).parent
seen=set()
for k in range(1,9):
 b=f'batch-{k:02d}'
 rows=json.loads((P/'inputs'/(b+'-inputs.json')).read_text())
 plan=json.loads((P/'inputs'/(b+'-sessions.json')).read_text())
 assert len(rows)==len({r['id'] for r in rows})==10
 assert all(set(r)=={'id','prompt'} and r['prompt'].strip() and r['id'] not in seen for r in rows)
 ids=[r['id'] for r in rows];seen.update(ids)
 assert plan['batch']==b and plan['count']==10
 assert [i for s in plan['session_plan'] for i in s['ordered_case_ids']]==ids
 assert all(s['fresh_chat'] for s in plan['session_plan'])
 assert len(plan['session_plan'])==(10 if k<=6 else 1)
 assert plan['mode']==('independent' if k<=6 else 'linked')
assert len(seen)==80
print('FROZEN_PILOT_INPUTS_OK 8 batches x10; prompts-only; independent and linked plans exact')
