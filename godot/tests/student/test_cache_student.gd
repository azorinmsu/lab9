extends SceneTree
## Student template for CacheStore. Keep fixture files on an isolated user:// path.
const CacheStore = preload("res://scripts/cache_store.gd")
var checks := 0
var failed := 0

func _initialize() -> void:
	_run.call_deferred()

func check(condition: bool, label: String) -> void:
	checks += 1
	if condition:
		print("PASS ", label)
	else:
		failed += 1
		push_error("FAIL " + label)

func _run() -> void:
	var cache = CacheStore.new("user://student_cache_example.json")
	cache.clear()
	check(cache.load_entry().is_empty(), "example: a missing cache file is a miss")
	print("TODO assignment 3: invalid sort, duplicate id, bad rank, negative score")
	print("TODO assignment 3: missing field, wrong type, unknown cache_version")
	print("TODO assignment 3: bad timestamp, future timestamp, broken JSON, file over 64 KiB")
	print("TODO assignment 3: recovery from .bak when the main file is unusable")
	print("TODO assignment 5: TTL boundary inside CacheStore timestamp checks")
	print("TODO assignment 6: .tmp commit, backup restore, write error")
	cache.clear()
	print("RESULT: %d checks, %d failures" % [checks, failed])
	quit(1 if failed else 0)
