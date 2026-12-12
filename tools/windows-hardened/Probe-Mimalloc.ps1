#Requires -Version 7.0
[CmdletBinding()]
param([switch] $RuntimeVerificationCandidate, [switch] $NoLto, [string] $OutputRoot, [string] $DependencyRoot,
      [ValidateRange(1,128)] [int] $LinkJobs = 1)

$ErrorActionPreference = 'Stop'
$suffix = if ($RuntimeVerificationCandidate) { '-candidate' } else { '' }
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
$miVariant = Get-HardenedVariant -HarfBuzz -Allocator -Candidate:$RuntimeVerificationCandidate
$hb = Import-PowerShellDataFile "$PSScriptRoot/HardenedHarfBuzz.psd1"
$qt = Join-Path $hard "qt-$qtVersion-harfbuzz-$($hb.Version)"
. "$PSScriptRoot/Toolchain.ps1"
. "$PSScriptRoot/LinkScheduling.ps1"
$pin = Import-PowerShellDataFile "$PSScriptRoot/HardenedMimalloc.psd1"
$mi = Join-Path $hard "mimalloc-v$($pin.Version)"
$ssl = Join-Path $hard 'openssl-3.5.10'
$build = Join-Path $output "build/mimalloc-coverage-probe-$nativeToolchain$suffix"
$run = Join-Path $output "smoke/mimalloc-coverage-probe-$nativeToolchain$suffix"
$logs = Join-Path $output "logs/$miVariant"
$package = Join-Path $output "dist/$miVariant"
$communiLink = & git -C $source ls-tree HEAD -- lib/libcommuni
if ($LASTEXITCODE -ne 0 -or $communiLink -notmatch '^160000 commit ([0-9a-f]{40})\s+lib/libcommuni$') {
    throw 'Unable to resolve the pinned LibCommuni source revision.'
}
$communiRoot = Join-Path $hardenedSources "working/libcommuni-$($Matches[1])"
New-Item -ItemType Directory -Force $build,$run,$logs | Out-Null
$saved = Get-ProcessEnvironment
$nativeBuildLock = Enter-HardenedNativeBuild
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
        "-DCMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE=$ipoRelease",
        "-DCHATTERINO_BUILD=$output/build/$miVariant") + (Get-HardenedLinkPoolArguments $LinkJobs)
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
} finally {
    $nativeBuildLock.ReleaseMutex()
    $nativeBuildLock.Dispose()
    Restore-ProcessEnvironment $saved
}
