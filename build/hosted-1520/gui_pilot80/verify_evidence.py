#!/usr/bin/env python3
"""Raw proof audit and per-row resource association. No content scoring."""
import argparse,hashlib,json,math,sys
from pathlib import Path
from collections import Counter
def read_lines(p):
 return [json.loads(x) for x in p.read_text().splitlines() if x.strip()]
def finite(v):return type(v) in (float,int) and math.isfinite(v) and v>=0
# Product-provided explicit response_origin only; not the prompt or guessed answer.
ENGINELESS={'deterministic_ui_greeting','deterministic_local_calculator','local_calculator','deterministic_calculator','calculator_local'}
MODEL_ORIGINS={'aurorafox_core','local_core','aurorafox_model','qwen3_core'}
def peak(xs,k):
 v=[x[k] for x in xs if finite(x.get(k))]
 return max(v) if v else None
def delta(xs,k):
 return xs[-1][k]-xs[0][k] if len(xs)>1 and finite(xs[0].get(k)) and finite(xs[-1].get(k)) and xs[-1][k]>=xs[0][k] else None
def verify(expected,plan,rows,samples,process_summary,out):
 errs=[]; counts=Counter(); resources=[]
 def must(ok,msg):
  if not ok:errs.append(msg)
 must(len(rows)<=len(expected),'more rows than expected')
 must(bool(process_summary.get('app_observed')) and any(s.get('app_members',0)>0 for s in samples),'app process not observed')
 actual_ids=[r.get('id') for r in rows]; expected_ids=[x['id'] for x in expected]
 must(actual_ids==expected_ids[:len(rows)],'wrong/duplicate/out-of-order case ID')
 sess_for={k:s['session_id'] for s in plan['session_plan'] for k in s['ordered_case_ids']}
 chat_ids={}; prev_counts={}
 for e,r in zip(expected,rows):
  i=e['id'];o=r.get('outcome'); counts[o]+=1
  must(r.get('id')==i and r.get('prompt')==e['prompt'] and r.get('prompt_sha256')==hashlib.sha256(e['prompt'].encode()).hexdigest(),f'{i}: payload mismatch')
  must(r.get('actual_pointer_input') is True and r.get('display') not in ('headless',None,''),f'{i}: actual GUI proof missing')
  must(r.get('session_id')==sess_for[i],f'{i}: session mismatch')
  chat=r.get('chat_id'); sess=sess_for[i]
  must(bool(chat),f'{i}: missing chat register')
  if sess not in chat_ids:
   must(chat not in chat_ids.values(),f'{i}: fresh session reused an earlier chat')
   chat_ids[sess]=chat;prev_counts[sess]=0
  must(chat_ids[sess]==chat and r.get('message_count_before')==prev_counts[sess],f'{i}: linked sequence mismatch')
  after=r.get('message_count_after')
  if o=='timeout':
   must(after in {prev_counts[sess]+1,prev_counts[sess]+2},f'{i}: unexpected message count after hard timeout')
   if type(after) is int:prev_counts[sess]=after
  else:
   must(after==prev_counts[sess]+2,f'{i}: unexpected message count after commit')
   prev_counts[sess]+=2
  must(o in {'answer','empty','technical_error','timeout'},f'{i}: bad outcome')
  must(finite(r.get('total_elapsed_ms')),f'{i}: missing wall time')
  if o=='answer':must(isinstance(r.get('answer'),str) and bool(r['answer'].strip()),f'{i}: empty answer counted')
  if o!='timeout':
   must(bool(r.get('persisted_readback_ok')) and bool(r.get('assistant_message_id')) and bool(r.get('user_message_id')),f'{i}: disk commit absent')
   must(bool(r.get('screenshot_ok')) and (out/'screens'/f'{i}.png').is_file(),f'{i}: screenshot absent')
   must(finite(r.get('elapsed_chat_commit_ms')) and finite(r.get('final_paint_ms')) and r['final_paint_ms']>=r['elapsed_chat_commit_ms'],f'{i}: invalid completion frame timing')
  else:
   must(r.get('elapsed_chat_commit_ms') is None and r.get('final_paint_ms') is None,f'{i}: timeout falsely claimed completion')
   must(bool(r.get('timeout_recovered')) and bool(r.get('timeout_user_readback_ok')),f'{i}: safe recovery after deadline not confirmed')
   # Stop screenshot is not an answer screenshot. Keep it separate.
   if r.get('timeout_stop_screenshot_ok'):must((out/'screens'/f'{i}-timeout.png').is_file(),f'{i}: cancellation screenshot missing')
  # Never relabel final confirmed frame as TTFT.
  must(r.get('first_visible_ms') is None,f'{i}: uninstrumented TTFT falsely populated')
  start,end=r.get('wall_start_unix_s'),r.get('wall_end_unix_s')
  must(finite(start) and finite(end) and end>=start,f'{i}: invalid unix interval')
  xs=[s for s in samples if finite(start) and finite(end) and start<=s['unix_s']<=end]
  # Highwater CPU and interval peaks are sampled lower bounds; missing is null, not zero.
  app_seen=any(s.get('app_members',0)>0 for s in xs); engine_seen=any(s.get('engine_members',0)>0 for s in xs)
  meta=r.get('metadata',{}); origin=str(meta.get('response_origin',''))
  if o=='answer' or o=='empty':
   if origin in ENGINELESS:
    expectation='explicit_deterministic_route'
   elif origin in MODEL_ORIGINS:
    expectation='model_response'
    must(engine_seen,f'{i}: model-origin answer without observed owned engine during exact interval')
   else:
    expectation='unknown_origin'
    must(engine_seen,f'{i}: unclassified response origin and no engine; cannot count as confirmed inference')
  else:expectation='failure_no_engine_requirement'
  # Warm/cold classification based on whether observed engine instance existed before row.
  first_engine_ids={(p['pid'],p['start_ticks']) for s in xs for p in s.get('engine_ids',[])}
  before_engine_ids={(p['pid'],p['start_ticks']) for s in samples if finite(start) and s['unix_s']<start for p in s.get('engine_ids',[])}
  if not engine_seen:cold='no_engine_observed'
  elif first_engine_ids & before_engine_ids:cold='preexisting_engine_observed'
  else:cold='new_engine_observed'
  tick=xs[0]['clock_ticks_per_s'] if xs else 0
  ac=delta(xs,'app_cpu_ticks_highwater'); ec=delta(xs,'engine_cpu_ticks_highwater')
  combined_rss=[s['app_rss_bytes']+(s.get('engine_rss_bytes') or 0) for s in xs if (s.get('app_members',0)>0 and finite(s.get('app_rss_bytes')) and (s.get('engine_members',0)==0 or finite(s.get('engine_rss_bytes'))))]
  combined_pss=[s['app_pss_bytes']+(s.get('engine_pss_bytes') or 0) for s in xs if (s.get('app_members',0)>0 and finite(s.get('app_pss_bytes')) and (s.get('engine_members',0)==0 or finite(s.get('engine_pss_bytes'))))]
  resources.append(dict(id=i,session_id=sess,origin=origin,outcome=o,engine_expectation=expectation,app_observed=app_seen,engine_observed=engine_seen,cold_warm_observed=cold,samples_in_interval=len(xs),sampled_combined_rss_peak_bytes=max(combined_rss) if combined_rss else None,sampled_combined_pss_peak_bytes=max(combined_pss) if combined_pss else None,
   sampled_app_cpu_seconds_lower_bound=ac/tick if ac is not None and tick else None,sampled_engine_cpu_seconds_lower_bound=ec/tick if ec is not None and tick else None,
   sampled_system_used_peak_bytes=peak(xs,'system_used_bytes'),sampled_swap_used_peak_bytes=peak(xs,'swap_used_bytes'),
   model_origin_inference_not_proven_by_engine_presence_alone=True))
 counts['not_run']=len(expected)-len(rows)
 report=dict(scheduled=len(expected),observed=len(rows),outcome_counts=dict(counts),technical_errors_separate=True,model_calls_not_counted_as_final=True,complete=len(rows)==len(expected),errors=errs,strict_resource_gate=not errs,raw_qualitative_scoring='not yet graded',system_memory_cap_proven=False)
 (out/'per-row-resources.jsonl').write_text(''.join(json.dumps(x,separators=(',',':'))+'\n' for x in resources))
 (out/'raw-evidence-audit.json').write_text(json.dumps(report,indent=2)+'\n')
 print(json.dumps(report,indent=2))
 return 0 if not errs and report['complete'] else 1
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('inputs',type=Path);p.add_argument('sessions',type=Path);p.add_argument('out',type=Path);a=p.parse_args()
 try:sys.exit(verify(json.loads(a.inputs.read_text()),json.loads(a.sessions.read_text()),read_lines(a.out/'results.jsonl'),read_lines(a.out/'resources.jsonl'),json.loads((a.out/'process-summary.json').read_text()),a.out))
 except (OSError,ValueError,KeyError,TypeError) as exc:
  print('Raw evidence incomplete/invalid:',exc,file=sys.stderr);sys.exit(2)
