@echo off
rem Builds the loki runner (loki.exe) and copies the SDL3 DLLs it needs from
rem your Odin install next to it. Run from anywhere:  build.bat [extra odin flags]
rem   e.g.  build.bat -debug      (not -o: flags: -o:speed is already set)
setlocal
cd /d "%~dp0"

where odin >nul 2>nul
if errorlevel 1 (
    echo build: odin is not on PATH
    exit /b 1
)

rem `odin root` prints the install folder, with a trailing separator.
for /f "usebackq delims=" %%R in (`odin root`) do set "ODIN=%%R"
if not defined ODIN (
    echo build: "odin root" printed nothing
    exit /b 1
)
set "SDL=%ODIN%vendor\sdl3"
if not exist "%SDL%\SDL3.dll" set "SDL=%ODIN%\vendor\sdl3"
if not exist "%SDL%\SDL3.dll" (
    echo build: no SDL3.dll in %SDL%
    exit /b 1
)

odin build tools\loki -o:speed -out:loki.exe %*
if errorlevel 1 exit /b 1

odin build tools\loki-cli -o:speed -out:loki-cli.exe %*
if errorlevel 1 exit /b 1

odin build tools\loki-c -o:speed -out:loki-c.exe %*
if errorlevel 1 exit /b 1

odin build tools\loki-tp -o:speed -out:loki-tp.exe %*
if errorlevel 1 exit /b 1

rem /d copies only DLLs that are missing or newer, so rebuilding is quick.
rem The image folder also holds the libraries SDL3_image loads (png, webp, ...).
xcopy /d /y /q "%SDL%\SDL3.dll" . >nul
xcopy /d /y /q "%SDL%\image\*.dll" . >nul
xcopy /d /y /q "%SDL%\ttf\*.dll" . >nul
if errorlevel 1 (
    echo build: copying the DLLs failed - is loki.exe still running?
    exit /b 1
)

echo built loki.exe, loki-cli.exe, loki-c.exe, and loki-tp.exe  ^(SDL3 DLLs from %SDL%^)
echo try:  loki examples\loderunner\loderunner.loki
