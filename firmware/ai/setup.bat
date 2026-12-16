@echo off
rem Fetch Xiaozhi (pinned) and apply the NOCTIS changes. Run once, then build.bat.
cd /d "%~dp0"
if not exist xiaozhi-esp32 git clone https://github.com/78/xiaozhi-esp32.git xiaozhi-esp32 || exit /b 1
cd xiaozhi-esp32
git checkout 7e69845d818553ac045efbcde746b22bef6eecf6 || exit /b 1
git apply --whitespace=nowarn ..\noctis-overlay\xiaozhi-changes.patch || exit /b 1
rem over-the-air updates (docs/OTA.md): applied on top, whitespace-tolerant so it fits Windows line endings
git apply --whitespace=nowarn --ignore-whitespace ..\noctis-overlay\ota-changes.patch || exit /b 1
xcopy /E /I /Y ..\noctis-overlay\board main\boards\noctis >nul
copy /Y ..\noctis-overlay\chimes\*.ogg main\assets\common\ >nul
echo Done. Now run build.bat
