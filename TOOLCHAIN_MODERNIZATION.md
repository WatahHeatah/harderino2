# Hardened Windows toolchain modernization

Stage 1 is a Windows x64 Release toolchain migration from fork master
`ea7073c0b469ce169ba7120c76e259a2e02dc265`. Dependency versions and Git
submodule pins are held constant so the two builds can be compared.

## Inventory and tool selection

| Tool | Unified baseline | Stage 1 |
| --- | --- | --- |
| MSVC compiler | 19.44.35230, v143 / 14.44.35207 | 19.52.37029, 14.52 LTS / 14.52.37025 |
| MSVC linker | 14.44.35230 | 14.52.37029 |
| Windows SDK | 10.0.28000.0 | 10.0.28000.0 |
| Visual Studio CMake and Ninja | 4.3.1-msvc1 and 1.13.2 | Same |
| Conan and Python | 2.28.1 and 3.12.10 | Same |
| OpenSSL build tools | NASM 2.16.01, Strawberry Perl 5.32.1.1, Jom 1.1.7 or NMake | Same NASM and Perl, serial NMake from MSVC 14.52 |
| Visual Studio bundled vcpkg | 2026-09-26, revision 51bf87ca6e9bf3e622d84ff323bd202ab1ca0c0b | Available for ordinary builds. The hardened build uses Conan. |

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

The [hardened build guide](tools/windows-hardened/README.md) has the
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

| Check | Result |
| --- | --- |
| Chatterino CTest | 793 passed, including all 12 TLS preference cases, with zero CTest skips |
| EventSub Python | 6 passed with Python 3.12.10 and libclang 21.1.8 |
| Qt regressions | 22 CTest targets passed: 10 QtBase, 2 native Windows, 5 Qt SVG, 5 Image Formats |
| OpenSSL upstream | PASS. The harness reported 349 recipe files and 4,698 TAP tests. There were 26 recipe-level skips for platform, locale, optional features, or external suites. |
| Conan native checks | Rebuilt zlib and Hunspell fixtures passed |
| Ordinary Conan/CMake | Resolved and configured separately with the Qt SDK, then compiled `chatterino-lib-version` |
| Packaged networking | Loopback HTTPS passed on TLS 1.2 and 1.3 with Qt reporting OpenSSL 3.5.10 at compile time and runtime. Portable secure WebSocket echo passed. |
| Portable runtime | Started under a Windows-only PATH and shut down with exit code 0. Every packaged DLL import resolved. |
| Segment Heap | Exactly one embedded `heapType` set to `SegmentHeap` in the Microsoft 2020 WindowsSettings namespace |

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

| Median | MSVC 14.44 | MSVC 14.52 | Change |
| --- | ---: | ---: | ---: |
| First window | 497.16 ms | 433.70 ms | -12.76% |
| Working set | 76.61 MiB | 76.76 MiB | +0.20% |
| Private memory | 40.33 MiB | 40.48 MiB | +0.37% |
| AES-128-GCM | 26,640.70 MiB/s | 26,910.99 MiB/s | +1.01% |
| ChaCha20-Poly1305 | 6,331.41 MiB/s | 6,322.89 MiB/s | -0.13% |
| SHA-256 | 2,522.06 MiB/s | 2,530.52 MiB/s | +0.34% |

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
