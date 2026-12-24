#!/usr/bin/env python3
import argparse,json,re
from pathlib import Path

def require(ok,message):
    if not ok: raise RuntimeError(message)

def sse(path,complete):
    raw=path.read_text(encoding='utf-8');content=[];done=events=progress=0
    for line in raw.splitlines(keepends=True):
        if not line.endswith(('\n','\r')) and not complete:break
        line=line.rstrip('\r\n')
        if not line or line.startswith(':'):continue
        require(line.startswith('data:'),'Unsupported SSE line: '+path.name)
        payload=line[5:].lstrip()
        if payload=='[DONE]':done+=1;continue
        require(done==0,'Event after DONE: '+path.name)
        event=json.loads(payload);require(isinstance(event,dict) and 'error' not in event,'Invalid SSE event: '+path.name);events+=1
        if 'prompt_progress' in event or 'progress' in event:progress+=1
        choices=event.get('choices',[]);require(isinstance(choices,list),'Invalid choices')
        for choice in choices:
            require(isinstance(choice,dict),'Invalid choice');delta=choice.get('delta',{});require(isinstance(delta,dict),'Invalid delta');value=delta.get('content')
            if value is not None:require(isinstance(value,str),'Invalid content');content.append(value)
    answer=''.join(content);require(bool(answer.strip()) and events>0,'No actual visible answer: '+path.name);require(done==(1 if complete else 0),'Unexpected DONE: '+path.name)
    return {'events':events,'progress_events':progress,'done':done,'answer':answer}

def main():
    p=argparse.ArgumentParser();p.add_argument('evidence',type=Path);root=p.parse_args().evidence
    log=(root/'native-real-transport.log').read_text(encoding='utf-8-sig')
    for marker in ('NATIVE_REAL_PINNED_TRANSPORT_PASS authenticated_same_tuple=true actual_model=true sse=true stop_next=true owned_retired=true no_managed_provider_grant=true','NATIVE_REAL_CHAT_OK','NATIVE_REAL_STOP_OK','NATIVE_REAL_NEXT_OK'):require(marker in log,'Missing proof marker '+marker)
    require(json.loads((root/'health.json').read_text(encoding='utf-8')).get('status')=='ok','Initial health not ready')
    first=sse(root/'chat.sse',True);stop=sse(root/'stop.sse',False);following=sse(root/'next.sse',True)
    released=re.search(r'NATIVE_REAL_RECOVERY released=true restart=false ms=(\d+)',log)
    restarted=re.search(r'NATIVE_REAL_RECOVERY released=false restart=true prior_exit=true no_replay=true ms=(\d+)',log)
    require(bool(released)^bool(restarted),'Missing/ambiguous bounded recovery')
    if released:
        slots=json.loads((root/'slots.json').read_text(encoding='utf-8'));require(isinstance(slots,list) and len(slots)==1 and isinstance(slots[0],dict) and slots[0].get('is_processing') is False,'Slot not independently idle')
    else:require(json.loads((root/'restart-health.json').read_text(encoding='utf-8')).get('status')=='ok','New worker health missing')
    report={'first':first,'stop':stop,'next':following,'recovery':'same_worker_idle' if released else 'retired_then_restarted','recovery_ms':int((released or restarted)[1]),'exact_first_answer':first['answer'].strip()=='READY','exact_next_answer':following['answer'].strip()=='NEXT','managed_provider_grant':False,'transport_only':True}
    (root/'verified-sse-summary.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    print('TRENVOQ_NATIVE_REAL_SSE_VERIFIED full_answers=2 partial_cancel=1 stop_next=true recovery='+report['recovery']+' exact_first='+str(report['exact_first_answer']).lower()+' exact_next='+str(report['exact_next_answer']).lower()+' transport_only=true')
if __name__=='__main__':main()
