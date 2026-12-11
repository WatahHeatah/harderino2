# Stage 4 native dependency and submodule modernization

The Stage 4 Windows build starts at `1b0c2db8fb6397c505ee6fa923bb736589408e95`
on `build/lua`. Source upgrades use public releases or individually reviewed
upstream commits. The existing fetch locations and recursive submodule
workflow remain in use.

## Updated dependencies

| Dependency       | Stage 3                                                            | Stage 4                                                          | Reason                                                                                                                                                                                                                                                                                                                               |
| ---------------- | ------------------------------------------------------------------ | ---------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| RapidJSON        | `24b5e7a8b27f42fa16b96fc70aade9106cf7102f`                         | `297637bc0a0f00dc504dbc1a47ebdaa577f8ae19`                       | A single reviewed upstream commit fixes Writer size arithmetic for large strings. The latest tagged release, 1.1.0, predates both pins. [Upstream commit](https://github.com/Tencent/rapidjson/commit/297637bc0a0f00dc504dbc1a47ebdaa577f8ae19)                                                                                      |
| fmt              | 11.1.4, `123913715afeb8a437e6388b4473fcc4753e1c9a`                 | 12.2.1, `208219daff58f2a7438f6931cc2ddc358acf33ef`               | Maintained stable release with formatting correctness fixes and improvements to floating-point and integer formatting in 12.x. [Release notes](https://github.com/fmtlib/fmt/releases/tag/12.2.1)                                                                                                                                    |
| date             | 3.0.5, `179a6b921ccd6179b5b04dce812a89f71a51b4df`                  | 3.0.6, `e4b21c9cdf511d9e633bc95fc09dd8f426582fa3`                | Fixes invalid-month formatting and time-zone bounds handling. EventSub uses the date headers. [Release notes](https://github.com/HowardHinnant/date/releases/tag/v3.0.6)                                                                                                                                                             |
| Magic Enum       | 0.9.8, `1384769c66bd16ec9bb1353f45fe8ec8ccc12dbd`                  | 0.10.0, `8b69251a96d755dc9364fdf31c0f4056efdad365`               | Maintained release adds stricter range diagnostics and updates MSVC C++23 support. [Release notes](https://github.com/Neargye/magic_enum/releases/tag/v0.10.0)                                                                                                                                                                       |
| Expected Lite    | Post-0.10.0, `622f7c263958f92ee33428599317b061dde278c3`            | `2e332f82042481495ed95b7504bcc436d4a8f142`                       | The reviewed pin adds the upstream destructor fix for swapping `expected<void>` between error and value states. MSVC uses `std::expected` where available. The bundled fallback matters on older standard libraries. [Upstream commit](https://github.com/martinmoene/expected-lite/commit/2e332f82042481495ed95b7504bcc436d4a8f142) |
| GoogleTest       | 1.17.0, `52eb8108c5bdec04579160ae17225d66034bd723`; vcpkg 1.17.0#1 | 1.18.0, `063de7e9578f82b369302001269680b4b1553359`; vcpkg 1.18.0 | The stable release includes a fix for overriding the parent project's MSVC CRT selection. The prior release-branch-only commit contained versioning and documentation changes. [Release notes](https://github.com/google/googletest/releases/tag/v1.18.0)                                                                            |
| Google Benchmark | Conan 1.9.0, vcpkg 1.9.4                                           | 1.10.0 in both, optional                                         | The existing scoped registry now selects Benchmark and GoogleTest at revision `c36b16e186507d561b18f6034d98639ec123cfda`. The ordinary build uses the official Conan Center recipe `7fcf1950d0dfaeb2456561a379daa894`. [Release notes](https://github.com/google/benchmark/releases/tag/v1.10.0)                                     |

The official Benchmark tag archive matched its Conan Center SHA-256
`acc5c7c0fbed855c4aaa2d7c3c36fb82b0c15c28f4e151e3f679c2fc0aa404af`.
The other source upgrades are integrity-pinned by their Git commit and
submodule tree. The updated GoogleTest and Benchmark ports use the existing
vcpkg CMake helpers.

Magic Enum now diagnoses enumerators immediately outside its default
search range. Qt assigns `QJsonValue::Undefined` the value `0x80`. The
application declares the range for that Qt type alone and checks its
round-trip at compile time. The general range checks remain active.
The Magic Enum interface also selects its documented
`MAGIC_ENUM_NO_NAMED_ZERO_IN_FLAGS` option to preserve 0.9 flag reflection
and keep the Lua enum tables consistent with prior releases.

## Retained dependencies and patches

| Dependency        | Stage 3 and Stage 4 pin                                     | Review                                                                                                                                                                               |
| ----------------- | ----------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Miniaudio         | 0.11.26, `877ea4a7c2601c7b0f2a44e83dfac42e6470fea6`         | Latest stable. This pin includes fixes in decoder callback validation, sound tails, and volume smoothing. [Release notes](https://github.com/mackron/miniaudio/releases/tag/0.11.26) |
| WinToast          | 1.3.2, `8f655d1b5306cbe7d1707c1bd55fcc9da01f495c`           | Latest stable. Its API and existing notification integration carry forward. [Release notes](https://github.com/mohabouje/WinToast/releases/tag/v1.3.2)                               |
| LibCommuni        | Chatterino fork, `9dc0de7c91d362abc431f680dd94e81eadf41622` | Current tip of the configured `chatterino-cmake` branch. Upstream's 3.7.0 tag is already in its ancestry. The fork adds Chatterino-specific CMake and IRC functionality.             |
| Boost.Certify     | Chatterino fork, `a448a3915ddac716ce76e4b8cbf0e7f4153ed1e2` | Configured public tip, with no newer tagged release. Existing TLS integration carries forward.                                                                                       |
| Pajlada Settings  | `ddf880fd64e987c6bc71d45e394a96c322c1732d`                  | Configured tip, already beyond the most recent GitHub release.                                                                                                                       |
| Pajlada Signals   | v0.1.3, `d5fdf0e823a6cd3153e5982ec9aa40f737f59b21`          | Stable pin. Later reviewed commits change tests or CI.                                                                                                                               |
| Pajlada Serialize | v0.3.0, `a3103cdf29f66da243c150b0962a3c20e7d059eb`          | Stable pin. Later reviewed commits change CI.                                                                                                                                        |
| Sanitizers CMake  | `bcb1fc68616e9645ca5acea2992412606373ab04`                  | Configured tip. Existing opt-in instrumentation configuration carries forward.                                                                                                       |
| Crash handler     | `3d5061fb537b111f7b1f5bc249dbe16f53c1329b`                  | Disabled by default. Reviewed newer changes affect CI and a nested support-library pin. Its recursive Crashpad, zlib, and support pins carry forward.                                |

MSVC 19.52.37029, linker 14.52.37029, SDK servicing revision 10.0.28000.2957,
Qt 6.12.1, OpenSSL 3.5.10, Boost 1.92.0, Hunspell 1.7.6, standalone zlib 1.4,
Lua 5.4.9, and sol2 3.5.0 carry forward from Stage 3. The vcpkg Qt 6.12.0
and OpenSSL 3.5.10 scopes remain intact. Qt's bundled libraries and all
nested pins under retained parent modules are unchanged.

The LibCommuni Qt meta-object patch, the hardened Qt libpng patch, the
Hunspell MSVC bounds-preserving copy patch, and the locked zlib package's
filename patch carry forward. Their prerequisites and applicability
remain unchanged. The obsolete Qt zlib patch stays inactive. Stage 4
adds no dependency source patches.

The vendored SemVer 0.3.0 copy remains at
`eae828abf579836ba2ecc72a8604ad1b6fb10d86`. SemVer 1.0.1 removes the
`from_string_noexcept` interface used by plugin metadata and application
updates. Adopting it would require changes to parsing and version
comparison at those call sites. The bundled LRU cache is a locally
adapted header, blob `ad8681dd93aa7af3099688e9e0f971c041f0e815`.
It has no newer tagged upstream release to substitute.

## Reproduction

From the Stage 4 checkout, initialize the pinned recursive submodules and
point the established hardened build scripts at the verified Stage 3
dependency root.

```powershell
git submodule update --init --recursive
.\tools\windows-hardened\Build-Chatterino.ps1 -Stage All -DependencyRoot $dependencyRoot
```

For the optional ordinary Conan Benchmark build, pass
`-o:h with_benchmark=True -s:h "benchmark/*:compiler.cppstd=17"` to the
existing Conan install command and set `-DBUILD_TESTS=ON -DBUILD_BENCHMARKS=ON` in CMake. The application benchmarks use a GoogleMock-based test helper, which requires the test target configuration.
The per-package setting meets Benchmark's C++ requirement and retains the
verified package IDs for the rest of the Conan graph.

## Verification

The Windows x64 Release build and runtime checks used source commit
`7828da98517ec6dbb33e76b01e19c4da500a0c7b`. The documentation commit
contains the same build inputs. The exact native tools were MSVC
19.52.37029, linker 14.52.37029, Windows SDK tools 10.0.28000.2957 in the
10.0.28000.0 kit, CMake 4.3.1-msvc1, Ninja 1.13.2, Conan 2.28.1, and
Python 3.12.10.

| Check                     | Result                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| ------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Hardened application      | 795/795 CTests passed, with no skips. This includes all 12 TLS preference cases, both Stage 3 Lua lifetime and reload regression cases, IRC fixtures, JSON and settings serialization, and EventSub parser cases.                                                                                                                                                                                                                                                |
| EventSub Python           | 6/6 passed.                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| Upgraded dependency tests | RapidJSON 469/469 with its upstream test runner, including invalid JSON, encoding, and serialization cases. Magic Enum 140/140 with the upstream default configuration. fmt 4/4 selected upstream targets. date 5/5 selected upstream tests in C++17, including parsing. Expected Lite 4/4 with its fallback implementation forced. GoogleTest and GoogleMock 4/4 selected self-tests. Benchmark 73/73 upstream cases excluding optional GoogleTest-based cases. |
| Local IRC                 | The hardened LibCommuni build completed registration and PING/PONG against a synthetic loopback server.                                                                                                                                                                                                                                                                                                                                                          |
| Local audio               | Miniaudio decoded generated PCM, rejected a non-audio buffer, and started and stopped null playback. Physical audio output was outside this check.                                                                                                                                                                                                                                                                                                               |
| Windows notifications     | The hardened WinToast build initialized, created a shortcut under fixture-only APPDATA, and successfully showed and hid a silent synthetic notification through the API. The variant with shortcut creation disabled and an unregistered identity could initialize but could not show the notification. Existing shortcuts and notification settings were left alone.                                                                                            |
| Ordinary Conan/CMake      | Windows Release application, tests, and optional benchmarks compiled against the ordinary Qt SDK and OpenSSL package. Both benchmark binaries enumerated their cases. All 28 focused CTests passed.                                                                                                                                                                                                                                                              |
| vcpkg                     | Default and optional x64-windows dry runs changed only GoogleTest and Benchmark where enabled. Both updated ports compiled. The focused EventSub test and benchmark targets compiled and linked using vcpkg Boost.JSON and Benchmark with the existing ordinary Qt and OpenSSL. The 32 C++ EventSub tests passed, and its benchmark registered. The full vcpkg GUI build was outside this check.                                                                 |
| Portable and standalone   | Portable GUI launched and exited cleanly using a Windows-only PATH. The deployed application completed a loopback TLS WebSocket echo. The process loaded packaged Qt 6.12.1 and both OpenSSL 3.5.10 DLLs. All 469 import entries resolved. All 33 packaged DLLs matched Stage 3 by SHA-256.                                                                                                                                                                      |

The hardening audit covered 34 deployed images, 5,645 COFF objects and
archives, and 2,502 compiled commands. The compiled-command audit found
no missing required flags or prohibited flags. Chatterino and all 22 Qt
images carry CFG function tables and EH continuation metadata, plus CET,
ASLR, high-entropy ASLR, and DEP. The executable contains exactly one
`heapType` element with value `SegmentHeap` in Microsoft's 2020 Windows
Settings namespace. Windows reported active CFG and hardware user shadow
stacks, with SetContext IP validation active in compatibility mode.

The reused OpenSSL build retains its intentional CFG and EHCONT
exceptions. Its PE images have no CFG header bit, function IDs, or EH
continuation targets. The OpenSSL object audit found no CFG function IDs
or guarded calls, and recorded 114 x64 NASM invocations. Optimized
assembly, CET, ASLR, high-entropy ASLR, DEP, and the dynamic Release CRT
carry forward. Spectre compiler mitigations remain disabled. The package's
nine Microsoft redistributable images carry their vendor-supplied
mitigations. Stage 4 adds no mitigation exceptions.

The deployable executable is
`dist/master-hardened-submodules/chatterino.exe`, SHA-256
`61F6E4185EF380760DB90746D0D4C9F8784648B009F5E42AB08A9211A93BCD78`.
Private symbols are in `symbols/master-hardened-submodules`.
The matching `chatterino.pdb` SHA-256 is
`5AA742D67421A627FB9C8E315138F7F3CE88A79B37795BC2B2FE0D2986591FD1`.
Build and verification evidence is under `build/submodules-stage/logs`,
`build/submodules-upstream`, `build/stage4-inventory`,
`build/submodules-ordinary`, and `build/submodules-vcpkg`.
