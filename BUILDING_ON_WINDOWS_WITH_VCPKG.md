# Building on Windows with vcpkg

This will require more than 30 GB of free space on your hard drive.

The scoped registries in [vcpkg-configuration.json](vcpkg-configuration.json) select
Qt 6.12.0 LTS (Qt Base 6.12.0#1, Qt SVG and Qt Image Formats 6.12.0) and
OpenSSL 3.5.10 LTS, plus Boost 1.92.0, Hunspell 1.7.5 and zlib 1.4. Hunspell 1.7.5
is the newest Hunspell port at the selected registry revision. Other ports use
the default baseline.

## Prerequisites

1. Install [Visual Studio](https://visualstudio.microsoft.com/) with "Desktop development with C++"
1. Install [CMake](https://cmake.org/)
1. Install [git](https://git-scm.com/)
1. Install [vcpkg](https://vcpkg.io/)

   ```shell
   git clone https://github.com/Microsoft/vcpkg.git
   cd vcpkg
   .\bootstrap-vcpkg.bat
   .\vcpkg integrate install
   .\vcpkg integrate powershell
   cd ..
   ```

1. Configure the environment variables for vcpkg.\
    Check [this document](https://gist.github.com/mitchmindtree/92c8e37fa80c8dddee5b94fc88d1288b#setting-an-environment-variable-on-windows) for more information for how to set environment variables on Windows.
   - Ensure your dependencies are built as 64-bit\
     e.g. `setx VCPKG_DEFAULT_TRIPLET x64-windows`\
     See [documentation about Triplets](https://learn.microsoft.com/en-gb/vcpkg/users/triplets)
   - Set VCPKG_ROOT to the vcpkg path\
     e.g. `setx VCPKG_ROOT "<path to vcpkg>"`\
     See [VCPKG_ROOT documentation](https://learn.microsoft.com/en-gb/vcpkg/users/config-environment#vcpkg_root)
   - Append the vcpkg directory to your user `Path` in Windows Environment Variables.
   - For more configurations, see <https://learn.microsoft.com/en-gb/vcpkg/users/config-environment>
1. You may need to restart your computer to ensure all your environment variables and what-not are loaded everywhere.

## Building

1. Clone
   ```shell
   git clone --recurse-submodules https://github.com/Chatterino/chatterino2.git
   ```
1. Install dependencies
   ```powershell
   cd .\chatterino2\
   vcpkg install
   ```
1. Build

   ```powershell
   cmake -B build -DCMAKE_TOOLCHAIN_FILE="$Env:VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" -DVCPKG_INSTALLED_DIR="$PWD/vcpkg_installed"
   cd build
   cmake --build . --parallel <threads> --config Release
   ```

   When using CMD, use `-DCMAKE_TOOLCHAIN_FILE=%VCPKG_ROOT%/scripts/buildsystems/vcpkg.cmake` to specify the toolchain and `-DVCPKG_INSTALLED_DIR="%CD%/vcpkg_installed"` to reuse the installed dependencies.
   To build with plugins add `-DCHATTERINO_PLUGINS=ON` to `cmake -B build` command.

   If building the optional benchmarks (`-DBUILD_BENCHMARKS=ON`), put Visual
   Studio's CMake 4.3.1-msvc1 and Ninja on your `Path` and set
   [`$Env:VCPKG_FORCE_SYSTEM_BINARIES = '1'`](https://learn.microsoft.com/en-gb/vcpkg/users/config-environment#vcpkg_force_system_binaries)
   before configuring. The benchmark port's `-Werror=old-style-cast` flag is
   rejected by the CMake 4.4.3 downloaded by vcpkg.

1. Deploy and run. The manifest installs Qt's `windeployqt` tool. From the
   `build` directory, put the vcpkg runtime DLLs on `Path` for deployment.

   ```powershell
   $Env:Path = "$PWD/../vcpkg_installed/x64-windows/bin;$Env:Path"
   cmake --install . --config Release --prefix .\dist
   .\dist\chatterino.exe
   ```

   The target machine also needs the
   [Visual C++ Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist).
