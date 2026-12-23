# DEV per-ID alternate importer. Only a fixed reviewed descriptor catalogue
# is authority. No model selection, default replacement, arbitrary source
# path, download, deletion of existing model, or Windows native claim.
# Linux atomic no-clobber publication uses a hard link on the same filesystem.
# A hostile same-user process racing symlink components is outside this
# prototype; require native descriptor-relative staging/lease before Windows.
extends RefCounted
const Profile=preload("res://scripts/local_model_profile.gd")
const ROOT:="user://models"
const INBOX:=ROOT+"/import-inbox"
const VERIFIED:=ROOT+"/verified"
const STAGING:=ROOT+"/.import-staging"
const CHUNK:=256*1024
const RESERVE:=16*1024*1024

static func platform_supported(platform:String)->bool:return platform=="Linux"
static func _error(reason:String)->Dictionary:return {"ok":false,"reason":reason,"published":false,"selected":false,"existing_models_untouched":true}
static func _cancelled(stop_check:Callable)->bool:return stop_check.is_valid() and bool(stop_check.call())

static func _reviewed_profile(id:String,catalogue:Array)->Dictionary:
	if id==Profile.DEFAULT_ID:return {}
	var found:Dictionary={};var count:=0
	for row in catalogue:
		if row is Dictionary and str(row.get("id",""))==id:
			count+=1
			if Profile.descriptor_valid(row):found=row.duplicate(true)
	return found if count==1 else {}

static func _ensure_child(parent:String,name:String)->bool:
	var d:=DirAccess.open(parent)
	if d==null or d.is_link(name):return false
	if not d.dir_exists(name):
		if d.file_exists(name):return false
		if d.make_dir(name)!=OK and not d.dir_exists(name):return false
	return d.dir_exists(name) and not d.is_link(name)

static func _dirs_ready()->bool:
	if not _ensure_child("user://","models"):return false
	for name in ["import-inbox","verified",".import-staging"]:
		if not _ensure_child(ROOT,name):return false
	return true

static func _safe_regular(parent:String,name:String)->bool:
	var d:=DirAccess.open(parent)
	return d!=null and not d.is_link(name) and not d.dir_exists(name) and d.file_exists(name)

static func _has_entry(parent:String,name:String)->bool:
	var d:=DirAccess.open(parent)
	return d!=null and (d.is_link(name) or d.file_exists(name) or d.dir_exists(name))

static func _bytes_match(path:String,bytes:int,digest:String)->bool:
	var f:=FileAccess.open(path,FileAccess.READ)
	if f==null:return false
	var good:=f.get_length()==bytes and f.get_buffer(4).get_string_from_ascii()=="GGUF"
	f.close()
	return good and FileAccess.get_sha256(path).to_lower()==digest

static func _existing(profile:Dictionary)->Dictionary:
	var name:=str(profile.id)+".gguf"
	if not _has_entry(VERIFIED,name):return {}
	if not _safe_regular(VERIFIED,name) or not _bytes_match(str(profile.path),int(profile.bytes),str(profile.sha256)):
		return _error("existing_id_conflict_no_replace")
	return {"ok":true,"reason":"already_verified","published":false,"already_present":true,"selected":false,"profile":profile.duplicate(true),"existing_models_untouched":true}

static func _new_stage()->String:
	var d:=DirAccess.open(STAGING)
	if d==null:return ""
	# Random private directory name; make_dir itself reserves its name.
	var random:=Crypto.new()
	for _attempt in range(8):
		var name:="incoming-"+random.generate_random_bytes(16).hex_encode()
		if not _has_entry(STAGING,name) and d.make_dir(name)==OK and not d.is_link(name):return STAGING+"/"+name
	return ""

static func _stage_safe(stage:String)->bool:
	if stage.get_base_dir()!=STAGING or not stage.get_file().begins_with("incoming-"):return false
	var parent:=DirAccess.open(STAGING)
	return parent!=null and parent.dir_exists(stage.get_file()) and not parent.is_link(stage.get_file())

static func _cleanup_own(stage:String)->void:
	# Never recursively delete an unknown staging tree; remove only known
	# generated filename and this invocation's directory when not a symlink.
	if not stage.begins_with(STAGING+"/incoming-"):return
	var name:=stage.get_file();var parent:=DirAccess.open(STAGING)
	if parent==null or parent.is_link(name):return
	var d:=DirAccess.open(stage)
	if d!=null and not d.is_link("blob.part") and d.file_exists("blob.part"):
		d.remove("blob.part")
	if parent.dir_exists(name) and not parent.is_link(name):parent.remove(name)

static func _copy_verified(profile:Dictionary,source:String,stage:String,stop_check:Callable)->Dictionary:
	var f:=FileAccess.open(source,FileAccess.READ)
	if f==null:return _error("inbox_unreadable")
	if f.get_length()!=int(profile.bytes) or f.get_buffer(4).get_string_from_ascii()!="GGUF":
		f.close();return _error("inbox_size_or_header_mismatch")
	f.seek(0)
	var out:=FileAccess.open(stage,FileAccess.WRITE)
	if out==null:f.close();return _error("stage_write_unavailable")
	var h:=HashingContext.new();h.start(HashingContext.HASH_SHA256)
	var remaining:=int(profile.bytes);var failed:=""
	while remaining>0:
		if _cancelled(stop_check):failed="cancelled_before_publish";break
		var n:=mini(CHUNK,remaining);var bytes:=f.get_buffer(n)
		if bytes.size()!=n:failed="inbox_changed_or_truncated";break
		h.update(bytes);out.store_buffer(bytes)
		if out.get_error()!=OK:failed="stage_write_failed";break
		remaining-=n
	out.flush();var flush_error:=out.get_error();out.close();f.close()
	if not failed.is_empty():return _error(failed)
	if flush_error!=OK:return _error("stage_flush_failed")
	if h.finish().hex_encode()!=str(profile.sha256):return _error("inbox_checksum_mismatch")
	if not _bytes_match(stage,int(profile.bytes),str(profile.sha256)):return _error("stage_checksum_or_header_mismatch")
	return {"ok":true}

# User/operator puts a copy in fixed inbox name user://models/import-inbox/<id>.gguf.
# The API accepts only reviewed id, never a generic filesystem path. Existing
# source and every prior model remain untouched even on error/interruption.
static func import_reviewed(id:String,reviewed_catalogue:Array,stop_check:Callable=Callable())->Dictionary:
	if not platform_supported(OS.get_name()):return _error("native_windows_or_platform_staging_unqualified")
	if _cancelled(stop_check):return _error("cancelled_before_stage")
	var profile:=_reviewed_profile(id,reviewed_catalogue)
	if profile.is_empty():return _error("unreviewed_or_invalid_id")
	if not _dirs_ready():return _error("fixed_model_directory_unavailable_or_link")
	var existing:=_existing(profile)
	if not existing.is_empty():return existing
	var name:=id+".gguf"
	if not _safe_regular(INBOX,name):return _error("fixed_inbox_missing_or_link")
	var d:=DirAccess.open(STAGING)
	if d==null or d.get_space_left()<RESERVE or int(profile.bytes)>d.get_space_left()-RESERVE:return _error("insufficient_staging_space")
	var stage:=_new_stage()
	if stage.is_empty():return _error("unique_staging_reservation_failed")
	var blob:=stage+"/blob.part"
	var copied:=_copy_verified(profile,INBOX+"/"+name,blob,stop_check)
	if copied.get("ok",false)!=true:_cleanup_own(stage);return copied
	if _cancelled(stop_check):_cleanup_own(stage);return _error("cancelled_before_publish")
	# Recheck fixed dirs and stage path after copy; no generic path or overwrite.
	if not _dirs_ready() or not _stage_safe(stage) or not _safe_regular(stage,"blob.part"):
		_cleanup_own(stage);return _error("staging_path_changed")
	existing=_existing(profile)
	if not existing.is_empty():_cleanup_own(stage);return existing
	var staged_absolute:=ProjectSettings.globalize_path(blob)
	var final_absolute:=ProjectSettings.globalize_path(str(profile.path))
	# No shell, no user-provided path, no overwrite. Store immutable-by-policy
	# read-only bytes and atomically create the final unique id via ln -T.
	# DirAccess.rename can clobber on POSIX and is deliberately NOT used.
	var chmod_result:=OS.execute("/bin/chmod",PackedStringArray(["a-w","--",staged_absolute]),[],true)
	if chmod_result!=0:_cleanup_own(stage);return _error("stage_readonly_failed")
	if _cancelled(stop_check):_cleanup_own(stage);return _error("cancelled_before_publish")
	var link_result:=OS.execute("/bin/ln",PackedStringArray(["-T","--",staged_absolute,final_absolute]),[],true)
	if link_result!=0:
		existing=_existing(profile);_cleanup_own(stage)
		return existing if not existing.is_empty() else _error("atomic_no_replace_publish_failed")
	# Final pathname now exists atomically; never remove/overwrite it even
	# if post-publication verification fails due to outside mutation. A
	# subsequent explicit catalogue refresh must verify again before use.
	var verified:=_existing(profile);_cleanup_own(stage)
	if verified.get("ok",false)!=true:
		var failed:=_error("published_but_postcheck_failed_do_not_select");failed["published"]=true;return failed
	return {"ok":true,"reason":"published_verified","published":true,"already_present":false,"selected":false,"profile":profile.duplicate(true),"existing_models_untouched":true}

# Explicit catalogue refresh only; not a per-chat scan. Unknown directory
# files, invalid/duplicate records, incomplete stages and conflict bytes are
# never advertised as verified alternates. Default profile remains separate.
static func verified_alternates(reviewed_catalogue:Array)->Array[Dictionary]:
	var result:Array[Dictionary]=[]
	if not platform_supported(OS.get_name()):return result
	var root:=DirAccess.open("user://")
	if root==null or root.is_link("models") or not root.dir_exists("models"):return result
	var d:=DirAccess.open(ROOT)
	if d==null or d.is_link("verified") or not d.dir_exists("verified"):return result
	var seen:Dictionary={}
	for row in reviewed_catalogue:
		if not row is Dictionary:continue
		var id:=str(row.get("id",""))
		if seen.has(id):continue
		seen[id]=true
		var profile:=_reviewed_profile(id,reviewed_catalogue)
		if profile.is_empty():continue
		var checked:=_existing(profile)
		if checked.get("ok",false)==true:result.append(profile)
	return result
