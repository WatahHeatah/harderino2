# The Ninja pool is local to one build graph. Coordinate the hardened entry
# points in this Windows session so separate graphs and NMake cannot overlap.
function Enter-HardenedNativeBuild {
    $lock = [Threading.Mutex]::new($false, 'Local\Harderino.HardenedNativeBuild')
    try {
        if (-not $lock.WaitOne(0)) {
            Write-Host 'Waiting for another hardened native build to finish.'
            [void]$lock.WaitOne()
        }
    } catch [Threading.AbandonedMutexException] {
        # WaitOne grants ownership when the previous owner exited.
        Write-Warning 'The previous hardened build exited while holding the build lock.'
    } catch {
        $lock.Dispose()
        throw
    }
    return $lock
}

function Get-HardenedLinkPoolArguments([int] $LinkJobs) {
    "-DCMAKE_JOB_POOLS:STRING=harderino_link=$LinkJobs"
    '-DCMAKE_JOB_POOL_LINK:STRING=harderino_link'
}

function Update-HardenedLinkPool([string] $BuildDirectory, [string] $Cmake, [int] $LinkJobs) {
    $cache = Get-Content -LiteralPath "$BuildDirectory/CMakeCache.txt"
    if ($cache -contains "CMAKE_JOB_POOLS:STRING=harderino_link=$LinkJobs" -and
        $cache -contains 'CMAKE_JOB_POOL_LINK:STRING=harderino_link') { return }
    $homeEntry = $cache | Where-Object { $_.StartsWith('CMAKE_HOME_DIRECTORY:INTERNAL=') }
    if (-not $homeEntry) { throw "No CMake source directory recorded for $BuildDirectory" }
    $cmakeSource = $homeEntry.Substring('CMAKE_HOME_DIRECTORY:INTERNAL='.Length)
    $arguments = @(Get-HardenedLinkPoolArguments $LinkJobs)
    & $Cmake -S $cmakeSource -B $BuildDirectory @arguments
    if ($LASTEXITCODE -ne 0) { throw "Failed to update the linker pool for $BuildDirectory" }
}
