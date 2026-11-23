extends SceneTree
## Student template for LeaderboardRepository.
const Repository = preload("res://scripts/leaderboard_repository.gd")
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
	var repository = Repository.new()
	check(repository.ttl_seconds == 300.0, "example: default TTL is 300 seconds")
	check(not repository.in_flight, "example: a new repository is idle")
	print("TODO assignment 1: cold start does not require data_ready(cache)")
	print("TODO assignment 1: warm start emits cache before the blocked request finishes")
	print("TODO assignment 2: network failure keeps last_data and reports request_finished(false)")
	print("TODO assignment 4: one overlapped get_top pair produces one fetch; in_flight resets")
	print("TODO assignment 5: age below, equal to and above TTL, including a future timestamp")
	print("TODO assignment 9: frames advance while a request is in flight")
	repository.queue_free()
	print("RESULT: %d checks, %d failures" % [checks, failed])
	quit(1 if failed else 0)
