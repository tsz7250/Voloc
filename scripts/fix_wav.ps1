# 修復串流錄音的 WAV header，讓 sherpa-onnx 可以直接讀取。
# 問題: fmt 後面有 LIST chunk，且 data 大小欄位是 0xFFFFFFFF（佔位值）。
# 做法: 重組成 RIFF+WAVE+fmt(16B)+data 標準結構，data 大小以實際檔案長度回填。
# 用法: .\scripts\fix_wav.ps1 <input1.wav> [input2.wav ...]
# 輸出: 與輸入同目錄的 fixed-<名稱>.wav（原始檔不動）
param([Parameter(Mandatory = $true)][string[]]$Files)

foreach ($in in $Files) {
    if (-not (Test-Path $in)) { Write-Output "找不到: $in"; continue }
    $src = [IO.File]::ReadAllBytes($in)
    $pos = 12; $dataOff = -1
    while ($pos -lt $src.Length - 8) {
        $id = [Text.Encoding]::ASCII.GetString($src, $pos, 4)
        $sz = [BitConverter]::ToUInt32($src, $pos + 4)
        if ($id -eq 'data') { $dataOff = $pos; break }
        $pos += 8 + $sz + ($sz % 2)
    }
    if ($dataOff -lt 0) { Write-Output "跳過（找不到 data chunk）: $in"; continue }
    $dataSz = $src.Length - ($dataOff + 8)
    $out = New-Object byte[] (36 + 8 + $dataSz)
    [Array]::Copy($src, 0, $out, 0, 36)                                # RIFF+WAVE+fmt
    [BitConverter]::GetBytes([int]16).CopyTo($out, 16)                 # fmt size = 16
    [Array]::Copy($src, $dataOff, $out, 36, 8)                         # data chunk header
    [BitConverter]::GetBytes([int]$dataSz).CopyTo($out, 40)            # data size 修正
    [Array]::Copy($src, $dataOff + 8, $out, 44, $dataSz)               # data payload
    [BitConverter]::GetBytes([int]($out.Length - 8)).CopyTo($out, 4)   # RIFF size
    $name = [IO.Path]::GetFileNameWithoutExtension($in)
    $dir = [IO.Path]::GetDirectoryName($in)
    $fixed = Join-Path $dir "fixed-$name.wav"
    [IO.File]::WriteAllBytes($fixed, $out)
    Write-Output "$fixed <- $((Get-Item $fixed).Length) bytes"
}
