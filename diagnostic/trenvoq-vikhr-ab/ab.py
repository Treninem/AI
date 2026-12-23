#!/usr/bin/env python3
"""Same-host, counterbalanced fresh Russian-language DEV model A/B. No model output is executed."""
import argparse, hashlib, json, os, statistics, subprocess, threading, time, urllib.error, urllib.request
from pathlib import Path
PORT=18907
SYSTEM="Ты TRENVOQ AI. Выполняй последнюю просьбу. Ответь на указанном пользователем языке, иначе на языке пользователя. Соблюдай запрошенный формат и объём. Не выдумывай факты. Инструментов нет: не утверждай, что что-либо сделал вне чата."
CRITERIA_SHA="5b5ee67f85234d96b2db7b35e60b58277848e4bce1d34baa4c662eb4b19de92a"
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
def block(name,arm,rows,args,prev_stop):
    out=args.out; model=args.old if arm=='old' else args.vikhr
    flags=['-m',str(model),'--host','127.0.0.1','--port',str(PORT),'--ctx-size','4096','--parallel','1','--threads',str(args.threads),'--threads-batch',str(args.threads),'--batch-size','64','--ubatch-size','32','--alias','TRENVOQ-vikhr-ab','--jinja','--n-gpu-layers','0']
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
                group=''; messages=[]
                for row in rows:
                    if row['group']!=group:
                        group=row['group']
                        messages=[{'role':'system','content':SYSTEM}]
                    messages.append({'role':'user','content':row['query']})
                    payload={'model':'TRENVOQ-vikhr-ab','messages':messages,'temperature':.2,'max_tokens':row['max_tokens'],'reasoning_effort':'none','seed':418,'stream':False}
                    t=now()
                    try:
                        ans=request('/v1/chat/completions',payload,timeout=75); choice=ans['choices'][0]; message=choice['message']; text=message.get('content') or ''
                        rec={'id':row['id'],'category':row['category'],'answer':text,'elapsed_ms':round((now()-t)*1000),'ok':bool(text.strip()),'finish_reason':choice.get('finish_reason'),'usage':ans.get('usage',{}),'timings':ans.get('timings',{}),'reasoning_chars':len(message.get('reasoning_content') or ''),'messages_sha256':sha_obj(messages),'payload_sha256':sha_obj(payload)}
                    except Exception as e:
                        rec={'id':row['id'],'category':row['category'],'answer':'','ok':False,'elapsed_ms':round((now()-t)*1000),'error_type':type(e).__name__}
                    records.append(rec);fp.write(json.dumps(rec,ensure_ascii=False)+'\n');fp.flush()
                    print(name,row['id'],rec['ok'],rec['elapsed_ms'],flush=True)
                    if not rec['ok']:raise RuntimeError('failed genuine response '+row['id']+'; later rows unrun')
                    messages.append({'role':'assistant','content':rec['answer']})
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
def main():
    p=argparse.ArgumentParser()
    for flag in ['engine','old','vikhr','criteria','out','runtime-log-dir']:p.add_argument('--'+flag,type=Path,required=True)
    p.add_argument('--threads',type=int,required=True);args=p.parse_args()
    assert 1<=args.threads<=4
    raw=args.criteria.read_bytes();assert digest(raw)==CRITERIA_SHA
    rows=json.loads(raw);assert len(rows)==30 and [r['id'] for r in rows]==[f'R{i:02}' for i in range(1,31)] and rows[14]['group']!=rows[15]['group']
    args.out.mkdir(parents=True,exist_ok=False);args.runtime_log_dir.mkdir(parents=True,exist_ok=False)
    (args.out/'config.json').write_text(json.dumps({'criteria_sha256':CRITERIA_SHA,'engine_sha256':digest(args.engine.read_bytes()),'model_old_sha256':'d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5','model_vikhr_sha256':'d82b16244a33dbbde4742e38e42b2b3d74dd883f4b8ff4ae53eca29aabf60662','threads':args.threads,'ctx':4096,'batch':64,'ubatch':32,'max_tokens':128,'temperature':.2,'seed':418,'cpu_layers':0,'system_sha256':digest(SYSTEM.encode()),'order':['old_a','vikhr_a','vikhr_b','old_b'],'manual_grade_required':True,'one_model_at_time':True,'os_cache_uncontrolled':True},indent=2))
    stop=None
    for name,arm,chunk in [('old_a','old',rows[:15]),('vikhr_a','vikhr',rows[:15]),('vikhr_b','vikhr',rows[15:]),('old_b','old',rows[15:])]:
        stop=block(name,arm,chunk,args,stop)
    (args.out/'completion.json').write_text(json.dumps({'both_rows':30,'blocks_complete':4,'raw_model_only':True,'no_output_code_executed':True}))
if __name__=='__main__':main()
