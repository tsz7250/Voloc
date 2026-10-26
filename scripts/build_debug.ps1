# Build a debug APK and install it on the connected Android device.
$ErrorActionPreference = 'Stop'
Push-Location (Join-Path $PSScriptRoot '..')
try {
  # JAVA_HOME may be unset in stale shells; gradle requires it.
  if (-not $env:JAVA_HOME) {
    $jdk = Get-ChildItem 'C:\Program Files\Eclipse Adoptium' -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($jdk) { $env:JAVA_HOME = $jdk.FullName; $env:Path = "$env:JAVA_HOME\bin;$env:Path" }
  }

  $flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
  if (-not $flutter) {
    $fsdk = ((Get-Content android\local.properties | Where-Object { $_ -like 'flutter.sdk=*' }) -replace '^flutter\.sdk=', '')
    $flutter = Join-Path $fsdk 'bin\flutter.bat'
  }
  & $flutter build apk --debug

  $adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
  if (-not $adb) {
    $sdk = ((Get-Content android\local.properties | Where-Object { $_ -like 'sdk.dir=*' }) -replace '^sdk\.dir=', '') -replace '\\\\', '\'
    $adb = Join-Path $sdk 'platform-tools\adb.exe'
  }
  if (-not (Test-Path $adb)) { throw "adb not found: $adb" }

  & $adb install -r build\app\outputs\flutter-apk\app-debug.apk
} finally { Pop-Location }
