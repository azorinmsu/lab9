@echo off
chcp 65001 >nul
cd /d "%~dp0server"
where py >nul 2>nul
if %errorlevel% equ 0 (py -3 -m venv .venv) else (python -m venv .venv)
if errorlevel 1 goto fail
.venv\Scripts\python.exe -m pip install -r requirements.txt
if errorlevel 1 goto fail
.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8000
goto end
:fail
echo Install Python 3.10+ and enable Add Python to PATH.
pause
:end
