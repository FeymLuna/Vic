@echo off
rem Builds VicOS (debug + release DLL) and activates the extension.
rem Needs: Python 3 with SCons (py -m pip install scons), MSVC C++ build tools, and the
rem godot-cpp submodule (git submodule update --init).
cd /d "%~dp0"
if not exist godot-cpp\SConstruct (
  echo godot-cpp fehlt. Erst im Repo-Root: git submodule update --init
  exit /b 1
)
py -m SCons target=template_debug -j%NUMBER_OF_PROCESSORS% || exit /b 1
py -m SCons target=template_release -j%NUMBER_OF_PROCESSORS% || exit /b 1
copy /Y vicos.gdextension.in ..\vicos.gdextension >nul
echo VicOS gebaut und aktiviert: os_bridge\bin\ + os_bridge\vicos.gdextension
