@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
    python -m venv .venv
    if errorlevel 1 goto failure
)
".venv\Scripts\python.exe" -c "import streamlit, pandas, altair" >nul 2>&1
if errorlevel 1 (
    ".venv\Scripts\python.exe" -m pip install -r requirements.txt
    if errorlevel 1 goto failure
)
".venv\Scripts\python.exe" launch.py
if errorlevel 1 goto failure
exit /b 0
:failure
echo.
echo Chưa mở được app. Vui lòng xem thông báo phía trên.
pause
exit /b 1
