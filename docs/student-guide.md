# Руководство студента

Документ описывает установку и запуск. Решения заданий 1–9 здесь не приводятся. Ожидаемое поведение сценариев — в `docs/lab-assignment.md`, устройство кода — в `docs/architecture-analysis.md`.

## 1. Окружение

| Компонент | Версия |
|---|---|
| Python | 3.10 или новее |
| Godot | 4.5.1 |
| ОС для разработки | Linux или Windows. Проект не требует Docker |

Нужны каталоги `godot/`, `server/`, файл `test_all.py` в корне. Виртуальное окружение и базу SQLite в репозиторий не коммитить.

## 2. Python

### Linux

```bash
python3 --version
cd server
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements-dev.txt
```

Если `python3 -m venv` сообщает, что нет модуля `ensurepip`, установите пакет `python3-venv` дистрибутива и создайте окружение заново.

### Windows (PowerShell)

```powershell
py -3 --version
cd server
py -3 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install -r requirements-dev.txt
```

`requirements-dev.txt` ставит FastAPI, Uvicorn, pytest, httpx и pytest-cov. Для одного только сервера без тестов достаточно `requirements.txt`.

## 3. Godot 4.5.1

Скачайте сборку 4.5.1 с сайта Godot и распакуйте её. В Linux исполняемый файл обычно называется `Godot_v4.5.1-stable_linux.x86_64`. В Windows это `Godot_v4.5.1-stable_win64.exe`.

Проверка:

```bash
godot --version
```

```powershell
godot --version
```

Если имя файла другое, укажите полный путь в переменной `GODOT_BIN`.

Linux:

```bash
export GODOT_BIN="$HOME/apps/Godot_v4.5.1-stable_linux.x86_64"
```

Windows PowerShell:

```powershell
$env:GODOT_BIN = "C:\apps\Godot_v4.5.1-stable_win64.exe"
```

Открытие проекта: Import / Open → `godot/project.godot`. Главная сцена — `godot/main.tscn` (`F5`). Диагностическая панель рейтинга — `godot/leaderboard.tscn`.

## 4. Запуск FastAPI

Из корня проекта.

Linux:

```bash
cd server
source .venv/bin/activate
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Windows, если сервер лежит рядом с `run_server.bat`:

```powershell
.\run_server.bat
```

Либо вручную:

```powershell
cd server
.\.venv\Scripts\Activate.ps1
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Окно сервера не закрывать, пока идёт ручная проверка клиента.

Фоновый симулятор очков по умолчанию выключен. Чтобы очки росли без убийств и без `POST /api/v1/demo/advance`, перед запуском задайте переменную.

Linux:

```bash
export DEMO_MODE=1
export LIVE_UPDATES=1
```

Windows PowerShell:

```powershell
$env:DEMO_MODE = "1"
$env:LIVE_UPDATES = "1"
```

База по умолчанию создаётся в `server/data/leaderboard.sqlite3`. Для тестов этот файл не использовать: фикстуры pytest и так получают временный путь. Если нужно начать демонстрацию с чистых профилей, остановите сервер и уберите или переименуйте свою локальную базу. Чужую рабочую базу не удалять скриптом тестов.

## 5. Проверка `/health`

При запущенном сервере:

```bash
python -c "from urllib.request import urlopen; print(urlopen('http://127.0.0.1:8000/health', timeout=2).read().decode())"
```

Ожидается JSON со статусом `ok`. Интерактивный список методов: `http://127.0.0.1:8000/docs`. Снимок: `http://127.0.0.1:8000/api/v1/leaderboard?limit=12`.

## 6. Запуск клиента

1. Сервер уже отвечает на `/health`.
2. Откройте `godot/project.godot` в Godot 4.5.1.
3. Запустите проект (`F5`).
4. Клавиша `L` открывает мировой рейтинг. Повторное `L` или `Esc` закрывает его.
5. Клавиша `M` переключает звук. Звук к заданиям по кешу не относится.

Кеш обычного запуска лежит в каталоге пользовательских данных Godot (`user://leaderboard_cache.json`). Учебные тесты должны выбирать другое имя файла. Удаление кеша для ручного сценария A делайте у этого проекта, не стирая чужие `user://` каталоги.

## 7. Существующие тесты

Только сервер, из каталога `server` при активированном окружении:

```bash
python -m pytest tests -q
```

Общий набор из корня проекта:

```bash
python test_all.py
```

Ему нужен Godot. Если интерпретатор не найден, скрипт завершится сообщением `Godot not found` и до серверных тестов не дойдёт. Это сообщение окружения. Задание 8 просит разобраться в запуске целиком, включая поиск каталогов, и не ограничивается установкой Godot.

Учебные шаблоны этим общим запуском не исполняются. Для них отдельная команда:

```bash
python scripts/run_student_tests.py
```

Она поднимает `server/tests/student` и, если Godot найден, скрипты `godot/tests/student/test_*.gd`. Пропущенные `pytest.skip` в шаблоне — ещё не сделанная работа, а не пройденный тест.

## 8. Покрытие Python

Из каталога `server`:

```bash
python -m pytest tests -q --cov=app --cov-report=term-missing --cov-report=html --cov-branch
```

- `--cov=app` считает пакет сервера, а не тестовые файлы.
- `term-missing` печатает номера непокрытых строк.
- `html` кладёт отчёт в каталог `htmlcov` (его не коммитить).
- `--cov-branch` добавляет ветви. В отчёте line и branch указываются отдельно.

В этот прогон не входят тесты из `tests/student`, пока каталог исключён конфигурацией. Когда свои серверные тесты готовы, запустите их явно вместе с основным набором:

```bash
python -m pytest tests tests/student -o norecursedirs=__pycache__ --cov=app --cov-report=term-missing --cov-branch
```

Ориентир задания: не ниже 70% line coverage критической логики `app/main.py` для базового уровня и 85–90% для высокого, при обязательных негативных ветках. Процент сам по себе балл не заменяет: смотрите, покрыты ли 404, 422 и успешная транзакция.

Покрытие GDScript процентом не вычисляйте. Godot 4.5.1 в этом проекте не подключён к измерителю строк. Используйте матрицу требований, список сценариев и таблицу состояний из шаблона отчёта. Ручная инструментализация (свой счётчик входов в ветку) допустима только в тестовом double или во временной копии. В сдаваемый продуктовый код отладочные счётчики не оставлять.

## 9. Отладка GDScript

- Headless-скрипт: `godot --headless --path godot --script res://tests/student/test_contract_student.gd`.
- Печать `print` видна в stdout. Сообщение об ошибке `push_error` попадает в stderr.
- Точка останова ставится в редакторе Godot на строке тестового скрипта или репозитория. Headless-прогон отладчик редактора не открывает: для пошаговой отладки запускайте сцену из редактора.
- Если скрипт «молчит и не завершается», у него есть `await` без верхней границы. Добавьте предел по числу кадров или по `Time.get_ticks_msec()`.
- Ошибка `SCRIPT ERROR` в выводе — падение теста, даже если процесс потом напечатал PASS.

## 10. Отладка pytest

```bash
python -m pytest tests/student/test_resilience_student.py -vv --tb=short
```

Один тест:

```bash
python -m pytest tests/student/test_resilience_student.py::test_health_reports_process_status -vv
```

Падающий тест читайте с конца трейсбека: сначала assertion, потом фикстура. База фикстуры лежит в каталоге pytest `tmp_path` и удаляется после сеанса.

Не отлаживайте сервер на `server/data/leaderboard.sqlite3`, если в это время открыт игровой сервер: файл может быть занят, а данные демонстрации смешаются с тестом.

## 11. Сбор логов

Linux:

```bash
python -m pytest tests -q --cov=app --cov-report=term-missing > ../logs-pytest.txt 2>&1
```

Windows PowerShell:

```powershell
python -m pytest tests -q --cov=app --cov-report=term-missing *> ..\logs-pytest.txt
```

Godot:

```bash
"$GODOT_BIN" --headless --path godot --script res://tests/student/test_repository_student.gd > logs-godot.txt 2>&1
```

В отчёт кладите лог целиком для прогона, на который ссылается вывод, и короткую выжимку в таблице. Не подменяйте лог пересказом.

## 12. Генерация отчётов

- HTML покрытия: каталог `server/htmlcov/index.html` после команды из раздела 8.
- Итоговый текстовый отчёт: копия `docs/templates/test-report-template.md`.
- Матрица: `docs/templates/rtm-template.md`.
- Стратегия: `docs/templates/test-strategy-template.md`.

## 13. Материалы к защите

1. Стратегия на 15–20 страниц.
2. Заполненная матрица.
3. Код тестов в студенческих каталогах или в явно названных новых файлах.
4. Diff исправления из задания 8 и оба лога `test_all.py`.
5. Таблица измерений задания 9 с пометкой headless или окно. Пустые измерения не заполнять.
6. Краткий рассказ: порядок сигналов на холодном и на повторном запуске, граница TTL, что происходит с `.bak`, почему повтор убийства учитывается дважды.

На защите можно открыть исходный файл и показать строку, на которой основан вывод. Ссылку на несуществующий класс или сигнал лучше не готовить: такой ответ сверяется с деревом проекта.
