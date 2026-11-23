extends Node
## Transport only: never reads the cache and never updates UI.
const MAX_BYTES = 65536
var base_url: String = "http://127.0.0.1:8000"
var timeout_seconds: float = 4.0
var delay_ms: int = 1200
var simulate_error: bool = false
var request_count: int = 0

func fetch_top() -> Dictionary:
	request_count += 1
	var query := "/api/v1/leaderboard?limit=12&delay_ms=%d&simulate_error=%s" % [delay_ms, "true" if simulate_error else "false"]
	return await _send(query, HTTPClient.METHOD_GET)


func submit_kill(killer_player_id: String, victim_player_id: String, points: int) -> void:
	var payload := JSON.stringify({
		"killer_player_id": killer_player_id,
		"victim_player_id": victim_player_id,
		"points": maxi(0, points)
	})
	var headers := PackedStringArray(["Accept: application/json", "Content-Type: application/json"])
	var request := HTTPRequest.new()
	request.timeout = timeout_seconds
	add_child(request)
	var started := request.request(base_url + "/api/v1/match/kill", headers, HTTPClient.METHOD_POST, payload)
	if started == OK:
		var response: Array = await request.request_completed
		if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200:
			# Keep network writes outside the simulation frame; the Repository refreshes the cache.
			pass
	request.queue_free()

func advance_demo() -> Dictionary:
	return await _send("/api/v1/demo/advance", HTTPClient.METHOD_POST)

func _send(endpoint: String, method: HTTPClient.Method) -> Dictionary:
	var request := HTTPRequest.new()
	request.timeout = timeout_seconds
	request.body_size_limit = MAX_BYTES
	add_child(request)
	var started := request.request(base_url + endpoint, PackedStringArray(["Accept: application/json"]), method)
	if started != OK:
		request.queue_free()
		return {"ok": false, "error": "Не удалось начать HTTP-запрос: %s" % error_string(started)}
	var response: Array = await request.request_completed
	request.queue_free()
	var result: int = response[0]
	var status: int = response[1]
	if result != HTTPRequest.RESULT_SUCCESS:
		var explanation := "Таймаут запроса" if result == HTTPRequest.RESULT_TIMEOUT else "Сетевая ошибка (код %d)" % result
		return {"ok": false, "error": explanation, "status": status}
	if status != 200:
		return {"ok": false, "error": "Сервер вернул HTTP %d" % status, "status": status}
	var body: PackedByteArray = response[3]
	var parser := JSON.new()
	if parser.parse(body.get_string_from_utf8()) != OK:
		return {"ok": false, "error": "Некорректный JSON в ответе сервера", "status": status}
	return {"ok": true, "data": parser.data, "status": status}
