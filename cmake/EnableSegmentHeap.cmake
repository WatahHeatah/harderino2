# SPDX-FileCopyrightText: 2026 Contributors to Chatterino <https://chatterino.com>
#
# SPDX-License-Identifier: CC0-1.0

option(CHATTERINO_REQUIRE_SEGMENT_HEAP "Require Segment Heap for the Windows application" OFF)

set(segment_heap_path "$ENV{VSINSTALLDIR}Common7/IDE/CommonExtensions/Microsoft/CMake/cmake/Microsoft/SegmentHeap.cmake")
if(NOT DEFINED ENV{VSINSTALLDIR})
    message(STATUS "Missing VSINSTALLDIR environment variable - skipping Visual Studio Segment Heap setup.")
elseif(NOT EXISTS "${segment_heap_path}")
    message(STATUS "Missing '${segment_heap_path}' - skipping Visual Studio Segment Heap setup.")
else()
    message(STATUS "Including segment heap script from '${segment_heap_path}'.")
    include("${segment_heap_path}")
endif()

if(CHATTERINO_REQUIRE_SEGMENT_HEAP)
    function(chatterino_require_segment_heap)
        if(TARGET chatterino)
            get_target_property(app_sources chatterino SOURCES)
            if(NOT VS_SEGMENT_HEAP_MANIFEST_FILE IN_LIST app_sources)
                target_sources(chatterino PRIVATE "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/SegmentHeap.manifest")
            endif()
        endif()
    endfunction()

    # Check after Visual Studio's deferred target scan has run.
    cmake_language(DEFER CALL chatterino_require_segment_heap)
endif()
