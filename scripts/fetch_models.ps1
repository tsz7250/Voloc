# Download ASR models into assets/models/ (skips files that already exist).
$ErrorActionPreference = 'Stop'
$dir = Join-Path $PSScriptRoot '..\assets\models'
$base = 'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models'
$tmp = Join-Path $env:TEMP ('models_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path "$dir\zipformer", "$dir\sensevoice", $tmp | Out-Null

function Fetch($url, $out) {
  if ((Test-Path $out) -and ((Get-Item $out).Length -gt 0)) { Write-Output "skip: $out"; return }
  Write-Output "fetch: $url"
  curl.exe -sL -o $out $url
}

Fetch "$base/sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20-mobile.tar.bz2" "$tmp\zipformer.tar.bz2"
Fetch "$base/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2" "$tmp\sensevoice.tar.bz2"
Fetch "$base/silero_vad.onnx" "$dir\silero_vad.onnx"

tar -xjf "$tmp\zipformer.tar.bz2" -C $tmp
tar -xjf "$tmp\sensevoice.tar.bz2" -C $tmp
$z = "$tmp\sherpa-onnx-streaming-zipformer-bilingual-zh-en-2023-02-20-mobile"
$s = "$tmp\sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09"

Copy-Item "$z\encoder-epoch-99-avg-1.int8.onnx" "$dir\zipformer\encoder.int8.onnx" -Force
Copy-Item "$z\decoder-epoch-99-avg-1.onnx"      "$dir\zipformer\decoder.onnx" -Force
Copy-Item "$z\joiner-epoch-99-avg-1.int8.onnx"  "$dir\zipformer\joiner.int8.onnx" -Force
Copy-Item "$z\tokens.txt"                       "$dir\zipformer\tokens.txt" -Force
Copy-Item "$s\model.int8.onnx"                  "$dir\sensevoice\model.int8.onnx" -Force
Copy-Item "$s\tokens.txt"                       "$dir\sensevoice\tokens.txt" -Force

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Output "models ready in $dir"
