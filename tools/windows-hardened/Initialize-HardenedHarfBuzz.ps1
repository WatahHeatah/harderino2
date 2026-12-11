#Requires -Version 7.0
[CmdletBinding()]
param([string] $OutputRoot, [string] $DependencyRoot)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Paths.ps1"
if (-not (Test-Path -LiteralPath $python)) { throw 'Run Initialize-Tools.ps1 first.' }
$pin = Import-PowerShellDataFile "$PSScriptRoot/HardenedHarfBuzz.psd1"
$name = "harfbuzz-$($pin.Version)"
$archive = Join-Path $downloads "hardened/$name.tar.xz"
New-Item -ItemType Directory -Force (Split-Path $archive) | Out-Null
if (-not (Test-Path -LiteralPath $archive)) {
    & curl.exe --fail --location --silent --show-error --retry 3 $pin.Url --output "$archive.partial"
    if ($LASTEXITCODE -ne 0) { throw "Could not download $($pin.Url)." }
    Move-Item -LiteralPath "$archive.partial" -Destination $archive
}
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $pin.Sha256) {
    throw "HarfBuzz release SHA-256 mismatch: $archive"
}
& $python -B "$PSScriptRoot/prepare_sources.py" $archive $pin.Sha256 $name `
    (Join-Path $hard 'sources') --materialize-symlinks
if ($LASTEXITCODE -ne 0) { throw "HarfBuzz source preparation failed: $name" }
