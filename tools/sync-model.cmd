@echo off
rem Copies the current Vic model from the working folder into the project and reimports it (V-004).
rem The VRM is NOT in git. Source can be overridden:  set VIC_MODEL_SRC=D:\path\Vic.vrm
setlocal
cd /d "%~dp0.."
if "%VIC_MODEL_SRC%"=="" set "VIC_MODEL_SRC=%USERPROFILE%\Cowork\Projects\Vic\Victoria-Vane.vrm"
if not exist "%VIC_MODEL_SRC%" (
  echo Modell nicht gefunden: %VIC_MODEL_SRC%
  exit /b 1
)
copy /Y "%VIC_MODEL_SRC%" "character\model\Victoria-Vane.vrm" >nul || exit /b 1
echo Kopiert: %VIC_MODEL_SRC%
rem GPU import on purpose: a --headless import uses the dummy renderer and breaks textures.
"tools\godot\Godot_v4.4.1-stable_win64_console.exe" --path . --import
echo Import fertig. Starten mit tools\run-vic.cmd
