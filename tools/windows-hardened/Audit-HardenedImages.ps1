# Called by the hardened Deploy and Audit stages after packaging.
$dumpbin = (Get-Command dumpbin.exe).Source
$binaryLogs = Join-Path $logs 'dumpbin'
New-Item -ItemType Directory -Force $binaryLogs,$symbols | Out-Null

function Get-LoadConfigCount {
    param([string] $Report, [string] $Field)
    $match = [regex]::Match($Report, "(?m)^\s*([0-9A-Fa-f]+) $Field\s*$")
    if ($match.Success) { [Convert]::ToInt64($match.Groups[1].Value,16) } else { 0 }
}

$images = @(Get-ChildItem -LiteralPath $deploy -Recurse -File | Where-Object Extension -in '.exe','.dll')
if (-not $images) { throw 'No hardened deployment images were found.' }
$coverage = foreach ($image in $images) {
    $relative = [IO.Path]::GetRelativePath($deploy,$image.FullName)
    $logName = ($relative -replace '[\\/]','__') + '.txt'
    $report = (Invoke-Checked $dumpbin @('/HEADERS','/LOADCONFIG',$image.FullName)) -join "`n"
    $report | Set-Content -LiteralPath "$binaryLogs/$logName"

    $origin = switch -Regex ($image.Name) {
        '^chatterino\.exe$' { 'Chatterino' }
        '^lib(crypto|ssl)-3-x64\.dll$' { 'OpenSSL' }
        '^mimalloc-secure\.dll$' { 'mimalloc from source' }
        '^mimalloc-redirect\.dll$' { 'Official mimalloc redirector' }
        '^(d3dcompiler_47|dxcompiler|dxil|msvcp140.*|vcruntime140.*)\.dll$' { 'Microsoft redistributable' }
        default { 'Qt from source' }
    }
    $feat = [regex]::Match($report,'C/C\+\+=(\d+), /GS=(\d+), /sdl=(\d+), guardN=(\d+)')
    $pdb = [regex]::Match($report,'(?m)Format: RSDS, (\{[^}]+\}), (\d+), ([^\r\n]+\.pdb)')
    $symbolRelative = $null
    if ($origin -notin 'Microsoft redistributable','Official mimalloc redirector' -and $pdb.Success) {
        $pdbPath = $pdb.Groups[3].Value
        if ($origin -eq 'OpenSSL') {
            # Its installed PDB was captured alongside the DLL. A later build may have
            # advanced the age of the PDB at the original compiler output path.
            $pdbPath = Join-Path "$ssl/bin" ([IO.Path]::GetFileName($pdbPath))
        }
        $pdbDir = Join-Path $symbols (Split-Path -Parent $relative)
        New-Item -ItemType Directory -Force $pdbDir | Out-Null
        if (-not (Test-Path -LiteralPath $pdbPath -PathType Leaf)) { throw "Missing linked PDB for $relative at $pdbPath." }
        Invoke-Checked $python @("$PSScriptRoot/check_pdb_identity.py",$pdbPath,
            $pdb.Groups[1].Value,$pdb.Groups[2].Value)
        Copy-Item -LiteralPath $pdbPath -Destination $pdbDir -Force
        $symbolRelative = [IO.Path]::GetRelativePath($symbols,
            (Join-Path $pdbDir ([IO.Path]::GetFileName($pdbPath)))).Replace('\','/')
    }
    [pscustomobject]@{
        Image = $relative
        Origin = $origin
        Version = $image.VersionInfo.FileVersion
        LinkerVersion = [regex]::Match($report,'(?m)^\s*(\d+\.\d+) linker version').Groups[1].Value
        X64 = $report -match '8664 machine \(x64\)'
        ASLR = $report -match '(?m)^\s*Dynamic base\s*$'
        Relocations = $report -match '(?m)^\s*[1-9A-F][0-9A-F]*\s+\[\s*[1-9A-F][0-9A-F]*\]\s+RVA \[size\] of Base Relocation Directory'
        HighEntropy = $report -match 'High Entropy Virtual Addresses'
        LargeAddress = $report -match 'Application can handle large \(>2GB\) addresses'
        DEP = $report -match 'NX compatible'
        CET = $report -match 'CET compatible'
        CfgHeader = $report -match '(?m)^\s*Control Flow Guard\s*$'
        CfgInstrumented = $report -match '(?m)^\s*CF instrumented\s*$'
        Fids = Get-LoadConfigCount $report 'Guard CF function count'
        EhTable = $report -match 'EH Continuation table present'
        EhTargets = Get-LoadConfigCount $report 'Guard EH continuation count'
        StackCookie = $report -match '(?m)^\s*0*[1-9A-F][0-9A-F]* Security Cookie\s*$'
        CompilerObjects = $feat.Groups[1].Value
        GSObjects = $feat.Groups[2].Value
        SDLObjects = $feat.Groups[3].Value
        GuardObjects = $feat.Groups[4].Value
        Symbol = $symbolRelative
        PdbGuid = $pdb.Groups[1].Value
        PdbAge = $pdb.Groups[2].Value
        SHA256 = (Get-FileHash -LiteralPath $image.FullName).Hash
    }
}
$coverage | Export-Csv -LiteralPath "$logs/image-mitigation-coverage.csv" -NoTypeInformation
if ($Mimalloc) {
    $redirect = @($coverage | Where-Object Origin -eq 'Official mimalloc redirector')
    $allocator = @($coverage | Where-Object Origin -eq 'mimalloc from source')
    if ($redirect.Count -ne 1 -or $allocator.Count -ne 1 -or
        $redirect[0].SHA256 -ne $mimallocPin.RedirectSha256 -or
        -not ($redirect[0].X64 -and $redirect[0].ASLR -and $redirect[0].HighEntropy -and $redirect[0].DEP) -or
        $redirect[0].CfgHeader -or $redirect[0].Fids -or $redirect[0].EhTable -or
        $redirect[0].EhTargets -or $redirect[0].CET) {
        throw 'The official redirector exception does not match its pinned hash and known PE properties.'
    }
}
$unprotected = $coverage | Where-Object {
    $_.Origin -notin 'Microsoft redistributable','Official mimalloc redirector' -and (
        -not ($_.X64 -and $_.ASLR -and $_.Relocations -and $_.HighEntropy -and $_.LargeAddress -and
            $_.DEP -and $_.CET -and $_.PdbGuid -and $_.LinkerVersion -eq '14.52') -or
        ($_.Origin -eq 'OpenSSL' -and ($_.CfgHeader -or $_.Fids -or $_.EhTable -or $_.EhTargets)) -or
        ($_.Origin -in 'Chatterino','Qt from source','mimalloc from source' -and
            -not ($_.CfgHeader -and $_.CfgInstrumented -and $_.Fids -and $_.EhTable -and $_.EhTargets))
    )
}
if ($unprotected) { throw "Unexpected PE coverage. See $logs/image-mitigation-coverage.csv for $($unprotected.Image -join ', ')." }
$coverage | Format-Table Image,CfgHeader,Fids,EhTable,EhTargets,CET,ASLR,HighEntropy,DEP
