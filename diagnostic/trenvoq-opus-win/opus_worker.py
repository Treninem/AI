"""Experimental single-direction local CT2 worker; no network or tools."""
import argparse,hashlib,json,sys
from pathlib import Path
# Python -I ignores caller PYTHONPATH. Import only adjacent verified guard source.
sys.path.insert(0,str(Path(__file__).resolve().parent))
sys.stdin.reconfigure(encoding="utf-8", errors="strict")
sys.stdout.reconfigure(encoding="utf-8", errors="strict", newline="\n")
import protect
import ctranslate2
import sentencepiece as spm
p=argparse.ArgumentParser()
p.add_argument('--direction',choices=['ru-en','en-ru'],required=True)
p.add_argument('--mode',choices=['ordinary','protected'],required=True)
for name in ['model','source','target']:p.add_argument('--'+name,type=Path,required=True)
p.add_argument('--model-sha',required=True);p.add_argument('--threads',type=int,required=True);a=p.parse_args()
assert ctranslate2.__version__=='4.8.0'and spm.__version__=='0.2.1'and 1<=a.threads<=4
def sha(p):
 h=hashlib.sha256()
 with p.open('rb') as f:
  for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
 return h.hexdigest()
assert sha(a.model/'model.bin')==a.model_sha
source=spm.SentencePieceProcessor(model_file=str(a.source));target=spm.SentencePieceProcessor(model_file=str(a.target))
translator=ctranslate2.Translator(str(a.model),device='cpu',compute_type='int8',inter_threads=1,intra_threads=a.threads)
assert 'int8'in str(translator.compute_type)
common={'protocol':1,'direction':a.direction,'mode':a.mode,'model_sha256':a.model_sha}
def emit(x):print(json.dumps({**common,**x},ensure_ascii=False),flush=True)
emit({'type':'ready','compute_type':str(translator.compute_type)})
for line in sys.stdin:
 if len(line.encode('utf8'))>16384:break
 msg=json.loads(line)
 if msg.get('type')!='translate'or msg.get('protocol')!=1 or msg.get('direction')!=a.direction or msg.get('mode')!=a.mode or not isinstance(msg.get('id'),str):break
 id=msg['id'];text=msg.get('source')
 status='ok';answer=None;reason=None
 try:
  if not isinstance(text,str)or not 0<len(text)<=protect.MAX_SOURCE_CHARS or len(text.encode('utf8'))>8192:raise ValueError('input_size')
  spans=protect.extract(text)
  if spans and a.mode=='ordinary':raise ValueError('technical_opt_in_required')
  if spans:
   masked,base,markers=protect.prepare_mask(text,spans)
  else:masked=text
  tokens=source.encode(masked,out_type=str)
  if not tokens or len(tokens)>512:raise ValueError('input_token_budget')
  result=translator.translate_batch([tokens],beam_size=4,max_decoding_length=128,return_end_token=False)[0]
  hyp=result.hypotheses[0];raw=target.decode(hyp)
  if len(hyp)>=128 or not raw.strip():status='abstained';reason='output_limit_or_empty'
  elif spans:
   answer,reason=protect.restore_mask(raw,base,markers,spans);status='protected_verified'if answer else 'abstained'
  else:answer=raw
 except ValueError as e:status='input_unsupported';reason=str(e)
 emit({'type':'result','id':id,'status':status,'answer':answer,'reason':reason})
