extends SceneTree
const Importer=preload("res://scripts/local_model_staged_import.gd")
const Profile=preload("res://scripts/local_model_profile.gd")
const N:=1024*1024+8
var cases:=0
var failures:=0
var cancel_calls:=0
var race_bytes:PackedByteArray
var race_id:=""
func _initialize()->void:call_deferred("_run")
func _check(ok:bool,label:String)->void:
	cases+=1
	if not ok:failures+=1;printerr("IMPORT_FAIL ",label)
func _blob(fill:int,header:bool=true,size:int=N)->PackedByteArray:
	var b:=PackedByteArray();b.resize(size);b.fill(fill)
	if header and size>=4:b[0]=71;b[1]=71;b[2]=85;b[3]=70
	return b
func _sha(data:PackedByteArray)->String:
	var h:=HashingContext.new();h.start(HashingContext.HASH_SHA256);h.update(data);return h.finish().hex_encode()
func _write(path:String,bytes:PackedByteArray)->void:
	var f:=FileAccess.open(path,FileAccess.WRITE);assert(f!=null);f.store_buffer(bytes);f.close()
func _file_sha(path:String)->String:return FileAccess.get_sha256(path)
func _profile(id:String,data:PackedByteArray)->Dictionary:
	return {"id":id,"path":"user://models/verified/"+id+".gguf","sha256":_sha(data),"bytes":data.size(),"qualified":true,"engine_contract":Profile.ENGINE_CONTRACT,"template":"gguf_jinja","context_tokens":4096,"reasoning_policy":"direct_none","tokenizer_add_bos":false,"capabilities":["chat","structured_json","exact_tokenizer"],"minimum_total_ram_bytes":4294967296}
func _inbox(id:String)->String:return Importer.INBOX+"/"+id+".gguf"
func _final(id:String)->String:return Importer.VERIFIED+"/"+id+".gguf"
func _with(base:Dictionary,patch:Dictionary)->Dictionary:
	var r:=base.duplicate(true);r.merge(patch,true);return r
func _cancel_mid()->bool:
	cancel_calls+=1;return cancel_calls>=3
func _race_before_link()->bool:
	cancel_calls+=1
	# Initial + 5 chunks + post-copy + pre-link = 8. Simulate another
	# publisher creating final destination after the existing-entry check.
	if cancel_calls==8:_write(_final(race_id),race_bytes)
	return false
func _run()->void:
	if OS.get_environment("TRENVOQ_ISOLATED_RUNTIME_TEST")!="1" or OS.get_environment("TRENVOQ_IMPORT_FIXTURE")!="synthetic-only":quit(2);return
	if OS.get_name()!="Linux":quit(2);return
	# Test requires fresh isolated profile: never touch pre-existing models.
	var root:=DirAccess.open("user://")
	if root==null or root.dir_exists("models") or root.file_exists("models") or root.is_link("models"):quit(2);return
	assert(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Importer.INBOX))==OK)
	assert(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Importer.VERIFIED))==OK)
	assert(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(Importer.STAGING))==OK)
	var default_path:="user://models/aurorafox-main.gguf";var default_bytes:="SYNTHETIC_OLD_DEFAULT_DO_NOT_TOUCH".to_utf8_buffer();_write(default_path,default_bytes)
	var default_sha:=_file_sha(default_path)
	var data_a:=_blob(31);var data_b:=_blob(47);var data_c:=_blob(63);var a:=_profile("fixture_a",data_a);var b:=_profile("fixture_b",data_b)
	_check(Profile.descriptor_valid(a),"fixture approved descriptor shape")
	_check(Importer.platform_supported("Linux") and not Importer.platform_supported("Windows") and not Importer.platform_supported("Android"),"Windows and unsupported platforms fail closed")
	_check(not Importer.import_reviewed(Profile.DEFAULT_ID,[Profile.default_profile(default_path)]).ok and _file_sha(default_path)==default_sha,"default ID never imported or overwritten")
	_check(not Importer.import_reviewed("../escape",[a]).ok,"generic path ID rejected")
	_check(not Importer.import_reviewed("fixture_a",[]).ok,"empty reviewed catalogue denies")
	_check(not Importer.import_reviewed("fixture_a",[_with(a,{"qualified":false})]).ok,"unqualified rejected")
	_check(not Importer.import_reviewed("fixture_a",[_with(a,{"path":"user://models/aurorafox-main.gguf"})]).ok,"descriptor path mismatch denied")
	_check(not Importer.import_reviewed("fixture_a",[a,a]).ok,"duplicate catalogue ID rejected")
	_check(not Importer.import_reviewed("fixture_a",[a]).ok,"missing fixed inbox rejects")
	_write(_inbox("fixture_a"),data_a);var d:=Importer.import_reviewed("fixture_a",[a,b])
	_check(d.ok and d.published and not d.selected and _file_sha(_final("fixture_a"))==a.sha256 and _file_sha(_inbox("fixture_a"))==a.sha256,"new staged atomic publish exact, inbox retained, no selection")
	_check(Profile.verify_alternate(a),"registry verifies imported exact final")
	var perms:Array=[];OS.execute("/bin/stat",PackedStringArray(["-c","%a",ProjectSettings.globalize_path(_final("fixture_a"))]),perms,true)
	var mode:=str(perms[0]).strip_edges() if not perms.is_empty() else ""
	_check(mode in ["444","440","400","404","0444","0440","0400"],"final bytes published read-only")
	var old_a:=_file_sha(_final("fixture_a"));_write(_inbox("fixture_a"),data_c);d=Importer.import_reviewed("fixture_a",[a,b]);_check(d.ok and d.already_present and not d.published and _file_sha(_final("fixture_a"))==old_a,"idempotent existing no overwrite despite different inbox")
	var conflict:=_profile("fixture_a",data_c);d=Importer.import_reviewed("fixture_a",[conflict]);_check(not d.ok and d.reason=="existing_id_conflict_no_replace" and _file_sha(_final("fixture_a"))==old_a,"same ID new content conflict retained old")
	_write(_inbox("fixture_b"),data_b);d=Importer.import_reviewed("fixture_b",[a,b]);_check(d.ok and d.published and _file_sha(_final("fixture_a"))==old_a and _file_sha(_final("fixture_b"))==b.sha256,"unique alternate retains previous model")
	var bad_header:=_blob(3,false);var ph:=_profile("bad_header",bad_header);_write(_inbox("bad_header"),bad_header);d=Importer.import_reviewed("bad_header",[ph]);_check(not d.ok and d.reason=="inbox_size_or_header_mismatch" and not FileAccess.file_exists(_final("bad_header")),"wrong GGUF magic despite exact descriptor digest")
	var short_data:=_blob(4,true,N-16);var ps:=_profile("short_size",data_c);_write(_inbox("short_size"),short_data);d=Importer.import_reviewed("short_size",[ps]);_check(not d.ok and d.reason=="inbox_size_or_header_mismatch","wrong size rejected")
	var pc:=_profile("bad_hash",data_c);_write(_inbox("bad_hash"),data_b);d=Importer.import_reviewed("bad_hash",[pc]);_check(not d.ok and d.reason=="inbox_checksum_mismatch" and not FileAccess.file_exists(_final("bad_hash")),"wrong checksum same shape rejected")
	var cancelp:=_profile("cancel_mid",data_c);_write(_inbox("cancel_mid"),data_c);cancel_calls=0;d=Importer.import_reviewed("cancel_mid",[cancelp],Callable(self,"_cancel_mid"));_check(not d.ok and d.reason=="cancelled_before_publish" and not FileAccess.file_exists(_final("cancel_mid")) and _file_sha(_final("fixture_a"))==old_a,"cancel mid-copy old model usable")
	d=Importer.import_reviewed("cancel_mid",[cancelp],func()->bool:return true);_check(not d.ok and d.reason=="cancelled_before_stage","cancel before stage")
	# A crash-like orphaned staging file is ignored, not removed or catalogued.
	var orphan:=Importer.STAGING+"/incoming-orphan-synthetic";assert(DirAccess.make_dir_absolute(ProjectSettings.globalize_path(orphan))==OK);_write(orphan+"/blob.part",data_c);var orphan_sha:=_file_sha(orphan+"/blob.part")
	var interrupted:=_profile("orphan_only",data_c);_check(Importer.verified_alternates([a,b,interrupted]).size()==2 and _file_sha(orphan+"/blob.part")==orphan_sha,"orphan staging invisible, existing usable")
	# Atomic no-replace even if destination is introduced immediately before ln.
	race_id="race_conflict";race_bytes=data_b;cancel_calls=0;var racep:=_profile(race_id,data_c);_write(_inbox(race_id),data_c);d=Importer.import_reviewed(race_id,[racep],Callable(self,"_race_before_link"));_check(cancel_calls==8 and not d.ok and d.reason=="existing_id_conflict_no_replace" and _file_sha(_final(race_id))==_sha(data_b),"atomic competing publish conflict retained exact other bytes")
	race_id="race_same";race_bytes=data_c;cancel_calls=0;var samep:=_profile(race_id,data_c);_write(_inbox(race_id),data_c);d=Importer.import_reviewed(race_id,[samep],Callable(self,"_race_before_link"));_check(cancel_calls==8 and d.ok and d.already_present and not d.published and _file_sha(_final(race_id))==samep.sha256,"atomic same content competitor accepted idempotently")
	# Symlinks in fixed inbox/final paths are never followed or removed.
	var source_link:=_profile("linked_inbox",data_c)
	var linkrc:=OS.execute("/bin/ln",PackedStringArray(["-s","--",ProjectSettings.globalize_path(orphan+"/blob.part"),ProjectSettings.globalize_path(_inbox("linked_inbox"))]),[],true);_check(linkrc==0,"inbox synthetic symlink fixture")
	d=Importer.import_reviewed("linked_inbox",[source_link]);_check(not d.ok and d.reason=="fixed_inbox_missing_or_link" and DirAccess.open(Importer.INBOX).is_link("linked_inbox.gguf"),"inbox link refused retained")
	var linked_final:=_profile("linked_final",data_c);_write(_inbox("linked_final"),data_c);linkrc=OS.execute("/bin/ln",PackedStringArray(["-s","--",ProjectSettings.globalize_path(orphan+"/blob.part"),ProjectSettings.globalize_path(_final("linked_final"))]),[],true);_check(linkrc==0,"final synthetic symlink fixture")
	d=Importer.import_reviewed("linked_final",[linked_final]);_check(not d.ok and d.reason=="existing_id_conflict_no_replace" and DirAccess.open(Importer.VERIFIED).is_link("linked_final.gguf"),"final symlink conflict retained")
	var huge:=_with(_profile("space_check",data_c),{"bytes":1000000000000000});_write(_inbox("space_check"),data_c);d=Importer.import_reviewed("space_check",[huge]);_check(not d.ok and d.reason=="insufficient_staging_space","space budget avoids allocating huge file")
	_write(_final("unknown_manual_file"),data_c)
	var ids:Array=[]
	for row in Importer.verified_alternates([a,b,ph,pc,interrupted,racep,samep,linked_final]):ids.append(row.id)
	ids.sort();_check(ids==["fixture_a","fixture_b","race_same"],"catalogue only reviewed verified exact bytes; unknown/malformed/link/orphan ignored")
	_check(Importer.verified_alternates([a,a,b]).size()==1,"catalogue duplicate ID excluded")
	_check(_file_sha(default_path)==default_sha and _file_sha(_final("fixture_a"))==old_a and _file_sha(_final("fixture_b"))==b.sha256 and _file_sha(orphan+"/blob.part")==orphan_sha,"default old alternates and orphan never replaced/deleted")
	var stage_dirs:=DirAccess.get_directories_at(Importer.STAGING);_check(stage_dirs.size()==1 and stage_dirs[0]=="incoming-orphan-synthetic","only own completed/failure stage removed, crash orphan preserved")
	print("STAGED_MODEL_IMPORT_SMOKE ","PASS" if failures==0 else "FAIL"," cases=",cases," failures=",failures," actual_model_files=0 actual_inference=0 default_preserved=true")
	quit(0 if failures==0 else 1)
