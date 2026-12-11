# SQLite in place of MariaDB, for the lite server (XI_SQLITE). The shim in
# src/common/sqlite provides the part of Connector/C++ that
# src/common/database.h uses, under the target names the MariaDB find
# modules define.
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
# Third-party C code: its warnings are not ours to fix.
set_source_files_properties(${sqlite3_SOURCE_DIR}/sqlite3.c PROPERTIES COMPILE_OPTIONS "-w")
set_target_properties(xi_sqlite PROPERTIES CXX_CLANG_TIDY "")

add_library(mariadbclient INTERFACE)
add_library(mariadbcpp INTERFACE)
target_link_libraries(mariadbcpp INTERFACE xi_sqlite)
