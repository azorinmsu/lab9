# Инструкция по запуску сервера ARENA ZERO (вариант №24)

Сервер реализован на **Python 3.10+**, **FastAPI**, **Uvicorn** и **SQLite** (`server/app/main.py`).  
По умолчанию слушает `http://127.0.0.1:8000` и хранит базу данных в `server/data/leaderboard.sqlite3`.

---

## 1. Требования

- Python 3.10 или новее.
- Доступ к интернету при первой установке зависимостей из `server/requirements.txt`.
- Свободный локальный порт `8000` (или укажите другой порт через `--port`).

### Ссылки

| Что нужно | Ссылка |
|---|---|
| Python 3.10+ (Windows: при установке включите **Add Python to PATH**) | https://www.python.org/downloads/ |
| Документация FastAPI | https://fastapi.tiangolo.com/ |
| Документация Uvicorn | https://www.uvicorn.org/ |
| Клиент Godot 4.5.1 (для запуска игры, который подключается к этому серверу) | https://godotengine.org/download/archive/4.5.1-stable/ |
| Инструкция по запуску клиента Godot | [`docs/godot-run-guide.md`](godot-run-guide.md) |

---

## 2. Запуск на Linux / macOS

Выполните из корня проекта:

```bash
cd server
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000
```

При повторных запусках (когда `.venv` уже создано) достаточно:

```bash
cd server
.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Оставьте терминал открытым на всё время работы клиента Godot. Для остановки нажмите `Ctrl+C`.

---

## 3. Запуск на Windows

### Способ A — через `run_server.bat` (быстрый)

В корне проекта запустите `run_server.bat` двойным щелчком или из командной строки. Скрипт сам перейдёт в `server`, создаст `.venv`, установит зависимости и запустит Uvicorn на `127.0.0.1:8000`.

### Способ B — вручную (CMD / PowerShell)

Из корня проекта:

```powershell
cd server
py -3 -m venv .venv
.venv\Scripts\python.exe -m pip install -r requirements.txt
.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

---

## 4. Переменные окружения (опционально)

| Переменная | По умолчанию | Назначение |
|---|---|---|
| `LEADERBOARD_DB` | `server/data/leaderboard.sqlite3` | Путь к файлу базы данных SQLite |
| `DEMO_MODE` | `1` | Включает демо-параметры `delay_ms`, `simulate_error` и `POST /api/v1/demo/advance` |
| `LIVE_UPDATES` | `0` | При `1` (и `DEMO_MODE=1`) запускает фоновый симулятор, который увеличивает очки каждую секунду |

Пример запуска с включённым фоновым обновлением очков на Linux/macOS:

```bash
cd server
DEMO_MODE=1 LIVE_UPDATES=1 .venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000
```

На PowerShell:

```powershell
cd server
$env:DEMO_MODE="1"; $env:LIVE_UPDATES="1"
.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

---

## 5. Проверка работоспособности

После запуска откройте в браузере или проверьте через `curl`:

```bash
# Проверка статуса API и соединения с SQLite
curl http://127.0.0.1:8000/health

# Снимок топ-12 рейтинга
curl "http://127.0.0.1:8000/api/v1/leaderboard?limit=12"

# Ручной сдвиг очков в демо-режиме
curl -X POST http://127.0.0.1:8000/api/v1/demo/advance
```

- Ожидаемый ответ `/health`: `{"status":"ok","demo_mode":true,"live_updates":false}` (или `true`, если задан `LIVE_UPDATES=1`).
- Интерактивная документация Swagger UI: `http://127.0.0.1:8000/docs`.

---

## 6. Проверка серверных автотестов

Для запуска тестов установите зависимости разработки (`requirements-dev.txt`):

```bash
cd server
.venv/bin/pip install -r requirements-dev.txt
.venv/bin/python -m pytest tests -q
```

---

## 7. Типовые проблемы

| Проблема | Решение |
|---|---|
| Порт `8000` уже занят | Закройте процесс, занимающий порт `8000`, или запустите Uvicorn на другом порту (например, `--port 8001`) и укажите его клиенту через `--api-url=http://127.0.0.1:8001` |
| Очки не растут сами по себе | По умолчанию `LIVE_UPDATES=0`. Запустите сервер с `LIVE_UPDATES=1` или вызывайте `POST /api/v1/demo/advance` |
| Не открывается `/health` | Убедитесь, что окно терминала с Uvicorn не закрыто и при старте не было ошибок импорта зависимостей |
| Нужно сбросить статистику к начальной | Остановите сервер и удалите `server/data/leaderboard.sqlite3` — при следующем запуске таблицы и 12 профилей `p01`–`p12` создадутся заново |
