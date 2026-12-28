# Configure HiGHS 1.16.1 with -DCMAKE_PROJECT_HIGHS_INCLUDE=<this file>.
# Limit this dedicated Windows DLL to the public C API. HiGHS enables
# WINDOWS_EXPORT_ALL_SYMBOLS after project(), so adjust the final target.
if(CMAKE_VERSION VERSION_LESS 3.19)
    message(FATAL_ERROR "Windows C API builds need CMake 3.19 or later")
endif()

function(highsd_export_c_api)
    if(NOT MSVC OR NOT BUILD_SHARED_LIBS OR NOT TARGET highs)
        message(FATAL_ERROR "Expected a shared MSVC HiGHS build")
    endif()

    set(header "${PROJECT_SOURCE_DIR}/highs/interfaces/highs_c_api.h")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${header}")
    file(STRINGS "${header}" declarations
        REGEX "^[A-Za-z][A-Za-z *]+ Highs_[A-Za-z0-9_]+\\(")
    set(exports "")
    foreach(line IN LISTS declarations)
        string(REGEX MATCH "Highs_[A-Za-z0-9_]+" name "${line}")
        list(APPEND exports "${name}")
    endforeach()
    list(REMOVE_DUPLICATES exports)
    list(LENGTH exports count)
    if(NOT PROJECT_VERSION VERSION_EQUAL "1.16.1" OR NOT count EQUAL 183)
        message(FATAL_ERROR "Review the Windows export list for HiGHS ${PROJECT_VERSION} (${count} functions)")
    endif()

    list(JOIN exports "\n" names)
    set(def "${PROJECT_BINARY_DIR}/highsd-exports.def")
    file(CONFIGURE OUTPUT "${def}" CONTENT "EXPORTS\n@names@\n" @ONLY)
    set_target_properties(highs PROPERTIES WINDOWS_EXPORT_ALL_SYMBOLS OFF)
    target_sources(highs PRIVATE "${def}")
endfunction()

cmake_language(DEFER CALL highsd_export_c_api)
