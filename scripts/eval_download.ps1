# Download all README-eval models into assets/models/<id>/ (skips complete files).
# URLs and expected sizes mirror lib/asr_models.dart. Also fetches the official
# FunASR llama.cpp runtime (llama-funasr-cli) + Fun-ASR-Nano GGUFs into
# test_audio/tools/funasr/.
$ErrorActionPreference = 'Continue'
$root = Join-Path $PSScriptRoot '..'
$dir = Join-Path $root 'assets\models'
$fun = Join-Path $root 'test_audio\tools\funasr'

$hf = 'https://huggingface.co/csukuangfj/sherpa-onnx-'
$hfb = 'https://huggingface.co/'

function Fetch($url, $out, $size) {
  if ((Test-Path $out) -and $size -and ((Get-Item $out).Length -eq $size)) {
    Write-Output "skip: $out"; return
  }
  New-Item -ItemType Directory -Force -Path (Split-Path $out) | Out-Null
  Write-Output "fetch: $url"
  curl.exe -sL --retry 3 -o "$out.part" $url
  if ($LASTEXITCODE -ne 0) { Write-Output "FAIL: $url"; return }
  Move-Item -Force "$out.part" $out
  $len = (Get-Item $out).Length
  if ($size -and $len -ne $size) { Write-Output "SIZE MISMATCH: $out got $len want $size" }
  else { Write-Output "ok: $out ($len bytes)" }
}

# ── Pass 2 dedicated models ──
Fetch "${hf}paraformer-zh-2023-09-14/resolve/main/model.int8.onnx" "$dir\paraformer-zh\model.int8.onnx" 243371218
Fetch "${hf}paraformer-zh-2023-09-14/resolve/main/tokens.txt" "$dir\paraformer-zh\tokens.txt" 75756

Fetch "${hf}punct-ct-transformer-zh-en-vocab272727-2024-04-12/resolve/main/model.onnx" "$dir\punct\model.onnx" 294372519

Fetch "${hfb}csukuangfj/sherpa-onnx-wenetspeech-yue-u2pp-conformer-ctc-zh-en-cantonese-int8-2025-09-10/resolve/main/model.int8.onnx" "$dir\wenet-yue\model.int8.onnx" 134698500
Fetch "${hfb}csukuangfj/sherpa-onnx-wenetspeech-yue-u2pp-conformer-ctc-zh-en-cantonese-int8-2025-09-10/resolve/main/tokens.txt" "$dir\wenet-yue\tokens.txt" 85361

Fetch "${hf}nemo-parakeet-tdt-0.6b-v2-int8/resolve/main/encoder.int8.onnx" "$dir\parakeet-v2\encoder.int8.onnx" 652184296
Fetch "${hf}nemo-parakeet-tdt-0.6b-v2-int8/resolve/main/decoder.int8.onnx" "$dir\parakeet-v2\decoder.int8.onnx" 7257753
Fetch "${hf}nemo-parakeet-tdt-0.6b-v2-int8/resolve/main/joiner.int8.onnx" "$dir\parakeet-v2\joiner.int8.onnx" 1739080
Fetch "${hf}nemo-parakeet-tdt-0.6b-v2-int8/resolve/main/tokens.txt" "$dir\parakeet-v2\tokens.txt" 9384

Fetch "${hfb}csukuangfj2/sherpa-onnx-moonshine-base-en-quantized-2026-02-27/resolve/main/encoder_model.ort" "$dir\moonshine-v2-en\encoder_model.ort" 31326816
Fetch "${hfb}csukuangfj2/sherpa-onnx-moonshine-base-en-quantized-2026-02-27/resolve/main/decoder_model_merged.ort" "$dir\moonshine-v2-en\decoder_model_merged.ort" 109424400
Fetch "${hfb}csukuangfj2/sherpa-onnx-moonshine-base-en-quantized-2026-02-27/resolve/main/tokens.txt" "$dir\moonshine-v2-en\tokens.txt" 549350

# ── Pass 1 draft models ──
Fetch "${hfb}csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/resolve/main/encoder.int8.onnx" "$dir\draft-zh-2025\encoder.int8.onnx" 161141793
Fetch "${hfb}csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/resolve/main/decoder.onnx" "$dir\draft-zh-2025\decoder.onnx" 5165083
Fetch "${hfb}csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/resolve/main/joiner.int8.onnx" "$dir\draft-zh-2025\joiner.int8.onnx" 1033416
Fetch "${hfb}csukuangfj/sherpa-onnx-streaming-zipformer-zh-int8-2025-06-30/resolve/main/tokens.txt" "$dir\draft-zh-2025\tokens.txt" 20628

Fetch "${hfb}Luigi/x-asr-zh-en-streaming-base-onnx-demo/resolve/main/encoder.int8.onnx" "$dir\draft-en-xasr\encoder.int8.onnx" 154891398
Fetch "${hfb}Luigi/x-asr-zh-en-streaming-base-onnx-demo/resolve/main/decoder.onnx" "$dir\draft-en-xasr\decoder.onnx" 11309085
Fetch "${hfb}Luigi/x-asr-zh-en-streaming-base-onnx-demo/resolve/main/joiner.int8.onnx" "$dir\draft-en-xasr\joiner.int8.onnx" 2581422
Fetch "${hfb}Luigi/x-asr-zh-en-streaming-base-onnx-demo/resolve/main/tokens.txt" "$dir\draft-en-xasr\tokens.txt" 59240

Fetch "${hfb}csukuangfj/sherpa-onnx-streaming-paraformer-trilingual-zh-cantonese-en/resolve/main/encoder.int8.onnx" "$dir\draft-yue-para\encoder.int8.onnx" 166362800
Fetch "${hfb}csukuangfj/sherpa-onnx-streaming-paraformer-trilingual-zh-cantonese-en/resolve/main/decoder.int8.onnx" "$dir\draft-yue-para\decoder.int8.onnx" 72062549
Fetch "${hfb}csukuangfj/sherpa-onnx-streaming-paraformer-trilingual-zh-cantonese-en/resolve/main/tokens.txt" "$dir\draft-yue-para\tokens.txt" 81289

# ── Fun-ASR-Nano: official llama.cpp runtime (Windows x64) + GGUF weights ──
Fetch 'https://github.com/modelscope/FunASR/releases/download/runtime-llamacpp-v0.2.6/funasr-llamacpp-windows-x64.zip' "$fun\funasr-llamacpp-windows-x64.zip" 0
if (Test-Path "$fun\funasr-llamacpp-windows-x64.zip") {
  Expand-Archive -Force "$fun\funasr-llamacpp-windows-x64.zip" "$fun\runtime"
  Get-ChildItem "$fun\runtime" -Recurse -Filter '*.exe' | ForEach-Object { Write-Output "cli: $($_.FullName)" }
}
Fetch 'https://huggingface.co/FunAudioLLM/Fun-ASR-Nano-GGUF/resolve/main/funasr-encoder-f16.gguf' "$fun\funasr-encoder-f16.gguf" 469331008
Fetch 'https://huggingface.co/FunAudioLLM/Fun-ASR-Nano-GGUF/resolve/main/qwen3-0.6b-q4km.gguf' "$fun\qwen3-0.6b-q4km.gguf" 484219776

Write-Output 'ALL DONE'
