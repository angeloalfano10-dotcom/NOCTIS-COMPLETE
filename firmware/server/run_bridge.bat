@echo off
rem Start the NOCTIS bridge (Google Calendar + voice changes for every board in boards.json).
set "PATH=%LOCALAPPDATA%\Programs\Python\Python312;%PATH%"
cd /d "%~dp0"
python -m pip install --quiet -r requirements.txt
python noctis_bridge.py %*
