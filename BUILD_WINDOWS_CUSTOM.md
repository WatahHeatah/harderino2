# Custom hardened Windows build

## Overview

This guide builds Harderino for native Windows x64 with MSVC, Ninja, Release
optimizations, and the dynamic Release CRT (`/MD`). The hardened scripts build
pinned native dependencies from source where applicable, apply compiler and
linker mitigations, and produce a portable package with separate private PDBs. Full MSVC link-time
optimization (LTO) is enabled by default for this custom Release build.

Run the scripts below to select the hardened build. The
[standard Windows guide](BUILDING_ON_WINDOWS.md) and the
[vcpkg guide](BUILDING_ON_WINDOWS_WITH_VCPKG.md) describe the ordinary
Chatterino workflows. They remain available with their own dependency
configurations and build directories.

## Quick start

Open PowerShell 7 on Windows x64 with the [prerequisites](#prerequisites)
installed. A short checkout path helps with Qt and Conan build paths. These
commands build the external HarfBuzz variant, with mimalloc disabled.

```powershell
git clone --branch master --recurse-submodules https://github.com/WatahHeatah/harderino2.git
Set-Location harderino2
$hardened = '.\tools\windows-hardened'
$variant = @{ HarfBuzzVariant = $true }

& "$hardened\Initialize-Tools.ps1"
& "$hardened\Build-HardenedDependencies.ps1" -Stage Conan
& "$hardened\Build-HardenedDependencies.ps1" -Stage OpenSSL
& "$hardened\Build-HardenedDependencies.ps1" -Stage Qt -HarfBuzzVariant
& "$hardened\Build-Chatterino.ps1" -Stage Configure @variant
& "$hardened\Build-Chatterino.ps1" -Stage Build @variant
```

For an existing checkout, run `git submodule update --init --recursive` before
building. When the official x64 redistributable meets the version requirement
below, package and verify the build with the same variant options.

```powershell
foreach ($stage in 'Deploy', 'Test', 'AstTest', 'Smoke', 'Audit', 'Promote') {
    & "$hardened\Build-Chatterino.ps1" -Stage $stage @variant
}
```

Use `-Stage All` on `Build-Chatterino.ps1` to run the application stages in
one invocation. For the observed older redistributable, use the local-only
[candidate workflow](#visual-c-redistributable) if you need runtime evidence.

## Prerequisites

| Component             | What the scripts require or use                                                                                                                                                                                                                                                   |
| --------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Windows and shell     | Windows x64 and PowerShell 7.0 or later. PowerShell 7.3 or later is recommended. Use an interactive desktop for portable startup checks.                                                                                                                                          |
| Git and downloads     | Git for Windows on `PATH`, including its bundled GnuPG and `cygpath`, plus `curl.exe` and network access to obtain missing inputs.                                                                                                                                                |
| Visual Studio         | Visual Studio 2026 Stable 18.13.0 (installation version `18.13.12503.80`) with the C++ workload, MSVC 14.52 x64/x86 tools and C++ CMake tools. The scripts check the actual compiler frontend and backend at `19.52.37032.0` and linker, native and PDB tools at `14.52.37032.0`. |
| Windows SDK           | SDK directory `10.0.28000.0` with servicing version `10.0.28000.2957`. The scripts check the resource, manifest, MIDL and signing tools.                                                                                                                                          |
| CMake and Ninja       | Discovered in the selected Visual Studio installation. The recorded versions are CMake `4.3.1-msvc1` and Ninja `1.13.2`.                                                                                                                                                          |
| Python and Conan      | The initialization script installs workspace-local Python 3.12.10 and Conan 2.28.1 in a virtual environment, plus the EventSub test environment and fixtures.                                                                                                                     |
| NASM and Perl         | The OpenSSL build uses NASM 2.16.01 and Strawberry Perl 5.32.1.1 via the Conan tooling, plus NMake from MSVC.                                                                                                                                                                     |
| Microsoft C++ runtime | An official x64 redistributable in Visual Studio's OneCore redistributable tree. Normal deployment requires version `14.52.37032.0` or later.                                                                                                                                     |

[Toolchain discovery](tools/windows-hardened/Toolchain.ps1) initializes the x64
developer environment and locates the Visual Studio tools. The build scripts
restore process environment variables when they finish. A Developer PowerShell
and permanent `PATH` changes are unnecessary. See the
[toolchain record](docs/TOOLCHAIN_MODERNIZATION.md) for servicing details.

## Building Harderino

| Entry point                                                                             | Stages and options                                                                                                                                                                                                                                                                                                                          |
| --------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [Initialize-Tools.ps1](tools/windows-hardened/Initialize-Tools.ps1)                     | Initializes tools and test fixtures. Accepts `-OutputRoot` and `-DependencyRoot`.                                                                                                                                                                                                                                                           |
| [Build-HardenedDependencies.ps1](tools/windows-hardened/Build-HardenedDependencies.ps1) | `Conan`, `OpenSSL`, `OpenSSLTest`, `Qt`, `QtTest`, `ConanTest`, `HarfBuzz`, or `All` (default). `-Jobs` defaults to 6 (1–16). `-HarfBuzzVariant` is valid with `HarfBuzz`, `Qt`, and `QtTest` and required for `HarfBuzz`. `-ResumeOpenSsl` is valid with `OpenSSL` for resuming its existing build. OpenSSL compilation uses serial NMake. |
| [Build-Chatterino.ps1](tools/windows-hardened/Build-Chatterino.ps1)                     | `Configure`, `Build`, `Deploy`, `Test`, `AstTest`, `Smoke`, `Audit`, `Promote`, or `All` (default). `-Jobs` defaults to 4 (1–128). Select `-HarfBuzzVariant`, `-Mimalloc`, or `-RuntimeVerificationCandidate` as needed. `-BuildDirectory` overrides the application build directory.                                                                  |

The dependency `All` stage builds Conan dependencies, OpenSSL and its tests,
and Qt with bundled HarfBuzz. Use the explicit `Qt -HarfBuzzVariant` stage
shown in the quick start for external static HarfBuzz. That stage also prepares
and builds the pinned HarfBuzz package. Use the named individual dependency
stages to rebuild affected components. Rebuild consumers when their headers,
libraries, or build configuration change.

### Reuse and output locations

`-OutputRoot` defaults to `.hardened` in the checkout.
`-DependencyRoot` defaults to the selected output root. Relative overrides
are resolved from the current directory. Set a separate output root and point
the application build at an existing, compatible dependency root to reuse it.
Keep reusable dependencies at their original path because generated CMake files
can contain absolute paths.

```powershell
$variant = @{
    HarfBuzzVariant = $true
    DependencyRoot = (Resolve-Path '.hardened').Path
    OutputRoot = '.hardened-rebuild'
}
& "$hardened\Build-Chatterino.ps1" -Stage Configure @variant
& "$hardened\Build-Chatterino.ps1" -Stage Build @variant
```

For incremental application builds, keep the same options and run `Build`
again. Rerun `Configure` when changing its configuration. An explicit build
directory must be empty or carry the matching toolchain marker. Use a fresh
build directory when changing allocator or dependency variants. Keep the same
options on the package, test, and audit invocations.

| Path under the selected root             | Contents                                                                                                                                                                    |
| ---------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Output root `build/<variant>/`           | Application CMake and Ninja files, objects, and `bin/chatterino.exe`.                                                                                                       |
| Output root `dist/<variant>/`            | Packaged `chatterino.exe`, DLLs and plugins.                                                                                                                                |
| Output root `symbols/<variant>/`         | Matching private PDBs.                                                                                                                                                      |
| Output root `logs/`                      | Build, test, deployment, dependency and mitigation evidence.                                                                                                                |
| Dependency root `downloads/` and `deps/` | Downloads, tool environments, prepared sources in `deps/msvc37032-src/`, and toolchain-specific dependency builds and installs under `deps/hardened-msvc-14.52.37032-lto/`. |

The external HarfBuzz variant is `master-hardened-lto`. Omitting
`-HarfBuzzVariant` selects `master-hardened-lto-bundled-harfbuzz`.
The scripts append `-mimalloc` when enabled, followed by `-candidate` when
runtime candidate mode is enabled.

### Link-time optimization

The hardened CMake invocations select Release IPO. MSVC compiles eligible C
and C++ with `/GL`, creates static archives with `lib /LTCG`, and uses full
`/LTCG` for final links. OpenSSL's Configure receives separate compiler,
librarian and linker flags and retains its optimized NASM assembly. Each DLL
is optimized within its own link. Microsoft binaries, assembly, resources,
and the prebuilt mimalloc redirector remain outside C/C++ LTO.

QtBase uses two version-pinned, automated `/GL-` exceptions under MSVC Release
IPO: the QtGui PNG handler for malformed-image recovery and one qfont
regression test source for a private-symbol link. The latter affects only the
test executable. Other Qt C/C++ objects retain `/GL`, QtGui still links with
`/LTCG`, and the existing security flags remain in place.

Pass `-NoLto` to **each** dependency, application and optional mimalloc
stage to select the non-LTO build. The previous servicing build names and
cache are used for that mode. Pass the same switch to allocator verification
and comparison scripts when checking a non-LTO package. The modes share
verified source inputs and use separate native build directories and Conan
caches. Rebuild dependencies when switching modes or updating the MSVC
compiler or linker. MSVC `/GL` archives are toolset-specific.

```powershell
& "$hardened\Build-HardenedDependencies.ps1" -Stage Conan -NoLto
& "$hardened\Build-HardenedDependencies.ps1" -Stage OpenSSL -NoLto
& "$hardened\Build-HardenedDependencies.ps1" -Stage Qt -HarfBuzzVariant -NoLto
& "$hardened\Build-Chatterino.ps1" -Stage Configure -HarfBuzzVariant -NoLto
& "$hardened\Build-Chatterino.ps1" -Stage Build -HarfBuzzVariant -NoLto
```

The custom Ninja builds default to one link job at a time. Set `-LinkJobs 2`
on `Build-Chatterino.ps1`, `Build-HardenedDependencies.ps1` or
`Build-Mimalloc.ps1` to permit two concurrent link jobs in a build graph.
Use the same setting on separate configure and build commands. An existing
CMake build tree updates its pool in place when needed. The pool does not
change compiler flags, dependency cache identities, or installed binaries.
For example:

```powershell
& "$hardened\Build-Chatterino.ps1" -Stage Build -HarfBuzzVariant -Jobs 6 -LinkJobs 1
```

`-Jobs` still sets the overall build parallelism, including compile jobs.
`-LinkJobs` only caps Ninja's link and archive jobs and leaves MSVC's
internal LTCG threading alone. A single LTCG linker approached 10 GB of
working set on the verification machine. Increase the link limit only if
there is enough memory for multiple links plus active compilers.

The hardened scripts also queue separate native build invocations within the
same Windows session. This covers independent application variants and
dependency builds. OpenSSL still uses serial NMake for build and install.
Direct Ninja, NMake, or CMake commands bypass the shared lock, so run those
sequentially alongside the hardened scripts.

The audit records compiler options,
recognizes actual MSVC LTO objects and archive members, and checks final
linker and librarian commands along with the existing PE and runtime checks.
See the [LTO implementation and verification record](docs/LTO_IMPLEMENTATION.md)
for component coverage, evidence and limitations.

## Dependency management

| Component          | Hardened build pin or configuration                                                                                                                                                                                                                                                   |
| ------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Qt                 | [6.12.1 LTS](tools/windows-hardened/HardenedQt.psd1) QtBase, QtSVG, and Qt Image Formats. Qt Network builds against the selected OpenSSL headers and loads OpenSSL at runtime.                                                                                                        |
| HarfBuzz           | [15.2.0](tools/windows-hardened/HardenedHarfBuzz.psd1) with `-HarfBuzzVariant`. Qt's system HarfBuzz feature selects the privately built static `/MD` library. The script checks the selected library and headers. The bundled Qt variant uses 15.1.0.                                |
| OpenSSL            | [3.5.10 LTS](tools/windows-hardened/HardenedOpenSSL.psd1), original source, shared `VC-WIN64A` Release build with optimized NASM x64 assembly, hardware dispatch and zlib support. The provider configuration includes FIPS provider support and carries no claim of FIPS validation. |
| Conan libraries    | [Locked recipes](tools/windows-hardened/hardened-conan.lock) select Boost 1.92.0 headers, Hunspell 1.7.6 and standalone zlib 1.4. The application enables spellchecking. Standalone zlib and Qt's bundled zlib are separate builds.                                                   |
| Git submodules     | The checkout's Git links pin Lua 5.4.9, sol2 3.5.0, fmt 12.2.1, date 3.0.6, Magic Enum 0.10.0, GoogleTest 1.18.0, Google Benchmark 1.10.0 and other bundled code.                                                                                                                     |
| Optional allocator | [mimalloc 3.7.2](tools/windows-hardened/HardenedMimalloc.psd1), built only when requested.                                                                                                                                                                                            |

The scripts check pinned archive hashes and source revisions where configured.
OpenSSL additionally checks the release signature against a pinned signer.
Archive preparation preserves pristine sources and applies verified patches to
separate working copies. The patch manifest records the source version, patch
hash and expected input and output file hashes. An existing matching working
copy can be reused. A mismatch fails the preparation step.

The QtBase libpng patch applies the upstream signed-stride fix required by SDL.
The LibCommuni patch updates the Qt enum and flag declarations in a copy of
the pinned submodule. The hardened Conan recipe preparation carries the
Hunspell MSVC patch. The old Qt 6.8.3 bundled zlib patch is inactive. Keep
dependency upgrades reproducible by updating the relevant pin or lockfile and
patch manifest together. Remove obsolete patches when the new source already
contains the fix. Leave canonical source trees untouched.

See the [patch policy](tools/windows-hardened/patches/README.md),
[Qt dependency review](docs/QT_DEPENDENCY_REVIEW.md),
[dependency modernization record](docs/DEPENDENCY_MODERNIZATION.md), and
[submodule inventory](docs/SUBMODULE_MODERNIZATION.md) for details.

## Security hardening

| Protection                   | Build configuration                                                                                                                                                          |
| ---------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| SDL and stack protection     | `/sdl` enables additional SDL diagnostics and checks. `/GS` adds stack cookies to eligible functions.                                                                        |
| Control Flow Guard           | `/guard:cf` and `/GUARD:CF` add indirect call instrumentation and function metadata where applicable.                                                                        |
| EH continuation protection   | `/guard:ehcont` and `/GUARD:EHCONT` produce metadata for supported exception continuation checks.                                                                            |
| CET                          | `/CETCOMPAT` marks applicable images compatible with hardware shadow stacks. Active enforcement depends on Windows and hardware policy.                                      |
| Address layout and execution | `/DYNAMICBASE`, `/HIGHENTROPYVA`, and `/NXCOMPAT` enable ASLR, high-entropy ASLR, and DEP for applicable images. `/LARGEADDRESSAWARE` preserves the wider x64 address space. |
| Segment Heap                 | The embedded executable manifest requests `SegmentHeap` through `heapType` in the Microsoft 2020 WindowsSettings namespace.                                                  |

OpenSSL's optimized build excludes CFG and EH continuation compiler and linker
switches. It retains SDL, stack protection and the other applicable image
mitigations. Spectre compiler mitigation switches remain disabled across the
hardened build. Microsoft redistributable DLLs retain their vendor protections.

The audit distinguishes compiler switches, actual COFF instrumentation and
metadata, PE image markings, and live process policies. An image marking alone
does not establish runtime enforcement. TLS negotiation is described in
[TLS modernization](docs/TLS_MODERNIZATION.md).

## Optional mimalloc integration

After building the other dependencies, run the following from the repository
root. Use the same dependency and output roots on the two commands when you
override them.

```powershell
& "$hardened\Build-Mimalloc.ps1" -Stage All
& "$hardened\Build-Chatterino.ps1" -Stage All -HarfBuzzVariant -Mimalloc
```

The [allocator build script](tools/windows-hardened/Build-Mimalloc.ps1) also
supports `Prepare`, `Configure`, `Build`, and `Test`, with `-Jobs`
defaulting to 4 (1–128). It builds one shared x64 Release allocator from
unmodified mimalloc v3.7.2 source using `MI_SECURE=FULL` (`MI_SECURE=5`),
`MI_SECURE_ENV=ON`, `MI_OVERRIDE=ON`, `MI_OVERRIDE_CXX=ON`, and
`MI_WIN_REDIRECT=ON`. The secure environment option is built in. The
allocator itself receives the applicable hardened flags.

The executable imports `mimalloc-secure.dll` early, and the package includes
both it and `mimalloc-redirect.dll`. Before creating the Qt application, the
startup check requires mimalloc version 30702 and successful dynamic CRT
redirection (`mi_is_redirected()`). Failure displays a diagnostic and exits.
The deployment audit verifies import order and the redirector hash.

The official v3.7.2 redirector is a hash-pinned, unsigned prebuilt DLL without
public source. It has ASLR and DEP. The accepted component exception covers
its missing CFG, EH continuation, and CET metadata. The original DLL is
packaged unchanged and process mitigation settings remain enabled as configured.

Dynamic CRT redirection covers eligible CRT allocations, including in compatible
DLLs. Direct Win32 heap allocation, COM, virtual memory, private pools, and
other API-specific allocators can bypass it. Segment Heap remains enabled for
applicable Windows heap allocations. FULL mode adds guard pages and checks.
Earlier paired runs observed substantial additional idle private memory.
See the [allocator guide](docs/MIMALLOC.md) for provenance, workload caveats,
and the scope of the earlier allocation probes.

To build without mimalloc, omit `-Mimalloc` and use that variant's separate
build directory. The CMake option `CHATTERINO_HARDENED_MIMALLOC` defaults to
`OFF`.

## Build verification

Run the application stages with the same roots and variant options used to
build and deploy it.

| Stage                                           | Checks                                                                                                                                                                                                                               |
| ----------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `Test`                                          | Chatterino CTest, including committed TLS cases. Starts local httpbox and PubSub fixtures. Keep loopback ports 9050–9052 available.                                                                                                  |
| `AstTest`                                       | EventSub Python tests using the initialized environment and libclang.                                                                                                                                                                |
| `Smoke`                                         | Starts an isolated portable copy with a Windows-only `PATH`, checks loaded libraries, exercises local secure WebSocket traffic, and queries process CFG and shadow stack policy on supported systems. Run on an interactive desktop. |
| `Audit`                                         | Checks PE headers and load config, standalone DLL imports, the embedded Segment Heap manifest, actual compiler and linker commands, and built COFF objects and libraries.                                                            |
| Dependency `OpenSSLTest`, `QtTest`, `ConanTest` | Run the upstream OpenSSL suite, selected Qt tests, or zlib and Hunspell fixtures, respectively. Pass `-HarfBuzzVariant` to `QtTest` for that Qt build.                                                                               |

For optional dependency tests, run the corresponding stages after building
those dependencies.

```powershell
& "$hardened\Build-HardenedDependencies.ps1" -Stage OpenSSLTest
& "$hardened\Build-HardenedDependencies.ps1" -Stage QtTest -HarfBuzzVariant
& "$hardened\Build-HardenedDependencies.ps1" -Stage ConanTest
```

[Verify-Chatterino.ps1](tools/windows-hardened/Verify-Chatterino.ps1),
[Audit-HardenedBuild.ps1](tools/windows-hardened/Audit-HardenedBuild.ps1), and
[Audit-HardenedImages.ps1](tools/windows-hardened/Audit-HardenedImages.ps1) run
through the application stages. Open the logs under the relevant output root
to inspect the results. Use `Audit` before cleaning the native object and
dependency build directories if you need the full COFF and compiler-command
evidence.

For an already packaged mimalloc variant, run the ownership and fail-closed
probes below. Use matching root overrides where each script supports them and
pass `-RuntimeVerificationCandidate` to both for a candidate package.

```powershell
& "$hardened\Probe-Mimalloc.ps1"
& "$hardened\Probe-MimallocFailure.ps1"
```

## Deployment and debugging

Run `Deploy`, `Smoke`, and `Promote` in that order with the same build
options. `All` runs the complete sequence, including the normal tests and
audits. Deploy assembles a fresh directory with the executable, pinned
OpenSSL and optional allocator, Qt libraries and plugins, official app-local
Microsoft runtime, and distribution license notices. Keep `qt.conf` next to
the executable for local plugin lookup. The `modes` file contains the
single line `portable` and enables portable mode on normal launch.

The scripts record permitted paths, sizes and SHA-256 hashes outside the
package. Smoke and the allocator GUI helpers run from disposable copies with
separate portable data roots. Fixtures and logs stay outside the package.
Pass `-KeepVerificationRun` to keep a run directory for debugging. For a
standalone diagnostic, use
[Test-PortableStartup.ps1](tools/windows-hardened/Test-PortableStartup.ps1)
with the staged or final package, its CSV manifest, and a separate
`-RunParent`. Never use the staging package or clean distribution as a
diagnostic launch directory.

Promote requires a successful smoke check for the staged manifest. It
revalidates files and directories, then copies only the approved file set.
Unexpected files, changed hashes, reparse points and empty runtime
directories fail validation. If the deployment or symbol directory already
exists, select a new `-PackageName`, using it consistently for the package
stages. Clean package creation leaves existing portable data alone. Upgrade
an existing user installation separately, with its data preserved.

Launch the default-output external HarfBuzz package from the repository root
after deployment.

```powershell
& '.\.hardened\dist\master-hardened-lto\chatterino.exe'
```

The build retains private symbols with full linker debugging information and
Release link optimization. Keep the matching `symbols/<variant>/` directory
out of the portable package. Point the debugger at that directory for the
exact executable and DLL build you are debugging.

### Visual C++ redistributable

Use the latest officially available stable [Microsoft x64 Visual C++
Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist).
Package the official x64 OneCore CRT from the Visual Studio redistributable
directory. Do not substitute runtime DLLs from the compiler directory. The
deployment script verifies Microsoft signatures and compares SHA-256 hashes
against the redistributable originals. Keep `redistributable.csv` and
`runtime-redistributable.csv` as a record of DLL versions, sources, signatures,
hashes and the runtime modules actually loaded. Run the normal smoke and DLL
dependency checks before accepting a deployment.

Harderino accepts the signed `14.52.37029.0` runtime with MSVC
`19.52.37032` and linker `14.52.37032` after those checks pass. Record the
servicing difference. Microsoft calls for a redistributable at least as new
as the build tools, and official support for this pairing remains unconfirmed.

The script still enforces its version gate by default. Use
`-RuntimeVerificationCandidate` consistently across the application stages
when packaging and verifying this pairing with the existing scripts.

```powershell
& "$hardened\Build-Chatterino.ps1" -Stage All -HarfBuzzVariant -RuntimeVerificationCandidate
```

The switch adds `-candidate` to the output names and retains the provenance
and runtime checks. After reviewing the recorded results, an accepted local
deployment and its matching private symbols can be renamed together. Keep
the verification logs with their original staging names.

## Cleaning and rebuilding

Use a fresh `-BuildDirectory` or `-OutputRoot` when isolating a build from
previous application objects. Keep `-DependencyRoot` pointed at compatible
verified dependency prefixes when only application inputs have changed. A
compiler or SDK refresh, dependency pin or patch change, or incompatible
CRT or hardening change can require rebuilding affected dependencies and their
consumers. Use separate native caches for different toolchains.

There is no dedicated cleanup script. After preserving verification evidence,
remove only identified generated application or dependency build directories,
archives that can still be reacquired, and caches that can be reconstructed.
Keep Git checkouts, submodules, local source changes, pins, locks, patch
manifests, verified dependency installations you want to reuse, and any evidence
needed to establish the provenance and mitigation coverage of those binaries.
Preserve final portable packages, matching PDBs and user data. Avoid blanket
cleanup commands that could remove settings or shared caches.

## Known limitations

- For the integrated LTO and allocator verification status, see the
  [LTO implementation record](docs/LTO_IMPLEMENTATION.md).
- Microsoft support for the 37032 toolchain and 37029 redistributable pairing remains unconfirmed.
- The official mimalloc redirector carries the component-specific metadata
  exceptions above, and allocator coverage is limited to eligible allocation
  paths. Prior probe coverage does not establish comprehensive process coverage.
- Full vcpkg GUI verification with the latest modernization inputs is still
  outstanding. See the [submodule verification record](docs/SUBMODULE_MODERNIZATION.md).
