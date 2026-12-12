#Requires -Version 7.0
[CmdletBinding()]
param(
    [ValidateSet('Configure','Build','Deploy','Test','AstTest','Smoke','Audit','Promote','All')]
    [string] $Stage = 'All',
    [ValidateRange(1,128)]
    [int] $Jobs = 4,
    [ValidateRange(1,128)]
    [int] $LinkJobs = 1,
    [switch] $HarfBuzzVariant,
    [switch] $RuntimeVerificationCandidate,
    [switch] $NoLto,
    [string] $OutputRoot,
    [string] $DependencyRoot,
    [string] $BuildDirectory,
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_-]*$')]
    [string] $PackageName,
    [switch] $KeepVerificationRun,
    [switch] $Mimalloc
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
. "$PSScriptRoot/Toolchain.ps1"
. "$PSScriptRoot/LinkScheduling.ps1"
$linkPoolArgs = @(Get-HardenedLinkPoolArguments $LinkJobs)
$variant = Get-HardenedVariant -HarfBuzz:$HarfBuzzVariant -Allocator:$Mimalloc -Candidate:$RuntimeVerificationCandidate
if (-not $PackageName) { $PackageName = $variant }
$build = if ($BuildDirectory) {
    [IO.Path]::GetFullPath($BuildDirectory, (Get-Location).Path)
} else {
    Join-Path $output "build/$variant"
}
$deploymentDestination = Join-Path $output "dist/$PackageName"
$symbolDestination = Join-Path $output "symbols/$PackageName"
$logs = Join-Path $output "logs/$PackageName"
New-Item -ItemType Directory -Force $build,$logs | Out-Null
$toolchainMarker = Join-Path $build '.native-toolchain'
if (Test-Path -LiteralPath $toolchainMarker) {
    if ((Get-Content -LiteralPath $toolchainMarker -Raw).Trim() -ne $nativeToolchain) {
        throw "The build directory belongs to another toolchain: $build"
    }
} elseif (Get-ChildItem -Force -LiteralPath $build | Select-Object -First 1) {
    throw "Use an empty build directory for $nativeToolchain to avoid stale native objects: $build"
} else {
    Set-Content -LiteralPath $toolchainMarker -Value $nativeToolchain
}

# An explicitly selected build directory must not switch allocator modes.
if (Test-Path -LiteralPath "$build/CMakeCache.txt") {
    $cache = Get-Content -LiteralPath "$build/CMakeCache.txt" -Raw
    $usesMimalloc = $cache -match '(?m)^CHATTERINO_HARDENED_MIMALLOC:BOOL=ON\r?$'
    if ($usesMimalloc -ne [bool]$Mimalloc) {
        throw 'Use a separate build directory when changing the mimalloc option.'
    }
}

function Invoke-Checked {
    param(
        [string] $Executable,
        [string[]] $Arguments,
        [string] $Log
    )

    if ($Log) {
        & $Executable @Arguments 2>&1 | Tee-Object -FilePath (Join-Path $logs $Log)
    } else {
        & $Executable @Arguments
    }
    if ($LASTEXITCODE -ne 0) {
        throw "$Executable exited with code $LASTEXITCODE. $Log"
    }
}

$QtRoot = if ($HarfBuzzVariant) {
    $hbPin = Import-PowerShellDataFile "$PSScriptRoot/HardenedHarfBuzz.psd1"
    $hbName = "harfbuzz-$($hbPin.Version)"
    $qtWork = Join-Path $hard "b/qt-$qtVersion-$hbName"
    Join-Path $hard "qt-$qtVersion-harfbuzz-$($hbPin.Version)"
} else { $qt }
$qtBin = Join-Path $QtRoot 'bin'
if (-not (Test-Path "$qtBin/windeployqt.exe")) {
    throw "Build the pinned hardened Qt $qtVersion first."
}
$Hardened = $true
$savedEnvironment = Get-ProcessEnvironment
$nativeBuildLock = Enter-HardenedNativeBuild
try {
    Enter-MsvcEnvironment
    . "$PSScriptRoot/HardenedFlags.ps1"
    $ssl = Join-Path $hard $openSslName
    foreach ($artifact in "$ssl/bin/libssl-3-x64.dll","$ssl/bin/libcrypto-3-x64.dll",
            "$ssl/include/openssl/opensslv.h","$ssl/lib/libssl.lib","$ssl/lib/libcrypto.lib",
            "$QtRoot/lib/cmake/Qt6Svg/Qt6SvgConfig.cmake",
            "$QtRoot/plugins/imageformats/qwebp.dll","$conanOutput/BoostConfig.cmake") {
        if (-not (Test-Path -LiteralPath $artifact)) { throw "Missing hardened dependency: $artifact" }
    }
    $hardLinkerFlags += ' /LARGEADDRESSAWARE'
    if ($Mimalloc) {
        $mimallocPin = Import-PowerShellDataFile "$PSScriptRoot/HardenedMimalloc.psd1"
        $mimallocRoot = Join-Path $hard "mimalloc-v$($mimallocPin.Version)"
        foreach ($file in 'include/mimalloc.h','lib/mimalloc-secure.dll.lib',
                'bin/mimalloc-secure.dll','bin/mimalloc-redirect.dll') {
            if (-not (Test-Path -LiteralPath (Join-Path $mimallocRoot $file))) {
                throw "Build the pinned secure mimalloc dependency first: $file"
            }
        }
        if ((Get-FileHash -LiteralPath "$mimallocRoot/bin/mimalloc-redirect.dll" -Algorithm SHA256).Hash -ne
            $mimallocPin.RedirectSha256) { throw 'The official mimalloc redirector hash differs from its pin.' }
        $env:Path = "$mimallocRoot/bin;$env:Path"
    }
    $hardCmakeFlags = @(
        "-DCMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE=$ipoRelease"
        "-DCHATTERINO_LTO=$ipoRelease"
        "-DCMAKE_C_FLAGS=/DWIN32 /D_WINDOWS $hardCompilerFlags",
        "-DCMAKE_CXX_FLAGS=/DWIN32 /D_WINDOWS /EHsc $hardCompilerFlags",
        "-DCMAKE_EXE_LINKER_FLAGS=$hardLinkerFlags", "-DCMAKE_SHARED_LINKER_FLAGS=$hardLinkerFlags",
        "-DCMAKE_MODULE_LINKER_FLAGS=$hardLinkerFlags"
    )
    $env:Path = "$ssl/bin;$env:Path"
    $env:Path = "$qtBin;$(Split-Path $cmake);$(Split-Path $ninja);$(Split-Path $python);$env:Path"

    # A dependency may have been rebuilt after configuration. Keep the
    # application and deployment runtime DLLs aligned with the pinned builds.
    New-Item -ItemType Directory -Force "$build/bin" | Out-Null
    foreach ($name in 'libssl-3-x64.dll','libcrypto-3-x64.dll') {
        $runtimeDll = Join-Path "$ssl/bin" $name
        if (-not (Test-Path -LiteralPath $runtimeDll -PathType Leaf)) {
            throw "Missing pinned OpenSSL runtime: $runtimeDll"
        }
        Copy-Item -LiteralPath $runtimeDll -Destination "$build/bin/$name" -Force
    }
    if ($Mimalloc) {
        Copy-Item -LiteralPath "$mimallocRoot/bin/mimalloc-secure.dll","$mimallocRoot/bin/mimalloc-redirect.dll" `
            -Destination "$build/bin" -Force
    }
    if ($Stage -in 'Deploy','All' -and
            ((Test-Path -LiteralPath $deploymentDestination) -or (Test-Path -LiteralPath $symbolDestination))) {
        throw 'Package or symbol destination already exists. Select a new -PackageName.'
    }
    if ($Stage -in 'Configure','All') {
        $installedQtVersion = & "$qtBin/qmake.exe" -query QT_VERSION
        if ($LASTEXITCODE -ne 0 -or $installedQtVersion -ne $qtVersion) {
            throw "The hardened Qt SDK does not match pinned version $qtVersion."
        }
        $branch = & git -C $source rev-parse HEAD
        if ($LASTEXITCODE -ne 0) { throw 'Could not read checkout commit.' }
        $submodules = if ($Mimalloc) {
            & $python -B "$PSScriptRoot/check_submodules.py" $source
        } else {
            & git -C $source submodule status --recursive
        }
        if ($LASTEXITCODE -ne 0 -or (-not $Mimalloc -and ($submodules -match '^[-+U]'))) {
            throw 'Initialize and align all submodules before configuring.'
        }
        $submodules | Set-Content (Join-Path $logs 'submodules.txt')
        . "$PSScriptRoot/Prepare-LibCommuni.ps1"
        $conan = Join-Path $deps 'conan-2.28.1/Scripts/conan.exe'
        $compiler = (Get-Item (Get-Command cl.exe).Source).VersionInfo
        Copy-Item -LiteralPath "$conanOutput/msvc-14.52.profile" -Destination "$build/conan.profile" -Force
        Copy-Item -LiteralPath "$conanOutput/conan.lock" -Destination "$build/conan.lock" -Force
        Copy-Item -LiteralPath "$PSScriptRoot/HardenedOpenSSL.psd1" -Destination "$build/openssl-source-lock.psd1" -Force
        @(
            "Commit: $branch"
            "Git: $(& git --version)"
            "MSVC: $($compiler.FileVersion)"
            "Linker: $((Get-Item (Get-Command link.exe).Source).VersionInfo.FileVersion)"
            $nativeToolVersions
            "Toolset: $env:VCToolsVersion"
            "Windows SDK: $env:WindowsSDKVersion"
            "Visual Studio: $vs"
            "$(& $cmake --version | Select-Object -First 1)"
            "Ninja: $(& $ninja --version)"
            "$(& $python --version)"
            "$(& $conan --version)"
            "Qt: $installedQtVersion"
            $(if ($Mimalloc) { "mimalloc: $($mimallocPin.Version), FULL, official redirector SHA-256 $($mimallocPin.RedirectSha256)" })
        ) | Set-Content (Join-Path $logs 'versions.txt')
        $versionReport = Invoke-Checked "$ssl/bin/openssl.exe" @('version','-a')
        if (-not ($versionReport -match "^OpenSSL $([regex]::Escape($openSslPin.Version))\s")) {
            throw 'The hardened OpenSSL tool reports the wrong version.'
        }
        $versionReport | Add-Content (Join-Path $logs 'versions.txt')

        $cmakeArgs = @(
            '-S', $source, '-B', $build, '-G', 'Ninja',
            '-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_TRY_COMPILE_CONFIGURATION=Release', '-DBUILD_TESTS=ON',
            '-DCHATTERINO_SPELLCHECK=ON',
            '-DCMAKE_C_COMPILER=cl.exe', '-DCMAKE_CXX_COMPILER=cl.exe',
            "-DCMAKE_MAKE_PROGRAM=$ninja",
            "-DPython3_EXECUTABLE=$python", '-DSKIP_JSON_GENERATION=ON',
            '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON'
        )
        $cmakeArgs += $hardCmakeFlags + @(
            "-DCMAKE_PREFIX_PATH=$QtRoot;$conanOutput", "-DQt6_DIR=$QtRoot/lib/cmake/Qt6",
            "-DBoost_DIR=$conanOutput", "-DOPENSSL_ROOT_DIR=$ssl", '-DOPENSSL_USE_STATIC_LIBS=OFF',
            "-DOPENSSL_INCLUDE_DIR=$ssl/include", "-DOPENSSL_SSL_LIBRARY=$ssl/lib/libssl.lib",
            "-DOPENSSL_CRYPTO_LIBRARY=$ssl/lib/libcrypto.lib",
            '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL',
            '-DCHATTERINO_REQUIRE_SEGMENT_HEAP=ON',
            "-DLIBCOMMUNI_ROOT_LIB_FOLDER=$communiBuildSource"
        )
        if ($Mimalloc) {
            $cmakeArgs += "-DCHATTERINO_HARDENED_MIMALLOC=ON", "-DMIMALLOC_ROOT=$mimallocRoot",
                "-DMIMALLOC_REDIRECT_SHA256=$($mimallocPin.RedirectSha256)",
                '-DCMAKE_TRY_COMPILE_CONFIGURATION=Release'
        }
        if (-not $Mimalloc) { $cmakeArgs += '-DCHATTERINO_HARDENED_MIMALLOC=OFF' }

        $cmakeArgs += $linkPoolArgs + '-DSKIP_LUA_DEFINITIONS_GENERATION=ON'
        Invoke-Checked $cmake $cmakeArgs 'configure.log'
    }

    if ($Stage -in 'Build','All') {
        if ($Mimalloc -and -not ((Get-Content -LiteralPath "$build/CMakeCache.txt" -Raw).Contains('CHATTERINO_HARDENED_MIMALLOC:BOOL=ON'))) {
            throw 'The selected build directory was not configured for secure mimalloc.'
        }
        Update-HardenedLinkPool $build $cmake $LinkJobs
        Invoke-Checked $cmake @('--build',$build,'--parallel',"$Jobs",'--verbose') 'build.log'
    }
    if ($Stage -in 'Deploy','Test','AstTest','Smoke','Audit','Promote','All') {
        . "$PSScriptRoot/Verify-Chatterino.ps1"
    }
} finally {
    $nativeBuildLock.ReleaseMutex()
    $nativeBuildLock.Dispose()
    Restore-ProcessEnvironment $savedEnvironment
}
