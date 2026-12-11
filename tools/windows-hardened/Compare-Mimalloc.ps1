#Requires -Version 7.0
[CmdletBinding()]
param(
    [switch] $RuntimeVerificationCandidate, [string] $OutputRoot,
    [ValidateRange(2,50)] [int] $Pairs = 5
)

$ErrorActionPreference = 'Stop'
$suffix = if ($RuntimeVerificationCandidate) { '-candidate' } else { '' }
$root = if ($OutputRoot) { [IO.Path]::GetFullPath($OutputRoot, (Get-Location).Path) } else {
    [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../.hardened'))
}
$packages = [ordered]@{
    SegmentHeap = Join-Path $root "dist/master-hardened-msvc-servicing$suffix"
    SecureMimalloc = Join-Path $root "dist/master-hardened-msvc-servicing-mimalloc$suffix"
}
$logs = Join-Path $root "logs/master-hardened-msvc-servicing-mimalloc$suffix"
New-Item -ItemType Directory -Force $logs | Out-Null
$runs = @()
for ($i = 0; $i -le $Pairs; $i++) {
    $order = if ($i % 2) { @('SecureMimalloc','SegmentHeap') } else { @('SegmentHeap','SecureMimalloc') }
    foreach ($label in $order) {
        $package = $packages[$label]
        if (-not (Test-Path -LiteralPath "$package/chatterino.exe")) { throw "Missing package: $package" }
        $run = Join-Path $root "smoke/allocator-benchmark/$([Guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Force $run | Out-Null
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
        $start.Environment['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot"
        foreach ($key in @($start.Environment.Keys)) {
            if ($key -like 'QT_*' -or $key -in 'QTDIR','OPENSSL_CONF','OPENSSL_MODULES') {
                [void]$start.Environment.Remove($key)
            }
        }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $process = [Diagnostics.Process]::Start($start)
        try {
            $window = [IntPtr]::Zero
            for ($attempt = 0; $attempt -lt 100; $attempt++) {
                if ($process.HasExited) { throw "$label exited during startup: $($process.ExitCode)" }
                $process.Refresh()
                $window = $process.MainWindowHandle
                if ($window -ne [IntPtr]::Zero) { break }
                Start-Sleep -Milliseconds 50
            }
            if ($window -eq [IntPtr]::Zero) { throw "$label did not create a window." }
            $startMs = $clock.Elapsed.TotalMilliseconds
            $cpuBefore = $process.TotalProcessorTime.TotalMilliseconds
            Start-Sleep -Seconds 5
            $process.Refresh()
            if ($process.HasExited) { throw "$label exited during idle observation." }
            $runs += [pscustomobject]@{
                Pair = $i; Variant = $label; StartupMs = [math]::Round($startMs,1)
                WorkingSetMiB = [math]::Round($process.WorkingSet64 / 1MB,2)
                PrivateMiB = [math]::Round($process.PrivateMemorySize64 / 1MB,2)
                VirtualMiB = [math]::Round($process.VirtualMemorySize64 / 1MB,2)
                IdleCpuMs = [math]::Round($process.TotalProcessorTime.TotalMilliseconds - $cpuBefore,1)
            }
        } finally {
            if (-not $process.HasExited) {
                if (-not $process.CloseMainWindow() -or -not $process.WaitForExit(5000)) {
                    $process.Kill()
                    [void]$process.WaitForExit(5000)
                }
            }
            $process.Dispose()
        }
    }
}
$runs | Export-Csv -NoTypeInformation -LiteralPath "$logs/performance.csv"
$runs | Format-Table -AutoSize
