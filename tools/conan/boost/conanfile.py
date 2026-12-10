from os import path

from conan import ConanFile
from conan.errors import ConanInvalidConfiguration
from conan.tools.files import copy, download, unzip


class BoostHeaders(ConanFile):
    name = "boost"
    version = "1.92.0"
    license = "BSL-1.0"
    package_type = "header-library"
    options = {"header_only": [True, False]}
    default_options = {"header_only": True}
    no_copy_source = True

    def validate(self):
        if not self.options.header_only:
            raise ConanInvalidConfiguration("This recipe packages Boost headers only.")

    def source(self):
        archive = "boost_1_92_0.tar.bz2"
        download(
            self,
            url=f"https://archives.boost.io/release/1.92.0/source/{archive}",
            filename=archive,
            sha256="5c1d40cb8e19adbf740a4ec2da35b3e58f3f5804b1dce44deb53df72193cbc6c",
        )
        # The complete release contains documentation paths beyond Windows MAX_PATH.
        unzip(self, archive, pattern="boost_1_92_0/boost/*", strip_root=True)
        unzip(self, archive, pattern="boost_1_92_0/LICENSE_1_0.txt", strip_root=True)

    def package(self):
        copy(self, "LICENSE_1_0.txt", self.source_folder,
             path.join(self.package_folder, "licenses"))
        copy(self, "*", path.join(self.source_folder, "boost"),
             path.join(self.package_folder, "include", "boost"))

    def package_id(self):
        self.info.clear()

    def package_info(self):
        self.cpp_info.set_property("cmake_file_name", "Boost")
        self.cpp_info.components["headers"].set_property("cmake_target_name", "Boost::headers")
        self.cpp_info.components["headers"].set_property("cmake_target_aliases", ["Boost::boost"])
        self.cpp_info.components["headers"].defines = ["BOOST_ALL_NO_LIB"]
