extends SceneTree

const STORE = preload("res://scripts/chat_store.gd")

class CountedStore extends STORE:
	var saves := 0

	func _save_history(confirmed_delete: bool, confirmed_folder: bool = false) -> void:
		saves += 1
		super._save_history(confirmed_delete, confirmed_folder)

func _initialize() -> void:
	call_deferred("_run")

func _require(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		quit(1)
	return condition

func _run() -> void:
	if not _require(not FileAccess.file_exists(STORE.SAVE_PATH), "Use a fresh isolated fixture profile"):
		return
	var store := CountedStore.new()
	root.add_child(store)
	await process_frame
	var id := store.active_chat_id
	store.add_message("user", "Synthetic storage fixture")
	await process_frame
	var saves := store.saves
	var before := FileAccess.get_file_as_string(STORE.SAVE_PATH)
	store.rename_chat(id, "  Synthetic storage fixture  ")
	store.set_chat_folder(id, " ")
	await process_frame
	if not _require(store.saves == saves and FileAccess.get_file_as_string(STORE.SAVE_PATH) == before, "Equivalent title/folder must not rewrite history"):
		return
	store.rename_chat(id, "Renamed title")
	store.set_chat_folder(id, " folder ")
	await process_frame
	if not _require(store.saves == saves + 2, "Changed title/folder must save"):
		return
	store.set_chat_folder(id, "folder")
	await process_frame
	if not _require(store.saves == saves + 2, "Equivalent nonempty folder must not save"):
		return
	var reloaded := STORE.new()
	reloaded.load_all()
	var chat := reloaded.get_chat(id)
	if not _require(chat.get("title") == "Renamed title" and chat.get("folder") == "folder" and chat.get("messages", []).size() == 1, "Reload must keep title, folder and message"):
		return
	reloaded.free()
	store.set_chat_folder(id, "")
	await process_frame
	var cleared: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(STORE.SAVE_PATH))
	if not _require(store.saves == saves + 3 and not cleared.chats[0].has("folder"), "Explicit folder clear must save"):
		return
	print("TRENVOQ_CHAT_STORE_NOOP_SAVE_OK")
	quit()
