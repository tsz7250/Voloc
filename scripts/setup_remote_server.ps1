# Voloc 遠端伺服器安裝 — venv + 依賴 + 模型 + 桌面捷徑。
# 執行: powershell -File scripts\setup_remote_server.ps1
# 模型: Qwen3-ASR-1.7B(transformers 格式) + Qwen3-1.7B 文字 GGUF q4。
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Dir = Join-Path $Root 'remote_server'
New-Item -ItemType Directory -Force $Dir | Out-Null

# 1) venv + 依賴（torch cu124 + transformers 5.x + websockets + llama.cpp CUDA）
$Py = Join-Path $Dir '.venv\Scripts\python.exe'
if (-not (Test-Path $Py)) {
    python -m venv (Join-Path $Dir '.venv')
    & $Py -m pip install -q --upgrade pip
    & $Py -m pip install -q torch --index-url https://download.pytorch.org/whl/cu124
    & $Py -m pip install -q "transformers>=5.13" soundfile soxr websockets numpy
    & $Py -m pip install -q llama-cpp-python --extra-index-url https://abetlen.github.io/llama-cpp-python/whl/cu124
}

# 2) 模型（約 4.5GB；已存在則略過）
$AsrDir = Join-Path $Dir 'models\qwen3-asr-1.7b'
if (-not (Test-Path (Join-Path $AsrDir 'model-00002-of-00002.safetensors'))) {
    & $Py -m huggingface_hub.commands.huggingface_cli download Qwen/Qwen3-ASR-1.7B-hf --local-dir $AsrDir
}
$Gguf = Join-Path $Dir 'models\Qwen_Qwen3-1.7B-Q4_K_M.gguf'
if (-not (Test-Path $Gguf)) {
    & $Py -m huggingface_hub.commands.huggingface_cli download bartowski/Qwen_Qwen3-1.7B-GGUF Qwen_Qwen3-1.7B-Q4_K_M.gguf --local-dir (Join-Path $Dir 'models')
    Move-Item (Join-Path $Dir 'models\Qwen_Qwen3-1.7B-Q4_K_M.gguf') $Gguf -ErrorAction SilentlyContinue
}

# 3) 桌面捷徑 — 開視窗跑 server（顯示配對碼）
$ServerPy = Join-Path $Root 'scripts\remote_server.py'
$envFile = Join-Path $Dir 'run.bat'
@"
@echo off
set VOLOC_ASR_MODEL=$AsrDir
set VOLOC_TRANSLATE_GGUF=$Gguf
"$Py" "$ServerPy"
pause
"@ | Set-Content $envFile -Encoding ASCII

$Desktop = [Environment]::GetFolderPath('Desktop')
$lnk = Join-Path $Desktop 'Voloc 遠端伺服器.lnk'
$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($lnk)
$sc.TargetPath = $envFile
$sc.WorkingDirectory = $Root
$sc.Save()
Write-Host "完成。桌面捷徑: $lnk — 雙擊啟動，視窗顯示 IP 與配對碼。"
