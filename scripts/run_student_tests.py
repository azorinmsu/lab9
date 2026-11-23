#!/usr/bin/env python3
"""Run the student lab templates.

This script starts only the files under godot/tests/student and
server/tests/student. It is not a replacement for test_all.py and does not
launch the project-wide suite.
"""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / "server"
GODOT_TESTS = ROOT / "godot" / "tests" / "student"


def run(args: list[str], cwd: Path) -> int:
    print("\n>", " ".join(args), flush=True)
    completed = subprocess.run(args, cwd=cwd)
    return completed.returncode


def main() -> int:
    python_dir = SERVER / "tests" / "student"
    if not python_dir.is_dir():
        print(f"Student Python tests not found: {python_dir}", file=sys.stderr)
        return 1
    python_code = run(
        [
            sys.executable,
            "-m",
            "pytest",
            "tests/student",
            "-q",
            "-o",
            "norecursedirs=__pycache__",
        ],
        SERVER,
    )
    godot = os.getenv("GODOT_BIN") or shutil.which("godot") or shutil.which("godot4")
    if not godot:
        print(
            "\nGodot student scripts were not started: Godot 4.5.1 was not found. "
            "Set GODOT_BIN and run this script again.",
            file=sys.stderr,
        )
        return python_code or 2
    godot_code = 0
    scripts = sorted(GODOT_TESTS.glob("test_*.gd"))
    if not scripts:
        print(f"No GDScript student templates in {GODOT_TESTS}", file=sys.stderr)
        return python_code or 1
    for script in scripts:
        relative = script.relative_to(ROOT / "godot").as_posix()
        code = run(
            [godot, "--headless", "--path", str(ROOT / "godot"), "--script", f"res://{relative}"],
            ROOT,
        )
        if code != 0:
            godot_code = code
    return python_code or godot_code


if __name__ == "__main__":
    raise SystemExit(main())
