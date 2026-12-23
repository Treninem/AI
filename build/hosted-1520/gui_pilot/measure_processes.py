import json,os,pathlib,subprocess,sys,time
out=pathlib.Path(sys.argv[1]); cmd=sys.argv[2:]
proc=subprocess.Popen(cmd,start_new_session=True)
clock=os.sysconf('SC_CLK_TCK')
def sample():
    total_rss=total_pss=pss_count=cpu=members=app_rss=app_pss=app_count=app_pss_count=app_cpu=0
    for p in pathlib.Path('/proc').iterdir():
        if not p.name.isdigit():continue
        try:
            stat=(p/'stat').read_text().rsplit(')',1)[1].split()
            if int(stat[2])!=proc.pid:continue
            members+=1; ticks=int(stat[11])+int(stat[12]);cpu+=ticks
            comm=(p/'comm').read_text().strip().lower(); app=comm.startswith('godot') or comm.startswith('llama-server')
            if app: app_count+=1;app_cpu+=ticks
            status=(p/'status').read_text().splitlines()
            rss=next((int(l.split()[1]) for l in status if l.startswith('VmRSS:')),0)*1024;total_rss+=rss
            if app: app_rss+=rss
            try:
                rollup=(p/'smaps_rollup').read_text().splitlines()
                pss=next(int(l.split()[1]) for l in rollup if l.startswith('Pss:'))*1024;total_pss+=pss;pss_count+=1
                if app:app_pss+=pss;app_pss_count+=1
            except (OSError,StopIteration):pass
        except (OSError,IndexError,ValueError):pass
    mi=dict((k,int(v.split()[0])*1024) for k,v in (l.split(':',1) for l in pathlib.Path('/proc/meminfo').read_text().splitlines()) if v.split()[0].isdigit())
    return {'t':time.monotonic(),'members':members,'rss_bytes':total_rss,'pss_bytes':total_pss if pss_count==members else None,'pss_processes':pss_count,'cpu_ticks':cpu,'app_model_rss_bytes':app_rss,'app_model_pss_bytes':app_pss if app_count>0 and app_pss_count==app_count else None,'app_model_members':app_count,'app_model_cpu_ticks':app_cpu,'system_used_bytes':mi['MemTotal']-mi['MemAvailable'],'system_total_bytes':mi['MemTotal'],'swap_used_bytes':mi['SwapTotal']-mi['SwapFree']}
with out.open('w') as f:
    while proc.poll() is None:
        f.write(json.dumps(sample())+'\n');f.flush();time.sleep(1)
sys.exit(proc.returncode)
