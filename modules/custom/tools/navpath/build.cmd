@echo off
rem Builds navpath.exe and navground.exe (the generators of realistic travel, TRAVEL_DATA.md) with Detour and zlib from a server
rem checkout's CPM cache.
rem   build.cmd [cpm cache folder]   default: this checkout's .cpm-cache
rem It needs <cache>\recastnavigation\*\Detour and <cache>\zlib\* (zlib reads the .ximesh collision meshes).
rem Needs Visual Studio 2026 (vcvars64). The programs are not committed.
setlocal
set "CACHE=%~1"
if "%CACHE%"=="" set "CACHE=%~dp0..\..\..\..\.cpm-cache"
set "DT="
set "ZL="
for /d %%D in ("%CACHE%\recastnavigation\*") do if exist "%%D\Detour\Include\DetourNavMesh.h" set "DT=%%D\Detour"
for /d %%D in ("%CACHE%\zlib\*") do if exist "%%D\inflate.c" set "ZL=%%D"
if "%DT%"=="" (
    echo Detour not found under %CACHE%: pass a server checkout's .cpm-cache folder
    exit /b 1
)
if "%ZL%"=="" (
    echo zlib not found under %CACHE%: pass a server checkout's .cpm-cache folder
    exit /b 1
)
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul
set "ZINC=%TEMP%\navpath_zconf"
if not exist "%ZINC%" mkdir "%ZINC%"
rem the zlib checkout keeps its own zconf.h as zconf.h.included (its CMake writes the real one into the build folder)
if exist "%ZL%\zconf.h" (copy /y "%ZL%\zconf.h" "%ZINC%\zconf.h" >nul) else (copy /y "%ZL%\zconf.h.included" "%ZINC%\zconf.h" >nul)
pushd "%~dp0"
set "SRC=%~dp0..\..\..\..\src"
set "FLAGS=/nologo /O2 /EHsc /std:c++20 /DNOMINMAX /I"%DT%\Include" /I"%ZL%" /I"%ZINC%" /I"%SRC%" /I"%~dp0..\..\cpp""
set "LIBS="%DT%\Source\DetourAlloc.cpp" "%DT%\Source\DetourAssert.cpp" "%DT%\Source\DetourCommon.cpp" "%DT%\Source\DetourNavMesh.cpp" "%DT%\Source\DetourNavMeshQuery.cpp" "%DT%\Source\DetourNode.cpp" "%ZL%\adler32.c" "%ZL%\crc32.c" "%ZL%\inflate.c" "%ZL%\inffast.c" "%ZL%\inftrees.c" "%ZL%\zutil.c""
cl %FLAGS% navpath.cpp %LIBS% /Fe:navpath.exe
set RC=%ERRORLEVEL%
cl %FLAGS% navground.cpp "%SRC%\map\navmesh\path_inset.cpp" %LIBS% /Fe:navground.exe
if not "%ERRORLEVEL%"=="0" set RC=1
del /q *.obj 2>nul
popd
exit /b %RC%
