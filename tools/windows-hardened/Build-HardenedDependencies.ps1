#Requires -Version 7.0
[CmdletBinding()]
param(
    [ValidateSet('HarfBuzz','Qt','Conan','OpenSSL','OpenSSLTest','QtTest','ConanTest','All')]
    [string] $Stage = 'All',
    [ValidateRange(1,16)]
    [int] $Jobs = 6,
    [ValidateRange(1,128)]
    [int] $LinkJobs = 1,
    [switch] $ResumeOpenSsl,
    [switch] $HarfBuzzVariant,
    [switch] $NoLto,
    [string] $OutputRoot,
    [string] $DependencyRoot
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
. "$PSScriptRoot/Toolchain.ps1"
. "$PSScriptRoot/LinkScheduling.ps1"
$linkPoolArgs = @(Get-HardenedLinkPoolArguments $LinkJobs)
if ($ResumeOpenSsl -and $Stage -ne 'OpenSSL') { throw 'ResumeOpenSsl requires the OpenSSL stage.' }
if ($HarfBuzzVariant -and $Stage -notin 'HarfBuzz','Qt','QtTest') {
    throw 'HarfBuzzVariant supports only the HarfBuzz, Qt, and QtTest stages.'
}
if ($Stage -eq 'HarfBuzz' -and -not $HarfBuzzVariant) { throw 'Select -HarfBuzzVariant.' }
if ($HarfBuzzVariant) {
    $hbPin = Import-PowerShellDataFile "$PSScriptRoot/HardenedHarfBuzz.psd1"
    $hbName = "harfbuzz-$($hbPin.Version)"
    $hbPrefix = Join-Path $hard $hbName
    $qt = Join-Path $hard "qt-$qtVersion-$hbName"
    $qtWork = Join-Path $hard "b/qt-$qtVersion-$hbName"
}
$previousEnvironment = Get-ProcessEnvironment

function Invoke-DependencyCommand {
    param([string] $Tool, [string[]] $Arguments, [string] $Log)
    $logRoot = if ($Log -match '^qt(base|svg|imageformats)-') {
        $qtLogName = if ($HarfBuzzVariant) { "qt-$qtVersion-$hbName" } else { "qt-$qtVersion" }
        Join-Path $dependencyRoot "logs/$nativeToolchain/$qtLogName"
    } elseif ($Log -match '^harfbuzz-') {
        Join-Path $dependencyRoot "logs/$nativeToolchain/$hbName"
    } elseif ($Log -match '^(conan|hunspell|zlib)-') {
        Join-Path $output "logs/$nativeToolchain/conan"
    } else { $hardLogs }
    New-Item -ItemType Directory -Force $logRoot | Out-Null
    $path = Join-Path $logRoot $Log
    Write-Host "$Tool $($Arguments -join ' ')"
    & $Tool @Arguments 2>&1 | Out-File -LiteralPath $path -Width 32768
    if ($LASTEXITCODE -ne 0) {
        Get-Content -LiteralPath $path -Tail 30
        throw "$Tool failed with code $LASTEXITCODE. See $path"
    }
}

$nativeBuildLock = Enter-HardenedNativeBuild
try {
    Enter-MsvcEnvironment
    . "$PSScriptRoot/HardenedFlags.ps1"
    $toolLog = if ($Stage -in 'Conan','ConanTest') {
        Join-Path $output "logs/$nativeToolchain/conan"
    } else { Split-Path $hardLogs }
    New-Item -ItemType Directory -Force $toolLog | Out-Null
    @(
        "Compiler: $((Get-Item (Get-Command cl.exe).Source).VersionInfo.FileVersion)"
        "Linker: $((Get-Item (Get-Command link.exe).Source).VersionInfo.FileVersion)"
        $nativeToolVersions
        "Toolset: $env:VCToolsVersion"
        "Windows SDK: $env:WindowsSDKVersion"
        "Windows SDK servicing (mt.exe): $((Get-Item (Get-Command mt.exe).Source).VersionInfo.FileVersion)"
        "Windows SDK servicing (rc.exe): $((Get-Item (Get-Command rc.exe).Source).VersionInfo.FileVersion)"
    ) | Set-Content -LiteralPath (Join-Path $toolLog 'native-tools.txt')
    if ($Stage -in 'Qt','All','OpenSSL') {
        $sourceStage = switch ($Stage) {
            'Qt' { 'Qt' }
            'OpenSSL' { 'OpenSSL' }
            'All' { 'All' }
        }
        & "$PSScriptRoot/Initialize-HardenedSources.ps1" -Stage $sourceStage -DependencyRoot $dependencyRoot
    }
    $sources = Join-Path $hardenedSources 'working'
    $work = Join-Path $hard 'b'
    New-Item -ItemType Directory -Force $work | Out-Null

    if ($Stage -in 'Conan','OpenSSL','OpenSSLTest','All') {
        . "$PSScriptRoot/Build-HardenedCrypto.ps1"
    }
    if ($Stage -eq 'HarfBuzz' -or ($Stage -eq 'Qt' -and $HarfBuzzVariant)) {
        & "$PSScriptRoot/Initialize-HardenedHarfBuzz.ps1" -DependencyRoot $dependencyRoot
        $hbSource = Join-Path $sources $hbName
        $hbBuild = Join-Path $hard "b/$hbName"
        $hbArgs = @(
            '-S',$hbSource,'-B',$hbBuild,'-G','Ninja',"-DCMAKE_MAKE_PROGRAM=$ninja",
            "-DCMAKE_INSTALL_PREFIX=$hbPrefix",'-DCMAKE_BUILD_TYPE=Release',
            '-DCMAKE_TRY_COMPILE_CONFIGURATION=Release','-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL',
            '-DBUILD_SHARED_LIBS=OFF','-DHB_BUILD_SUBSET=OFF','-DHB_BUILD_RASTER=OFF',
            '-DHB_BUILD_VECTOR=OFF','-DHB_BUILD_GPU=OFF','-DHB_BUILD_UTILS=OFF',
            '-DHB_HAVE_FREETYPE=OFF','-DHB_HAVE_GLIB=OFF','-DHB_HAVE_ICU=OFF',
            '-DHB_HAVE_DIRECTWRITE=OFF','-DHB_HAVE_UNISCRIBE=OFF','-DHB_HAVE_GDI=OFF'
        ) + $hardCmakeFlags + $linkPoolArgs
        Invoke-DependencyCommand $cmake $hbArgs 'harfbuzz-configure.log'
        Invoke-DependencyCommand $cmake @('--build',$hbBuild,'--parallel',"$Jobs",'--verbose') 'harfbuzz-build.log'
        Invoke-DependencyCommand $cmake @('--install',$hbBuild) 'harfbuzz-install.log'
        if (-not (Test-Path "$hbPrefix/lib/harfbuzz.lib")) { throw 'No hardened static HarfBuzz library was installed.' }
    }
    if ($Stage -in 'Qt','All') {
        # The runtime plugin uses the pinned headers without linking OpenSSL.
        $sslHeaders = Join-Path $hard "$openSslName/include"
        if (-not (Test-Path "$sslHeaders/openssl/opensslv.h")) { throw 'Build the pinned OpenSSL before rebuilding Qt.' }
        if ($HarfBuzzVariant -and -not (Test-Path "$hbPrefix/lib/harfbuzz.lib")) {
            throw 'Build the pinned hardened HarfBuzz before rebuilding Qt.'
        }
        $qtOpts = @(
            "-DCMAKE_MAKE_PROGRAM=$ninja", "-DCMAKE_INSTALL_PREFIX=$qt", '-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_TRY_COMPILE_CONFIGURATION=Release',
            '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL'
        ) + $linkPoolArgs + ($hardCmakeFlags | ForEach-Object {
            if ($_ -match '^-DCMAKE_(EXE|SHARED|MODULE)_LINKER_FLAGS=') { "$_ /LARGEADDRESSAWARE" } else { $_ }
        })
        foreach ($module in 'qtbase','qtsvg','qtimageformats') {
            $src = Join-Path $sources "$module-everywhere-src-$qtVersion"
            $out = Join-Path $qtWork $module
            $argsForModule = if ($module -eq 'qtbase') {
                @('-DINPUT_openssl=runtime', "-DOPENSSL_INCLUDE_DIR=$sslHeaders",
                  '-DQT_BUILD_EXAMPLES=OFF', '-DQT_BUILD_TESTS=ON', '-DQT_BUILD_TESTS_BY_DEFAULT=OFF')
            } else {
                @("-DCMAKE_PREFIX_PATH=$qt", '-DQT_BUILD_TESTS=ON', '-DQT_BUILD_TESTS_BY_DEFAULT=OFF')
            }
            if ($HarfBuzzVariant -and $module -eq 'qtbase') {
                $argsForModule += @('-DINPUT_harfbuzz=system','-DFEATURE_system_harfbuzz=ON',
                    "-DCMAKE_PREFIX_PATH=$hbPrefix", "-Dharfbuzz_DIR=$hbPrefix/lib/cmake/harfbuzz")
            }
            Invoke-DependencyCommand $cmake (@('-S',$src,'-B',$out,'-G','Ninja') + $qtOpts + $argsForModule) "$module-configure.log"
            if ($HarfBuzzVariant -and $module -eq 'qtbase') {
                $cache = Get-Content -LiteralPath "$out/CMakeCache.txt"
                $hbPath = $hbPrefix -replace '\\','/'
                if ($cache -notcontains 'QT_FEATURE_system_harfbuzz:INTERNAL=ON' -or
                    $cache -notcontains "HARFBUZZ_LIBRARIES:FILEPATH=$hbPath/lib/harfbuzz.lib" -or
                    $cache -notcontains "HARFBUZZ_INCLUDE_DIRS:PATH=$hbPath/include") {
                    throw 'Qt did not select the pinned hardened HarfBuzz package.'
                }
            }
            Invoke-DependencyCommand $cmake @('--build',$out,'--parallel',"$Jobs") "$module-build.log"
            Invoke-DependencyCommand $cmake @('--install',$out) "$module-install.log"
        }
    }
    if ($Stage -eq 'QtTest') {
        . "$PSScriptRoot/Test-HardenedQt.ps1"
    }
    if ($Stage -eq 'ConanTest') {
        . "$PSScriptRoot/Test-HardenedConan.ps1"
    }
} finally {
    $nativeBuildLock.ReleaseMutex()
    $nativeBuildLock.Dispose()
    Restore-ProcessEnvironment $previousEnvironment
}
