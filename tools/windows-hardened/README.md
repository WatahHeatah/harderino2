# Windows x64 hardened build

This opt-in build uses the Chatterino source and recursive submodules in the
current checkout. Its initial upstream base is
`076b20810abbcf906a4b340cbb176ae1f9f1e805`. The ordinary upstream CMake and
Conan entry points are unchanged.

The unified build uses the [upstream TLS modernization](../../docs/TLS_MODERNIZATION.md)
for hybrid key exchange, hardware-aware cipher ordering, and TLS 1.2 fallback.
The [standard Windows build](../../BUILDING_ON_WINDOWS.md) uses Qt 6.12.1.
The [vcpkg build](../../BUILDING_ON_WINDOWS_WITH_VCPKG.md) uses Qt 6.12.0.
Both use OpenSSL 3.5.10 in their updated configurations.

See the [custom Windows guide](../../BUILD_WINDOWS_CUSTOM.md) for the
complete workflow. The hardened Release scripts now default to LTO. Use
`-NoLto` consistently for dependency and application stages to select the
servicing-era non-LTO cache and package names.

## Prerequisites and build

Use 64-bit Windows, PowerShell 7.3 or newer, Git for Windows with its bundled
GnuPG, and the Visual Studio 2026 C++ workload. Install stable MSVC 14.52
x64/x86, Windows SDK 10.0.28000.0, and C++ CMake tools. The scripts discover Visual Studio
and its CMake and Ninja. They restore process environment variables on exit.
Use a short checkout and output path for long dependency build paths.

Run from the root of a fresh clone:

```powershell
git submodule update --init --recursive
.\tools\windows-hardened\Initialize-Tools.ps1
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage All -Jobs 6
.\tools\windows-hardened\Build-Chatterino.ps1 -Stage All -Jobs 6
```

For the separate opt-in secure mimalloc variant, follow
[the allocator build guide](../../docs/MIMALLOC.md). The default command above
continues to use the Segment Heap build without mimalloc.

The dependency stage downloads and verifies inputs, prepares the source trees,
and builds the dependencies. It also runs the OpenSSL upstream test suite.
Use `-Stage Conan`, `OpenSSL`, `OpenSSLTest`, or `Qt` to run the steps
individually. The optional `QtTest` and `ConanTest` stages exercise the
configured Qt test targets and the upstream zlib and Hunspell fixtures.
OpenSSL compiles serially with NMake to avoid shared PDB contention.

To build the optional Qt 6.12.1 variant with static HarfBuzz 15.2.0 instead
of Qt's bundled 15.1.0 from a fresh clone, run:

```powershell
git submodule update --init --recursive
.\tools\windows-hardened\Initialize-Tools.ps1
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage Conan -Jobs 6
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage OpenSSL -Jobs 6
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage OpenSSLTest -Jobs 6
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage Qt -HarfBuzzVariant -Jobs 6
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage QtTest -HarfBuzzVariant -Jobs 6
.\tools\windows-hardened\Build-Chatterino.ps1 -Stage All -HarfBuzzVariant -Jobs 6
```

The opt-in build verifies the official HarfBuzz archive, copies its source to
separate pristine and working trees, and uses Qt's `system-harfbuzz` feature.
On Windows, the release archive's `CLAUDE.md` symlink is materialized as a
verified copy of `AGENTS.md`. This does not change compiled source. The
ordinary hardened and upstream build paths do not acquire external HarfBuzz.
The variant deploys under `.hardened/dist/master-hardened-lto/`
with private symbols under the corresponding `.hardened/symbols/` directory.

Use the latest officially available stable Microsoft x64 redistributable. The default script gate requires a runtime at least as new as the build tools. For the documented 37032 toolchain and 37029 runtime pairing, use the [verification workflow](../../BUILD_WINDOWS_CUSTOM.md#visual-c-redistributable). The script verifies provenance, signatures and hashes. Harderino accepts the pairing for local use after the normal runtime and dependency checks pass.

The application stage configures Release, compiles, deploys, runs CTest and
EventSub pytest, starts a temporary portable copy, and audits the package.
Use `Configure`, `Build`, `Deploy`, `Test`, `AstTest`, `Smoke`, `Audit`, and `Promote`
for individual steps. Run Deploy, Smoke and Promote in order to deliver a
package from existing build outputs. See the [clean portable deployment
workflow](../../BUILD_WINDOWS_CUSTOM.md#deployment-and-debugging) for the
manifest, disposable verification and output naming options. The local fixture suite binds loopback ports 9050–9052.
The portable run requires an interactive Windows desktop. Run the test and smoke
stages separately from other processes using those ports.

Output defaults to `.hardened/`. The application is at
`.hardened/dist/master-hardened-lto-bundled-harfbuzz/chatterino.exe`, its private PDBs
are under `.hardened/symbols/master-hardened-lto-bundled-harfbuzz/`, and the build and
audit logs are under `.hardened/logs/`. Keep symbols and logs private. Use
`-OutputRoot` to move generated files. For the application command,
`-DependencyRoot` can point at an existing verified hardened dependency
workspace built with matching pins and configuration. Keep the cache in
its original location because generated CMake files can contain resolved
paths. A normal incremental rebuild runs the application command with the
same dependency root. Native build directories, installed libraries and Conan packages
for this toolchain are staged under `deps/hardened-msvc-14.52.37032-lto` in that root.
Verified source copies use `deps/msvc37032-src` to keep Windows build paths short.
See the [toolchain modernization record](../../docs/TOOLCHAIN_MODERNIZATION.md).

## Dependency pins

| Component                  | Version and configuration                                                                                                                                                                                          |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Compiler                   | MSVC 14.52 LTS, x64 Release, dynamic CRT. Compiler 19.52.37032, linker and PDB tools 14.52.37032, SDK 10.0.28000.2957, CMake 4.3.1-msvc1 and Ninja 1.13.2.                                                         |
| Qt                         | 6.12.1 LTS qtbase, qtsvg and qtimageformats, built from verified source. Qt's OpenSSL backend uses the hardened 3.5.10 headers and loads the packaged shared runtime.                                              |
| Optional external HarfBuzz | 15.2.0, official source SHA-256 pinned in `HardenedHarfBuzz.psd1`, static `/MD` Release build with no optional bindings, tools, or extra libraries.                                                                |
| OpenSSL                    | 3.5.10 LTS, original source, VC-WIN64A shared Release with zlib, default optimized assembly and hardware dispatch. OpenSSL source builds also enable the FIPS provider. This build makes no FIPS validation claim. |
| Conan                      | 2.28.1. Boost 1.92.0 headers, zlib 1.4 and Hunspell 1.7.6 static libraries from locked recipes in the hardened cache. The hardened application enables spellchecking.                                              |
| Plugin runtime             | Lua 5.4.9 and sol2 v3.5.0 from the pinned submodules. See the [Lua modernization record](../../docs/LUA_MODERNIZATION.md).                                                                                         |
| OpenSSL build tools        | Strawberry Perl 5.32.1.1, NASM 2.16.01, and the 14.52 toolset's NMake.                                                                                                                                             |
| Test tools                 | Python 3.12.10, libclang runtime 21.1.8, pytest 9.0.3, httpbox 0.2.1, PubSub test server 1.0.12.                                                                                                                   |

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

See the [dependency patch policy](patches/README.md) for the active QtBase and
LibCommuni patches, the historical Qt zlib patch, and future source changes.

## Qt 6.12.1 upgrade

The upstream Chatterino source and submodule pins remain at the verified
baseline. This upgrade starts from fork commit
`e9cca5a58514a734185cf9e76a1697f64d3e62a1` and retains its Segment Heap
configuration. The Qt SDK is installed under `deps/hardened/qt-6.12.1/`.
Qt build trees live under `deps/hardened/b/qt-6.12.1/`, separate from
the earlier Qt installation and build trees. The application config
refuses a Qt SDK whose reported version differs from the pin.

When reusing the existing verified OpenSSL and Conan dependencies, run
`Build-HardenedDependencies.ps1 -Stage Qt` to rebuild only the three Qt
modules. The sources come from the
[official Qt 6.12.1 open-source module archives](https://download.qt.io/official_releases/qt/6.12/6.12.1/submodules/).
[HardenedQt.psd1](HardenedQt.psd1) records the three SHA-256 pins. Setup
checks each official checksum sidecar and verifies the archive before
preparing separate pristine and working trees. No detached signatures
were listed for these three module files or available at their release
URLs.

QtBase's bundled zlib compiles from the released 1.4 source with SDL.
The historical Qt 6.8.3 zlib patch is outside the active 6.12.1 manifest.
The unmodified build reached a libpng C4146 failure in the signed-stride
handling added before libpng 1.6.59. The [QtBase patch manifest](patches/qtbase-6.12.1.json)
pins the two-line upstream fix that changes unsigned unary negation to
equivalent unsigned subtraction. It preserves negative-stride support,
including the minimum signed value, and leaves the bounds checks intact.
No new warning suppression is introduced.
[Upstream libpng fix](https://skia.googlesource.com/third_party/libpng/+/cf924707383f619ef3c85a8f95e512bd4d7346a4)

The pinned LibCommuni commit remains
`9dc0de7c91d362abc431f680dd94e81eadf41622`. Qt 6.12 marks `Q_ENUMS` and
`Q_FLAGS` deprecated in MSVC, and SDL treats C4995 as an error.
The [LibCommuni patch manifest](patches/libcommuni-qt6.12.json) migrates
the declarations to `Q_ENUM` and `Q_FLAG` while preserving the enum
and flag types and their values. The hardened build archives the
verified Git tree, applies the patch to a separate build copy, and
directs CMake to that copy. The submodule checkout stays pristine.

### Bundled dependency inventory

Versions below come from the three archives' Qt attribution metadata.
The QtBase configuration selects its bundled zlib, PCRE2, FreeType,
HarfBuzz, PNG, JPEG and SQLite. Bundled inventory and deployed DLLs are
different scopes. For example, the application package does not need
Qt's SQLite driver. Qt 6.12.1 is still supported on Windows x64/MSVC 2022.
[Qt Windows support](https://doc.qt.io/qt-6.12/windows.html)

| Bundled component       | Qt 6.8.3         | Qt 6.12.1 |
| ----------------------- | ---------------- | --------- |
| zlib                    | 1.3.1            | 1.4       |
| PCRE2 and SLJIT         | 10.45            | 10.49     |
| FreeType                | 2.13.3           | 2.15.0    |
| HarfBuzz                | 10.4.0           | 15.1.0    |
| libpng                  | 1.6.47           | 1.6.59    |
| libjpeg-turbo           | 3.1.0            | 3.2.1     |
| libwebp                 | 1.5.0            | 1.6.0     |
| libtiff                 | 4.7.0            | 4.7.2     |
| MD4C                    | 0.5.2            | 0.6.0     |
| TinyCBOR                | 0.6.1            | 7.1       |
| DoubleConversion        | 3.3.0            | 3.4.0     |
| SQLite                  | 3.49.1           | 3.54.1    |
| D3D12 Memory Allocator  | revision f128d39 | 3.1.0     |
| Vulkan Memory Allocator | 3.0.1            | 3.3.0     |
| Emoji Segmenter         | absent           | 0.4.0     |

Pixman, the BLAKE2 reference revision and the DejaVu fonts retain their
reported versions. The new Wayland protocol sources in QtBase are
inactive for this Windows build. The old IAccessible2 1.3.0 IDL attribution is absent in Qt 6.12.1. Qt's GIF, ICO and other built-in/plugin
handlers follow their owning Qt module version. No additional Qt module
was installed.

The Qt 6.9 notes cover Windows emoji/font rendering and graphics
scheduling. Qt 6.10 introduces new Qt Network APIs. Qt 6.11 adds Windows
CMake manifest support, and Qt 6.12 extends its manifest controls, GUI
and TLS APIs. The build continues to use the existing Chatterino CMake
and OpenSSL paths. [Qt 6.9](https://doc.qt.io/qt-6/whatsnew69.html) ·
[Qt 6.10](https://doc.qt.io/qt-6/whatsnew610.html) ·
[Qt 6.11](https://doc.qt.io/qt-6/whatsnew611.html) ·
[Qt 6.12](https://doc.qt.io/qt-6.12/whatsnew612.html)

The patch-release notes list security fixes for QtBase and QtSVG,
including CVE-2026-116337, CVE-2026-95611 and CVE-2026-126606.
libpng 1.6.59 also addresses CVE-2026-46675. These are upstream
release claims and do not establish absence of other vulnerabilities.
[Qt 6.12.1 release notes](https://code.qt.io/cgit/qt/qtreleasenotes.git/about/qt/6.12.1/release-note.md) ·
[libpng release information](https://www.libpng.org/pub/png/libpng.html)

### Verified build and tests

The Qt 6.12.1 Release build and the application compiled and linked with
MSVC v143, Ninja, the dynamic Release CRT, and the pinned OpenSSL 3.5.10.
The OpenSSL and Conan builds were reused. The bundled Qt third-party
attribution inventory changed in 18 versioned entries; 29 entries were
added, chiefly platform metadata unused by this Windows build, and one
attribution entry was removed. The full comparison is generated privately
from the two sets of verified Qt source archives.

On 2026-12-06, the complete Chatterino CTest run passed 780/780 cases,
and EventSub pytest passed 6/6. Selected upstream Qt regression targets
passed 10/10 in QtBase with the offscreen platform plugin, 2/2 with the
native Windows plugin, 5/5 in QtSVG, and 5/5 in Qt Image Formats. These
cover QtCore, QtNetwork/TLS, font metrics, QtWidgets, image read/write,
animation, SVG, codecs, and Windows window class registration. The first
offscreen font-metrics attempt fast-failed; the native Windows plugin run
passed, and the automated test stage selects that platform for this test.
The entire Qt test corpus was not run.

A fresh portable application copy started with a Windows-only `PATH` and
loaded the packaged Qt 6.12.1 modules and OpenSSL 3.5.10 DLLs. A separate
portable run loaded a synthetic custom theme, a two-tab layout, and
1.25 scaling, then exited normally. Local fixtures verified matching
certificate HTTPS under TLS 1.2 and TLS 1.3, rejection of an untrusted
chain and a DNS certificate used for an IP address, and successful secure
WebSocket echo from the application under TLS 1.2 and TLS 1.3. With a
server limited to `X25519MLKEM768`, both the Qt HTTPS path and the
application WebSocket path negotiated the hybrid group. Both fell back to
classical `X25519` against a classical-only server. These tests use local
synthetic certificates and no service credentials; they do not assert
certificate rejection behavior for the application WebSocket path or
connectivity to external services.

The compiler-command audit inspected 2,497 commands and found no missing
required or prohibited switches. The COFF audit covered 5,640 native
objects and archives, including CFG call instrumentation, function ID
metadata, EH continuation metadata where applicable, and stack cookie
references. All 22 packaged Qt images and the application have CFG, CET,
ASLR, high-entropy ASLR, DEP, and large-address flags, with eligible CFG
and EH continuation metadata. The two OpenSSL DLLs retain the documented
CFG/EH continuation exceptions; Microsoft-supplied components retain
their vendor configuration. A running application reported CFG and user
shadow stacks enabled on the test machine; strict shadow-stack mode was
not active. A Windows-only DLL import audit found no missing imports.
The embedded manifest contains exactly one `heapType` element with value
`SegmentHeap` in the Microsoft 2020 WindowsSettings namespace.

### Representative performance

The Qt 6.8.3 and Qt 6.12.1 packages used the same Chatterino source,
Segment Heap setting, compiler configuration, and local fixtures. After
one warm-up, seven alternating paired measurements used fresh portable
application copies. Medians are below; shorter times and smaller memory
values are better. Text and image timing uses a fixed local Qt workload
at 1.25 scaling, including PNG, JPEG, WebP, SVG, TIFF, and GIF frames.

| Metric                      |  Qt 6.8.3 | Qt 6.12.1 | Change |
| --------------------------- | --------: | --------: | -----: |
| Window startup              |    371 ms |    395 ms |  +6.3% |
| Idle working set            | 73.77 MiB | 74.63 MiB |  +1.2% |
| Idle private memory         | 33.48 MiB | 33.55 MiB |  +0.2% |
| Text layout/render workload | 247.16 ms | 251.93 ms |  +1.9% |
| Image decode workload       |  25.69 ms |  27.07 ms |  +5.3% |
| GIF animation workload      |  59.49 ms |  59.20 ms |  -0.5% |
| Packaged deployment         | 66.18 MiB | 71.79 MiB |  +8.5% |

Idle CPU was below 1% of one core in both versions at this sampling
resolution (0.87% versus 0.00% medians); the apparent relative difference
is not meaningful. The largest observed time difference was startup at
about 23 ms. No speculative performance changes were introduced.

## Upstream synchronization

The custom build branch includes upstream Chatterino at
`7450fa51c8de9d555d09f2f500fe82300dd4e7dd`. This update moves the channel
picker to a notebook, extracts a reusable split banner and countdown
formatter, and passes the executing Twitch account through command context.
It also adds a contributor entry. The optional embedding library remains
disabled in the standard desktop build. Dependency pins, submodule pins, and dependency patches are unchanged.

Use `-BuildDirectory` with a separate `-OutputRoot` to rebuild from an
existing application build directory while staging the package, symbols,
and logs in a new location. Use the same `-BuildDirectory`,
`-DependencyRoot`, and `-OutputRoot` for all stages of that build.
