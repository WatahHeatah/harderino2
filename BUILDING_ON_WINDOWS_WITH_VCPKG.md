# Building on Windows with vcpkg

The manifest uses Qt Base 6.12.0#1, Qt SVG and Qt Image Formats 6.12.0, and
OpenSSL 3.5.10 LTS. The scoped registry in `vcpkg-configuration.json` pins these
ports to `d7174ea7ca8398c3aa270ce7d8e48470913fd71b` and leaves other ports on the
default baseline. Qt Base's OpenSSL feature supplies OpenSSL. FreeType
preserves the existing Windows feature set, and the Windows-only
`windeployqt` feature supplies the tool required by CMake's install step.

Allow more than 30 GB of free space. Install Git, Visual Studio with
**Desktop development with C++**, CMake, Ninja, and
[vcpkg](https://learn.microsoft.com/en-us/vcpkg/get_started/get-started).
Use an x64 Developer PowerShell and make sure `cmake` and `ninja` are on PATH.
The vcpkg bundled with Visual Studio can also be used.

## Build and install

Clone Chatterino with its submodules. From the checkout, point `VCPKG_ROOT` at
the vcpkg installation. These commands use a separate Release build directory
and enable the manifest's test and benchmark features.

```powershell
$env:VCPKG_ROOT = 'path-to-vcpkg'
$env:VCPKG_FORCE_SYSTEM_BINARIES = '1'
cmake -S . -B build-vcpkg -G Ninja -DCMAKE_BUILD_TYPE=Release `
  "-DCMAKE_TOOLCHAIN_FILE=$env:VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" `
  -DVCPKG_TARGET_TRIPLET=x64-windows -DVCPKG_HOST_TRIPLET=x64-windows `
  -DBUILD_TESTS=ON -DBUILD_BENCHMARKS=ON
cmake --build build-vcpkg --parallel 6
$env:Path = "$PWD/build-vcpkg/vcpkg_installed/x64-windows/bin;$env:Path"
cmake --install build-vcpkg --config Release --prefix dist-vcpkg
```

The pinned benchmark 1.9.4 port passes `-Werror=old-style-cast` to CMake.
vcpkg's downloaded CMake 4.4.3 rejects that warning category during
configuration. Use Visual Studio's CMake 4.3.1-msvc1 for this build and set
[`VCPKG_FORCE_SYSTEM_BINARIES`](https://learn.microsoft.com/en-us/vcpkg/users/config-environment#vcpkg_force_system_binaries)
before configuring so that vcpkg uses the same CMake on PATH for the ports.

Start the local fixtures from [the test guide](tests/README.md). The Windows
verification used httpbox on loopback port 9051 and the PubSub test server on
loopback ports 9050 (WSS) and 9052 (WS).

```powershell
$env:CHATTERINO_TEST_HTTPBOX_ADDR = '127.0.0.1:9051'
$env:CHATTERINO_TEST_PUBSUB_WSS_ADDR = '127.0.0.1:9050'
$env:CHATTERINO_TEST_PUBSUB_WS_ADDR = '127.0.0.1:9052'
$env:QT_PLUGIN_PATH = "$PWD/build-vcpkg/vcpkg_installed/x64-windows/Qt6/plugins"
$env:QT_QPA_PLATFORM = 'minimal'
$env:QT_TLS_BACKEND = 'openssl'
ctest --test-dir build-vcpkg -C Release --output-on-failure
```

Run the EventSub Python tests from `lib/twitch-eventsub-ws/ast` with the
dependencies in `requirements.txt` and `requirements-dev.txt`, and with a
compatible libclang available.

## Verified configuration

The Windows x64 Release build compiled all 86 manifest packages, Chatterino,
the test executables, and both benchmark targets. Verification used MSVC
19.52.37029.0, CMake 4.3.1-msvc1, Ninja 1.13.2, and vcpkg 2026-09-26
(`51bf87ca`). The manifest supplied Boost.JSON 1.88.0, GoogleTest 1.17.0, and
benchmark 1.9.4. EventSub links vcpkg's compiled Boost.JSON library in this
configuration.

All 789 CTests passed, including eight TLS cases with no skips. All six
EventSub Python tests passed with Python 3.12.10 and libclang 21.1.8. The
application launched in a fresh portable directory with a Windows-only PATH,
loaded the packaged Qt 6.12.0 OpenSSL backend and OpenSSL 3.5.10 DLLs, and
passed the import audit for all 48 deployed executables and DLLs. The smoke
package included the Visual C++ runtime files via `.CI/deploy-crt.ps1`.
