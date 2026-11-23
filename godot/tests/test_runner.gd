extends SceneTree
## Run: godot --headless --path godot --script res://tests/test_runner.gd
const Contract = preload("res://scripts/contract.gd")
const CacheStore = preload("res://scripts/cache_store.gd")
const Repository = preload("res://scripts/leaderboard_repository.gd")
var count: int = 0
var failed: int = 0
var events: Array = []

class FakeApi extends Node:
	var calls: int = 0
	var response: Dictionary = {}
	func fetch_top() -> Dictionary:
		calls += 1
		await get_tree().create_timer(0.08).timeout
		return response

func _initialize() -> void:
	_run.call_deferred()

func sample() -> Dictionary:
	return {"schema_version": 1, "generated_at": "2026-11-01T08:00:00+00:00", "entries": [
		{"rank": 1, "player_id": "p1", "name": "Test", "score": 100},
		{"rank": 2, "player_id": "p2", "name": "Demo", "score": 50}]}

func check(condition: bool, label: String) -> void:
	count += 1
	if condition:
		print("PASS ", label)
	else:
		failed += 1
		push_error("FAIL " + label)

func _run() -> void:
	var data := sample()
	check(Contract.valid(data), "valid contract")
	check(not Contract.valid({}), "reject empty object")
	var invalid := data.duplicate(true)
	invalid["entries"][0]["score"] = -1
	check(not Contract.valid(invalid), "reject negative score")
	invalid = data.duplicate(true)
	invalid["entries"][1]["player_id"] = "p1"
	check(not Contract.valid(invalid), "reject duplicate player")
	invalid = data.duplicate(true)
	invalid["entries"][0]["rank"] = 1.5
	check(not Contract.valid(invalid), "reject fractional rank")
	invalid = data.duplicate(true)
	invalid["entries"][1]["score"] = 101
	check(not Contract.valid(invalid), "reject unsorted scores")
	invalid = data.duplicate(true)
	invalid["revision"] = -1
	check(not Contract.valid(invalid), "reject negative revision")
	invalid = data.duplicate(true)
	invalid["live_updates"] = "true"
	check(not Contract.valid(invalid), "reject string live flag")
	var cache = CacheStore.new("user://test_topic24_cache.json")
	cache.clear()
	check(cache.load_entry().is_empty(), "missing cache is a miss")
	check(cache.save(data) == OK, "save cache")
	check(cache.load_entry()["data"] == JSON.parse_string(JSON.stringify(data)), "load cache round trip")
	var file := FileAccess.open(cache.path, FileAccess.WRITE)
	file.store_string("{broken json")
	file.close()
	check(cache.load_entry().is_empty(), "corrupt cache is a miss")
	cache.save(data, Time.get_unix_time_from_system() + 3600)
	check(cache.load_entry().is_empty(), "reject future timestamp")
	cache.clear()
	cache.save(data)
	DirAccess.rename_absolute(cache.path, cache.path + ".bak")
	check(not cache.load_entry().is_empty(), "recover backup file")
	cache.clear()
	var api := FakeApi.new()
	api.response = {"ok": true, "data": data}
	root.add_child(api)
	var repo = Repository.new()
	repo.api = api
	repo.cache = cache
	root.add_child(repo)
	repo.data_ready.connect(func(d: Dictionary, source: String, stale: bool): events.append({"data": d, "source": source, "stale": stale}))
	repo.get_top()
	check(events.is_empty(), "cold cache waits for network")
	check(repo.in_flight, "request marked in flight")
	await create_timer(0.15).timeout
	check(events.size() == 1 and events[0]["source"] == "server", "cold load returns server data")
	check(not cache.load_entry().is_empty(), "server result persisted")
	events.clear()
	repo.get_top()
	check(events.size() == 1 and events[0]["source"] == "cache" and not events[0]["stale"], "fresh cache emitted synchronously")
	var before := api.calls
	repo.get_top()
	check(api.calls == before, "deduplicate concurrent requests")
	await create_timer(0.15).timeout
	check(events.back()["source"] == "server", "background refresh emits server result")
	repo.last_saved_at -= 600
	events.clear()
	api.response = {"ok": false, "error": "offline"}
	repo.get_top()
	check(events[0]["stale"], "expired cache explicitly marked stale")
	await create_timer(0.15).timeout
	check(not repo.last_data.is_empty() and events.back()["stale"], "offline preserves stale data")
	check(not repo.in_flight, "error releases in-flight guard")
	events.clear()
	api.response = {"ok": true, "data": {"unexpected": true}}
	repo.get_top(true)
	check(events.is_empty(), "force refresh does not emit initial cache")
	await create_timer(0.15).timeout
	check(repo.last_data == data, "invalid server contract cannot poison cache")
	api.response = {"ok": true, "data": data}
	events.clear()
	repo.get_top(true)
	repo.clear_cache()
	await create_timer(0.15).timeout
	check(repo.last_data.is_empty() and cache.load_entry().is_empty(), "clear while refreshing cannot resurrect cache")
	check(events.is_empty(), "cleared in-flight result is not emitted")
	cache.clear()
	repo.queue_free()
	api.queue_free()
	await process_frame
	print("RESULT: %d checks, %d failures" % [count, failed])
	quit(1 if failed else 0)
