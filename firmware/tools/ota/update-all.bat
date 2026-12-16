@echo off
rem Updates every NOCTIS on this Wi-Fi to the latest published release. Double-click, or run in a terminal.
rem   update-all.bat            update everything that is behind
rem   update-all.bat --list     only show what is found
rem Needs Python 3 (python.org, "Add to PATH"). If Windows asks about the network, choose "Private networks".
cd /d "%~dp0"
python update_all.py %*
echo.
pause
