# SQLite in place of MariaDB, for the lite server (XI_SQLITE). The shim in
# src/common/sqlite turns MariaDB's queries into SQLite's. The db:: backend
# on top of it, sqlite_database.cpp, is part of xi_common.
CPMAddPackage(
    NAME sqlite3
    URL https://www.sqlite.org/2025/sqlite-amalgamation-3500400.zip
    DOWNLOAD_ONLY YES
)

add_library(xi_sqlite STATIC
    ${sqlite3_SOURCE_DIR}/sqlite3.c
    ${CMAKE_SOURCE_DIR}/src/common/sqlite/sqlite_shim.cpp
)
target_include_directories(xi_sqlite
    SYSTEM PUBLIC
        ${sqlite3_SOURCE_DIR}
        ${CMAKE_SOURCE_DIR}/src/common/sqlite
)
target_compile_definitions(xi_sqlite
    PRIVATE
        SQLITE_THREADSAFE=1
        SQLITE_DEFAULT_MEMSTATUS=0
        SQLITE_ENABLE_MATH_FUNCTIONS
        SQLITE_OMIT_LOAD_EXTENSION
        SQLITE_OMIT_DEPRECATED
)
# The root CMakeLists adds these flags to everything after this file, so the
# shim would otherwise name int32_t as long while its callers name it int.
if(XI_3DS)
    target_compile_options(xi_sqlite PRIVATE
        -U__INT32_TYPE__ -D__INT32_TYPE__=int
        -U__UINT32_TYPE__ "-D__UINT32_TYPE__=unsigned int"
        -U__INT_LEAST32_TYPE__ -D__INT_LEAST32_TYPE__=int
        -U__UINT_LEAST32_TYPE__ "-D__UINT_LEAST32_TYPE__=unsigned int")
endif()
# Third-party C code: its warnings are not ours to fix.
set_source_files_properties(${sqlite3_SOURCE_DIR}/sqlite3.c PROPERTIES COMPILE_OPTIONS "-w")
set_target_properties(xi_sqlite PROPERTIES CXX_CLANG_TIDY "")

# ext/ links this name for the database.
add_library(mariadbclient INTERFACE)
target_link_libraries(mariadbclient INTERFACE xi_sqlite)
