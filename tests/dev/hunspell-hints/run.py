import csv,json,os,re,resource,statistics,subprocess,sys,threading,time
from pathlib import Path
exe,aff,dic,inputs,out = sys.argv[1:]
rows=list(csv.reader(open(inputs,encoding='utf-8',newline=''),delimiter='\t'))
assert len(rows)==180 and all(len(r)==2 and re.fullmatch(r'[a-z0-9]{12,64}',r[0]) for r in rows) and len({r[0] for r in rows})==180
out=Path(out);out.mkdir(parents=True,exist_ok=True)
assert not (out/'rows.jsonl').exists()
def pss(pid):
    try:
        for l in Path(f'/proc/{pid}/smaps_rollup').read_text().splitlines():
            if l.startswith('Pss:'):return int(l.split()[1])
    except (OSError,ValueError):pass
    return 0
baseline=pss(os.getpid());peak=[baseline,0,baseline];stop=threading.Event()
t0=time.perf_counter_ns()
p=subprocess.Popen([exe,aff,dic],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,encoding='utf-8',bufsize=1)
def sample():
    while not stop.is_set():
        a,b=pss(os.getpid()),pss(p.pid);peak[0]=max(peak[0],a+b);peak[1]=max(peak[1],b);peak[2]=max(peak[2],a);stop.wait(.020)
sampler=threading.Thread(target=sample,daemon=True);sampler.start()
assert p.stdout.readline().rstrip('\n')=='READY'
cold=(time.perf_counter_ns()-t0)/1e6
allowed=re.compile(r'[А-ЯЁа-яё ,.!?]+')
risk=re.compile(r'\b(?:не|ни|нет|без|имя|имени|именем|фамили[а-яё]*|зовут|названи[а-яё]*|ник[а-яё]*|путь|адрес|почт[а-яё]*|парол[а-яё]*|код[а-яё]*|файл[а-яё]*|ссыл[а-яё]*)\b')
def rpc(op,w):
    p.stdin.write(op+'\t'+w+'\n');p.stdin.flush();v=p.stdout.readline()
    if not v:raise RuntimeError('worker exited')
    return v.rstrip('\n').split('\t')
def inspect(q):
    if not 1<=len(q)<=240 or not allowed.fullmatch(q) or risk.search(q.lower()):return {'status':'protected','hint':None}
    words=re.findall(r'[А-ЯЁа-яё]+',q)
    if not 2<=len(words)<=18 or any(len(w)>40 for w in words):return {'status':'protected','hint':None}
    unknown=[]
    for i,w in enumerate(words):
        if w!=w.lower() and (i!=0 or w!=w.capitalize()):return {'status':'protected','hint':None}
        known=rpc('C',w.lower())
        if known==['MISS']:
            if w!=w.lower() or len(w)<4:return {'status':'protected','hint':None}
            unknown.append(w)
        elif known!=['KNOWN']:raise RuntimeError('invalid check response')
    if len(unknown)!=1:return {'status':'known_or_multiple','hint':None}
    w=unknown[0];r=rpc('S',w)
    assert r[0]=='ALTS' and r.count('RAW')==1
    split=r.index('RAW');n=int(r[1]);alts=r[2:split];raw=r[split+1:]
    assert 0<=n<=4 and len(alts)==n and len(raw)<=3
    hint=alts[0] if n==1 and alts[0] in raw else None
    return {'status':'hint' if hint else 'abstain','hint':hint,'unknown':w,'dict_candidates':alts[:3],'dict_count_lower_bound':n,'raw_top3':raw}
try:
    records=[]
    for rid,q in rows:
        t=time.perf_counter_ns();r=inspect(q);ms=(time.perf_counter_ns()-t)/1e6
        records.append(dict(row_id=rid,**r,ms=ms));assert q==dict(rows)[rid]
        with (out/'rows.jsonl').open('a',encoding='utf-8') as f:f.write(json.dumps(records[-1],ensure_ascii=False)+'\n')
    p.stdin.close();assert p.wait(timeout=10)==0
finally:
    if p.poll() is None:p.kill();p.wait()
    stop.set();sampler.join()
ms=[r['ms'] for r in records];active=[r['ms'] for r in records if r['status'] in {'hint','abstain'}]
def stats(a):return {'n':len(a),'p50_ms':statistics.median(a),'p95_ms':sorted(a)[max(0,(95*len(a)+99)//100-1)],'max_ms':max(a)} if a else {'n':0}
summary={'n':len(records),'cold_worker_ready_ms':cold,'all_latency':stats(ms),'candidate_latency':stats(active),'sample_ms':20,'python_baseline_pss_kib':baseline,'peak_sampled_combined_pss_kib':peak[0],'peak_sampled_child_pss_kib':peak[1],'peak_sampled_python_pss_kib':peak[2],'child_ru_maxrss_kib':resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss,'inference_calls':0}
assert len(records)==180 and {r['row_id'] for r in records}=={r[0] for r in rows}
(out/'metrics.json').write_text(json.dumps(summary,indent=2)+'\n');print(json.dumps(summary,indent=2))
