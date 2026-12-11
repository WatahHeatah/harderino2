# Windows hardened dependency modernization

Stage 2 starts from Stage 1 commit `f6c7ae66f3c89556a3b6787c57b3a5c44d9ef97a`.
It uses Visual Studio 2026 18.12.1, MSVC 19.52.37029 and linker 14.52.37029,
with the Windows SDK directory
`10.0.28000.0` and installed servicing revision **10.0.28000.2957**, confirmed
from both `mt.exe` and `rc.exe`. The SDK registration reports
`10.1.28000.2957` as the installer product version. Conan 2.28.1, CMake
4.3.1-msvc1, Ninja 1.13.2, and Python 3.12.10 were reused.

## Versions and provenance

| Dependency      | Hardened Stage 1 → Stage 2                                     | vcpkg Stage 1 → Stage 2 |
| --------------- | -------------------------------------------------------------- | ----------------------- |
| Boost           | 1.86.0 → **1.92.0**, header-only package                       | 1.88.0 → **1.92.0**     |
| Hunspell        | 1.7.2 → **1.7.6**, static library with the dynamic Release CRT | 1.7.2#1 → **1.7.5**     |
| Standalone zlib | **1.4**, existing hardened archive reused                      | 1.3.1 → **1.4**         |

Boost 1.92.0 was the latest official stable release at verification. The
release calendar listed 1.93.0, but the official downloads and stable tag
were unavailable. The [1.92.0 notes](https://www.boost.org/releases/1.92.0/)
describe Asio buffer and completion-handler fixes and Boost.URL memory
safety fixes. The latter are library-wide release information.

- [Boost tarball checksum](https://archives.boost.io/release/1.92.0/source/boost_1_92_0.tar.bz2.json)
  SHA-256 `5c1d40cb8e19adbf740a4ec2da35b3e58f3f5804b1dce44deb53df72193cbc6c`.
- [Hunspell 1.7.6 release](https://github.com/hunspell/hunspell/releases/tag/v1.7.6)
  SHA-256 `9c650ace31d4d8cc1da925a9507c3de1d50f1a54857af2f72429f517d5d53467`.
  The upgrade includes bounds fixes introduced in
  [1.7.3](https://github.com/hunspell/hunspell/releases/tag/v1.7.3) and
  dictionary handling and fuzzing fixes through 1.7.6.
- [Standalone zlib release notes](https://zlib.net/)
  SHA-256 `02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584`
  for the official 1.4 source archive, pinned by the unchanged Conan recipe.
  Version 1.4 includes the buffered `gzwrite` fix for CVE-2026-85091.
  Qt's separate in-tree `1.4 (Qt)` zlib follows the unchanged Qt 6.12.1
  source pin.

The Conan recipes pin the official archive checksums and the hardened lock
pins the recipe revisions. The Boost recipe extracts only the header tree
and license, avoiding long paths in the archive's generated documentation.
Hunspell uses its upstream CMake build. Conan applies
[`1.7.6-msvc-sdl-bounded-copy.patch`](../tools/conan/hunspell/patches/1.7.6-msvc-sdl-bounded-copy.patch)
to the MSVC build copy after checking the context with `git apply --check`.
It replaces five CRT copy calls flagged by `/sdl` and keeps the existing
copy lengths and termination. Patch SHA-256
`3efa871bba416a7a3b2b92900f4453433e1dc4b7ff5fa037970e1028ce006ee5`.
The 1.7.2 Conan backport is absent from the 1.7.6 recipe. The standalone zlib
recipe's existing filename compatibility patch remains needed by the hardened
OpenSSL build. Existing Qt and LibCommuni patches are unchanged.

The [vcpkg configuration](../vcpkg-configuration.json) scopes
`c36b16e186507d561b18f6034d98639ec123cfda` to Boost and its build helper,
Hunspell, and zlib. It retains the default baseline and the existing Qt and
OpenSSL registry. Hunspell 1.7.5 is the newest official vcpkg port at that
revision.

## Reproduction

From an initialized recursive checkout with the Stage 1 toolchain, point
`$dependencyRoot` at the verified dependency workspace. Use the existing
[hardened build guide](../tools/windows-hardened/README.md) for fresh environments.

```powershell
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage Conan -DependencyRoot $dependencyRoot
.\tools\windows-hardened\Build-HardenedDependencies.ps1 -Stage ConanTest -DependencyRoot $dependencyRoot
.\tools\windows-hardened\Build-Chatterino.ps1 -Stage All -DependencyRoot $dependencyRoot
```

The upgraded Conan graph uses `conan-stage2` beside the Stage 1 graph. The
build reuses hardened Qt 6.12.1 and OpenSSL 3.5.10 and enables the existing
optional spellchecker to exercise Hunspell in the linked application.
Optimized OpenSSL assembly, the OpenSSL mitigation exceptions, modernized
TLS negotiation, dynamic Release CRT and Segment Heap follow the Stage 1
configuration.

## Verification

- The hardened Windows x64 Release application and test targets built
  successfully. CTest passed **793/793**, including all **12** native and
  Qt/OpenSSL TLS preferences cases, with zero skips. EventSub Python tests
  passed **6/6**. The first CTest run missed the 7TV fixture's 50 ms event
  wait while compilation was running. The complete retry passed without
  a test or product change.
- An isolated portable startup, local WSS probe, graceful shutdown, and
  DLL import audit passed using a Windows-only PATH. The running process
  loaded the staged Qt 6.12.1 and OpenSSL 3.5.10 DLLs.
- PE and COFF audits passed with 5,645 native objects and archives and
  2,502 built compiler commands inspected. The application has CFG
  instrumentation, 12,463 function IDs, 57 EH continuation targets, CET,
  ASLR, high-entropy ASLR, DEP and large-address awareness. Windows reported
  process CFG and hardware shadow stacks enabled. The manifest contains
  one Microsoft 2020 `heapType` set to `SegmentHeap`. The OpenSSL command
  audit retained the existing exceptions and found 114 x64 NASM invocations.
- Ordinary Windows x64 Conan/CMake compiled and linked Chatterino with the
  official Qt 6.12.1 SDK, ordinary OpenSSL 3.5.10, and spellchecking enabled.
- Both vcpkg `x64-windows` resolution checks passed. The ordinary and
  tests-plus-benchmarks graphs retained 84 and 86 packages respectively,
  with identical versions, port revisions, and features outside the scoped
  upgrade. Qt Base remains at 6.12.0#1, Qt SVG and Qt Image Formats remain at
  6.12.0, and OpenSSL remains at 3.5.10.
- The affected vcpkg Boost, Hunspell and zlib ports compiled. The vcpkg
  Hunspell DLL passed 39 dictionary checks and the vcpkg zlib build passed
  the upstream compression example. A focused
  EventSub build linked the actual vcpkg Boost.JSON 1.92.0 DLL using the
  vcpkg CMake toolchain and reused the existing SDK and OpenSSL. All 32
  EventSub C++ tests in that configuration passed. A full vcpkg GUI build
  would rebuild Qt and other zlib consumers because their package ABI inputs
  changed.
- The upstream Boost.Asio buffer and IP address tests passed. The hardened
  Hunspell archive passed 85 word checks across upstream legacy-encoding and
  UTF-8 dictionaries and five upstream API regression programs. The
  standalone zlib upstream example passed compression, decompression, gzip
  file I/O, synchronization, and preset dictionary checks.
- All 33 deployed DLLs matched Stage 1 by SHA-256. Qt, OpenSSL and the
  Stage 1 hardened standalone zlib package were reused. The selected zlib
  package revision was `cb28b8c9da93631e69c542316c254d87`.

## Output

The executable is `dist/master-hardened-dependencies/chatterino.exe` in the
development workspace. Matching private PDBs are in
`symbols/master-hardened-dependencies/`. The executable was built from
the clean checkout at `6f60ea942675b28c6be78db6d570f532401e5178`.
Its SHA-256 is
`2f3869b99d9f0aac9851358773aeeb290549cd87ef06bf22d62aa0efee45bdc2`.
The matching private `chatterino.pdb` SHA-256 is
`336938826be1c2117b64c9adc4d27ca5c0cf60937c99c24d9b53ca44f6e57a24`.
The build and verification logs are in `build/dependencies-final/`,
`build/dependencies-stage/`, `build/dependencies-ordinary/`, and
`build/stage2-vcpkg/`.
