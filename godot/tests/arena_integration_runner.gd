extends SceneTree
## Integration test for the actual Arena Zero main scene and its Variant 24 repository.
const MainScene = preload("res://main.tscn")
const CacheStore = preload("res://scripts/cache_store.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, label: String) -> void:
	checks += 1
	if condition:
		print("PASS ", label)
	else:
		failures += 1
		push_error("FAIL " + label)

func _sample_cache() -> Dictionary:
	var entries: Array[Dictionary] = []
	for i in range(12):
		entries.append({
			"rank": i + 1,
			"player_id": "p%02d" % (i + 1),
			"name": "Cached %02d" % (i + 1),
			"score": 5000 - i * 100
		})
	return {
		"schema_version": 1,
		"generated_at": "2026-11-09T00:00:00+00:00",
		"revision": 42,
		"live_updates": true,
		"entries": entries
	}

func _run() -> void:
	var api_url := "http://127.0.0.1:8000"
	var cache_path := "user://arena_integration_cache.json"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--api-url="):
			api_url = arg.trim_prefix("--api-url=").trim_suffix("/")
		elif arg.begins_with("--cache-path="):
			cache_path = arg.trim_prefix("--cache-path=")

	# Seed a known-good cache so the first signal can be checked synchronously.
	var seed_cache = CacheStore.new(cache_path)
	seed_cache.clear()
	_check(seed_cache.save(_sample_cache()) == OK, "test fixture is written to local JSON cache")

	var game: Node = MainScene.instantiate()
	root.add_child(game)
	var cached_immediately: Dictionary = game.get("online_leaderboard")
	_check(game.get("online_source") == "cache", "main arena displays cached data immediately on startup")
	_check(int(cached_immediately.get("revision", -1)) == 42, "immediate cache snapshot is the previously saved revision")

	var api: Node = game.get("api_client")
	var repository: Node = game.get("repository")
	_check(api != null, "Arena Zero creates the HTTP client")
	_check(repository != null, "Arena Zero creates the Repository")
	var arena_bots: Array = game.get("bots")
	_check(arena_bots.size() == 12, "all twelve fighters are created in the arena")
	var old_ten_row_cache := _sample_cache()
	old_ten_row_cache["entries"] = old_ten_row_cache["entries"].slice(0, 10)
	var completed_cache: Dictionary = game.call("_complete_top12", old_ten_row_cache)
	_check(completed_cache.get("entries", []).size() == 12, "an old ten-row cache is expanded to the twelve-player world leaderboard")
	_check(api.get("base_url") == api_url, "main scene accepts the configured API endpoint")

	var initial_elapsed := float(game.get("elapsed"))
	var frames_during_http := 0
	var started := Time.get_ticks_msec()
	while repository.get("in_flight") and Time.get_ticks_msec() - started < 7000:
		frames_during_http += 1
		await process_frame
	var received: Dictionary = game.get("online_leaderboard")
	_check(received.get("entries", []).size() == 12, "main arena receives all twelve world leaderboard players from REST API")
	_check(game.get("online_source") == "server", "successful response replaces cache with server data")
	_check(frames_during_http > 5 and float(game.get("elapsed")) > initial_elapsed,
		"arena simulation continues during asynchronous HTTP request")
	var cached_after_server: Dictionary = repository.get("cache").load_entry()
	_check(not cached_after_server.is_empty() and int(cached_after_server["data"].get("revision", -1)) == int(received.get("revision", -2)),
		"validated REST result is persisted as the new JSON cache")

	game.call("_toggle_online_leaderboard")
	_check(game.get("online_leaderboard_open") == true, "global leaderboard overlay opens")
	while repository.get("in_flight"):
		await process_frame

	# Prove the last correct snapshot remains after the transport becomes unavailable.
	var latest_data: Dictionary = game.get("online_leaderboard")
	var previous_revision := int(latest_data.get("revision", -1))
	api.set("base_url", "http://127.0.0.1:1")
	repository.call("get_top", true)
	var result: Array = await repository.request_finished
	var after_failure: Dictionary = game.get("online_leaderboard")
	_check(not bool(result[0]), "failed HTTP request is reported")
	_check(not after_failure.is_empty() and int(after_failure.get("revision", -2)) == previous_revision,
		"last valid leaderboard remains available after network failure")
	_check(game.get("online_source") == "cache", "offline fallback is labelled as cached data")

	game.queue_free()
	await process_frame
	seed_cache.clear()
	print("RESULT: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
