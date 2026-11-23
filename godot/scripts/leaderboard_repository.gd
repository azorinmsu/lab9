extends Node
## UI -> Repository -> Cache / HTTP API. One request in flight at a time.
signal data_ready(data: Dictionary, source: String, stale: bool)
signal state_changed(message: String)
signal request_finished(success: bool, message: String)

const CacheStore = preload("res://scripts/cache_store.gd")
const Contract = preload("res://scripts/contract.gd")
var api: Node
var cache = CacheStore.new()
var ttl_seconds: float = 300.0
var in_flight: bool = false
var last_data: Dictionary = {}
var last_saved_at: float = 0.0
var last_source: String = "—"
var cache_epoch: int = 0

func get_top(force_refresh: bool = false) -> void:
	# Served synchronously before the first await in _refresh().
	if last_data.is_empty():
		var entry := cache.load_entry()
		if not entry.is_empty():
			last_data = entry["data"]
			last_saved_at = float(entry["saved_at"])
	if not last_data.is_empty() and not force_refresh:
		data_ready.emit(last_data.duplicate(true), "cache", is_stale())
		state_changed.emit("Кеш показан сразу; обновление в фоне…")
	else:
		state_changed.emit("Запрос к серверу…" if force_refresh else "Кеша нет; загрузка с сервера…")
	if in_flight:
		state_changed.emit("Запрос уже выполняется: повторный HTTP-запрос не создан")
		return
	_refresh()

func is_stale() -> bool:
	var age := Time.get_unix_time_from_system() - last_saved_at
	return last_saved_at <= 0 or age < -5 or age >= ttl_seconds

func _refresh() -> void:
	in_flight = true
	var epoch := cache_epoch
	var result: Dictionary = await api.fetch_top()
	# Clearing the cache while a request runs must not resurrect old data.
	if epoch != cache_epoch:
		in_flight = false
		request_finished.emit(false, "Результат отменён после очистки кеша")
		return
	in_flight = false
	if not result.get("ok", false):
		_fail(str(result.get("error", "Ошибка запроса")))
		return
	if not Contract.valid(result.get("data")):
		_fail("Ответ не соответствует контракту таблицы лидеров")
		return
	last_data = result["data"].duplicate(true)
	last_saved_at = Time.get_unix_time_from_system()
	last_source = "server"
	var saved: Error = cache.save(last_data, last_saved_at)
	data_ready.emit(last_data.duplicate(true), "server", false)
	var message := "Данные получены с сервера; кеш сохранён"
	if saved != OK:
		message = "Данные получены; запись кеша не удалась: " + error_string(saved)
	state_changed.emit(message)
	request_finished.emit(true, message)

func _fail(reason: String) -> void:
	var message := reason
	if last_data.is_empty():
		message += ". Нет данных для отображения."
	else:
		data_ready.emit(last_data.duplicate(true), "cache", is_stale())
		message += ". Сохранённые данные остаются доступны."
	state_changed.emit(message)
	request_finished.emit(false, message)

func clear_cache() -> void:
	cache_epoch += 1
	cache.clear()
	last_data = {}
	last_saved_at = 0
	last_source = "—"
	state_changed.emit("Кеш очищен; нажмите «Получить данные»")
