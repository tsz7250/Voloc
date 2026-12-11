# 排行榜候選模型評測(Open ASR Leaderboard v1.18.2 開源權重區):
# 6 列,Qwen3-ASR 0.6B / sense-voice-funasr-nano / whisper-large-v3-turbo /
# parakeet-ultra。模型在 test_audio\models\<id>(gitignored,手動下載)。
# 產物:test_audio\hyp\<id>.txt(純轉錄)、<id>.log(效能行)、
#       results_candidates.txt(彙總,不覆蓋 README 陣容的 results.txt)。
# 單列失敗不中斷整批;重跑會跳過已有 hyp 的列(刪掉該 hyp 即重測)。
$ErrorActionPreference = 'Continue'
$root = Join-Path $PSScriptRoot '..'
$audio = Join-Path $root 'test_audio'
$models = Join-Path $audio 'models'
$hyp = Join-Path $audio 'hyp'
New-Item -ItemType Directory -Force -Path $hyp | Out-Null
$punct = Join-Path $root 'assets\models\punct\model.onnx'

# ── sherpa DLL(pub cache, x64)──
$dllDir = Get-ChildItem "$env:LOCALAPPDATA\Pub\Cache\hosted\pub.dev" -Directory -Filter 'sherpa_onnx_windows-*' |
  Sort-Object Name -Descending | Select-Object -First 1
$dllPath = Join-Path $dllDir.FullName 'windows\x64'
$env:PATH = "$dllPath;$env:PATH"
$env:SHERPA_ORT_DLL = Join-Path $dllPath 'onnxruntime.dll'

# ── 音長(由 16k 檔大小反推)──
function Dur($wav) { [math]::Round(((Get-Item $wav).Length - 44) / 32000, 1) }

# ── 矩陣:id / wav / 參考逐字稿 / transcribe.dart 參數 ──
# Qwen3 自帶標點;whisper-turbo 自帶標點;其餘配共享標點模型。
$rows = @(
  @{ id = 'zh-qwen3';          wav = '16k-ch.wav';  ref = 'ch.txt';  args = @('--model', "$models\qwen3-asr-0.6b", '--kind', 'qwen3-asr') },
  @{ id = 'zh-sv-funasr-nano'; wav = '16k-ch.wav';  ref = 'ch.txt';  args = @('--model', "$models\sv-funasr-nano", '--kind', 'sensevoice', '--punct', $punct) },
  @{ id = 'zh-whisper-turbo';  wav = '16k-ch.wav';  ref = 'ch.txt';  args = @('--model', "$models\whisper-turbo", '--kind', 'whisper-turbo', '--lang', 'zh') },
  @{ id = 'yue-qwen3-hk';      wav = '16k-yue.wav'; ref = 'yue.txt'; args = @('--model', "$models\qwen3-asr-0.6b-hk", '--kind', 'qwen3-asr') },
  @{ id = 'yue-qwen3-base';    wav = '16k-yue.wav'; ref = 'yue.txt'; args = @('--model', "$models\qwen3-asr-0.6b", '--kind', 'qwen3-asr') },
  @{ id = 'en-parakeet-ultra'; wav = '16k-eng.wav'; ref = 'eng.txt'; args = @('--model', "$models\parakeet-ultra", '--kind', 'transducer', '--punct', $punct) }
)

$results = @()
foreach ($r in $rows) {
  $id = $r.id
  $wav = Join-Path $audio $r.wav
  $ref = Join-Path $audio $r.ref
  $out = Join-Path $hyp "$id.txt"
  $log = Join-Path $hyp "$id.log"
  $dur = Dur $wav
  Write-Output "=== $id (dur=${dur}s) ==="
  if (Test-Path $out) {
    Write-Output 'skip(已存在 hyp)— 刪除 hyp 檔可重測'
  }
  else {
    dart run scripts/transcribe.dart $wav @($r.args) --vad --out $out 1> $log 2>&1
    # dart ffi 關閉可能回非零碼;以 hyp 檔存在為準。
    if (-not (Test-Path $out)) { Write-Output "FAIL: $id(見 $log)"; $results += "FAIL`t$id"; continue }
  }
  # 效能行 + CER/WER(同 eval_readme.ps1 的解析方式)
  $raw = Get-Content $log -Raw -Encoding utf8
  $rtf = [regex]::Match($raw, 'PERF .*?rtf=([\d.]+)').Groups[1].Value
  if (-not $rtf) { $rtf = [regex]::Match($raw, 'TF ([\d.]+)').Groups[1].Value }
  $cer = python scripts/cer.py $ref $out 2>&1
  $line = "$id`tRTF=${rtf}`t$cer"
  Write-Output $line
  $results += $line
}

$results | Out-File (Join-Path $hyp 'results_candidates.txt') -Encoding utf8
Write-Output '=== 彙總(亦存 test_audio/hyp/results_candidates.txt)==='
$results | ForEach-Object { Write-Output $_ }
