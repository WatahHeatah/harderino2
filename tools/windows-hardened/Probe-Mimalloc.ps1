#Requires -Version 7.0
[CmdletBinding()]
param([string] $OutputRoot, [string] $DependencyRoot)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
. "$PSScriptRoot/Toolchain.ps1"
$pin = Import-PowerShellDataFile "$PSScriptRoot/HardenedMimalloc.psd1"
$mi = Join-Path $deps "hardened/mimalloc-v$($pin.Version)"
$ssl = Join-Path $deps 'hardened/openssl-3.5.10'
$build = Join-Path $output 'build/mimalloc-coverage-probe'
$run = Join-Path $output 'smoke/mimalloc-coverage-probe'
$logs = Join-Path $output 'logs/master-hardened-mimalloc'
$package = Join-Path $output 'dist/master-hardened-mimalloc'
$communiLink = & git -C $source ls-tree HEAD -- lib/libcommuni
if ($LASTEXITCODE -ne 0 -or $communiLink -notmatch '^160000 commit ([0-9a-f]{40})\s+lib/libcommuni$') {
    throw 'Unable to resolve the pinned LibCommuni source revision.'
}
$communiRoot = Join-Path $deps "hardened/sources/working/libcommuni-$($Matches[1])"
New-Item -ItemType Directory -Force $build,$run,$logs | Out-Null
$saved = Get-ProcessEnvironment
try {
    Enter-MsvcEnvironment
    . "$PSScriptRoot/HardenedFlags.ps1"
    $args = @('-S',"$PSScriptRoot/probes/mimalloc-coverage",'-B',$build,'-G','Ninja',
        '-DCMAKE_BUILD_TYPE=Release','-DCMAKE_TRY_COMPILE_CONFIGURATION=Release',
        "-DCMAKE_MAKE_PROGRAM=$ninja",'-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL',
        "-DCMAKE_C_FLAGS=$hardCompilerFlags", "-DCMAKE_CXX_FLAGS=$hardCompilerFlags",
        "-DCMAKE_EXE_LINKER_FLAGS=$hardLinkerFlags /LARGEADDRESSAWARE",
        "-DCMAKE_SHARED_LINKER_FLAGS=$hardLinkerFlags /LARGEADDRESSAWARE",
        "-DCMAKE_PREFIX_PATH=$qt", "-DQt6_DIR=$qt/lib/cmake/Qt6",
        "-DOPENSSL_ROOT_DIR=$ssl", "-DOPENSSL_INCLUDE_DIR=$ssl/include",
        "-DOPENSSL_SSL_LIBRARY=$ssl/lib/libssl.lib",
        "-DOPENSSL_CRYPTO_LIBRARY=$ssl/lib/libcrypto.lib",
        "-DMIMALLOC_ROOT=$mi", "-DCHATTERINO_ROOT=$source",
        "-DLIBCOMMUNI_ROOT=$communiRoot",
        "-DCHATTERINO_BUILD=$output/build/master-hardened-mimalloc")
    & $cmake @args 2>&1 | Tee-Object -FilePath "$logs/coverage-configure.log"
    if ($LASTEXITCODE -ne 0) { throw 'Allocator coverage probe configure failed.' }
    & $cmake --build $build --parallel 4 --verbose 2>&1 | Tee-Object -FilePath "$logs/coverage-build.log"
    if ($LASTEXITCODE -ne 0) { throw 'Allocator coverage probe build failed.' }
    $imports = & dumpbin.exe /DEPENDENTS "$build/coverage-probe.exe"
    if (-not ((@($imports | Where-Object { $_ -match '^\s+[^\s]+\.dll\s*$' }) | Select-Object -First 1) -match 'mimalloc-secure\.dll')) {
        throw 'The coverage probe does not import mimalloc first.'
    }
    Get-ChildItem -LiteralPath $package -File -Filter '*.dll' | Copy-Item -Destination $run -Force
    Copy-Item -LiteralPath "$build/coverage-probe.exe","$build/coverage-dll.dll",
        "$build/allocator-workload.exe","$build/allocator-workload-mi.exe","$package/qt.conf" -Destination $run -Force
    foreach ($folder in 'platforms','imageformats','tls') {
        Copy-Item -LiteralPath "$package/$folder" -Destination "$run/$folder" -Recurse -Force
    }
    $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
    $env:QT_QPA_PLATFORM = 'windows'
    Push-Location $run
    try {
        & "$run/coverage-probe.exe" 2>&1 | Tee-Object -FilePath "$logs/coverage-runtime.log"
        if ($LASTEXITCODE -ne 0) { throw "Allocator coverage probe failed with $LASTEXITCODE." }
    } finally { Pop-Location }
} finally { Restore-ProcessEnvironment $saved }
