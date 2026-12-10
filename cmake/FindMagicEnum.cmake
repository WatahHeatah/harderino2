include(FindPackageHandleStandardArgs)

find_path(MagicEnum_INCLUDE_DIR magic_enum/magic_enum.hpp HINTS ${CMAKE_SOURCE_DIR}/lib/magic_enum/include)

find_package_handle_standard_args(MagicEnum DEFAULT_MSG MagicEnum_INCLUDE_DIR)

if (MagicEnum_FOUND)
    add_library(MagicEnum INTERFACE IMPORTED)
    set_target_properties(MagicEnum PROPERTIES
        INTERFACE_INCLUDE_DIRECTORIES "${MagicEnum_INCLUDE_DIR}"
        # Preserve flag reflection and the Lua enum table layout from 0.9.
        INTERFACE_COMPILE_DEFINITIONS MAGIC_ENUM_NO_NAMED_ZERO_IN_FLAGS
        )
endif ()

mark_as_advanced(MagicEnum_INCLUDE_DIR)
