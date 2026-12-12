# Hardened Windows Release LTO

This local build variant starts from fork master
`f17792abacc4efbaa3b315b7a33974b93fb1f462`. It changes no dependency
version or submodule revision. The final binaries and matching private PDBs
remain in the separate `dist/master-hardened-lto-candidate/`,
`symbols/master-hardened-lto-candidate/`,
`dist/master-hardened-lto-mimalloc-candidate/`, and
`symbols/master-hardened-lto-mimalloc-candidate/` directories under the
custom output root.
The retained pins include Qt 6.12.1 with static HarfBuzz 15.2.0,
OpenSSL 3.5.10, Boost 1.92.0, Hunspell 1.7.6, zlib 1.4, Lua 5.4.9,
sol2 3.5.0, and optional mimalloc 3.7.2.

## Initial inventory

The baseline hardened scripts did not request IPO. The upstream application
LTO option defaults to off and remains independent of the hardened preset.

| Component                                                                      | Mechanism and link boundary                                                                            |
| ------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------ |
| Chatterino, tests, EventSub, Lua, LibCommuni, WinToast and compiled submodules | CMake Release IPO on the hardened configure invocation.                                                |
| QtBase, QtSVG, Qt Image Formats, plugins and bundled C/C++ libraries           | Qt's CMake Release IPO configuration.                                                                  |
| HarfBuzz                                                                       | CMake Release IPO on the static archive selected by QtBase.                                            |
| Hunspell and zlib                                                              | Conan CMake toolchain Release IPO in a separate native cache.                                          |
| OpenSSL                                                                        | MSVC flags through Configure for C, archives and final links. Keep NASM and the CFG/EHCONT exceptions. |
| Mimalloc                                                                       | CMake Release IPO for the shared allocator and its tests. Keep the official prebuilt redirector.       |
| Header-only code                                                               | Optimized in its consuming translation units.                                                          |
| Microsoft binaries, import stubs, resources and assembly                       | Outside MSVC C/C++ link-time code generation. Each linked DLL has its own link-time scope.             |

MSVC 19.52.37032 compiled and ran a two-translation-unit probe with a /GL
static archive, full /LTCG, /GS, /sdl, CFG, EHCONT and CET. The final image
had a security cookie and nonempty CFG and EH continuation tables.
DUMPBIN identified the /GL object as an anonymous object.

[CMake IPO](https://cmake.org/cmake/help/latest/module/CheckIPOSupported.html) ·
[MSVC /GL and object compatibility](https://learn.microsoft.com/en-us/cpp/build/reference/gl-whole-program-optimization) ·
[MSVC /LTCG](https://learn.microsoft.com/en-us/cpp/build/reference/ltcg-link-time-code-generation)

## Build selection and isolation

The custom Windows x64 Release build enables IPO by default. CMake projects
receive `CMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE=ON`; Chatterino also enables
its existing `CHATTERINO_LTO` option. MSVC uses `/GL` for applicable C and C++
objects and full `/LTCG` for executable, DLL and static-archive links. OpenSSL's
NMake configuration receives `/GL` through `CFLAGS` and `/LTCG` through
`LDFLAGS` and `ARFLAGS`. Its optimized x64 NASM objects remain in place.
No profile-guided or incremental LTCG mode is selected.

`-NoLto` on each dependency and application script selects the previous
non-LTO configuration. The LTO mode uses a distinct
`hardened-msvc-14.52.37032-lto` dependency and Conan cache root and
`master-hardened-lto` application build identity. An application build marker
rejects a different compiler or LTO mode in the same build directory. MSVC
`/GL` archives are bound to the 19.52.37032 compiler and 14.52.37032 linker.
Static HarfBuzz, Hunspell and zlib objects participate in their consuming
links. Each shared Qt, OpenSSL and optional mimalloc DLL has its own LTCG link
boundary; optimization does not cross DLL boundaries. The original upstream
Conan and vcpkg workflows are unaffected.

## Narrow MSVC LTO exceptions

QtBase 6.12.1 receives two hash-pinned patches through the existing
[dependency patch manifest](../tools/windows-hardened/patches/qtbase-6.12.1.json).
The source archive and pristine extracted tree remain unchanged. The patches
apply only in MSVC Release IPO builds.

- QtGui `image/qpnghandler.cpp` uses `/GL-` and skips its LTO precompiled
  header. The upstream `readFromResources(corrupt.png)` fixture repeatedly
  exited with `0xC0000409` with the original all-LTO QtGui. The same LTO
  test executable passed against the retained non-LTO QtGui. Compiling only
  the PNG handler without `/GL` made the full image-reader test pass (432
  passed, 31 capability or fixture skips). The final QtGui DLL still links
  with full `/LTCG`; its other eligible C and C++ files retain `/GL`.
- The upstream Qt `tst_qfont.cpp` test file uses `/GL-`. With `/GL`, the
  test links against a QtGui-private `QFontVariableAxisPrivate` destructor
  not exported by the shared DLL (`LNK2001`). Changing only this test
  object made its test executable link and its CTest pass. Production Qt
  font and text files retain `/GL`.

Both exceptions retain `/GS`, `/sdl`, CFG and EH continuation compiler flags.
CMake emits MSVC D9025 when the per-source `/GL-` overrides target IPO;
that warning is recorded rather than suppressed. The object audit requires
native COFF for exactly these two sources, verifies their compiler command
and rejects any other unexpected LTO opt-out. [CMake's source-file PCH
property](https://cmake.org/cmake/help/latest/prop_sf/SKIP_PRECOMPILE_HEADERS.html)
permits the PNG source to skip its incompatible LTO precompiled header.

## Verification status

The separate LTO dependency tree was rebuilt with MSVC 19.52.37032 and linker
14.52.37032, preserving the Windows SDK 10.0.28000.2957 and all pinned
dependency versions. Compiler-command and object audits found `/GL` in the
app (599 objects), QtBase (1592), QtSVG (49), Qt Image Formats (181), static
HarfBuzz (69), Hunspell (11), zlib (15), OpenSSL (2924) and mimalloc (10).
QtBase's native COFF objects include the two explicit exceptions above;
OpenSSL also has 114 optimized assembly objects. Final application, Qt,
OpenSSL and mimalloc DLL links used full `/LTCG`. Static libraries participate
only in the final link that consumes them. Header-only libraries have no
separate object inventory. The local logs retain `ninja-*-commands.txt`,
`ninja-*-executed.tsv`, `lto-*-links.txt`, OpenSSL's NMake build logs,
`compiled-command-audit.csv`, `coff-evidence.csv`, and `coff-summary.csv`.

OpenSSL's upstream suite passed 4,698 tests in 349 files. HarfBuzz's upstream
suite passed 20/20 and mimalloc's passed 10/10; relevant Hunspell and zlib
tests passed. The final patched Qt build passed 11/11 selected QtBase tests,
5/5 QtSVG, 5/5 Qt Image Formats and 6/6 Windows platform tests. The initial
all-LTO Qt image reader failure is retained in the logs as evidence; its
successful rerun and the patched test results supersede it.

The standard LTO application's full Chatterino CTest run passed 795/795,
including the TLS and Lua regressions; EventSub Python passed 6/6. Its
portable startup, local HTTPS and secure WebSocket checks, standalone import
audit, Segment Heap manifest inspection, and compiler, COFF, PE and runtime
mitigation audits passed. An initial CTest run under concurrent build load
had two timing-sensitive failures; the repeat without that load passed.

The mimalloc variant uses the same LTO dependency set. Its final application
passed 795/795 CTests, six EventSub Python tests, portable startup, import and
mitigation audits, and the local allocator ownership and disabled-redirect
fail-closed probes. The ownership probe confirmed mimalloc for pre-main and
cross-DLL CRT allocations, C++ allocation, aligned allocation, Qt Core/GUI/
Network/Widgets/WebP storage, OpenSSL wrappers, Lua, and LibCommuni. Direct
Win32 `HeapAlloc` remained outside mimalloc, as expected. The application
and allocator passed their earlier multithreaded checks. The deployed mimalloc
shared DLL has the requested FULL security mode; the original official
redirector is the sole accepted component-specific mitigation exception.

Both final PE and runtime audits found CFG and user shadow stacks active in
the application process, Segment Heap in the embedded manifest, and the
expected SDL, stack, EH continuation, CET, ASLR and DEP coverage. OpenSSL's
prior CFG/EH continuation exceptions and optimized assembly remain. The
official prebuilt redirector has no CFG, EH continuation or CET metadata;
the audit reports this explicitly. No new mitigation exception was added.

## Size, performance and build cost

The retained, same-toolchain non-LTO candidate is the comparison baseline.
The LTO application executable is 142,336 bytes (0.95%) smaller. Selected
DLLs grew: Qt6Core 491,520 bytes, Qt6Gui 680,448 bytes, Qt6Network 175,104
bytes and Qt6Widgets 452,608 bytes. The standalone non-mimalloc deployment
grew from 72.50 to 76.65 MiB; private symbols grew from 559.61 to 634.98
MiB. The mimalloc package is 77.00 MiB with 637.10 MiB of private symbols.
The complete PE section comparison is in the local `pe-size-comparison.csv`.

Five paired isolated runs gave median first-window time 407.50 ms without
LTO versus 408.17 ms with LTO (+0.16%); idle private memory 41.01 versus
40.65 MiB (-0.88%) and working set 76.96 versus 77.25 MiB (+0.39%).
OpenSSL AES-256-GCM throughput was 23,550 versus 23,565 MiB/s (+0.06%);
ChaCha20-Poly1305 and SHA-256 differed by +0.10% and +0.23% respectively.
These small changes are not a demonstrated performance improvement. Five
paired text-shaping runs gave a median 80 ms without LTO versus 78 ms with
LTO for 500 operations, with matching output checksums. Five paired isolated
test-process runs gave median elapsed time of 7,485 versus 7,249 ms for 241
IRC message tests, 539 versus 531 ms for repeated Lua utility tests, and
291 versus 288 ms for PNG, WebP and GIF decoding plus allocation work. The
image output and allocation checksums matched. These are small local proxy
workloads, not measurements of live chat or plugin throughput. A scratch
benchmark initially selected plugin fixture tests without their CTest working
directory and failed; the final fixture-independent Lua utility selection
passed in both variants. The local `paired-workloads.csv` and run logs retain
all samples.

The initial full LTO application build took 520 seconds, while a separate
non-LTO test-target control took 303 seconds. Those target sets and build
conditions differ, so these times are only indicative of LTO's build cost.
Sampled concurrent native process working set peaked at 12.47 GiB and one
linker at 9.48 GiB, but overlapping build work makes that unsuitable as an
isolated LTO-versus-non-LTO memory comparison. Full LTCG needs substantial
additional link time and memory headroom; `-Jobs` can limit concurrency.

Both packages use signed Microsoft runtime DLLs version 14.52.37029.0, while
the compiler and linker are serviced to 37032. The original verification packages were staged with the candidate suffix. The [current Harderino policy](../BUILD_WINDOWS_CUSTOM.md#visual-c-redistributable) accepts this pairing for local use after verification passes. Microsoft support for the pairing remains unconfirmed.
