@echo off
rem Builds and runs the stand-alone C++ tests of the bots' walking (no server needed): tools\tests\run_cpp_tests.cmd [cpm cache]
rem Needs Visual Studio 2026 and Detour from a configured build's .cpm-cache (default: this checkout's).
setlocal
pushd "%~dp0..\.."
set "CACHE=%~1"
if "%CACHE%"=="" set "CACHE=.cpm-cache"
set "DT="
for /d %%D in ("%CACHE%\recastnavigation\*") do if exist "%%D\Detour\Include\DetourNavMesh.h" set "DT=%%D\Detour"
if "%DT%"=="" (
    echo Detour not found under %CACHE%: configure the server build first
    popd & exit /b 1
)
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul
set "OUT=%TEMP%\xi-cpp-tests"
if not exist "%OUT%" mkdir "%OUT%"
set "FLAGS=/nologo /W3 /EHsc /std:c++20 /DNOMINMAX /UNDEBUG /Isrc /I%DT%\Include /Fo%OUT%\"
cl %FLAGS% /Fe%OUT%\test_bot_navigation.exe tools\tests\test_bot_navigation.cpp >"%OUT%\build.log" && "%OUT%\test_bot_navigation.exe" || goto failed
cl %FLAGS% /Fe%OUT%\test_travel_path.exe tools\tests\test_travel_path.cpp src\map\navmesh\path_inset.cpp %DT%\Source\*.cpp >"%OUT%\build.log" && "%OUT%\test_travel_path.exe" || goto failed
popd & exit /b 0
:failed
type "%OUT%\build.log"
popd & exit /b 1
