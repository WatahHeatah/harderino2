# Called by Build-Chatterino.ps1 with the selected revision and toolchain.
$app = Join-Path $build 'bin/chatterino.exe'
. "$PSScriptRoot/PortablePackage.ps1"
$stageParent = Join-Path $output "package-staging/$PackageName"
$stagePointer = Join-Path $logs 'package-stage.txt'
if ($Stage -in 'Smoke','Audit','Promote') {
    $stageId = (Get-Content -LiteralPath $stagePointer -Raw).Trim()
    if ($stageId -notmatch '^[a-f0-9]{32}$') { throw 'Invalid package staging id.' }
    $packageStage = Join-Path $stageParent $stageId
    Assert-PlainDirectory $packageStage
    $deploy = Join-Path $packageStage 'package'
    $symbols = Join-Path $packageStage 'symbols'
    $packageManifestPath = Join-Path $packageStage 'manifest.csv'
    $packageManifest = @(Import-Csv -LiteralPath $packageManifestPath)
    Assert-PortableManifest $deploy $packageManifest
}

if ($Stage -in 'Deploy','All') {
    if (-not (Test-Path -LiteralPath $app -PathType Leaf)) { throw "Missing built application: $app" }
    $redistRoot = Join-Path $env:VCToolsRedistDir 'onecore/x64'
    $crt = @(Get-ChildItem -LiteralPath $redistRoot -Directory -Filter '*.CRT')
    if ($crt.Count -ne 1) { throw "Expected one official x64 CRT directory in $redistRoot." }
    $crtDlls = @(Get-ChildItem -LiteralPath $crt[0].FullName -File -Filter '*.dll')
    $minimum = [version]'14.52.37032.0'
    if (-not $RuntimeVerificationCandidate -and
            ($crtDlls | Where-Object { [version]$_.VersionInfo.FileVersion -lt $minimum })) {
        throw "The installed Microsoft redistributable is older than $minimum. Use -RuntimeVerificationCandidate for a local test package only."
    }
    $packageStage = New-PortableWorkspace $stageParent
    $deploy = (New-Item -ItemType Directory -Path "$packageStage/package").FullName
    $symbols = Join-Path $packageStage 'symbols'
    $packageManifestPath = Join-Path $packageStage 'manifest.csv'
    $runtimePaths = @('chatterino.exe','libssl-3-x64.dll','libcrypto-3-x64.dll')
    if ($Mimalloc) { $runtimePaths += 'mimalloc-secure.dll','mimalloc-redirect.dll' }
    Copy-PortableFiles "$build/bin" $deploy $runtimePaths

    $deployQt = Join-Path $qtBin 'windeployqt.exe'
    Invoke-Checked $deployQt @(
        '--release', '--no-compiler-runtime', '--no-translations', '--no-opengl-sw',
        '--force-openssl', '--dir', $deploy, $app
    ) 'deploy-qt.log'
    if ($Hardened) {
        foreach ($name in 'libssl-3-x64.dll','libcrypto-3-x64.dll') {
            if ((Get-FileHash -LiteralPath "$deploy/$name").Hash -ne
                (Get-FileHash -LiteralPath "$ssl/bin/$name").Hash) {
                throw "Deployed $name differs from the pinned OpenSSL build."
            }
        }
    }
    if ($Mimalloc) {
        foreach ($name in 'mimalloc-secure.dll','mimalloc-redirect.dll') {
            if ((Get-FileHash -LiteralPath "$deploy/$name" -Algorithm SHA256).Hash -ne
                (Get-FileHash -LiteralPath "$mimallocRoot/bin/$name" -Algorithm SHA256).Hash) {
                throw "The deployed $name differs from the pinned secure allocator."
            }
        }
    }
    & "$source/.CI/deploy-crt.ps1" $deploy | Tee-Object -FilePath (Join-Path $logs 'deploy-crt.log')
    if (-not $?) { throw 'The upstream CRT deployment script failed.' }

    $runtime = foreach ($vendorDll in $crtDlls) {
        $packagedDll = Join-Path $deploy $vendorDll.Name
        if (-not (Test-Path -LiteralPath $packagedDll -PathType Leaf)) { continue }
        $sha = (Get-FileHash -LiteralPath $vendorDll.FullName -Algorithm SHA256).Hash
        if ((Get-FileHash -LiteralPath $packagedDll -Algorithm SHA256).Hash -ne $sha) {
            throw "Packaged CRT differs from the official redistributable: $packagedDll"
        }
        $signature = Get-AuthenticodeSignature -LiteralPath $packagedDll
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '\bO=Microsoft Corporation\b') {
            throw "The official CRT signature could not be verified: $packagedDll ($($signature.Status))"
        }
        [pscustomobject]@{
            Name = $vendorDll.Name
            Version = $vendorDll.VersionInfo.FileVersion
            Source = $vendorDll.FullName
            Signature = $signature.Status
            Signer = $signature.SignerCertificate.Subject
            SHA256 = $sha
        }
    }
    if (-not $runtime) { throw 'No Microsoft CRT files were deployed.' }
    $runtime | Export-Csv -NoTypeInformation -LiteralPath "$logs/redistributable.csv"
    if ($RuntimeVerificationCandidate) {
        Write-Warning 'This deployment is for local runtime compatibility testing.'
    }

    $metadataPaths = @(Add-PortableMetadata -Package $deploy -Repo $source -Sources "$hardenedSources/pristine" `
        -QtVersion $qtVersion -OpenSslName $openSslName -ConanGraph "$conanOutput/graph.json" -HarfBuzz:$HarfBuzzVariant -Mimalloc:$Mimalloc)
    $packagePaths = @(Get-PortableBinaryPaths -Mimalloc:$Mimalloc) + @($runtime.Name) + $metadataPaths
    $packageManifest = @(Get-PortableTreeFiles $deploy $packagePaths)
    $packageManifest | Export-Csv -LiteralPath $packageManifestPath -NoTypeInformation
    Assert-PortableManifest $deploy $packageManifest
    if ((Get-FileHash -LiteralPath $app).Hash -ne ($packageManifest | Where-Object Path -eq 'chatterino.exe').SHA256) {
        throw 'The staged executable differs from the build output.'
    }
}

if ($Stage -in 'Deploy','All' -or ($Hardened -and $Stage -eq 'Audit')) {
    $packaged = Get-ChildItem -LiteralPath $deploy -Recurse -File
    $dllNames = $packaged | Where-Object Extension -eq '.dll' | Select-Object -ExpandProperty Name
    $dumpbin = (Get-Command dumpbin.exe).Source
    $importAuditPath = $env:Path
    try {
        if ($Hardened) {
            $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"
            "PATH=$env:Path" | Set-Content -LiteralPath "$logs/import-audit-environment.txt"
        }
        $headers = Invoke-Checked $dumpbin @('/HEADERS', "$deploy/chatterino.exe")
        if (-not ($headers -match '8664 machine \(x64\)')) { throw 'Deployment executable is not x64.' }
        $dependencies = foreach ($file in $packaged | Where-Object Extension -in '.dll','.exe') {
            $imports = Invoke-Checked $dumpbin @('/DEPENDENTS', $file.FullName)
            foreach ($line in $imports) {
                if ($line -match '^\s+([a-zA-Z0-9_.-]+\.dll)\s*$') {
                    $dll = $Matches[1]
                    $location = if ($dll -in $dllNames) { 'Package' }
                    elseif (Test-Path -LiteralPath "$env:SystemRoot/System32/$dll") { 'Windows' }
                    elseif ($dll -match '^(api|ext)-ms-win-') { 'Windows API set' }
                    else { 'Missing' }
                    [pscustomobject]@{ File = $file.Name; Import = $dll; Location = $location }
                }
            }
        }
    } finally {
        $env:Path = $importAuditPath
    }
    $dependencies | Export-Csv -NoTypeInformation -LiteralPath "$logs/runtime-imports.csv"
    $missing = $dependencies | Where-Object Location -eq 'Missing'
    if ($missing) { throw "Unresolved runtime imports: $(($missing.Import | Sort-Object -Unique) -join ', ')" }
    if ($Mimalloc) {
        $first = @($dependencies | Where-Object File -eq 'chatterino.exe' | Select-Object -First 1)
        if ($first.Count -ne 1 -or $first[0].Import -ne 'mimalloc-secure.dll' -or
            -not ($dependencies | Where-Object { $_.File -eq 'mimalloc-secure.dll' -and $_.Import -eq 'mimalloc-redirect.dll' })) {
            throw 'mimalloc must be the first executable import and import the official redirector.'
        }
    }
    Get-FileHash -LiteralPath "$deploy/chatterino.exe" | Format-List | Out-String |
        Set-Content -LiteralPath "$logs/executable-sha256.txt"
}

if ($Hardened -and $Stage -in 'Deploy','Audit','All') {
    . "$PSScriptRoot/Audit-HardenedImages.ps1"
    $symbolPaths = @($coverage | Where-Object Symbol | Select-Object -ExpandProperty Symbol)
    @(Get-PortableTreeFiles $symbols $symbolPaths) | Export-Csv -LiteralPath "$packageStage/symbols.csv" -NoTypeInformation
    Assert-PortableManifest $deploy $packageManifest
    if ($Stage -in 'Deploy','All') {
        Split-Path -Leaf $packageStage | Set-Content -LiteralPath $stagePointer -Encoding ascii
        Write-Host "Staged portable package: $deploy"
    }
}

if ($Stage -in 'Test','All') {
    $env:QT_QPA_PLATFORM = 'minimal'
    $env:QT_PLUGIN_PATH = Join-Path $QtRoot 'plugins'
    $env:QT_QPA_PLATFORM_PLUGIN_PATH = Join-Path $QtRoot 'plugins/platforms'
    $addresses = 'CHATTERINO_TEST_PUBSUB_WSS_ADDR','CHATTERINO_TEST_HTTPBOX_ADDR','CHATTERINO_TEST_PUBSUB_WS_ADDR'
    $ports = 9050,9051,9052
    for ($i = 0; $i -lt $ports.Count; $i++) {
        $name = $addresses[$i]
        $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, "127.0.0.1:$($ports[$i])", 'Process')
    }
    $openPorts = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    if ($openPorts.Port | Where-Object { $_ -in $ports }) {
        throw 'An upstream test fixture port (9050, 9051, or 9052) is already in use.'
    }

    $fixtureProcesses = @()
    try {
        $httpDir = Join-Path $deps 'httpbox'
        $pubSubDir = Join-Path $deps 'pubsub-server'
        $fixtureProcesses += Start-Process -FilePath "$httpDir/httpbox.exe" -WorkingDirectory $httpDir `
            -ArgumentList '--host','127.0.0.1','--port','9051' -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput "$logs/httpbox.log" -RedirectStandardError "$logs/httpbox-error.log"
        $fixtureProcesses += Start-Process -FilePath "$pubSubDir/server.exe" -WorkingDirectory $pubSubDir `
            -ArgumentList '127.0.0.1:9050','127.0.0.1:9052' -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput "$logs/pubsub-server.log" -RedirectStandardError "$logs/pubsub-server-error.log"

        $ready = $false
        for ($attempt = 0; $attempt -lt 40; $attempt++) {
            $openPorts = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
            $ready = -not ($ports | Where-Object { $_ -notin $openPorts.Port })
            if ($ready) { break }
            if ($fixtureProcesses | Where-Object HasExited) { break }
            Start-Sleep -Milliseconds 250
        }
        if (-not $ready) { throw "Test fixture startup failed. See $logs." }

        Invoke-Checked $ctest @(
            '--test-dir', $build, '--parallel', '1', '--output-on-failure', '--no-tests=error',
            '--output-junit', "$logs/ctest.junit.xml"
        ) 'ctest.log'
    } finally {
        foreach ($fixture in $fixtureProcesses) {
            if (-not $fixture.HasExited) {
                $fixture.Kill()
                [void]$fixture.WaitForExit(5000)
            }
            $fixture.Dispose()
        }
    }
}

if ($Stage -in 'AstTest','All') {
    $libclangVersion = '21.1.8'
    $env:LIBCLANG_LIBRARY_FILE = Join-Path $deps "libclang-$libclangVersion/runtimes/win-x64/native/libclang.dll"
    $astPython = Join-Path $deps "ast-master/Scripts/python.exe"
    Push-Location "$source/lib/twitch-eventsub-ws/ast"
    try {
        Invoke-Checked $astPython @(
            '-B', '-m', 'pytest', '-p', 'no:cacheprovider', "--junitxml=$logs/eventsub-pytest.junit.xml"
        ) 'eventsub-pytest.log'
    } finally {
        Pop-Location
    }
}

if ($Stage -in 'Smoke','All') {
    $smokeReceipt = Join-Path $packageStage 'smoke.sha256'
    # A failed repeat must invalidate any previous successful check for this stage.
    if (Test-Path -LiteralPath $smokeReceipt) { Remove-Item -LiteralPath $smokeReceipt }
    $smokeManifestHash = (Get-FileHash -LiteralPath $packageManifestPath).Hash
    $smoke = {
        param($start,$runRoot,$profile,$runDirectory)
        $process = $null
        $socketFixture = $null
        $debugRead = $null
        try {
            if ($Hardened) {
                . "$PSScriptRoot/HardenedRuntime.ps1"
                $probe = New-PortableSocketProbe $profile
                $pubSubDir = Join-Path $runDirectory 'fixture'
                Copy-Item -LiteralPath (Join-Path $deps 'pubsub-server') -Destination $pubSubDir -Recurse
                '[req]' | Set-Content -LiteralPath "$pubSubDir/openssl.cnf" -Encoding ascii
                Invoke-Checked "$ssl/bin/openssl.exe" @(
                    'req','-config',"$pubSubDir/openssl.cnf",'-new','-x509',
                    '-newkey','rsa:2048','-noenc','-days','2','-subj','/CN=localhost',
                    '-addext','subjectAltName=DNS:localhost',
                    '-keyout',"$pubSubDir/server.key",'-out',"$pubSubDir/server.crt"
                ) 'smoke-certificate.log'
                $active = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
                if ($active.Port | Where-Object { $_ -in 9050,9052 }) { throw 'A smoke fixture port is already in use.' }
                $socketFixture = Start-Process -FilePath "$pubSubDir/server.exe" -WorkingDirectory $pubSubDir `
                    -ArgumentList '127.0.0.1:9050','127.0.0.1:9052' -WindowStyle Hidden -PassThru `
                    -RedirectStandardOutput "$logs/smoke-wss-server.log" -RedirectStandardError "$logs/smoke-wss-server-error.log"
                for ($attempt = 0; $attempt -lt 40; $attempt++) {
                    if ($socketFixture.HasExited) { throw 'The portable TLS fixture exited during startup.' }
                    $active = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
                    if (9050 -in $active.Port) { break }
                    Start-Sleep -Milliseconds 250
                }
                if (9050 -notin $active.Port) { throw 'The portable TLS fixture did not start.' }
                $start.Environment['SSL_CERT_FILE'] = Join-Path $pubSubDir 'server.crt'
                $start.Environment['QT_FORCE_STDERR_LOGGING'] = '1'
                $start.Environment['QT_LOGGING_RULES'] = 'chatterino.websocket.debug=true'
                $start.RedirectStandardError = $true
            }
            $process = [Diagnostics.Process]::Start($start)
            if ($Hardened) { $debugRead = $process.StandardError.ReadToEndAsync() }
            $window = [IntPtr]::Zero
            for ($attempt = 0; $attempt -lt 60; $attempt++) {
                if ($process.HasExited) { throw "Chatterino exited during startup (code $($process.ExitCode))." }
                $process.Refresh()
                $window = $process.MainWindowHandle
                if ($window -ne [IntPtr]::Zero) { break }
                Start-Sleep -Milliseconds 250
            }
            if ($window -eq [IntPtr]::Zero) { throw "Chatterino did not create a visible main window. Run directory: $runRoot" }
            Start-Sleep -Seconds 5
            $process.Refresh()
            if ($process.HasExited -or -not (Test-Path -LiteralPath "$profile/Settings")) {
                throw "Chatterino failed the portable startup check. Run directory: $runRoot"
            }

            $modules = @($process.Modules | Select-Object -ExpandProperty FileName)
            $external = $modules | Where-Object { $_ -notlike "$runRoot\*" -and $_ -notlike "$env:SystemRoot\*" }
            if ($external) { throw "Loaded DLLs outside the package or Windows: $($external -join ', ')" }
            if (-not ($modules -match '[\\/]qwindows\.dll$')) { throw 'The Windows Qt platform plugin did not load.' }
            if (-not ($modules -match '[\\/]libssl-3[^\\/]*\.dll$')) { throw 'The packaged OpenSSL library did not load.' }

            if ($Hardened) {
                $loadedOpenSsl = @($process.Modules | Where-Object ModuleName -in 'libssl-3-x64.dll','libcrypto-3-x64.dll')
                if ($loadedOpenSsl.Count -ne 2) { throw 'Expected both packaged OpenSSL modules in Chatterino.' }
                foreach ($module in $loadedOpenSsl) {
                    if ((Get-FileHash -LiteralPath $module.FileName).Hash -ne
                        (Get-FileHash -LiteralPath "$ssl/bin/$($module.ModuleName)").Hash) {
                        throw "Chatterino loaded an unexpected $($module.ModuleName)."
                    }
                }
                $loadedOpenSsl | Select-Object ModuleName,FileName,FileVersionInfo |
                    ConvertTo-Json -Depth 3 | Set-Content -LiteralPath "$logs/runtime-openssl.json"
                $expectedRuntime = Import-Csv -LiteralPath "$logs/redistributable.csv"
                $loadedRuntime = foreach ($module in $process.Modules | Where-Object ModuleName -in $expectedRuntime.Name) {
                    $expected = $expectedRuntime | Where-Object Name -eq $module.ModuleName
                    $hash = (Get-FileHash -LiteralPath $module.FileName -Algorithm SHA256).Hash
                    if ($module.FileName -ne (Join-Path $runRoot $module.ModuleName) -or $hash -ne $expected.SHA256) {
                        throw "Unexpected runtime module loaded: $($module.FileName)"
                    }
                    [pscustomobject]@{ Name = $module.ModuleName; LoadedPath = $module.FileName
                        Version = $module.FileVersionInfo.FileVersion; SHA256 = $hash }
                }
                if (-not $loadedRuntime) { throw 'Chatterino did not load its app-local CRT.' }
                $loadedRuntime | Export-Csv -NoTypeInformation -LiteralPath "$logs/runtime-redistributable.csv"
                if ($Mimalloc) {
                    $loadedAllocator = @($process.Modules | Where-Object ModuleName -in 'mimalloc-secure.dll','mimalloc-redirect.dll')
                    if ($loadedAllocator.Count -ne 2) { throw 'Expected one allocator and one redirector in Chatterino.' }
                    foreach ($module in $loadedAllocator) {
                        if (-not $module.FileName.StartsWith("$runRoot\",[StringComparison]::OrdinalIgnoreCase) -or
                            (Get-FileHash -LiteralPath $module.FileName -Algorithm SHA256).Hash -ne
                            (Get-FileHash -LiteralPath "$mimallocRoot/bin/$($module.ModuleName)" -Algorithm SHA256).Hash) {
                            throw "Chatterino loaded an unexpected $($module.ModuleName)."
                        }
                    }
                    $loadedAllocator | Select-Object ModuleName,FileName,FileVersionInfo |
                        ConvertTo-Json -Depth 3 | Set-Content -LiteralPath "$logs/runtime-mimalloc.json"
                }
                $mitigations = Get-ChatterinoMitigation $process
                $mitigations | ConvertTo-Json | Set-Content -LiteralPath "$logs/process-mitigations.json"
                if (-not $mitigations.CfgEnabled) { throw 'Windows reports that process CFG is disabled.' }
                if ($mitigations.UserCetAvailable -and -not $mitigations.ShadowStackEnabled) {
                    throw 'Windows supports user CET but did not activate the shadow stack.'
                }
                for ($attempt = 0; $attempt -lt 40 -and -not (Test-Path -LiteralPath $probe); $attempt++) {
                    if ($process.HasExited) { throw 'Chatterino exited during the portable TLS check.' }
                    Start-Sleep -Milliseconds 250
                }
                if (-not (Test-Path -LiteralPath $probe) -or
                        (Get-Content -LiteralPath $probe -Raw) -ne 'chatterino-local-tls-echo') {
                    throw "Chatterino did not echo the TLS WebSocket payload. Run directory: $runRoot"
                }
                'PASS: loopback TLS WebSocket echo from the deployed application.' |
                    Set-Content -LiteralPath "$logs/smoke-wss.log"
            }

            @(
                'PASS: main window stayed open for five seconds.'
                "Window: $($process.MainWindowTitle)"
                "Portable settings: $profile/Settings"
                "Process PATH: $($start.Environment['PATH'])"
                'Loaded modules:'
                $modules | Sort-Object -Unique
            ) | Tee-Object -FilePath "$logs/smoke.log"
            $graceful = $process.CloseMainWindow() -and $process.WaitForExit(10000)
            if (-not $graceful -or $process.ExitCode -ne 0) {
                throw 'Portable GUI did not close cleanly.'
            }
            if ($Mimalloc) {
                'PASS: clean GUI shutdown with exit code 0.' |
                    Set-Content -LiteralPath "$logs/allocator-shutdown.log"
            }
        } finally {
            try {
                Stop-PortableProcess $process
                if ($debugRead -and $debugRead.Wait(5000)) {
                    $debugRead.Result | Set-Content -LiteralPath "$logs/smoke-application.log"
                }
            } finally { Stop-PortableProcess $socketFixture }
        }
        'PASS: portable GUI shut down with exit code 0.' |
            Set-Content -LiteralPath "$logs/shutdown.log"
    }
    Invoke-PortableVerification $deploy $packageManifest "$output/smoke/$PackageName" $smoke -KeepRun:$KeepVerificationRun
    if ((Get-FileHash -LiteralPath $packageManifestPath).Hash -ne $smokeManifestHash) {
        throw 'The package manifest changed during the smoke check.'
    }
    $smokeManifestHash | Set-Content -LiteralPath $smokeReceipt -Encoding ascii
}

if ($Hardened -and $Stage -in 'Audit','All') {
    . "$PSScriptRoot/Audit-HardenedBuild.ps1"
}

if ($Stage -in 'Promote','All') {
    if ((Get-Content -LiteralPath "$packageStage/smoke.sha256" -Raw).Trim() -ne
            (Get-FileHash -LiteralPath $packageManifestPath).Hash) {
        throw 'Run Smoke successfully on this staged manifest before promotion.'
    }
    if ((Get-FileHash -LiteralPath $app).Hash -ne ($packageManifest | Where-Object Path -eq 'chatterino.exe').SHA256) {
        throw 'The build output changed after packaging. Stage a new package.'
    }
    if ((Test-Path -LiteralPath $deploymentDestination) -or (Test-Path -LiteralPath $symbolDestination)) {
        throw 'Package or symbol destination already exists. Select a new -PackageName.'
    }
    $symbolManifest = @(Import-Csv -LiteralPath "$packageStage/symbols.csv")
    Assert-PortableManifest $symbols $symbolManifest
    Publish-PortableFiles $symbols $symbolDestination $symbolManifest
    Publish-PortableFiles $deploy $deploymentDestination $packageManifest
    Copy-Item -LiteralPath $packageManifestPath -Destination "$logs/package-manifest.csv"
    Write-Host "Published locally: $deploymentDestination"
}
