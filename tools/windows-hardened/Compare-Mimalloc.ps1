#Requires -Version 7.0
[CmdletBinding()]
param(
    [switch] $RuntimeVerificationCandidate, [switch] $NoLto, [string] $OutputRoot,
    [switch] $KeepVerificationRun,
    [ValidateRange(2,50)] [int] $Pairs = 5
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/Paths.ps1"
. "$PSScriptRoot/PortablePackage.ps1"
$plainVariant = Get-HardenedVariant -HarfBuzz -Candidate:$RuntimeVerificationCandidate
$miVariant = Get-HardenedVariant -HarfBuzz -Allocator -Candidate:$RuntimeVerificationCandidate
$packages = [ordered]@{
    SegmentHeap = Join-Path $output "dist/$plainVariant"
    SecureMimalloc = Join-Path $output "dist/$miVariant"
}
$logs = Join-Path $output "logs/$miVariant"
New-Item -ItemType Directory -Force $logs | Out-Null
$runs = @()
for ($i = 0; $i -le $Pairs; $i++) {
    $order = if ($i % 2) { @('SecureMimalloc','SegmentHeap') } else { @('SegmentHeap','SecureMimalloc') }
    foreach ($label in $order) {
        $package = $packages[$label]
        $name = Split-Path -Leaf $package
        $manifest = @(Import-Csv -LiteralPath "$output/logs/$name/package-manifest.csv")
        $runs += Invoke-PortableVerification $package $manifest "$output/smoke/allocator-benchmark" {
            param($start)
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
                [pscustomobject]@{
                    Pair = $i; Variant = $label; StartupMs = [math]::Round($startMs,1)
                    WorkingSetMiB = [math]::Round($process.WorkingSet64 / 1MB,2)
                    PrivateMiB = [math]::Round($process.PrivateMemorySize64 / 1MB,2)
                    VirtualMiB = [math]::Round($process.VirtualMemorySize64 / 1MB,2)
                    IdleCpuMs = [math]::Round($process.TotalProcessorTime.TotalMilliseconds - $cpuBefore,1)
                }
            } finally {
                try {
                    if (-not $process.HasExited -and $process.CloseMainWindow()) {
                        [void]$process.WaitForExit(5000)
                    }
                } finally { Stop-PortableProcess $process }
            }
        } -KeepRun:$KeepVerificationRun
    }
}
$runs | Export-Csv -NoTypeInformation -LiteralPath "$logs/performance.csv"
$runs | Format-Table -AutoSize
