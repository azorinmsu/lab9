extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var ui = load("res://scripts/main.gd").new()
	# Build the real controls without starting the network scene lifecycle.
	ui.set_script(load("res://scripts/main.gd"))
	ui._build_ui()
	ui.set_process(false)
	# Do not call Main._ready, which would build a second UI.
	ui.set_script(null)
	root.add_child(ui)
	var metrics = ui.find_children("*", "ProgressBar", true, false)[0].get_parent().get_parent().get_parent()
	var cards = metrics.get_children()
	var next_box = cards[2].get_child(0)
	var value = next_box.get_child(1)
	var note = next_box.get_child(2)
	var failed := false
	for width in [1280, 1100, 960]:
		ui.size = Vector2(width, 940)
		await process_frame
		await process_frame
		var baseline: Array[Rect2] = []
		for card in cards:
			baseline.append(card.get_global_rect())
		for state in ["Через 3.0 с", "Через 0.1 с", "Обновляем…", "На паузе"]:
			value.text = state
			note.text = "Получаем данные с сервера" if state == "Обновляем…" else "Последний ответ: 1240 мс"
			await process_frame
			await process_frame
			for i in range(3):
				if cards[i].get_global_rect() != baseline[i]:
					failed = true
			if absf(cards[0].size.x - cards[2].size.x) > 1.0:
				failed = true
			if value.size.x < value.get_theme_font("font").get_string_size(state, HORIZONTAL_ALIGNMENT_LEFT, -1, 23).x:
				failed = true
			print("LAYOUT width=%d state=%s card_width=%.1f height=%.1f" % [width, state, cards[2].size.x, cards[2].size.y])
	print("FAIL metric card layout" if failed else "PASS metric cards retain equal stable geometry in 12 width/state combinations")
	ui.queue_free()
	await process_frame
	quit(1 if failed else 0)
