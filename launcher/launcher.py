"""Single-file Windows launcher for Variant 24.

The bundled FastAPI server runs in a background thread in this process. The
exported Godot client is extracted by PyInstaller and started as a child
process. The SQLite database is kept in LocalAppData, never in the temporary
PyInstaller directory.
"""
from __future__ import annotations

import ctypes
import logging
import os
from pathlib import Path
import subprocess
import sys
import threading
import time
import http.client
import json

# Resolve resources before importing app.main. In a source checkout the server
# package lives next to this launcher; in a PyInstaller build it is bundled.
PROJECT_ROOT = Path(__file__).resolve().parents[1]
SERVER_SOURCE = PROJECT_ROOT / "server"
if SERVER_SOURCE.is_dir() and str(SERVER_SOURCE) not in sys.path:
    sys.path.insert(0, str(SERVER_SOURCE))


def user_data_dir() -> Path:
    """Return a stable per-user data directory on Windows."""
    base = os.environ.get("LOCALAPPDATA")
    if base:
        root = Path(base)
    else:
        root = Path.home() / "AppData" / "Local"
    target = root / "Variant24"
    (target / "data").mkdir(parents=True, exist_ok=True)
    (target / "logs").mkdir(parents=True, exist_ok=True)
    return target


USER_DATA = user_data_dir()
os.environ["LEADERBOARD_DB"] = str(USER_DATA / "data" / "leaderboard.sqlite3")
os.environ.setdefault("PYTHONUTF8", "1")

# Import after LEADERBOARD_DB is set because the API module creates its app at
# import time and reads that environment variable in create_app().
try:
    import uvicorn
    from app.main import app
except Exception as exc:  # Show a useful Windows dialog instead of a traceback-less exit.
    app = None  # type: ignore[assignment]
    _IMPORT_ERROR = exc
else:
    _IMPORT_ERROR = None


HOST = "127.0.0.1"
PORT = 8000
STARTUP_TIMEOUT_SECONDS = 25.0


def show_error(message: str, title: str = "Variant 24") -> None:
    """Display a native Windows error dialog; print as fallback in dev mode."""
    try:
        ctypes.windll.user32.MessageBoxW(None, str(message), title, 0x10 | 0x1000)
    except Exception:
        print(f"{title}: {message}", file=sys.stderr)


def resource_dir() -> Path:
    """Directory containing files added to the PyInstaller bundle."""
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS) / "payload"  # type: ignore[attr-defined]
    return PROJECT_ROOT / "build" / "payload"


def client_path() -> Path:
    return resource_dir() / "Variant24Client.exe"


def server_is_ready() -> bool:
    connection = None
    try:
        # http.client connects directly and does not route localhost through
        # a corporate/system HTTP proxy.
        connection = http.client.HTTPConnection(HOST, PORT, timeout=0.7)
        connection.request("GET", "/health")
        response = connection.getresponse()
        body = response.read()
        if response.status != 200:
            return False
        try:
            payload = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            return False
        return isinstance(payload, dict) and payload.get("status") == "ok"
    except (OSError, TimeoutError, http.client.HTTPException):
        return False
    finally:
        if connection is not None:
            connection.close()


def wait_for_server(
    server: "uvicorn.Server", thread: threading.Thread, log_file: Path
) -> bool:
    deadline = time.monotonic() + STARTUP_TIMEOUT_SECONDS
    while time.monotonic() < deadline:
        if server_is_ready():
            return True
        if not thread.is_alive():
            break  # Startup failed, for example because port 8000 is occupied.
        time.sleep(0.2 if server.started else 0.15)
    try:
        details = log_file.read_text(encoding="utf-8", errors="replace")[-3500:]
    except OSError:
        details = ""
    suffix = f"\n\nПодробности журнала:\n{details}" if details else ""
    show_error(
        "Не удалось запустить локальный сервер на 127.0.0.1:8000.\n"
        "Проверьте, не занят ли порт 8000 другой программой."
        + suffix
    )
    return False


def stop_server(server: "uvicorn.Server | None", thread: threading.Thread | None) -> None:
    if server is None or thread is None:
        return
    server.should_exit = True
    thread.join(timeout=8.0)
    if thread.is_alive():
        server.force_exit = True
        thread.join(timeout=2.0)


def main() -> int:
    data_dir = USER_DATA
    log_path = data_dir / "logs" / "launcher.log"
    logging.basicConfig(
        filename=str(log_path),
        filemode="a",
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
        encoding="utf-8",
    )
    logging.info("Variant 24 launcher starting")

    if _IMPORT_ERROR is not None:
        message = f"Не удалось загрузить серверные модули: {_IMPORT_ERROR}"
        logging.exception(message)
        show_error(message)
        return 1

    game = client_path()
    if not game.is_file():
        message = (
            f"Не найден интерфейс программы:\n{game}\n\n"
            "Пересоберите приложение через scripts\\build_windows.bat."
        )
        logging.error(message)
        show_error(message)
        return 1

    server: uvicorn.Server | None = None
    server_thread: threading.Thread | None = None
    client_process: subprocess.Popen[bytes] | None = None
    client_log_handle = None
    server_log_handle = None

    try:
        # Reuse a healthy instance if the user already started the API manually.
        already_running = server_is_ready()
        if not already_running:
            server_log_path = data_dir / "logs" / "server.log"
            server_log_handle = open(server_log_path, "a", encoding="utf-8", buffering=1)
            handler = logging.StreamHandler(server_log_handle)
            handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(name)s: %(message)s"))
            for logger_name in ("uvicorn", "uvicorn.error", "uvicorn.access"):
                logger = logging.getLogger(logger_name)
                logger.handlers.clear()
                logger.addHandler(handler)
                logger.propagate = False
                logger.setLevel(logging.INFO)

            config = uvicorn.Config(
                app,
                host=HOST,
                port=PORT,
                log_config=None,
                access_log=False,
                lifespan="on",
            )
            server = uvicorn.Server(config)
            server_thread = threading.Thread(
                target=server.run,
                name="Variant24-API",
                daemon=True,
            )
            server_thread.start()
            if not wait_for_server(server, server_thread, server_log_path):
                stop_server(server, server_thread)
                server_log_handle.close()
                server_log_handle = None
                return 1
            logging.info("Embedded API server is ready")

        client_log_handle = open(data_dir / "logs" / "client.log", "a", encoding="utf-8", buffering=1)
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        cache_path = data_dir / "data" / "leaderboard_cache.json"
        client_process = subprocess.Popen(
            [str(game), "--", f"--cache-path={cache_path}"],
            cwd=str(data_dir),
            stdin=subprocess.DEVNULL,
            stdout=client_log_handle,
            stderr=subprocess.STDOUT,
            creationflags=flags,
        )
        logging.info("Godot client started (pid=%s)", client_process.pid)
        return_code = client_process.wait()
        logging.info("Godot client closed (exit=%s)", return_code)
        return int(return_code or 0)

    except Exception as exc:
        logging.exception("Launcher failed")
        show_error(f"Не удалось запустить программу:\n{exc}")
        return 1
    finally:
        if client_process is not None and client_process.poll() is None:
            try:
                client_process.terminate()
                client_process.wait(timeout=5.0)
            except Exception:
                try:
                    client_process.kill()
                except Exception:
                    pass
        stop_server(server, server_thread)
        if client_log_handle is not None:
            client_log_handle.close()
        if server_log_handle is not None:
            server_log_handle.close()
        logging.info("Variant 24 launcher stopped")


if __name__ == "__main__":
    raise SystemExit(main())
