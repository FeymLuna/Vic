@echo off
rem Opens Vic in the PINNED Godot 4.4.1 editor (V-001). Never open this project with another
rem Godot version: it migrates project.godot and rewrites the import cache (Fey D-005).
cd /d "%~dp0.."
if not exist "tools\godot\Godot_v4.4.1-stable_win64.exe" (
  echo Godot fehlt. Erst: powershell -ExecutionPolicy Bypass -File tools\fetch-godot.ps1
  exit /b 1
)
start "" "tools\godot\Godot_v4.4.1-stable_win64.exe" --path . --editor
