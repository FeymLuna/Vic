@echo off
rem A/B test of the repetition guard on the REAL Gemma (guard off, then on). Runs only the brain
rem inside a headless Godot (VicBrain + llama.cpp DLLs), no Vic on the desktop. Needs the GPU free (about 8 GB VRAM).
rem Usage: tools\brain-eval.cmd <scenarios.json> <out-dir> [samples]
rem Example: tools\brain-eval.cmd %USERPROFILE%\Cowork\Projects\Vic\brain-test\scenarios.json %USERPROFILE%\Cowork\Projects\Vic\brain-test\eval 3
cd /d "%~dp0.."
if "%~2"=="" (
  echo Aufruf: tools\brain-eval.cmd ^<scenarios.json^> ^<ausgabe-ordner^> [durchlaeufe]
  exit /b 2
)
"tools\godot\Godot_v4.4.1-stable_win64_console.exe" --headless --path . -s res://tests/brain_eval.gd -- "%~1" "%~2" %3
