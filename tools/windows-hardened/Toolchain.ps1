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
    $installations = & $vswhere -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    $install = $installations | Where-Object {
        (Test-Path "$_/VC/Tools/MSVC/14.44.*") -and
        (Test-Path "$_/Common7/IDE/CommonExtensions/Microsoft/CMake/Ninja/ninja.exe") -and
        (Test-Path "$_/Common7/IDE/CommonExtensions/Microsoft/CMake/CMake/bin/cmake.exe")
    } | Select-Object -First 1
    if (-not $install) { throw 'Install MSVC v143 14.44, Windows SDK, and Visual Studio CMake tools.' }
    $vcvars = Join-Path $install 'VC/Auxiliary/Build/vcvars64.bat'
    $nativeEnvironment = & $env:ComSpec /d /c "call `"$vcvars`" -vcvars_ver=14.44 >nul && set"
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the MSVC 14.44 x64 toolset.' }
    foreach ($entry in $nativeEnvironment) {
        if ($entry -match '^([^=]+)=(.*)$') {
            [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
        }
    }
    $script:vs = $install
    $tools = Join-Path $install 'Common7/IDE/CommonExtensions/Microsoft/CMake'
    $script:cmake = Join-Path $tools 'CMake/bin/cmake.exe'
    $script:ctest = Join-Path $tools 'CMake/bin/ctest.exe'
    $script:ninja = Join-Path $tools 'Ninja/ninja.exe'
    $env:Path = "$(Split-Path $cmake);$(Split-Path $ninja);$env:Path"
}
