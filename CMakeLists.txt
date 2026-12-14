cmake_minimum_required(VERSION 3.25)

# https://cmake.org/cmake/help/latest/variable/CMAKE_MSVC_DEBUG_INFORMATION_FORMAT.html
cmake_policy(SET CMP0141 NEW)
set(CMAKE_MSVC_DEBUG_INFORMATION_FORMAT Embedded)

project(server C CXX)

# https://cmake.org/cmake/help/latest/policy/CMP0069.html
cmake_policy(SET CMP0069 NEW)
set(CMAKE_POLICY_DEFAULT_CMP0069 NEW)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(LINKER_LANGUAGE CXX)
set(USE_FOLDERS ON)

# Generate compile_commands.json to make it easier to work with clang based tools
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

set(CMAKE_MODULE_PATH ${CMAKE_CURRENT_SOURCE_DIR}/cmake)
include(Cache)
include(CPM)
include(Platform)
# The 3DS build (XI_3DS, below) goes without LTO: its objects made the 3DS
# client's link crash (lto1 on Windows). This comes before the settings that
# read ENABLE_IPO.
if(XI_3DS)
    set(ENABLE_IPO OFF CACHE BOOL "" FORCE)
endif()
include(StandardProjectSettings)
include(CompilerWarnings)
include(Sanitizers)
include(Valgrind)
include(Git)

message(STATUS "CMAKE_VERSION: ${CMAKE_VERSION}")
message(STATUS "CMAKE_C_COMPILER: ${CMAKE_C_COMPILER}")
message(STATUS "CMAKE_CXX_COMPILER: ${CMAKE_CXX_COMPILER}")
message(STATUS "CMAKE_CXX_COMPILER_ID: ${CMAKE_CXX_COMPILER_ID}")
message(STATUS "CMAKE_CXX_COMPILER_VERSION: ${CMAKE_CXX_COMPILER_VERSION}")
message(STATUS "CMAKE_CXX_STANDARD: ${CMAKE_CXX_STANDARD}")
message(STATUS "CMAKE_GENERATOR: ${CMAKE_GENERATOR}")
message(STATUS "CMAKE_GENERATOR_PLATFORM: ${CMAKE_GENERATOR_PLATFORM}")
message(STATUS "CMAKE_BUILD_TYPE: ${CMAKE_BUILD_TYPE}")
string(TOUPPER "${CMAKE_BUILD_TYPE}" CMAKE_BUILD_TYPE_UPPER)
message(STATUS "CMAKE_C_FLAGS: ${CMAKE_C_FLAGS}")
message(STATUS "CMAKE_CXX_FLAGS: ${CMAKE_CXX_FLAGS}")
if ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "DEBUG")
    message(STATUS "CMAKE_CXX_FLAGS_DEBUG: ${CMAKE_CXX_FLAGS_DEBUG}")
elseif ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "MINSIZEREL")
    message(STATUS "CMAKE_CXX_FLAGS_MINSIZEREL: ${CMAKE_CXX_FLAGS_MINSIZEREL}")
elseif ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "RELEASE")
    message(STATUS "CMAKE_CXX_FLAGS_RELEASE: ${CMAKE_CXX_FLAGS_RELEASE}")
elseif ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "RELWITHDEBINFO")
    message(STATUS "CMAKE_CXX_FLAGS_RELWITHDEBINFO: ${CMAKE_CXX_FLAGS_RELWITHDEBINFO}")
elseif ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "ASAN")
    message(STATUS "CMAKE_CXX_FLAGS_ASAN: ${CMAKE_CXX_FLAGS_ASAN}")
elseif ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "UBSAN")
    message(STATUS "CMAKE_CXX_FLAGS_UBSAN: ${CMAKE_CXX_FLAGS_UBSAN}")
elseif ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "TSAN")
    message(STATUS "CMAKE_CXX_FLAGS_TSAN: ${CMAKE_CXX_FLAGS_TSAN}")
elseif ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "MSAN")
    message(STATUS "CMAKE_CXX_FLAGS_MSAN: ${CMAKE_CXX_FLAGS_MSAN}")
elseif ("${CMAKE_BUILD_TYPE_UPPER}" STREQUAL "LSAN")
    message(STATUS "CMAKE_CXX_FLAGS_LSAN: ${CMAKE_CXX_FLAGS_LSAN}")
else()
    message(FATAL_ERROR "Did not recognise CMAKE_BUILD_TYPE ${CMAKE_BUILD_TYPE} to print out compiler flags.")
endif()
message(STATUS "CMAKE_EXE_LINKER_FLAGS: ${CMAKE_EXE_LINKER_FLAGS}")

# set(CMAKE_VERBOSE_MAKEFILE ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Find Threads (pthread)
set(THREADS_PREFER_PTHREAD_FLAG ON)
find_package(Threads REQUIRED)
link_libraries(${CMAKE_THREAD_LIBS_INIT})

# Find Python (defines ${Python_EXECUTABLE})
find_package(Python REQUIRED)
message(STATUS "Python_EXECUTABLE: ${Python_EXECUTABLE}")
message(STATUS "Python_VERSION: ${Python_VERSION}")
if(NOT ${Python_VERSION_MAJOR} EQUAL 3)
    message(FATAL_ERROR "Python 3 is required")
endif()

# The 3DS build (devkitARM) is one process with no ZMQ, OpenSSL or bfd.
# XI_3DS_DEPS holds what 3ds/build_luajit.sh makes.
option(XI_3DS "Build for the Nintendo 3DS." OFF)
message(STATUS "XI_3DS: ${XI_3DS}")
if(XI_3DS)
    set(XI_3DS_DEPS "" CACHE PATH "The 3DS builds of the dependencies")
    # newlib declares POSIX calls (strnlen, fileno) only with _GNU_SOURCE.
    # linux__ is the one Linux name alpaca accepts that nothing else reads:
    # it picks plain __builtin_prefetch and <sys/param.h>, which newlib has.
    # asio uses select() with no epoll or eventfd.
    add_compile_definitions(XI_3DS _GNU_SOURCE linux__
        ASIO_DISABLE_EPOLL ASIO_DISABLE_EVENTFD ASIO_DISABLE_SERIAL_PORT ASIO_DISABLE_LOCAL_SOCKETS)
    include_directories(SYSTEM ${CMAKE_SOURCE_DIR}/src/common/inproc)
    include_directories(SYSTEM ${CMAKE_SOURCE_DIR}/src/common/compat3ds)
    # newlib makes int32_t a long; the code mixes it with int (std::max,
    # std::clamp, alpaca's type lists), as int32_t is int on x86. Both are
    # 32 bits with the same calling convention on ARM, so int32_t is int here.
    add_compile_options(
        -U__INT32_TYPE__ -D__INT32_TYPE__=int
        -U__UINT32_TYPE__ "-D__UINT32_TYPE__=unsigned int"
        -U__INT_LEAST32_TYPE__ -D__INT_LEAST32_TYPE__=int
        -U__UINT_LEAST32_TYPE__ "-D__UINT_LEAST32_TYPE__=unsigned int"
        "$<$<COMPILE_LANGUAGE:C,CXX>:SHELL:-include ${CMAKE_SOURCE_DIR}/src/common/compat3ds/xi3ds_compat.h>")
    # libctru has static thread-local storage only (no __tls_get_addr).
    # char is signed, as on x86, where the code is written and tested: on
    # ARM it is unsigned, and the zone packets' checksums failed.
    add_compile_options(-ftls-model=local-exec -fsigned-char)
    add_library(xi3ds_compat STATIC ${CMAKE_SOURCE_DIR}/src/common/compat3ds/compat3ds.c
        ${CMAKE_SOURCE_DIR}/src/common/compat3ds/memnet.c)
    link_libraries(${XI_3DS_DEPS}/lib/libluajit-5.1.a)
    include_directories(SYSTEM ${XI_3DS_DEPS}/include)
else()
    # Find ZMQ
    find_package(ZeroMQ REQUIRED)

    # Find LuaJIT
    find_package(LuaJIT REQUIRED)

    # Find OpenSSL libcrypto
    find_package(OpenSSLlibcrypto REQUIRED)

    # Find OpenSSL libssl
    find_package(OpenSSLlibssl REQUIRED)

    if(UNIX AND NOT APPLE)
        find_package(Binutils REQUIRED)
    endif()
endif()

# SQLite in place of MariaDB, for the lite server.
option(XI_SQLITE "Use SQLite instead of MariaDB." OFF)
message(STATUS "XI_SQLITE: ${XI_SQLITE}")
if(XI_SQLITE)
    add_compile_definitions(XI_SQLITE)
    include(SQLite)
else()
    # Find MariaDB
    find_package(MariaDB REQUIRED)
    find_package(MariaDBCPP REQUIRED)
endif()

# Link this 'library' to set the c++ standard / compile-time options requested
add_library(project_options INTERFACE)
target_compile_features(project_options INTERFACE cxx_std_17)

# Link this 'library' to use the warnings specified in CompilerWarnings.cmake
add_library(project_warnings INTERFACE)
set_project_warnings(project_warnings)

# Globally define SOL_ALL_SAFETIES_ON so sol can be included anywhere
# If SOL_NO_CHECK_NUMBER_PRECISION is defined, turns off number precision and integer
# precision fitting when pushing numbers into sol
# RC_FAST_MATH informs recastnavigation to not try to use infinity because we use -ffast-math
# add_compile_definitions() comes with CMake 3.12
add_definitions(
    -DSOL_ALL_SAFETIES_ON=1
    -DSOL_NO_CHECK_NUMBER_PRECISION=1
    -DSOL_DEFAULT_PASS_ON_ERROR=1
    -DSOL_PRINT_ERRORS=0
    -DRC_FAST_MATH=1
    -DSPDLOG_ACTIVE_LEVEL=SPDLOG_LEVEL_DEBUG
)

# For external libs
set(CMAKE_WARN_DEPRECATED OFF CACHE BOOL "" FORCE)

option(PCH_ENABLE "Enable precompiled headers." ON)

# The lite server is for small devices such as the 3DS: it loads data
# when first used instead of all at start.
option(XI_LITE "Build the lite server." OFF)
if(XI_LITE)
    add_compile_definitions(XI_LITE)
endif()
message(STATUS "XI_LITE: ${XI_LITE}")
message(STATUS "PCH_ENABLE: ${PCH_ENABLE}")

# Tracy flags
option(TRACY_ENABLE "Enable Tracy profiling." OFF)
if(ENABLE_TRACY OR TRACY_ENABLED OR TRACY) # Also handle close flags
    set(TRACY_ENABLE ON)
endif()
message(STATUS "TRACY_ENABLE: ${TRACY_ENABLE}")

add_subdirectory(ext)

include(ClangTidy)
include(Fuzzing)

message(STATUS "Configuring src/common/version.cpp")
configure_file(${CMAKE_SOURCE_DIR}/src/common/version.cpp.in
               ${CMAKE_SOURCE_DIR}/src/common/version.cpp)

# Generate IPC stubs
set_property(
    DIRECTORY
    APPEND
    PROPERTY CMAKE_CONFIGURE_DEPENDS ${CMAKE_SOURCE_DIR}/tools/generate_ipc_stubs.py
)
message(STATUS "Generating IPC stubs")
message(STATUS "Calling: ${Python_EXECUTABLE} ${CMAKE_SOURCE_DIR}/tools/generate_ipc_stubs.py ${CMAKE_BINARY_DIR}")
execute_process(
    COMMAND ${Python_EXECUTABLE} ${CMAKE_SOURCE_DIR}/tools/generate_ipc_stubs.py ${CMAKE_BINARY_DIR}
    WORKING_DIRECTORY ${CMAKE_SOURCE_DIR}
    RESULT_VARIABLE IPC_EXIT_CODE
)
if (NOT IPC_EXIT_CODE EQUAL 0)
    message(FATAL_ERROR "Failed to generate IPC stubs")
endif()

include_directories(${CMAKE_BINARY_DIR}/generated) # Globally include the build/generated directory

add_subdirectory(src)
