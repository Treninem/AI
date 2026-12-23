#!/usr/bin/env python3
"""Fresh DEV only: raw vs two independent guarded OPUS modes on one CPU host."""
import argparse,hashlib,json,os,select,statistics,subprocess,sys,threading,time
from pathlib import Path
CASES_SHA='d9819dc4cb7a431f48cf412fb53e74099f9ff38c7ac0efdb3506c5c231e8929e'
RUBRIC_SHA='f548b05c17650ce29cd3f504dda5561b9a533b7a6823b2d087299d0c02895bb1'
def now():return time.monotonic()
def digest(data):return hashlib.sha256(data).hexdigest()
def mem(pid):
 r={}
 for path in (f'/proc/{pid}/status',f'/proc/{pid}/smaps_rollup'):
  try:
   for l in Path(path).read_text().splitlines():
    if ':' in l:
     k,v=l.split(':',1)
     if k in ('VmRSS','VmHWM','Rss','Pss','Private_Clean','Private_Dirty'):r[k]=int(v.strip().split()[0])
  except OSError:pass
 return r
def read_line(proc,buffer,timeout):
 deadline=now()+timeout
 while b'\n' not in buffer:
  left=deadline-now()
  if left<=0 or not select.select([proc.stdout],[],[],left)[0]:raise TimeoutError('worker timed out')
  chunk=os.read(proc.stdout.fileno(),65536)
  if not chunk:raise RuntimeError('worker exited')
  buffer+=chunk
  if len(buffer)>1024*1024:raise ValueError('oversize worker response')
 line,buffer=buffer.split(b'\n',1)
 return json.loads(line),buffer
def block(mode,direction,rows,args,prev_stop):
 name=mode+'_'+direction.replace('-','_');out=args.out;root=args.opus_root
 started=now();samples=[];stop=threading.Event();records=[];result={}
 env=dict(os.environ,OMP_NUM_THREADS=str(args.threads),MKL_NUM_THREADS=str(args.threads),OPENBLAS_NUM_THREADS=str(args.threads))
 flags=[sys.executable,str(args.worker),'--model',str(root/(direction+'-ct2')),'--source',str(root/(direction+'-original')/'source.spm'),'--target',str(root/(direction+'-original')/'target.spm'),'--threads',str(args.threads),'--mode',mode]
 with (args.runtime_log_dir/(name+'.log')).open('wb') as log:
  proc=subprocess.Popen(flags,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=log,env=env)
  def sample():
   while not stop.is_set():
    m=mem(proc.pid)
    if m:samples.append({'at_ms':round((now()-started)*1000),**m})
    stop.wait(.05)
  th=threading.Thread(target=sample,daemon=True);th.start()
  try:
   ready,buffer=read_line(proc,b'',120);assert ready.get('ready')and ready['ct2_version']=='4.8.0'and ready['sentencepiece_version']=='0.2.1'and 'int8'in ready['compute_type']and ready['mode']==mode
   ready_ms=round((now()-started)*1000)
   result={'mode':mode,'direction':direction,'startup_ms':ready_ms,'worker':ready,'expected_count':len(rows),'previous_engine_stop_to_ready_ms':None if prev_stop is None else round((now()-prev_stop)*1000)}
   with (out/(name+'-rows.jsonl')).open('w',encoding='utf8') as fp:
    for row in rows:
     assert row['direction']==direction
     t=now()
     try:
      proc.stdin.write(json.dumps({'source':row['source']},ensure_ascii=False).encode()+b'\n');proc.stdin.flush()
      ans,buffer=read_line(proc,buffer,75)
      assert ans['native_batches']<=1
      if mode=='raw':assert isinstance(ans['answer'],str) and ans['answer'].strip() and not ans['abstained']
      elif ans['protected_spans'] and ans['answer'] is not None:assert ans['protected_verified']
      elif ans['abstained']:assert ans['answer'] is None
      rec={'id':row['id'],'category':row['category'],'direction':direction,'source_sha256':digest(row['source'].encode()),'elapsed_ms':round((now()-t)*1000),'technical_ok':True,**ans}
     except Exception as e:
      rec={'id':row['id'],'direction':direction,'category':row['category'],'technical_ok':False,'elapsed_ms':round((now()-t)*1000),'error_type':type(e).__name__}
     records.append(rec);fp.write(json.dumps(rec,ensure_ascii=False)+'\n');fp.flush()
     print(name,row['id'],rec['technical_ok'],rec.get('status'),rec['elapsed_ms'],flush=True)
     if not rec['technical_ok']:raise RuntimeError('technical worker failure '+row['id']+'; later rows unrun')
   result.update({'complete':True,'row_count':len(records),'abstained_count':sum(x['abstained']for x in records),'native_batches_total':sum(x['native_batches']for x in records),'first_reply_ms':records[0]['elapsed_ms'],'startup_plus_first_ms':ready_ms+records[0]['elapsed_ms'],'previous_engine_stop_to_first_reply_ms':None if prev_stop is None else round((started-prev_stop)*1000)+ready_ms+records[0]['elapsed_ms'],'warm_median_ms':statistics.median(r['elapsed_ms']for r in records[1:]),'all_median_ms':statistics.median(r['elapsed_ms']for r in records)})
  except Exception as e:
   result.update({'mode':mode,'direction':direction,'complete':False,'row_count':len(records),'error_type':type(e).__name__,'error':str(e)[:240]});raise
  finally:
   stop.set();th.join(timeout=2);stop_start=now()
   if proc.poll() is None:proc.terminate()
   try:proc.wait(timeout=10)
   except subprocess.TimeoutExpired:proc.kill();proc.wait()
   stopped=now()
   result.update({'process_stop_ms':round((stopped-stop_start)*1000),'sample_count':len(samples),'peak_RSS_kib':max((m.get('Rss',m.get('VmRSS',0))for m in samples),default=0),'peak_PSS_kib':max((m.get('Pss',0)for m in samples),default=0),'peak_VmHWM_kib':max((m.get('VmHWM',0)for m in samples),default=0)})
   (out/(name+'-summary.json')).write_text(json.dumps(result,ensure_ascii=False,indent=2))
   (out/(name+'-memory.json')).write_text(json.dumps(samples))
 return stopped
if __name__=='__main__':
 p=argparse.ArgumentParser()
 for flag in ['opus-root','worker','criteria','out','runtime-log-dir']:p.add_argument('--'+flag,type=Path,required=True)
 p.add_argument('--threads',type=int,required=True);args=p.parse_args();assert 1<=args.threads<=4
 raw=args.criteria.read_bytes();assert digest(raw)==CASES_SHA
 rows=json.loads(raw);assert [r['id']for r in rows]==[f'GRU{i:02}'for i in range(1,51)]+[f'GEN{i:02}'for i in range(1,51)]
 args.out.mkdir(parents=True,exist_ok=False);args.runtime_log_dir.mkdir(parents=True,exist_ok=False)
 for direction in ('ru-en','en-ru'):
  prov=json.loads((args.opus_root/(direction+'-provenance.json')).read_text());assert prov['reproducible_converted_bytes']
  (args.out/(direction+'-provenance.json')).write_text(json.dumps(prov,ensure_ascii=False,indent=2))
 order=[('raw','ru-en'),('mask','ru-en'),('segment','ru-en'),('segment','en-ru'),('mask','en-ru'),('raw','en-ru')]
 (args.out/'config.json').write_text(json.dumps({'cases_sha256':CASES_SHA,'private_rubric_sha256':RUBRIC_SHA,'threads':args.threads,'compute':'int8','beam':4,'output_tokens_cap':128,'order':order,'raw_baseline_plus_independent_mask_and_segment':True,'no_auto_fallback':True,'max_native_batches_per_request':1,'os_cache_uncontrolled':True},indent=2))
 stop=None
 for mode,direction in order:
  chunk=[r for r in rows if r['direction']==direction];assert len(chunk)==50
  stop=block(mode,direction,chunk,args,stop)
 (args.out/'completion.json').write_text(json.dumps({'rows_per_mode':100,'rows_per_direction':50,'complete_blocks':6,'all_modes':3,'raw_model_only':True,'no_output_code_executed':True,'no_weight_redistribution':True,'abstentions_count_as_not_correct':True}))
