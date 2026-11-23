extends RefCounted
## One contract for data received over HTTP and loaded from disk.

static func valid(data: Variant) -> bool:
	if not data is Dictionary:
		return false
	if data.get("schema_version") != 1 or not data.get("generated_at") is String:
		return false
	if not data.get("entries") is Array or data["entries"].size() > 100:
		return false
	if data.has("revision") and (not _integer(data["revision"]) or float(data["revision"]) < 0):
		return false
	if data.has("live_updates") and not data["live_updates"] is bool:
		return false
	var seen: Dictionary = {}
	var previous_score: float = INF
	for i in range(data["entries"].size()):
		var entry: Variant = data["entries"][i]
		if not entry is Dictionary:
			return false
		if not _integer(entry.get("rank")) or int(entry["rank"]) != i + 1:
			return false
		if not entry.get("player_id") is String or entry["player_id"].is_empty():
			return false
		if seen.has(entry["player_id"]):
			return false
		seen[entry["player_id"]] = true
		if not entry.get("name") is String or entry["name"].is_empty() or entry["name"].length() > 80:
			return false
		if not _integer(entry.get("score")) or float(entry["score"]) < 0:
			return false
		if float(entry["score"]) > previous_score:
			return false
		previous_score = float(entry["score"])
	return true

static func _integer(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floor(float(value))
