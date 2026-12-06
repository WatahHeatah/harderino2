# Windows x64 hardened build

This opt-in build uses the Chatterino source and recursive submodules in the
current checkout. Its initial upstream base is
`076b20810abbcf906a4b340cbb176ae1f9f1e805`. The ordinary upstream CMake and
Conan entry points are unchanged.

## Prerequisites and build

Use 64-bit Windows, PowerShell 7.3 or newer, Git for Windows with its bundled
GnuPG, and the Visual Studio C++ workload. Install the x64 MSVC v143 14.44
component, Windows SDK, and C++ CMake tools. The scripts discover Visual Studio
and its CMake and Ninja. They restore process environment variables on exit.
Use a short checkout and output path for long dependency build paths.

Run from the root of a fresh clone:

```powershell
git submodule update --init --recursive
.\tools\windows-hardened\Initialize-Tools.ps1
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage All -Jobs 6
.\tools\windows-hardened\Build-Chatterino.ps1 -Stage All -Jobs 6
```

The dependency stage downloads and verifies inputs, prepares the source trees,
and builds the dependencies. It also runs the OpenSSL upstream test suite.
Use `-Stage Conan`, `OpenSSL`, `OpenSSLTest`, or `Qt` to run the steps
individually. The optional `QtTest` and `ConanTest` stages exercise the
configured Qt test targets and the upstream zlib and Hunspell fixtures. Use
`-Jobs 1` for the serial OpenSSL build if memory is limited.

The application stage configures Release, compiles, deploys, runs CTest and
EventSub pytest, starts a temporary portable copy, and audits the package.
Use `Configure`, `Build`, `Deploy`, `Test`, `AstTest`, `Smoke`, and `Audit`
for individual steps. The local fixture suite binds loopback ports 9050–9052.
The portable run requires an interactive Windows desktop. Run the test and smoke
stages separately from other processes using those ports.

Output defaults to `.hardened/`. The application is at
`.hardened/dist/windows-x64-openssl-3.5.10/chatterino.exe`, its private PDBs
are under `.hardened/symbols/windows-x64-openssl-3.5.10/`, and the build and
audit logs are under `.hardened/logs/`. Keep symbols and logs private. Use
`-OutputRoot` to move generated files. For the application command,
`-DependencyRoot` can point at an existing verified hardened dependency
workspace built with matching pins and configuration. Keep the cache in
its original location because generated CMake files can contain resolved
paths. A normal incremental rebuild runs the application command with the
same dependency root.

## Dependency pins

| Component | Version and configuration |
| --- | --- |
| Compiler | MSVC v143 14.44, x64 Release, dynamic CRT. Verified with MSVC 19.44.35230, SDK 10.0.28000.0, CMake 4.3.1 and Ninja 1.13.2. |
| Qt | 6.8.3 qtbase, qtsvg and qtimageformats, built from verified source. Qt's OpenSSL backend loads the shared runtime. |
| OpenSSL | 3.5.10 LTS, original source, VC-WIN64A shared Release with zlib, default optimized assembly and hardware dispatch. OpenSSL source builds also enable the FIPS provider. This build makes no FIPS validation claim. |
| Conan | 2.28.1. Boost 1.86.0 headers, zlib 1.4 and Hunspell 1.7.2 static libraries from locked recipes in a separate cache. Hunspell is available for optional spellcheck. |
| OpenSSL build tools | Strawberry Perl 5.32.1.1, NASM 2.16.01, Jom 1.1.7. |
| Test tools | Python 3.12.10, libclang runtime 21.1.8, pytest 9.0.3, httpbox 0.2.1, PubSub test server 1.0.12. |

The archive checksums, OpenSSL signing fingerprint and Conan recipe revisions
are in the source initialization script, OpenSSL pin file and Conan lock.
The upstream submodule revisions also pin bundled source dependencies.

## Hardening and verification

Chatterino, Qt, and applicable native dependencies use `/GS /sdl /guard:cf
/guard:ehcont`. Executable images use `/GUARD:CF /GUARD:EHCONT /CETCOMPAT
/DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT` where applicable. AMD64 images are
large-address aware. Release optimization and full private PDBs are retained.
Control Flow Guard instruments eligible indirect calls. EH continuation
metadata supports validation of exception continuations. CET compatibility
allows hardware shadow stacks when available. ASLR and DEP protect address
layout and page execution policy.

OpenSSL retains `/GS /sdl` and the applicable CET, ASLR, DEP and large-address
image flags, with intentional CFG and EH continuation exceptions for its
optimized x64 build. Spectre compiler switches remain disabled. Microsoft
redistributable files retain their vendor-supplied mitigation coverage.

The audit records compiler and linker commands, COFF metadata, PE load
configuration, imports and actual loaded dependency hashes. The smoke
test checks runtime CFG and shadow stack policy on supported hardware
using a Windows-only PATH. These checks cover build configuration,
packaging, and runtime mitigations. They do not constitute a general
application security certification.

See [dependency patch policy](patches/README.md) for the Qt zlib patch and
the procedure for future third-party source changes.

## Initial verification

The Windows x64 Release build passed 780 CTests and six EventSub Python
tests. The standalone portable package had no unresolved DLL imports
and loaded its own OpenSSL 3.5.10 DLLs. Windows reported active process CFG
and hardware shadow stacks. Audit coverage included 34 deployed PE images.

An empty tool and Conan cache was verified separately. The Qt patch was
applied and checked against a pristine 6.8.3 archive, then its bundled
zlib target compiled with the hardened flags. The OpenSSL source archive
passed SHA-256 and signature verification. Application verification reused
the existing audited Qt and OpenSSL binaries. It did not require a second
full build of those libraries.
