# Hardened Windows Release LTO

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
