@echo off
rem Build and run the NOCTIS simulator (480x480 window).
set "GCC=%LOCALAPPDATA%\Microsoft\WinGet\Packages"
for /d %%d in ("%GCC%\BrechtSanders.WinLibs*") do set "PATH=%%d\mingw64\bin;%PATH%"
cd /d "%~dp0"
if not exist build cmake -S . -B build -G Ninja -DCMAKE_C_COMPILER=gcc -DCMAKE_BUILD_TYPE=Release
cmake --build build || exit /b 1
build\noctis_sim.exe
