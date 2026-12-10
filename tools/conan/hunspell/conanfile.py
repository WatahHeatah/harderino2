from os import path

from conan import ConanFile
from conan.tools.cmake import CMake, CMakeToolchain, cmake_layout
from conan.tools.files import copy, get


class Hunspell(ConanFile):
    name = "hunspell"
    version = "1.7.6"
    license = "LGPL-2.1-or-later OR MPL-1.1 OR GPL-2.0-or-later"
    package_type = "library"
    settings = "os", "compiler", "arch", "build_type"
    options = {"shared": [True, False], "fPIC": [True, False]}
    default_options = {"shared": False, "fPIC": True}
    exports_sources = "patches/*"

    def config_options(self):
        if self.settings.os == "Windows":
            del self.options.fPIC

    def configure(self):
        if self.options.shared:
            self.options.rm_safe("fPIC")

    def layout(self):
        cmake_layout(self, src_folder="src")

    def source(self):
        get(
            self,
            url="https://github.com/hunspell/hunspell/releases/download/v1.7.6/hunspell-1.7.6.tar.gz",
            sha256="9c650ace31d4d8cc1da925a9507c3de1d50f1a54857af2f72429f517d5d53467",
            strip_root=True,
        )

    def generate(self):
        CMakeToolchain(self).generate()

    def build(self):
        if self.settings.compiler == "msvc":
            patch = path.join(path.dirname(self.source_folder),
                              "patches", "1.7.6-msvc-sdl-bounded-copy.patch")
            self.run(f'git apply --check --whitespace=error "{patch}"', cwd=self.source_folder)
            self.run(f'git apply --whitespace=error "{patch}"', cwd=self.source_folder)
        cmake = CMake(self)
        cmake.configure()
        cmake.build()

    def package(self):
        CMake(self).install()
        copy(self, "COPYING*", self.source_folder,
             path.join(self.package_folder, "licenses"))

    def package_info(self):
        self.cpp_info.libs = ["hunspell-1.7"]
        self.cpp_info.includedirs = ["include", "include/hunspell"]
        if not self.options.shared:
            self.cpp_info.defines = ["HUNSPELL_STATIC"]
