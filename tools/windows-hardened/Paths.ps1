$source = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$output = if ($OutputRoot) { [IO.Path]::GetFullPath($OutputRoot, (Get-Location).Path) } else { Join-Path $source '.hardened' }
$dependencyRoot = if ($DependencyRoot) { [IO.Path]::GetFullPath($DependencyRoot, (Get-Location).Path) } else { $output }
$deps = Join-Path $dependencyRoot 'deps'
$downloads = Join-Path $dependencyRoot 'downloads'
$python = Join-Path $deps 'python-3.12.10/tools/python.exe'
