#!/usr/bin/env python3
"""Sample a launched private session AND its descendant tree, not pgrp.
Use exact /proc/exe paths for app/model; do not emit unrelated process args."""
import argparse, json, os, pathlib, signal, subprocess, sys,time
P=pathlib.Path('/proc')
def proc_table():
 out={}
 for p in P.iterdir():
  if not p.name.isdigit():continue
  try:
   stat=(p/'stat').read_text().rsplit(')',1)[1].split()
   out[int(p.name)]=(int(stat[1]),int(stat[2]),int(stat[3]),int(stat[19]),int(stat[11])+int(stat[12]))
  except (OSError,ValueError,IndexError):pass
 return out
def metrics(pid):
 p=P/str(pid)
 try:
  status=(p/'status').read_text().splitlines()
  rss=next((int(l.split()[1])*1024 for l in status if l.startswith('VmRSS:')),0)
 except (OSError,StopIteration,ValueError):return None,None
 try: pss=next(int(l.split()[1])*1024 for l in (p/'smaps_rollup').read_text().splitlines() if l.startswith('Pss:'))
 except (OSError,ValueError,StopIteration):pss=None
 return rss,pss
def run(args):
 exe_targets={str(pathlib.Path(args.godot).resolve()):'app',str(pathlib.Path(args.engine).resolve()):'engine'}
 command=args.command[1:] if args.command and args.command[0]=='--' else args.command
 if not command:raise ValueError('Missing command')
 proc=subprocess.Popen(command,start_new_session=True)
 clock=os.sysconf('SC_CLK_TCK')
 seen={};known={};app_seen=False;model_seen=False;start=time.time()
 def sample():
  nonlocal app_seen,model_seen
  table=proc_table()
  # session ID is stat field 6 (index3 after comm/state). timeout often creates its own pgrp.
  owned={pid for pid,v in table.items() if v[2]==proc.pid or pid==proc.pid or known.get(pid)==v[3]}
  while True:
   extra={pid for pid,v in table.items() if v[0] in owned}
   if extra<=owned:break
   owned|=extra
  for pid in owned:known[pid]=table[pid][3]
  sums={'tree':{'rss':0,'pss':0,'rss_n':0,'pss_n':0,'n':0,'cpu_ticks':0},'app':{'rss':0,'pss':0,'rss_n':0,'pss_n':0,'n':0,'cpu_ticks':0},'engine':{'rss':0,'pss':0,'rss_n':0,'pss_n':0,'n':0,'cpu_ticks':0}}
  ids={'app':[],'engine':[]}
  for pid in sorted(owned):
   v=table[pid]
   try: identity=os.path.realpath(P/str(pid)/'exe'); role=exe_targets.get(identity)
   except OSError:role=None
   rss,pss=metrics(pid)
   targets=['tree']+([role] if role else [])
   if role:
    ids[role].append({'pid':pid,'start_ticks':v[3]})
    seen[(pid,v[3],role)]=max(seen.get((pid,v[3],role),0),v[4])
   for target in targets:
    s=sums[target];s['n']+=1;s['cpu_ticks']+=v[4]
    if rss is not None:s['rss']+=rss;s['rss_n']+=1
    if pss is not None:s['pss']+=pss;s['pss_n']+=1
  app_seen|=bool(ids['app']);model_seen|=bool(ids['engine'])
  def field(s,k):
   return s[k+'_n']==s['n'] and s['n']>0 and s[k] or (0 if s['n']>0 and s[k+'_n']==s['n'] else None)
  mem={}
  for l in (P/'meminfo').read_text().splitlines():
   k,v=l.split(':',1)
   if v.split()[0].isdigit():mem[k]=int(v.split()[0])*1024
  vm={}
  for l in (P/'vmstat').read_text().splitlines():
   k,v=l.split()
   if k in ('pgfault','pgmajfault','pswpin','pswpout'):vm[k]=int(v)
  return {'unix_s':time.time(),'monotonic_s':time.monotonic(),'clock_ticks_per_s':clock,'members':sums['tree']['n'],
    'tree_rss_bytes':field(sums['tree'],'rss'),'tree_pss_bytes':field(sums['tree'],'pss'),
    'app_members':sums['app']['n'],'engine_members':sums['engine']['n'],'app_model_members':sums['app']['n']+sums['engine']['n'],'app_ids':ids['app'],'engine_ids':ids['engine'],
    'app_rss_bytes':field(sums['app'],'rss'),'app_pss_bytes':field(sums['app'],'pss'),'engine_rss_bytes':field(sums['engine'],'rss'),'engine_pss_bytes':field(sums['engine'],'pss'),
    'app_cpu_ticks_highwater':sum(n for (pid,st,r),n in seen.items() if r=='app'),'engine_cpu_ticks_highwater':sum(n for (pid,st,r),n in seen.items() if r=='engine'),
    'system_used_bytes':mem['MemTotal']-mem['MemAvailable'],'system_total_bytes':mem['MemTotal'],'system_available_bytes':mem['MemAvailable'],'swap_used_bytes':mem['SwapTotal']-mem['SwapFree'],'vm_counters':vm}
 try:
  with pathlib.Path(args.output).open('x') as out:
   while proc.poll() is None:
    out.write(json.dumps(sample(),separators=(',',':'))+'\n');out.flush();time.sleep(.12)
   out.write(json.dumps(sample(),separators=(',',':'))+'\n')
 finally:
  if proc.poll() is None:
   try:os.killpg(proc.pid,signal.SIGTERM)
   except (ProcessLookupError,PermissionError):pass
 rc=proc.wait()
 summary={'app_observed':app_seen,'engine_observed':model_seen,'exit_code':rc,'elapsed_s':time.time()-start,'identity_method':'exact exe path + owned session/descendants','engine_required_per_row':'verify_evidence.py, based on actual response origin, not prompt topic'}
 pathlib.Path(args.summary).write_text(json.dumps(summary,indent=2)+'\n')
 if not app_seen:return 86
 return rc
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('output');p.add_argument('summary');p.add_argument('godot');p.add_argument('engine');p.add_argument('command',nargs=argparse.REMAINDER)
 sys.exit(run(p.parse_args()))
