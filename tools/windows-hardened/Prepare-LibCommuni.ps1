# Dot-sourced by the hardened application configuration.
$communiCommit = '9dc0de7c91d362abc431f680dd94e81eadf41622'
$communi = Join-Path $source 'lib/libcommuni'
$gitlink = & git -C $source ls-tree HEAD -- lib/libcommuni
if ($LASTEXITCODE -ne 0 -or $gitlink -notmatch "^160000 commit $communiCommit\tlib/libcommuni$") {
    throw 'LibCommuni does not match the compatibility patch pin.'
}
$communiHead = & git -C $communi rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $communiHead -ne $communiCommit) {
    throw 'Initialize the pinned LibCommuni submodule before configuring.'
}
$communiName = "libcommuni-$communiCommit"
$archiveRoot = Join-Path $downloads 'hardened'
New-Item -ItemType Directory -Force $archiveRoot | Out-Null
$communiArchive = Join-Path $archiveRoot "$communiName.tar"
& git -C $communi archive --format=tar "--prefix=$communiName/" "--output=$communiArchive" $communiCommit
if ($LASTEXITCODE -ne 0) { throw 'Could not archive the pinned LibCommuni tree.' }
$sourceRoot = Join-Path $deps 'hardened/sources'
$checksum = (Get-FileHash -Algorithm SHA256 -LiteralPath $communiArchive).Hash
& $python -B "$PSScriptRoot/prepare_sources.py" $communiArchive $checksum $communiName $sourceRoot `
    --manifest "$PSScriptRoot/patches/libcommuni-qt6.12.json"
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the patched LibCommuni build copy.' }
$communiBuildSource = Join-Path $sourceRoot "working/$communiName"
