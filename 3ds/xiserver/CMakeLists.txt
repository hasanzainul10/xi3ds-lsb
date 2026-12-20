# xilocal: the lite servers inside a 3DS program (xilocal.h). The client's
# offline build links it with the archives 3ds/export_xilocal.py lists.
add_library(xilocal STATIC
    ${CMAKE_SOURCE_DIR}/3ds/xilocal/xilocal.cpp
    ${CMAKE_SOURCE_DIR}/3ds/xilocal/xilocal_thread.c
    ${CMAKE_SOURCE_DIR}/3ds/xilocal/bundle.c
    ${CMAKE_SOURCE_DIR}/3ds/xilocal/bytecode.cpp
    ${CMAKE_SOURCE_DIR}/3ds/xilocal/squad_service.cpp
    ${CMAKE_SOURCE_DIR}/3ds/xilocal/coop_seal.cpp
    ${CMAKE_SOURCE_DIR}/3ds/xilocal/coop_net.cpp
    ${CMAKE_SOURCE_DIR}/3ds/xilocal/coop_passport.cpp
)
target_include_directories(xilocal PUBLIC ${CMAKE_SOURCE_DIR}/3ds/xilocal)
target_link_libraries(xilocal PUBLIC xi_map_lib xi_world_lib xi_connect_lib xi_search_lib xi3ds_compat)
# bundle.c serves the scripts from xi.bundle in place of fopen and stat;
# bytecode.cpp keeps their bytecode in place of luaL_loadfile(x);
# compat3ds.c's open stands in for /dev/urandom; memnet.c keeps the offline
# server's sockets inside the program. xilocal_thread.c places the threads
# the servers start.
target_link_options(xilocal INTERFACE -Wl,--wrap=fopen -Wl,--wrap=stat -Wl,--wrap=open -Wl,--wrap=threadCreate -Wl,--wrap=fclose -Wl,--wrap=close
    -Wl,--wrap=luaL_loadfile -Wl,--wrap=luaL_loadfilex -Wl,--wrap=lua_load)
foreach(call socket bind listen connect accept send sendto recv recvfrom shutdown
        getsockname getpeername setsockopt getsockopt fcntl ioctl poll select)
    target_link_options(xilocal INTERFACE -Wl,--wrap=${call})
endforeach()

# xiserver.3dsx: the servers alone, for testing on a 3DS or in Azahar. See
# main.cpp.
add_executable(xiserver
    main.cpp
    early.cpp
    platform.c
)
target_link_libraries(xiserver PRIVATE xilocal)
ctr_create_3dsx(xiserver)
