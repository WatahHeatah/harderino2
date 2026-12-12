# Shared package inventory, publication and runtime isolation.
$PortableRuntimeDirectories = @('Cache','Crashes','Dictionaries','IPC','Logs','Misc',
    'Plugins','ProfileAvatars','Settings','Themes')

function Get-PortableBinaryPaths {
    param([switch] $Mimalloc)
    'chatterino.exe','Qt6Core.dll','Qt6Gui.dll','Qt6Network.dll','Qt6Svg.dll','Qt6Widgets.dll',
    'libcrypto-3-x64.dll','libssl-3-x64.dll','d3dcompiler_47.dll','dxcompiler.dll','dxil.dll',
    'generic/qtuiotouchplugin.dll','iconengines/qsvgicon.dll','networkinformation/qnetworklistmanager.dll',
    'platforms/qwindows.dll','styles/qmodernwindowsstyle.dll',
    'tls/qcertonlybackend.dll','tls/qopensslbackend.dll','tls/qschannelbackend.dll'
    foreach ($format in 'gif','icns','ico','jpeg','svg','tga','tiff','wbmp','webp') {
        "imageformats/q$format.dll"
    }
    if ($Mimalloc) { 'mimalloc-secure.dll','mimalloc-redirect.dll' }
}

function Assert-PlainDirectory {
    param([string] $Path)
    $dir = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if (-not $dir.PSIsContainer) { throw "Expected a directory: $Path" }
    for ($item = $dir; $item; $item = $item.Parent) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Reparse point in directory path: $($item.FullName)"
        }
    }
}

function New-PortableWorkspace {
    param([string] $Parent)
    New-Item -ItemType Directory -Path $Parent -Force | Out-Null
    Assert-PlainDirectory $Parent
    (New-Item -ItemType Directory -Path (Join-Path $Parent ([guid]::NewGuid().ToString('N')))).FullName
}

function Assert-PortableRelativePath {
    param([string] $Relative)
    # Restrict path components to ordinary Windows file names and reject alternate streams.
    if ($Relative -notmatch '^[a-zA-Z0-9_+.-]+(?:/[a-zA-Z0-9_+.-]+)*$' -or
        ($Relative -split '/' | Where-Object { $_ -match '[.]$' })) {
        throw "Invalid manifest relative path: $Relative"
    }
}

function Get-PortableTreeFiles {
    param([string] $Root, [string[]] $Paths)
    Assert-PlainDirectory $Root
    $rootPath = (Get-Item -LiteralPath $Root).FullName
    $files = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $dirs = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($relative in $Paths) {
        Assert-PortableRelativePath $relative
        if (($relative -split '/')[0] -in $PortableRuntimeDirectories -or -not $files.Add($relative)) {
            throw "Forbidden or duplicate package path: $relative"
        }
        $parent = $relative
        while ($parent.Contains('/')) {
            $parent = $parent.Substring(0,$parent.LastIndexOf('/'))
            [void]$dirs.Add($parent)
        }
    }
    $pending = [Collections.Generic.Stack[string]]::new()
    $pending.Push($rootPath)
    while ($pending.Count) {
        foreach ($item in Get-ChildItem -LiteralPath ($pending.Pop()) -Force) {
            $relative = [IO.Path]::GetRelativePath($rootPath,$item.FullName).Replace('\','/')
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Package contains a reparse point: $relative"
            }
            if ($item.PSIsContainer) {
                if (-not $dirs.Contains($relative)) { throw "Unexpected package directory: $relative" }
                $pending.Push($item.FullName)
            } else {
                if (-not $files.Remove($relative)) { throw "Unexpected package file: $relative" }
                [pscustomobject]@{ Path = $relative; Bytes = $item.Length
                    SHA256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash }
            }
        }
    }
    if ($files.Count) { throw "Missing package files: $($files -join ', ')" }
}

function Assert-PortableManifest {
    param([string] $Root, [object[]] $Manifest)
    if (-not $Manifest.Count) { throw 'Empty package manifest.' }
    $actual = @(Get-PortableTreeFiles $Root @($Manifest.Path))
    if (Compare-Object $Manifest $actual -Property Path,Bytes,SHA256) {
        throw "Package contents changed: $Root"
    }
}

function Copy-PortableFiles {
    param([string] $Source, [string] $Destination, [string[]] $Paths)
    Assert-PlainDirectory $Source
    Assert-PlainDirectory $Destination
    foreach ($relative in $Paths) {
        Assert-PortableRelativePath $relative
        $inputPath = Join-Path $Source $relative
        Assert-PlainDirectory (Split-Path -Parent $inputPath)
        $item = Get-Item -LiteralPath $inputPath -Force -ErrorAction Stop
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Expected an ordinary package input file: $inputPath"
        }
        $target = Join-Path $Destination $relative
        $parent = Split-Path -Parent $target
        if (-not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        Assert-PlainDirectory $parent
        [IO.File]::Copy($item.FullName,$target)
    }
}

function Add-PortableMetadata {
    param([string] $Package, [string] $Repo, [string] $Sources, [string] $QtVersion,
          [string] $OpenSslName, [string] $ConanGraph, [switch] $HarfBuzz, [switch] $Mimalloc)
    @('[Paths]', 'Prefix = .', 'Plugins = .') | Set-Content -LiteralPath "$Package/qt.conf" -Encoding ascii
    'portable' | Set-Content -LiteralPath "$Package/modes" -Encoding ascii

    $licenseInputs = [ordered]@{
        Chatterino = @{ Root = $Repo; Files = @('LICENSE') +
            @(Get-ChildItem -LiteralPath "$Repo/LICENSES" -File -Filter '*.txt' |
                ForEach-Object { "LICENSES/$($_.Name)" }) }
        OpenSSL = @{ Root = "$Sources/$OpenSslName"; Files = @('LICENSE.txt') }
    }
    foreach ($module in 'qtbase','qtsvg','qtimageformats') {
        $root = Join-Path $Sources "$module-everywhere-src-$QtVersion/LICENSES"
        $licenseInputs[$module] = @{ Root = $root; Files = @(Get-ChildItem -LiteralPath $root -File -Filter '*.txt' |
                Select-Object -ExpandProperty Name) }
    }
    if ($HarfBuzz) {
        $pin = Import-PowerShellDataFile "$PSScriptRoot/HardenedHarfBuzz.psd1"
        $licenseInputs.HarfBuzz = @{ Root = "$Sources/harfbuzz-$($pin.Version)"; Files = @('COPYING') }
    }
    if ($Mimalloc) {
        $pin = Import-PowerShellDataFile "$PSScriptRoot/HardenedMimalloc.psd1"
        $licenseInputs.mimalloc = @{ Root = "$Sources/mimalloc-v$($pin.Version)"; Files = @('LICENSE','bin/readme.md') }
    }
    if ($ConanGraph) {
        $graph = Get-Content -LiteralPath $ConanGraph -Raw | ConvertFrom-Json
        foreach ($node in $graph.graph.nodes.PSObject.Properties.Value |
                 Where-Object { $_.name -in 'boost','hunspell','zlib' }) {
            $root = Join-Path $node.package_folder 'licenses'
            $licenseInputs[$node.name] = @{ Root = $root; Files = @(Get-ChildItem -LiteralPath $root -File |
                     Select-Object -ExpandProperty Name) }
        }
        foreach ($name in 'boost','hunspell','zlib') {
            if (-not $licenseInputs.Contains($name)) { throw "Missing Conan license inputs: $name" }
        }
    }
    $communi = & git -C $Repo ls-tree HEAD -- lib/libcommuni
    if ($LASTEXITCODE -ne 0 -or $communi -notmatch '^160000 commit ([a-f0-9]{40})\s') {
        throw 'Cannot determine the LibCommuni license source revision.'
    }
    $licenseInputs.LibCommuni = @{ Root = "$Sources/libcommuni-$($Matches[1])"; Files = @('LICENSE') }
    foreach ($name in $licenseInputs.Keys) {
        $entry = $licenseInputs[$name]
        if (-not $entry.Files.Count) { throw "No license inputs: $name" }
        $dest = "$Package/licenses/$name"
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
        Copy-PortableFiles $entry.Root $dest $entry.Files
        foreach ($file in $entry.Files) { "licenses/$name/$file" }
    }
    'qt.conf','modes'
}

function Publish-PortableFiles {
    param([string] $Package, [string] $Destination, [object[]] $Manifest)
    $target = [IO.Path]::GetFullPath($Destination)
    $parent = Split-Path -Parent $target
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    Assert-PlainDirectory $parent
    if (Test-Path -LiteralPath $target) { throw "Destination already exists: $target" }
    Assert-PortableManifest $Package $Manifest
    $incoming = New-PortableWorkspace $parent
    try {
        Copy-PortableFiles $Package $incoming @($Manifest.Path)
        Assert-PortableManifest $incoming $Manifest
        # Move on the destination volume. Directory.Move refuses an existing target.
        [IO.Directory]::Move($incoming,$target)
    } finally {
        Remove-PortableWorkspace $incoming $parent
    }
    Assert-PortableManifest $target $Manifest
}

function Remove-PortableWorkspace {
    param([string] $Path, [string] $Parent)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    Assert-PlainDirectory $Path
    $item = Get-Item -LiteralPath $Path
    if ($item.Parent.FullName -ne (Get-Item -LiteralPath $Parent).FullName -or $item.Name -notmatch '^[a-f0-9]{32}$') {
        throw "Refusing to remove a directory outside the disposable root: $Path"
    }
    Remove-Item -LiteralPath $item.FullName -Force -Recurse
}

function Stop-PortableProcess {
    param([Diagnostics.Process] $Process)
    if ($null -eq $Process) { return }
    try {
        if (-not $Process.HasExited) {
            try { $Process.Kill() } catch [InvalidOperationException] {
                if (-not $Process.HasExited) { throw }
            }
            if (-not $Process.WaitForExit(5000)) { throw 'Timed out stopping verification process.' }
        }
    } finally { $Process.Dispose() }
}

function Invoke-PortableVerification {
    param([string] $Package, [object[]] $Manifest, [string] $RunParent,
          [scriptblock] $Check, [switch] $KeepRun)
    Assert-PortableManifest $Package $Manifest
    $packagePath = (Get-Item -LiteralPath $Package).FullName.TrimEnd('\') + '\'
    $runParentPath = [IO.Path]::GetFullPath($RunParent).TrimEnd('\') + '\'
    if ($runParentPath.StartsWith($packagePath,[StringComparison]::OrdinalIgnoreCase)) {
        throw 'Verification directory must be outside the package.'
    }
    $ancestor = [IO.DirectoryInfo]::new($runParentPath)
    while ($ancestor) {
        if ((Test-Path -LiteralPath (Join-Path $ancestor.FullName 'chatterino.exe')) -and
            (Test-Path -LiteralPath (Join-Path $ancestor.FullName 'qt.conf'))) {
            throw 'Verification directory must be outside all packaged application directories.'
        }
        $ancestor = $ancestor.Parent
    }
    $run = New-PortableWorkspace $RunParent
    try {
        $bin = (New-Item -ItemType Directory -Path "$run/bin").FullName
        $profile = (New-Item -ItemType Directory -Path "$run/profile").FullName
        Copy-PortableFiles $Package $bin @($Manifest.Path)
        Assert-PortableManifest $bin $Manifest
        $start = [Diagnostics.ProcessStartInfo]::new("$bin/chatterino.exe")
        $start.WorkingDirectory = $bin
        $start.UseShellExecute = $false
        $start.ArgumentList.Add("--portable-dir=$profile")
        $start.Environment['PATH'] = "$env:SystemRoot\System32;$env:SystemRoot"
        foreach ($key in @($start.Environment.Keys)) {
            if ($key -like 'QT_*' -or $key -like 'CHATTERINO_*' -or $key -eq 'MIMALLOC_DISABLE_REDIRECT' -or
                $key -in 'QTDIR','OPENSSL_CONF','OPENSSL_MODULES','SSL_CERT_FILE','SSL_CERT_DIR') {
                [void]$start.Environment.Remove($key)
            }
        }
        # Without an explicit --portable switch, this also tests the packaged modes file.
        & $Check $start $bin $profile $run
        Assert-PortableManifest $bin $Manifest
    } finally {
        try {
            if ($KeepRun) { Write-Host "Retained diagnostic directory: $run" }
            else { Remove-PortableWorkspace $run $RunParent }
        } finally { Assert-PortableManifest $Package $Manifest }
    }
}
