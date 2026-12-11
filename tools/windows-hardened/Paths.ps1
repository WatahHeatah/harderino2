$source = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$output = if ($OutputRoot) { [IO.Path]::GetFullPath($OutputRoot, (Get-Location).Path) } else { Join-Path $source '.hardened' }
$dependencyRoot = if ($DependencyRoot) { [IO.Path]::GetFullPath($DependencyRoot, (Get-Location).Path) } else { $output }
$deps = Join-Path $dependencyRoot 'deps'
$downloads = Join-Path $dependencyRoot 'downloads'
$python = Join-Path $deps 'python-3.12.10/tools/python.exe'
$qtPin = Import-PowerShellDataFile "$PSScriptRoot/HardenedQt.psd1"
$qtVersion = $qtPin.Version
$nativeToolchain = 'msvc-14.52.37032'
$ltoEnabled = -not $NoLto
if ($ltoEnabled) { $nativeToolchain += '-lto' }
$hard = Join-Path $deps "hardened-$nativeToolchain"
$hardenedSources = Join-Path $deps 'msvc37032-src'
$conanOutput = Join-Path $hard 'conan-stage2'
$qt = Join-Path $hard "qt-$qtVersion"
$qtWork = Join-Path $hard "b/qt-$qtVersion"

function Get-HardenedVariant {
    param([switch] $HarfBuzz, [switch] $Allocator, [switch] $Candidate)
    $name = if ($ltoEnabled) { 'master-hardened-lto' } else { 'master-hardened-msvc-servicing' }
    if (-not $HarfBuzz) { $name += '-bundled-harfbuzz' }
    if ($Allocator) { $name += '-mimalloc' }
    if ($Candidate) { $name += '-candidate' }
    $name
}
