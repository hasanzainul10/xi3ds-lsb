cmake_minimum_required(VERSION 3.27)

# Modules are included by their folder, e.g. include(settings/PreProject).
# cmake/find is also listed on its own because find_package() only looks for Find<Name>.cmake at the top of each path.
set(CMAKE_MODULE_PATH
    ${CMAKE_CURRENT_SOURCE_DIR}/cmake
    ${CMAKE_CURRENT_SOURCE_DIR}/cmake/find
)

include(settings/PreProject)

project(server C CXX)

include(tools/Cache)

include(settings/BuildSettings)
include(settings/CompilerSettings)
include(settings/LinkerSettings)

include(tools/Sanitizers)
include(tools/Valgrind)

include(project/Git)
include(project/Modules)
include(project/Targets)

include(project/ConfigureReport)

include(project/CPMCache)
include(project/CPM)
include(find/BundledLibrary)

find_package(Python 3 REQUIRED)
message(STATUS "Python_EXECUTABLE: ${Python_EXECUTABLE}")
message(STATUS "Python_VERSION: ${Python_VERSION}")

# The lite server is for small devices such as the 3DS: it loads data
# when first used instead of all at start.
option(XI_LITE "Build the lite server." OFF)
if(XI_LITE)
    add_compile_definitions(XI_LITE)
endif()
message(STATUS "XI_LITE: ${XI_LITE}")

# The module list, under modules/, that is built in and loaded at run time.
# The 3DS's is init_3ds.txt.
set(XI_MODULES_INIT "init.txt" CACHE STRING "The module list under modules/.")
add_compile_definitions(XI_MODULES_INIT="./modules/${XI_MODULES_INIT}")
message(STATUS "XI_MODULES_INIT: ${XI_MODULES_INIT}")

# SQLite in place of MariaDB, for the lite server. It defines the mariadbclient
# target that ext/ links.
option(XI_SQLITE "Use SQLite instead of MariaDB." OFF)
message(STATUS "XI_SQLITE: ${XI_SQLITE}")

# Bundled under ext/ on Windows, from the system elsewhere. Each defines a target, see ext/.
if(XI_SQLITE)
    add_compile_definitions(XI_SQLITE)
    include(SQLite)
else()
    find_package(MariaDB REQUIRED)
endif()
# The 3DS build (devkitARM) is one process with no ZeroMQ, OpenSSL or bfd.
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
    # inproc has the stand-in zmq.hpp.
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
    # The server shares 124 MB with the game, and its code is most of what
    # the game cannot use. Built for size, the code leaves more heap. This
    # comes after the build type's -O2, so it wins.
    add_compile_options(-Os -fdata-sections)
    add_library(xi3ds_compat STATIC ${CMAKE_SOURCE_DIR}/src/common/compat3ds/compat3ds.c
        ${CMAKE_SOURCE_DIR}/src/common/compat3ds/memnet.c)
    # ext/ links these names. They are empty here, except LuaJIT.
    add_library(zeromq INTERFACE)
    add_library(libcrypto INTERFACE)
    add_library(libssl INTERFACE)
    add_library(luajit INTERFACE)
    target_link_libraries(luajit INTERFACE ${XI_3DS_DEPS}/lib/libluajit-5.1.a)
    target_include_directories(luajit SYSTEM INTERFACE ${XI_3DS_DEPS}/include)
else()
    find_package(ZeroMQ REQUIRED)
    find_package(LuaJIT REQUIRED)
    find_package(OpenSSLlibcrypto REQUIRED)
    find_package(OpenSSLlibssl REQUIRED)
endif()

include(tools/Tracy)
add_subdirectory(ext)

# After add_subdirectory(ext) so third-party targets never inherit CMAKE_CXX_CLANG_TIDY.
# Dependencies pulled in later have to be wrapped in suspend_clang_tidy()/resume_clang_tidy().
include(tools/ClangTidy)
include(tools/ClangFormat)
include(tools/Fuzzing)

include(project/Codegen)

enable_testing()
add_subdirectory(src)
