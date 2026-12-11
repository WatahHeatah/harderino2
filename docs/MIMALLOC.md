# Optional secure mimalloc build (Windows)

The Windows hardened build can use [mimalloc v3.7.2](https://github.com/microsoft/mimalloc/releases/tag/v3.7.2) to redirect dynamic CRT allocation. This is an opt-in variant. Ordinary Chatterino builds and the existing hardened Segment Heap build do not link or load mimalloc.

## Architecture and security

`tools/windows-hardened/Build-Mimalloc.ps1` verifies the pinned official Git commit and tree, creates a checked source archive, and prepares pristine and separate working source copies without patches. It builds one shared x64 Release `/MD` allocator with `MI_SECURE=FULL` (`MI_SECURE=5`), `MI_SECURE_ENV=ON`, `MI_OVERRIDE=ON`, `MI_OVERRIDE_CXX=ON`, and `MI_WIN_REDIRECT=ON`. The allocator uses the standard hardened `/GS`, `/sdl`, CFG, EH continuation, CET, ASLR, DEP, and large-address options and retains its private PDB. Spectre switches remain disabled.

The opt-in application target explicitly links `mimalloc-secure.dll` before other imported libraries. The allocator imports the official `mimalloc-redirect.dll`; both DLLs are packaged beside the executable. Before constructing `QApplication`, the executable requires mimalloc version 30702 and `mi_is_redirected()`. A failure displays a diagnostic and exits. The deployment audit checks import order and the bundled redirector SHA-256. The ordinary build path does not call or package this dependency.

**Accepted component exception:** the v3.7.2 repository bundles the original, unsigned, prebuilt `mimalloc-redirect.dll` without public source. Its SHA-256 is `BC3DFDF51FBC80B88CB62CDB6A6784ECC894164BDD4AE7F3885048D870809491`. It has ASLR and DEP, but no CFG function IDs, EH continuation table, or CET compatibility marker. Its [official Windows instructions](https://github.com/microsoft/mimalloc/blob/v3.7.2/bin/readme.md) describe the import ordering and redirection mechanism. The redirector is copied unchanged; its exception does not apply to Chatterino, mimalloc, Qt, or other dependencies. Existing process mitigations are not disabled to accommodate it.

The Segment Heap manifest remains enabled for Windows heap allocations that do not use mimalloc. The redirector targets dynamic CRT calls; direct Win32 heap, COM, `VirtualAlloc`, private pools, graphics drivers, and API-specific allocators may remain outside mimalloc. A loaded redirector or `mi_is_redirected()` alone does not prove comprehensive ownership. Cross-module frees must continue to use matching allocation APIs.

The packaged-library probe checks actual ownership with `mi_any_heap_contains()`. It observed redirected early executable and DLL allocations, C and C++ cross-DLL operations, aligned CRT allocations, QtCore and QtGui buffers, a WebP-decoded image, OpenSSL allocation wrappers and a TLS context, a Lua state, and a LibCommuni string. Multithreaded allocation completed successfully. A direct `HeapAlloc` sample was outside mimalloc. Qt Widgets, Network, SVG, and plugins initialized in the probe, but their complete internal allocation graphs and codec paths have not been exhaustively traced. The portable application started and shut down cleanly with the same packaged allocator.

## Build and verify

Run from a Windows x64 checkout with the [hardened build prerequisites](../tools/windows-hardened/README.md) and existing pinned Qt, OpenSSL, and Conan dependencies:

```powershell
git submodule update --init --recursive
.\tools\windows-hardened\Build-Mimalloc.ps1 -Stage All -Jobs 6
.\tools\windows-hardened\Build-Chatterino.ps1 -Stage All -HarfBuzzVariant -Mimalloc -Jobs 6
```

The [LTO implementation record](../LTO_IMPLEMENTATION.md) documents verification of the serviced variant. The [redistributable limitation](TOOLCHAIN_MODERNIZATION.md#official-runtime-support) applies. Use the explicit `-RuntimeVerificationCandidate` option for local verification only while the limitation remains. The probe and comparison scripts accept the same candidate option. Use `-NoLto` consistently on dependency, application, and verification commands to select the non-LTO cache and outputs.

Use matching `-OutputRoot` and `-DependencyRoot` values on both commands if the source worktree is separate from the dependency workspace. The second command builds, deploys, runs Chatterino CTest and EventSub tests, performs portable startup and runtime checks, and audits the binary and compiler commands. Individual stages are `Configure`, `Build`, `Deploy`, `Test`, `AstTest`, `Smoke`, and `Audit`.

`Probe-Mimalloc.ps1` builds and runs the controlled ownership fixture against the packaged libraries. `Probe-MimallocFailure.ps1` confirms that disabling redirection prevents startup. `Compare-Mimalloc.ps1` records paired startup and idle memory measurements against the existing Segment Heap deployment. These probes use isolated directories and do not access existing portable settings.

The default output is `.hardened/dist/master-hardened-lto-mimalloc`; matching PDBs are in `.hardened/symbols/master-hardened-lto-mimalloc`. To build **without** mimalloc, omit `-Mimalloc` on `Build-Chatterino.ps1`. The CMake option `CHATTERINO_HARDENED_MIMALLOC` defaults to `OFF`; direct CMake users must supply the matching verified `MIMALLOC_ROOT` and redirector hash when enabling it.

`MI_SECURE=FULL` inserts additional guards and checks; it can increase memory use and CPU time. It does not make all process allocations use mimalloc. The original pre-servicing variant verification logs record the tested machine's coverage and timing evidence. The applicable mimalloc CTests passed 10/10, the redirected Chatterino test executable passed 793/793 CTests (including TLS cases), and EventSub Python tests passed 6/6. The portable app started, completed a local TLS WebSocket echo, and shut down with exit code 0 under a Windows-only `PATH`.

On one Windows x64 machine, five alternating paired portable runs after a warm-up measured median startup of 452.5 ms with Segment Heap and 442.9 ms with secure mimalloc. After five idle seconds, the medians were 59.70 versus 75.84 MiB working set and 22.42 versus 52.07 MiB private memory. The observed private-memory increase is substantial; startup differences at this scale are not a general performance claim. Three paired runs of 240 IRC message tests each took median 9,805 ms with Segment Heap and 9,778 ms with secure mimalloc. Synthetic Qt PNG, WebP, and GIF decode workloads completed under both configurations; they are proxies, not in-app animated emote measurements. Plugin lifecycle and broader workloads should be evaluated before making this the default allocator.
