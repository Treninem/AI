#!/usr/bin/env python3
"""One resident CT2 INT8 CPU direction worker, stdin/stdout JSON-lines, no network."""
import argparse,json,sys,time
from pathlib import Path
t0=time.monotonic()
import ctranslate2
import sentencepiece as spm
p=argparse.ArgumentParser();p.add_argument('--model',type=Path,required=True);p.add_argument('--source',type=Path,required=True);p.add_argument('--target',type=Path,required=True);p.add_argument('--threads',type=int,required=True);a=p.parse_args()
assert 1<=a.threads<=4
supported=sorted(ctranslate2.get_supported_compute_types('cpu'))
assert 'int8' in supported or 'int8_float32' in supported
source=spm.SentencePieceProcessor(model_file=str(a.source));target=spm.SentencePieceProcessor(model_file=str(a.target))
translator=ctranslate2.Translator(str(a.model),device='cpu',compute_type='int8',inter_threads=1,intra_threads=a.threads)
print(json.dumps({'ready':True,'import_load_ms':round((time.monotonic()-t0)*1000),'ct2_version':ctranslate2.__version__,'sentencepiece_version':spm.__version__,'supported_compute_types':supported,'compute_type':str(translator.compute_type),'beam_size':4}),flush=True)
for line in sys.stdin:
 msg=json.loads(line);text=msg['source'];assert isinstance(text,str) and 0<len(text)<=2000
 start=time.monotonic();tokens=source.encode(text,out_type=str)
 assert len(tokens)<=512
 result=translator.translate_batch([tokens],beam_size=4,max_decoding_length=128,return_end_token=False)[0]
 hyp=result.hypotheses[0]
 answer=target.decode(hyp)
 print(json.dumps({'answer':answer,'source_tokens':len(tokens),'output_tokens':len(hyp),'native_elapsed_ms':round((time.monotonic()-start)*1000),'output_limit_reached':len(hyp)>=128},ensure_ascii=False),flush=True)
