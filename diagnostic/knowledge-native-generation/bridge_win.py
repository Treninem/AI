"""Independent test-only projection -> immutable selected source generation.
Uses previous P-generation durable primitives, not product storage or authority.
"""
from win_protocol import *
import base64,binascii,math
A='user://knowledge-staging-fixture/records.jsonl'
B='user://knowledge-staging-fixture/other.txt'
SLOTS={A:'A',B:'B'}; SHARD_CAP=128*1024; ART_CAP=512*1024
def i_equal(v,n):return type(v) in (int,float) and math.isfinite(v) and v==n
def initialize_lane(root):
 pins=attach(root,create=True)
 with lease(root,True):
  make_directory(root/'generations')
  boundary=replace_json(root/'authority.json',{'schema':'fixture-grants-v1','epoch':1,'grants':{}})
 return pins,boundary
def lane_auth(root,trace):
 a=decode(read(root/'authority.json',AUTH_CAP,trace))
 need(isinstance(a,dict) and a.get('schema')=='fixture-grants-v1' and exact_int(a.get('epoch'),1,2147483647) and isinstance(a.get('grants'),dict) and set(a['grants'])<=set(SLOTS),'authority_invalid')
 for source,g in a['grants'].items():
  need(isinstance(g,dict) and set(g)=={'write_token','read_token','artifact_sha256','source_sha256','revision','read','history'} and isinstance(g['write_token'],str) and isinstance(g['read_token'],str) and digest(g['artifact_sha256']) and digest(g['source_sha256']) and exact_int(g['revision'],1,2) and type(g['read']) is bool and type(g['history']) is bool,'authority_invalid')
 return a
def issue(root,pins,history=False):
 # Explicit fixture test coordinator, NOT a production durable owner grant.
 with lease(root,True):
  a=lane_auth(root,[]);a['epoch']+=1
  for pin in pins:
   source=pin['source'];need(source in SLOTS,'source_scope')
   a['grants'][source]={'write_token':'fixture-write-'+SLOTS[source]+'-'+str(a['epoch']),'read_token':'fixture-read-'+SLOTS[source],'artifact_sha256':pin['artifact_sha256'],'source_sha256':pin['source_sha256'],'revision':pin['revision'],'read':True,'history':history}
  replace_json(root/'authority.json',a)
  return a
def revoke(root,source,regrant=False):
 with lease(root,True):
  a=lane_auth(root,[]);a['epoch']+=1
  a['grants'][source]['read']=regrant
  replace_json(root/'authority.json',a)
def slot_path(root,p,source,kind):
 return generation(root,p)/(SLOTS[source]+'-'+kind+'.jsonl')
def lane_manifest(root,p,trace):
 raw=read(generation(root,p)/'manifest.json',MAN_CAP,trace)
 need(sha(raw)==p['manifest_sha256'],'manifest_digest')
 m=decode(raw)
 need(isinstance(m,dict) and m.get('schema')=='actual-godot-projection-fixture-v1' and m.get('seq')==p['seq'] and isinstance(m.get('sources'),dict) and set(m['sources'])<=set(SLOTS),'manifest_invalid')
 for source,e in m['sources'].items():
  need(isinstance(e,dict) and digest(e.get('artifact_sha256')) and digest(e.get('source_sha256')) and exact_int(e.get('revision'),1,2) and exact_int(e.get('source_bytes'),1,65536) and e.get('source_id')=='src_'+e['source_sha256'][:24],'manifest_binding')
  for kind in ['normalized','structured']:
   a=e.get(kind)
   need(isinstance(a,dict) and digest(a.get('sha256')) and exact_int(a.get('bytes'),0,SHARD_CAP) and exact_int(a.get('rows'),0,256) and ((a['bytes']==0)==(a['rows']==0)),'manifest_entry')
  need(e['normalized']['rows']>0,'empty_normalized')
 return m
def decode_rows(blob,source,entry,kind):
 need(len(blob)==entry[kind]['bytes'] and sha(blob)==entry[kind]['sha256'],'shard_digest')
 if not blob:return []
 need(blob.endswith(b'\n'),'wire_termination')
 lines=blob.splitlines()
 need(len(lines)==entry[kind]['rows'] and len(lines)<=256,'row_count')
 rows=[];ids=set()
 for line in lines:
  need(0<len(line)<=16384,'row_bound')
  r=decode(line)
  need(isinstance(r,dict) and r.get('source')==source and isinstance(r.get('id'),str) and r['id'] not in ids and isinstance(r.get('kind'),str),'row_binding')
  meta=r.get('metadata')
  need(isinstance(meta,dict) and meta.get('source_fingerprint')==entry['source_sha256'] and meta.get('source_id')==entry['source_id'] and i_equal(meta.get('source_revision'),entry['revision']) and i_equal(meta.get('source_size_bytes'),entry['source_bytes']) and meta.get('original_file')==source,'row_provenance')
  need(isinstance(r.get('text'),str) if kind=='normalized' else ('value' in r and isinstance(r.get('json_path'),str)),'row_kind')
  ids.add(r['id']);rows.append(r)
 return rows
def accept_artifact(raw,grant,source):
 need(isinstance(raw,bytes) and 0<len(raw)<=ART_CAP,'artifact_bound')
 need(sha(raw)==grant['artifact_sha256'],'artifact_digest')
 j=decode(raw)
 need(isinstance(j,dict) and j.get('source')==source and j.get('independent_input_sha256')==grant['source_sha256'] and j.get('revision')==grant['revision'] and exact_int(j.get('input_bytes'),1,65536),'artifact_binding')
 c=j.get('capture');r=j.get('godot_result')
 need(isinstance(c,dict) and isinstance(r,dict) and r.get('ok') is False and r.get('status')=='projected_diagnostic_only' and r.get('durable') is False and r.get('owner_authorized') is False and c.get('source')==source and c.get('source_bytes_sha256')==grant['source_sha256'] and c.get('payload_sha256')==grant['source_sha256'] and isinstance(c.get('text'),str) and sha(c['text'].encode())==grant['source_sha256'] and c.get('source_bytes_length')==j['input_bytes'],'capture_binding')
 q=c.get('projection')
 need(isinstance(q,dict) and q.get('ok') is True and q.get('durable') is False and q.get('source_revision_proposed')==grant['revision'],'projection_binding')
 e={'artifact_sha256':grant['artifact_sha256'],'source_sha256':grant['source_sha256'],'source_id':'src_'+grant['source_sha256'][:24],'source_bytes':j['input_bytes'],'revision':grant['revision']}
 blobs={}
 for kind in ['normalized','structured']:
  try:b=base64.b64decode(q[kind+'_wire_b64'],validate=True)
  except (KeyError,ValueError,binascii.Error):raise Refuse('wire_invalid')
  need(len(b)<=SHARD_CAP and isinstance(q.get(kind),list) and len(q[kind])<=256,'shard_bound')
  e[kind]={'sha256':sha(b),'bytes':len(b),'rows':len(q[kind])}
  need(decode_rows(b,source,e,kind)==q[kind],'wire_projection_mismatch')
  blobs[kind]=b
 need(e['normalized']['rows']>0,'empty_normalized')
 return e,blobs
def publish_lane(root,expected,epoch,proposals,checkpoint=lambda phase:None):
 trace=[]
 try:
  with lease(root,True):
   a=lane_auth(root,trace);need(a['epoch']==epoch,'authorization_changed')
   current=pointer(root,trace,allow_initial=expected is None)
   need(current==expected,'cas_conflict')
   if current is None:need(not any((root/'generations').iterdir()),'bootstrap_not_clean')
   else:old=lane_manifest(root,current,trace)
   need(isinstance(proposals,dict) and proposals and set(proposals)<=set(SLOTS),'source_scope')
   entries={} if current is None else old['sources'].copy();new_blobs={}
   for source,(raw,token) in proposals.items():
    grant=a['grants'].get(source,{})
    need(grant and token==grant['write_token'],'write_grant_denied')
    prior=entries.get(source,{}).get('revision',0)
    need(grant['revision']==prior+1,'source_revision_conflict')
    e,blobs=accept_artifact(raw,grant,source);entries[source]=e;new_blobs[source]=blobs
   # Only tiny fixture. Unchanged source bytes are preserved exactly, not
   # reprojected. Real system needs immutable chunk reuse instead of full copy.
   seq=1 if current is None else current['seq']+1
   stage=root/'generations'/('.stage-'+uuid.uuid4().hex);make_directory(stage)
   for source,e in entries.items():
    for kind in ['normalized','structured']:
     if source in new_blobs:blob=new_blobs[source][kind]
     elif e[kind]['bytes']==0:blob=b''
     else:blob=read(slot_path(root,current,source,kind),SHARD_CAP,trace)
     decode_rows(blob,source,e,kind)
     if blob:write_new(stage/(SLOTS[source]+'-'+kind+'.jsonl'),blob)
   m={'schema':'actual-godot-projection-fixture-v1','seq':seq,'parent':current,'sources':entries}
   raw=encode(m);need(len(raw)<=MAN_CAP,'manifest_bound')
   write_new(stage/'manifest.json',raw);stage_boundary=directory_boundary(stage);checkpoint('staged')
   p={'seq':seq,'manifest_sha256':sha(raw)};target=generation(root,p)
   need(not target.exists(),'orphan_collision')
   generation_boundary=move_generation(stage,target);checkpoint('generation_moved_before_pointer')
   tmp=root/('pointer.'+uuid.uuid4().hex+'.tmp');write_new(tmp,encode(p));checkpoint('pointer_temp_durable')
   pointer_evidence=publish_pointer(tmp,root/'pointer.json',encode(p),current is not None);checkpoint('pointer_visible_post_file_flush')
   return {'ok':True,'status':'fixture_published_visibility_only','pointer':p,'trace':trace,'production_owner_authorized':False,'stage_directory':stage_boundary,'generation_directory':generation_boundary,'pointer_evidence':pointer_evidence}
 except (Refuse,OSError) as e:return {'ok':False,'status':str(e),'trace':trace}
def lookup_lane(root,source,token,query,history=False,checkpoint=lambda phase:None,cancel=lambda:False):
 trace=[]
 try:
  need(source in SLOTS and isinstance(query,str) and 0<len(query)<=64 and type(history) is bool,'selection_denied')
  need(not cancel(),'cancelled')
  with lease(root,False):
   auth=lane_auth(root,trace);g=auth['grants'].get(source,{})
   need(g and token==g['read_token'] and g['read'] and (not history or g['history']),'read_grant_denied')
   p=pointer(root,trace);m=lane_manifest(root,p,trace)
   need(source in m['sources'],'source_not_current')
  checkpoint('reader_pinned');need(not cancel(),'cancelled')
  e=m['sources'][source];blob=read(slot_path(root,p,source,'normalized'),SHARD_CAP,trace)
  rows=decode_rows(blob,source,e,'normalized');out=[]
  for r in rows:
   need(not cancel(),'cancelled')
   at=r['text'].lower().find(query.lower())
   if at>=0:
    start=max(0,at-20);out.append({'source':source,'revision':e['revision'],'row_id':r['id'],'excerpt':r['text'][start:start+200],'start':start})
  with lease(root,False):
   a=lane_auth(root,trace);g=a['grants'].get(source,{})
   need(a['epoch']==auth['epoch'] and g and token==g['read_token'] and g['read'] and (not history or g['history']),'authorization_changed')
   current=pointer(root,trace);historical=current!=p
   if historical:
    need(history,'generation_changed')
    need(source in lane_manifest(root,current,trace)['sources'],'source_removed')
   need(not cancel(),'cancelled')
   return {'ok':True,'status':'fixture_historical_pin' if historical else 'fixture_current_at_final_check','pointer':p,'results':out[:3],'total_hits':len(out),'historical':historical,'selected_normalized_verified':True,'whole_generation_verified_at_read':False,'origin_authenticated':False,'production_owner_authorized':False,'trace':trace}
 except (Refuse,OSError) as e:return {'ok':False,'status':str(e),'results':[],'trace':trace}
def list_lane(root,tokens):
 trace=[]
 try:
  need(isinstance(tokens,dict) and tokens and set(tokens)<=set(SLOTS),'listing_denied')
  with lease(root,False):
   a=lane_auth(root,trace)
   for source,token in tokens.items():
    g=a['grants'].get(source,{})
    need(g and token==g['read_token'] and g['read'],'read_grant_denied')
   p=pointer(root,trace);m=lane_manifest(root,p,trace)
   records=[{'source':source,'revision':e['revision'],'normalized_rows':e['normalized']['rows'],'structured_rows':e['structured']['rows']} for source,e in m['sources'].items() if source in tokens]
   return {'ok':True,'status':'fixture_metadata_observed','records':records,'current_content_verified':False,'trace':trace}
 except (Refuse,OSError) as e:return {'ok':False,'status':str(e),'records':[],'trace':trace}
