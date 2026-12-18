# Downloads the pinned llama.cpp b10621 (Windows, Vulkan) into tools\llama\ (gitignored).
# VicBrain loads these DLLs (llama.dll, ggml*.dll) at runtime; the Gemma 4 model itself is NOT fetched.
# Run once:  powershell -ExecutionPolicy Bypass -File tools\fetch-llama.ps1
$ErrorActionPreference = "Stop"
$tag = "b10621"
# SHA-256 of the Vulkan zip Feym downloaded for the voice audition on 2026-12-18 (same release).
$sha = "2672d85bf87c8280d94dee01eb6a86280046878f70a07d786a93637fa9081163"
$dir = Join-Path $PSScriptRoot "llama"
$exe = Join-Path $dir "llama.dll"
if (Test-Path $exe) { Write-Host "llama.cpp ist schon da: $exe"; exit 0 }
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$zip = Join-Path $dir "llama.zip"
Invoke-WebRequest "https://github.com/ggml-org/llama.cpp/releases/download/$tag/llama-$tag-bin-win-vulkan-x64.zip" -OutFile $zip
$got = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
if ($got -ne $sha) {
  Remove-Item $zip
  throw "Pruefsumme stimmt nicht ($got). Nichts entpackt."
}
Expand-Archive $zip -DestinationPath $dir -Force
Remove-Item $zip
Write-Host "Fertig: $exe"
