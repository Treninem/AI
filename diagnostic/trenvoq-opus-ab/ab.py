#!/usr/bin/env python3
"""Same-host, counterbalanced fresh bidirectional translation DEV A/B. No model output is executed."""
import argparse, hashlib, json, os, statistics, subprocess, threading, time, urllib.error, urllib.request, select, sys
from pathlib import Path
PORT=18907
SYSTEM="Ты TRENVOQ AI. Выполни полный перевод текста на запрошенный язык, сохрани смысл, числа, имена, отрицания и технические обозначения. Верни только перевод. Не выдумывай новые сведения. Инструментов нет."
CRITERIA_SHA="87421e101be5484f085e09c028f05d1e7e9f7a6d44daef3d5b8bb484ba30bf29"
def now():return time.monotonic()
def digest(data):return hashlib.sha256(data).hexdigest()
def sha_obj(obj):return digest(json.dumps(obj,ensure_ascii=False,sort_keys=True,separators=(',',':')).encode())
def request(path,payload=None,timeout=60):
    req=urllib.request.Request(f'http://127.0.0.1:{PORT}'+path,data=None if payload is None else json.dumps(payload,ensure_ascii=False).encode(),headers={'Content-Type':'application/json'})
    with urllib.request.urlopen(req,timeout=timeout) as f:
        data=f.read(1024*1024+1)
        if len(data)>1024*1024: raise ValueError('oversize response')
        return json.loads(data)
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
def old_block(name,rows,args,prev_stop):
    out=args.out; model=args.old; arm="old"
    flags=['-m',str(model),'--host','127.0.0.1','--port',str(PORT),'--ctx-size','4096','--parallel','1','--threads',str(args.threads),'--threads-batch',str(args.threads),'--batch-size','64','--ubatch-size','32','--alias','TRENVOQ-opus-ab','--jinja','--n-gpu-layers','0']
    env=dict(os.environ,LD_LIBRARY_PATH=str(args.engine.parent))
    samples=[]; stop=threading.Event(); started=now(); records=[]; result={}
    # Engine stdout restricted to runner temp, not uploaded; logs may contain temporary file paths.
    with (args.runtime_log_dir/(name+'.log')).open('wb') as log:
        proc=subprocess.Popen([str(args.engine)]+flags,stdout=log,stderr=subprocess.STDOUT,env=env)
        def sample():
            while not stop.is_set():
                m=mem(proc.pid)
                if m:samples.append({'at_ms':round((now()-started)*1000),**m})
                stop.wait(.15)
        th=threading.Thread(target=sample,daemon=True);th.start()
        try:
            while now()-started<120:
                if proc.poll() is not None:raise RuntimeError('engine stopped during startup')
                try:
                    if request('/health',timeout=.8).get('status')=='ok':break
                except (OSError,ValueError,urllib.error.URLError):pass
                time.sleep(.15)
            else:raise RuntimeError('startup expired')
            ready_ms=round((now()-started)*1000)
            test_template=request('/apply-template',{'messages':[{'role':'system','content':SYSTEM},{'role':'user','content':'Ответь коротко: тест шаблона.'}],'add_generation_prompt':True,'reasoning_effort':'none'},timeout=8)
            prompt=test_template.get('prompt','')
            assert prompt, 'template returned empty'
            result={'block':name,'arm':arm,'startup_ms':ready_ms,'template_sha256':digest(prompt.encode()),'template_chars':len(prompt),'has_open_think':'<think>' in prompt,'has_close_think':'</think>' in prompt,'previous_engine_stop_to_ready_ms':None if prev_stop is None else round((now()-prev_stop)*1000),'expected_count':len(rows)}
            with (out/(name+'-rows.jsonl')).open('w',encoding='utf8') as fp:
                for row in rows:
                    target='английский' if row['direction']=='ru-en' else 'русский'
                    query='Переведи на '+target+' язык, только перевод:\n'+row['source']
                    messages=[{'role':'system','content':SYSTEM},{'role':'user','content':query}]
                    payload={'model':'TRENVOQ-opus-ab','messages':messages,'temperature':.2,'max_tokens':128,'reasoning_effort':'none','seed':418,'stream':False}
                    t=now()
                    try:
                        ans=request('/v1/chat/completions',payload,timeout=75); choice=ans['choices'][0]; message=choice['message']; text=message.get('content') or ''
                        rec={'id':row['id'],'category':row['category'],'direction':row['direction'],'source_sha256':digest(row['source'].encode()),'answer':text,'elapsed_ms':round((now()-t)*1000),'ok':bool(text.strip()),'finish_reason':choice.get('finish_reason'),'usage':ans.get('usage',{}),'timings':ans.get('timings',{}),'reasoning_chars':len(message.get('reasoning_content') or ''),'messages_sha256':sha_obj(messages),'payload_sha256':sha_obj(payload)}
                    except Exception as e:
                        rec={'id':row['id'],'category':row['category'],'answer':'','ok':False,'elapsed_ms':round((now()-t)*1000),'error_type':type(e).__name__}
                    records.append(rec);fp.write(json.dumps(rec,ensure_ascii=False)+'\n');fp.flush()
                    print(name,row['id'],rec['ok'],rec['elapsed_ms'],flush=True)
                    if not rec['ok']:raise RuntimeError('failed genuine response '+row['id']+'; later rows unrun')
            result.update({'complete':True,'row_count':len(records),'first_reply_ms':records[0]['elapsed_ms'],'startup_plus_first_ms':ready_ms+records[0]['elapsed_ms'],'previous_engine_stop_to_first_reply_ms':None if prev_stop is None else round((started-prev_stop)*1000)+ready_ms+records[0]['elapsed_ms'],'warm_median_ms':statistics.median(r['elapsed_ms'] for r in records[1:]),'all_median_ms':statistics.median(r['elapsed_ms'] for r in records)})
        except Exception as e:
            result.update({'block':name,'arm':arm,'complete':False,'row_count':len(records),'error_type':type(e).__name__,'error':str(e)[:240]})
            raise
        finally:
            stop.set();th.join(timeout=2)
            stop_start=now()
            if proc.poll() is None:proc.terminate()
            try:proc.wait(timeout=10)
            except subprocess.TimeoutExpired:proc.kill();proc.wait()
            stopped=now()
            result.update({'process_stop_ms':round((stopped-stop_start)*1000),'sample_count':len(samples),'peak_RSS_kib':max((m.get('Rss',m.get('VmRSS',0)) for m in samples),default=0),'peak_PSS_kib':max((m.get('Pss',0) for m in samples),default=0),'peak_VmHWM_kib':max((m.get('VmHWM',0) for m in samples),default=0)})
            (out/(name+'-summary.json')).write_text(json.dumps(result,ensure_ascii=False,indent=2))
            (out/(name+'-memory.json')).write_text(json.dumps(samples))
    return stopped

def read_line(proc,buffer,timeout):
    deadline=now()+timeout
    while b"\n" not in buffer:
        left=deadline-now()
        if left<=0:raise TimeoutError("translator worker timed out")
        if not select.select([proc.stdout],[],[],left)[0]:raise TimeoutError("translator worker timed out")
        chunk=os.read(proc.stdout.fileno(),65536)
        if not chunk:raise RuntimeError("translator worker exited")
        buffer+=chunk
        if len(buffer)>1024*1024:raise ValueError("worker response oversized")
    line,buffer=buffer.split(b"\n",1)
    return json.loads(line),buffer
def opus_block(name,direction,rows,args,prev_stop):
    out=args.out;started=now();samples=[];stop=threading.Event();records=[];result={}
    root=args.opus_root
    env=dict(os.environ,OMP_NUM_THREADS=str(args.threads),MKL_NUM_THREADS=str(args.threads),OPENBLAS_NUM_THREADS=str(args.threads))
    flags=[sys.executable,str(args.worker),'--model',str(root/(direction+'-ct2')),'--source',str(root/(direction+'-original')/'source.spm'),'--target',str(root/(direction+'-original')/'target.spm'),'--threads',str(args.threads)]
    with (args.runtime_log_dir/(name+'.log')).open('wb') as log:
        proc=subprocess.Popen(flags,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=log,env=env)
        def sample():
            while not stop.is_set():
                m=mem(proc.pid)
                if m:samples.append({'at_ms':round((now()-started)*1000),**m})
                stop.wait(.05)
        th=threading.Thread(target=sample,daemon=True);th.start()
        try:
            ready,buffer=read_line(proc,b'',120);assert ready.get('ready') and ready['ct2_version']=='4.8.0' and ready['sentencepiece_version']=='0.2.1'
            assert 'int8' in ready['compute_type']
            ready_ms=round((now()-started)*1000)
            result={'block':name,'arm':'opus','direction':direction,'startup_ms':ready_ms,'worker':ready,'expected_count':len(rows),'previous_engine_stop_to_ready_ms':None if prev_stop is None else round((now()-prev_stop)*1000)}
            with (out/(name+'-rows.jsonl')).open('w',encoding='utf8') as fp:
                for row in rows:
                    assert row['direction']==direction
                    t=now()
                    try:
                        proc.stdin.write(json.dumps({'source':row['source']},ensure_ascii=False).encode()+b'\n');proc.stdin.flush()
                        ans,buffer=read_line(proc,buffer,75);answer=ans['answer']
                        rec={'id':row['id'],'category':row['category'],'direction':direction,'source_sha256':digest(row['source'].encode()),'answer':answer,'elapsed_ms':round((now()-t)*1000),'ok':bool(answer.strip()),'source_tokens':ans['source_tokens'],'output_tokens':ans['output_tokens'],'native_elapsed_ms':ans['native_elapsed_ms'],'output_limit_reached':ans['output_limit_reached']}
                    except Exception as e:
                        rec={'id':row['id'],'direction':direction,'category':row['category'],'answer':'','ok':False,'elapsed_ms':round((now()-t)*1000),'error_type':type(e).__name__}
                    records.append(rec);fp.write(json.dumps(rec,ensure_ascii=False)+'\n');fp.flush()
                    print(name,row['id'],rec['ok'],rec['elapsed_ms'],flush=True)
                    if not rec['ok']:raise RuntimeError('failed genuine translation '+row['id']+'; later rows unrun')
            result.update({'complete':True,'row_count':len(records),'first_reply_ms':records[0]['elapsed_ms'],'startup_plus_first_ms':ready_ms+records[0]['elapsed_ms'],'previous_engine_stop_to_first_reply_ms':None if prev_stop is None else round((started-prev_stop)*1000)+ready_ms+records[0]['elapsed_ms'],'warm_median_ms':statistics.median(r['elapsed_ms'] for r in records[1:]),'all_median_ms':statistics.median(r['elapsed_ms'] for r in records)})
        except Exception as e:
            result.update({'block':name,'arm':'opus','direction':direction,'complete':False,'row_count':len(records),'error_type':type(e).__name__,'error':str(e)[:240]});raise
        finally:
            stop.set();th.join(timeout=2);stop_start=now()
            if proc.poll() is None:proc.terminate()
            try:proc.wait(timeout=10)
            except subprocess.TimeoutExpired:proc.kill();proc.wait()
            stopped=now()
            result.update({'process_stop_ms':round((stopped-stop_start)*1000),'sample_count':len(samples),'peak_RSS_kib':max((m.get('Rss',m.get('VmRSS',0)) for m in samples),default=0),'peak_PSS_kib':max((m.get('Pss',0) for m in samples),default=0),'peak_VmHWM_kib':max((m.get('VmHWM',0) for m in samples),default=0)})
            (out/(name+'-summary.json')).write_text(json.dumps(result,ensure_ascii=False,indent=2))
            (out/(name+'-memory.json')).write_text(json.dumps(samples))
    return stopped
def main():
    p=argparse.ArgumentParser()
    for flag in ['engine','old','opus-root','worker','criteria','out','runtime-log-dir']:p.add_argument('--'+flag,type=Path,required=True)
    p.add_argument('--threads',type=int,required=True);args=p.parse_args()
    assert 1<=args.threads<=4
    raw=args.criteria.read_bytes();assert digest(raw)==CRITERIA_SHA
    rows=json.loads(raw);assert len(rows)==80 and [r['id'] for r in rows]==[f'RU{i:02}' for i in range(1,41)]+[f'EN{i:02}' for i in range(1,41)]
    assert all(r['direction']=='ru-en' for r in rows[:40]) and all(r['direction']=='en-ru' for r in rows[40:])
    args.out.mkdir(parents=True,exist_ok=False);args.runtime_log_dir.mkdir(parents=True,exist_ok=False)
    for direction in ('ru-en','en-ru'):
        prov=json.loads((args.opus_root/(direction+'-provenance.json')).read_text())
        assert prov['converted_total_bytes']>0 and prov['npz_header_check']['object_arrays']==0
        (args.out/(direction+'-provenance.json')).write_text(json.dumps(prov,ensure_ascii=False,indent=2))
    (args.out/'config.json').write_text(json.dumps({'cases_sha256':CRITERIA_SHA,'private_rubric_sha256':'c9448ad0782d465df9c6ce487dd8f20e7d787041d15b89358ec8b46f658c0814','engine_sha256':digest(args.engine.read_bytes()),'model_old_sha256':'d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5','threads':args.threads,'ctx':4096,'batch':64,'ubatch':32,'max_tokens':128,'temperature':.2,'seed':418,'cpu_layers':0,'system_sha256':digest(SYSTEM.encode()),'opus_quantization':'int8','opus_beam_size':4,'opus_max_output_tokens':128,'order':['old_ru_en','opus_ru_en','opus_en_ru','old_en_ru'],'manual_grade_required':True,'one_model_at_time':True,'os_cache_uncontrolled':True},indent=2))
    stop=old_block('old_ru_en',rows[:40],args,None)
    stop=opus_block('opus_ru_en','ru-en',rows[:40],args,stop)
    stop=opus_block('opus_en_ru','en-ru',rows[40:],args,stop)
    stop=old_block('old_en_ru',rows[40:],args,stop)
    (args.out/'completion.json').write_text(json.dumps({'rows_per_arm':80,'rows_per_direction':40,'blocks_complete':4,'raw_model_only':True,'no_output_code_executed':True,'no_weight_redistribution':True}))
if __name__=='__main__':main()
