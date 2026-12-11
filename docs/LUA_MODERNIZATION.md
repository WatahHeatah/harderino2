# Windows hardened Lua and sol2 modernization

Stage 3 starts at `2f557782d109eda7464b2b29bec660fbc458a2fa` on
`build/dependencies`. Only the bundled Lua and sol2 pins changed.

| Component | Stage 2                                                                | Stage 3                                                                         |
| --------- | ---------------------------------------------------------------------- | ------------------------------------------------------------------------------- |
| Lua       | 5.4.7, `1ab3208a1fceb12fca8f24ba57d6e13c5bff15e3`                      | 5.4.9, `312b9efaa1061c2c4cad08554dbc1351c3270eef`                               |
| sol2      | 3.2.3 development revision, `2b0d2fe8ba0074e16b499940c4f3126b9c7d3471` | Official `v3.5.0` source tag, commit `9190880c593dfb018ccf5cc9729ab87739709862` |

## Compatibility and provenance

The [Lua 5.4.9 release archive](https://www.lua.org/ftp/) was verified
against SHA-256 `2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6`.
All 60 release C and header files matched the blobs in the official Lua
submodule tag. The official sol2 annotated tag object is
`e24392e9718f0616cfbba86005622a419d2f0c5d`. GitHub labels v3.3.0 as its
latest formal Release. The newer [v3.5.0 source tag](https://github.com/ThePhD/sol2/tree/v3.5.0)
contains its versioned exception and error-reporting changes.

Lua 5.5.1 is the latest stable Lua 5.5 release at verification. In an
isolated MSVC probe the sol2 v3.5.0 headers compiled with Lua 5.4.9 and
explicitly rejected Lua 5.5.1. [Upstream Lua 5.5 support](https://github.com/ThePhD/sol2/pull/1723)
is still pending. Lua 5.5 changes the C API, including the seed parameter of
`lua_newstate`, and its major garbage-collection behavior. The two series
also have different binary interfaces and bytecode formats. The 5.4.9
fallback preserves the established Lua series and avoids maintaining
unreleased sol2 compatibility patches. See the [Lua version history](https://www.lua.org/versions.html)
and [5.5 migration notes](https://www.lua.org/manual/5.5/manual.html#8).

The 5.4 update includes fixes for weak-table collection, stack space during
finalization, parser count checks and string concatenation bounds. Upstream
lists 5.4.9 as the final release of the 5.4 series. See the
[Lua bug record](https://www.lua.org/bugs.html) and
[sol2 v3.5.0 release commit](https://github.com/ThePhD/sol2/commit/9190880c593dfb018ccf5cc9729ab87739709862).

The submodules use unmodified official sources. Conan and vcpkg builds also
compile Lua and use the sol2 headers from these submodules. The existing C++
Lua build, sol2 safety definitions, Chatterino bindings, and production
permission and library restrictions carry forward.

## Reproduction

Use the existing [hardened build guide](../tools/windows-hardened/README.md) and
point `$dependencyRoot` at the verified Stage 2 dependency workspace.

```powershell
git submodule update --init --recursive
.\tools\windows-hardened\Build-Chatterino.ps1 -Stage All -DependencyRoot $dependencyRoot
```

The build uses MSVC 19.52.37029, linker 14.52.37029, Windows SDK servicing
revision 10.0.28000.2957, dynamic Release CRT, and the existing optimizer
and mitigation settings. It reuses Boost 1.92.0, Hunspell 1.7.6 and its
MSVC patch, standalone zlib 1.4, Qt 6.12.1 and OpenSSL 3.5.10. Segment
Heap, modernized TLS, OpenSSL assembly and existing mitigation exceptions
follow Stage 2.

## Verification

- The complete hardened Chatterino suite passed **795/795** tests, including
  all **12** TLS preference cases, with zero skips. EventSub Python passed
  **6/6** tests.

- The [official Lua 5.4.9 test archive](https://www.lua.org/tests/) matched
  SHA-256 `7d971845f545ffc09fbb3128a86b2c6524161c70d0fdf0154a16e8c00c343fca`.
  The Lua interpreter linked the same static archive used by Harderino.
  Both `lua -e "_U=true" all.lua` and `lua -e "_port=true" all.lua`
  reached the upstream completion marker. The build omitted the suite's
  internal instrumentation and platform-specific cases.
- All 11 selected upstream sol2 test targets passed, covering coroutines,
  environments, exceptions, Lua object lifetime, and regressions with and
  without all safeties enabled. A test-only CMake include declared the
  imported `Lua::Lua` target expected by the sol2 harness. It referenced
  the same Lua archive and headers and used C++ exception unwinding.
  Catch2 was at `35d98071b9871d8be82c136e7e4f223be5261ffc`.
- The new plugin tests exercised real loader discovery, reloading after an
  initialization error, unloading on disable, restricted standard libraries,
  and releasing native message userdata at collection and state destruction.
  Chatterino's existing tests also cover Lua and C++ stack unwinding, plugin
  IO and network permissions, and representative plugin APIs.
- The ordinary Windows Conan/CMake Release application compiled and linked.
  Both vcpkg resolution checks matched the Stage 2 manifests, with 84 packages
  by default and 86 with tests and benchmarks. A focused vcpkg CMake build
  compiled the bundled Lua library and production plugin controller with the
  Stage 2 vcpkg Boost packages and the existing Qt SDK and OpenSSL. This was
  a focused compilation check. The full vcpkg GUI and other platforms were
  outside this verification.
- All 33 packaged DLLs matched Stage 2 by SHA-256. The upgraded Lua library
  is linked statically.
- Portable startup, the loopback WSS probe, and shutdown passed using a
  Windows-only PATH. The DLL import, compiler-command, COFF and PE audits
  passed. The COFF audit inspected 5,645 native objects and archives and
  2,502 built compiler commands. Chatterino had 12,477 CFG function IDs and
  57 EH continuation entries, plus the existing CET, ASLR, high-entropy ASLR,
  DEP, and stack-cookie coverage. Windows reported active CFG and hardware
  shadow stacks. The manifest contains exactly one Microsoft 2020
  `heapType` element set to `SegmentHeap`.

## Outputs

The development workspace contains
`dist/master-hardened-lua/chatterino.exe` and the matching private PDBs
under `symbols/master-hardened-lua/`. The application was built from clean
commit `cd300c947a95f8f82c028a878806f039c8a056ee`.

| File             | SHA-256                                                            |
| ---------------- | ------------------------------------------------------------------ |
| `chatterino.exe` | `112e9e28736634ff36646fdc5e51f72cabbe63639bfa9a8f4b2ee26186b0c5c3` |
| `chatterino.pdb` | `73e129998a72422ea80b96eff374efb78ee73ed5192b515eaa924409af3256a7` |

Verification logs are in `build/lua-stage/`, `build/lua-upstream-tests/`,
`build/sol2-upstream-tests/`, `build/lua-ordinary/`, and `build/lua-vcpkg/`.
