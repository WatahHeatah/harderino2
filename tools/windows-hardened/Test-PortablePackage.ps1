#Requires -Version 7.0
[CmdletBinding()]
param([Parameter(Mandatory)][string] $ScratchRoot)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/PortablePackage.ps1"

function Assert-Rejected {
    param([scriptblock] $Action,[string] $Message)
    try { & $Action } catch {
        if ($_.Exception.Message -notlike "*$Message*") { throw }
        return
    }
    throw "Expected rejection: $Message"
}

$trial = New-PortableWorkspace $ScratchRoot
try {
    $package = (New-Item -ItemType Directory -Path "$trial/package").FullName
    $target = Join-Path $trial 'destination'
    $runs = Join-Path $trial 'runs'
    'placeholder' | Set-Content -LiteralPath "$package/chatterino.exe"
    'portable' | Set-Content -LiteralPath "$package/modes" -Encoding ascii
    $manifest = @(Get-PortableTreeFiles $package @('chatterino.exe','modes'))
    Assert-PortableManifest $package $manifest

    New-Item -ItemType Directory -Path "$package/Settings" | Out-Null
    Assert-Rejected { Assert-PortableManifest $package $manifest } 'Unexpected package directory'
    Remove-Item -LiteralPath "$package/Settings"
    'extra' | Set-Content -LiteralPath "$package/extra.txt"
    Assert-Rejected { Assert-PortableManifest $package $manifest } 'Unexpected package file'
    Remove-Item -LiteralPath "$package/extra.txt"
    'changed' | Set-Content -LiteralPath "$package/chatterino.exe"
    Assert-Rejected { Assert-PortableManifest $package $manifest } 'Package contents changed'
    'placeholder' | Set-Content -LiteralPath "$package/chatterino.exe"

    New-Item -ItemType Junction -Path "$package/linked" -Target $trial | Out-Null
    try {
        Assert-Rejected { Assert-PortableManifest $package $manifest } 'reparse point'
    } finally { Remove-Item -LiteralPath "$package/linked" }

    Assert-Rejected {
        Invoke-PortableVerification $package $manifest $runs {
            param($start,$bin,$profile)
            if ($start.FileName -ne "$bin/chatterino.exe" -or
                $start.ArgumentList[0] -ne "--portable-dir=$profile" -or
                $bin -eq $package) { throw 'Invalid disposable launch settings.' }
            'data' | Set-Content -LiteralPath "$profile/state"
            throw 'Injected verification failure'
        }
    } 'Injected verification failure'
    if (Get-ChildItem -LiteralPath $runs -Force) { throw 'Disposable verification directory was not cleaned.' }
    Assert-PortableManifest $package $manifest

    Assert-Rejected { Invoke-PortableVerification $package $manifest "$package/subdir" { } } 'must be outside'
    Publish-PortableFiles $package $target $manifest
    New-Item -ItemType Directory -Path "$target/Settings" | Out-Null
    'preserve' | Set-Content -LiteralPath "$target/Settings/sentinel"
    $sentinel = (Get-FileHash -LiteralPath "$target/Settings/sentinel").Hash
    Assert-Rejected { Publish-PortableFiles $package $target $manifest } 'Destination already exists'
    if ((Get-FileHash -LiteralPath "$target/Settings/sentinel").Hash -ne $sentinel) {
        throw 'Existing destination data changed.'
    }
    'PASS: clean promotion, contamination and reparse rejection, hash drift, collision preservation, and failure cleanup.'
} finally { Remove-PortableWorkspace $trial $ScratchRoot }
