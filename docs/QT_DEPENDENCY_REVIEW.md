# Stage 5 Qt bundled dependency review

## Decision

The initial Stage 5 review retained Qt's bundled HarfBuzz 15.1.0 because
the incremental benefit did not justify another Qt rebuild at that time.
The subsequent, explicitly authorized extension builds official HarfBuzz
15.2.0 as a hardened static library and selects Qt's supported
`system-harfbuzz` feature. QtBase, QtSVG, Qt Image Formats, and Chatterino
were rebuilt in separate directories. All other dependencies and their pins
remain unchanged. The ordinary Conan, vcpkg, and default hardened builds
continue to use their prior configurations. [Qt configuration options](https://doc.qt.io/qt-6.12/configure-options.html), [HarfBuzz 15.2.0 release](https://github.com/harfbuzz/harfbuzz/releases/tag/15.2.0)

## Built inventory

The version column comes from the exact Qt 6.12.1 source archives. The
Stage 4 compiler-command audit, Qt feature cache, and deployed plugin list
establish which sources reached this Windows x64 package. Entries without a
separate library version are Qt's own format handlers or algorithms.

| Component                       | Bundled version or revision                                                 | Build and use                                                                                                                          |
| ------------------------------- | --------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| libpng                          | 1.6.59                                                                      | QtBase static library in QtGui, PNG decoding and writing. The existing two-line MSVC `/sdl` patch is applied only to the working copy. |
| libjpeg-turbo                   | 3.2.1                                                                       | QtBase static library used by deployed `qjpeg.dll`.                                                                                    |
| FreeType                        | 2.15.0                                                                      | QtBase static library used by QtGui and font code. Its vendored gzip support is included.                                              |
| HarfBuzz                        | 15.2.0 external; Qt source bundles 15.1.0                                   | Hardened static library linked into Qt6Gui through `system-harfbuzz`. Qt's bundled HarfBuzz source is not compiled.                    |
| PCRE2                           | 10.49                                                                       | QtBase static library used by QtCore regular expressions. Its compiled JIT code is included.                                           |
| zlib                            | 1.4                                                                         | QtBase static library used by QtCore, QtGui, and bundled FreeType. The separate Conan zlib package is also 1.4.                        |
| libwebp                         | 1.6.0                                                                       | Qt Image Formats static library used by deployed `qwebp.dll`.                                                                          |
| libtiff                         | 4.7.2                                                                       | Qt Image Formats static library used by deployed `qtiff.dll`. TIFF command-line tools are absent.                                      |
| double-conversion               | 3.4.0                                                                       | QtBase code in QtCore numeric conversion.                                                                                              |
| MD4C                            | 0.6.0                                                                       | QtBase code in QtGui Markdown text handling.                                                                                           |
| SQLite                          | 3.54.1                                                                      | QtBase bundled source compiled for Qt tooling. No QtSql runtime or SQLite plugin is deployed.                                          |
| Public Suffix List              | 2026-05-14 data, libpsl revision `664f3dc85259ec65e30248a61fa1c45b7b0e4c3f` | QtNetwork cookie-domain data.                                                                                                          |
| TinyCBOR                        | 7.1                                                                         | QtCore CBOR reader and writer implementation.                                                                                          |
| Emoji Segmenter                 | 0.4.0                                                                       | QtGui Unicode emoji segmentation.                                                                                                      |
| BLAKE2                          | `ed1974ea83433eba7b2d95c5dcd9ac33cb847913`                                  | QtCore cryptographic hash implementation.                                                                                              |
| SHA-1, SHA-3, MD4, MD5, SipHash | Qt 6.12.1 source                                                            | QtCore hashing and hash-table implementation. These algorithms have distinct application uses and are not substituted here.            |
| D3D12 Memory Allocator          | v3.1.0                                                                      | QtGui Windows graphics resource management.                                                                                            |
| GIF, ICO, ICNS, TGA, WBMP       | Qt 6.12.1 source                                                            | Qt format handlers and their deployed plugins. GIF is Qt's own decoder.                                                                |
| SVG                             | QtSVG 6.12.1 source                                                         | Deployed SVG image and icon plugins.                                                                                                   |

Qt source trees also contain code for Android, Unix, WebAssembly, and
other configurations. These are outside the deployed Windows application.
ICU and zstd are disabled in this Qt build. Qt Multimedia, Qt PDF, and
Qt WebEngine are absent. [Qt third-party inventory](https://doc.qt.io/qt-6/licenses-used-in-qt.html)

## Release and advisory review

The installed libpng 1.6.59 contains the upstream correction for
CVE-2026-46675. PCRE2 10.49 includes the fix for the group of 10.47-and-
earlier advisories and the 10.49 JIT-stack correction. libtiff 4.7.2
includes the correction associated with CVE-2026-52490, whose vulnerable
function belongs to the `tiffcrop` tool that is absent from the deployment.
Version strings alone were not used to label these binaries vulnerable.
[libpng advisory](https://github.com/pnggroup/libpng/security/advisories/GHSA-qvg3-h654-xq3j), [PCRE2 releases](https://github.com/PCRE2Project/pcre2/releases), [libtiff advisory record](https://security-tracker.debian.org/tracker/CVE-2026-52490)

The latest confirmed stable versions reviewed were libpng 1.6.59,
libjpeg-turbo 3.2.1, FreeType 2.15.0, PCRE2 10.49, zlib 1.4,
libwebp 1.6.0, libtiff 4.7.2, TinyCBOR 7.1, MD4C 0.6.0, and SQLite
3.54.1. Qt bundles those versions. HarfBuzz 15.2.0 is newer than its
bundled 15.1.0. The 15.2.0 release reports faster shaping and fixes for
crashes, hangs, and high memory consumption with malformed fonts. We use
the official upstream release source directly, without a Conan recipe or
source modifications. [libpng releases](https://www.libpng.org/pub/png/libpng.html), [libjpeg-turbo releases](https://github.com/libjpeg-turbo/libjpeg-turbo/releases), [FreeType releases](https://freetype.org/), [HarfBuzz releases](https://github.com/harfbuzz/harfbuzz/releases), [WebP downloads](https://developers.google.com/speed/webp/docs/precompiled), [libtiff releases](https://libtiff.gitlab.io/libtiff/releases/index.html)

Qt supports `-system-zlib`, `-system-libpng`, `-system-libjpeg`,
`-system-freetype`, `-system-pcre`, and `-system-harfbuzz` for selected
third-party libraries. The separate Conan zlib and Qt's bundled zlib are
both 1.4. Consolidating them would alter the Qt link graph without a
version or known-security benefit, so this stage keeps the verified
bundled configuration. Ordinary Conan/CMake and vcpkg builds keep their
existing Qt selection. [Qt configuration options](https://doc.qt.io/qt-6.12/configure-options.html)

## Source and patch integrity

The official QtBase 6.12.1 archive has SHA-256
`cd837bb9fd631e20439a04eaa0c2f252f19ad92fdf5adf10229d0fbc2fab2d53`.
The pinned QtSVG and Qt Image Formats archive hashes remain in
`tools/windows-hardened/HardenedQt.psd1`. The original archives and
pristine extracted trees remain available. The active QtBase patch is
`qtbase-libpng-msvc-unsigned-stride.patch`, SHA-256
`9fb7cef7889f86abc3dbeb143668a152e239b956e88a2c3f849a1d4c9e5f284d`.
Its manifest pins both unmodified input file hashes and patched output
hashes and the preparation script applies it to a separate working tree.
The historical Qt zlib patch is inactive. No patch was added or removed.

The official HarfBuzz `15.2.0` release tarball is pinned at SHA-256
`e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb`;
the `15.2.0` tag resolves to
`ed51d202cfd0c29372d3ee056eb0dc715688a410`. The source preparation
script verifies the archive and all 4,201 materialized files before use.
The archive's `CLAUDE.md` symlink to `AGENTS.md` is copied as a verified
regular file on Windows; it is documentation, not compiled code. Pristine
and working source trees are separate. HarfBuzz source is unmodified.

The opt-in `-HarfBuzzVariant` uses MSVC 19.52.37029, linker 14.52.37029,
Windows SDK 10.0.28000.2957, Ninja, `/MD /O2 /GS /sdl /guard:cf
/guard:ehcont /Z7`, and the existing hardened image link flags. It
disables optional FreeType, GLib, ICU, Cairo, Windows shapers, subset,
raster, vector, GPU, and tools because Qt uses the core shaping library.
Qt is configured with `INPUT_harfbuzz=system` and
`FEATURE_system_harfbuzz=ON`. HarfBuzz is static in `Qt6Gui.dll`; no
HarfBuzz DLL is deployed. Qt's feature cache and QtGui link command name
the pinned library. Its compile database contains zero bundled HarfBuzz
sources. The rebuilt QtGui binary contains the `15.2.0` version string
and the standalone linked `hb_version_string()` probe reports `15.2.0`.
QtGui SHA-256 is
`03222BB0CE5B381C638B56C12B81C0EFB45EC3FC614D8B3BCC6A2DF99C264CA9`.

## Build and verification

The rebuilt Qt tests passed 11 QtBase, 6 native Windows font/platform,
5 QtSVG, and 5 Qt Image Formats cases. Font, font-engine, database, and
complex-text tests require the native Windows platform plugin; an initial
offscreen run failed, and all four passed when rerun with `QT_QPA_PLATFORM=windows`.
The selected tests cover Unicode, font metrics, image decoding and
animation, TIFF, WebP, SVG, regular expressions, and network/SSL behavior.
A production-library probe shaped Latin, Arabic, Devanagari, Japanese,
and emoji text and handled a malformed font without a crash.

HarfBuzz's upstream Meson 1.12.1 suite passed 20/20 tests in a separate,
standard upstream Release test build, including API, malformed-input fuzzing, and
threaded-shaping cases. That test-only build does not replace the shipped
hardened CMake library. An attempt to compile the Meson test build with
`/sdl` failed because unmodified source calls CRT functions including
`fopen`, `strcpy`, and `mbstowcs`. The production CMake build succeeded
with `/sdl`. HarfBuzz's own CMake files define `_CRT_SECURE_NO_WARNINGS`
and disable two conversion warnings on MSVC; our scripts add no suppression,
but these upstream defaults limit those diagnostics. No source patch or new
mitigation exception was introduced. Qt's source-linked shaping tests and
the standalone probe passed against the shipped hardened library.

The complete Chatterino suite passed 795/795, including all 12 TLS
preference cases. EventSub Python passed 6/6. The isolated portable
application started and shut down, and its local secure WebSocket echo
passed. A Windows-only PATH import audit found zero missing DLLs; runtime
module checks confirmed packaged Qt 6.12.1 and OpenSSL 3.5.10.

The audit covered 34 deployed images, 5,660 native objects and archives,
and 2,514 built compiler commands, including 72 HarfBuzz objects with
CFG function IDs and guarded-call/stack-cookie references where applicable.
QtGui has CFG instrumentation, EH continuation metadata, CET compatibility,
ASLR, high-entropy ASLR, and DEP. Windows reports active process CFG and
user shadow stacks. The embedded executable manifest has exactly one
Microsoft 2020 `SegmentHeap` entry. OpenSSL retains its established CFG
and EHCONT exceptions; no new exception was introduced.

The verified executable is
`dist/master-hardened-qt-dependencies/chatterino.exe`, SHA-256
`A53A7417E233DEF63E6107926692E9900E6F2FA779BED2832AF7CEED050A2F44`.
Private symbols are under `symbols/master-hardened-qt-dependencies`.
Logs are under `logs/master-hardened-qt-dependencies/` and
`logs/msvc-14.52/qt-6.12.1-harfbuzz-15.2.0/`.

Five paired portable startup measurements, excluding the first cold-cache
sample, gave median time to window of about 123 ms for both Stage 4 and
this build. Four warm text-rendering runs of 500 multilingual draws took
median 92 ms and 93 ms respectively, with identical pixel checksums.
At three seconds, median working set was about 69 MB versus 73 MB and
private memory about 28 MB versus 33 MB. Memory varied across runs, so
this small sample does not establish a precise allocator cost. Package
size changed from 72.49 MB to 72.50 MB. No material text-rendering or
startup regression was observed. These controlled probes do not cover
every font or physical display configuration.

For a fresh clone, run the regular hardened tool initialization and
unchanged dependency build described in `tools/windows-hardened/README.md`,
then run `Build-HardenedDependencies.ps1 -Stage Qt -HarfBuzzVariant`,
`Build-HardenedDependencies.ps1 -Stage QtTest -HarfBuzzVariant`, and
`Build-Chatterino.ps1 -Stage All -HarfBuzzVariant`. Use the same
`-OutputRoot` and `-DependencyRoot` throughout. The static library
requires maintaining this external pin and rebuilding Qt on future
HarfBuzz or toolchain updates. Ordinary Qt SDK and vcpkg builds remain
unaffected.
