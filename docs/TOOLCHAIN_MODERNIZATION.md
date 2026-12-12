# Hardened Windows toolchain modernization

Stage 1 is a Windows x64 Release toolchain migration from fork master
`ea7073c0b469ce169ba7120c76e259a2e02dc265`. Dependency versions and Git
submodule pins are held constant so the two builds can be compared.

## Inventory and tool selection

| Tool                          | Unified baseline                                              | Stage 1                                                       |
| ----------------------------- | ------------------------------------------------------------- | ------------------------------------------------------------- |
| MSVC compiler                 | 19.44.35230, v143 / 14.44.35207                               | 19.52.37029, 14.52 LTS / 14.52.37025                          |
| MSVC linker                   | 14.44.35230                                                   | 14.52.37029                                                   |
| Windows SDK                   | 10.0.28000.0                                                  | 10.0.28000.0                                                  |
| Visual Studio CMake and Ninja | 4.3.1-msvc1 and 1.13.2                                        | Same                                                          |
| Conan and Python              | 2.28.1 and 3.12.10                                            | Same                                                          |
| OpenSSL build tools           | NASM 2.16.01, Strawberry Perl 5.32.1.1, Jom 1.1.7 or NMake    | Same NASM and Perl, serial NMake from MSVC 14.52              |
| Visual Studio bundled vcpkg   | 2026-09-26, revision 51bf87ca6e9bf3e622d84ff323bd202ab1ca0c0b | Available for ordinary builds. The hardened build uses Conan. |

Microsoft documents 14.52 as LTS and available through the Visual Studio
2026 Stable and 18.11 LTSC channels. In Visual Studio Installer, choose the
MSVC 14.52 x64/x86 component explicitly, the Windows 11 SDK 10.0.28000.0,
and C++ CMake tools. The build selects 14.52 explicitly via `vcvars64.bat`,
validates the compiler and linker, and supports serviced 14.52 updates.
The host already had stable 18.12.1 (18.12.12412.261) with both toolsets
installed alongside each other. Stage 1 used that installed servicing
level by agreement. The newer Stable channel update was deferred.
[MSVC 14.52 LTS](https://learn.microsoft.com/en-us/cpp/overview/what-s-new-for-msvc) ·
[Visual Studio 2026 release history](https://learn.microsoft.com/en-us/visualstudio/releases/2026/release-history)

The retained SDK and auxiliary tools are compatible with 14.52. Their
versions are held constant to isolate the compiler change. The tool
bootstrap and hardened lock retain reproducible acquisition for the
prebuilt test fixtures, Python, libclang, NASM, and Perl.

Parallel Jom hit MSVC C1041 on the shared OpenSSL compiler PDB even with
`/FS`. The build resumed successfully with NMake. Hardened rebuilds use
serial NMake for OpenSSL with the same optimization, debug and mitigation
settings. Qt, Conan and application builds still use parallel Ninja.

## Dependency inventory and rebuild

- Recompile QtBase, Qt SVG, and Qt Image Formats 6.12.1 and their bundled
  native code. Retain the scoped QtBase libpng stride patch.
- Recompile OpenSSL 3.5.10 from the signed original archive with its
  existing optimized x64 assembly and dynamic Release CRT. Retain the
  existing OpenSSL CFG and EH continuation exceptions.
- Recompile Hunspell 1.7.2 and zlib 1.4 from the locked Conan recipes.
  Boost 1.86.0 is the header-only package. Conan resolves MSVC 195 with
  update 2.
- Recompile Chatterino and native in-tree targets. All Git links remain
  at the base commit's exact revisions. The LibCommuni patch applies to
  the work copy of the pinned `9dc0de7c91d362abc431f680dd94e81eadf41622`
  submodule. The Qt 6.8.3 zlib patch is inactive.
- Microsoft CRT and DirectX redistributables, system DLLs, and test
  utilities are prebuilt vendor inputs. Their versions and mitigation
  properties are separate from the rebuilt native outputs.

The [hardened build guide](../tools/windows-hardened/README.md) has the
reproduction commands. Native builds, dependency working copies,
installs, and the Conan cache use `deps/hardened-msvc-14.52`. The stage
reuses hash-verified archives and tool installations. It generates a
separate application build, deployment, symbols, and verification logs
under the `master-hardened-msvc` name. Use a fresh dependency root and
application build directory when changing the serviced compiler build.

## Verification

The executable was built from `02696f6b6080288feaa71d304d47de22c184e3c0`,
with SHA-256 `B48B38FC35918B2D24B57DA05F9A2660278521ED7B3B1336DFBFA47BAC274AF3`.
The CMake compiler records, OpenSSL compiler banners, and deployed
native image headers confirmed MSVC 19.52 and the 14.52 linker. The
results report is a separate documentation commit.

| Check                | Result                                                                                                                                                         |
| -------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Chatterino CTest     | 793 passed, including all 12 TLS preference cases, with zero CTest skips                                                                                       |
| EventSub Python      | 6 passed with Python 3.12.10 and libclang 21.1.8                                                                                                               |
| Qt regressions       | 22 CTest targets passed: 10 QtBase, 2 native Windows, 5 Qt SVG, 5 Image Formats                                                                                |
| OpenSSL upstream     | PASS. The harness reported 349 recipe files and 4,698 TAP tests. There were 26 recipe-level skips for platform, locale, optional features, or external suites. |
| Conan native checks  | Rebuilt zlib and Hunspell fixtures passed                                                                                                                      |
| Ordinary Conan/CMake | Resolved and configured separately with the Qt SDK, then compiled `chatterino-lib-version`                                                                     |
| Packaged networking  | Loopback HTTPS passed on TLS 1.2 and 1.3 with Qt reporting OpenSSL 3.5.10 at compile time and runtime. Portable secure WebSocket echo passed.                  |
| Portable runtime     | Started under a Windows-only PATH and shut down with exit code 0. Every packaged DLL import resolved.                                                          |
| Segment Heap         | Exactly one embedded `heapType` set to `SegmentHeap` in the Microsoft 2020 WindowsSettings namespace                                                           |

The audits covered 2,501 built compiler commands and 5,644 COFF objects
and archives. The OpenSSL audit identified 114 native NASM x64 invocations.
The locally built executable and Qt images retain CFG, EH continuation,
CET, ASLR, high-entropy ASLR, and DEP. The application has 12,434 CFG
function IDs and 57 EH continuation targets. Process CFG and hardware
shadow stacks were active in compatibility mode on this host. OpenSSL's
existing CFG and EH continuation exceptions are unchanged. The Windows
package includes nine Microsoft-supplied runtime or DirectX DLLs,
including VC runtime 14.52.37029. Those binaries were audited separately
as vendor inputs. All 25 locally built deployment images differ by
SHA-256 from their counterparts in the 14.44 package. No new hardening
exceptions were needed.

## Performance comparison

Five alternating paired samples followed a warm-up on the same Windows
x64 machine. Both builds used the same application source, dependency
versions, empty portable profiles, and Windows-only PATH. Memory was
sampled 500 ms after the first window. OpenSSL throughput used a common
processor affinity, 16 KiB buffers, and two seconds per algorithm.

| Median            |      MSVC 14.44 |      MSVC 14.52 |  Change |
| ----------------- | --------------: | --------------: | ------: |
| First window      |       497.16 ms |       433.70 ms | -12.76% |
| Working set       |       76.61 MiB |       76.76 MiB |  +0.20% |
| Private memory    |       40.33 MiB |       40.48 MiB |  +0.37% |
| AES-128-GCM       | 26,640.70 MiB/s | 26,910.99 MiB/s |  +1.01% |
| ChaCha20-Poly1305 |  6,331.41 MiB/s |  6,322.89 MiB/s |  -0.13% |
| SHA-256           |  2,522.06 MiB/s |  2,530.52 MiB/s |  +0.34% |

The new build showed a shorter time to first window in this sample.
Memory and cryptographic throughput differed little. These measurements
describe a single host and workload.

## Outputs and retained evidence

The application deployment is `dist/master-hardened-msvc`. Matching
private symbols are under `symbols/master-hardened-msvc`. Logs retain the
full recursive submodule inventory, dependency package revisions, and
binary-by-binary mitigation results. In this workspace, the staging logs
are under `build/msvc-stage/logs/master-hardened-msvc` and the dependency
logs are under `logs/msvc-14.52`. The new dependency caches, source
archives, and verified working copies remain available for subsequent work.

## Final MSVC 14.52 servicing refresh

Stage 6 starts from Stage 5 commit
b7060218a53433d42aef1ced2d48ba94f061bf09 on build/msvc-servicing.
The Stage 1 record above describes the earlier 37029 build.

| Component                | Serviced baseline                                                                                                                                                                                   |
| ------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Visual Studio            | 2026 Community Stable 18.13.0, build 18.13.12503.80                                                                                                                                                 |
| MSVC x64                 | MSVC 14.52 LTS. Driver and C/C++ frontend and optimizer binaries 19.52.37032.0. The directory remains 14.52.37025.                                                                                  |
| Native tools             | linker, librarian, NMake, MASM, dumpbin and PDB tools 14.52.37032.0                                                                                                                                 |
| Windows SDK              | directory 10.0.28000.0, serviced binaries 10.0.28000.2957. Confirmed from rc, mt, MIDL and SignTool.                                                                                                |
| STL and VC runtime       | MSVC STL revision macro 202609L. The 14.52.37029 CRT headers and x64 library payload hashes are identical across the two VS catalogs. The installed official redistributable is also 14.52.37029.0. |
| Build utilities          | CMake 4.3.1-msvc1, Ninja 1.13.2, MSBuild 18.13.1.56102, Conan 2.28.1, Python 3.12.10, Strawberry Perl 5.32.1.1, NASM 2.16.01. Bundled vcpkg 2026-09-26 at 51bf87ca6e9bf3e622d84ff323bd202ab1ca0c0b. |
| Application dependencies | Qt 6.12.1 LTS with external static HarfBuzz 15.2.0, OpenSSL 3.5.10 LTS, Boost 1.92.0 headers, Hunspell 1.7.6, zlib 1.4, Lua 5.4.9 and sol2 3.5.0. Other pins and patches are exactly Stage 5.       |

The hardened scripts validate executable versions and isolate native build
outputs and the Conan cache under deps/hardened-msvc-14.52.37032.
Dependency sources use deps/msvc37032-src to stay within Windows path
limits. The existing Qt archives and verified source trees, locked Conan
recipes, build tools, patches and test fixtures are reusable. The
application uses a separate build directory marked with the toolchain
identity. The ordinary upstream entry points remain independent.

### Official runtime support

The Visual Studio installer catalogs list the serviced compiler and
the 14.52.37029 redistributable. Microsoft’s compatibility guidance
specifies a redistributable at least as recent as the build tools.
The version-specific signed 14.52.37029 x64 installer matched SHA-256
9C02C9ED120F671B900E6B9471D890E3B2414117A7E53F4AE2E855466FA2B7C9.
The official latest download resolved to signed 14.52.37025 at the
time of inspection. The 14.52.37032 version-specific URL did not
return an installer. Microsoft did not document an exception for
this servicing pair in the sources checked.

The local runtime candidate uses the signed x64 OneCore CRT from
VCToolsRedistDir. The compiler's private runtime copies are separate.
Regular deployment checks the verified compiler's version against the
redistributable and fails if its CRT is older. Use the candidate switch for verification under the [current Harderino policy](../BUILD_WINDOWS_CUSTOM.md#visual-c-redistributable). That policy accepts this pairing for local use after verification passes. Microsoft support for the pairing remains unconfirmed.

[Microsoft C++ binary compatibility](https://learn.microsoft.com/en-us/cpp/porting/binary-compat-2015-2017)
· [Microsoft redistributable downloads](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)
· [Visual Studio 2026 redistribution list](https://learn.microsoft.com/en-us/visualstudio/releases/2026/redistribution)

The six app-local DLLs below come from the x64 OneCore
Microsoft.VC145.CRT directory under the Visual Studio redistributable
root. Windows validated every Authenticode signature. Each subject
identifies Microsoft Corporation. Source and packaged hashes match.

| DLL                      | File version  | SHA-256                                                          |
| ------------------------ | ------------- | ---------------------------------------------------------------- |
| msvcp140_1.dll           | 14.52.37029.0 | 60367C9755D36CDC1ED5A79614F8B25AF8172C78463C25085B5C2F6156499481 |
| msvcp140_2.dll           | 14.52.37029.0 | 654C7C94CB6440B1E86E54CD1D1375A5CFF1F482A0DDCA992B975B859C096087 |
| msvcp140_atomic_wait.dll | 14.52.37029.0 | D2F5F12A0D5BCF5E9C2CD93DF34EEFB9689190A9AD90F2F12C1C915D0DD8BEBF |
| msvcp140.dll             | 14.52.37029.0 | A9318F94DBC12527EC3A9E834BAB885AC1224D4613308506E4925156E9756CF1 |
| vcruntime140_1.dll       | 14.52.37029.0 | 1767462B9B67E36B95B13B37DB96ABB4EAC288BC0653054C7A840EFFDC283775 |
| vcruntime140.dll         | 14.52.37029.0 | 82D5DC084DF1518D65731A79A9B85BC57AAED5C7BA32DEEDC52684C03E74E107 |

A clean Windows VM or Windows Sandbox was unavailable. The smoke and
HTTPS tests use temporary portable profiles and a Windows-only PATH.
The support check correctly rejected a normal deployment on this
host. The executable and private symbols remain under
dist/master-hardened-msvc-servicing-candidate and
symbols/master-hardened-msvc-servicing-candidate.

### Binary size

The candidate and Stage 5 each contain 76,020,352 bytes of EXE and DLL
images. Every corresponding image has the same file size, including
Chatterino at 14,960,640 bytes and Qt6Gui at 9,387,520 bytes. The
Chatterino and main Qt exception directory sizes stayed equal.
The Chatterino .rdata section grew 128 bytes and Qt6Gui, Qt6Network
and Qt6Widgets each grew 16 bytes in .rdata without changing aligned
file sizes. All 25 locally rebuilt images changed hash. The nine Microsoft-supplied images matched Stage 5 byte for byte. These comparisons show no measurable size improvement
from the compiler’s reduced RTTI and exception-record padding in
this build. The per-image comparison includes section and exception
directory sizes.

### Build and application verification

QtBase, Qt SVG, Qt Image Formats, HarfBuzz, OpenSSL, Hunspell, zlib,
and Harderino with its in-tree native targets were rebuilt from fresh build directories with
19.52.37032 and 14.52.37032. Conan selected the same locked recipes.
The rebuilt Hunspell and zlib package revisions changed. Boost remained
header-only. The pinned NASM and Perl packages remained prebuilt tools.
The Microsoft runtime and DirectX redistributables remained prebuilt
vendor inputs. The recursive submodule pins and dependency patches
match Stage 5.

QtGui links the new static HarfBuzz 15.2.0 library. The Qt compiler
database contains zero bundled HarfBuzz inputs. No HarfBuzz DLL was
deployed. A probe linked to the exact hardened library reported 15.2.0
and handled multilingual input, emoji, and a malformed font.

| Verification                    | Candidate result                                                                                                                                                                                                                                                                                      |
| ------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Harderino CTest                 | 795/795, including 29 Lua plugin cases and 12 TLS preference cases. Zero CTest skips.                                                                                                                                                                                                                 |
| EventSub Python                 | 6/6                                                                                                                                                                                                                                                                                                   |
| OpenSSL upstream                | PASS, 349 recipe files and 4,698 TAP tests. There were 26 expected recipe skips for platform, locale, optional features or external suites.                                                                                                                                                           |
| Conan native checks             | zlib 1.4 upstream round trips and dictionary tests passed. Hunspell checked 85 words with no failures and passed five additional regression fixtures.                                                                                                                                                 |
| Qt regressions                  | 27/27 across QtBase, native Windows font and shaping tests, Qt SVG and Qt Image Formats                                                                                                                                                                                                               |
| HarfBuzz upstream               | 20/20 in a separate upstream Release Meson test build. The production CMake library retains SDL and was independently linked into the shaping probe. Meson generated headers in its source tree. That copy was moved aside and the production sources were restored and verified before the Qt build. |
| HTTPS and WSS                   | Packaged Qt reported OpenSSL 3.5.10 at build time and runtime, passed local HTTPS on TLS 1.2 and 1.3, and the deployed application passed its secure WebSocket echo.                                                                                                                                  |
| Standalone startup and shutdown | Passed on the host with Windows-only PATH. DLL audit found no missing imports. Hash checks found the six expected app-local VC runtime DLLs and the packaged OpenSSL libraries in the running process.                                                                                                |
| Segment Heap                    | One embedded heapType element in the Microsoft 2020 WindowsSettings namespace, set to SegmentHeap.                                                                                                                                                                                                    |
| Mitigations                     | Compiler, COFF and PE audits passed. Windows process CFG and user shadow stacks were active in compatibility mode.                                                                                                                                                                                    |

The audits covered 34 deployed images, 5,660 COFF objects or archives,
and 2,514 built compiler commands. Chatterino has 12,477 CFG function
IDs and 57 EH continuation entries. QtGui has 12,531 CFG function IDs
and 3 EH continuation entries. The intended CET compatibility, ASLR,
high entropy ASLR, DEP, GS, SDL, Release optimization and private PDB
coverage remain in place. OpenSSL retained its CFG and EH continuation
exceptions, and its command audit found 114 x64 NASM invocations.
No Spectre compiler mitigation switches were introduced.

The candidate executable SHA-256 is
DA032EAD522E774E05F54E09E5DADE4990B682A0494DD89035EE114DB12FC689.
The package has 25 matching private PDBs. Detailed evidence is under
logs/master-hardened-msvc-servicing-candidate and logs/msvc-14.52.37032.

### Paired performance measurements

Five alternating pairs followed one warm-up pair on the same x64 host.
App samples used fresh portable profiles and a Windows-only PATH.
Memory was sampled 500 ms after the first window. OpenSSL used the
same logical processor, 16 KiB buffers, and two seconds per algorithm.
The Qt workload used the same executable for both packages and drew
500 lines of multilingual text and emoji. The sampled pixel checksum
matched across all runs.

| Median               |         Stage 5 | Serviced candidate |
| -------------------- | --------------: | -----------------: |
| Time to first window |       435.68 ms |          475.84 ms |
| Working set          |       76.61 MiB |          76.63 MiB |
| Private memory       |       40.54 MiB |          40.48 MiB |
| 500 Qt text draws    |           79 ms |              79 ms |
| AES-256-GCM          | 23,649.51 MiB/s |    23,546.84 MiB/s |
| ChaCha20-Poly1305    |  6,302.13 MiB/s |     6,316.27 MiB/s |
| SHA-256              |  2,533.99 MiB/s |     2,534.12 MiB/s |

Time to first window was about 40 ms longer in this sample. The median
paired increase was 8.34%. Text drawing, resident and private memory,
and crypto throughput were nearly unchanged. This comparison measures
one host and the two complete packages. It cannot isolate the cause of
the startup difference.

### Reproduction and integration status

See the [hardened build commands](../tools/windows-hardened/README.md).
Use the HarfBuzz variant and the same output root for the OpenSSL,
Qt, QtTest, ConanTest and application stages. The application was
compiled at servicing infrastructure commit
fd163768be84e1cb1369c0b81086c68f60c7dc1f with this report in progress.
The final source diff from Stage 5 contains build scripts and
documentation only. The earlier Stage 2 through Stage 5 dependency
inventories remain authoritative for the unaffected versions and pins.

The servicing candidate passed the listed local verification. The [current Harderino policy](../BUILD_WINDOWS_CUSTOM.md#visual-c-redistributable) governs local acceptance of this pairing.
