#Requires -Version 7.0
[CmdletBinding()]
param(
    [ValidateSet('Prepare','Configure','Build','Test','All')]
    [string] $Stage = 'All',
    [ValidateRange(1,128)] [int] $Jobs = 4,
    [ValidateRange(1,128)] [int] $LinkJobs = 1,
    [switch] $NoLto,
    [string] $OutputRoot,
    [string] $DependencyRoot
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot/Paths.ps1"
. "$PSScriptRoot/Toolchain.ps1"
. "$PSScriptRoot/LinkScheduling.ps1"
$linkPoolArgs = @(Get-HardenedLinkPoolArguments $LinkJobs)
$pin = Import-PowerShellDataFile "$PSScriptRoot/HardenedMimalloc.psd1"
$name = "mimalloc-v$($pin.Version)"
$archive = Join-Path $downloads "hardened/$name.tar"
$clone = Join-Path $hard "source-git/$name"
$sources = $hardenedSources
$work = Join-Path $sources "working/$name"
$build = Join-Path $hard "b/$name"
$install = Join-Path $hard $name
$logs = Join-Path $output "logs/$nativeToolchain/$name"
New-Item -ItemType Directory -Force $logs | Out-Null

function Assert-Pin($tree) {
    if ((& git -C $tree remote get-url origin) -ne $pin.Repository -or
        (& git -C $tree rev-parse 'refs/tags/v3.7.2^{}') -ne $pin.Commit -or
        (& git -C $tree rev-parse HEAD) -ne $pin.Commit -or
        (& git -C $tree rev-parse 'HEAD^{tree}') -ne $pin.Tree -or
        (& git -C $tree hash-object bin/mimalloc-redirect.dll) -ne $pin.RedirectBlob -or
        (& git -C $tree status --porcelain)) {
        throw 'The official mimalloc Git source does not match its pinned pristine revision.'
    }
    if ((Get-FileHash -LiteralPath "$tree/bin/mimalloc-redirect.dll" -Algorithm SHA256).Hash -ne $pin.RedirectSha256) {
        throw 'The bundled official redirector hash differs from its pin.'
    }
}

if ($Stage -in 'Prepare','All') {
    if (-not (Test-Path -LiteralPath $archive)) {
        if (-not (Test-Path -LiteralPath "$clone/.git")) {
            New-Item -ItemType Directory -Force (Split-Path $clone) | Out-Null
            & git clone --no-checkout $pin.Repository $clone
            if ($LASTEXITCODE -ne 0) { throw 'Official mimalloc source clone failed.' }
        }
        & git -C $clone checkout --detach $pin.Commit
        if ($LASTEXITCODE -ne 0) { throw 'Pinned mimalloc commit is unavailable.' }
        Assert-Pin $clone
        New-Item -ItemType Directory -Force (Split-Path $archive) | Out-Null
        & git -C $clone archive --format=tar "--prefix=$name/" -o $archive $pin.Commit
        if ($LASTEXITCODE -ne 0) { throw 'Pinned mimalloc source archive failed.' }
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $pin.ArchiveSha256) {
        throw 'Pinned mimalloc source archive hash differs from the verified archive.'
    }
    if (-not (Test-Path -LiteralPath $python)) { throw 'Run Initialize-Tools.ps1 first.' }
    & $python -B "$PSScriptRoot/prepare_sources.py" $archive $pin.ArchiveSha256 $name $sources
    if ($LASTEXITCODE -ne 0) { throw 'Pristine and working mimalloc source verification failed.' }
}

if ($Stage -in 'Configure','Build','Test','All') {
    if (-not (Test-Path -LiteralPath "$work/CMakeLists.txt")) { throw 'Run the Prepare stage first.' }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $pin.ArchiveSha256) {
        throw 'The pinned mimalloc source archive changed.'
    }
    & $python -B "$PSScriptRoot/prepare_sources.py" $archive $pin.ArchiveSha256 $name $sources
    if ($LASTEXITCODE -ne 0) { throw 'The pristine or working mimalloc source changed.' }
    if ((Get-FileHash -LiteralPath "$work/bin/mimalloc-redirect.dll" -Algorithm SHA256).Hash -ne $pin.RedirectSha256) {
        throw 'Working source redirector hash differs from the official pin.'
    }
    $saved = Get-ProcessEnvironment
    $nativeBuildLock = Enter-HardenedNativeBuild
    try {
        Enter-MsvcEnvironment
        . "$PSScriptRoot/HardenedFlags.ps1"
        if ($Stage -in 'Configure','All') {
            $args = @('-S',$work,'-B',$build,'-G','Ninja','-DCMAKE_BUILD_TYPE=Release',
                '-DCMAKE_TRY_COMPILE_CONFIGURATION=Release',
                '-DCMAKE_C_COMPILER=cl.exe','-DCMAKE_CXX_COMPILER=cl.exe',
                "-DCMAKE_MAKE_PROGRAM=$ninja", "-DCMAKE_INSTALL_PREFIX=$install",
                '-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL',
                '-DCMAKE_C_FLAGS_RELEASE=/O2 /Ob2 /DNDEBUG',
                '-DCMAKE_CXX_FLAGS_RELEASE=/O2 /Ob2 /DNDEBUG',
                '-DMI_SECURE=FULL','-DMI_SECURE_ENV=ON','-DMI_OVERRIDE=ON',
                '-DMI_OVERRIDE_CXX=ON','-DMI_WIN_REDIRECT=ON',
                '-DMI_BUILD_SHARED=ON','-DMI_BUILD_STATIC=OFF','-DMI_BUILD_OBJECT=OFF',
                '-DMI_BUILD_TESTS=ON','-DMI_INSTALL_TOPLEVEL=ON',
                "-DCMAKE_C_FLAGS=$hardCompilerFlags", "-DCMAKE_CXX_FLAGS=$hardCompilerFlags",
                "-DCMAKE_EXE_LINKER_FLAGS=$hardLinkerFlags /LARGEADDRESSAWARE",
                "-DCMAKE_SHARED_LINKER_FLAGS=$hardLinkerFlags /LARGEADDRESSAWARE",
                "-DCMAKE_MODULE_LINKER_FLAGS=$hardLinkerFlags /LARGEADDRESSAWARE",
                '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON',
                "-DCMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE=$ipoRelease") + $linkPoolArgs
            & $cmake @args 2>&1 | Tee-Object -FilePath "$logs/configure.log"
            if ($LASTEXITCODE -ne 0) { throw 'mimalloc configure failed.' }
        }
        if ($Stage -in 'Build','All') {
            Update-HardenedLinkPool $build $cmake $LinkJobs
            # The upstream pprof utility is not a CTest target and calls deprecated fopen,
            # which /sdl correctly rejects. Build the shared library and all CTest targets.
            $targets = @('mimalloc','mimalloc-test-api','mimalloc-test-api-fill',
                'mimalloc-test-stress-heaps','mimalloc-test-stress-subprocs','mimalloc-test-stress',
                'mimalloc-test-profile','mimalloc-test-fork','mimalloc-test-stress-dynamic',
                'mimalloc-test-qsbr')
            & $cmake --build $build --parallel $Jobs --verbose --target @targets 2>&1 |
                Tee-Object -FilePath "$logs/build.log"
            if ($LASTEXITCODE -ne 0) { throw 'mimalloc build failed.' }
            & $cmake --install $build 2>&1 | Tee-Object -FilePath "$logs/install.log"
            if ($LASTEXITCODE -ne 0) { throw 'mimalloc install failed.' }
            Copy-Item -LiteralPath "$build/mimalloc-secure.dll.pdb" -Destination "$install/bin" -Force
        }
        if ($Stage -in 'Test','All') {
            $cache = Get-Content -LiteralPath "$build/CMakeCache.txt" -Raw
            foreach ($option in 'MI_SECURE:STRING=FULL','MI_SECURE_ENV:STRING=ON','MI_OVERRIDE:BOOL=ON',
                     'MI_OVERRIDE_CXX:BOOL=ON','MI_WIN_REDIRECT:BOOL=ON') {
                if (-not $cache.Contains($option)) { throw "mimalloc configuration is missing $option" }
            }
            if ($cache -notmatch '(?m)^CMAKE_MSVC_RUNTIME_LIBRARY:[^=]+=MultiThreadedDLL\r?$') {
                throw 'mimalloc must use the shared Release CRT.'
            }
            $commands = Get-Content -LiteralPath "$build/compile_commands.json" -Raw
            if (-not ($commands -match 'MI_SECURE=5' -and $commands -match 'MI_SECURE_ENV=1' -and
                      $commands -match '/GS' -and $commands -match '/sdl' -and
                      $commands -match '/guard:cf' -and $commands -match '/guard:ehcont' -and
                      $commands -match '-MD' -and $commands -notmatch '/Qspectre')) {
                throw 'Effective mimalloc compile commands do not match the secure Release policy.'
            }
            if ((Get-FileHash -LiteralPath "$install/bin/mimalloc-redirect.dll" -Algorithm SHA256).Hash -ne $pin.RedirectSha256) {
                throw 'Installed redirector hash differs from the official pin.'
            }
            $env:Path = "$install/bin;$env:Path"
            & $ctest --test-dir $build --output-on-failure --no-tests=error 2>&1 | Tee-Object -FilePath "$logs/ctest.log"
            if ($LASTEXITCODE -ne 0) { throw 'mimalloc upstream tests failed.' }
        }
    } finally {
        $nativeBuildLock.ReleaseMutex()
        $nativeBuildLock.Dispose()
        Restore-ProcessEnvironment $saved
    }
}
