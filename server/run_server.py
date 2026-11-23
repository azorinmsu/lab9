"""Standalone entry point for the Variant 24 FastAPI server.

This file is used only when building a separate Variant24Server.exe.
The normal all-in-one Variant24.exe uses launcher/launcher.py instead.
"""
from __future__ import annotations

import os
from pathlib import Path


def get_data_dir() -> Path:
    """Keep the SQLite database outside the PyInstaller temporary folder."""
    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        base = Path(local_app_data)
    else:
        base = Path.home() / "AppData" / "Local"
    data_dir = base / "Variant24" / "data"
    data_dir.mkdir(parents=True, exist_ok=True)
    return data_dir


# Configure persistent storage BEFORE importing app.main, because the module
# creates the FastAPI app at import time and reads LEADERBOARD_DB then.
os.environ.setdefault(
    "LEADERBOARD_DB", str(get_data_dir() / "leaderboard.sqlite3")
)
os.environ.setdefault("PYTHONUTF8", "1")

import uvicorn  # noqa: E402  (must be imported after environment setup)
from app.main import app  # noqa: E402


if __name__ == "__main__":
    uvicorn.run(
        app,
        host="127.0.0.1",
        port=8000,
        log_level="info",
        access_log=False,
    )
