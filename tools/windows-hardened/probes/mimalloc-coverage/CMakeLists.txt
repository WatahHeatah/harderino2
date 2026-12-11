cmake_minimum_required(VERSION 3.24)
project(mimalloc_coverage LANGUAGES CXX)
find_package(Qt6 REQUIRED COMPONENTS Core Gui Network Widgets Svg)
find_package(OpenSSL REQUIRED)

add_library(coverage-dll SHARED coverage-dll.cpp)
target_compile_features(coverage-dll PRIVATE cxx_std_17)

add_executable(coverage-probe coverage-probe.cpp)
target_compile_features(coverage-probe PRIVATE cxx_std_17)
target_compile_definitions(coverage-probe PRIVATE IRC_NAMESPACE=Communi IRC_STATIC)
target_include_directories(coverage-probe PRIVATE "${MIMALLOC_ROOT}/include" "${CHATTERINO_ROOT}/lib/lua/src"
    "${LIBCOMMUNI_ROOT}/include/IrcCore" "${LIBCOMMUNI_ROOT}/include/IrcModel"
    "${LIBCOMMUNI_ROOT}/include/IrcUtil")
target_link_libraries(coverage-probe PRIVATE
    "${MIMALLOC_ROOT}/lib/mimalloc-secure.dll.lib"
    coverage-dll Qt6::Core Qt6::Gui Qt6::Network Qt6::Widgets Qt6::Svg
    OpenSSL::SSL OpenSSL::Crypto "${CHATTERINO_BUILD}/lib/lua/lua.lib"
    "${CHATTERINO_BUILD}/lib/libcommuni/src/core/Core.lib"
    "${CHATTERINO_BUILD}/lib/libcommuni/src/model/Model.lib"
    "${CHATTERINO_BUILD}/lib/libcommuni/src/util/Util.lib")

add_executable(allocator-workload allocator-workload.cpp)
target_link_libraries(allocator-workload PRIVATE Qt6::Core Qt6::Gui)
add_executable(allocator-workload-mi allocator-workload.cpp)
target_include_directories(allocator-workload-mi PRIVATE "${MIMALLOC_ROOT}/include")
target_compile_definitions(allocator-workload-mi PRIVATE USE_MIMALLOC=1)
target_link_libraries(allocator-workload-mi PRIVATE
    "${MIMALLOC_ROOT}/lib/mimalloc-secure.dll.lib" Qt6::Core Qt6::Gui)
