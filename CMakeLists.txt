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
find_package(ZeroMQ REQUIRED)
find_package(LuaJIT REQUIRED)
find_package(OpenSSLlibcrypto REQUIRED)
find_package(OpenSSLlibssl REQUIRED)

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
