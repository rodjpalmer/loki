@echo off
rem Compiles every .vert and .frag in a folder to SPIR-V (.vert.spv, .frag.spv)
rem for sdl:gpu. Needs glslc or glslangValidator on PATH: both come with the
rem Vulkan SDK (https://vulkan.lunarg.com).
rem   tools\shaders\compile.bat examples\3d\assets\shaders
setlocal enabledelayedexpansion
set "DIR=%~1"
if "%DIR%"=="" set "DIR=."

set "TOOL="
where glslc >nul 2>nul && set "TOOL=glslc"
if not defined TOOL (
    where glslangValidator >nul 2>nul && set "TOOL=glslangValidator"
)
if not defined TOOL (
    echo compile: neither glslc nor glslangValidator is on PATH ^(install the Vulkan SDK^)
    exit /b 1
)

set FAILED=0
for %%F in ("%DIR%\*.vert" "%DIR%\*.frag") do (
    if "!TOOL!"=="glslc" (
        glslc "%%F" -o "%%F.spv"
    ) else (
        glslangValidator -V --target-env vulkan1.0 -o "%%F.spv" "%%F" >nul
    )
    if errorlevel 1 (
        echo FAILED %%F
        set FAILED=1
    ) else (
        echo ok     %%F.spv
    )
)
exit /b !FAILED!
