extends SceneTree
const ApiClient = preload("res://scripts/api_client.gd")
const Repository = preload("res://scripts/leaderboard_repository.gd")
const CacheStore = preload("res://scripts/cache_store.gd")
var count: int = 0
var failed: int = 0
var events: Array = []

func _initialize() -> void:
	_run.call_deferred()

func check(condition: bool, label: String) -> void:
	count += 1
	if condition:
		print("PASS ", label)
	else:
		failed += 1
		push_error("FAIL " + label)

func _run() -> void:
	var api := ApiClient.new()
	api.delay_ms = 250
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--api-url="):
			api.base_url = arg.trim_prefix("--api-url=")
	root.add_child(api)
	var repo = Repository.new()
	repo.api = api
	repo.cache = CacheStore.new("user://test_integration_cache.json")
	repo.clear_cache()
	root.add_child(repo)
	repo.data_ready.connect(func(d: Dictionary, source: String, stale: bool): events.append({"data": d, "source": source, "stale": stale}))
	repo.get_top()
	var network_started := Time.get_ticks_msec()
	var frames := 0
	while repo.in_flight:
		frames += 1
		await process_frame
		if Time.get_ticks_msec() - network_started > 8000:
			break
	check(events.size() == 1 and events[0]["source"] == "server", "real FastAPI -> Godot cold load")
	check(frames > 5, "scene keeps processing during delayed HTTP")
	var initial: Dictionary = repo.last_data.duplicate(true)
	var changed := await api.advance_demo()
	check(changed.get("ok", false), "real demo mutation")
	events.clear()
	var started := Time.get_ticks_usec()
	repo.get_top()
	var cache_us := Time.get_ticks_usec() - started
	check(events.size() == 1 and events[0]["source"] == "cache", "real synchronous cache hit")
	check(events[0]["data"] == initial, "cache shows previous snapshot before refresh")
	while repo.in_flight:
		await process_frame
	check(events.back()["source"] == "server" and repo.last_data["entries"] != initial["entries"], "real background update changes scores")
	print("MEASURE cache_call_us=", cache_us, " network_frames=", frames)
	var prior_revision: int = int(repo.last_data.get("revision", -1))
	var prior_entries: Array = repo.last_data["entries"].duplicate(true)
	await create_timer(1.15).timeout
	repo.get_top(true)
	await repo.request_finished
	check(int(repo.last_data.get("revision", -1)) > prior_revision, "live revision changes without manual POST")
	check(repo.last_data["entries"] != prior_entries, "live scores change without manual POST")
	api.simulate_error = true
	repo.get_top()
	var result: Array = await repo.request_finished
	check(not result[0] and not repo.last_data.is_empty(), "HTTP 503 preserves cache")
	api.simulate_error = false
	api.timeout_seconds = 0.15
	api.delay_ms = 1000
	repo.get_top()
	result = await repo.request_finished
	check(not result[0] and str(result[1]).contains("Таймаут"), "real HTTP timeout handled")
	api.base_url = "http://127.0.0.1:1"
	api.delay_ms = 0
	repo.get_top()
	result = await repo.request_finished
	check(not result[0] and not repo.last_data.is_empty(), "connection error preserves cache")
	# A new Repository instance must read the committed file, not shared memory.
	var second = Repository.new()
	second.api = api
	second.cache = CacheStore.new("user://test_integration_cache.json")
	root.add_child(second)
	var disk_events: Array = []
	second.data_ready.connect(func(_d: Dictionary, source: String, _s: bool): disk_events.append(source))
	second.get_top()
	check(disk_events.size() == 1 and disk_events[0] == "cache", "new repository loads cache from disk")
	await second.request_finished
	second.cache.clear()
	second.queue_free()
	repo.queue_free()
	api.queue_free()
	await process_frame
	print("RESULT: %d integration checks, %d failures" % [count, failed])
	quit(1 if failed else 0)
