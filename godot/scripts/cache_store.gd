extends RefCounted
## A small disk cache. File IO is synchronous, payload is capped at 64 KiB.
## Only HTTP runs asynchronously; large datasets would need a worker thread.
const Contract = preload("res://scripts/contract.gd")
const MAX_BYTES = 65536
var path: String

func _init(file_path: String = "user://leaderboard_cache.json") -> void:
	path = file_path

func load_entry() -> Dictionary:
	var entry := _read(path)
	if not entry.is_empty():
		return entry
	# Recover the previous committed file if a crash interrupted a write.
	return _read(path + ".bak")

func _read(file_path: String) -> Dictionary:
	if not FileAccess.file_exists(file_path):
		return {}
	var file := FileAccess.open(file_path, FileAccess.READ)
	if file == null or file.get_length() > MAX_BYTES:
		return {}
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK:
		return {}
	var envelope: Variant = parser.data
	if not envelope is Dictionary or envelope.get("cache_version") != 1:
		return {}
	var saved: Variant = envelope.get("saved_at")
	if not (saved is int or saved is float) or not is_finite(float(saved)):
		return {}
	# A future timestamp can make stale data look fresh indefinitely.
	if float(saved) <= 0 or float(saved) > Time.get_unix_time_from_system() + 5:
		return {}
	if not Contract.valid(envelope.get("data")):
		return {}
	return envelope

func save(data: Dictionary, saved_at: float = -1.0) -> Error:
	if not Contract.valid(data):
		return ERR_INVALID_DATA
	var stamp := Time.get_unix_time_from_system() if saved_at < 0 else saved_at
	var text := JSON.stringify({"cache_version": 1, "saved_at": stamp, "data": data})
	if text.to_utf8_buffer().size() > MAX_BYTES:
		return ERR_OUT_OF_MEMORY
	var temporary := path + ".tmp"
	var backup := path + ".bak"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(text)
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		return write_error
	if FileAccess.file_exists(backup):
		DirAccess.remove_absolute(backup)
	if FileAccess.file_exists(path):
		var move_old := DirAccess.rename_absolute(path, backup)
		if move_old != OK:
			return move_old
	var commit := DirAccess.rename_absolute(temporary, path)
	if commit != OK:
		if FileAccess.file_exists(backup):
			DirAccess.rename_absolute(backup, path)
		return commit
	if FileAccess.file_exists(backup):
		DirAccess.remove_absolute(backup)
	return OK

func clear() -> void:
	for suffix in ["", ".tmp", ".bak"]:
		if FileAccess.file_exists(path + suffix):
			DirAccess.remove_absolute(path + suffix)
