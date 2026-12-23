#!/usr/bin/env python3
"""Single direction/model experimental worker. Exactly one native batch per request.
No retry/fallback, no code execution, no model network."""
import argparse,json,sys,time
from pathlib import Path
t0=time.monotonic()
import ctranslate2
import sentencepiece as spm
import protect
p=argparse.ArgumentParser()
for flag in ['model','source','target']:p.add_argument('--'+flag,type=Path,required=True)
p.add_argument('--threads',type=int,required=True);p.add_argument('--mode',choices=['raw','mask','segment'],required=True);a=p.parse_args()
assert 1<=a.threads<=4
supported=sorted(ctranslate2.get_supported_compute_types('cpu'));assert 'int8' in supported or 'int8_float32' in supported
source=spm.SentencePieceProcessor(model_file=str(a.source));target=spm.SentencePieceProcessor(model_file=str(a.target))
translator=ctranslate2.Translator(str(a.model),device='cpu',compute_type='int8',inter_threads=1,intra_threads=a.threads)
print(json.dumps({'ready':True,'import_load_ms':round((time.monotonic()-t0)*1000),'ct2_version':ctranslate2.__version__,'sentencepiece_version':spm.__version__,'compute_type':str(translator.compute_type),'mode':a.mode,'beam_size':4}),flush=True)
def translate_batch(parts):
 tokens=[source.encode(t,out_type=str) for t in parts]
 if not tokens:return [],0,0,False
 if len(tokens)>17 or sum(len(x)for x in tokens)>512:raise ValueError('input_budget')
 result=translator.translate_batch(tokens,beam_size=4,max_decoding_length=128,return_end_token=False)
 hyps=[x.hypotheses[0]for x in result];answers=[target.decode(x)for x in hyps]
 total_out=sum(len(x)for x in hyps)
 return answers,sum(len(x)for x in tokens),total_out,any(len(x)>=128 for x in hyps) or total_out>128
for line in sys.stdin:
 msg=json.loads(line);text=msg['source'];assert isinstance(text,str)and 0<len(text)<=protect.MAX_SOURCE_CHARS
 start=time.monotonic();calls=0;count_in=count_out=0;limit=False;raw_candidate=None;status='ordinary_raw';answer=None
 try:
  spans=protect.extract(text)
 except ValueError as e:
  spans=[];status=str(e)
  if a.mode!='raw':
   print(json.dumps({'answer':None,'status':status,'abstained':True,'protected_spans':[],'protected_verified':False,'native_batches':0,'source_tokens':0,'output_tokens':0,'native_elapsed_ms':round((time.monotonic()-start)*1000),'output_limit_reached':False},ensure_ascii=False),flush=True);continue
 if a.mode=='raw' or not spans:
  calls=1;answers,count_in,count_out,limit=translate_batch([text]);answer=answers[0];status='baseline_raw' if a.mode=='raw' else 'ordinary_raw'
  verified=protect.parity(spans,answer) if spans else True
 elif a.mode=='mask':
  masked,base,markers=protect.prepare_mask(text,spans)
  calls=1;answers,count_in,count_out,limit=translate_batch([masked]);raw_candidate=answers[0]
  if limit:answer,status=None,'output_budget'
  else:answer,status=protect.restore_mask(raw_candidate,base,markers,spans)
  verified=bool(answer)and protect.parity(spans,answer)
 else:
  plan,gaps=protect.segment_plan(text,spans)
  calls=int(bool(gaps));answers,count_in,count_out,limit=translate_batch(gaps);raw_candidate=answers
  if limit:answer,status=None,'output_budget'
  else:answer,status=protect.assemble_segments(plan,answers,spans)
  verified=bool(answer)and protect.parity(spans,answer)
 if a.mode!='raw'and spans and not verified:
  answer=None
  if status=='protected_verified':status='protected_byte_parity_failed'
 print(json.dumps({'answer':answer,'status':status,'abstained':answer is None,'protected_spans':[s['text']for s in spans],'protected_verified':bool(verified),'native_batches':calls,'source_tokens':count_in,'output_tokens':count_out,'native_elapsed_ms':round((time.monotonic()-start)*1000),'output_limit_reached':limit,'diagnostic_candidate':raw_candidate},ensure_ascii=False),flush=True)
