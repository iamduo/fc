cmake_minimum_required(VERSION 3.22.1)
project(filmcomputer_jni LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

get_filename_component(FC_REPO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../.." ABSOLUTE)
set(FC_CORE_DIR "${FC_REPO_ROOT}/native/iPad/Core")
set(FC_LIBRAW_DIR "${FC_REPO_ROOT}/.work/ipad/LibRaw-0.22.2")

if(NOT EXISTS "${FC_LIBRAW_DIR}/src")
    message(FATAL_ERROR "LibRaw-0.22.2 not found at ${FC_LIBRAW_DIR}. Run 'bash android/prepare.sh' first.")
endif()

# Collect LibRaw sources matching native/iPad/project.yml (excluding *_ph.cpp).
file(GLOB_RECURSE LIBRAW_SOURCES "${FC_LIBRAW_DIR}/src/*.cpp")
list(FILTER LIBRAW_SOURCES EXCLUDE REGEX ".*_ph\\.cpp$")

add_library(libraw_static STATIC ${LIBRAW_SOURCES})
target_include_directories(libraw_static PUBLIC "${FC_LIBRAW_DIR}")
target_compile_definitions(libraw_static PUBLIC USE_ZLIB)
target_compile_options(libraw_static PRIVATE -w -O3 -fno-math-errno)

add_library(filmcomputer_jni SHARED
    "${FC_CORE_DIR}/Input.cpp"
    "${FC_CORE_DIR}/Render.cpp"
    "${FC_CORE_DIR}/Scan.cpp"
    "${FC_CORE_DIR}/Lab.cpp"
    "${CMAKE_CURRENT_SOURCE_DIR}/fc_image_io.cpp"
    "${CMAKE_CURRENT_SOURCE_DIR}/fc_jni.cpp"
)

target_include_directories(filmcomputer_jni PRIVATE
    "${FC_CORE_DIR}"
    "${FC_REPO_ROOT}/filmcomputer"
    "${FC_LIBRAW_DIR}"
    "${CMAKE_CURRENT_SOURCE_DIR}"
)

target_compile_definitions(filmcomputer_jni PRIVATE USE_ZLIB)
target_compile_options(filmcomputer_jni PRIVATE -O3 -fno-math-errno)

find_library(log-lib log)
find_library(jnigraphics-lib jnigraphics)
find_library(z-lib z)

target_link_libraries(filmcomputer_jni PRIVATE
    libraw_static
    ${jnigraphics-lib}
    ${log-lib}
    ${z-lib}
)
