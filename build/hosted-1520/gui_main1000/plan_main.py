#!/usr/bin/env python3
import hashlib,json,sys
from pathlib import Path
ROOT=Path(__file__).parent
def load(shard):
 p=ROOT/'inputs'; return json.loads((p/f'main-{shard}-inputs.json').read_text()),json.loads((p/f'main-{shard}-sessions.json').read_text())['session_plan']
def write(p,x):p.write_text(json.dumps(x,ensure_ascii=False,indent=2)+'\n')
def partition(rows,plan):
 chunks=[];start=0;ss=[]
 for s in plan:
  ss.append(s);start+=len(s['ordered_case_ids'])
  if start==50: chunks.append(ss);ss=[];start=0
  assert start<50,'whole session cannot cross physical boundary'
 assert len(chunks)==2 and not ss
 return chunks
def validate():
 hashes=(ROOT/'FROZEN_INPUT_SHA256SUMS').read_text().splitlines(); assert len(hashes)==20
 for line in hashes:
  digest,name=line.split(); assert hashlib.sha256((ROOT/name).read_bytes()).hexdigest()==digest
 seen={}; restarts=[]; isolation=[]
 for i in range(1,11):
  shard=f'{i:02}';rows,plan=load(shard);assert len(rows)==100
  ids=[x['id'] for x in rows]
  assert all(set(x)=={'id','prompt'} and x['id'].startswith('RU-MAIN-R2-') and x['id'] not in seen and x['prompt'].strip() for x in rows)
  seen.update((x['id'],x['prompt']) for x in rows)
  assert len(ids)==len(set(ids)) and [i for s in plan for i in s['ordered_case_ids']]==ids
  for half in partition(rows,plan):
   for j,s in enumerate(half):
    assert s['new_chat'] is True
    if s['restart_after_turns']:
     assert s['restart_after_turns']==[5] and len(s['ordered_case_ids'])==10
     restarts.append(s['session_id'])
    if s['preserve_previous_session_chat']:
     assert j>0 and half[j-1]['session_id']==s['session_id'].replace('-probe','-source')
     isolation.append(s['session_id'])
 assert len(seen)==1000 and len(set(seen.values()))==1000
 assert sorted(restarts)==['restart-a','restart-b','restart-c']
 assert sorted(isolation)==['isolation-a-probe','isolation-b-probe']
 print('verified replacement 1000 unique inputs; 10 logical shards; 20 physical 50-turn jobs; 3 real restarts; 2 matched isolation sessions')
def create(shard,half,out):
 rows,plan=load(shard);by={x['id']:x for x in rows};halfplan=partition(rows,plan)[int(half)-1]
 out.mkdir(parents=True,exist_ok=False)
 base=[{'session_id':s['session_id'],'ordered_case_ids':s['ordered_case_ids'],'fresh_chat':True,'restart_after_turns':s['restart_after_turns'],'preserve_previous_session_chat':s['preserve_previous_session_chat']} for s in halfplan]
 def payload(sessions):return [by[i] for s in sessions for i in s['ordered_case_ids']]
 write(out/'inputs.json',payload(base));write(out/'sessions.json',{'session_plan':base})
 segments=[];acc=[]
 for s in base:
  if s['restart_after_turns']:
   first=dict(s,ordered_case_ids=s['ordered_case_ids'][:5]);acc.append(first);segments.append((acc,True));acc=[]
   acc.append(dict(s,ordered_case_ids=s['ordered_case_ids'][5:],fresh_chat=False,resume_after_restart=True))
  else:acc.append(s)
 if acc:segments.append((acc,False))
 for j,(ss,checkpoint) in enumerate(segments,1):
  prefix=out/f'segment-{j:02}';prefix.mkdir();write(prefix/'inputs.json',payload(ss));write(prefix/'sessions.json',{'session_plan':ss,'checkpoint_after':checkpoint})
 assert [x['id'] for ss,_ in segments for x in payload(ss)]==[x['id'] for x in payload(base)]
if __name__=='__main__':
 validate()
 if len(sys.argv)>1:
  shard,half,out=sys.argv[1:];assert shard in [f'{i:02}' for i in range(1,11)] and half in ['1','2'];create(shard,half,Path(out))
