@echo off
rem Build SleepOS and flash it to the board.  build.bat          -> build only
rem                                           build.bat flash    -> build, flash, open the serial monitor
rem The board shows up as a CH343 serial port; set PORT if it is not COM5.
if "%PORT%"=="" set PORT=COM5
call C:\esp\esp-idf-v5.4.2\export.bat >nul
cd /d "%~dp0"
if "%1"=="flash" (
    idf.py -p %PORT% build flash monitor
) else (
    idf.py build
)
