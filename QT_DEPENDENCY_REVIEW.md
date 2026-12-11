# Stage 5 Qt bundled dependency review

## Decision

The hardened Qt 6.12.1 build from Stage 4 remains the Stage 5 build. The
published Qt 6.12.1 source archives already include current stable releases
for the image decoders, zlib, FreeType, and PCRE2 used here. HarfBuzz 15.2.0
is newer than Qt's bundled 15.1.0 and improves malformed-font handling and
shaping, but changing it through Qt's supported external-library option
would add a separately pinned, built, and deployed native package and require
rebuilding Qt and Chatterino. No identified advisory requires that change
for the current Qt build. A later Qt maintenance release is the preferred
route for that particular update. No Qt source or build configuration changed
in Stage 5. [Qt configuration options](https://doc.qt.io/qt-6.12/configure-options.html), [HarfBuzz 15.2.0 release](https://github.com/harfbuzz/harfbuzz/releases/tag/15.2.0)

## Built inventory

The version column comes from the exact Qt 6.12.1 source archives. The
Stage 4 compiler-command audit, Qt feature cache, and deployed plugin list
establish which sources reached this Windows x64 package. Entries without a
separate library version are Qt's own format handlers or algorithms.

| Component | Bundled version or revision | Build and use |
| --- | --- | --- |
| libpng | 1.6.59 | QtBase static library in QtGui, PNG decoding and writing. The existing two-line MSVC `/sdl` patch is applied only to the working copy. |
| libjpeg-turbo | 3.2.1 | QtBase static library used by deployed `qjpeg.dll`. |
| FreeType | 2.15.0 | QtBase static library used by QtGui and font code. Its vendored gzip support is included. |
| HarfBuzz | 15.1.0 | QtBase static library used by QtGui for text shaping. |
| PCRE2 | 10.49 | QtBase static library used by QtCore regular expressions. Its compiled JIT code is included. |
| zlib | 1.4 | QtBase static library used by QtCore, QtGui, and bundled FreeType. The separate Conan zlib package is also 1.4. |
| libwebp | 1.6.0 | Qt Image Formats static library used by deployed `qwebp.dll`. |
| libtiff | 4.7.2 | Qt Image Formats static library used by deployed `qtiff.dll`. TIFF command-line tools are absent. |
| double-conversion | 3.4.0 | QtBase code in QtCore numeric conversion. |
| MD4C | 0.6.0 | QtBase code in QtGui Markdown text handling. |
| SQLite | 3.54.1 | QtBase bundled source compiled for Qt tooling. No QtSql runtime or SQLite plugin is deployed. |
| Public Suffix List | 2026-05-14 data, libpsl revision `664f3dc85259ec65e30248a61fa1c45b7b0e4c3f` | QtNetwork cookie-domain data. |
| TinyCBOR | 7.1 | QtCore CBOR reader and writer implementation. |
| Emoji Segmenter | 0.4.0 | QtGui Unicode emoji segmentation. |
| BLAKE2 | `ed1974ea83433eba7b2d95c5dcd9ac33cb847913` | QtCore cryptographic hash implementation. |
| SHA-1, SHA-3, MD4, MD5, SipHash | Qt 6.12.1 source | QtCore hashing and hash-table implementation. These algorithms have distinct application uses and are not substituted here. |
| D3D12 Memory Allocator | v3.1.0 | QtGui Windows graphics resource management. |
| GIF, ICO, ICNS, TGA, WBMP | Qt 6.12.1 source | Qt format handlers and their deployed plugins. GIF is Qt's own decoder. |
| SVG | QtSVG 6.12.1 source | Deployed SVG image and icon plugins. |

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
bundled 15.1.0. The release reports faster shaping and fixes for crashes,
hangs, and high memory consumption with malformed fonts. An external
HarfBuzz 15.2.0 recipe exists in Conan Center, but that alone does not
establish identical Qt build features or justify changing the deployed
dependency graph. [libpng releases](https://www.libpng.org/pub/png/libpng.html), [libjpeg-turbo releases](https://github.com/libjpeg-turbo/libjpeg-turbo/releases), [FreeType releases](https://freetype.org/), [HarfBuzz releases](https://github.com/harfbuzz/harfbuzz/releases), [WebP downloads](https://developers.google.com/speed/webp/docs/precompiled), [libtiff releases](https://libtiff.gitlab.io/libtiff/releases/index.html)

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

## Reused verification

Stage 4 used MSVC 19.52.37029, linker 14.52.37029, and Windows SDK
10.0.28000.2957. Its Qt tests passed 10 QtBase, 2 Windows platform,
5 QtSVG, and 5 Qt Image Formats cases. These include image reading and
writing, animation, TIFF, WebP, SVG, regular expressions, SSL, and font
metrics. The full Chatterino suite passed 795 of 795 tests with no skips,
including all 12 TLS preference cases. EventSub Python passed 6 of 6.
The portable application started and shut down, and its local TLS
WebSocket check passed. Its standalone package has no missing DLL imports.

The existing audit covered 34 deployed images, 5,645 native objects and
archives, and 2,502 compiled commands. Chatterino and the 22 Qt images
have CFG instrumentation, EH continuation metadata, CET compatibility,
ASLR, high-entropy ASLR, and DEP. Windows reported active CFG and user
shadow stacks. The embedded executable manifest contains one Segment
Heap setting. OpenSSL retains its documented component-specific CFG and
EHCONT exceptions. This stage reuses those exact binaries and therefore
has the same image decoding, startup, memory, and deployment-size baseline.
No new measurements or Stage 5 build were required by the unchanged
dependency graph. The verified executable is at
`dist/master-hardened-submodules/chatterino.exe`, SHA-256
`61F6E4185EF380760DB90746D0D4C9F8784648B009F5E42AB08A9211A93BCD78`.
Matching private symbols are at `symbols/master-hardened-submodules`.

The Stage 4 Qt and application test logs are under
`logs/msvc-14.52/qt-6.12.1/` and
`build/submodules-stage/logs/master-hardened-submodules/`. No claim is
made about malicious-image exploit reproduction, every possible font,
physical display rendering, or a full vcpkg GUI compilation in Stage 5.
