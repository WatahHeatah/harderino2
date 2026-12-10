#Requires -Version 7.0
[CmdletBinding()]
param([string] $OutputRoot, [string] $DependencyRoot)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
New-Item -ItemType Directory -Force $downloads,$deps | Out-Null

function Invoke-Checked {
    param([string] $Executable, [string[]] $Arguments)
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Executable exited with code $LASTEXITCODE." }
}

function Install-Archive {
    param([string] $Uri, [string] $Name, [string] $ExpectedFile, [string] $Sha256)
    $destination = Join-Path $deps $Name

    $archive = Join-Path $downloads "$Name.zip"
    if (-not (Test-Path -LiteralPath $archive)) {
        Invoke-Checked 'curl.exe' @('--fail','--location','--silent','--show-error','--retry','3',
            $Uri,'--output',"$archive.partial")
        Move-Item -LiteralPath "$archive.partial" -Destination $archive
    }
    if ((Get-FileHash -LiteralPath $archive).Hash -ne $Sha256) {
        throw "SHA-256 mismatch for $archive."
    }
    if (Test-Path -LiteralPath (Join-Path $destination $ExpectedFile) -PathType Leaf) { return }
    Expand-Archive -LiteralPath $archive -DestinationPath $destination -Force
    if (-not (Test-Path -LiteralPath (Join-Path $destination $ExpectedFile) -PathType Leaf)) {
        throw "Expected file missing from $archive."
    }
}

$oldPipCache = $env:PIP_CACHE_DIR
$env:PIP_CACHE_DIR = Join-Path $downloads 'pip-cache'
try {
    Install-Archive 'https://api.nuget.org/v3-flatcontainer/python/3.12.10/python.3.12.10.nupkg' `
        'python-3.12.10' 'tools/python.exe' '0EB85C2DFCCCCF1B17352DE4C397F69194035B7D37149EACC16F1147D93DE3B8'
    $python = Join-Path $deps 'python-3.12.10/tools/python.exe'

    $conanVenv = Join-Path $deps 'conan-2.28.1'
    if (-not (Test-Path "$conanVenv/Scripts/conan.exe")) {
        Invoke-Checked $python @('-m','venv',$conanVenv)
        Invoke-Checked "$conanVenv/Scripts/python.exe" @('-m','pip','install','-r',"$PSScriptRoot/conan-python-requirements.txt")
    }
    Install-Archive 'https://github.com/Chatterino/httpbox/releases/download/v0.2.1/httpbox-x86_64-pc-windows-msvc.zip' `
        'httpbox' 'httpbox.exe' 'FEDEF40947B185646F2DDA10F6217955836E79C42350F7EAA6D88DEBA39E5029'
    Install-Archive 'https://github.com/Chatterino/twitch-pubsub-server-test/releases/download/v1.0.12/server-v1.0.12-windows-amd64.zip' `
        'pubsub-server' 'server.exe' '4D3C7755D6CC7D3048255CEB4ADC4DB5A88D2CF522E7886CD223AE8A87480957'

    $version = '21.1.8'
    $package = 'libclang.runtime.win-x64'
    Install-Archive "https://api.nuget.org/v3-flatcontainer/$package/$version/$package.$version.nupkg" `
        "libclang-$version" 'runtimes/win-x64/native/libclang.dll' '1296AA72D506A3511E3F509F4966365133AF9C935D301A63EC2242BD8C3180CE'
    $ast = Join-Path $source 'lib/twitch-eventsub-ws/ast'
    $venv = Join-Path $deps 'ast-master'
    if (-not (Test-Path "$venv/Scripts/pytest.exe")) {
        Invoke-Checked $python @('-m','venv',$venv)
        $pytest = (Select-String -LiteralPath "$ast/requirements-dev.txt" -Pattern '^pytest==').Line
        Invoke-Checked "$venv/Scripts/python.exe" @('-m','pip','install','-c',"$PSScriptRoot/eventsub-python-constraints.txt",'-r',"$ast/requirements.txt",$pytest)
    }
} finally {
    $env:PIP_CACHE_DIR = $oldPipCache
}
