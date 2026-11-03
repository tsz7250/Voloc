# Download ASR models into assets/models/ (skips files that already exist).
# Only the Silero VAD is bundled — every ASR model (offline final + streaming
# draft) downloads at first launch or in the background (lib/asr_models.dart).
$ErrorActionPreference = 'Stop'
$dir = Join-Path $PSScriptRoot '..\assets\models'
$base = 'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models'
$tmp = Join-Path $env:TEMP ('models_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $dir, $tmp | Out-Null

function Fetch($url, $out) {
  if ((Test-Path $out) -and ((Get-Item $out).Length -gt 0)) { Write-Output "skip: $out"; return }
  Write-Output "fetch: $url"
  curl.exe -sL -o $out $url
}

Fetch "$base/silero_vad.onnx" "$dir\silero_vad.onnx"

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "models ready in $dir"
