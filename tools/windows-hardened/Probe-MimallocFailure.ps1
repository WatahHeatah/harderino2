#Requires -Version 7.0
[CmdletBinding()]
param([switch] $RuntimeVerificationCandidate, [string] $OutputRoot)

$ErrorActionPreference = 'Stop'
$suffix = if ($RuntimeVerificationCandidate) { '-candidate' } else { '' }
$root = if ($OutputRoot) { [IO.Path]::GetFullPath($OutputRoot, (Get-Location).Path) } else {
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../.hardened'))
}
$package = Join-Path $root "dist/master-hardened-msvc-servicing-mimalloc$suffix"
$run = Join-Path $root "smoke/mimalloc-failure/$([Guid]::NewGuid().ToString('N'))"
$logs = Join-Path $root "logs/master-hardened-msvc-servicing-mimalloc$suffix"
New-Item -ItemType Directory -Force $run,$logs | Out-Null
foreach ($file in Get-ChildItem -LiteralPath $package -Recurse -File) {
    $relative = [IO.Path]::GetRelativePath($package,$file.FullName)
    if ($relative -match '^(Settings|Plugins)[\\/]' -or $relative -in 'portable','modes') { continue }
    $dest = Join-Path $run $relative
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item -LiteralPath $file.FullName -Destination $dest
}
New-Item -ItemType File -Path "$run/portable" | Out-Null
$start = [Diagnostics.ProcessStartInfo]::new("$run/chatterino.exe")
$start.WorkingDirectory = $run
$start.UseShellExecute = $false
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
        (Test-Path -LiteralPath "$run/Settings")) {
        throw "The failed redirect did not stop before application startup. Exit=$($process.ExitCode)"
    }
    "PASS: disabled redirection produced an early diagnostic and exit 1; no portable settings created." |
        Set-Content -LiteralPath "$logs/redirect-failure.log"
} finally {
    if (-not $process.HasExited) {
        $process.Kill()
        [void]$process.WaitForExit(5000)
    }
    $process.Dispose()
}
