# 串流草稿(Pass-1)候選模型評測:3 現任基線 + 3 候選,probe_stream.dart 整檔
# 連續解碼(鏡像 app draft 路徑)→ cer.py 彙整。
# 模型:基線在 assets\models(fetch_models 下載),候選在 test_audio\models
# (gitignored;en-nemotron-1120 與 en-kroko 的檔名已重命名對齊 probe_stream)。
# 產物:test_audio\hyp\<id>.txt、<id>.log、results_drafts.txt(獨立,不覆蓋
# results.txt / results_candidates.txt)。單列失敗不中斷;刪 hyp 檔可重測。
$ErrorActionPreference = 'Continue'
$root = Join-Path $PSScriptRoot '..'
$audio = Join-Path $root 'test_audio'
$am = Join-Path $root 'assets\models'
$cm = Join-Path $audio 'models'
$hyp = Join-Path $audio 'hyp'
New-Item -ItemType Directory -Force -Path $hyp | Out-Null

# ── sherpa DLL(pub cache, x64)──
$dllDir = Get-ChildItem "$env:LOCALAPPDATA\Pub\Cache\hosted\pub.dev" -Directory -Filter 'sherpa_onnx_windows-*' |
  Sort-Object Name -Descending | Select-Object -First 1
$dllPath = Join-Path $dllDir.FullName 'windows\x64'
$env:PATH = "$dllPath;$env:PATH"
$env:SHERPA_ORT_DLL = Join-Path $dllPath 'onnxruntime.dll'

# ── 音長(由 16k 檔大小反推)──
function Dur($wav) { [math]::Round(((Get-Item $wav).Length - 44) / 32000, 1) }

# ── 矩陣:id / wav / 參考逐字稿 / probe_stream 參數 ──
# X-ASR 需 blankPenalty 1.5(與 app 一致);nemotron 用 nemo_transducer。
$rows = @(
  @{ id = 'zh-draft-base'; wav = '16k-ch.wav';  ref = 'ch.txt';  args = @('--model', "$am\draft-zh-2025", '--model-type', 'zipformer2') },
  @{ id = 'en-draft-base'; wav = '16k-eng.wav'; ref = 'eng.txt'; args = @('--model', "$am\draft-en-xasr", '--model-type', 'zipformer2', '--blank-penalty', '1.5') },
  @{ id = 'yue-draft-base'; wav = '16k-yue.wav'; ref = 'yue.txt'; args = @('--model', "$am\draft-yue-para", '--kind', 'paraformer') },
  @{ id = 'zh-xl';          wav = '16k-ch.wav';  ref = 'ch.txt';  args = @('--model', "$cm\zh-xl", '--model-type', 'zipformer2') },
  @{ id = 'en-nemotron-1120'; wav = '16k-eng.wav'; ref = 'eng.txt'; args = @('--model', "$cm\en-nemotron-1120", '--model-type', 'nemo_transducer') },
  @{ id = 'en-kroko';       wav = '16k-eng.wav'; ref = 'eng.txt'; args = @('--model', "$cm\en-kroko", '--model-type', 'zipformer2') }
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
    dart run scripts/probe_stream.dart $wav @($r.args) --out $out 1> $log 2>&1
    # dart ffi 關閉可能回非零碼;以 hyp 檔存在為準。
    if (-not (Test-Path $out)) { Write-Output "FAIL: $id(見 $log)"; $results += "FAIL`t$id"; continue }
  }
  $raw = Get-Content $log -Raw -Encoding utf8
  $rtf = [regex]::Match($raw, 'PERF .*?rtf=([\d.]+)').Groups[1].Value
  $cer = python scripts/cer.py $ref $out 2>&1
  $line = "$id`tRTF=${rtf}`t$cer"
  Write-Output $line
  $results += $line
}

$results | Out-File (Join-Path $hyp 'results_drafts.txt') -Encoding utf8
Write-Output '=== 彙總(亦存 test_audio/hyp/results_drafts.txt)==='
$results | ForEach-Object { Write-Output $_ }
