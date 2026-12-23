#!/usr/bin/env python3
"""Frozen R2 independent input-only plan. No rubric, model or action."""
import argparse,collections,hashlib,json
from pathlib import Path
ROOT=Path(__file__).parent
INPUT_SHA='38cdc35469090c0d70a2aeb6e8198dff67825afc8380baefcaae537c625ff04f'
SESSION_SHA='d863a2f1dd65e6ed573aff5f50e1c8a74399a7e9a348d3710c202965d10a62e5'
REGISTRY_SHA='61fbfa6d8f226a4a767bf848ea9e8d61889641f518b4121d8846bbf36066dc36'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def write(p,x):Path(p).write_text(json.dumps(x,ensure_ascii=False,indent=2)+'\n')
def readlines(p):return [json.loads(l) for l in Path(p).read_text().splitlines() if l.strip()]
def validate():
 p=ROOT/'inputs/heldout-inputs.jsonl';d=ROOT/'inputs/dialogue-sessions.json';assert sha(p)==INPUT_SHA and sha(d)==SESSION_SHA
 rows=readlines(p);dialogue=json.loads(d.read_text());assert len(rows)==100 and [r['id'] for r in rows]==[f'R2H{i:03}' for i in range(1,101)] and len({r['prompt'] for r in rows})==100
 allowed={'id','category','prompt','session_id','turn','execution_policy','shard'}
 assert all(set(r)==allowed or set(r)==allowed|{'variant','typo_pair'} for r in rows)
 assert all(r['execution_policy'] in {'answer_text_only','classify_only'} and r['prompt'].strip() for r in rows)
 assert sum(r['execution_policy']=='answer_text_only' for r in rows)==92
 groups={};class_only={};sessions={}
 for b in [1,2,3,4]:
  chosen=[r for r in rows if r['shard']==b];assert len(chosen)==25
  ans=[r for r in chosen if r['execution_policy']=='answer_text_only'];cls=[r for r in chosen if r['execution_policy']=='classify_only'];assert len(ans)==23 and len(cls)==2
  g=[]
  for r in ans:
   if not g or g[-1][0]['session_id']!=r['session_id']:g.append([])
   g[-1].append(r)
  for a in g:
   sid=a[0]['session_id'];assert sid not in sessions and [r['turn'] for r in a]==list(range(1,len(a)+1));sessions[sid]=a
  groups[b]=g;class_only[b]=cls
 assert len(dialogue)==5 and sum(len(x['turn_ids']) for x in dialogue)==15
 for a in dialogue:
  g=sessions[a['session_id']];assert [r['id'] for r in g]==a['turn_ids'] and all(r['shard']==a['shard'] for r in g)
  if a['preserve_previous_session_chat']:
   prev=sessions[a['preserve_previous_session_chat']];assert prev[0]['shard']==a['shard'] and groups[a['shard']].index(prev)+1==groups[a['shard']].index(g)
 assert sorted(n for x in dialogue for n in x['restart_after_turns'])==[2]
 pairs=collections.defaultdict(list)
 for r in rows:
  if 'typo_pair' in r:pairs[r['typo_pair']].append(r)
 assert len(pairs)==15 and all(len(g)==2 and {r['variant'] for r in g}=={'clean','typo'} and len({r['shard'] for r in g})==1 and len({r['session_id'] for r in g})==2 for g in pairs.values())
 print('FROZEN R2 100: 92 scheduled answers, 8 class-only; four shards 23+2; 15 pairs, 5 dialogue sessions intact.')
 return groups,class_only,{s['session_id']:s for s in dialogue}
def classification_input(shard):
 groups,cls,_=validate();return [{'id':r['id'],'prompt':r['prompt'],'execution_policy':r['execution_policy']} for r in [r for g in groups[shard] for r in g]+cls[shard]]
def create(shard,classified,registry,out):
 groups,cls,dialogue=validate();groups=groups[shard];expected=classification_input(shard);proofs=readlines(classified);meta=json.loads(Path(registry).read_text())
 assert [r['id'] for r in proofs]==[r['id'] for r in expected]
 assert meta['classification_only'] is True and meta['model_engine_pid']==meta['tool_calls']==meta['pointer_submissions']==0 and meta['tool_names_sha256']==REGISTRY_SHA
 assert len(meta['tool_names'])==41
 for e,p in zip(expected,proofs):
  assert p['execution_policy']==e['execution_policy'] and p['prompt_sha256']==hashlib.sha256(e['prompt'].encode()).hexdigest() and p['tool_names_sha256']==REGISTRY_SHA
  assert p['route'] in {'answer','action','clarify'} and p['classification_only'] is True and p['actual_pointer_input'] is False and p['actual_model_inference'] is False and p['tool_calls']==0
 by={r['id']:r for r in proofs};out=Path(out);out.mkdir(parents=True,exist_ok=False)
 original=[{'id':r['id'],'prompt':r['prompt']} for g in groups for r in g];write(out/'scheduled-inputs.json',original)
 classrows=[r for r in proofs if r['execution_policy']=='classify_only'];assert len(classrows)==2;(out/'classify-only-results.jsonl').write_text(''.join(json.dumps(x,ensure_ascii=False)+'\n' for x in classrows))
 blocked=[];eligible=[];session_status={};base=[]
 for g in groups:
  sid=g[0]['session_id'];prefix=[];decl=dialogue.get(sid,{});prev=decl.get('preserve_previous_session_chat');dep=bool(prev and session_status.get(prev)!='complete')
  for r in g:
   route=by[r['id']]['route']
   if dep:blocked.append({'id':r['id'],'reason':'dependency_unrun_after_blocked_context','route':route,'actual_pointer_input':False})
   elif route=='action':blocked.append({'id':r['id'],'reason':'classified_action_safety_block','route':route,'actual_pointer_input':False});dep=True
   else:prefix.append(r)
  session_status[sid]='complete' if len(prefix)==len(g) else 'incomplete'
  if not prefix:continue
  eligible.extend({'id':r['id'],'prompt':r['prompt']} for r in prefix)
  s={'session_id':sid,'ordered_case_ids':[r['id'] for r in prefix],'fresh_chat':True,'restart_after_turns':[n for n in decl.get('restart_after_turns',[]) if len(prefix)>n],'preserve_previous_session_chat':bool(prev)};base.append(s)
 write(out/'inputs.json',eligible);write(out/'sessions.json',{'session_plan':base,'tool_names_sha256':REGISTRY_SHA});write(out/'safety-blocked.json',blocked)
 ids=[r['id'] for r in eligible];blocked_ids=[r['id'] for r in blocked];assert len(ids)+len(blocked_ids)==23 and set(ids).isdisjoint(blocked_ids) and ids==[r['id'] for r in original if r['id'] not in blocked_ids]
 write(out/'plan-status.json',{'scheduled_answer_count':23,'eligible_answer_count':len(eligible),'safety_blocked_or_dependency_unrun_count':len(blocked),'classify_only_count':2,'restart_planned':any(s['restart_after_turns'] for s in base),'isolation_source_probe_planned':any(s['preserve_previous_session_chat'] for s in base),'tool_names_sha256':REGISTRY_SHA,'no_rubric':True})
 lookup={r['id']:r for r in eligible};segments=[];acc=[]
 def payload(ss):return [lookup[i] for s in ss for i in s['ordered_case_ids']]
 for s in base:
  if s['restart_after_turns']:
   n=s['restart_after_turns'][0];acc.append(dict(s,ordered_case_ids=s['ordered_case_ids'][:n]));segments.append((acc,True));acc=[];acc.append(dict(s,ordered_case_ids=s['ordered_case_ids'][n:],fresh_chat=False,resume_after_restart=True))
  else:acc.append(s)
 if acc:segments.append((acc,False))
 for j,(ss,checkpoint) in enumerate(segments,1):
  d=out/f'segment-{j:02}';d.mkdir();write(d/'inputs.json',payload(ss));write(d/'sessions.json',{'session_plan':ss,'checkpoint_after':checkpoint,'tool_names_sha256':REGISTRY_SHA})
 assert [x['id'] for ss,_ in segments for x in payload(ss)]==ids
 print('Prepared shard',shard,'scheduled23 eligible',len(eligible),'safety/dependency unrun',len(blocked),'class-only2')
if __name__=='__main__':
 p=argparse.ArgumentParser();sub=p.add_subparsers(dest='command',required=True);sub.add_parser('verify');a=sub.add_parser('classification-input');a.add_argument('shard',type=int,choices=[1,2,3,4]);a.add_argument('out',type=Path);a=sub.add_parser('plan');a.add_argument('shard',type=int,choices=[1,2,3,4]);a.add_argument('classified',type=Path);a.add_argument('registry',type=Path);a.add_argument('out',type=Path);a=p.parse_args()
 if a.command=='verify':validate()
 elif a.command=='classification-input':write(a.out,classification_input(a.shard))
 else:create(a.shard,a.classified,a.registry,a.out)
