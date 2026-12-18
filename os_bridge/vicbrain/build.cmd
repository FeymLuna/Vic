@echo off
rem Builds VicBrain (debug + release DLL) and activates the extension. Same toolchain as VicOS:
rem Python 3 with SCons, MSVC C++ build tools, godot-cpp submodule. No Vulkan SDK, no llama.cpp
rem build: the runtime DLLs come from tools\fetch-llama.ps1 and are loaded when Vic starts.
cd /d "%~dp0"
if not exist ..\vicos\godot-cpp\SConstruct (
  echo godot-cpp fehlt. Erst im Repo-Root: git submodule update --init
  exit /b 1
)
py -m SCons target=template_debug -j%NUMBER_OF_PROCESSORS% || exit /b 1
py -m SCons target=template_release -j%NUMBER_OF_PROCESSORS% || exit /b 1
copy /Y vicbrain.gdextension.in ..\vicbrain.gdextension >nul
echo VicBrain gebaut und aktiviert: os_bridge\bin\ + os_bridge\vicbrain.gdextension
