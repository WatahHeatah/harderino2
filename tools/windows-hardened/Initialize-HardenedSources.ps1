#Requires -Version 7.0
[CmdletBinding()]
param(
    [ValidateSet('All','OpenSSL','Qt')]
    [string] $Stage = 'All',
    [string] $OutputRoot,
    [string] $DependencyRoot
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
if (-not (Test-Path $python)) { throw 'Run Initialize-Tools.ps1 first.' }
$downloads = Join-Path $downloads 'hardened'
$hard = Join-Path $deps 'hardened'
$sources = Join-Path $hard 'sources'
New-Item -ItemType Directory -Force $downloads,$sources | Out-Null
$pin = Import-PowerShellDataFile "$PSScriptRoot/HardenedOpenSSL.psd1"
$release = "openssl-$($pin.Version)"
$archiveUrl = "https://github.com/openssl/openssl/releases/download/$release/$release.tar.gz"

function Save-ReleaseAsset([string] $Url, [string] $Path) {
    if (Test-Path -LiteralPath $Path) { return }
    & curl.exe --fail --location --silent --show-error --retry 3 $Url --output "$Path.partial"
    if ($LASTEXITCODE -ne 0) { throw "Could not download $Url." }
    Move-Item -LiteralPath "$Path.partial" -Destination $Path
}

function Prepare-Source($name, $archive, $hash, $patchManifest) {
    $arguments = @()
    if ($patchManifest) { $arguments = @('--manifest', $patchManifest) }
    & $python -B "$PSScriptRoot/prepare_sources.py" $archive $hash $name $sources @arguments
    if ($LASTEXITCODE -ne 0) { throw "Source preparation failed for $name." }
}

if ($Stage -in 'All','OpenSSL') {
    $releaseArchive = Join-Path $downloads "$release.tar.gz"
    Save-ReleaseAsset $archiveUrl $releaseArchive
    Save-ReleaseAsset "$archiveUrl.sha256" "$releaseArchive.sha256"
    Save-ReleaseAsset "$archiveUrl.asc" "$releaseArchive.asc"
    $keyFile = Join-Path $downloads 'openssl-pubkeys.asc'
    Save-ReleaseAsset 'https://openssl-library.org/source/pubkeys.asc' $keyFile
    $published = [regex]::Match((Get-Content "$releaseArchive.sha256" -Raw),'(?i)\b[a-f0-9]{64}\b').Value
    if ($published -ne $pin.Sha256 -or (Get-FileHash -LiteralPath $releaseArchive).Hash -ne $pin.Sha256) {
        throw "OpenSSL release SHA-256 mismatch for $releaseArchive."
    }

    # Git for Windows GnuPG expects MSYS paths. Convert all absolute paths.
    $git = Get-Command git.exe -ErrorAction Stop
    $gitRoot = Split-Path (Split-Path $git.Source)
    $gpg = Join-Path $gitRoot 'usr/bin/gpg.exe'
    $cygpath = Join-Path $gitRoot 'usr/bin/cygpath.exe'
    $keyring = Join-Path $downloads 'gpg'
    New-Item -ItemType Directory -Force $keyring | Out-Null
    $gpgHome = & $cygpath -u $keyring
    $gpgKey = & $cygpath -u $keyFile
    $gpgArchive = & $cygpath -u $releaseArchive
    $gpgSignature = & $cygpath -u "$releaseArchive.asc"
    & $gpg --homedir $gpgHome --batch --import $gpgKey
    if ($LASTEXITCODE -ne 0) { throw 'OpenSSL signing key import failed.' }
    $signature = & $gpg --homedir $gpgHome --batch --no-auto-key-retrieve --status-fd 1 --verify $gpgSignature $gpgArchive 2>&1
    if ($LASTEXITCODE -ne 0 -or -not ($signature -match "^\[GNUPG:\] VALIDSIG .+ $($pin.SigningPrimaryKey)$")) {
        $signature
        throw 'The OpenSSL release signature did not match the published signing certificate.'
    }
    $signature | Set-Content (Join-Path $downloads "$release-signature.log")

    Prepare-Source $release $releaseArchive $pin.Sha256
    $jomArchive = Join-Path $downloads 'jom-1.1.7.zip'
    Save-ReleaseAsset 'https://download.qt.io/official_releases/jom/jom_1_1_7.zip' $jomArchive
    if ((Get-FileHash -LiteralPath $jomArchive).Hash -ne '4c8af345586a9a08fbfd2f613fcac748226d91a75627aa3581b297dd513046fe') {
        throw 'Jom archive SHA-256 mismatch.'
    }
    if (-not (Test-Path "$hard/jom/jom.exe")) {
        Expand-Archive -LiteralPath $jomArchive -DestinationPath "$hard/jom" -Force
    }
}

if ($Stage -in 'All','Qt') {
    $qtArchives = [ordered]@{
        qtbase = '56001b905601bb9023d399f3ba780d7fa940f3e4861e496a7c490331f49e0b80'
        qtsvg = '35eb516460f00f264eb504baa253432384351cf23fb9980a5857190e8deef438'
        qtimageformats = '049bfb99845e4801672aca07c3c4fc4c140f932a3a33faa899419579e33ef1c8'
    }
    foreach ($module in $qtArchives.Keys) {
        $name = "$module-everywhere-src-6.8.3"
        $archive = Join-Path $downloads "$name.tar.xz"
        Save-ReleaseAsset "https://download.qt.io/archive/qt/6.8/6.8.3/submodules/$name.tar.xz" $archive
        $manifest = if ($module -eq 'qtbase') { "$PSScriptRoot/patches/qtbase-6.8.3.json" }
        Prepare-Source $name $archive $qtArchives[$module] $manifest
    }
}
