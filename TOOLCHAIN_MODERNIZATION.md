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
The host already had stable 18.12.1 with both toolsets installed alongside
each other, so it required no tool installation.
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
under the `master-hardened-msvc` name.
