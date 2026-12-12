#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Package,
    [Parameter(Mandatory)][string] $Manifest,
    [Parameter(Mandatory)][string] $RunParent,
    [switch] $KeepVerificationRun
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/PortablePackage.ps1"
$records = @(Import-Csv -LiteralPath $Manifest)
Invoke-PortableVerification $Package $records $RunParent {
    param($start,$bin,$profile)
    if ((Get-Content -LiteralPath "$bin/modes" -Raw).Trim() -cne 'portable') {
        throw 'The copied package has no portable mode marker.'
    }
    $process = [Diagnostics.Process]::Start($start)
    try {
        $window = [IntPtr]::Zero
        for ($attempt = 0; $attempt -lt 60; $attempt++) {
            $process.Refresh()
            if ($process.HasExited) { throw "Portable app exited early: $($process.ExitCode)." }
            $window = $process.MainWindowHandle
            if ($window -ne [IntPtr]::Zero) { break }
            Start-Sleep -Milliseconds 250
        }
        if ($window -eq [IntPtr]::Zero) { throw 'No portable application window appeared.' }
        if ($process.MainWindowTitle -notmatch 'Chatterino|Harderino' -or
            $process.MainWindowTitle -match 'allocator initialization') {
            throw "Unexpected application window: $($process.MainWindowTitle)"
        }
        $modules = @($process.Modules | Select-Object -ExpandProperty FileName)
        $root = $bin.TrimEnd('\') + '\'
        $windows = $env:SystemRoot.TrimEnd('\') + '\'
        if ($modules | Where-Object {
            -not $_.StartsWith($root,[StringComparison]::OrdinalIgnoreCase) -and
            -not $_.StartsWith($windows,[StringComparison]::OrdinalIgnoreCase)
        }) { throw 'The portable app loaded modules outside the copy and Windows.' }
        foreach ($name in 'Qt6Core.dll','qwindows.dll','libssl-3-x64.dll') {
            if (-not ($modules | Where-Object { [IO.Path]::GetFileName($_) -eq $name })) {
                throw "Missing loaded runtime module: $name"
            }
        }
        if (-not $process.CloseMainWindow() -or -not $process.WaitForExit(10000) -or $process.ExitCode -ne 0) {
            throw 'Portable GUI did not shut down normally.'
        }
        foreach ($directory in $PortableRuntimeDirectories) {
            if (-not (Test-Path -LiteralPath "$profile/$directory" -PathType Container)) {
                throw "Portable profile directory was not created: $directory"
            }
        }
        if (-not (Test-Path -LiteralPath "$profile/Settings/settings.json" -PathType Leaf)) {
            throw 'Portable settings were not saved in the disposable profile.'
        }
        'PASS: modes enabled portable startup, data stayed in the explicit profile, and the app exited with code 0.'
    } finally { Stop-PortableProcess $process }
} -KeepRun:$KeepVerificationRun
