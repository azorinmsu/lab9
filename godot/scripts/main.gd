extends Control
## UI observes Repository only; automatic polling never changes scores locally.
const ApiClient = preload("res://scripts/api_client.gd")
const CacheStore = preload("res://scripts/cache_store.gd")
const Repository = preload("res://scripts/leaderboard_repository.gd")
const ActivityMeter = preload("res://scripts/activity_meter.gd")
const INK = Color("f1f4fc")
const MUTED = Color("a8b5cd")
const ACCENT = Color("b5a5ff")
const GOOD = Color("71dbc3")
const WARN = Color("f5cf81")
const CARD = Color("161d2e")
var api: Node
var repository: Node
var rows: VBoxContainer
var source_value: Label
var source_note: Label
var version_value: Label
var version_note: Label
var next_value: Label
var next_note: Label
var next_progress: ProgressBar
var status_label: Label
var footer_label: Label
var log_box: RichTextLabel
var meter: Control
var settings: VBoxContainer
var url_input: LineEdit
var mode_option: OptionButton
var ttl_checkbox: CheckBox
var auto_button: Button
var step_labels: Array[Label] = []
var auto_poll: bool = true
var interval: float = 3.0
var countdown: float = 3.0
var elapsed: float = 0.0
var frames: int = 0
var request_started: int = 0
var last_rtt: int = 0
var last_source: String = "none"
var last_problem: bool = false
var rendered_entries: Dictionary = {}
var tweens: Array[Tween] = []
var log_lines: Array[String] = []
var endpoint: String = "http://127.0.0.1:8000"
var capture_path: String = ""
var capture_after: float = 7.0
var captured: bool = false
var check_auto: bool = false
var check_paused: bool = false
var updates: int = 0
var first_revision: int = -1
var newest_revision: int = -1
var check_finished: bool = false

func _ready() -> void:
	_build_ui()
	api = ApiClient.new()
	add_child(api)
	repository = Repository.new()
	repository.api = api
	add_child(repository)
	repository.data_ready.connect(_on_data)
	repository.state_changed.connect(_on_state)
	repository.request_finished.connect(_on_finished)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--api-url="):
			endpoint = arg.trim_prefix("--api-url=")
			url_input.text = endpoint
		if arg.begins_with("--cache-path="):
			repository.cache = CacheStore.new(arg.trim_prefix("--cache-path="))
		if arg.begins_with("--capture="):
			capture_path = arg.trim_prefix("--capture=")
		if arg.begins_with("--capture-after="):
			capture_after = arg.trim_prefix("--capture-after=").to_float()
		if arg == "--demo-state=offline":
			mode_option.select(1)
		if arg == "--demo-state=503":
			mode_option.select(2)
		if arg == "--demo-state=timeout":
			mode_option.select(3)
		if arg == "--demo-state=empty":
			repository.clear_cache()
			mode_option.select(1)
		if arg == "--settings":
			settings.visible = true
		if arg == "--ttl=5":
			ttl_checkbox.button_pressed = true
		if arg == "--check-auto":
			check_auto = true
			interval = 0.35
		if arg == "--demo-state=paused":
			auto_poll = false
		if arg == "--check-paused":
			check_paused = true
			auto_poll = false
	auto_button.text = "Автообновление: вкл" if auto_poll else "Автообновление: пауза"
	_apply_settings()
	_request()

func _process(delta: float) -> void:
	elapsed += delta
	frames += 1
	if repository == null:
		return
	meter.running = repository.in_flight
	var age := maxf(0.0, Time.get_unix_time_from_system() - repository.last_saved_at)
	if repository.last_saved_at > 0:
		source_note.text = "Возраст %d с · TTL %d с" % [int(age), int(repository.ttl_seconds)]
		if repository.is_stale():
			source_value.text = "КЕШ УСТАРЕЛ"
			source_value.modulate = WARN
	if repository.in_flight:
		next_value.text = "Обновляем…"
		next_value.modulate = ACCENT
		next_progress.value = 100.0
	else:
		countdown -= delta if auto_poll else 0.0
		next_value.text = "Через %.1f с" % maxf(0.0, countdown) if auto_poll else "На паузе"
		next_progress.value = clampf(100.0 * (1.0 - countdown / interval), 0.0, 100.0) if auto_poll else 0.0
		next_value.modulate = INK if auto_poll else WARN
		if auto_poll and countdown <= 0:
			_request()
	if repository.in_flight:
		next_note.text = "Получаем данные с сервера"
	elif not auto_poll:
		next_note.text = "Можно обновить вручную"
	else:
		next_note.text = "Последний ответ: %d мс" % last_rtt if last_rtt > 0 else "Автообновление включено"
	var fps_text := str(int(Engine.get_frames_per_second())) if elapsed >= 1.0 else "—"
	footer_label.text = "GODOT 4  /  FASTAPI     ·     FPS %s     ·     Кадры %d     ·     GET %d" % [fps_text, frames, api.request_count]
	if capture_path != "" and not captured and elapsed >= capture_after:
		captured = true
		_capture()
	if check_auto and not check_finished and (updates >= 3 or elapsed > 14):
		check_finished = true
		_check_auto_result()
	if check_paused and not check_finished and elapsed > 4.0:
		check_finished = true
		_check_pause_result()

func _capture() -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(capture_path)
	get_tree().quit()

func _check_auto_result() -> void:
	# Verify the actual main scene, its timer and real server revisions, not a mock.
	var success := updates >= 3 and newest_revision > first_revision and frames > 10
	print("AUTO_UI updates=%d first_revision=%d newest_revision=%d frames=%d" % [updates, first_revision, newest_revision, frames])
	print("PASS automatic UI polling receives changing real data" if success else "FAIL automatic UI polling")
	# Finish between requests so the test exits without abandoned coroutines.
	get_tree().quit(0 if success else 1)

func _check_pause_result() -> void:
	var stopped: bool = updates == 1 and api.request_count == 1
	print("PASS pause prevents automatic polling" if stopped else "FAIL pause does not stop polling")
	_request()
	await repository.request_finished
	var manual: bool = updates == 2 and api.request_count == 2
	print("PASS manual refresh works while paused" if manual else "FAIL manual refresh while paused")
	get_tree().quit(0 if stopped and manual else 1)

func _style(fill: Color, radius: int = 12) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.set_corner_radius_all(radius)
	style.border_color = Color("2c3750")
	style.set_border_width_all(1)
	for side in ["left", "right", "top", "bottom"]:
		style.set("content_margin_" + side, 16)
	return style

func _card(parent: Node, fill: Color = CARD) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _style(fill))
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	return box

func _label(parent: Node, text: String, font_size: int = 16, color: Color = INK, wrap: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func _button(parent: Node, text: String, action: Callable, primary: bool = false) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size.y = 44
	if primary:
		var normal := _style(Color("6553bc"), 8)
		var hover := _style(Color("7967d5"), 8)
		normal.content_margin_top = 10
		normal.content_margin_bottom = 10
		hover.content_margin_top = 10
		hover.content_margin_bottom = 10
		button.add_theme_stylebox_override("normal", normal)
		button.add_theme_stylebox_override("hover", hover)
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _build_ui() -> void:
	var app_theme := Theme.new()
	app_theme.default_font_size = 16
	app_theme.set_color("font_color", "Label", INK)
	app_theme.set_color("font_color", "Button", INK)
	app_theme.set_color("font_color", "CheckBox", INK)
	for state in ["normal", "hover", "pressed", "focus"]:
		var style := _style(Color("25314a") if state == "normal" else Color("3b4969"), 8)
		style.content_margin_top = 10
		style.content_margin_bottom = 10
		style.content_margin_left = 16
		style.content_margin_right = 16
		app_theme.set_stylebox(state, "Button", style)
	self.theme = app_theme
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	margin.add_theme_constant_override("margin_bottom", 16)
	scroll.add_child(margin)
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)
	var heading := HBoxContainer.new()
	heading.add_theme_constant_override("separation", 18)
	root.add_child(heading)
	var titles := VBoxContainer.new()
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(titles)
	_label(titles, "REPOSITORY LAB    /    ВАРИАНТ 24", 14, ACCENT)
	_label(titles, "Лидеры в движении", 34)
	_label(titles, "Сервер меняет очки каждую секунду. Клиент обновляет их сам.", 16, MUTED)
	var demo := _card(heading, Color("182b2b"))
	demo.get_parent().size_flags_horizontal = Control.SIZE_SHRINK_END
	_label(demo, "LIVE DEMO", 18, GOOD)
	_label(demo, "Тестовые данные · не реальные игроки", 14, MUTED)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 12)
	root.add_child(actions)
	_button(actions, "Обновить сейчас", _request, true)
	auto_button = _button(actions, "Автообновление: вкл", _toggle_auto)
	_button(actions, "Настройки и сбои", func(): settings.visible = not settings.visible)
	_button(actions, "Очистить кеш", _clear)
	settings = VBoxContainer.new()
	settings.visible = false
	settings.add_theme_constant_override("separation", 10)
	root.add_child(settings)
	var settings_card := _card(settings)
	var endpoint_row := HBoxContainer.new()
	settings_card.add_child(endpoint_row)
	_label(endpoint_row, "API", 16, MUTED)
	url_input = LineEdit.new()
	url_input.text = endpoint
	url_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	endpoint_row.add_child(url_input)
	_button(endpoint_row, "Применить", _apply_and_request)
	var options := HBoxContainer.new()
	options.add_theme_constant_override("separation", 16)
	settings_card.add_child(options)
	mode_option = OptionButton.new()
	for text in ["Обычная сеть · 1,2 с", "Офлайн · закрытый порт", "Сервер вернёт HTTP 503", "Таймаут · задержка 8 с"]:
		mode_option.add_item(text)
	mode_option.item_selected.connect(func(_i: int): _apply_settings())
	options.add_child(mode_option)
	ttl_checkbox = CheckBox.new()
	ttl_checkbox.text = "TTL 5 секунд вместо 5 минут"
	ttl_checkbox.toggled.connect(func(on: bool):
		if repository != null:
			repository.ttl_seconds = 5.0 if on else 300.0)
	options.add_child(ttl_checkbox)
	var metrics := HBoxContainer.new()
	metrics.add_theme_constant_override("separation", 16)
	root.add_child(metrics)
	var source := _card(metrics)
	_label(source, "СЕЙЧАС НА ЭКРАНЕ", 14, MUTED)
	source_value = _label(source, "Ожидаем данные", 23)
	source_note = _label(source, "Локальный файл ещё не создан", 14, MUTED)
	var version := _card(metrics)
	_label(version, "ВЕРСИЯ ДАННЫХ", 14, MUTED)
	version_value = _label(version, "—", 23)
	version_note = _label(version, "Источник истины — сервер", 14, MUTED)
	var next := _card(metrics)
	_label(next, "СЛЕДУЮЩЕЕ ОБНОВЛЕНИЕ", 14, MUTED)
	next_value = _label(next, "Обновляем…", 23)
	next_note = _label(next, "Получаем данные с сервера", 14, MUTED)
	# Labels must not drive HBox minimum widths when timer/state text changes.
	# All three cards keep equal widths and aligned baselines in every state.
	for card in [source, version, next]:
		card.get_parent().custom_minimum_size = Vector2(0, 120)
		card.get_parent().size_flags_stretch_ratio = 1.0
		for child in card.get_children():
			if child is Label:
				child.clip_text = true
				child.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				child.custom_minimum_size.y = 20
	for value in [source_value, version_value, next_value]:
		value.custom_minimum_size.y = 32
		value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	next_progress = ProgressBar.new()
	next_progress.custom_minimum_size.y = 4
	next_progress.show_percentage = false
	next_progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var track := StyleBoxFlat.new()
	track.bg_color = Color("2c3750")
	track.set_corner_radius_all(2)
	var fill := StyleBoxFlat.new()
	fill.bg_color = GOOD
	fill.set_corner_radius_all(2)
	next_progress.add_theme_stylebox_override("background", track)
	next_progress.add_theme_stylebox_override("fill", fill)
	# An equal-height footer on every card prevents vertical alignment shifts.
	for card in [source, version]:
		var spacer := Control.new()
		spacer.custom_minimum_size.y = 4
		card.add_child(spacer)
	next.add_child(next_progress)
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 18)
	root.add_child(body)
	var board := _card(body)
	board.get_parent().size_flags_stretch_ratio = 2.3
	var table_heading := HBoxContainer.new()
	board.add_child(table_heading)
	var table_title := _label(table_heading, "Рейтинг игроков", 22)
	table_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(table_heading, "TOP 12", 14, MUTED)
	var columns := HBoxContainer.new()
	board.add_child(columns)
	_label(columns, "МЕСТО", 14, MUTED).custom_minimum_size.x = 70
	var player_header := _label(columns, "ИГРОК", 14, MUTED)
	player_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(columns, "ПРИРОСТ / ОЧКИ", 14, MUTED)
	rows = VBoxContainer.new()
	rows.add_theme_constant_override("separation", 4)
	board.add_child(rows)
	_render_empty()
	var side := VBoxContainer.new()
	side.custom_minimum_size.x = 340
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.add_theme_constant_override("separation", 14)
	body.add_child(side)
	var how := _card(side)
	_label(how, "Как это работает", 21)
	for text in ["01  КЕШ → мгновенный снимок", "02  HTTP → запрос в фоне", "03  СЕРВЕР → новая версия"]:
		var step := _label(how, text, 16, INK, true)
		step.modulate = MUTED
		step_labels.append(step)
	_label(how, "Repository выбирает источник. UI получает только готовые данные.", 15, MUTED, true)
	var connection := _card(side)
	status_label = _label(connection, "Подключаемся к серверу…", 16, INK, true)
	meter = ActivityMeter.new()
	meter.custom_minimum_size.y = 18
	connection.add_child(meter)
	_label(connection, "Индикатор движется даже во время HTTP", 14, MUTED, true)
	var history := _card(side)
	_label(history, "Журнал событий", 18)
	log_box = RichTextLabel.new()
	log_box.custom_minimum_size.y = 110
	log_box.add_theme_font_size_override("normal_font_size", 14)
	log_box.add_theme_color_override("default_color", MUTED)
	log_box.scroll_following = true
	history.add_child(log_box)
	footer_label = _label(root, "GODOT 4 / FASTAPI", 14, MUTED)
	_label(root, "Кеш ускоряет показ, но не придумывает новые очки. При сбое остаётся последняя корректная копия.", 14, MUTED, true)

func _request() -> void:
	if repository == null:
		return
	_apply_settings()
	if not repository.in_flight:
		request_started = Time.get_ticks_msec()
	repository.get_top()
	countdown = interval

func _apply_settings() -> void:
	if api == null:
		return
	api.base_url = "http://127.0.0.1:1" if mode_option.selected == 1 else endpoint
	api.simulate_error = mode_option.selected == 2
	api.delay_ms = 8000 if mode_option.selected == 3 else 1200
	repository.ttl_seconds = 5.0 if ttl_checkbox.button_pressed else 300.0

func _apply_and_request() -> void:
	var new_endpoint := url_input.text.strip_edges().trim_suffix("/")
	if new_endpoint != endpoint:
		endpoint = new_endpoint
		_clear()
	_request()

func _toggle_auto() -> void:
	auto_poll = not auto_poll
	auto_button.text = "Автообновление: вкл" if auto_poll else "Автообновление: пауза"
	countdown = interval
	_log("Автообновление включено" if auto_poll else "Автообновление на паузе; сервер продолжает симуляцию")

func _clear() -> void:
	repository.clear_cache()
	rendered_entries.clear()
	_render_empty()
	source_value.text = "Нет данных"
	source_value.modulate = INK
	source_note.text = "Кеш удалён; ждём новый запрос"
	version_value.text = "—"
	version_note.text = "Ожидается новый снимок"
	countdown = interval

func _clear_rows() -> void:
	for tween in tweens:
		if tween.is_valid():
			tween.kill()
	tweens.clear()
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()

func _render_empty() -> void:
	_clear_rows()
	var empty := _label(rows, "Данных пока нет.\nЗапустите сервер — таблица загрузится автоматически.", 18, MUTED, true)
	empty.custom_minimum_size.y = 420

func _on_data(data: Dictionary, source: String, stale: bool) -> void:
	last_source = source
	_clear_rows()
	var new_entries: Dictionary = {}
	for item in data["entries"]:
		var id: String = item["player_id"]
		var score: int = int(item["score"])
		var prior: Dictionary = rendered_entries.get(id, {})
		var old_score: int = int(prior.get("score", score))
		var gain: int = score - old_score
		var row := PanelContainer.new()
		var row_style := _style(Color("202a40") if int(item["rank"]) <= 3 else Color("192236"), 8)
		row_style.set_border_width_all(0)
		row_style.content_margin_left = 12
		row_style.content_margin_right = 12
		row_style.content_margin_top = 5
		row_style.content_margin_bottom = 5
		row.add_theme_stylebox_override("panel", row_style)
		rows.add_child(row)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 10)
		row.add_child(line)
		var rank := _label(line, "%02d" % int(item["rank"]), 18, WARN if int(item["rank"]) == 1 else MUTED)
		rank.custom_minimum_size.x = 48
		var name_label := _label(line, str(item["name"]), 19)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var delta_label := _label(line, ("+%d" % gain) if source == "server" and gain > 0 else ("кеш" if source == "cache" else "—"), 15, GOOD if source == "server" and gain > 0 else MUTED)
		delta_label.custom_minimum_size.x = 65
		delta_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var score_label := _label(line, str(score), 20)
		score_label.custom_minimum_size.x = 108
		score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		if source == "server" and gain > 0:
			var tween := create_tween()
			tween.tween_method(func(value: float):
				if is_instance_valid(score_label):
					score_label.text = str(int(value)), float(old_score), float(score), 0.55).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tweens.append(tween)
		new_entries[id] = item.duplicate(true)
	rendered_entries = new_entries
	source_value.text = "Кеш устарел" if stale else ("Ответ сервера" if source == "server" else "Мгновенный кеш")
	source_value.modulate = WARN if stale else (GOOD if source == "server" else ACCENT)
	var revision: int = int(data.get("revision", 0))
	version_value.text = "#%04d" % revision
	version_note.text = "Симуляция: +очки каждую секунду" if data.get("live_updates", false) else "Симуляция сервера выключена"
	for label in step_labels:
		label.modulate = MUTED
	step_labels[0 if source == "cache" else 2].modulate = GOOD
	if source == "server":
		updates += 1
		newest_revision = revision
		if first_revision < 0:
			first_revision = revision
	_log(("Сервер → версия #%d" if source == "server" else "Кеш → версия #%d (сразу)") % revision)

func _on_state(message: String) -> void:
	status_label.text = message
	if repository.in_flight:
		step_labels[1].modulate = ACCENT

func _on_finished(success: bool, message: String) -> void:
	last_problem = not success
	last_rtt = Time.get_ticks_msec() - request_started
	status_label.modulate = INK if success else WARN
	countdown = interval
	if not success:
		_log(message)

func _log(message: String) -> void:
	log_lines.append("%s  %s" % [Time.get_time_string_from_system(), message])
	while log_lines.size() > 7:
		log_lines.pop_front()
	log_box.text = "\n".join(log_lines)
