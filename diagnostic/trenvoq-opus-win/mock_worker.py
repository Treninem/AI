"""Synthetic IPC fixture; does not load model, does not call network."""
import json,sys,time,argparse
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
import protect
p=argparse.ArgumentParser();p.add_argument('--direction');p.add_argument('--mode');p.add_argument('--model-sha');p.add_argument('--behavior',default='normal');a=p.parse_args()
common={'protocol':1,'direction':a.direction,'mode':a.mode,'model_sha256':a.model_sha}
def emit(x):print(json.dumps({**common,**x},ensure_ascii=False),flush=True)
if a.behavior=='bad_hello':emit({'type':'ready','model_sha256':'invalid','compute_type':'int8_float32'})
else:emit({'type':'ready','compute_type':'int8_float32'})
for line in sys.stdin:
 msg=json.loads(line);text=msg['source'];id=msg['id']
 if text.startswith('slow'):
  time.sleep(2)
 if text.startswith('malformed'):
  print('{broken',flush=True);continue
 if text.startswith('oversize'):
  print('X'*70000,flush=True);continue
 if text.startswith('exit'):
  sys.exit(0)
 if text.startswith('wrongid'):
  id='wrong'
 if text.startswith('abstain_leak'):
  emit({'type':'result','id':id,'status':'abstained','answer':'bad partial answer','reason':'marker_missing_or_duplicate'});continue
 if text.startswith('abstain'):
  emit({'type':'result','id':id,'status':'abstained','answer':None,'reason':'marker_missing_or_duplicate'});continue
 if a.mode=='protected'and protect.extract(text):
  if text.startswith('tamper'): answer='mock translation with lost token'
  else: answer='Перевод: '+' '.join(x['text']for x in protect.extract(text))
  emit({'type':'result','id':id,'status':'protected_verified','answer':answer,'reason':None})
 else:emit({'type':'result','id':id,'status':'ok','answer':'mock translation','reason':None})
