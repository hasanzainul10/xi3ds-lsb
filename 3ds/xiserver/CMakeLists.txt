# xiserver.3dsx: the lite map server alone, for testing on a 3DS or in
# Azahar. See main.cpp.
add_executable(xiserver
    main.cpp
    early.cpp
    platform.c
)
target_link_libraries(xiserver PRIVATE xi_map_lib xi3ds_compat)
ctr_create_3dsx(xiserver)

# xiservermin.3dsx: see main_min.cpp.
add_executable(xiservermin
    main_min.cpp
    early.cpp
    platform.c
)
target_link_libraries(xiservermin PRIVATE xi_map_lib xi3ds_compat)
ctr_create_3dsx(xiservermin)
