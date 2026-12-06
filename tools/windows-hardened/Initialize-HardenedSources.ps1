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
    foreach ($module in 'qtbase','qtsvg','qtimageformats') {
        $name = "$module-everywhere-src-$qtVersion"
        $archive = Join-Path $downloads "$name.tar.xz"
        $url = "$($qtPin.DownloadBase)/$name.tar.xz"
        Save-ReleaseAsset "$url.sha256" "$archive.sha256"
        $published = [regex]::Match((Get-Content "$archive.sha256" -Raw), '(?i)\b[0-9a-f]{64}\b').Value
        if ($published -ne $qtPin.Modules[$module]) {
            throw "Published Qt SHA-256 does not match the pin for $name."
        }
        Save-ReleaseAsset $url $archive
        $manifest = Join-Path $PSScriptRoot "patches/$module-$qtVersion.json"
        if (-not (Test-Path -LiteralPath $manifest -PathType Leaf)) { $manifest = $null }
        Prepare-Source $name $archive $qtPin.Modules[$module] $manifest
    }
}
