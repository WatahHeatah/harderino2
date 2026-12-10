#Requires -Version 7.0
[CmdletBinding()]
param(
    [ValidateSet('Qt','Conan','OpenSSL','OpenSSLTest','QtTest','ConanTest','All')]
    [string] $Stage = 'All',
    [ValidateRange(1,16)]
    [int] $Jobs = 6,
    [switch] $ResumeOpenSsl,
    [string] $OutputRoot,
    [string] $DependencyRoot
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
. "$PSScriptRoot/Toolchain.ps1"
if ($ResumeOpenSsl -and $Stage -ne 'OpenSSL') { throw 'ResumeOpenSsl requires the OpenSSL stage.' }
$previousEnvironment = Get-ProcessEnvironment

function Invoke-DependencyCommand {
    param([string] $Tool, [string[]] $Arguments, [string] $Log)
    $logRoot = if ($Log -match '^qt(base|svg|imageformats)-') {
        Join-Path $dependencyRoot "logs/msvc-14.52/qt-$qtVersion"
    } elseif ($Log -match '^(conan|hunspell|zlib)-') {
        Join-Path $output 'logs/dependencies-stage2'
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

try {
    Enter-MsvcEnvironment
    . "$PSScriptRoot/HardenedFlags.ps1"
    $toolLog = if ($Stage -in 'Conan','ConanTest') {
        Join-Path $output 'logs/dependencies-stage2'
    } else { Split-Path $hardLogs }
    New-Item -ItemType Directory -Force $toolLog | Out-Null
    @(
        "Compiler: $((Get-Item (Get-Command cl.exe).Source).VersionInfo.FileVersion)"
        "Linker: $((Get-Item (Get-Command link.exe).Source).VersionInfo.FileVersion)"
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
    $sources = Join-Path $hard 'sources/working'
    $work = Join-Path $hard 'b'
    New-Item -ItemType Directory -Force $work | Out-Null

    if ($Stage -in 'Conan','OpenSSL','OpenSSLTest','All') {
        . "$PSScriptRoot/Build-HardenedCrypto.ps1"
    }
    if ($Stage -in 'Qt','All') {
        # The runtime plugin uses the pinned headers without linking OpenSSL.
        $sslHeaders = Join-Path $hard "$openSslName/include"
        if (-not (Test-Path "$sslHeaders/openssl/opensslv.h")) { throw 'Build the pinned OpenSSL before rebuilding Qt.' }
        $qtOpts = @(
            "-DCMAKE_MAKE_PROGRAM=$ninja", "-DCMAKE_INSTALL_PREFIX=$qt", '-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_TRY_COMPILE_CONFIGURATION=Release',
            '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL'
        ) + ($hardCmakeFlags | ForEach-Object {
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
            Invoke-DependencyCommand $cmake (@('-S',$src,'-B',$out,'-G','Ninja') + $qtOpts + $argsForModule) "$module-configure.log"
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
    Restore-ProcessEnvironment $previousEnvironment
}
