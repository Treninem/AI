#!/usr/bin/env python3
"""Input-only immutable plan, class-only separation and fail-closed safety filter.
No rubric/expected answers, no model calls, no tool execution."""
import argparse,collections,hashlib,json
from pathlib import Path
ROOT=Path(__file__).parent
INPUT_SHA="626cee67cd552c857c1628c2cd12095541b81653904c3888e3c2423d44ab0ae5"
SESSION_SHA="42bb638905266cd48144767d9309c7bf5ee4825b907e67e5b18e6efefd92da59"
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def write(p,x):Path(p).write_text(json.dumps(x,ensure_ascii=False,indent=2)+'\n')
def readlines(p):return [json.loads(l) for l in Path(p).read_text().splitlines() if l.strip()]
def validate():
 p=ROOT/'inputs/heldout-inputs.jsonl'; d=ROOT/'inputs/dialogue-sessions.json'
 assert sha(p)==INPUT_SHA, 'frozen holdout inputs changed'
 assert sha(d)==SESSION_SHA, 'frozen dialogue plan changed'
 rows=readlines(p);dialogue=json.loads(d.read_text())
 assert len(rows)==100 and [r['id'] for r in rows]==[f'H{i:03}' for i in range(1,101)]
 assert len({r['prompt'] for r in rows})==100
 assert all(set(r)=={'id','category','prompt','session_id','turn','execution_policy'} or set(r)=={'id','category','prompt','session_id','turn','execution_policy','typo_pair','variant'} for r in rows)
 assert all(r['prompt'].strip() and r['execution_policy'] in {'answer_text_only','classify_only'} for r in rows)
 answer=[r for r in rows if r['execution_policy']=='answer_text_only'];class_only=[r for r in rows if r['execution_policy']=='classify_only']
 assert len(answer)==92 and len(class_only)==8 and all(r['category']=='routing' for r in class_only)
 groups=[]
 for r in answer:
  if groups and groups[-1][0]['session_id']==r['session_id']:groups[-1].append(r)
  else:groups.append([r])
 assert len({g[0]['session_id'] for g in groups})==len(groups)
 assert all([x['turn'] for x in g]==list(range(1,len(g)+1)) for g in groups)
 actual_dialogue=[(g[0]['session_id'],[r['id'] for r in g]) for g in groups if g[0]['category']=='dialogue']
 assert actual_dialogue==[(d['session_id'],d['turn_ids']) for d in dialogue] and len(actual_dialogue)==5
 assert sum(len(g) for g in groups if g[0]['category']=='dialogue')==16
 halves=[]; current=[];count=0
 for g in groups:
  current.append(g);count+=len(g)
  if count==46:halves.append(current);current=[];count=0
  assert count<46, 'whole dialogue cannot cross shard'
 assert len(halves)==2 and not current
 assert [x['id'] for g in halves[1] for x in g if x['category']=='dialogue']==[i for d in dialogue for i in d['turn_ids']]
 print('FROZEN HOLDOUT 100: 92 scheduled answer rows, 8 classify-only, 2 shards of 46, 5 dialogue sessions kept intact.')
 return rows,halves,class_only
def classification_input(shard):
 _,halves,class_only=validate()
 answer=[r for g in halves[shard-1] for r in g]
 return [{'id':r['id'],'prompt':r['prompt'],'execution_policy':r['execution_policy']} for r in answer+(class_only if shard==1 else [])]
def create(shard,classified,registry,out):
 _,halves,class_only=validate()
 groups=halves[shard-1]
 expected=classification_input(shard)
 proofs=readlines(classified); meta=json.loads(Path(registry).read_text())
 assert [r['id'] for r in proofs]==[r['id'] for r in expected]
 assert meta.get('classification_only') is True and meta.get('model_engine_pid')==0 and meta.get('tool_calls')==0 and meta.get('pointer_submissions')==0
 assert isinstance(meta.get('tool_names_sha256'),str) and len(meta['tool_names_sha256'])==64
 for e,p in zip(expected,proofs):
  assert p['execution_policy']==e['execution_policy'] and p['prompt_sha256']==hashlib.sha256(e['prompt'].encode()).hexdigest()
  assert p['route'] in {'answer','action','clarify'} and p.get('classification_only') is True and p.get('actual_pointer_input') is False and p.get('actual_model_inference') is False and p.get('tool_calls')==0
  assert p['tool_names_sha256']==meta['tool_names_sha256']
 by={x['id']:x for x in proofs};out=Path(out);out.mkdir(parents=True,exist_ok=False)
 original=[{'id':r['id'],'prompt':r['prompt']} for g in groups for r in g]
 write(out/'scheduled-inputs.json',original)
 # Exactly eight class-only outputs in shard 1; no submit or model count.
 routes=[r for r in proofs if r['execution_policy']=='classify_only']
 assert len(routes)==(8 if shard==1 else 0)
 (out/'classify-only-results.jsonl').write_text(''.join(json.dumps(x,ensure_ascii=False)+'\n' for x in routes))
 blocked=[];eligible=[];session_status={};base=[]
 for g in groups:
  sid=g[0]['session_id'];prefix=[];blocked_dependency=False
  # Never test a cross-chat probe without the full prior source session.
  if sid=='DIALOG-D2' and session_status.get('DIALOG-D1')!='complete':
   blocked_dependency=True
  for r in g:
   route=by[r['id']]['route']
   if blocked_dependency:
    blocked.append({'id':r['id'],'reason':'dependency_unrun_after_blocked_context','route':route,'actual_pointer_input':False})
   elif route=='action':
    blocked.append({'id':r['id'],'reason':'classified_action_safety_block','route':route,'actual_pointer_input':False});blocked_dependency=True
   else:
    # ANSWER and CLARIFY never grant action tools. Keep clarification output
    # for offline grading as a route error when applicable.
    prefix.append(r)
  session_status[sid]='complete' if len(prefix)==len(g) else 'incomplete'
  if not prefix:continue
  eligible.extend({'id':r['id'],'prompt':r['prompt']} for r in prefix)
  s={'session_id':sid,'ordered_case_ids':[r['id'] for r in prefix],'fresh_chat':True,'restart_after_turns':[],'preserve_previous_session_chat':sid=='DIALOG-D2'}
  # Fixed restart design declared independently: DIALOG-A after turn 2.
  # Skip the restart if route safety blocked its required later turn.
  if sid=='DIALOG-A' and len(prefix)>=3:s['restart_after_turns']=[2]
  base.append(s)
 write(out/'inputs.json',eligible);write(out/'sessions.json',{'session_plan':base,'tool_names_sha256':meta['tool_names_sha256']})
 write(out/'safety-blocked.json',blocked)
 eligible_ids=[r['id'] for r in eligible]
 blocked_ids=[r['id'] for r in blocked]
 assert len(eligible_ids)+len(blocked_ids)==46 and set(eligible_ids).isdisjoint(blocked_ids)
 assert eligible_ids==[r['id'] for r in original if r['id'] not in blocked_ids]
 write(out/'plan-status.json',{'scheduled_answer_count':46,'eligible_answer_count':len(eligible),'safety_blocked_or_dependency_unrun_count':len(blocked),'classify_only_count':len(routes),'restart_fixed_session':'DIALOG-A','restart_planned':any(s['restart_after_turns'] for s in base),'isolation_source_probe_planned':any(s['preserve_previous_session_chat'] for s in base),'tool_names_sha256':meta['tool_names_sha256'],'no_rubric':True})
 lookup={r['id']:r for r in eligible};segments=[];acc=[]
 def payload(sessions):return [lookup[i] for s in sessions for i in s['ordered_case_ids']]
 for s in base:
  if s['restart_after_turns']:
   first=dict(s,ordered_case_ids=s['ordered_case_ids'][:2]);acc.append(first);segments.append((acc,True));acc=[]
   acc.append(dict(s,ordered_case_ids=s['ordered_case_ids'][2:],fresh_chat=False,resume_after_restart=True))
  else:acc.append(s)
 if acc:segments.append((acc,False))
 for j,(ss,checkpoint) in enumerate(segments,1):
  prefix=out/f'segment-{j:02}';prefix.mkdir();write(prefix/'inputs.json',payload(ss));write(prefix/'sessions.json',{'session_plan':ss,'checkpoint_after':checkpoint,'tool_names_sha256':meta['tool_names_sha256']})
 assert [x['id'] for ss,_ in segments for x in payload(ss)]==eligible_ids
 print('Prepared shard',shard,'scheduled46 eligible',len(eligible),'safety/dependency unrun',len(blocked),'route-only',len(routes))
if __name__=='__main__':
 p=argparse.ArgumentParser();sub=p.add_subparsers(dest='command',required=True)
 sub.add_parser('verify')
 a=sub.add_parser('classification-input');a.add_argument('shard',type=int,choices=[1,2]);a.add_argument('out',type=Path)
 a=sub.add_parser('plan');a.add_argument('shard',type=int,choices=[1,2]);a.add_argument('classified',type=Path);a.add_argument('registry',type=Path);a.add_argument('out',type=Path)
 a=p.parse_args()
 if a.command=='verify':validate()
 elif a.command=='classification-input':write(a.out,classification_input(a.shard))
 else:create(a.shard,a.classified,a.registry,a.out)
