#Requires -Version 7.0
[CmdletBinding()]
param([switch] $RuntimeVerificationCandidate, [switch] $NoLto, [string] $OutputRoot, [string] $DependencyRoot, [ValidateRange(2,20)] [int] $Pairs = 3)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
$plainVariant = Get-HardenedVariant -HarfBuzz -Candidate:$RuntimeVerificationCandidate
$miVariant = Get-HardenedVariant -HarfBuzz -Allocator -Candidate:$RuntimeVerificationCandidate
$hb = Import-PowerShellDataFile "$PSScriptRoot/HardenedHarfBuzz.psd1"
$qt = Join-Path $hard "qt-$qtVersion-harfbuzz-$($hb.Version)"
$logs = Join-Path $output "logs/$miVariant"
$ssl = Join-Path $hard 'openssl-3.5.10'
$savedPath = $env:Path
$savedQt = $env:QT_PLUGIN_PATH
$rows = @()
try {
    $env:Path = "$qt/bin;$ssl/bin;$env:SystemRoot\System32;$env:SystemRoot"
    $env:QT_PLUGIN_PATH = "$qt/plugins"
    for ($pair = 0; $pair -le $Pairs; $pair++) {
        $order = if ($pair % 2) { @('SecureMimalloc','SegmentHeap') } else { @('SegmentHeap','SecureMimalloc') }
        foreach ($variant in $order) {
            $folder = if ($variant -eq 'SecureMimalloc') { $miVariant } else { $plainVariant }
            $exe = Join-Path $output "build/$folder/bin/chatterino-test.exe"
            $lines = & $exe '--gtest_filter=IrcMessage/*' '--gtest_brief=1' 2>&1
            if ($LASTEXITCODE -ne 0) { throw "$variant message tests failed." }
            $text = $lines -join "`n"
            if ($text -notmatch '240 tests from 1 test suite ran\. \((\d+) ms total\)') {
                throw "Unexpected message test output for $variant."
            }
            $rows += [pscustomobject]@{ Pair=$pair; Variant=$variant; Tests=240; Milliseconds=[int]$Matches[1] }
        }
    }
} finally {
    $env:Path = $savedPath
    $env:QT_PLUGIN_PATH = $savedQt
}
$rows | Export-Csv -NoTypeInformation -LiteralPath "$logs/message-performance.csv"
$rows | Format-Table -AutoSize
