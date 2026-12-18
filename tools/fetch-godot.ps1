# Downloads the pinned Godot 4.4.1-stable (Windows, editor + console) into tools\godot\ (gitignored).
# Run once after cloning:  powershell -ExecutionPolicy Bypass -File tools\fetch-godot.ps1
$ErrorActionPreference = "Stop"
$dir = Join-Path $PSScriptRoot "godot"
$exe = Join-Path $dir "Godot_v4.4.1-stable_win64.exe"
if (Test-Path $exe) { Write-Host "Godot 4.4.1 ist schon da: $exe"; exit 0 }
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$zip = Join-Path $dir "godot.zip"
Invoke-WebRequest "https://github.com/godotengine/godot/releases/download/4.4.1-stable/Godot_v4.4.1-stable_win64.exe.zip" -OutFile $zip
Expand-Archive $zip -DestinationPath $dir -Force
Remove-Item $zip
Write-Host "Fertig: $dir"
