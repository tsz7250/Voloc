# README 模型陣容重測驅動:9 sherpa 列 + 1 Fun-ASR 列,逐一轉錄 → cer.py → 彙總表。
# 產物:test_audio/hyp/<id>.txt(純轉錄)、<id>.log(效能行)、results.txt(彙總)。
# 單列失敗不中斷整批;重跑會跳過已有 hyp 的列(刪掉該 hyp 即重測)。
$ErrorActionPreference = 'Continue'
$root = Join-Path $PSScriptRoot '..'
$audio = Join-Path $root 'test_audio'
$models = Join-Path $root 'assets\models'
$hyp = Join-Path $audio 'hyp'
New-Item -ItemType Directory -Force -Path $hyp | Out-Null
$funasrCli = Join-Path $audio 'tools\funasr\runtime-avx2\llama-funasr-cli.exe'
$funasrEnc = Join-Path $audio 'tools\funasr\funasr-encoder-f16.gguf'
$funasrLlm = Join-Path $audio 'tools\funasr\qwen3-0.6b-q4km.gguf'
$punct = Join-Path $models 'punct\model.onnx'

# ── sherpa DLL(pub cache, x64)──
$dllDir = Get-ChildItem "$env:LOCALAPPDATA\Pub\Cache\hosted\pub.dev" -Directory -Filter 'sherpa_onnx_windows-*' |
  Sort-Object Name -Descending | Select-Object -First 1
$dllPath = Join-Path $dllDir.FullName 'windows\x64'
$env:PATH = "$dllPath;$env:PATH"
$env:SHERPA_ORT_DLL = Join-Path $dllPath 'onnxruntime.dll'

# ── 音長(由 16k 檔大小反推)──
function Dur($wav) { [math]::Round(((Get-Item $wav).Length - 44) / 32000, 1) }

# ── 矩陣:id / 工具 / 參數 / wav / 逐字稿 / README 準確率 / README RTF ──
$rows = @(
  @{ id = 'zh-funasr';       tool = 'funasr';  wav = '16k-ch.wav';  ref = 'ch.txt';  readme = 'CER 4.83%';  rrtf = '0.17' },
  @{ id = 'zh-paraformer';   tool = 'sherpa';  wav = '16k-ch.wav';  ref = 'ch.txt';  readme = 'CER 6.17%';  rrtf = '0.06'; args = @('--model', "$models\paraformer-zh", '--kind', 'paraformer', '--punct', $punct) },
  @{ id = 'zh-sensevoice';   tool = 'sherpa';  wav = '16k-ch.wav';  ref = 'ch.txt';  readme = 'CER 7.43%';  rrtf = '0.04'; args = @('--lang', 'zh', '--punct', $punct) },
  @{ id = 'yue-wsyue';       tool = 'sherpa';  wav = '16k-yue.wav'; ref = 'yue.txt'; readme = 'CER 1.90%';  rrtf = '0.04'; args = @('--model', "$models\wenet-yue", '--kind', 'wenet-ctc', '--punct', $punct) },
  @{ id = 'yue-sensevoice';  tool = 'sherpa';  wav = '16k-yue.wav'; ref = 'yue.txt'; readme = 'CER 5.57%';  rrtf = '0.04'; args = @('--lang', 'yue', '--punct', $punct) },
  @{ id = 'en-parakeet';     tool = 'sherpa';  wav = '16k-eng.wav'; ref = 'eng.txt'; readme = 'WER 5.27%';  rrtf = '0.12'; args = @('--model', "$models\parakeet-v2", '--kind', 'transducer', '--punct', $punct) },
  @{ id = 'en-moonshine';    tool = 'sherpa';  wav = '16k-eng.wav'; ref = 'eng.txt'; readme = 'WER 6.56%';  rrtf = '0.06'; args = @('--model', "$models\moonshine-v2-en", '--kind', 'moonshine2') },
  @{ id = 'zh-draft';        tool = 'stream';  wav = '16k-ch.wav';  ref = 'ch.txt';  readme = 'CER 8.6%';   rrtf = '0.09'; args = @('--model', "$models\draft-zh-2025", '--model-type', 'zipformer2') },
  @{ id = 'en-draft';        tool = 'stream';  wav = '16k-eng.wav'; ref = 'eng.txt'; readme = 'WER 3.0%';   rrtf = '0.04'; args = @('--model', "$models\draft-en-xasr", '--model-type', 'zipformer2', '--blank-penalty', '1.5') },
  @{ id = 'yue-draft';       tool = 'stream';  wav = '16k-yue.wav'; ref = 'yue.txt'; readme = 'CER 27.2%';  rrtf = '0.07'; args = @('--model', "$models\draft-yue-para", '--kind', 'paraformer') },
  # ── 內建 zipformer 換 small 版評估（build/draft-eval 後續）──
  @{ id = 'zh-draft-mob';    tool = 'stream';  wav = '16k-ch.wav';  ref = 'ch.txt';  readme = 'CER ?%';     rrtf = '?';    args = @('--model', "$models\zipformer", '--model-type', 'zipformer') },
  @{ id = 'en-draft-mob';    tool = 'stream';  wav = '16k-eng.wav'; ref = 'eng.txt'; readme = 'WER ?%';     rrtf = '?';    args = @('--model', "$models\zipformer", '--model-type', 'zipformer') },
  @{ id = 'zh-draft-small';  tool = 'stream';  wav = '16k-ch.wav';  ref = 'ch.txt';  readme = 'CER ?%';     rrtf = '?';    args = @('--model', "$models\draft-small", '--model-type', 'zipformer') },
  @{ id = 'en-draft-small';  tool = 'stream';  wav = '16k-eng.wav'; ref = 'eng.txt'; readme = 'WER ?%';     rrtf = '?';    args = @('--model', "$models\draft-small", '--model-type', 'zipformer') }
)

$results = @()
foreach ($r in $rows) {
  $id = $r.id
  $wav = Join-Path $audio $r.wav
  $ref = Join-Path $audio $r.ref
  $out = Join-Path $hyp "$id.txt"
  $log = Join-Path $hyp "$id.log"
  Write-Output "=== $id ==="
  if (Test-Path $out) {
    Write-Output 'skip(已存在 hyp)— 刪除 hyp 檔可重測'
  }
  else {
    $dur = Dur $wav
    if ($r.tool -eq 'funasr') {
      # 官方 llama-funasr-cli:30s 切段(鏡像先前 4.83% 的測法)。
      # Start-Process 重導 = stdout 原始 UTF-8 位元組直寫檔,不經 console 編碼。
      $errLog = Join-Path $hyp "$id.err.log"
      $sw = [Diagnostics.Stopwatch]::StartNew()
      $proc = Start-Process -FilePath $funasrCli -ArgumentList @(
        '--enc', "`"$funasrEnc`"", '-m', "`"$funasrLlm`"", '--chunk', '30', '-a', "`"$wav`""
      ) -RedirectStandardOutput $out -RedirectStandardError $errLog -NoNewWindow -PassThru -Wait
      $sw.Stop()
      $code = $proc.ExitCode
      $done = (Select-String -Path $errLog -Pattern '\[done\] ([\d.]+)s' | Select-Object -First 1).Matches.Groups[1].Value
      $rtf = if ($done) { [math]::Round([double]$done / $dur, 3) } else { $null }
      "exit=$code [done]=${done}s wall=$([math]::Round($sw.Elapsed.TotalSeconds,1))s dur=${dur}s RTF $rtf (funasr, [done]/dur)" |
        Out-File $errLog -Append
      Copy-Item $errLog $log -Force
      if ($code -ne 0 -or -not $rtf) { Write-Output "FAIL: $id(見 $log)"; $results += "FAIL`t$id"; continue }
    }
    elseif ($r.tool -eq 'sherpa') {
      dart run scripts/transcribe.dart $wav @($r.args) --vad --out $out 1> $log 2>&1
      # dart ffi 關閉可能回非零碼;以 hyp 檔存在為準。
      if (-not (Test-Path $out)) { Write-Output "FAIL: $id(見 $log)"; $results += "FAIL`t$id"; continue }
    }
    else {
      dart run scripts/probe_stream.dart $wav @($r.args) --out $out 1> $log 2>&1
      if (-not (Test-Path $out)) { Write-Output "FAIL: $id(見 $log)"; $results += "FAIL`t$id"; continue }
    }
  }
  # 效能行 + CER/WER
  # 優先抓純 ASCII 的 PERF 行;中文效能行過 console 編碼會失真(「／R」被吞)。
  $raw = Get-Content $log -Raw -Encoding utf8
  $rtf = [regex]::Match($raw, 'PERF .*?rtf=([\d.]+)').Groups[1].Value
  if (-not $rtf) { $rtf = [regex]::Match($raw, 'TF ([\d.]+)').Groups[1].Value }
  $cer = python scripts/cer.py $ref $out 2>&1
  $line = "$id`tREADME=$($r.readme)/RTF $($r.rrtf)`tRTF=${rtf}`t$cer"
  Write-Output $line
  $results += $line
}

$results | Out-File (Join-Path $hyp 'results.txt') -Encoding utf8
Write-Output '=== 彙總(亦存 test_audio/hyp/results.txt)==='
$results | ForEach-Object { Write-Output $_ }
