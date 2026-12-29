# What the 3DS runs in place of LSB's own code

The offline 3DS game carries this server in its own process. Parts of LSB
are too slow or too large there. Each row below is one such part: what the
3DS runs, the LSB sources it stands for, and the LSB commit it was last
checked against.

At every LSB merge, first run:

    python3 3ds/check_upstream.py origin/base

It lists the rows whose LSB sources changed since their commit, and the LSB
files this branch edits that upstream also changed. Re-read each one, bring
the 3DS side up to date, then set the row's commit to the merged one.

Content stays LSB's own Lua: quests, missions, NPCs and mobs. Only the
engine work around it is replaced, so content updates need no porting.

## Ledger

The script reads this table. LSB sources are git pathspecs in backticks;
the commit is the last column.

| Piece | 3DS side | LSB sources | LSB commit |
|---|---|---|---|
| Text numbers mapped to the player's dialogue, at card setup | `src/map/lua/textmap.cpp` `3ds/tools/textmap_bake.cpp` | `scripts/zones/*/IDs.lua` | cde6198f1e |
| Quest and mission handlers loaded per zone | `3ds/make_container_index.py` `scripts/globals/interaction/interaction_global.lua` | `scripts/globals/interaction` `scripts/quests` `scripts/missions` | cde6198f1e |
| Scripts loaded on first use, from one bundle | `src/map/lua/luautils.cpp` `3ds/make_bundle.py` `3ds/xilocal/bundle.c` | `src/map/lua/luautils.cpp` `scripts/globals` | cde6198f1e |
| Global scripts run the first time their xi table is read | `3ds/make_defer_list.py` `src/map/lua/luautils.cpp` | `src/map/lua/luautils.cpp` `scripts/globals` | cde6198f1e |
| Start scripts found from the bundle's path list, not by walking folders | `src/map/lua/luautils.cpp` `3ds/make_bundle.py` | `src/map/lua/luautils.cpp` | cde6198f1e |
| Bytecode of each bundled script kept between starts | `3ds/xilocal/bytecode.cpp` `src/common/lite_pack.h` `3ds/xiserver/CMakeLists.txt` | `src/map/lua/luautils.cpp` `ext/sol` `ext/luajit` | cde6198f1e |
| YAML data read from a binary copy made on first start; with the card's data stamp, later starts open no YAML file | `src/map/data/yaml/read.h` `src/map/data/loader.h` `src/map/utils/dataset_loader.h` `3ds/make_data_stamp.py` | `src/map/data/yaml` `src/map/data/loader.h` `src/map/utils/dataset_loader.h` `src/map/data/datasets` | cde6198f1e |
| Zone settings decoded once for all four servers | `src/map/data/loader.h` | `src/map/data/loader.h` `src/login/login_helpers.cpp` `src/world/zone_settings.h` | cde6198f1e |
| Daily tally lists read at the first dial turned | `src/map/daily_system.cpp` | `src/map/daily_system.cpp` | cde6198f1e |
| Ship routes taken from the zones made at start | `src/map/transports/ship_handler.cpp` `src/map/utils/zoneutils.cpp` | `src/map/transports/ship_handler.cpp` `src/map/data/datasets/zones/settings` | cde6198f1e |
| Items loaded on first use | `src/map/utils/itemutils.cpp` | `src/map/utils/itemutils.cpp` `sql/item_*.sql` | cde6198f1e |
| Synth recipes read at their first synth | `src/map/utils/synthutils.cpp` | `src/map/utils/synthutils.cpp` `sql/synth_recipes.sql` | cde6198f1e |
| Zones loaded at zone-in, not at start | `src/map/utils/zoneutils.cpp` `src/map/zone.cpp` `src/map/ipc_client.cpp` | `src/map/utils/zoneutils.cpp` `src/map/zone.cpp` `src/map/ipc_client.cpp` | cde6198f1e |
| A zone loads in one piece: its jobs run in place, so no login enters it half loaded | `src/common/scheduler/task_utils.h` | `src/common/scheduler/task_utils.h` `src/map/utils/zoneutils.cpp` | cde6198f1e |
| Zone data files decoded and roam regions triangulated when the card is made; a mob with no region is left out | `3ds/tools/zone_bake.cpp` `3ds/make_zone_bake.sh` `src/map/region_pack.cpp` `src/map/roam_region.cpp` `src/map/utils/zoneutils.cpp` | `src/map/roam_region.cpp` `src/map/data/datasets/zones` `src/map/utils/zoneutils.cpp` | cde6198f1e |
| What scripts ask of a zone (IDs by name, moved text numbers, NPCs with an onSpawn) kept in cache/server.pack | `src/map/lua/luautils.cpp` `src/common/lite_pack.h` `src/map/utils/moduleutils.cpp` | `src/map/lua/luautils.cpp` `scripts/zones/*/IDs.lua` | cde6198f1e |
| SQLite in place of MariaDB | `src/common/sqlite` `3ds/make_sqlite.py` `3ds/sqlite_triggers.sql` `src/common/database/database.cpp` `src/common/database/caching_database.cpp` | `sql` `src/common/database` `src/common/database.h` | cde6198f1e |
| Message bus inside one process | `src/common/zmq/zmq_service_inproc.cpp` `src/common/inproc` `src/common/inproc_bus.h` | `src/common/zmq` `src/common/ipc.h` `src/common/ipc_structs.h` | cde6198f1e |
| One host: the world, connect and search engines on the map server's event loop, with no servers of their own | `3ds/xilocal/xilocal.cpp` `src/common/compat3ds/memnet.c` | `src/login` `src/world` `src/search` `src/common/application.cpp` | cde6198f1e |
| Sign-in without xiloader's version | `src/login/auth_session.cpp` | `src/login/auth_session.cpp` | cde6198f1e |
