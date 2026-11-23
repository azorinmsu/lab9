extends SceneTree
## Student template. One example is executable; the remaining cases are TODO.
const Contract = preload("res://scripts/contract.gd")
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

func sample() -> Dictionary:
	return {
		"schema_version": 1,
		"generated_at": "2026-11-23T12:00:00+00:00",
		"revision": 1,
		"live_updates": false,
		"entries": [
			{"rank": 1, "player_id": "p01", "name": "Aurora", "score": 100},
			{"rank": 2, "player_id": "p02", "name": "Vector", "score": 50}
		]
	}

func _run() -> void:
	var data := sample()
	check(Contract.valid(data), "example: minimal leaderboard matches the contract")
	var negative := data.duplicate(true)
	negative["entries"][0]["score"] = -1
	check(not Contract.valid(negative), "example: negative score is rejected")
	print("TODO assignment 3: unsorted scores")
	print("TODO assignment 3: duplicate player_id")
	print("TODO assignment 3: rank is not the 1-based index")
	print("TODO assignment 3: missing required field")
	print("TODO assignment 3: wrong JSON type")
	print("TODO assignment 3: empty entries array and more than 100 entries")
	print("RESULT: %d checks, %d failures" % [checks, failed])
	quit(1 if failed else 0)
