function Get-ProcessEnvironment {
    $values = @{}
    foreach ($name in [Environment]::GetEnvironmentVariables('Process').Keys) {
        $values[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    $values
}

function Restore-ProcessEnvironment($saved) {
    foreach ($name in [Environment]::GetEnvironmentVariables('Process').Keys) {
        if (-not $saved.ContainsKey($name)) {
            [Environment]::SetEnvironmentVariable($name, $null, 'Process')
        }
    }
    foreach ($entry in $saved.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($entry.Key, $entry.Value, 'Process')
    }
}

function Enter-MsvcEnvironment {
    if (-not $IsWindows -or [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
        throw 'The hardened build requires Windows x64.'
    }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    $installations = & $vswhere -products '*' -version '[18.13.12503.80,18.13.12503.80]' -format json | ConvertFrom-Json
    $selected = $installations | Where-Object {
        $path = $_.installationPath
        $_.isComplete -and -not $_.isPrerelease -and
        (Test-Path "$path/VC/Tools/MSVC/14.52.*/bin/Hostx64/x64/cl.exe") -and
        (Test-Path "$path/Common7/IDE/CommonExtensions/Microsoft/CMake/Ninja/ninja.exe") -and
        (Test-Path "$path/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe")
    } | Sort-Object { [version]$_.installationVersion } -Descending | Select-Object -First 1
    if (-not $selected) { throw 'Expected Visual Studio 2026 Stable 18.13.0 (18.13.12503.80) with MSVC 14.52 x64/x86 and C++ CMake tools.' }
    $install = $selected.installationPath
    $vcvars = Join-Path $install 'VC/Auxiliary/Build/vcvars64.bat'
    $sdk = '10.0.28000.0'
    $nativeEnvironment = & $env:ComSpec /d /c "call `"$vcvars`" $sdk -vcvars_ver=14.52 >nul && set"
    if ($LASTEXITCODE -ne 0) { throw "Could not initialize the MSVC 14.52 x64 toolset with Windows SDK $sdk." }
    foreach ($entry in $nativeEnvironment) {
        if ($entry -match '^([^=]+)=(.*)$') {
            [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
        }
    }
    $nativeBin = Join-Path $env:VCToolsInstallDir 'bin/Hostx64/x64'
    foreach ($tool in 'cl.exe','link.exe') {
        if ((Get-Command $tool -CommandType Application).Source -ne (Join-Path $nativeBin $tool)) {
            throw "Unexpected executable on PATH: $tool."
        }
    }
    if ($env:VCToolsVersion -notlike '14.52.*' -or $env:WindowsSDKVersion.TrimEnd('\') -ne $sdk) {
        throw "Unexpected MSVC ($env:VCToolsVersion) or Windows SDK ($env:WindowsSDKVersion)."
    }
    $nativeToolVersions = @("Visual Studio version: $($selected.installationVersion)")
    foreach ($name in 'cl.exe','c1.dll','c1xx.dll','c2.dll','link.exe','lib.exe','dumpbin.exe',
            'nmake.exe','ml64.exe','mspdbcore.dll','mspdb140.dll','mspdbsrv.exe','mspdbcmf.exe') {
        $expected = if ($name -in 'cl.exe','c1.dll','c1xx.dll','c2.dll') { [version]'19.52.37032.0' } else { [version]'14.52.37032.0' }
        $actual = [version](Get-Item -LiteralPath (Join-Path $nativeBin $name)).VersionInfo.FileVersion
        if ($actual -ne $expected) { throw "Expected $name $expected, found $actual." }
        $nativeToolVersions += "$name version: $actual"
    }
    foreach ($name in 'rc.exe','mt.exe','midl.exe','signtool.exe') {
        $tool = Get-Command $name -CommandType Application
        $actual = [version](Get-Item -LiteralPath $tool.Source).VersionInfo.ProductVersion
        if ($actual -ne [version]'10.0.28000.2957') { throw "Expected SDK tool $name 10.0.28000.2957, found $actual." }
        $nativeToolVersions += "$name SDK version: $actual"
    }
    $script:nativeToolVersions = $nativeToolVersions
    $script:vs = $install
    $tools = Join-Path $install 'Common7/IDE/CommonExtensions/Microsoft/CMake'
    $script:cmake = Join-Path $tools 'CMake/bin/cmake.exe'
    $script:ctest = Join-Path $tools 'CMake/bin/ctest.exe'
    $script:ninja = Join-Path $tools 'Ninja/ninja.exe'
    $env:Path = "$(Split-Path $cmake);$(Split-Path $ninja);$env:Path"
}
