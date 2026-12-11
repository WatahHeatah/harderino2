#Requires -Version 7.0
[CmdletBinding()]
param([switch] $RuntimeVerificationCandidate, [switch] $NoLto, [string] $OutputRoot, [ValidateRange(2,50)] [int] $Pairs = 5)

$ErrorActionPreference = 'Stop'
$suffix = if ($RuntimeVerificationCandidate) { '-candidate' } else { '' }
. "$PSScriptRoot/Paths.ps1"
$miVariant = Get-HardenedVariant -HarfBuzz -Allocator -Candidate:$RuntimeVerificationCandidate
$run = Join-Path $output "smoke/mimalloc-coverage-probe-$nativeToolchain$suffix"
$gif = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../resources/examples/moving.gif'))
$logs = Join-Path $output "logs/$miVariant"
$saved = $env:Path
$rows = @()
try {
    $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
    for ($i = 0; $i -le $Pairs; $i++) {
        $order = if ($i % 2) { @('SecureMimalloc','SegmentHeap') } else { @('SegmentHeap','SecureMimalloc') }
        foreach ($variant in $order) {
            $exe = if ($variant -eq 'SecureMimalloc') { 'allocator-workload-mi.exe' } else { 'allocator-workload.exe' }
            $output = & (Join-Path $run $exe) $gif 2>&1
            if ($LASTEXITCODE -ne 0) { throw "$exe failed: $output" }
            $text = $output -join "`n"
            foreach ($field in 'png_ms','webp_ms','gif_ms','alloc_ms') {
                if ($text -notmatch "(?m)^${field}=(\d+)") { throw "Missing $field in $exe output." }
                $value = [int]$Matches[1]
                $rows += [pscustomobject]@{ Pair=$i; Variant=$variant; Workload=$field; Milliseconds=$value }
            }
        }
    }
} finally { $env:Path = $saved }
$rows | Export-Csv -NoTypeInformation -LiteralPath "$logs/workload-performance.csv"
$rows | Where-Object { $_.Pair -gt 0 } | Group-Object Variant,Workload | ForEach-Object {
    $times = @($_.Group.Milliseconds | Sort-Object)
    [pscustomobject]@{ Workload=$_.Group[0].Workload; Variant=$_.Group[0].Variant;
        MedianMs=$times[[int][math]::Floor($times.Count/2)] }
} | Format-Table -AutoSize
