# Invoked after the per-image audit. Ninja and OpenSSL retain complementary evidence.
$roots = [ordered]@{
    chatterino = $build
    qtbase = Join-Path $qtWork 'qtbase'
    qtsvg = Join-Path $qtWork 'qtsvg'
    qtimageformats = Join-Path $qtWork 'qtimageformats'
}
if ($Mimalloc) {
    $roots['mimalloc'] = Join-Path $hard "b/mimalloc-v$($mimallocPin.Version)"
    # The exact Qt/OpenSSL binaries were audited before their reproducible
    # intermediates were removed. Bind that evidence to the deployed hashes.
    foreach ($name in 'qtbase','qtsvg','qtimageformats') { $roots.Remove($name) }
    $previous = Join-Path $output 'logs/master-hardened-qt6.12.1'
    $past = @(Import-Csv -LiteralPath "$previous/image-mitigation-coverage.csv" |
        Where-Object Origin -in 'Qt from source','OpenSSL')
    $current = @(Import-Csv -LiteralPath "$logs/image-mitigation-coverage.csv" |
        Where-Object Origin -in 'Qt from source','OpenSSL')
    if ($past.Count -ne $current.Count -or $current.Count -lt 20) {
        throw 'Previous Qt/OpenSSL image audit does not match the reused deployment.'
    }
    foreach ($image in $current) {
        $match = @($past | Where-Object Image -eq $image.Image)
        if ($match.Count -ne 1 -or $match[0].SHA256 -ne $image.SHA256 -or
            $match[0].PdbGuid -ne $image.PdbGuid) {
            throw "Reused dependency lacks matching compiler/COFF evidence: $($image.Image)"
        }
    }
    $evidence = Join-Path $logs 'reused-dependency-evidence'
    New-Item -ItemType Directory -Force $evidence | Out-Null
    foreach ($file in 'coff-summary.csv','coff-evidence.csv','compiled-command-audit.csv',
            'openssl-command-audit.txt','ninja-qtbase-commands.txt',
            'ninja-qtsvg-commands.txt','ninja-qtimageformats-commands.txt') {
        Copy-Item -LiteralPath "$previous/$file" -Destination $evidence -Force
    }
    $oldCommands = @(Import-Csv -LiteralPath "$evidence/compiled-command-audit.csv" |
        Where-Object root -Match 'qt-6\.12\.1')
    $oldCoff = @(Import-Csv -LiteralPath "$evidence/coff-summary.csv" |
        Where-Object root -Match 'qt-6\.12\.1|openssl-3\.5\.10')
    if (-not $oldCommands -or ($oldCommands | Where-Object { $_.required_missing -or $_.prohibited }) -or
        $oldCoff.Count -lt 4 -or ($oldCoff | Where-Object { [int]$_.objects -le 0 })) {
        throw 'Previous Qt/OpenSSL compiler or COFF evidence is incomplete.'
    }
}
foreach ($package in Get-ChildItem -LiteralPath "$hard/conan-cache/p/b" -Directory) {
    $dir = Join-Path $package.FullName 'b/build/Release'
    if (Test-Path "$dir/build.ninja") {
        $roots[$package.Name] = $dir
        if (-not (Test-Path "$dir/compile_commands.json")) {
            & $ninja -C $dir -t compdb -x | Set-Content "$dir/compile_commands.json"
            if ($LASTEXITCODE -ne 0) { throw "Unable to export compiler commands for $dir." }
        }
    }
}

foreach ($entry in $roots.GetEnumerator()) {
    $path = $entry.Value
    $commandLog = Join-Path $logs "ninja-$($entry.Key)-commands.txt"
    & $ninja -C $path -t commands | Set-Content -LiteralPath $commandLog
    if ($LASTEXITCODE -ne 0) { throw "Unable to export Ninja commands for $path." }
    $linkCommands = @(Select-String -LiteralPath $commandLog -Pattern 'link\.exe.+/out:.+\.(dll|exe)\b')
    foreach ($link in $linkCommands) {
        foreach ($flag in '/GUARD:CF','/GUARD:EHCONT','/CETCOMPAT','/DYNAMICBASE','/HIGHENTROPYVA','/NXCOMPAT') {
            if ($link.Line -notmatch "(?:\s|^)$flag(?:\s|$)") {
                throw "Missing $flag in $commandLog at line $($link.LineNumber)."
            }
        }
    }
    Copy-Item -LiteralPath "$path/.ninja_log" -Destination "$logs/ninja-$($entry.Key)-executed.tsv" -Force
}

$sslCmakeInputs = [ordered]@{
    OPENSSL_INCLUDE_DIR = "$ssl/include"
    OPENSSL_SSL_LIBRARY = "$ssl/lib/libssl.lib"
    OPENSSL_CRYPTO_LIBRARY = "$ssl/lib/libcrypto.lib"
}
$cacheLines = (Get-Content -LiteralPath "$build/CMakeCache.txt") -replace '\\','/'
$appNinjaCommands = (Get-Content -LiteralPath "$logs/ninja-chatterino-commands.txt" -Raw) -replace '\\','/'
foreach ($key in $sslCmakeInputs.Keys) {
    $inputPath = $sslCmakeInputs[$key] -replace '\\','/'
    if (-not ($cacheLines -match "^${key}:[^=]+=$([regex]::Escape($inputPath))$") -or
        $appNinjaCommands -notmatch [regex]::Escape($inputPath)) {
        throw "CMake and the generated compiler or linker commands do not resolve $key to $inputPath."
    }
}
if ($appNinjaCommands -match '(?i)(?:deps/hardened/openssl|openssl-3\.3\.2|openssl3\.3\.2[^/]*)(?:/|\s)') {
    throw 'Chatterino compiler or linker commands contain the previous OpenSSL path.'
}
$compiledSslHeaders = @(& $ninja -C $build -t deps | Where-Object { $_ -match '[/\\]include[/\\]openssl[/\\]' } |
    ForEach-Object { [IO.Path]::GetFullPath($_.Trim(),$build) -replace '\\','/' } | Sort-Object -Unique)
$sslInclude = ($sslCmakeInputs.OPENSSL_INCLUDE_DIR -replace '\\','/') + '/openssl/'
if ($LASTEXITCODE -ne 0 -or -not $compiledSslHeaders -or
    ($compiledSslHeaders | Where-Object { -not $_.StartsWith($sslInclude,[StringComparison]::OrdinalIgnoreCase) })) {
    throw 'Ninja dependency records did not resolve all compiled OpenSSL headers to the pinned install.'
}
@(
    $cacheLines | Where-Object { $_ -match '^OPENSSL_(INCLUDE_DIR|SSL_LIBRARY|CRYPTO_LIBRARY):' }
    $compiledSslHeaders
) | Set-Content -LiteralPath "$logs/openssl-app-inputs.txt"

$opensslLogRoot = $hardLogs
$sslLogs = Get-ChildItem -LiteralPath $opensslLogRoot -Filter 'openssl-build*.log' -File
$sslCommands = @(Get-Content -LiteralPath ($sslLogs | Sort-Object LastWriteTime).FullName)
$compile = @($sslCommands -match '^\s*"cl"\s.*\s-c\s')
$sslLinks = @($sslCommands -match '^\s*(?:cmd /C ")?"link"\s')
$asm = @($sslCommands -match '(?i)^\s*"?[^"]*nasm(?:\.exe)?"?\s.*\bwin64\b')
if (-not $compile -or -not $sslLinks -or -not $asm -or
    ($sslCommands -match '(?i)(?:^|\s)[/-](?:guard:(?:cf|ehcont)|qspectre(?:-load(?:-cf)?)?)(?:\s|$)')) {
    throw 'OpenSSL command audit failed. Inspect openssl-build.log.'
}
foreach ($command in $compile) {
    foreach ($flag in '/MD','/O2','/Ob2','/GS','/sdl','/Zi') {
        if ($command -notmatch "(?:\s|^)$flag(?:\s|$)") {
            throw "OpenSSL compiler command omitted $flag."
        }
    }
}
foreach ($command in $sslLinks) {
    foreach ($flag in '/CETCOMPAT','/DYNAMICBASE','/HIGHENTROPYVA','/NXCOMPAT','/LARGEADDRESSAWARE',
        '/DEBUG:FULL','/OPT:REF','/OPT:ICF','/INCREMENTAL:NO') {
        if ($command -notmatch "(?:\s|^)$flag(?:\s|$)") {
            throw "OpenSSL linker command omitted $flag."
        }
    }
}
@(
    "OpenSSL C compiler commands checked: $($compile.Count)"
    "OpenSSL linker commands checked: $($sslLinks.Count)"
    "OpenSSL x64 NASM invocations identified: $($asm.Count)"
) | Set-Content -LiteralPath "$logs/openssl-command-audit.txt"
$sslBuild = Join-Path $hard "b/$openSslName"
$auxiliaryImages = if ($Mimalloc) {
    @("$ssl/bin/openssl.exe","$ssl/lib/ossl-modules/legacy.dll")
} else {
    @("$ssl/bin/openssl.exe","$sslBuild/providers/legacy.dll","$sslBuild/providers/fips.dll")
}
$sslAuxiliaryCoverage = foreach ($path in $auxiliaryImages) {
    $name = Split-Path -Leaf $path
    $report = (Invoke-Checked $dumpbin @('/HEADERS','/LOADCONFIG',$path)) -join "`n"
    $report | Set-Content -LiteralPath "$binaryLogs/openssl-build-$name.txt"
    [pscustomobject]@{
        Image = $name
        SHA256 = (Get-FileHash -LiteralPath $path).Hash
        X64 = $report -match '8664 machine \(x64\)'
        LargeAddress = $report -match 'Application can handle large \(>2GB\) addresses'
        CET = $report -match 'CET compatible'
        ASLR = $report -match '(?m)^\s*Dynamic base\s*$'
        HighEntropy = $report -match 'High Entropy Virtual Addresses'
        DEP = $report -match 'NX compatible'
        CfgHeader = $report -match '(?m)^\s*Control Flow Guard\s*$'
        Fids = Get-LoadConfigCount $report 'Guard CF function count'
        EhTable = $report -match 'EH Continuation table present'
        EhTargets = Get-LoadConfigCount $report 'Guard EH continuation count'
        Pdb = $report -match '(?m)Format: RSDS, [^\r\n]+\.pdb'
    }
}
$sslAuxiliaryCoverage | Export-Csv -LiteralPath "$logs/openssl-build-images.csv" -NoTypeInformation
if ($sslAuxiliaryCoverage | Where-Object {
    -not ($_.X64 -and $_.LargeAddress -and $_.CET -and $_.ASLR -and $_.HighEntropy -and $_.DEP -and $_.Pdb) -or
        $_.CfgHeader -or $_.Fids -or $_.EhTable -or $_.EhTargets
}) { throw 'An OpenSSL CLI or provider image has unexpected mitigation coverage.' }
$coffRoots = @($roots.Values)
if (-not $Mimalloc) { $coffRoots += Join-Path $hard "b/$openSslName" }
Invoke-Checked $python (@("$PSScriptRoot/audit_hardened_objects.py",'--logs',$logs) + $coffRoots) 'coff-audit.log'

$systemImports = Import-Csv -LiteralPath "$logs/runtime-imports.csv" |
    Where-Object Location -eq 'Windows' |
    ForEach-Object { Join-Path "$env:SystemRoot/System32" $_.Import }
$systemLoaded = if (Test-Path -LiteralPath "$logs/smoke.log") {
    Get-Content -LiteralPath "$logs/smoke.log" | Where-Object { $_ -like "$env:SystemRoot\*.dll" }
}
$windowsCoverage = foreach ($path in @($systemImports) + @($systemLoaded) | Sort-Object -Unique) {
    $osReport = (Invoke-Checked $dumpbin @('/HEADERS','/LOADCONFIG',$path)) -join "`n"
    [pscustomobject]@{
        SystemDll = $path
        Version = (Get-Item -LiteralPath $path).VersionInfo.FileVersion
        CFG = $osReport -match '(?m)^\s*Control Flow Guard\s*$'
        Fids = Get-LoadConfigCount $osReport 'Guard CF function count'
        EhTargets = Get-LoadConfigCount $osReport 'Guard EH continuation count'
        CET = $osReport -match 'CET compatible'
        ASLR = $osReport -match '(?m)^\s*Dynamic base\s*$'
        HighEntropy = $osReport -match 'High Entropy Virtual Addresses'
        DEP = $osReport -match 'NX compatible'
    }
}
$windowsCoverage | Export-Csv -LiteralPath "$logs/windows-image-coverage.csv" -NoTypeInformation
if ($Mimalloc) {
    $manifest = Join-Path $logs 'embedded.manifest'
    Invoke-Checked (Get-Command mt.exe).Source @('-nologo',"-inputresource:$deploy/chatterino.exe;#1","-out:$manifest")
    [xml]$xml = Get-Content -LiteralPath $manifest -Raw
    $heaps = @($xml.SelectNodes("//*[local-name()='heapType']"))
    if ($heaps.Count -ne 1 -or
        $heaps[0].NamespaceURI -cne 'http://schemas.microsoft.com/SMI/2020/WindowsSettings' -or
        $heaps[0].InnerText -cne 'SegmentHeap') {
        throw 'The embedded executable does not contain exactly one Microsoft 2020 SegmentHeap setting.'
    }
    'PASS: exactly one embedded Microsoft 2020 SegmentHeap setting.' |
        Set-Content -LiteralPath "$logs/segment-heap-audit.txt"
}
