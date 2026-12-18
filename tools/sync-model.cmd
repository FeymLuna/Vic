@echo off
rem Copies the current Vic model (and baked body clips) from the working folder into the project and reimports it (V-004).
rem The VRM is NOT in git. By default the NEWEST Victoria-Vane*.vrm in the working folder wins
rem (v03 is named Victoria-Vane-v03.vrm). Force a file:  set VIC_MODEL_SRC=D:\path\Vic.vrm
setlocal
cd /d "%~dp0.."
if "%VIC_MODEL_DIR%"=="" set "VIC_MODEL_DIR=%USERPROFILE%\Cowork\Projects\Vic"
if "%VIC_MODEL_SRC%"=="" (
  for /f "delims=" %%F in ('dir /b /o-d /a-d "%VIC_MODEL_DIR%\Victoria-Vane*.vrm" 2^>nul') do (
    if not defined VIC_MODEL_SRC set "VIC_MODEL_SRC=%VIC_MODEL_DIR%\%%F"
  )
)
if not exist "%VIC_MODEL_SRC%" (
  echo Kein Modell gefunden in %VIC_MODEL_DIR% ^(Victoria-Vane*.vrm^)
  exit /b 1
)
copy /Y "%VIC_MODEL_SRC%" "character\model\Victoria-Vane.vrm" >nul || exit /b 1
echo Kopiert: %VIC_MODEL_SRC%
rem Body clips (baked .res, Mixamo-derived, V-014): also outside git. Copied if the folder exists.
if exist "%VIC_MODEL_DIR%\anim\*.res" (
  if not exist "character\anim" mkdir "character\anim"
  copy /Y "%VIC_MODEL_DIR%\anim\*.res" "character\anim\" >nul && echo Clips kopiert aus %VIC_MODEL_DIR%\anim
)
rem GPU import on purpose: a --headless import uses the dummy renderer and breaks textures.
"tools\godot\Godot_v4.4.1-stable_win64_console.exe" --path . --import
echo Import fertig. Starten mit tools\run-vic.cmd
