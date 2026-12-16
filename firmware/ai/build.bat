@echo off
rem Build the NOCTIS assistant firmware (Xiaozhi + SleepOS UI) and optionally flash it.
rem   build.bat          build only
rem   build.bat flash    build, flash and open the serial monitor (PORT defaults to COM5)
rem Needs ESP-IDF 6.1 in C:\esp\esp-idf-v6.1 and Python 3.10+ (IDF 6 won't run on 3.9).
if "%PORT%"=="" set PORT=COM5
set "PATH=%LOCALAPPDATA%\Programs\Python\Python312;%LOCALAPPDATA%\Programs\Python\Python312\Scripts;%PATH%"
call C:\esp\esp-idf-v6.1\export.bat >nul || exit /b 1
cd /d "%~dp0xiaozhi-esp32"
if not exist sdkconfig (
    idf.py -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.defaults.esp32s3;main/boards/noctis/sdkconfig.noctis" set-target esp32s3 || exit /b 1
)
if "%1"=="flash" (
    idf.py -p %PORT% build flash monitor
) else (
    idf.py build
)
