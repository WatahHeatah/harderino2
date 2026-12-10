# Sourced by Build-HardenedDependencies.ps1 in the MSVC x64 environment.
$conan = Join-Path $deps 'conan-2.28.1/Scripts/conan.exe'
$env:CONAN_HOME = Join-Path $hard 'conan-cache'
$sslPrefix = Join-Path $hard $openSslName
$sslSource = Join-Path $sources $openSslName
$sslBuild = Join-Path $work $openSslName

if ($Stage -in 'Conan','All' -or ($Stage -eq 'OpenSSL' -and
        (-not (Test-Path "$conanOutput/ZLIB-release-x86_64-data.cmake") -or
         -not (Test-Path "$conanOutput/graph.json")))) {
    New-Item -ItemType Directory -Force $conanOutput | Out-Null
    $msvc = (Get-Item (Get-Command cl.exe).Source).VersionInfo
    $profile = Join-Path $conanOutput 'msvc-14.52.profile'
    $compileOptions = ConvertTo-Json -InputObject ($hardCompilerFlags -split ' ') -Compress
    $linkOptions = ConvertTo-Json -InputObject ($hardLinkerFlags -split ' ') -Compress
    @(
        '[settings]'
        'os=Windows'
        'arch=x86_64'
        'build_type=Release'
        'compiler=msvc'
        "compiler.version=$($msvc.FileMajorPart)$([math]::Floor($msvc.FileMinorPart / 10))"
        'compiler.cppstd=14'
        'compiler.runtime=dynamic'
        'compiler.runtime_type=Release'
        '[conf]'
        "tools.microsoft.msbuild:vs_version=$($env:VisualStudioVersion.Split('.')[0])"
        "tools.microsoft:winsdk_version=$($env:WindowsSDKVersion.TrimEnd('\'))"
        "tools.microsoft:msvc_update=$($msvc.FileMinorPart % 10)"
        'tools.cmake.cmaketoolchain:generator=Ninja'
        "tools.build:jobs=$Jobs"
        "tools.build:cflags=$compileOptions"
        "tools.build:cxxflags=$compileOptions"
        "tools.build:exelinkflags=$linkOptions"
        "tools.build:sharedlinkflags=$linkOptions"
    ) | Set-Content $profile
    foreach ($recipe in 'boost','hunspell') {
        Invoke-DependencyCommand $conan @('export',"$source/tools/conan/$recipe") "conan-export-$recipe.log"
    }
    # Only reuse zlib if the exact Stage 1 hardened binary is still in this cache.
    $zlibBuild = @('--build=zlib/*')
    if (Test-Path "$hard/conan/graph.json") {
        $previous = Get-Content -LiteralPath "$hard/conan/graph.json" -Raw | ConvertFrom-Json
        $zlib = $previous.graph.nodes.PSObject.Properties.Value | Where-Object { $_.ref -like 'zlib/1.4#*' }
        if ($zlib -and $zlib.package_id -and $zlib.prev) {
            $zlibRef = "$($zlib.ref.Split('%')[0]):$($zlib.package_id)#$($zlib.prev)"
            $zlibPath = & $conan cache path $zlibRef 2>$null
            if ($LASTEXITCODE -eq 0 -and (Test-Path "$zlibPath/lib/zlib.lib")) {
                Invoke-DependencyCommand $conan @('cache','check-integrity',$zlibRef) 'conan-zlib-integrity.log'
                $zlibBuild = @()
            }
        }
    }
    $conanArgs = @(
        'install','--requires=boost/1.92.0','--requires=hunspell/1.7.6','--requires=zlib/1.4',
        '--tool-requires=strawberryperl/5.32.1.1','--tool-requires=nasm/2.16.01',
        '-o','boost/*:header_only=True','-o','hunspell/*:shared=False','-o','zlib/*:shared=False',
        '-pr:h',$profile,'-pr:b',$profile,'-g','CMakeDeps',
        '--build=hunspell/*','--build=missing',
        '--lockfile',"$PSScriptRoot/hardened-conan.lock",'--lockfile-out',"$conanOutput/conan.lock",
        '--output-folder',$conanOutput,'--format=json','--out-file',"$conanOutput/graph.json"
    ) + $zlibBuild
    Invoke-DependencyCommand $conan $conanArgs 'conan-source-build.log'

    if (-not $zlibBuild) {
        $resolved = Get-Content -LiteralPath "$conanOutput/graph.json" -Raw | ConvertFrom-Json
        $selected = $resolved.graph.nodes.PSObject.Properties.Value | Where-Object { $_.name -eq 'zlib' }
        if ($selected.package_id -ne $zlib.package_id -or $selected.prev -ne $zlib.prev) {
            throw 'Conan did not select the verified Stage 1 zlib binary.'
        }
    }

    # Conan's generated build files preserve the actual compile flags for later auditing.
    $zlibPackage = (Get-Content "$conanOutput/ZLIB-release-x86_64-data.cmake" |
        Select-String 'set\(zlib_PACKAGE_FOLDER_RELEASE "([^"]+)"\)' | Select-Object -First 1).Matches[0].Groups[1].Value
    if (-not (Test-Path "$zlibPackage/lib/zlib.lib")) { throw 'No hardened static zlib package was produced.' }
}

if ($Stage -in 'OpenSSL','OpenSSLTest','All') {
    # Resolve the exact binary packages selected by the locked graph.
    $graph = Get-Content -LiteralPath "$conanOutput/graph.json" -Raw | ConvertFrom-Json
    function Resolve-ConanTool($package, $executable) {
        $packages = @($graph.graph.nodes.PSObject.Properties.Value | Where-Object {
            $_.ref -like "$package/*" -and $_.package_id -and $_.prev
        } | ForEach-Object {
            $ref = $_.ref.Split('%')[0]
            "${ref}:$($_.package_id)#$($_.prev)"
        } | Sort-Object -Unique)
        if ($packages.Count -ne 1) { throw "Expected a single locked $package tool binary." }
        $folder = & $conan cache path $packages[0]
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path "$folder/bin/$executable")) {
            throw "Cannot locate $executable in the pinned Conan package."
        }
        Get-Item "$folder/bin/$executable"
    }
    $perl = Resolve-ConanTool 'strawberryperl' 'perl.exe'
    $nasm = Resolve-ConanTool 'nasm' 'nasm.exe'
    $env:Path = "$($perl.DirectoryName);$($nasm.DirectoryName);$env:Path"
    $env:LANG = 'C'
    $env:LC_ALL = 'C'
    $env:LC_CTYPE = 'C'
    $nmake = (Get-Command nmake.exe).Source

    if ($Stage -in 'OpenSSL','All') {
        $zlibPackage = (Get-Content "$conanOutput/ZLIB-release-x86_64-data.cmake" |
            Select-String 'set\(zlib_PACKAGE_FOLDER_RELEASE "([^"]+)"\)' | Select-Object -First 1).Matches[0].Groups[1].Value
        New-Item -ItemType Directory -Force $sslBuild | Out-Null
        Push-Location $sslBuild
        try {
            # Use direct Configure inputs. CL and LINK override variables were cleared.
            $env:CFLAGS = '/MD /O2 /Ob2 /FS /GS /sdl'
            $env:LDFLAGS = "$hardImageFlags /LARGEADDRESSAWARE"
            $configure = @(
                "$sslSource/Configure",'VC-WIN64A','shared','--release','enable-fips','zlib',
                "--prefix=$sslPrefix","--openssldir=$sslPrefix/ssl",
                "--with-zlib-include=$zlibPackage/include","--with-zlib-lib=$zlibPackage/lib/zlib.lib"
            )
            if ($ResumeOpenSsl) {
                $makefile = Get-Content -LiteralPath "$sslBuild/makefile" -Raw
                if (-not $makefile.Contains("CFLAGS=$env:CFLAGS") -or
                    -not $makefile.Contains("LDFLAGS=$env:LDFLAGS") -or
                    -not $makefile.Contains($openSslName)) {
                    throw 'The existing OpenSSL makefile does not match the pinned version and hardening flags.'
                }
            } else {
                Invoke-DependencyCommand $perl.FullName $configure 'openssl-configure.log'
            }
            [Environment]::SetEnvironmentVariable('CFLAGS',$null,'Process')
            [Environment]::SetEnvironmentVariable('LDFLAGS',$null,'Process')
            Invoke-DependencyCommand $perl.FullName @('configdata.pm','--dump') 'openssl-configdata.log'
            # The upstream makefile shares compiler PDBs between targets.
            # Parallel Jom can produce C1041 even with /FS on this toolset.
            Invoke-DependencyCommand $nmake @('build_sw') 'openssl-build.log'
            Invoke-DependencyCommand $nmake @('install_sw') 'openssl-install.log'
        } finally {
            Pop-Location
        }
    }
    if ($Stage -in 'OpenSSLTest','All') {
        Push-Location $sslBuild
        try {
            Invoke-DependencyCommand $nmake @('test','VERBOSE_FAILURE=yes',"HARNESS_JOBS=$Jobs") 'openssl-test.log'
        } finally {
            Pop-Location
        }
    }
}
