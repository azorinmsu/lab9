"""Run API, Godot unit, and real HTTP integration suites. No cloud required."""
from __future__ import annotations
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]


def run(args, cwd=ROOT):
    print("\n>", " ".join(map(str, args)), flush=True)
    result = subprocess.run(list(map(str, args)), cwd=cwd, text=True, capture_output=True, timeout=90)
    print(result.stdout, end="")
    print(result.stderr, end="", file=sys.stderr)
    if result.returncode or "SCRIPT ERROR" in result.stdout + result.stderr or "FAIL " in result.stdout + result.stderr:
        raise SystemExit(result.returncode or 1)


def main():
    godot = os.getenv("GODOT_BIN") or shutil.which("godot") or shutil.which("godot4")
    if not godot:
        raise SystemExit("Godot not found. Set GODOT_BIN to the Godot 4.5.1 executable.")
    run([sys.executable, "-m", "pytest", "tests", "-q"], ROOT / "server")
    run([godot, "--headless", "--path", ROOT / "godot", "--script", "res://tests/test_runner.gd"])
    run([godot, "--headless", "--path", ROOT / "godot", "--script", "res://tests/layout_runner.gd"])
    with tempfile.TemporaryDirectory(prefix="topic24-test-") as directory:
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        env = os.environ.copy()
        env.update(LEADERBOARD_DB=str(Path(directory) / "test.sqlite3"), DEMO_MODE="1", LIVE_UPDATES="1")
        # Let the OS select a free port; a very small release/bind race remains.
        with open(Path(directory) / "api.log", "w+") as log:
            proc = subprocess.Popen([sys.executable, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(port)],
                                    cwd=ROOT / "server", env=env, stdout=log, stderr=log)
            url = f"http://127.0.0.1:{port}"
            try:
                for _ in range(100):
                    if proc.poll() is not None:
                        log.seek(0)
                        raise RuntimeError("API stopped: " + log.read())
                    try:
                        with urlopen(url + "/health", timeout=0.2) as response:
                            if response.status == 200:
                                break
                    except Exception:
                        time.sleep(0.1)
                else:
                    raise RuntimeError("API startup timed out")
                run([godot, "--headless", "--path", ROOT / "godot", "--script", "res://tests/integration_runner.gd", "--", "--api-url=" + url])
                run([godot, "--headless", "--path", ROOT / "godot", "--script", "res://tests/arena_integration_runner.gd", "--", "--api-url=" + url, "--cache-path=" + str(Path(directory) / "arena-cache.json")])
                # The dedicated leaderboard scene remains as a diagnostic panel for TTL/network fault injection.
                run([godot, "--headless", "--path", ROOT / "godot", "leaderboard.tscn", "--", "--api-url=" + url, "--check-auto", "--cache-path=" + str(Path(directory) / "ui-cache.json")])
                run([godot, "--headless", "--path", ROOT / "godot", "leaderboard.tscn", "--", "--api-url=" + url, "--check-paused", "--cache-path=" + str(Path(directory) / "pause-cache.json")])
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
    print("\nALL SUITES PASSED")


if __name__ == "__main__":
    main()
