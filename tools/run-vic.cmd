@echo off
rem Starts Vic on the D3D12 driver (V-002). Vulkan makes the overlays opaque black on Windows
rem (Fey D-006), so the driver is forced here no matter how Godot would pick it.
rem Quit: tray icon (rose dot) > "Vic beenden".
cd /d "%~dp0.."
rem Fresh clone or wiped cache: import first (GPU import, not --headless), else the model is missing.
if not exist ".godot\imported" (
  echo Erster Start: importiere das Projekt ...
  "tools\godot\Godot_v4.4.1-stable_win64_console.exe" --path . --import
)
start "" "tools\godot\Godot_v4.4.1-stable_win64.exe" --path . --rendering-driver d3d12
