class_name ChatStore
extends Node

const SAVE_PATH := "user://aurorafox_chats.json"

var chats: Array = []
var active_chat_id := ""
var _save_queued := false
var _save_in_progress := false
var _load_blocked := false
var _known_revision := false
var _committed_digest := ""
var _conflict_snapshot := ""
var storage_error := ""
signal storage_failed(message: String)

func _ready() -> void:
	load_all()
	if chats.is_empty():
		create_chat()

func _new_chat_id() -> String:
	var id := ""
	while id.is_empty() or not get_chat(id).is_empty():
		id = "%d_%d_%s" % [Time.get_unix_time_from_system(), Time.get_ticks_usec(), Crypto.new().generate_random_bytes(8).hex_encode()]
	return id

func create_chat(title: String = "Новый чат") -> String:
	var id := _new_chat_id()
	chats.push_front({
		"id": id,
		"title": title,
		"created_at": Time.get_datetime_string_from_system(),
		"updated_at": Time.get_datetime_string_from_system(),
		"messages": [],
		"attachments": []
	})
	active_chat_id = id
	queue_save()
	return id

func get_active_chat() -> Dictionary:
	return get_chat(active_chat_id)

func get_chat(id: String) -> Dictionary:
	for chat in chats:
		if str(chat.get("id", "")) == id:
			return chat
	return {}

func add_message(role: String, content: String, attachments: Array = [], metadata: Dictionary = {}, target_chat_id: String = "") -> String:
	var chat := get_active_chat() if target_chat_id.is_empty() else get_chat(target_chat_id)
	if chat.is_empty() and not target_chat_id.is_empty():
		return ""
	if chat.is_empty():
		create_chat()
		chat = get_active_chat()
	var messages: Array = chat.get("messages", [])
	var message_id := _new_message_id()
	messages.append({
		"id": message_id,
		"role": role,
		"content": content,
		# Full extraction stays in File Intelligence cache. History keeps a short excerpt so
		# follow-up questions such as “а что во второй части файла?” retain useful context.
		"attachments": _compact_attachments(attachments),
		"time": Time.get_datetime_string_from_system(),
		"metadata": metadata.duplicate(true),
		"feedback": {}
	})
	chat["messages"] = messages
	chat["updated_at"] = Time.get_datetime_string_from_system()
	var position := chats.find(chat)
	if position > 0:
		chats.remove_at(position)
		chats.push_front(chat)
	if role == "user" and messages.size() == 1 and str(chat.get("title", "Новый чат")) in ["", "Новый чат"]:
		var clean := content.strip_edges().replace("\n", " ")
		chat["title"] = OwnerResourcePolicy.clip(clean, "chat_auto_title_chars") if clean.length() > 0 else "Новый чат"
	# Paint the newly appended message in the same frame. Persist on the next
	# idle turn so long Android histories cannot block live presentation.
	queue_save()
	return message_id

func update_message_attachments(chat_id: String, message_id: String, items: Array) -> bool:
	var chat := get_chat(chat_id)
	for message: Dictionary in chat.get("messages", []):
		if str(message.get("id", "")) == message_id:
			message["attachments"] = _compact_attachments(items)
			queue_save()
			return true
	return false

func set_inline_work_folder(chat_id: String, path: String) -> void:
	var chat := get_chat(chat_id)
	if chat.is_empty():
		return
	chat["inline_work_folder"] = path
	queue_save()

func finish_work_status(chat_id: String, message_id: String, text: String, meta: Dictionary) -> bool:
	var chat := get_chat(chat_id)
	for entry: Dictionary in chat.get("messages", []):
		if str(entry.get("id", "")) == message_id and bool(entry.get("metadata", {}).get("work_pending", false)):
			entry["content"] = text
			entry["metadata"] = meta.duplicate(true)
			queue_save()
			return true
	return false

func set_message_feedback(message_id: String, score: int, analysis: Dictionary = {}, state := "recorded") -> bool:
	if message_id.is_empty() or score < -1 or score > 1:
		return false
	for chat in chats:
		if not chat is Dictionary:
			continue
		var messages: Array = chat.get("messages", [])
		for i in range(messages.size()):
			var message = messages[i]
			if not message is Dictionary or str(message.get("id", "")) != message_id:
				continue
			message["feedback"] = {} if score == 0 else {
				"score": score,
				"state": state,
				"analysis": analysis.duplicate(true),
				"updated_at": Time.get_datetime_string_from_system(true)
			}
			messages[i] = message
			chat["messages"] = messages
			chat["updated_at"] = Time.get_datetime_string_from_system()
			queue_save()
			return true
	return false

func feedback_context(message_id: String) -> Dictionary:
	for chat in chats:
		if not chat is Dictionary:
			continue
		var messages: Array = chat.get("messages", [])
		for i in range(messages.size()):
			var message = messages[i]
			if not message is Dictionary or str(message.get("id", "")) != message_id:
				continue
			var prompt := ""
			for previous in range(i - 1, -1, -1):
				var candidate = messages[previous]
				if candidate is Dictionary and str(candidate.get("role", "")) == "user":
					prompt = str(candidate.get("content", ""))
					break
			return {
				"conversation_id": str(chat.get("id", "")),
				"message_id": message_id,
				"prompt": prompt,
				"answer": str(message.get("content", "")),
				"metadata": message.get("metadata", {}),
				"feedback": message.get("feedback", {})
			}
	return {}

func _new_message_id() -> String:
	return "msg_%d_%d_%d" % [Time.get_unix_time_from_system(), Time.get_ticks_usec(), randi_range(1000, 9999)]

func _compact_attachments(items: Array) -> Array:
	var out: Array = []
	for item in items:
		if not item is Dictionary: continue
		var compact := {
			"path": str(item.get("path", "")),
			"name": str(item.get("name", "file")),
			"extension": str(item.get("extension", "")),
			"kind": str(item.get("kind", "unknown")),
			"size": int(item.get("size", 0)),
			"metadata": item.get("metadata", {}),
			"warnings": item.get("warnings", []),
			"truncated": bool(item.get("truncated", false)),
			"cached": bool(item.get("cached", false)),
			"analyzed": bool(item.get("analyzed", false)),
			"excerpt": OwnerResourcePolicy.clip(str(item.get("content", "")), "chat_attachment_chars")
		}
		if item.has("private_copy"): compact["private_copy"] = str(item.get("private_copy", ""))
		out.append(compact)
	return out

func rename_chat(id: String, title: String) -> bool:
	var chat := get_chat(id)
	if chat.is_empty(): return false
	var normalized := OwnerResourcePolicy.clip(title.strip_edges(), "chat_title_chars")
	if normalized.is_empty(): return false
	if str(chat.get("title", "")) == normalized:
		return true
	if _save_in_progress:
		_storage_failed("История занята записью. Повторите переименование позже.")
		return false
	var had_title := chat.has("title")
	var previous_title: Variant = chat.get("title")
	chat["title"] = normalized
	save_all()
	if not storage_error.is_empty():
		# An attempted rename recorded in a conflict copy is not a committed
		# title in the primary history. Keep the existing chat/draft intact.
		if had_title: chat["title"] = previous_title
		else: chat.erase("title")
		return false
	return true

func set_chat_folder(id: String, folder: String) -> bool:
	var chat := get_chat(id)
	if chat.is_empty():
		return false
	var name := folder.replace("\n", " ").replace("\r", " ").strip_edges().left(48)
	if (name.is_empty() and not chat.has("folder")) or (not name.is_empty() and str(chat.get("folder", "")) == name):
		return true
	if _save_in_progress:
		_storage_failed("История занята записью. Повторите изменение папки позже.")
		return false
	# Flush unrelated pending messages before the confirmed folder action.
	if _save_queued:
		save_all()
		if not storage_error.is_empty():
			return false
	var had_folder := chat.has("folder")
	var previous_folder: Variant = chat.get("folder")
	if name.is_empty():
		chat.erase("folder")
	else:
		chat["folder"] = name
	_save_history(false, true)
	if not storage_error.is_empty():
		if had_folder: chat["folder"] = previous_folder
		else: chat.erase("folder")
		return false
	return true

func delete_chat(id: String) -> bool:
	if get_chat(id).is_empty():
		return false
	if _save_in_progress:
		_storage_failed("История занята записью. Повторите удаление позже.")
		return false
	# Persist any pending messages before attempting a destructive change.
	# A failed preflight must not drop an uncommitted conversation.
	if _save_queued:
		save_all()
		if not storage_error.is_empty():
			return false
	var previous_chats := chats.duplicate()
	var previous_active := active_chat_id
	for i in range(chats.size() - 1, -1, -1):
		if str(chats[i].get("id", "")) == id:
			chats.remove_at(i)
			break
	if chats.is_empty():
		create_chat()
	elif id == active_chat_id or get_active_chat().is_empty():
		active_chat_id = str(chats[0].get("id", ""))
	_save_history(true)
	if not storage_error.is_empty():
		# A deletion is committed only to the primary history, never to a
		# recovery/conflict snapshot. Restore the exact previous selection.
		chats = previous_chats
		active_chat_id = previous_active
		return false
	return true

func _search_normalize(value: String) -> String:
	return value.strip_edges().to_lower().replace("ё", "е")

func search(query: String) -> Array:
	var q := _search_normalize(query)
	if q.is_empty(): return chats
	var result: Array = []
	for chat in chats:
		if _search_normalize(str(chat.get("title", ""))).contains(q) or _search_normalize(str(chat.get("folder", ""))).contains(q):
			result.append(chat)
			continue
		var matched := false
		for message in chat.get("messages", []):
			if _search_normalize(str(message.get("content", ""))).contains(q):
				matched = true
				break
			for attachment in message.get("attachments", []):
				if _search_normalize(str(attachment.get("name", ""))).contains(q) or _search_normalize(str(attachment.get("excerpt", ""))).contains(q):
					matched = true
					break
			if matched:
				break
		if matched:
			result.append(chat)
	return result

func _storage_failed(message: String) -> void:
	storage_error = message
	push_warning(message)
	storage_failed.emit(message)

# Competing local writers publish distinct claims before enumeration. Two
# simultaneous contenders may both refuse; neither may replace the other's
# history. Stale claims from an exited PID never block a future save.
func _history_writer_running(pid: int) -> bool:
	if pid == OS.get_process_id():
		return true
	if OS.get_name() == "Linux":
		return DirAccess.dir_exists_absolute("/proc/%d" % pid)
	if OS.get_name() == "Windows":
		# OS.is_process_running only covers children spawned by Godot.
		# Ask Windows for this PID only when another claim actually exists.
		var output: Array = []
		var code := OS.execute("tasklist.exe", PackedStringArray(["/FI", "PID eq %d" % pid, "/FO", "CSV", "/NH"]), output, true, false)
		if code != 0:
			return true # Unknown is conservatively busy.
		var rows := String("\n").join(PackedStringArray(output)).split("\n", false)
		for row in rows:
			var fields := row.strip_edges().split("\",\"", false)
			if fields.size() >= 2 and fields[1].is_valid_int():
				return int(fields[1]) == pid
		return false
	# Unsupported platforms retain the stale-revision check. Their normal
	# app lifecycle is single-process; do not leave a permanent dead claim.
	return false

func _acquire_history_claim() -> String:
	var base := ProjectSettings.globalize_path(SAVE_PATH + ".writers")
	if DirAccess.make_dir_recursive_absolute(base) != OK and not DirAccess.dir_exists_absolute(base):
		return ""
	var name := "%d-%s" % [OS.get_process_id(), Crypto.new().generate_random_bytes(8).hex_encode()]
	var own := base.path_join(name)
	if DirAccess.make_dir_absolute(own) != OK:
		return ""
	var observed := DirAccess.get_directories_at(base)
	if not name in observed:
		DirAccess.remove_absolute(own)
		return ""
	for other in observed:
		if other == name:
			continue
		var pid_text := other.get_slice("-", 0)
		if pid_text.is_valid_int() and int(pid_text) > 0 and _history_writer_running(int(pid_text)):
			DirAccess.remove_absolute(own)
			return ""
	return own

func _release_history_claim(claim: String) -> void:
	if not claim.is_empty():
		DirAccess.remove_absolute(claim)

func _write_history_payload(path: String, payload: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ERR_CANT_OPEN
	file.store_string(payload)
	file.flush()
	var result := file.get_error()
	file.close()
	return result

func _save_conflict_snapshot(payload: String) -> bool:
	if _conflict_snapshot.is_empty():
		_conflict_snapshot = SAVE_PATH + ".conflict-" + Crypto.new().generate_random_bytes(8).hex_encode() + ".json"
	var temp := _conflict_snapshot + ".tmp"
	if _write_history_payload(temp, payload) != OK:
		return false
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(_conflict_snapshot)) == OK

func save_all() -> void:
	_save_history(false)

func _save_history(confirmed_delete: bool, confirmed_folder: bool = false) -> void:
	var confirmed_action := confirmed_delete or confirmed_folder
	var action_failure := "Удаление не выполнено." if confirmed_delete else "Изменение папки не выполнено."
	_save_queued = false
	var payload := JSON.stringify({"active_chat_id": active_chat_id, "chats": chats})
	if _load_blocked:
		if not confirmed_action and chats.any(func(chat): return not chat.get("messages", []).is_empty()) and _save_conflict_snapshot(payload):
			_storage_failed("Основная история недоступна. Изменения сохранены отдельно: " + _conflict_snapshot.get_file())
		else:
			_storage_failed("История повреждена. Исходные файлы сохранены; запись отключена.")
		return
	_save_in_progress = true
	var claim := _acquire_history_claim()
	if claim.is_empty():
		var preserved := not confirmed_action and _save_conflict_snapshot(payload)
		_save_in_progress = false
		_storage_failed("История занята другим окном. " + (action_failure if confirmed_action else ("Изменения сохранены отдельно: " + _conflict_snapshot.get_file() if preserved else "Не удалось сохранить изменения; не закрывайте приложение.")))
		return
	var exists := FileAccess.file_exists(SAVE_PATH)
	var current := FileAccess.get_sha256(SAVE_PATH) if exists else ""
	if (exists and current.is_empty()) or (exists and not _known_revision) or (_known_revision and current != _committed_digest):
		var preserved := not confirmed_action and _save_conflict_snapshot(payload)
		_release_history_claim(claim)
		_save_in_progress = false
		_storage_failed("История изменилась в другом окне. " + (action_failure if confirmed_action else ("Изменения сохранены отдельно: " + _conflict_snapshot.get_file() if preserved else "Не удалось сохранить изменения; не закрывайте приложение.")))
		return
	# A failed confirmed action must not become the ordinary .tmp
	# startup recovery data. Use a private, non-recovery staging filename.
	var temporary := SAVE_PATH + ((".delete-" if confirmed_delete else ".folder-") + Crypto.new().generate_random_bytes(8).hex_encode() if confirmed_action else ".tmp")
	if _write_history_payload(temporary, payload) != OK:
		if confirmed_action and FileAccess.file_exists(temporary):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(temporary))
		_release_history_claim(claim)
		_save_in_progress = false
		_storage_failed("Не удалось записать историю чатов. " + action_failure if confirmed_action else "Не удалось записать историю чатов.")
		return
	# DirAccess.rename_absolute replaces an existing writable destination.
	# Never remove the last committed history before attempting replacement.
	var target := ProjectSettings.globalize_path(SAVE_PATH)
	var source := ProjectSettings.globalize_path(temporary)
	var result := DirAccess.rename_absolute(source, target)
	if result == OK:
		_known_revision = true
		_committed_digest = payload.sha256_text()
	_release_history_claim(claim)
	_save_in_progress = false
	if result != OK:
		if confirmed_action:
			if FileAccess.file_exists(temporary):
				DirAccess.remove_absolute(source)
			_storage_failed("Не удалось обновить историю чатов. " + action_failure)
		else:
			_storage_failed("Не удалось обновить историю чатов. Временная копия сохранена.")
	else:
		storage_error = ""

func queue_save() -> void:
	if _save_queued:
		return
	_save_queued = true
	call_deferred("_flush_queued_save")

func _flush_queued_save() -> void:
	if not _save_queued or _save_in_progress:
		return
	save_all()

func _exit_tree() -> void:
	if _save_queued and not _save_in_progress:
		save_all()

func _read_history(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var decoder := JSON.new()
	var parse_error := decoder.parse(file.get_as_text())
	file.close()
	if parse_error != OK:
		return {}
	var parsed = decoder.data
	if not parsed is Dictionary or not parsed.get("chats") is Array:
		return {}
	for chat in parsed.chats:
		if not chat is Dictionary or not chat.get("id") is String or str(chat.get("id")).is_empty() or not chat.get("messages", []) is Array:
			return {}
		for message in chat.get("messages", []):
			if not message is Dictionary or not message.get("metadata", {}) is Dictionary or not message.get("feedback", {}) is Dictionary or not message.get("attachments", []) is Array:
				return {}
			for attachment in message.get("attachments", []):
				if not attachment is Dictionary:
					return {}
	return parsed

func load_all() -> void:
	var claim := _acquire_history_claim()
	if claim.is_empty():
		_load_blocked = true
		_storage_failed("История занята другим окном. Откройте её позже.")
		return
	var temporary := SAVE_PATH + ".tmp"
	var parsed := _read_history(SAVE_PATH)
	var recovery_blocked := false
	if parsed.is_empty():
		parsed = _read_history(temporary)
		if not parsed.is_empty():
			var target := ProjectSettings.globalize_path(SAVE_PATH)
			# A valid temporary snapshot does not authorize discarding the
			# unreadable primary; it may still contain recoverable messages.
			if FileAccess.file_exists(SAVE_PATH):
				var damaged_copy := target + ".corrupt-" + Crypto.new().generate_random_bytes(8).hex_encode()
				if DirAccess.copy_absolute(target, damaged_copy) != OK:
					recovery_blocked = true
			if not recovery_blocked and DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), target) != OK:
				recovery_blocked = true
			if recovery_blocked:
				_storage_failed("История прочитана из временной копии, но восстановить файл не удалось.")
		elif FileAccess.file_exists(SAVE_PATH) or FileAccess.file_exists(temporary):
			_load_blocked = true
			_release_history_claim(claim)
			_storage_failed("Не удалось прочитать историю. Исходные файлы сохранены.")
			return
		else:
			_known_revision = true
			_committed_digest = ""
			_load_blocked = false
			storage_error = ""
			_release_history_claim(claim)
			return
	_known_revision = true
	_committed_digest = FileAccess.get_sha256(SAVE_PATH) if FileAccess.file_exists(SAVE_PATH) else ""
	_release_history_claim(claim)
	_load_blocked = recovery_blocked
	if not _load_blocked:
		storage_error = ""
	chats = parsed.get("chats", [])
	_migrate_chat_identity()
	_migrate_message_identity()
	active_chat_id = str(parsed.get("active_chat_id", ""))
	if get_active_chat().is_empty() and not chats.is_empty():
		active_chat_id = str(chats[0].get("id", ""))

func _migrate_chat_identity() -> void:
	var seen: Dictionary = {}
	var changed := false
	for chat: Dictionary in chats:
		var id := str(chat.get("id", ""))
		if seen.has(id):
			# Keep the first (newest) legacy reference and preserve the colliding
			# conversation by assigning it a fresh independent identity.
			id = _new_chat_id()
			chat["id"] = id
			changed = true
		seen[id] = true
	if changed:
		queue_save()

func _migrate_message_identity() -> void:
	var changed := false
	for chat in chats:
		if not chat is Dictionary:
			continue
		var messages: Array = chat.get("messages", [])
		for i in range(messages.size()):
			var message = messages[i]
			if not message is Dictionary:
				continue
			if str(message.get("id", "")).is_empty():
				message["id"] = _new_message_id()
				changed = true
			if not message.has("metadata"):
				message["metadata"] = {}
				changed = true
			if not message.has("feedback"):
				message["feedback"] = {}
				changed = true
			messages[i] = message
		chat["messages"] = messages
	if changed:
		queue_save()
