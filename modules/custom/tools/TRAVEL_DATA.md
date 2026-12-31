# The data of realistic travel

The route finder (`modules/custom/lua/travel_route.lua`) and the travel planner in C++ read generated tables. Nothing is
generated in game. Run the generators again when an update changes what they read, in this order:

1. `gates_data.lua`: every zone line, both sides. From the launcher repository, `crowds/build_gates_data.py`.
2. `travel_data.lua`: areas, Home Points, Survival Guides, outposts, chocobo renters, ships.
   `<python with PyYAML> gen_travel_data.py`
3. `travel_mesh.lua`, `travel_links.lua` and `travel_mesh_witness.lua`: the walking distance between the route points of
   an area. `<python> gen_travel_mesh.py <server>/navmeshes`, about two minutes.
4. `data/travel_ground.bin`: where the walking maps let a body go on and the game lets no player (a bank too steep, a step too
   high, a gap too narrow). `<python> gen_travel_ground.py <server>/navmeshes`, about ten minutes.
5. `travel_regions.lua`: which ground leads to which. `<python> gen_travel_regions.py <server>/navmeshes`
6. `travel_safe.lua`: places where no monster lives near, that a player can walk to and back from.
   `<python with PyYAML> gen_travel_safe.py <server>/navmeshes`, about seven minutes.

Steps 3 to 6 need `navpath/build.cmd` run once (Visual Studio 2026 and a server checkout that CMake has configured, for Detour
and zlib) and the collision meshes (`<server>/ximeshes`). Steps 4 and 6 work on five areas at once and take up to two
gigabytes for each.

When to run:

- Zone lines changed (`zonelines`, `zone.yaml`): all of it.
- Home Points, guides, outposts, renters or ship runs changed: from step 2.
- Navmeshes or collision meshes changed: from step 3, with `--learn` in step 4 (see below).
- An entry of a hand file changed: from step 3.
- Monsters moved: step 6.

Edited by hand, read by step 3 unless it says otherwise. Each says its format in its header:

- `travel_mesh_hand.txt`: lifts, doors, gated zone lines, ledges, corrections of the walking map.
- `travel_mesh_ground.txt`, `travel_mesh_pockets.txt`: ground a player walks that the walking map leaves out.
- `travel_ground_open.txt` (step 4): ways that stay open although the test refuses them, such as an airship's berth.

Kept by `gen_travel_ground.py --learn`:

- `travel_ground_learned.txt` (step 4): borders that pass the test and yet a player does not follow the way over them. Found by
  following every way between two route points, again and again until each is one a player can do. The list holds polygon
  numbers, so an area whose walking map changed goes without it until it is learned again.
- `travel_mesh_steep.txt` (step 3): pairs of route points between which every way needs ground no player gets over. When
  `--learn` changes this file, run steps 3 and 4 again.

The generators stop at an entry that matches nothing or changes nothing. A route point the tables do not know (a zone line
that moved since) is taken as the straight line, and the map server prints how many there are when realistic travel starts.

Tests, with LuaJIT from the server root: `luajit modules/custom/tests/test_travel_route.lua .`, the same for
`test_travel_regions.lua`, `test_travel_ctx.lua`, `test_bot_travel.lua`, `test_real_travel.lua`, `test_travel_party.lua`.
To see one route: `luajit modules/custom/tools/travel_route_cli.lua . southern_san_doria selbina all stretches`.
