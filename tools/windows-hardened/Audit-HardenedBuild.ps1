# Invoked after the per-image audit. Ninja and OpenSSL retain complementary evidence.
$roots = [ordered]@{
    chatterino = $build
    qtbase = Join-Path $qtWork 'qtbase'
    qtsvg = Join-Path $qtWork 'qtsvg'
    qtimageformats = Join-Path $qtWork 'qtimageformats'
}
if ($HarfBuzzVariant) {
    $roots.harfbuzz = Join-Path $hard "b/$hbName"
}
if ($Mimalloc) {
    $roots.mimalloc = Join-Path $hard "b/mimalloc-v$($mimallocPin.Version)"
}
$conanGraph = Get-Content -LiteralPath "$conanOutput/graph.json" -Raw | ConvertFrom-Json
foreach ($package in $conanGraph.graph.nodes.PSObject.Properties.Value |
         Where-Object { $_.name -in 'hunspell','zlib' }) {
    $dir = Join-Path (Split-Path $package.package_folder) 'b/build/Release'
    if (-not (Test-Path "$dir/build.ninja")) {
        throw "No build evidence for $($package.ref) at $dir."
    }
    $roots[$package.name] = $dir
    if (-not (Test-Path "$dir/compile_commands.json")) {
        & $ninja -C $dir -t compdb -x | Set-Content "$dir/compile_commands.json"
        if ($LASTEXITCODE -ne 0) { throw "Unable to export compiler commands for $dir." }
    }
}

foreach ($entry in $roots.GetEnumerator()) {
    $path = $entry.Value
    $compilerRecords = @(Get-ChildItem "$path/CMakeFiles/*" -Include 'CMakeCCompiler.cmake','CMakeCXXCompiler.cmake' -File -Recurse)
    if (-not $compilerRecords -or ($compilerRecords | Where-Object {
        (Get-Content -LiteralPath $_.FullName -Raw) -notmatch 'set\(CMAKE_(C|CXX)_COMPILER_VERSION "19\.52\.37032(?:\.0)?"\)'
    })) {
        throw "CMake does not record MSVC 19.52.37032 for $path."
    }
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
    if ($ltoEnabled) {
        $executed = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($line in Get-Content -LiteralPath "$path/.ninja_log") {
            $fields = $line.Split([char]9)
            if ($fields.Count -eq 5) { [void]$executed.Add($fields[3].Replace('\','/')) }
        }
        $builtLinks = @(Select-String -LiteralPath $commandLog -Pattern '(?i)\b(?:link|lib)\.exe"?\s.+?/out:(?:"([^"]+)"|(\S+))' |
            Where-Object {
                $capture = $_.Matches[0].Groups
                $linked = $capture[1].Value + $capture[2].Value
                $fullPath = [IO.Path]::GetFullPath($linked, [IO.Path]::GetFullPath($path))
                $relative = [IO.Path]::GetRelativePath($path, $fullPath).Replace('\','/')
                $executed.Contains($relative) -and (Test-Path -LiteralPath $fullPath -PathType Leaf)
            })
        if (-not $builtLinks) { throw "No built linker or librarian commands in $commandLog." }
        foreach ($builtLink in $builtLinks) {
            if ($builtLink.Line -notmatch '(?i)(?:^|\s)/LTCG(?:\s|$)' -or
                $builtLink.Line -match '(?i)(?:^|\s)/(?:LTCG:\S+|GENPROFILE\S*|FASTGENPROFILE\S*|USEPROFILE\S*)') {
                throw "Expected full /LTCG in $commandLog at line $($builtLink.LineNumber)."
            }
        }
        "$($builtLinks.Count) built linker and librarian commands use full /LTCG." |
            Set-Content -LiteralPath "$logs/lto-$($entry.Key)-links.txt"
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
if (-not ($sslCommands -match 'Program Maintenance Utility Version 14\.52\.37032(?:\.0)?\b') -or
    -not $compile -or -not $sslLinks -or -not $asm -or
    ($sslCommands -match '(?i)(?:^|\s)[/-](?:guard:(?:cf|ehcont)|qspectre(?:-load(?:-cf)?)?)(?:\s|$)')) {
    throw 'OpenSSL command audit failed. Inspect openssl-build.log.'
}
if ($ltoEnabled) {
    $sslArchives = @($sslCommands -match '^\s*"lib"\s')
    if (-not $sslArchives -or (($sslLinks + $sslArchives) -notmatch '(?i)(?:^|\s)/LTCG(?:\s|$)') -or
        ($compile -notmatch '(?i)(?:^|\s)/GL(?:\s|$)')) {
        throw 'OpenSSL compile, archive or final-link command omitted the requested LTO flags.'
    }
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
$auxiliaryImages = @("$ssl/bin/openssl.exe","$sslBuild/providers/legacy.dll","$sslBuild/providers/fips.dll")
$sslAuxiliaryCoverage = foreach ($path in $auxiliaryImages) {
    $name = Split-Path -Leaf $path
    $report = (Invoke-Checked $dumpbin @('/HEADERS','/LOADCONFIG',$path)) -join "`n"
    $report | Set-Content -LiteralPath "$binaryLogs/openssl-build-$name.txt"
    [pscustomobject]@{
        Image = $name
        LinkerVersion = [regex]::Match($report,'(?m)^\s*(\d+\.\d+) linker version').Groups[1].Value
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
    -not ($_.X64 -and $_.LargeAddress -and $_.CET -and $_.ASLR -and $_.HighEntropy -and $_.DEP -and $_.Pdb -and
        $_.LinkerVersion -eq '14.52') -or
        $_.CfgHeader -or $_.Fids -or $_.EhTable -or $_.EhTargets
}) { throw 'An OpenSSL CLI or provider image has unexpected mitigation coverage.' }
$coffRoots = @($roots.Values)
$coffRoots += Join-Path $hard "b/$openSslName"
$coffArgs = @("$PSScriptRoot/audit_hardened_objects.py",'--logs',$logs)
if ($ltoEnabled) { $coffArgs += '--lto' }
Invoke-Checked $python ($coffArgs + $coffRoots) 'coff-audit.log'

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

$manifest = Join-Path $logs 'embedded.manifest'
Invoke-Checked (Get-Command mt.exe).Source @('-nologo',"-inputresource:$deploy/chatterino.exe;#1","-out:$manifest")
[xml]$xml = Get-Content -LiteralPath $manifest -Raw
$heaps = @($xml.SelectNodes("//*[local-name()='heapType']"))
if ($heaps.Count -ne 1 -or
    $heaps[0].NamespaceURI -cne 'http://schemas.microsoft.com/SMI/2020/WindowsSettings' -or
    $heaps[0].InnerText -cne 'SegmentHeap') {
    throw 'Expected exactly one Microsoft 2020 SegmentHeap setting in the embedded manifest.'
}
