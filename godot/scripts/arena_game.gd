extends Control
## ARENA ZERO — autonomous 2D combat simulation with a cached online leaderboard.

const ApiClient = preload("res://scripts/api_client.gd")
const CacheStore = preload("res://scripts/cache_store.gd")
const Repository = preload("res://scripts/leaderboard_repository.gd")

const BOT_COUNT := 12
const ARENA := Rect2(34.0, 92.0, 900.0, 570.0)
const HUD_X := 948.0
const HUD_WIDTH := 298.0
const BOT_RADIUS := 13.0
const EVENT_NAMES := ["ДВОЙНЫЕ ОЧКИ", "БЕШЕНЫЙ ТЕМП", "ОРБИТАЛЬНЫЙ УДАР", "ОХОТА ЗА ЛИДЕРОМ", "АПТЕЧКИ НА АРЕНЕ"]
const WALLS: Array[Rect2] = [
	Rect2(210.0, 220.0, 118.0, 20.0),
	Rect2(425.0, 140.0, 20.0, 94.0),
	Rect2(670.0, 246.0, 128.0, 20.0),
	Rect2(300.0, 442.0, 20.0, 95.0),
	Rect2(560.0, 500.0, 120.0, 20.0),
	Rect2(795.0, 410.0, 20.0, 90.0)
]

var rng := RandomNumberGenerator.new()
var bots: Array[Dictionary] = []
var bullets: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var feed: Array[String] = []
var elapsed := 0.0
var event_timer := 10.0
var event_left := 0.0
var event_index := -1
var orbital_strike_position := Vector2.ZERO
var events_enabled := true
var paused := false
var speed := 1.0
var total_kills := 0
var round_number := 1
var champion := ""
var flash := 0.0
var arena_font: Font
var settings_open := false
var paused_before_settings := false
var show_health_bars := true
var show_player_names := true
var show_particles := true

# Variant 24: online data is requested through Repository, never directly by the UI.
var api_client: Node
var repository: Node
var online_leaderboard: Dictionary = {}
var online_player_roster: Array[Dictionary] = []
var online_leaderboard_open := false
var online_status := "Подключаемся к серверу…"
var online_source := "Нет данных"
var online_stale := false
var online_refresh_timer := 8.0
var online_refresh_interval := 8.0
var online_last_error := ""

func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	grab_focus()
	rng.randomize()
	arena_font = ThemeDB.fallback_font
	AudioManager.start_music()
	_setup_repository()
	_reset_match()
	set_process(true)
	queue_redraw()

func _setup_repository() -> void:
	api_client = ApiClient.new()
	add_child(api_client)
	repository = Repository.new()
	repository.api = api_client
	add_child(repository)
	repository.data_ready.connect(_on_online_data)
	repository.state_changed.connect(_on_online_state)
	repository.request_finished.connect(_on_online_request_finished)
	# The one-file launcher passes a persistent cache path outside the EXE temp folder.
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--cache-path="):
			repository.cache = CacheStore.new(arg.trim_prefix("--cache-path="))
		elif arg.begins_with("--api-url="):
			api_client.base_url = arg.trim_prefix("--api-url=").trim_suffix("/")
	# First call emits the cache synchronously (when present), then refreshes via HTTP.
	repository.get_top()

func _on_online_data(data: Dictionary, source: String, stale: bool) -> void:
	# Older local caches may contain only ten rows. Complete the demo roster to twelve
	# immediately; the following background response replaces fallback rows with server data.
	online_leaderboard = _complete_top12(data)
	# Keep the current server ordering and identity data for the next match reset.
	var entries: Array = online_leaderboard.get("entries", [])
	var refreshed_roster: Array[Dictionary] = []
	for entry_variant in entries:
		var candidate: Dictionary = entry_variant
		refreshed_roster.append(candidate.duplicate(true))
	online_player_roster = refreshed_roster
	for i in range(bots.size()):
		var bot: Dictionary = bots[i]
		for entry_variant in entries:
			var entry: Dictionary = entry_variant
			if str(entry.get("player_id", "")) == str(bot.get("player_id", "")):
				bot.name = str(entry.get("name", bot.name))
				bot.score = int(entry.get("score", bot.score))
				bot.kills = int(entry.get("kills", bot.kills))
				bot.deaths = int(entry.get("deaths", bot.deaths))
				break
		bots[i] = bot
	online_source = source
	online_stale = stale
	online_last_error = ""
	queue_redraw()

func _complete_top12(data: Dictionary) -> Dictionary:
	var completed := data.duplicate(true)
	var entries: Array = completed.get("entries", []).duplicate(true)
	var known: Dictionary = {}
	for item_variant in entries:
		var item: Dictionary = item_variant
		known[str(item.get("player_id", ""))] = true
	var fallback_players: Array[Dictionary] = [
		{"player_id": "p01", "name": "Aurora", "score": 1850},
		{"player_id": "p02", "name": "Vector", "score": 1720},
		{"player_id": "p03", "name": "Pixel", "score": 1640},
		{"player_id": "p04", "name": "Nova", "score": 1580},
		{"player_id": "p05", "name": "Orbit", "score": 1490},
		{"player_id": "p06", "name": "Echo", "score": 1430},
		{"player_id": "p07", "name": "Quartz", "score": 1360},
		{"player_id": "p08", "name": "Comet", "score": 1280},
		{"player_id": "p09", "name": "Flux", "score": 1190},
		{"player_id": "p10", "name": "Atlas", "score": 1100},
		{"player_id": "p11", "name": "Raven", "score": 1040},
		{"player_id": "p12", "name": "Blaze", "score": 980}
	]
	for fallback in fallback_players:
		if entries.size() >= BOT_COUNT:
			break
		if not known.has(str(fallback.player_id)):
			var placeholder := fallback.duplicate(true)
			placeholder["score"] = 0
			placeholder["kills"] = 0
			placeholder["deaths"] = 0
			placeholder["rank"] = entries.size() + 1
			entries.append(placeholder)
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("score", 0)) == int(b.get("score", 0)):
			return str(a.get("player_id", "")) < str(b.get("player_id", ""))
		return int(a.get("score", 0)) > int(b.get("score", 0))
	)
	for i in range(entries.size()):
		entries[i]["rank"] = i + 1
	completed["entries"] = entries.slice(0, BOT_COUNT)
	return completed

func _on_online_state(message: String) -> void:
	online_status = message
	if message.to_lower().contains("ошиб") or message.to_lower().contains("таймаут") or message.to_lower().contains("недоступ"):
		online_last_error = message
	queue_redraw()

func _on_online_request_finished(success: bool, message: String) -> void:
	online_status = message
	if not success:
		online_last_error = message
	online_refresh_timer = online_refresh_interval
	queue_redraw()

func _request_online_leaderboard() -> void:
	if repository == null:
		return
	if repository.in_flight:
		online_status = "Запрос уже выполняется…"
		return
	online_status = "Проверяем локальный кеш и обновляем с сервера…"
	repository.get_top()
	online_refresh_timer = online_refresh_interval

func _toggle_online_leaderboard() -> void:
	AudioManager.play_sfx("ui_click", -13.0)
	online_leaderboard_open = not online_leaderboard_open
	if online_leaderboard_open and repository != null and not repository.in_flight:
		_request_online_leaderboard()
	queue_redraw()

func _reset_match() -> void:
	bots.clear()
	bullets.clear()
	particles.clear()
	feed.clear()
	elapsed = 0.0
	event_timer = 8.0
	event_left = 0.0
	event_index = -1
	orbital_strike_position = Vector2.ZERO
	total_kills = 0
	champion = ""
	var entries: Array = online_player_roster if not online_player_roster.is_empty() else online_leaderboard.get("entries", [])
	for i in range(BOT_COUNT):
		var hue := fposmod(float(i) * 0.61803398875, 1.0)
		var bot_color := Color.from_hsv(hue, 0.76, 1.0)
		var spawn := _random_spawn_position()
		var identity: Dictionary = entries[i] if i < entries.size() else {}
		bots.append({
			"id": i,
			"player_id": str(identity.get("player_id", "p%02d" % (i + 1))),
			"name": str(identity.get("name", "BOT-%02d" % (i + 1))),
			"pos": spawn,
			"vel": Vector2.ZERO,
			"hp": 100.0,
			"score": int(identity.get("score", 0)),
			"kills": int(identity.get("kills", 0)),
			"deaths": int(identity.get("deaths", 0)),
			"alive": true,
			"fire": rng.randf_range(0.2, 1.5),
			"respawn": 0.0,
			"color": bot_color,
			"angle": rng.randf_range(-PI, PI),
			"streak": 0
		})
	queue_redraw()

func _random_spawn_position() -> Vector2:
	for attempt in range(120):
		var candidate := Vector2(
			rng.randf_range(ARENA.position.x + 28.0, ARENA.end.x - 28.0),
			rng.randf_range(ARENA.position.y + 28.0, ARENA.end.y - 28.0)
		)
		if not _point_hits_wall(candidate, BOT_RADIUS + 4.0):
			return candidate
	return ARENA.position + ARENA.size * 0.5

func _process(delta: float) -> void:
	_process_online_refresh(delta)
	if paused:
		queue_redraw()
		return
	var dt := delta * speed
	elapsed += dt
	flash = maxf(0.0, flash - dt)
	if events_enabled:
		if event_left > 0.0:
			event_left -= dt
			if event_left <= 0.0:
				event_index = -1
		else:
			event_timer -= dt
			if event_timer <= 0.0:
				_start_random_event()
	else:
		event_index = -1
		event_left = 0.0
	_update_bots(dt)
	_update_bullets(dt)
	_update_particles(dt)
	_check_winner()
	queue_redraw()

func _process_online_refresh(delta: float) -> void:
	if repository == null or repository.in_flight:
		return
	online_refresh_timer -= delta
	if online_refresh_timer <= 0.0:
		_request_online_leaderboard()

func _update_bots(dt: float) -> void:
	for i in range(bots.size()):
		var b: Dictionary = bots[i]
		if not b.alive:
			b.respawn -= dt
			if b.respawn <= 0.0:
				AudioManager.play_sfx("respawn", -16.0, rng.randf_range(0.96, 1.04))
				b.alive = true
				b.hp = 100.0
				b.pos = _random_spawn_position()
				b.fire = rng.randf_range(0.5, 1.2)
			bots[i] = b
			continue
		var target_id := _find_target(i)
		if target_id < 0:
			continue
		var target: Dictionary = bots[target_id]
		var to_target: Vector2 = target.pos - b.pos
		var distance := to_target.length()
		if distance > 0.01:
			b.angle = to_target.angle()
		var desired := Vector2.ZERO
		if distance > 170.0:
			desired = to_target.normalized()
		elif distance < 95.0:
			desired = -to_target.normalized() * 0.65
		else:
			desired = Vector2(-to_target.y, to_target.x).normalized() * 0.45
		desired = desired.rotated(sin(elapsed * 1.7 + float(i)) * 0.16)
		desired += _wall_avoidance(b.pos) * 0.9
		if desired.length() > 1.0:
			desired = desired.normalized()
		var move_speed := 72.0 if event_index != 1 else 112.0
		b.vel = b.vel.lerp(desired * move_speed, minf(1.0, dt * 3.2))
		b.pos = _move_with_wall_collision(b.pos, b.vel * dt)
		b.pos.x = clampf(b.pos.x, ARENA.position.x + BOT_RADIUS, ARENA.end.x - BOT_RADIUS)
		b.pos.y = clampf(b.pos.y, ARENA.position.y + BOT_RADIUS, ARENA.end.y - BOT_RADIUS)
		b.fire -= dt
		var fire_delay := 0.45 if event_index == 1 else 0.95
		if b.fire <= 0.0 and distance < 440.0 and not _segment_hits_wall(b.pos, target.pos):
			_fire(i, target_id)
			b.fire = rng.randf_range(fire_delay, fire_delay * 1.8)
		bots[i] = b

func _closest_point_on_rect(rect: Rect2, point: Vector2) -> Vector2:
	# Godot 4.5 Rect2 does not expose a nearest-point helper.
	return Vector2(
		clampf(point.x, rect.position.x, rect.end.x),
		clampf(point.y, rect.position.y, rect.end.y)
	)

func _wall_avoidance(point: Vector2) -> Vector2:
	var result := Vector2.ZERO
	for wall in WALLS:
		var avoidance_rect: Rect2 = wall.grow(BOT_RADIUS + 26.0)
		var closest: Vector2 = _closest_point_on_rect(avoidance_rect, point)
		var away: Vector2 = point - closest
		var distance: float = away.length()
		if distance <= 0.01:
			# The bot is already inside the avoidance margin: push it toward
			# the nearest opening instead of producing a zero-length vector.
			var left_distance: float = absf(point.x - avoidance_rect.position.x)
			var right_distance: float = absf(avoidance_rect.end.x - point.x)
			var top_distance: float = absf(point.y - avoidance_rect.position.y)
			var bottom_distance: float = absf(avoidance_rect.end.y - point.y)
			var nearest_edge: float = minf(minf(left_distance, right_distance), minf(top_distance, bottom_distance))
			if nearest_edge <= left_distance:
				away = Vector2.LEFT
			elif nearest_edge <= right_distance:
				away = Vector2.RIGHT
			elif nearest_edge <= top_distance:
				away = Vector2.UP
			else:
				away = Vector2.DOWN
			distance = 0.0
		if distance < 48.0:
			result += away.normalized() * (1.0 - distance / 48.0)
	return result

func _move_with_wall_collision(origin: Vector2, motion: Vector2) -> Vector2:
	var target := origin + motion
	if not _point_hits_wall(target, BOT_RADIUS):
		return target
	var x_slide := Vector2(target.x, origin.y)
	var y_slide := Vector2(origin.x, target.y)
	var result := origin
	if not _point_hits_wall(x_slide, BOT_RADIUS):
		result.x = x_slide.x
	if not _point_hits_wall(Vector2(result.x, y_slide.y), BOT_RADIUS):
		result.y = y_slide.y
	return result

func _point_hits_wall(point: Vector2, padding: float = 0.0) -> bool:
	for wall in WALLS:
		if wall.grow(padding).has_point(point):
			return true
	return false

func _segment_hits_wall(from_point: Vector2, to_point: Vector2) -> bool:
	for wall in WALLS:
		var expanded := wall.grow(2.0)
		for step in range(1, 7):
			if expanded.has_point(from_point.lerp(to_point, float(step) / 6.0)):
				return true
	return false

func _find_target(owner_id: int) -> int:
	var owner: Dictionary = bots[owner_id]
	var best := -1
	var best_dist := INF
	for j in range(bots.size()):
		if j == owner_id or not bots[j].alive:
			continue
		var d: float = owner.pos.distance_squared_to(bots[j].pos)
		if d < best_dist:
			best_dist = d
			best = j
	return best

func _fire(owner_id: int, target_id: int) -> void:
	var owner: Dictionary = bots[owner_id]
	var target: Dictionary = bots[target_id]
	var direction: Vector2 = (target.pos - owner.pos).normalized().rotated(rng.randf_range(-0.11, 0.11))
	bullets.append({"pos": owner.pos + direction * 16.0, "vel": direction * 410.0, "owner": owner_id, "target": target_id, "life": 1.2, "damage": rng.randf_range(18.0, 28.0), "color": owner.color})
	AudioManager.play_sfx("shot", -17.0, rng.randf_range(0.93, 1.07))
	_spawn_particles(owner.pos + direction * 15.0, owner.color, 2)

func _update_bullets(dt: float) -> void:
	for n in range(bullets.size() - 1, -1, -1):
		var shot: Dictionary = bullets[n]
		var old_pos: Vector2 = shot.pos
		shot.pos += shot.vel * dt
		shot.life -= dt
		if _segment_hits_wall(old_pos, shot.pos):
			bullets.remove_at(n)
			continue
		var target_id: int = int(shot.target)
		if target_id >= 0 and target_id < bots.size() and bots[target_id].alive and shot.pos.distance_to(bots[target_id].pos) < BOT_RADIUS + 2.0:
			var target: Dictionary = bots[target_id]
			target.hp -= float(shot.damage)
			AudioManager.play_sfx("hit", -14.0, rng.randf_range(0.94, 1.08))
			_spawn_particles(shot.pos, target.color, 5)
			bots[target_id] = target
			if target.hp <= 0.0:
				_kill(int(shot.owner), target_id)
			bullets.remove_at(n)
		elif shot.life <= 0.0 or not ARENA.grow(20.0).has_point(shot.pos):
			bullets.remove_at(n)
		else:
			bullets[n] = shot

func _kill(killer_id: int, victim_id: int) -> void:
	if killer_id < 0 or killer_id >= bots.size() or not bots[victim_id].alive:
		return
	var killer: Dictionary = bots[killer_id]
	var victim: Dictionary = bots[victim_id]
	AudioManager.play_sfx("elimination", -8.0, rng.randf_range(0.94, 1.06))
	victim.alive = false
	victim.hp = 0.0
	victim.respawn = rng.randf_range(2.0, 4.0)
	victim.deaths += 1
	killer.kills += 1
	killer.streak += 1
	var points := 100
	if event_index == 0:
		points *= 2
	if event_index == 3 and victim_id == _leader_id():
		points += 150
	killer.score += points
	bots[killer_id] = killer
	# Persist each kill against the server-side player IDs; refresh is asynchronous.
	call_deferred("_submit_kill_to_server", str(killer.get("player_id", "")), str(victim.get("player_id", "")), points)
	bots[victim_id] = victim
	total_kills += 1
	_add_kill_feed("%s УБИЛ %s  +%d" % [killer.name, victim.name, points])
	_spawn_particles(victim.pos, victim.color, 22)
	flash = 0.12

func _submit_kill_to_server(killer_player_id: String, victim_player_id: String, points: int) -> void:
	if api_client == null or killer_player_id.is_empty() or victim_player_id.is_empty():
		return
	await api_client.submit_kill(killer_player_id, victim_player_id, points)
	# Refresh through Repository only after the server has committed the kill transaction.
	if repository != null:
		repository.get_top(true)

func _start_random_event() -> void:
	event_index = rng.randi_range(0, EVENT_NAMES.size() - 1)
	event_left = 10.0 if event_index != 2 else 4.0
	event_timer = rng.randf_range(17.0, 27.0)
	_add_kill_feed("СЛУЧАЙНОЕ СОБЫТИЕ: %s" % EVENT_NAMES[event_index])
	AudioManager.play_sfx("event", -10.0, rng.randf_range(0.96, 1.04))
	if event_index == 4:
		for i in range(bots.size()):
			if bots[i].alive:
				var healed: Dictionary = bots[i]
				healed.hp = minf(100.0, float(healed.hp) + 35.0)
				bots[i] = healed
	if event_index == 2:
		var strike := Vector2(rng.randf_range(ARENA.position.x + 70.0, ARENA.end.x - 70.0), rng.randf_range(ARENA.position.y + 70.0, ARENA.end.y - 70.0))
		orbital_strike_position = strike
		_spawn_particles(strike, Color("ffb347"), 42)
		AudioManager.play_sfx("orbital", -8.0, rng.randf_range(0.96, 1.04))
		for i in range(bots.size()):
			if bots[i].alive and bots[i].pos.distance_to(strike) < 115.0:
				var b: Dictionary = bots[i]
				b.hp -= 48.0
				bots[i] = b
				if b.hp <= 0.0:
					var killer := _nearest_alive(strike, i)
					if killer >= 0:
						_kill(killer, i)
					else:
						b.alive = false
						b.respawn = 3.0
						b.deaths += 1
						bots[i] = b

func _nearest_alive(point: Vector2, excluded: int) -> int:
	var best := -1
	var distance := INF
	for i in range(bots.size()):
		if i == excluded or not bots[i].alive:
			continue
		var d: float = point.distance_squared_to(bots[i].pos)
		if d < distance:
			distance = d
			best = i
	return best

func _leader_id() -> int:
	var ranked := _ranked_bots()
	return int(ranked[0].id) if not ranked.is_empty() else -1

func _ranked_bots() -> Array[Dictionary]:
	var ranked: Array[Dictionary] = []
	for bot in bots:
		ranked.append(bot)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.score) == int(b.score):
			if int(a.kills) == int(b.kills):
				return int(a.id) < int(b.id)
			return int(a.kills) > int(b.kills)
		return int(a.score) > int(b.score)
	)
	return ranked

func _check_winner() -> void:
	if total_kills > 0 and total_kills % 25 == 0 and champion == "":
		champion = str(bots[_leader_id()].name)
	if elapsed > 180.0:
		round_number += 1
		_reset_match()

func _spawn_particles(at: Vector2, color: Color, amount: int) -> void:
	if not show_particles:
		return
	for i in range(amount):
		var angle := rng.randf_range(-PI, PI)
		var velocity := Vector2.RIGHT.rotated(angle) * rng.randf_range(35.0, 180.0)
		particles.append({"pos": at, "vel": velocity, "life": rng.randf_range(0.22, 0.75), "max": 0.75, "color": color, "size": rng.randf_range(1.5, 4.0)})

func _update_particles(dt: float) -> void:
	for i in range(particles.size() - 1, -1, -1):
		var p: Dictionary = particles[i]
		p.pos += p.vel * dt
		p.vel *= 0.92
		p.life -= dt
		if p.life <= 0.0:
			particles.remove_at(i)
		else:
			particles[i] = p

func _add_kill_feed(message: String) -> void:
	feed.push_front(message)
	while feed.size() > 6:
		feed.pop_back()

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("070b15"))
	_draw_header()
	_draw_arena()
	_draw_bots()
	_draw_bullets()
	_draw_particles()
	_draw_hud()
	if paused and not settings_open:
		draw_rect(ARENA, Color(0.02, 0.04, 0.08, 0.58))
		_draw_text(Vector2(ARENA.position.x + 365.0, ARENA.position.y + 280.0), "ПАУЗА", 38, Color("ffffff"))
	if settings_open:
		_draw_settings_overlay()
	if online_leaderboard_open:
		_draw_online_leaderboard()

func _draw_header() -> void:
	draw_rect(Rect2(0.0, 0.0, size.x, 74.0), Color("0b1322"))
	draw_rect(Rect2(0.0, 72.0, size.x, 2.0), Color("31c7d8"))
	draw_rect(Rect2(0.0, 74.0, size.x, 1.0), Color("263b59"))
	_draw_text(Vector2(34.0, 47.0), "ARENA ZERO", 25, Color("f3f8ff"))
	_draw_header_chip(Rect2(680.0, 18.0, 118.0, 38.0), "РАУНД", "%02d" % round_number, Color("55c7ff"))
	_draw_header_chip(Rect2(810.0, 18.0, 132.0, 38.0), "ВРЕМЯ", _time_string(elapsed), Color("64e6c1"))
	_draw_header_chip(Rect2(954.0, 18.0, 108.0, 38.0), "СКОРОСТЬ", "x%.0f" % speed, Color("ffc857"))
	var state_text := "НАСТРОЙКИ" if settings_open else ("ПАУЗА" if paused else "LIVE")
	var state_color := Color("ffbd69") if paused or settings_open else Color("55e6a5")
	draw_rect(Rect2(1080.0, 23.0, 166.0, 28.0), Color(state_color, 0.12))
	draw_circle(Vector2(1094.0, 37.0), 4.0, state_color)
	_draw_text(Vector2(1105.0, 41.0), state_text, 11, state_color)

func _draw_header_chip(rect: Rect2, caption: String, value: String, accent: Color) -> void:
	draw_rect(rect, Color("111f32"))
	draw_rect(Rect2(rect.position.x, rect.position.y, 3.0, rect.size.y), accent)
	_draw_text(rect.position + Vector2(12.0, 13.0), caption, 8, Color("7188a7"))
	_draw_text(rect.position + Vector2(12.0, 29.0), value, 13, Color("edf5ff"))

func _draw_arena() -> void:
	# Minimal battlefield: only a calm two-tone gradient, a clean perimeter and a few walls.
	_draw_gradient_rect(ARENA, Color("203750"), Color("0b1424"), 72)
	draw_rect(ARENA, Color("526b86"), false, 2.0)
	for wall in WALLS:
		_draw_wall(wall)
	# Gameplay warning for the orbital-strike event is kept separate from the static background.
	if event_index == 2 and event_left > 0.0:
		var pulse: float = 1.0 + absf(sin(elapsed * 8.0)) * 0.25
		draw_circle(orbital_strike_position, 115.0 * pulse, Color(1.0, 0.35, 0.15, 0.12), false, 4.0)
		draw_circle(orbital_strike_position, 12.0, Color("ff6d4f"))

func _draw_gradient_rect(rect: Rect2, top_color: Color, bottom_color: Color, steps: int = 48) -> void:
	var count: int = maxi(1, steps)
	var strip_height: float = rect.size.y / float(count)
	for i in range(count):
		var amount: float = float(i) / float(maxi(1, count - 1))
		var strip_color: Color = top_color.lerp(bottom_color, amount)
		var strip := Rect2(rect.position.x, rect.position.y + float(i) * strip_height, rect.size.x, strip_height + 1.0)
		draw_rect(strip, strip_color)

func _draw_wall(rect: Rect2) -> void:
	# Simple solid wall with a restrained vertical gradient, no panels or decorative marks.
	draw_rect(rect.grow(2.0), Color(0.01, 0.02, 0.04, 0.22))
	_draw_gradient_rect(rect, Color("66809b"), Color("2d455f"), 10)
	draw_rect(rect, Color("8298af"), false, 1.0)

func _draw_bots() -> void:
	var ranked := _ranked_bots()
	var places: Dictionary = {}
	for i in range(mini(3, ranked.size())):
		places[int(ranked[i].id)] = i + 1
	for b in bots:
		if not b.alive:
			continue
		var p: Vector2 = b.pos
		var color: Color = b.color
		# Coloured glow, shadow, armour ring and directional blade.
		draw_circle(p, 23.0, Color(color, 0.045))
		draw_circle(p, 16.0, Color(color, 0.10))
		draw_circle(p + Vector2(0.0, 6.0), 12.0, Color(0.0, 0.0, 0.0, 0.48))
		draw_arc(p, 14.0, 0.0, TAU, 28, Color(color, 0.88), 2.0)
		draw_line(p, p + Vector2.RIGHT.rotated(float(b.angle)) * 20.0, Color("f7fbff"), 3.0)
		draw_circle(p, 9.0, color)
		draw_circle(p, 4.0, Color("ffffff"))
		if show_health_bars:
			var hp_ratio := clampf(float(b.hp) / 100.0, 0.0, 1.0)
			draw_rect(Rect2(p.x - 14.0, p.y - 23.0, 28.0, 4.0), Color("26364b"))
			draw_rect(Rect2(p.x - 14.0, p.y - 23.0, 28.0 * hp_ratio, 4.0), Color("64e6a5") if hp_ratio > 0.35 else Color("ff667d"))
		if show_player_names:
			var tag := Rect2(p.x - 24.0, p.y + 16.0, 48.0, 13.0)
			draw_rect(tag, Color(0.03, 0.07, 0.12, 0.82))
			_draw_text(Vector2(p.x - 20.0, p.y + 26.0), str(b.name), 8, color.lightened(0.22))
		if places.has(int(b.id)):
			_draw_place_marker(p, int(places[int(b.id)]))

func _draw_place_marker(pos: Vector2, place: int) -> void:
	var gold := Color("ffd35f")
	var silver := Color("d8e2ec")
	var bronze := Color("d99565")
	var crown_color: Color = gold if place == 1 else (silver if place == 2 else bronze)
	var scale: float = 1.15 if place == 1 else (1.0 if place == 2 else 0.92)
	_draw_crown(pos + Vector2(0.0, -36.0), crown_color, scale)

func _draw_crown(center: Vector2, color: Color, scale: float = 1.0) -> void:
	var points := PackedVector2Array([
		center + Vector2(-11.0, 5.0) * scale,
		center + Vector2(-10.0, -5.0) * scale,
		center + Vector2(-4.5, -1.0) * scale,
		center + Vector2(0.0, -10.0) * scale,
		center + Vector2(4.5, -1.0) * scale,
		center + Vector2(10.0, -5.0) * scale,
		center + Vector2(11.0, 5.0) * scale
	])
	draw_colored_polygon(points, color)
	draw_line(center + Vector2(-11.0, 6.0) * scale, center + Vector2(11.0, 6.0) * scale, color.lightened(0.22), 2.0)
	draw_circle(center + Vector2(0.0, -8.0) * scale, 1.4 * scale, Color("fff5d7"))

func _draw_bullets() -> void:
	for shot in bullets:
		var p: Vector2 = shot.pos
		var tail: Vector2 = p - shot.vel.normalized() * 10.0
		var bullet_color: Color = shot.color
		draw_line(tail, p, Color(bullet_color, 0.38), 5.0)
		draw_line(tail, p, Color("ffedb5"), 1.8)
		draw_circle(p, 2.5, Color("fff4c7"))

func _draw_particles() -> void:
	for p in particles:
		var alpha: float = clampf(float(p.life) / float(p.max), 0.0, 1.0)
		var c: Color = p.color
		c.a = alpha
		draw_circle(p.pos, float(p.size) * alpha, c)

func _draw_hud() -> void:
	var alive := 0
	for b in bots:
		if b.alive:
			alive += 1
	var panel := Rect2(HUD_X, 92.0, HUD_WIDTH, 570.0)
	draw_rect(panel, Color("0d1727"))
	draw_rect(panel, Color("27445f"), false, 1.0)
	draw_rect(Rect2(HUD_X, 92.0, HUD_WIDTH, 3.0), Color("36c4d5"))
	_draw_text(Vector2(HUD_X + 18.0, 119.0), "БИТВА В РЕАЛЬНОМ ВРЕМЕНИ", 11, Color("9bb2cf"))
	_draw_stat_card(Rect2(HUD_X + 16.0, 132.0, 126.0, 54.0), "%02d" % alive, "БОЙЦОВ В ЖИВЫХ", Color("64e6c1"))
	_draw_stat_card(Rect2(HUD_X + 150.0, 132.0, 132.0, 54.0), "%03d" % total_kills, "ВСЕГО УБИЙСТВ", Color("ffbd69"))
	_draw_text(Vector2(HUD_X + 18.0, 211.0), "ТАБЛИЦА ЛИДЕРОВ", 13, Color("f1f5ff"))
	_draw_text(Vector2(HUD_X + 242.0, 211.0), "ОЧКИ", 8, Color("7188a7"))
	var ranked := _ranked_bots()
	for i in range(mini(8, ranked.size())):
		var b: Dictionary = ranked[i]
		if i < 3:
			var podium_colors := [Color("ffc857"), Color("c7d4e3"), Color("d99565")]
			var c: Color = podium_colors[i]
			var row := Rect2(HUD_X + 14.0, 222.0 + float(i) * 36.0, HUD_WIDTH - 28.0, 31.0)
			draw_rect(row, Color(c, 0.12))
			draw_rect(Rect2(row.position.x, row.position.y, 3.0, row.size.y), c)
			draw_rect(row, Color(c, 0.42), false, 1.0)
			_draw_medal(Vector2(HUD_X + 34.0, row.position.y + 15.5), i + 1, c)
			_draw_text(Vector2(HUD_X + 53.0, row.position.y + 20.0), str(b.name), 11, Color("f5f8ff"))
			if i == 0:
				_draw_text(Vector2(HUD_X + 137.0, row.position.y + 20.0), "ЛИДЕР", 7, c)
			_draw_text(Vector2(HUD_X + 222.0, row.position.y + 20.0), str(b.score), 11, c)
		else:
			var y := 340.0 + float(i - 3) * 17.0
			if i % 2 == 0:
				draw_rect(Rect2(HUD_X + 15.0, y - 13.0, HUD_WIDTH - 30.0, 16.0), Color("111f31"))
			_draw_text(Vector2(HUD_X + 26.0, y), "%02d" % (i + 1), 9, Color("6f88a7"))
			_draw_text(Vector2(HUD_X + 53.0, y), str(b.name), 10, Color("c5d3e5"))
			_draw_text(Vector2(HUD_X + 222.0, y), str(b.score), 10, Color("8ed9bd"))
	draw_line(Vector2(HUD_X + 16.0, 425.0), Vector2(HUD_X + HUD_WIDTH - 16.0, 425.0), Color("253b54"), 1.0)
	_draw_text(Vector2(HUD_X + 18.0, 447.0), "ЛЕНТА УБИЙСТВ", 10, Color("9bb2cf"))
	for i in range(mini(feed.size(), 6)):
		var row_y := 469.0 + float(i) * 22.0
		if i == 0:
			draw_rect(Rect2(HUD_X + 14.0, row_y - 14.0, HUD_WIDTH - 28.0, 19.0), Color(0.95, 0.55, 0.20, 0.10))
		_draw_text(Vector2(HUD_X + 20.0, row_y), feed[i], 8, Color("ffcf87") if i == 0 else Color("91a7c1"))
	var audio_label := "ВЫКЛ" if AudioManager.is_muted() else "ВКЛ"
	_draw_text(Vector2(HUD_X + 18.0, 611.0), "FPS  %d   ·   ЗВУК %s [M]" % [Engine.get_frames_per_second(), audio_label], 9, Color("7088a7"))
	_draw_button(Rect2(HUD_X + 14.0, 630.0, 80.0, 24.0), "ПАУЗА", paused, Color("55c7ff"))
	_draw_button(Rect2(HUD_X + 100.0, 630.0, 86.0, 24.0), "СКОРОСТЬ", false, Color("ffc857"))
	_draw_button(Rect2(HUD_X + 192.0, 630.0, 92.0, 24.0), "СБРОС", false, Color("ff7b85"))
	var event_text := "СЛЕДУЮЩЕЕ СОБЫТИЕ ЧЕРЕЗ %02dС" % int(maxf(0.0, event_timer))
	if not events_enabled:
		event_text = "СЛУЧАЙНЫЕ СОБЫТИЯ ВЫКЛЮЧЕНЫ"
	elif event_index >= 0:
		event_text = "%s  ·  %02dС" % [EVENT_NAMES[event_index], int(maxf(0.0, event_left))]
	# Show the event state explicitly: it was previously calculated but never drawn.
	var event_color := Color("f2c77d") if event_index >= 0 else Color("8aa6bd")
	_draw_text(Vector2(44.0, 675.0), event_text, 8, event_color)
	# Quiet blue-teal action button: one copy in the lower footer, away from the LIVE chip.
	var world_button := Rect2(44.0, 682.0, 890.0, 28.0)
	var button_fill := Color("1b3a49") if not online_leaderboard_open else Color("285565")
	var button_border := Color("5d91a1") if not online_leaderboard_open else Color("80b6c1")
	draw_rect(world_button, button_fill, true)
	draw_rect(world_button, button_border, false, 1.0, true)
	_draw_text(Vector2(ARENA.position.x + 340.0, 701.0), "МИРОВОЙ РЕЙТИНГ  ·  TOP 12  ·  [L]", 11, Color("c6e7eb"))

func _draw_online_leaderboard() -> void:
	# The match continues behind this screen; network work never blocks drawing or simulation.
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.015, 0.025, 0.045, 0.82))
	var panel := Rect2(220.0, 88.0, 840.0, 544.0)
	draw_rect(panel.grow(5.0), Color(0.12, 0.78, 0.84, 0.08))
	draw_rect(panel, Color("0e1a2b"))
	draw_rect(panel, Color("3b7188"), false, 1.5)
	draw_rect(Rect2(panel.position.x, panel.position.y, panel.size.x, 4.0), Color("35c6d4"))
	_draw_text(Vector2(252.0, 132.0), "МИРОВОЙ РЕЙТИНГ", 24, Color("f2f7ff"))
	_draw_text(Vector2(254.0, 155.0), "СЕРВЕРНЫЕ ДАННЫЕ  /  REPOSITORY PATTERN  /  ВАРИАНТ 24", 9, Color("7e9ab8"))

	var source_color := Color("64e6c1") if online_source == "server" else Color("b5a5ff")
	if online_stale:
		source_color = Color("f5cf81")
	var source_text := "СЕРВЕР" if online_source == "server" else ("УСТАРЕВШИЙ КЕШ" if online_stale else ("ЛОКАЛЬНЫЙ КЕШ" if online_source == "cache" else "НЕТ ДАННЫХ"))
	_draw_button(Rect2(835.0, 111.0, 190.0, 30.0), source_text, true, source_color)
	var revision := int(online_leaderboard.get("revision", 0))
	_draw_text(Vector2(850.0, 165.0), "ВЕРСИЯ  #%04d" % revision, 10, Color("91a9c5"))

	_draw_text(Vector2(264.0, 205.0), "МЕСТО", 9, Color("728ba8"))
	_draw_text(Vector2(350.0, 205.0), "ИГРОК", 9, Color("728ba8"))
	_draw_text(Vector2(820.0, 205.0), "УБИЙСТВА", 9, Color("728ba8"))
	_draw_text(Vector2(948.0, 205.0), "ОЧКИ", 9, Color("728ba8"))
	draw_line(Vector2(252.0, 215.0), Vector2(1028.0, 215.0), Color("2b4059"), 1.0)

	var entries: Array = online_leaderboard.get("entries", [])
	if entries.is_empty():
		_draw_text(Vector2(278.0, 290.0), "Сохранённой таблицы пока нет", 19, Color("dce7f5"))
		_draw_text(Vector2(278.0, 320.0), "Запустите сервер или нажмите «Обновить».", 12, Color("8ba2bd"))
	else:
		for i in range(mini(12, entries.size())):
			var entry: Dictionary = entries[i]
			var y := 222.0 + float(i) * 27.0
			if i < 3:
				var podium := [Color("ffc857"), Color("c7d4e3"), Color("d99565")]
				var accent: Color = podium[i]
				draw_rect(Rect2(252.0, y, 776.0, 24.0), Color(accent, 0.10))
				draw_rect(Rect2(252.0, y, 3.0, 27.0), accent)
				_draw_medal(Vector2(286.0, y + 12.0), i + 1, accent)
				_draw_text(Vector2(350.0, y + 17.0), str(entry.get("name", "Игрок")), 12, Color("f0f5fc"))
				_draw_text(Vector2(850.0, y + 17.0), str(entry.get("kills", 0)), 11, Color("ffbd69"))
				_draw_text(Vector2(970.0, y + 17.0), str(entry.get("score", 0)), 12, accent)
			else:
				if i % 2 == 0:
					draw_rect(Rect2(252.0, y, 776.0, 24.0), Color("14243a"))
				_draw_text(Vector2(275.0, y + 16.0), "%02d" % int(entry.get("rank", i + 1)), 10, Color("8298b4"))
				_draw_text(Vector2(350.0, y + 16.0), str(entry.get("name", "Игрок")), 11, Color("cad7e8"))
				_draw_text(Vector2(850.0, y + 16.0), str(entry.get("kills", 0)), 10, Color("d9a96f"))
				_draw_text(Vector2(970.0, y + 16.0), str(entry.get("score", 0)), 11, Color("9edbc7"))

	var saved_at := float(repository.last_saved_at) if repository != null else 0.0
	var age := maxf(0.0, Time.get_unix_time_from_system() - saved_at) if saved_at > 0.0 else 0.0
	var ttl := int(repository.ttl_seconds) if repository != null else 300
	var bottom_status := online_status
	if bottom_status.length() > 88:
		bottom_status = bottom_status.substr(0, 85) + "…"
	_draw_text(Vector2(254.0, 566.0), "КЕШ: %s c  /  TTL: %d c" % [str(int(age)), ttl], 9, Color("91a9c5"))
	_draw_text(Vector2(254.0, 585.0), bottom_status, 9, Color("f5cf81") if not online_last_error.is_empty() else Color("8da6c3"))
	_draw_button(Rect2(764.0, 582.0, 124.0, 30.0), "ОБНОВИТЬ", false, Color("55c7ff"))
	_draw_button(Rect2(900.0, 582.0, 124.0, 30.0), "ЗАКРЫТЬ  [L]", false, Color("64e6c1"))

func _draw_settings_overlay() -> void:
	var panel := Rect2(222.0, 180.0, 524.0, 340.0)
	draw_rect(ARENA, Color(0.01, 0.03, 0.07, 0.76))
	draw_rect(panel.grow(4.0), Color(0.02, 0.60, 0.78, 0.10))
	draw_rect(panel, Color("101d30"))
	draw_rect(panel, Color("43839b"), false, 1.5)
	draw_rect(Rect2(panel.position.x, panel.position.y, panel.size.x, 4.0), Color("42c6d5"))
	_draw_text(Vector2(panel.position.x + 24.0, panel.position.y + 42.0), "НАСТРОЙКИ АРЕНЫ", 21, Color("f2f7ff"))
	_draw_text(Vector2(panel.position.x + 25.0, panel.position.y + 65.0), "ВИДИМОСТЬ И СОБЫТИЯ МАТЧА", 9, Color("7895b4"))
	_draw_setting_row(274.0, "Полосы здоровья", show_health_bars)
	_draw_setting_row(324.0, "Имена бойцов", show_player_names)
	_draw_setting_row(374.0, "Эффекты попаданий", show_particles)
	_draw_setting_row(424.0, "Случайные события", events_enabled)
	_draw_button(Rect2(246.0, 466.0, 140.0, 32.0), "ЗАКРЫТЬ", false, Color("55c7ff"))
	_draw_button(Rect2(402.0, 466.0, 166.0, 32.0), "ПЕРЕЗАПУСТИТЬ", false, Color("ff7b85"))
	var audio_hint := "M — ЗВУК: ВЫКЛ" if AudioManager.is_muted() else "M — ЗВУК: ВКЛ"
	_draw_text(Vector2(572.0, 487.0), audio_hint, 9, Color("7895b4"))

func _draw_setting_row(y: float, title: String, enabled: bool) -> void:
	_draw_text(Vector2(252.0, y), title, 12, Color("dbe6f5"))
	var box := Rect2(680.0, y - 15.0, 34.0, 20.0)
	draw_rect(box, Color("142b3e"))
	draw_rect(box, Color("4a7188"), false, 1.0)
	if enabled:
		draw_rect(Rect2(box.position.x + 4.0, box.position.y + 4.0, 26.0, 12.0), Color("55e6a5"))
	else:
		draw_rect(Rect2(box.position.x + 4.0, box.position.y + 4.0, 26.0, 12.0), Color("42566a"))

func _draw_stat_card(rect: Rect2, value: String, label: String, accent: Color) -> void:
	draw_rect(rect, Color("13243a"))
	draw_rect(Rect2(rect.position.x, rect.position.y, 3.0, rect.size.y), accent)
	_draw_text(rect.position + Vector2(12.0, 27.0), value, 22, accent)
	_draw_text(rect.position + Vector2(12.0, 48.0), label, 7, Color("8ca4c1"))

func _draw_medal(center: Vector2, place: int, color: Color) -> void:
	var scale: float = 0.72 if place == 1 else (0.68 if place == 2 else 0.64)
	_draw_crown(center + Vector2(0.0, 1.0), color, scale)

func _draw_button(rect: Rect2, label: String, active: bool, accent: Color) -> void:
	draw_rect(rect, Color(accent, 0.13) if active else Color("14243a"))
	draw_rect(rect, Color(accent, 0.75) if active else Color("304b66"), false, 1.0)
	_draw_text(rect.position + Vector2(6.0, rect.size.y * 0.66), label, 8, Color("f1f6ff"))

func _draw_text(pos: Vector2, text: String, font_size: int, color: Color) -> void:
	draw_string(arena_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)

func _time_string(seconds: float) -> String:
	var s := int(seconds)
	return "%02d:%02d" % [s / 60, s % 60]

func _open_settings() -> void:
	if settings_open:
		return
	AudioManager.play_sfx("ui_click", -13.0)
	paused_before_settings = paused
	paused = true
	settings_open = true

func _close_settings() -> void:
	AudioManager.play_sfx("ui_click", -13.0)
	settings_open = false
	paused = paused_before_settings

func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var handled := true
		match event.keycode:
			KEY_SPACE:
				if not settings_open:
					paused = not paused
			KEY_1:
				speed = 1.0
			KEY_2:
				speed = 2.0
			KEY_3:
				speed = 3.0
			KEY_R:
				round_number += 1
				_reset_match()
			KEY_L:
				if not settings_open:
					_toggle_online_leaderboard()
			KEY_M:
				var muted_now: bool = AudioManager.toggle_mute()
				if not muted_now:
					AudioManager.play_sfx("ui_click", -13.0)
			KEY_S:
				if settings_open:
					_close_settings()
				else:
					_open_settings()
			KEY_ESCAPE:
				if online_leaderboard_open:
					online_leaderboard_open = false
				elif settings_open:
					_close_settings()
				else:
					_open_settings()
			_:
				handled = false
		if handled:
			accept_event()
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var p: Vector2 = event.position
		if settings_open:
			AudioManager.play_sfx("ui_click", -13.0)
			if Rect2(246.0, 466.0, 140.0, 32.0).has_point(p):
				_close_settings()
			elif Rect2(402.0, 466.0, 166.0, 32.0).has_point(p):
				round_number += 1
				_reset_match()
				settings_open = false
				paused = false
			elif Rect2(650.0, 255.0, 90.0, 48.0).has_point(p):
				show_health_bars = not show_health_bars
			elif Rect2(650.0, 305.0, 90.0, 48.0).has_point(p):
				show_player_names = not show_player_names
			elif Rect2(650.0, 355.0, 90.0, 48.0).has_point(p):
				show_particles = not show_particles
			elif Rect2(650.0, 405.0, 90.0, 48.0).has_point(p):
				events_enabled = not events_enabled
				if not events_enabled:
					event_index = -1
					event_left = 0.0
					orbital_strike_position = Vector2.ZERO
				else:
					event_timer = 5.0
			accept_event()
			queue_redraw()
			return
		if online_leaderboard_open:
			AudioManager.play_sfx("ui_click", -13.0)
			if Rect2(764.0, 582.0, 124.0, 30.0).has_point(p):
				_request_online_leaderboard()
			elif Rect2(900.0, 582.0, 124.0, 30.0).has_point(p):
				online_leaderboard_open = false
			queue_redraw()
			accept_event()
			return
		if Rect2(44.0, 682.0, 890.0, 28.0).has_point(p):
			_toggle_online_leaderboard()
			accept_event()
			return
		if Rect2(HUD_X + 14.0, 630.0, 80.0, 24.0).has_point(p):
			AudioManager.play_sfx("ui_click", -13.0)
			paused = not paused
		elif Rect2(HUD_X + 100.0, 630.0, 86.0, 24.0).has_point(p):
			AudioManager.play_sfx("ui_click", -13.0)
			speed = 1.0 if speed >= 3.0 else speed + 1.0
		elif Rect2(HUD_X + 192.0, 630.0, 92.0, 24.0).has_point(p):
			AudioManager.play_sfx("ui_click", -13.0)
			round_number += 1
			_reset_match()
		accept_event()
		queue_redraw()
