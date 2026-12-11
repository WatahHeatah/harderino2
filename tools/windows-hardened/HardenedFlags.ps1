# Dot-source after loading the workspace paths and the MSVC environment.
$openSslPin = Import-PowerShellDataFile "$PSScriptRoot/HardenedOpenSSL.psd1"
$openSslName = "openssl-$($openSslPin.Version)"
$hardLogs = Join-Path $dependencyRoot "logs/$nativeToolchain/openssl-$($openSslPin.Version)"
New-Item -ItemType Directory -Force $hard,$hardLogs | Out-Null

$hardCompilerFlags = '/GS /sdl /guard:cf /guard:ehcont /Z7'
$hardImageFlags = '/CETCOMPAT /DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT /DEBUG:FULL /OPT:REF /OPT:ICF /INCREMENTAL:NO'
$hardLinkerFlags = "/GUARD:CF /GUARD:EHCONT $hardImageFlags"

# Prevent externally injected options from bypassing the build configuration.
$injectedOptionNames = 'CL','_CL_','LINK','_LINK_','CC','CXX','CFLAGS','CXXFLAGS','LDFLAGS','CPPFLAGS','ASFLAGS','ASMFLAGS','ARFLAGS','LIBFLAGS'
foreach ($name in $injectedOptionNames) {
    [Environment]::SetEnvironmentVariable($name, $null, 'Process')
}

# Windows-MSVC.cmake supplies /GL, full /LTCG and lib.exe /LTCG.
$ipoRelease = if ($ltoEnabled) { 'ON' } else { 'OFF' }
$hardCmakeFlags = @(
    "-DCMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE=$ipoRelease"
    "-DCMAKE_C_FLAGS=$hardCompilerFlags", "-DCMAKE_CXX_FLAGS=$hardCompilerFlags"
    "-DCMAKE_EXE_LINKER_FLAGS=$hardLinkerFlags", "-DCMAKE_SHARED_LINKER_FLAGS=$hardLinkerFlags"
    "-DCMAKE_MODULE_LINKER_FLAGS=$hardLinkerFlags", '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON'
)
