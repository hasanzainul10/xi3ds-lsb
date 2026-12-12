# xiserver.3dsx: the lite servers, for testing on a 3DS or in Azahar. See
# main.cpp.
add_executable(xiserver
    main.cpp
    bundle.c
    early.cpp
    platform.c
)
target_link_libraries(xiserver PRIVATE xi_map_lib xi_world_lib xi_connect_lib xi_search_lib xi3ds_compat)
# bundle.c serves the scripts from xi.bundle in place of these two.
target_link_options(xiserver PRIVATE -Wl,--wrap=fopen -Wl,--wrap=stat)
ctr_create_3dsx(xiserver)

# xiservermin.3dsx: see main_min.cpp.
add_executable(xiservermin
    main_min.cpp
    early.cpp
    platform.c
)
target_link_libraries(xiservermin PRIVATE xi_map_lib xi3ds_compat)
ctr_create_3dsx(xiservermin)
