# Downloads the ML Kit Translate resource bundle required by the SwiftPM
# build of google_mlkit_translation — SwiftPM cannot bundle model files
# inside .binaryTarget frameworks automatically (see the plugin README).
# Idempotent: skips when ios/Runner/MLKitTranslate_resource.bundle exists.
# Usage: powershell -File scripts/fetch_mlkit_bundle.ps1
$ErrorActionPreference = 'Stop'
$tag = '9.0.3'
$dest = Join-Path $PSScriptRoot '..\ios\Runner\MLKitTranslate_resource.bundle'
if (Test-Path $dest) {
    Write-Host "bundle already present: $dest"
    exit 0
}
$tmp = Join-Path ([IO.Path]::GetTempPath()) "mlkit-bundle-$tag"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$url = "https://github.com/d-date/google-mlkit-swiftpm/releases/download/$tag/MLKitTranslate_resource.bundle.zip"
$zip = Join-Path $tmp 'bundle.zip'
Write-Host "downloading $url"
Invoke-WebRequest -Uri $url -OutFile $zip
Expand-Archive -Path $zip -DestinationPath $tmp -Force
$inner = Get-ChildItem $tmp -Recurse -Directory -Filter 'MLKitTranslate_resource.bundle' |
    Select-Object -First 1
if (-not $inner) { throw 'MLKitTranslate_resource.bundle not found in the archive' }
Move-Item $inner.FullName $dest -Force
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "installed: $dest"
