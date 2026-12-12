#Requires -Version 7.0
[CmdletBinding()]
param([switch] $RuntimeVerificationCandidate, [switch] $NoLto, [string] $OutputRoot,
      [switch] $KeepVerificationRun)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Paths.ps1"
. "$PSScriptRoot/PortablePackage.ps1"
$miVariant = Get-HardenedVariant -HarfBuzz -Allocator -Candidate:$RuntimeVerificationCandidate
$package = Join-Path $output "dist/$miVariant"
$logs = Join-Path $output "logs/$miVariant"
$manifest = @(Import-Csv -LiteralPath "$logs/package-manifest.csv")
Invoke-PortableVerification $package $manifest "$output/smoke/mimalloc-failure" {
    param($start,$bin,$profile)
    $start.RedirectStandardError = $true
    $start.Environment['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot"
    $start.Environment['MIMALLOC_DISABLE_REDIRECT'] = '1'
    $process = [Diagnostics.Process]::Start($start)
    try {
        $errorRead = $process.StandardError.ReadToEndAsync()
        $title = ''
        for ($attempt = 0; $attempt -lt 80 -and -not $process.HasExited; $attempt++) {
            $process.Refresh()
            $title = $process.MainWindowTitle
            if ($title -eq 'Harderino allocator initialization') { break }
            Start-Sleep -Milliseconds 100
        }
        if ($title -ne 'Harderino allocator initialization') {
            throw 'The allocator failure diagnostic did not appear before normal startup.'
        }
        [void]$process.CloseMainWindow()
        if (-not $process.WaitForExit(5000)) { throw 'Chatterino did not exit after the failure diagnostic closed.' }
        $stderr = if ($errorRead.Wait(5000)) { $errorRead.Result } else { '' }
        if ($process.ExitCode -ne 1 -or $stderr -notmatch 'Secure mimalloc CRT redirection failed' -or
            (Test-Path -LiteralPath "$profile/Settings")) {
            throw "The failed redirect did not stop before application startup. Exit=$($process.ExitCode)"
        }
        "PASS: disabled redirection produced an early diagnostic and exit 1; no portable settings created." |
            Set-Content -LiteralPath "$logs/redirect-failure.log"
    } finally { Stop-PortableProcess $process }
} -KeepRun:$KeepVerificationRun
