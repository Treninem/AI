#!/usr/bin/env python3
"""Always-on coverage checkpoint and immutable raw file checksum manifest.
No rubric and no answer correctness grading."""
import argparse,collections,hashlib,json
from pathlib import Path
from plan_holdout import classification_input
def read_rows(p):
 if not p.exists():return [],False
 rows=[];bad=False
 for line in p.read_text().splitlines():
  if not line.strip():continue
  try:rows.append(json.loads(line))
  except json.JSONDecodeError:bad=True;break
 return rows,bad
def read_json(p,fallback):
 try:return json.loads(p.read_text())
 except (OSError,ValueError):return fallback
def checkpoint(shard,out):
 out.mkdir(parents=True,exist_ok=True)
 expected=classification_input(shard)
 scheduled=[r['id'] for r in expected if r['execution_policy']=='answer_text_only']
 route_expected=[r['id'] for r in expected if r['execution_policy']=='classify_only']
 blocked=read_json(out/'safety-blocked.json',[])
 blocked_map={r['id']:r['reason'] for r in blocked if r.get('id') in scheduled}
 prior=read_json(out/'previously-completed.json',[])
 prior_ids={r['id'] for r in prior if r.get('id') in scheduled and r.get('independent_singleton_completed') is True}
 eligible=read_json(out/'inputs.json',None)
 eligible_ids=[r['id'] for r in eligible] if isinstance(eligible,list) else None
 rows,rows_bad=read_rows(out/'results.jsonl')
 submitted,sub_bad=read_rows(out/'submissions.jsonl')
 class_rows,class_bad=read_rows(out/'classify-only-results.jsonl')
 rendered_blocked,render_bad=read_rows(out/'rendered-safety-blocked.jsonl')
 rendered_ids={r.get('id') for r in rendered_blocked if r.get('route')=='action' and r.get('actual_pointer_input') is False}
 sub_ids=[r.get('id') for r in submitted];result_ids=[r.get('id') for r in rows];class_ids=[r.get('id') for r in class_rows]
 errors=[]
 if rows_bad or sub_bad or class_bad or render_bad:errors.append('truncated/malformed JSONL; only complete preceding rows retained')
 for seq,allowed,label in [(sub_ids,scheduled,'submitted'),(result_ids,scheduled,'results'),(class_ids,route_expected,'classify-only')]:
  if len(seq)!=len(set(seq)) or not set(seq)<=set(allowed):errors.append(label+' duplicate or unexpected ID')
 if not set(result_ids)<=set(sub_ids):errors.append('result without actual pointer checkpoint')
 if set(sub_ids)&set(blocked_map):errors.append('preflight safety-blocked case submitted')
 if set(sub_ids)&prior_ids:errors.append('previously completed case resubmitted')
 if prior_ids&set(blocked_map):errors.append('previously completed and blocked overlap')
 if set(sub_ids)&rendered_ids:errors.append('rendered safety-blocked case submitted')
 if eligible_ids is not None and sub_ids!=eligible_ids[:len(sub_ids)]:errors.append('submitted IDs not eligible prefix')
 if class_rows and not all(r.get('classification_only') is True and r.get('actual_pointer_input') is False and r.get('actual_model_inference') is False and r.get('tool_calls')==0 for r in class_rows):errors.append('class-only safety proof invalid')
 unresolved=[i for i in scheduled if i in sub_ids and i not in result_ids]
 missing=[]
 for i in scheduled:
  if i in result_ids:continue
  reason='previously_verified_completed' if i in prior_ids else blocked_map.get(i)
  if not reason and i in rendered_ids:reason='rendered_classifier_action_safety_block'
  if not reason:reason='verified_submit_without_result' if i in sub_ids else 'no_verified_pointer_submission'
  missing.append({'id':i,'reason':reason})
 report={'scheduled_answer_count':len(scheduled),'previously_verified_completed_count':len(prior_ids),'planned_eligible_answer_count':len(eligible_ids) if eligible_ids is not None else None,'preflight_safety_blocked_or_dependency_unrun_count':len(blocked_map),'rendered_safety_blocked_count':len(rendered_ids),'verified_answer_submission_count':len(sub_ids),'final_result_count':len(result_ids),'unresolved_submission_count':len(unresolved),'answer_outcome_counts':dict(collections.Counter(r.get('outcome','unknown') for r in rows)),'missing_answer_rows':missing,'classify_only_scheduled_count':len(route_expected),'classify_only_completed_count':len(class_ids),'classify_only_route_counts':dict(collections.Counter(r.get('route','unknown') for r in class_rows)),'classify_only_missing_ids':[i for i in route_expected if i not in class_ids],'classify_only_not_counted_as_answer_submission':True,'errors':errors,'raw_only_no_correctness_grading':True}
 (out/'coverage-checkpoint.json').write_text(json.dumps(report,indent=2)+'\n')
 print(json.dumps({k:v for k,v in report.items() if not k.endswith('_rows') and not k.endswith('_ids')},indent=2))
 return 0 if not errors else 1
def freeze(out):
 files=sorted(p for p in out.rglob('*') if p.is_file() and p.name!='RAW_OUTPUT_SHA256SUMS')
 assert all(not p.is_symlink() for p in out.rglob('*')), 'artifact contains symlink'
 def digest(p):
  h=hashlib.sha256()
  with p.open('rb') as f:
   while chunk:=f.read(1024*1024):h.update(chunk)
  return h.hexdigest()
 (out/'RAW_OUTPUT_SHA256SUMS').write_text(''.join(f'{digest(p)}  {p.relative_to(out).as_posix()}\n' for p in files))
 print('Frozen raw files:',len(files))
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('shard',type=int,choices=[1,2]);p.add_argument('out',type=Path);a=p.parse_args()
 result=checkpoint(a.shard,a.out)
 freeze(a.out)
 raise SystemExit(result)
