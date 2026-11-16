# Captures: test_audio/noise/<android|ios>/<zh|yue|en>/<clean|fan|tv>/<raw|system>-<1|2|3>.wav
# References: scripts/noise_refs/<lang>.txt (verify against the actual playback).
# 16 kHz mono PCM WAV only. DPDFNet reuses each raw capture, never system audio.
param(
  [ValidateSet('android', 'ios')][string]$Platform = 'android',
  [string]$CaptureRoot = '',
  [string]$ReferenceRoot = '',
  [switch]$IncludeGtcrn
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $CaptureRoot) { $CaptureRoot = Join-Path $root 'test_audio/noise' }
if (-not $ReferenceRoot) { $ReferenceRoot = Join-Path $PSScriptRoot 'noise_refs' }
$models = Join-Path $root 'assets/models'
$outDir = Join-Path $CaptureRoot "$Platform/hyp"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$dll = Get-ChildItem "$env:LOCALAPPDATA/Pub/Cache/hosted/pub.dev" -Directory -Filter 'sherpa_onnx_windows-*' |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $dll) { throw 'sherpa_onnx_windows not installed' }
$dllPath = Join-Path $dll.FullName 'windows/x64'
$env:PATH = "$dllPath;$env:PATH"
$env:SHERPA_ORT_DLL = Join-Path $dllPath 'onnxruntime.dll'
$modelsByLanguage = @{
  zh = @('--model', "$models/paraformer-zh", '--kind', 'paraformer')
  yue = @('--model', "$models/wenet-yue", '--kind', 'wenet-ctc')
  en = @('--model', "$models/moonshine-v2-en", '--kind', 'moonshine2')
}
$rows = [System.Collections.Generic.List[object]]::new()
Push-Location $root
try {
  foreach ($lang in @('zh', 'yue', 'en')) {
    foreach ($scene in @('clean', 'fan', 'tv')) {
      foreach ($repeat in 1..3) {
        $modes = @('raw', 'system', 'dpdfnet')
        if ($IncludeGtcrn) { $modes += 'gtcrn' }
        foreach ($mode in $modes) {
          $source = if ($mode -eq 'system') { 'system' } else { 'raw' }
          $wav = Join-Path $CaptureRoot "$Platform/$lang/$scene/$source-$repeat.wav"
          $ref = Join-Path $ReferenceRoot "$lang.txt"
          $id = "$lang-$scene-$mode-$repeat"
          $hyp = Join-Path $outDir "$id.txt"
          $log = Join-Path $outDir "$id.log"
          $row = [ordered]@{ platform=$Platform; language=$lang; scene=$scene; mode=$mode; repeat=$repeat; status='missing' }
          if ((Test-Path $wav) -and (Test-Path $ref)) {
            & python -c "import sys,wave; w=wave.open(sys.argv[1]); assert (w.getnchannels(),w.getsampwidth(),w.getframerate()) == (1,2,16000), 'Expected mono PCM16 16kHz'; assert w.getnframes()>0, 'Empty capture'" $wav
            if ($LASTEXITCODE -ne 0) {
              $row.status = 'invalid_audio'
              $rows.Add([pscustomobject]$row)
              continue
            }
            $extra = @()
            if ($mode -eq 'dpdfnet') { $extra = @('--dpdfnet', $models) }
            if ($mode -eq 'gtcrn') { $extra = @('--denoise', "$models/gtcrn_simple.onnx") }
            $modelArgs = $modelsByLanguage[$lang]
            & dart run scripts/transcribe.dart $wav @modelArgs @extra --vad --out $hyp *> $log
            if ($LASTEXITCODE -ne 0) {
              $row.status = 'failed'
            } else {
              $scoreText = & python scripts/cer.py $ref $hyp --lang $lang --json
              if ($LASTEXITCODE -ne 0) { throw "Scoring failed: $id" }
              $score = $scoreText | ConvertFrom-Json
              foreach ($property in $score.PSObject.Properties) { $row[$property.Name] = $property.Value }
              $perf = (Select-String -Path $log -Pattern '^PERF ' | Select-Object -Last 1).Line
              if (-not $perf) { throw "Missing performance: $id" }
              foreach ($match in [regex]::Matches($perf, '([a-z_]+)=([0-9.]+)')) {
                $row[$match.Groups[1].Value] = [double]::Parse($match.Groups[2].Value, [cultureinfo]::InvariantCulture)
              }
              $row.status = 'ok'
            }
          }
          $rows.Add([pscustomobject]$row)
          Write-Host "$id $($row.status)"
        }
      }
    }
  }
  $rows | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $outDir 'results.json') -Encoding utf8
  $rows | Select-Object platform,language,scene,mode,repeat,status,metric,n,substitutions,deletions,insertions,error_rate,deletion_rate,insertion_rate,denoise,decode,total,rtf,denoise_rtf,decode_rtf,max_denoise |
    Export-Csv (Join-Path $outDir 'results.tsv') -Delimiter "`t" -NoTypeInformation -Encoding utf8
  & python scripts/summarize_noise.py (Join-Path $outDir 'results.json')
  if ($LASTEXITCODE -ne 0) { throw 'Summary failed' }
} finally { Pop-Location }
