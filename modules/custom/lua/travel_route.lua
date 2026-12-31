-----------------------------------
-- Realistic travel: the route finder
--
-- The fastest way by time for a bot body to get from one spot to another, over the game's zone lines, Home Point and
-- Survival Guide warps, outpost warps, rental chocobos, mounts, boats and airships, as far as the rules given in ctx
-- allow each of them (for a party member called to a player: only what the player could use). Pure Lua, no game
-- calls and no caller's specifics: the planning layer under bot travel (bot_travel.lua makes the trip, travel_ctx.lua
-- reads a player's ctx).
--
-- Data: travel_data.lua (gen_travel_data.py), gates_data.lua (the kit's build_gates_data.py), travel_mesh.lua
-- (gen_travel_mesh.py: the walking distance between every pair of route points in an area) and travel_regions.lua
-- (gen_travel_regions.py: which ground leads to which), read with require on first use, or given with
-- route.setData(travel, gates, mesh) (the offline tests).
--
-- Moving inside an area takes the walking distance / speed. A drop counts one way, as the server's planner takes it. No
-- path between two points: no move. Mechanisms (lifts, geysers, warp pads: travel_mesh.lua areas[zone].mech,
-- from the reviewed travel_mesh_hand.txt) are teleport-style moves inside an area: a fixed time, no walking, and a body
-- is placed across (a stretch with mode 'mechanism'). Doors cut out of the mesh (areas[zone].doors) are the same kind
-- of move (mode 'door'), passed only when ctx grants what the door needs (a key item, a mission step); one-way doors
-- pass only their way. Gated zone lines (travel_mesh.lua gates) pass only on the same terms, and scenes (gates opened
-- by an event, not in the zone lines) change area like a zone line. A route point the walking table does not know (a zone
-- line moved since it was made) falls back to the straight line x route.DETOUR.
--
-- Riding: a member rides wherever riding is allowed (the zone's `mount` flag), the player's area included: on a
-- rental chocobo it keeps from a renter (zone lines into another riding area keep it), or on its own mount when mounts
-- are on and its level allows (route.RIDE_LEVEL), right after a warp too. A warp (Home Point, Survival Guide, outpost) or a
-- scene puts it down on foot: it rides on from there only on its own mount. res.mounted says whether it rides the last
-- stretch, the walk in to the player. Monsters never notice a rider, so routes mind no danger.
--
-- A position that is not a route point (where the member starts, where the player stands: a loose end) is joined to
-- the best of its route.LOOSE_POINTS nearest route points: the straight line to that point x route.DETOUR plus the table
-- path from it (looseLength). When the start and the player are in one area and both nearest to the same route point, the
-- walk is the straight line between them x route.DETOUR.
--
-- The warp scroll: every member carries one, as an item, so it works where the fast travel is off. from.home
-- ({ zone, x, y, z }, its own Home Point; no x: route.spot) makes the warp there one more way to begin.
--
--   local route = require('modules/custom/lua/travel_route')
--   local res = route.find({ zone = 230, x = 0, y = 0, z = 0 }, { zone = 103, x = 100, y = -8, z = 100 }, ctx)
--   res.ok      true: res.seconds until it reaches res.arrival (where it comes into the player's area: the zone line's
--               arrival spot, or the Home Point / Survival Guide / outpost / dock it lands at, or its own spot when it
--               is already in that area; x, y, z on the mesh), res.walkIn the estimated walk from there to the player,
--               res.total the sum, res.mounted whether it rides on that last stretch, res.legs and res.summary in
--               plain words.
--               res.stretches: the route, in order, for a trip that moves the body over time (see stretchesOf).
--               res.arrivalStretch: how many stretches lead to the arrival (the rest is the walk in).
--   res.ok      false: res.reason, res.zone (the area) and res.why (plain words):
--               'battlefield': the player is in a battlefield, an instance, a cloister, a Spire or Dynamis (zone type,
--               or ctx.inBattlefield): members are never called in; the player organizes before entering. It is not
--               retargeted to the area outside.
--               'unrealistic': the same for a place no member can follow to: Promyvion past its first floor (a memory
--               stream opens for a few minutes after a Memory Receptacle dies).
--               'unknown': the start or the player's area is not in the travel data.
--               'unreachable': no way under ctx. why names what is missing: a key item, a mission, a pass or a
--               ticket (res.at: the area behind it), a walking path inside an area, or no way in or out at all. The
--               player at sea (a boat, an airship, the barge or the Manaclipper on its way) is 'unreachable' too: the
--               member comes once it lands.
--
-- ctx, everything the player's and the member's state decide (read once per trip by the caller; missing = no). When a
-- member travels to the player, ctx describes the PLAYER's access: a member in the party shares the player's key items,
-- passes, Home Points and Survival Guides touched, outposts and mission progress. Only level is the member's own.
--   level           the member's main level
--   homepointWarp   Home Point teleports are on for the player (main.HOMEPOINT_TELEPORT and not Hardcore / Era)
--   homepoints      the Home Points the player has touched: { [index] = true }, or true for all
--   guideWarp       Survival Guide teleports are on for the player (main.ENABLE_SURVIVAL_GUIDE, per character)
--   guides          the Survival Guides the player has registered: { [menu index] = true }, or true for all
--   nation          the player's nation (0 San d'Oria, 1 Bastok, 2 Windurst): whose outpost teleporter it may use
--   outposts        the outposts the player could warp to (xi.conquest.canTeleportToOutpost): { [region] = true }
--   teleports       the Teleport spells the player can be sent by (its gate crystals): { HOLLA = true }, or true for all. A
--                   member in a town where white mages offer them (route.MAGE_TOWNS) finds one, in route.TELEPORT_S
--   jeunoWarper     main.JEUNO_OP_WARP is on (the Lower Jeuno Outpost Warper)
--   closed          walks the traveller found barred: { { zone, from, to, goal } } (bot_travel.lua, another way round)
--   noReason        no route: do not look for the reason (it costs up to three more searches)
--   airshipPass     the player holds AIRSHIP_PASS; kazhamPass: AIRSHIP_PASS_FOR_KAZHAM
--   chocoboLicense  the player holds CHOCOBO_LICENSE (rental chocobos)
--   mounts          main.MOUNTS is on for the player: ride anywhere riding is allowed, right after a warp too
--   runSpeed, rideSpeed   yalms a second: the player's (map.BASE_SPEED / 10, map.MOUNT_SPEED / 10); default
--                   route.RUN_SPEED, route.RIDE_SPEED
--   now             Earth seconds since 1009810800 (earth_time::vanadiel_timestamp, os.time() - 1009810800), for the
--                   real boat and airship departures; nil: an average wait of half a cycle
--   keyItems        the key items the player holds, by xi.keyItem name: { CAST_METAL_PLATE = true }, or true for all
--                   (doors and gated lines that need one; route.needsList() names every one the table uses)
--   missions        the missions the player has completed, 'LOG.ID' (xi.mission.log_id[LOG], xi.mission.id[log][ID]):
--                   { ['COP.THE_LOST_CITY'] = true }, or true for all
--   access          scripted checks the player passes: { chateau = true }, or true for all. chateau: the Chateau
--                   d'Oraguille gate in Northern San d'Oria (Northern_San_dOria/Zone.lua: San d'Oria rank 2 for its
--                   own citizens, the nation's mission 2-3 done for others, or rank 3)
--   contentOff      { [zone] = true }: areas whose content the server has off (main.lua RESTRICT_CONTENT and ENABLE_<tag>:
--                   WotG [S], Abyssea, Adoulin...). Never a stop, a warp target or a destination. nil: no filter (the
--                   offline tools)
--   inBattlefield   the player is inside a battlefield (player:getBattlefield()): refused as in an arena
--
-- No fees: warps, teleports, chocobos and ships cost nothing. Recall is left out (the WotG areas).
-----------------------------------
local route = {}

-- Speeds are only defaults (the CLI, the tests): the table holds lengths, and the caller gives the player's speeds in
-- ctx.runSpeed and ctx.rideSpeed (map.BASE_SPEED / 10: 4 era, 5 retail; map.MOUNT_SPEED / 10). Members move as fast as
-- the player.
route.RUN_SPEED      = 4.0 -- yalms a second on foot, default: map.BASE_SPEED 40
route.RIDE_SPEED     = 8.0 -- riding, default: map.MOUNT_SPEED 80
route.DETOUR         = 1.3 -- path length / straight line, where the walking table has no length (GUESS)
route.ZONE_LINE_S    = 5   -- seconds to cross a zone line (GUESS)
route.WARP_S         = 10  -- a Home Point, Survival Guide or outpost warp (GUESS)
route.WARP_SAVES     = 15  -- seconds each of those warps must save: nobody takes one more loading screen for less
route.SCROLL_S       = 15  -- the warp scroll: 10 s to use it, and the change of area
route.TELEPORT_S     = 120 -- finding a white mage in town, and its Teleport (GUESS)
route.RENT_S         = 10  -- renting a chocobo at the counter (GUESS)
route.RIDE_LEVEL     = 20  -- the member level from which it may use a mount (rental chocobos: the renter's level)
route.SHUT_YALMS     = 8   -- a walk to within this of a barred walk's end is that walk
route.TRY_ANYWAY     = 20  -- yalms across: two spots this close, on one level, are walked between whatever the region table says (moveLength)
route.LOOSE_POINTS   = 4   -- route points a loose end (where it starts, where the player stands) is tried by
-- zone types never on a route, and never called into (arenas, cloisters, instances, Dynamis)
route.NO_PASS        = { none = true, instanced = true, dynamis = true }
-- where a white mage who teleports others is found: the nations' cities, Jeuno, Aht Urhgan Whitegate
route.MAGE_TOWNS     =
{
    [230] = true, [231] = true, [232] = true, [233] = true, [234] = true, [235] = true, [236] = true, [237] = true, [238] = true,
    [239] = true, [240] = true, [241] = true, [242] = true, [243] = true, [244] = true, [245] = true, [246] = true, [50] = true,
}
-- what a ship's pass is: a ctx field (the airship passes) or a ticket, any one of these key items (ctx.keyItems)
route.PASSES         = { airship = 'airshipPass', kazham = 'kazhamPass' }
-- the areas that are a ship on its way (zone keys): the boats, the airships, the barge and the Manaclipper
route.AT_SEA         = { '^ship_bound', '_airship$', 'sea_route', '^manaclipper$', '^phanauet_channel$' }
route.TICKETS        =
{
    barge       = { 'BARGE_TICKET', 'BARGE_MULTI_TICKET' },
    manaclipper = { 'MANACLIPPER_TICKET', 'MANACLIPPER_MULTI_TICKET' },
    permit      = { 'BOARDING_PERMIT' }, -- (Mhaura Zone.lua onTransportEvent: the boat to Al Zahbi)
}
local passWords      =
{
    airship     = 'an airship pass',
    kazham      = 'the airship pass for Kazham',
    barge       = 'a barge ticket',
    manaclipper = 'a Manaclipper ticket',
    permit      = 'a boarding permit',
}

-- the ctx fields that are sets, where `true` means every member of the set
local setFields = { 'homepoints', 'guides', 'outposts', 'teleports', 'keyItems', 'missions', 'access' }

-- a set that holds every key: ctx's `true` (all Home Points, all key items, ...)
local everything = setmetatable({}, { __index = function()
    return true
end })

-- the target states, outside the node ids (node id * 2 + m), by m (1: on a rental chocobo)
local goalStates = { [0] = -1, [1] = -2 }

local travel, gates, mesh
local nodes, byZone, byKind, meshAreas, mechOf, doorOf, sceneOf

-- the nodes: every spot a member moves between, by area
--   exit (a zone line in this area), entry (where a zone line puts you), hp, guide, outpost (where the warp puts
--   you), tele (a nation teleporter), warper (Lower Jeuno), renter, rentout (where a town renter sends you), dock
--   (where you board a ship), land (where it puts you ashore), mech (an end of a mechanism: a lift, geyser or warp pad,
--   or a side of a door, from the mesh table), scene (where an event moves you to another area: the Chateau gate), spot
--   (a hand route point in a part of an area nothing else stands in)
local function addNode(n)
    nodes[#nodes + 1] = n
    n.id = #nodes
    byZone[n.zone] = byZone[n.zone] or {}
    table.insert(byZone[n.zone], n)
    byKind[n.kind] = byKind[n.kind] or {}
    table.insert(byKind[n.kind], n)
    return n
end

-- a zone line counts when it leads to another area, or into its own area outside a city: the
-- portal maze of Pso'Xja's towers, the Garden of Ru'Hmet's and the Grand Palace's warp lines, Upper Delkfutt's Tower.
-- In a city a line into the area itself is a Mog House door
local function countsLine(zone, g)
    local z = travel.zones[zone]
    return g.to ~= zone or (z ~= nil and z.type ~= 'city')
end

-- the nodes from the zone lines and travel_data.lua
local function addTravelNodes()
    for zone, list in pairs(gates.gates) do
        for i, g in ipairs(list) do
            if countsLine(zone, g) then
                local entry = addNode({
                    zone = g.to, x = g.ax, y = g.ay, z = g.az, kind = 'entry', from = zone, line = i, rot = g.arot,
                })
                addNode({ zone = zone, x = g.x, y = g.y, z = g.z, kind = 'exit', to = g.to, entry = entry })
            end
        end
    end

    for index, h in pairs(travel.homepoints) do
        addNode({ zone = h.zone, x = h.x, y = h.y, z = h.z, kind = 'hp', index = index })
    end

    for index, s in pairs(travel.guides) do
        addNode({ zone = s.zone, x = s.x, y = s.y, z = s.z, kind = 'guide', index = index })
    end

    for region, o in pairs(travel.outposts) do
        addNode({ zone = o.zone, x = o.x, y = o.y, z = o.z, kind = 'outpost', region = region })
    end

    for spell, t in pairs(travel.teleports or {}) do
        addNode({ zone = t.zone, x = t.x, y = t.y, z = t.z, kind = 'spell', spell = spell })
    end

    for _, t in ipairs(travel.teleporters) do
        addNode({ zone = t.zone, x = t.x, y = t.y, z = t.z, kind = 'tele', nation = t.nation })
    end

    if travel.jeunoWarper then
        local w = travel.jeunoWarper
        addNode({ zone = w.zone, x = w.x, y = w.y, z = w.z, kind = 'warper' })
    end

    for zone, r in pairs(travel.renters) do
        local out = r.out and addNode({ zone = r.out.zone, x = r.out.x, y = r.out.y, z = r.out.z, kind = 'rentout' })
        for _, s in ipairs(r.spots) do
            addNode({ zone = zone, x = s.x, y = s.y, z = s.z, kind = 'renter', level = r.level, out = out })
        end
    end

    for _, s in ipairs(travel.ships) do
        local land = addNode({ zone = s.to, x = s.ax, y = s.ay, z = s.az, kind = 'land' })
        addNode({ zone = s.from, x = s.x, y = s.y, z = s.z, kind = 'dock', ship = s, land = land })
    end
end

-- the mesh table: each node's route point (mi) and where a member stands there (px, py, pz: on the mesh); the
-- mechanisms, doors, gated lines and scenes
local function addMeshNodes()
    for zone, a in pairs(mesh.areas) do
        local area = { n = #a.keys, all = a.all, snap = a.snap, index = {} }
        for i, key in ipairs(a.keys) do
            area.index[key] = i
        end

        meshAreas[zone] = area
    end

    for _, n in ipairs(nodes) do
        local area = meshAreas[n.zone]
        -- the point's key in travel_mesh.lua: x, y, z times 10, rounded (gen_travel_mesh.py key_of)
        local key = string.format('%d,%d,%d', math.floor(n.x * 10 + 0.5), math.floor(n.y * 10 + 0.5),
            math.floor(n.z * 10 + 0.5))
        n.mi = area and area.index[key]
        if n.mi and area.snap[n.mi * 3] then
            n.px, n.py, n.pz = area.snap[n.mi * 3 - 2], area.snap[n.mi * 3 - 1], area.snap[n.mi * 3]
        else
            n.px, n.py, n.pz = n.x, n.y, n.z
        end
    end

    -- the mechanisms, doors and scenes: their ends are route points of the mesh table only (a node each, unless one
    -- is there already). mechOf[node id] = { { to = node, seconds, name }, ... }; doorOf the same with needs;
    -- sceneOf[node id] = { { to = node (in another area), seconds, name, needs }, ... }
    local atPoint = {}
    local function nodeAt(zone, i, kind)
        atPoint[zone] = atPoint[zone] or {}
        if not atPoint[zone][i] then
            for _, n in ipairs(byZone[zone] or {}) do
                if n.mi == i then
                    atPoint[zone][i] = n
                    return n
                end
            end

            local a = mesh.areas[zone]
            local x, y, z = a.snap[i * 3 - 2], a.snap[i * 3 - 1], a.snap[i * 3]
            atPoint[zone][i] = addNode({ zone = zone, x = x, y = y, z = z, px = x, py = y, pz = z, kind = kind, mi = i })
        end

        return atPoint[zone][i]
    end

    for zone, a in pairs(mesh.areas) do
        for _, m in ipairs(a.mech or {}) do
            local from = nodeAt(zone, m[1], 'mech')
            mechOf[from.id] = mechOf[from.id] or {}
            table.insert(mechOf[from.id], { to = nodeAt(zone, m[2], 'mech'), seconds = m[3], name = m[4] })
        end

        -- hand route points (travel_mesh_hand.txt op point): a node each
        for _, i in ipairs(a.spots or {}) do
            nodeAt(zone, i, 'spot')
        end

        for _, d in ipairs(a.doors or {}) do
            local from = nodeAt(zone, d[1], 'mech')
            doorOf[from.id] = doorOf[from.id] or {}
            table.insert(doorOf[from.id], { to = nodeAt(zone, d[2], 'mech'), seconds = d[3], name = d[4], needs = d[5] })
        end
    end

    -- gated lines: on the exit node (n.gate); a gate on one line (g.line: its index in gates_data.lua) wins over a
    -- gate on every line between the two areas
    for _, perLine in ipairs({ false, true }) do
        for _, g in ipairs(mesh.gates or {}) do
            for _, n in ipairs(byZone[g.from] or {}) do
                if
                    n.kind == 'exit' and
                    n.to == g.to and
                    (g.line ~= nil) == perLine and
                    (not perLine or n.entry.line == g.line)
                then
                    n.gate = g
                end
            end
        end
    end

    for _, sc in ipairs(mesh.scenes or {}) do
        local from = nodeAt(sc.zone, sc.i, 'scene')
        nodeAt(sc.toZone, sc.j, 'mech').sceneIn = true
        sceneOf[from.id] = sceneOf[from.id] or {}
        table.insert(sceneOf[from.id], {
            to = nodeAt(sc.toZone, sc.j, 'mech'), seconds = sc.seconds, name = sc.name, needs = sc.needs,
        })
    end
end

function route.setData(travelData, gatesData, meshData)
    travel, gates, mesh = travelData, gatesData, meshData or { areas = {} }
    nodes, byZone, byKind, meshAreas, mechOf, doorOf, sceneOf = {}, {}, {}, {}, {}, {}, {}
    -- a failure leaves no half-built state behind: the next use loads the data again (ensure)
    local ok, err = pcall(function()
        addTravelNodes()
        addMeshNodes()
    end)

    if not ok then
        travel = nil
        error(err, 0)
    end
end

local function ensure()
    if not travel then
        route.setData(require('modules/custom/lua/travel_data'), require('modules/custom/lua/gates_data'),
            require('modules/custom/lua/travel_mesh'))
    end
end

-- every route point of the finder, for tools and tests: { zone, kind, x, y, z, point (mesh table index or nil),
-- px, py, pz (where a member stands), to (an exit: the area it leads to), from (an entry: the area it comes from) }
function route.routePoints()
    ensure()
    local list = {}
    for _, n in ipairs(nodes) do
        list[#list + 1] = {
            zone = n.zone, kind = n.kind, x = n.x, y = n.y, z = n.z, point = n.mi, px = n.px, py = n.py, pz = n.pz,
            to = n.to, from = n.from,
        }
    end

    return list
end

-- The k route points of an area's mesh table nearest to a position (by the point on the mesh), nearest first:
-- { { i = index, d = yalms }, ... }. Only the nearest point and those it walks to and from: the position is taken to stand
-- on the nearest point's part of the mesh, and the others only offer a shorter way off it (a straight line across a floor,
-- a wall or a drop to another part would be a shortcut that is not there).
-- allow: only route points it accepts (by region: regionFilter), none when it accepts none
local function nearestPoints(area, x, y, z, k, allow)
    local list = {}
    for i = 1, area.n do
        local sx = area.snap[i * 3 - 2]
        if sx and (allow == nil or allow(i)) then
            local dx, dy, dz = sx - x, area.snap[i * 3 - 1] - y, area.snap[i * 3] - z
            list[#list + 1] = { i = i, d = math.sqrt(dx * dx + dy * dy + dz * dz) }
        end
    end

    table.sort(list, function(a, b)
        return a.d < b.d
    end)

    local near = { list[1] }
    for _, c in ipairs(list) do
        local first = near[1].i
        if
            #near < k and
            c.i ~= first and
            area.all[(first - 1) * area.n + c.i] >= 0 and
            area.all[(c.i - 1) * area.n + first] >= 0
        then
            near[#near + 1] = c
        end
    end

    return near
end

-- The walkable regions of the areas (travel_regions.lua, gen_travel_regions.py), read on first use; false when there is no
-- table (the finder then joins loose ends by distance alone)
local regionData = nil

local function regionsOf(zone)
    if regionData == nil then
        local ok, d = pcall(require, 'modules/custom/lua/travel_regions')
        regionData = ok and type(d) == 'table' and d or false
    end

    return regionData and regionData.areas[zone] or nil
end

-- for the offline tests and tools: the region table (false: none)
function route.setRegions(d)
    regionData = d or false
end

-- The region of a position in an area: the region whose ground lies in its cell nearest in height (within 4 yalms of
-- the cell's height range), else the area's main region; nil when the area has a single
-- region or no table. Second: every region it may stand in (a cell is coarse), the main one included.
function route.regionOf(zone, x, y, z)
    local r = regionsOf(zone)
    if r == nil then
        return nil
    end

    local cell = regionData.cell
    local cz, cx = math.floor(z / cell), math.floor(x / cell)
    r.parsed = r.parsed or {}
    local row = r.parsed[cz]
    if row == nil then
        row = {}
        for x0, x1, reg, lo, hi in (r.cells[cz] or ''):gmatch('(-?%d+):(-?%d+):(%d+):(-?%d+):(-?%d+)') do
            row[#row + 1] = { tonumber(x0), tonumber(x1), tonumber(reg), tonumber(lo), tonumber(hi) }
        end

        r.parsed[cz] = row
    end

    local best, bestD, bestSpan = nil, 4, math.huge
    local maybe = {}
    for _, run in ipairs(row) do
        if cx >= run[1] and cx <= run[2] then
            local d = math.max(0, run[4] - y, y - run[5])
            local span = run[5] - run[4]
            if d <= 0.7 then
                maybe[#maybe + 1] = run[3]
            end

            if d < bestD or (d == bestD and span < bestSpan) then
                best, bestD, bestSpan = run[3], d, span
            end
        end
    end

    return best or r.main, #maybe > 0 and maybe or { best or r.main }
end

-- does one region of an area lead to another on foot, down one-way drops included
local function regionReaches(r, from, to)
    if from == to then
        return true
    end

    for _, other in ipairs(r.reach and r.reach[from] or {}) do
        if other == to then
            return true
        end
    end

    return false
end

-- can a loose end walk to another: from any region the first may stand in to any the second may
local function leadsTo(r, a, b)
    if regionReaches(r, a.region, b.region) then
        return true
    end

    for _, from in ipairs(a.regions) do
        for _, to in ipairs(b.regions) do
            if regionReaches(r, from, to) then
                return true
            end
        end
    end

    return false
end

-- the route points a loose end of this kind at this position may be joined to: those whose region reaches it (a
-- target) or that its region reaches (a start), down one-way drops included. nil: no filter (no region known)
local function regionFilter(zone, p, kind)
    local reg, maybe = route.regionOf(zone, p.x, p.y, p.z)
    local r = reg and regionsOf(zone)
    if r == nil then
        return nil
    end

    local function joins(i, region)
        local pr = r.pts[i]
        if pr == nil or pr == 0 then
            return false
        elseif kind == 'target' then
            return regionReaches(r, pr, region)
        end

        return regionReaches(r, region, pr)
    end

    -- by the region it most likely stands in; when no route point goes with that one, by any it may stand in
    local any = false
    for i in pairs(r.pts) do
        any = any or joins(i, reg)
    end

    return function(i)
        if any then
            return joins(i, reg)
        end

        for _, region in ipairs(maybe) do
            if joins(i, region) then
                return true
            end
        end

        return false
    end, reg, r.pts, maybe
end

-- Yalms walked inside an area from node a to node b, nil when the mesh has no path. A point the walking table does not know:
-- the straight line x route.DETOUR
local function walkLength(a, b, ctx)
    local area = meshAreas[a.zone]
    if not area or not a.mi or not b.mi or ctx.ignoreMesh then
        local dx, dz = b.x - a.x, b.z - a.z
        return math.sqrt(dx * dx + dz * dz) * route.DETOUR
    end

    if a.mi == b.mi then
        local dx, dy, dz = b.px - a.px, b.py - a.py, b.pz - a.pz
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end

    local len = area.all[(a.mi - 1) * area.n + b.mi]
    return len >= 0 and len or nil
end

-- A loose end (where the member starts, kind 'start'; where the player stands, kind 'target') to or from a node of its
-- area: the best of its route.LOOSE_POINTS nearest route points, the straight line to it x route.DETOUR plus
-- the table path from there (start: point to node; target: node to point). Not only the single nearest point: a wall
-- or a ledge often stands between a spot and its nearest point. Returns nil (no path), else the yalms and the route
-- point it went by.
local function looseLength(e, n)
    local area = meshAreas[e.zone]
    local bestLen, via = nil, nil
    for _, c in ipairs(e.near) do
        local path = 0
        if c.i ~= n.mi and e.kind == 'start' then
            path = area.all[(c.i - 1) * area.n + n.mi]
        elseif c.i ~= n.mi then
            path = area.all[(n.mi - 1) * area.n + c.i]
        end

        local len = c.d * route.DETOUR + path
        if path >= 0 and (not bestLen or len < bestLen) then
            bestLen, via = len, c.i
        end
    end

    return bestLen, via
end

-- From the start straight to the player's spot in one area: when both are nearest to the same route point, the straight
-- line x route.DETOUR; else the best pair of their nearest route points, and the straight line again when no pair is joined
-- but both ends stand in one region (Al'Taieu's sunken floor has no route point). Returns nil (no path), else the yalms and
-- the two route points it went by.
local function looseDirect(a, b)
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    local straight = math.sqrt(dx * dx + dy * dy + dz * dz) * route.DETOUR
    if a.near[1].i == b.near[1].i then
        return straight
    end

    local area = meshAreas[a.zone]
    local bestLen, viaA, viaB = nil, nil, nil
    for _, ca in ipairs(a.near) do
        for _, cb in ipairs(b.near) do
            local path = ca.i == cb.i and 0 or area.all[(ca.i - 1) * area.n + cb.i]
            local len = (ca.d + cb.d) * route.DETOUR + path
            if path >= 0 and (not bestLen or len < bestLen) then
                bestLen, viaA, viaB = len, ca.i, cb.i
            end
        end
    end

    if not bestLen and a.region ~= nil and a.region == b.region then
        return straight
    end

    return bestLen, viaA, viaB
end

-- Yalms moved inside an area from a to b, a loose end or not (walkLength, looseLength, looseDirect). Returns nil (no path),
-- else the yalms and the two route points the move goes by (nil: a straight line).
local function moveLength(a, b, ctx)
    local loose = a.kind == 'start' or b.kind == 'target'
    if not loose then
        local len = walkLength(a, b, ctx)
        if a.mi and b.mi then
            return len, a.mi, b.mi
        end

        return len
    end

    -- (a route point the walking table does not know: the straight line)
    local onMesh = (a.kind == 'start' and a.near[1] or a.kind ~= 'start' and a.mi) and
        (b.kind == 'target' and b.near[1] or b.kind ~= 'target' and b.mi)
    -- no way from the ground it stands on (Bastok Markets' lower level): to that ground, or to any route point. Close by it
    -- tries all the same: a spot at the edge of two regions may count to the wrong one
    local r = not ctx.ignoreMesh and regionsOf(a.zone) or nil
    if r and (math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2) > route.TRY_ANYWAY or math.abs(b.y - a.y) > 4) then
        if a.kind == 'start' and b.kind == 'target' then
            if a.region and b.region and not leadsTo(r, a, b) then
                return nil
            end
        elseif (a.kind == 'start' and a.region and not a.near[1]) or (b.kind == 'target' and b.region and not b.near[1]) then
            return nil
        end
    end

    if not onMesh or ctx.ignoreMesh then
        return walkLength(a, b, ctx) -- (a loose end has no route point of its own)
    end

    if a.kind == 'start' and b.kind == 'target' then
        return looseDirect(a, b)
    elseif a.kind == 'start' then
        local len, via = looseLength(a, b)
        return len, via, b.mi
    end

    local len, via = looseLength(b, a)
    return len, a.mi, via
end

-- the plain name of an area
function route.name(zone)
    ensure()
    local z = travel.zones[zone]
    return z and z.name or string.format('area %d', zone)
end

-- an area's id from its data key ('valkurm_dunes'), or nil
function route.zoneId(key)
    ensure()
    for id, z in pairs(travel.zones) do
        if z.key == key then
            return id
        end
    end

    return nil
end

-- is this area an arena, a cloister, an instance or Dynamis (route.NO_PASS)
function route.closedArea(zone)
    ensure()
    local z = travel.zones[zone]
    return z ~= nil and route.NO_PASS[z.type] == true
end

-- is this area a ship under way (route.AT_SEA)
function route.atSea(zone)
    ensure()
    local z = travel.zones[zone]
    for _, pattern in ipairs(route.AT_SEA) do
        if z ~= nil and z.key:find(pattern) then
            return true
        end
    end

    return false
end

-- is one of an area's route points (a zone line's arrival, a Home Point, a dock ...; kind: only this one) within so many
-- yalms of this place
function route.nearPoint(zone, p, yalms, kind)
    ensure()
    for _, n in ipairs(byZone[zone] or {}) do
        if (kind == nil or n.kind == kind) and (n.x - p.x) ^ 2 + (n.y - p.y) ^ 2 + (n.z - p.z) ^ 2 <= yalms ^ 2 then
            return true
        end
    end

    return false
end

-- the Home Point crystal of an area nearest to this place: { zone, x, y, z }, or nil: the area has none
function route.nearestCrystal(zone, p)
    ensure()
    local best, least = nil, math.huge
    for _, n in ipairs(byZone[zone] or {}) do
        local away = n.kind == 'hp' and (n.x - p.x) ^ 2 + (n.z - p.z) ^ 2 or math.huge
        if away < least then
            best, least = { zone = zone, x = n.x, y = n.y, z = n.z }, away
        end
    end

    return best
end

-- a spot to stand on in an area, when the caller has no position: its first Home Point, else its first Survival
-- Guide, else the route point that reaches the most others on the mesh, else the middle of the spots where its zone
-- lines put you, else 0, 0, 0
function route.spot(zone)
    ensure()
    local best
    for _, kind in ipairs({ 'hp', 'guide' }) do
        for _, n in ipairs(byZone[zone] or {}) do
            if n.kind == kind and (not best or n.index < best.index) then
                best = n
            end
        end

        if best then
            return { zone = zone, x = best.px, y = best.py, z = best.pz }
        end
    end

    -- with the mesh table: the route point that reaches the most others (the main part of the area)
    local area = meshAreas[zone]
    if area then
        local most = -1
        for _, n in ipairs(byZone[zone] or {}) do
            if n.mi and n.kind ~= 'mech' then
                local count = 0
                for j = 1, area.n do
                    count = count + (area.all[(n.mi - 1) * area.n + j] >= 0 and 1 or 0)
                end

                if count > most or (count == most and n.mi < best.mi) then
                    best, most = n, count
                end
            end
        end

        if best then
            return { zone = zone, x = best.px, y = best.py, z = best.pz }
        end
    end

    local x, y, z, count = 0, 0, 0, 0
    for _, n in ipairs(byZone[zone] or {}) do
        if n.kind == 'entry' then
            x, y, z, count = x + n.x, y + n.y, z + n.z, count + 1
        end
    end

    count = math.max(count, 1)
    return { zone = zone, x = x / count, y = y / count, z = z / count }
end

-- Al'Taieu and what lies behind it: its portals and updraft made it the quickest way from Tahrongi to
-- Qufim, through monsters that see through Sneak and Invisible. Only a trip from or to one of these goes in.
-- (Temenos and Apollyon: the only way out is over Al'Taieu)
local sea =
{
    altaieu                = true,
    grand_palace_of_huxzoi = true,
    the_garden_of_ruhmet   = true,
    empyreal_paradox       = true,
    temenos                = true,
    apollyon               = true,
}

local function inSea(zone)
    local z = travel.zones[zone]
    return z ~= nil and sea[z.key] == true
end

-- whether a route may pass through an area: the player's own always, others unless a battlefield, an instance or
-- Dynamis (route.NO_PASS), or an area whose content the server has off (ctx.contentOff)
local function canEnter(zone, target, ctx)
    local z = travel.zones[zone]
    if ctx and ctx.contentOff and ctx.contentOff[zone] then
        return false
    end

    if zone == target then
        return true
    end

    if ctx and ctx.noSea and inSea(zone) then
        return false
    end

    return z ~= nil and not route.NO_PASS[z.type]
end

-- whether the player's access (ctx, its sets made whole by route.find) grants a door's or a line's needs:
-- { keyItem = name or { names } } (all of them), { mission = 'LOG.ID' }, { access = name }; {} or nil: nothing needed.
-- ctx.ignoreLocks grants all (the diagnosis)
local function granted(needs, ctx)
    if not needs or ctx.ignoreLocks then
        return true
    end

    local ki = needs.keyItem
    for _, k in ipairs(type(ki) == 'table' and ki or { ki }) do
        if not ctx.keyItems[k] then
            return false
        end
    end

    return (not needs.mission or ctx.missions[needs.mission]) and (not needs.access or ctx.access[needs.access])
end

-- every key item, mission and scripted access the table's doors, gated lines and scenes need, for a caller that fills
-- ctx.keyItems, ctx.missions and ctx.access: { keyItems = { names }, missions = { 'LOG.ID' }, access = { names } }
function route.needsList()
    ensure()
    local out = { keyItems = {}, missions = {}, access = {} }
    local seen = { keyItems = {}, missions = {}, access = {} }
    local function add(needs)
        local ki = needs and needs.keyItem
        local values = {
            keyItems = type(ki) == 'table' and ki or { ki },
            missions = { needs and needs.mission },
            access   = { needs and needs.access },
        }
        for field, list in pairs(values) do
            for _, v in ipairs(list) do
                if not seen[field][v] then
                    seen[field][v] = true
                    table.insert(out[field], v)
                end
            end
        end
    end

    for _, list in pairs(doorOf) do
        for _, d in ipairs(list) do
            add(d.needs)
        end
    end

    for _, list in pairs(sceneOf) do
        for _, sc in ipairs(list) do
            add(sc.needs)
        end
    end

    for _, g in ipairs(mesh.gates or {}) do
        add(g.needs)
    end

    for _, list in pairs(out) do
        table.sort(list)
    end

    return out
end

-- a binary heap of { t, state }
local function push(heap, t, state)
    local i = #heap + 1
    heap[i] = { t, state }
    while i > 1 do
        local p = math.floor(i / 2)
        if heap[p][1] <= heap[i][1] then
            break
        end

        heap[p], heap[i] = heap[i], heap[p]
        i = p
    end
end

local function pop(heap)
    local top = heap[1]
    local last = table.remove(heap)
    if #heap > 0 then
        heap[1] = last
        local i = 1
        while true do
            local l, r, s = i * 2, i * 2 + 1, i
            if l <= #heap and heap[l][1] < heap[s][1] then
                s = l
            end

            if r <= #heap and heap[r][1] < heap[s][1] then
                s = r
            end

            if s == i then
                break
            end

            heap[s], heap[i] = heap[i], heap[s]
            i = s
        end
    end

    return top
end

-- a position that is not a route point (the start, the target) as a node, with its route.LOOSE_POINTS nearest route
-- points (near: see nearestPoints; empty without the mesh table). It has no route point of its own (mi nil)
local function looseNode(p, kind, id)
    local n = { zone = p.zone, x = p.x, y = p.y, z = p.z, px = p.x, py = p.y, pz = p.z, kind = kind, id = id }
    local area = meshAreas[p.zone]
    n.near = {}
    if area then
        -- only route points of a region that reaches it (or that it reaches): never the nearest one when that is on a floor
        -- above, across a cliff or behind a door
        local allow, reg, pts, maybe = regionFilter(p.zone, p, kind)
        n.region, n.regions = reg, maybe
        n.near = nearestPoints(area, p.x, p.y, p.z, route.LOOSE_POINTS, allow)

        -- and those of its own region: the nearest ones, behind a one-way door or up a drop, may crowd them out (Halvung)
        local first = n.near[1]
        local function own(i)
            return pts[i] == reg
        end

        local mine = false
        for i = 1, first and pts and pts[first.i] ~= reg and area.n or 0 do
            mine = mine or own(i)
        end

        if mine then
            for _, c in ipairs(nearestPoints(area, p.x, p.y, p.z, route.LOOSE_POINTS, own)) do
                n.near[#n.near + 1] = c
            end
        end
    end

    return n
end

-- The search (Dijkstra on time). Its state s: best[state] (seconds, and what its warps had to save), prev[state] (how it got there), the heap, the
-- trip's ends (from, to, startNode, goalNode), ctx and the speeds. States are node id * 2 + m (m 1: it has a rental
-- chocobo); the start is node 0, the target node -1, its states goalStates[m].
local function nodeOf(s, id)
    if id == 0 then
        return s.startNode
    elseif id == -1 then
        return s.goalNode
    elseif s.homeNode ~= nil and id == s.homeNode.id then
        return s.homeNode
    end

    return nodes[id]
end

local warpKinds = { hp = true, guide = true, outpost = true }

local function relax(s, t, fromState, state, how, extra, via)
    local before = s.prev[fromState]
    local warps = before and before.warps or 0
    if warpKinds[how] then
        t, warps = t + route.WARP_SAVES, warps + 1
    end

    if s.best[state] == nil or t < s.best[state] then
        s.best[state] = t
        s.prev[state] = { from = fromState, how = how, extra = extra, via = via, warps = warps }
        push(s.heap, t, state)
    end
end

-- the seconds it takes to get to a state
local function secondsTo(s, state)
    local p = s.prev[state]
    return s.best[state] - (p and p.warps or 0) * route.WARP_SAVES
end

-- a walk the traveller found barred (ctx.closed: { zone, from, to, goal }; a monster it cannot pass): not from
-- where it stands, not from where that walk began, and not by a stop on the way. One that comes to `to` from another side
-- (another zone line, a warp) may.
local function shut(s, state, node, other)
    for _, c in ipairs(s.ctx.closed or {}) do
        local toIt = c.zone == node.zone and
            ((c.goal and other == s.goalNode) or (not c.goal and math.abs(other.px - c.to.x) + math.abs(other.pz - c.to.z) < route.SHUT_YALMS))
        local before = toIt and s.prev[state] or nil
        if
            toIt and
            (before == nil or before.how == 'move' or
            math.abs(node.px - c.from.x) + math.abs(node.pz - c.from.z) < route.SHUT_YALMS)
        then
            return true
        end
    end

    return false
end

-- Moves inside the area: to every spot of it, and to the player when this is the player's area. It rides where riding is
-- allowed: on its rental chocobo, or on its own mount when mounts are on and its level allows.
local function areaMoves(s, t, state, node, m)
    local ctx, z = s.ctx, travel.zones[node.zone]
    local mode = 'foot'
    if z and z.ride and m == 1 then
        mode = 'ride'
    elseif z and z.ride and ctx.mounts and (ctx.level or 1) >= route.RIDE_LEVEL then
        mode = 'mount'
    end

    local speed = mode == 'foot' and s.runSpeed or s.rideSpeed
    for _, other in ipairs(byZone[node.zone] or {}) do
        if other ~= node and not (ctx.closed and shut(s, state, node, other)) then
            -- (looked at for every two points of an area: its table is made only for a way that is faster)
            local len, i, j = moveLength(node, other, ctx)
            local id = other.id * 2 + m
            if len and t + len / speed < (s.best[id] or math.huge) then
                relax(s, t + len / speed, state, id, 'move', mode, i and { i, j })
            end
        end
    end

    if node.zone ~= s.to.zone or (ctx.closed and shut(s, state, node, s.goalNode)) then
        return
    end

    local len, i, j = moveLength(node, s.goalNode, ctx)
    if len then
        relax(s, t + len / speed, state, goalStates[m], 'move', mode, i and { i, j })
    end
end

-- Mechanisms, doors and scenes at this node: a lift, geyser or warp pad places it across after its fixed time; a door
-- passes when the player's access grants what it needs; a scene (an event that moves you to another area) on the same
-- terms, and only into an area it may enter. A scene ends a rental chocobo ride.
local function passages(s, t, state, id, m)
    for _, mc in ipairs(mechOf[id] or {}) do
        relax(s, t + mc.seconds, state, mc.to.id * 2 + m, 'mechanism', mc)
    end

    for _, dr in ipairs(doorOf[id] or {}) do
        if granted(dr.needs, s.ctx) then
            relax(s, t + dr.seconds, state, dr.to.id * 2 + m, 'door', dr)
        end
    end

    for _, sc in ipairs(sceneOf[id] or {}) do
        if granted(sc.needs, s.ctx) and canEnter(sc.to.zone, s.to.zone, s.ctx) then
            relax(s, t + sc.seconds, state, sc.to.id * 2, 'scene', sc)
        end
    end
end

-- Over the zone line at an exit: a gated line (a key item, a mission step) passes on the player's access. A rental
-- chocobo stays under it where the next area allows riding.
local function crossLine(s, t, state, node, m)
    if
        granted(node.gate and node.gate.needs, s.ctx) and
        canEnter(node.to, s.to.zone, s.ctx)
    then
        local nextZone = travel.zones[node.to]
        local keep = (m == 1 and nextZone and nextZone.ride) and 1 or 0
        relax(s, t + route.ZONE_LINE_S, state, node.entry.id * 2 + keep, 'line')
    end
end

-- A warp from here: Home Point to Home Point, Survival Guide to Survival Guide, the player's own nation teleporter or
-- the Jeuno warper to an outpost, each only where the player's settings and what the player has touched allow.
local function warp(s, t, state, node)
    local ctx, kind = s.ctx, node.kind
    local targets, set, how = nil, nil, nil
    if kind == 'hp' and ctx.homepointWarp then
        targets, set, how = byKind.hp, ctx.homepoints, 'hp'
    elseif kind == 'guide' and ctx.guideWarp then
        targets, set, how = byKind.guide, ctx.guides, 'guide'
    elseif
        (kind == 'tele' and node.nation == ctx.nation) or
        (kind == 'warper' and ctx.jeunoWarper)
    then
        targets, set, how = byKind.outpost, ctx.outposts, 'outpost'
    end

    for _, other in ipairs(targets or {}) do
        if
            other ~= node and
            set[other.index or other.region] and
            canEnter(other.zone, s.to.zone, ctx)
        then
            relax(s, t + route.WARP_S, state, other.id * 2, how)
        end
    end
end

-- a white mage in this town sends it to a crag, or to one of the other three places (once in a search: the first town it
-- comes to is where it asks soonest)
local function teleport(s, t, state, node)
    if s.asked or not route.MAGE_TOWNS[node.zone] then
        return
    end

    s.asked = true
    for _, other in ipairs(byKind.spell or {}) do
        if s.ctx.teleports[other.spell] and canEnter(other.zone, s.to.zone, s.ctx) then
            relax(s, t + route.TELEPORT_S, state, other.id * 2, 'spell')
        end
    end
end

-- whether ctx holds a ship's pass: its ctx field, or one of its ticket key items (a loop over them)
local function hasPass(ship, ctx)
    if
        not ship.pass or
        ctx.ignorePasses or
        ctx[route.PASSES[ship.pass] or '']
    then
        return true
    end

    for _, k in ipairs(route.TICKETS[ship.pass] or {}) do
        if ctx.keyItems[k] then
            return true
        end
    end

    return false
end

-- A rental chocobo at a renter (the license and the renter's level; a town renter sends it out to its field spot), or
-- a boat, airship, barge or the Manaclipper at a dock (its pass or ticket), after the wait for the next departure (the real one when ctx.now is known).
local function rentOrSail(s, t, state, node, m)
    local ctx = s.ctx
    if
        node.kind == 'renter' and
        m == 0 and
        ctx.chocoboLicense and
        (ctx.level or 1) >= node.level
    then
        relax(s, t + route.RENT_S, state, (node.out or node).id * 2 + 1, 'rent', node.zone)
    elseif node.kind == 'dock' then
        local ship = node.ship
        if hasPass(ship, ctx) and not (ctx.contentOff and ctx.contentOff[node.land.zone]) then
            local wait = ship.every / 2
            if ctx.now then
                wait = (ship.depart - (ctx.now + secondsTo(s, state))) % ship.every
            end

            relax(s, t + wait + ship.voyage, state, node.land.id * 2, 'ship', { ship = ship, wait = wait })
        end
    end
end

-- The path to the fastest target state: a list of steps { node, m, t, how, extra, via } from the start to the target, or
-- nil.
local function pathOf(s)
    local best = s.best
    local goal = best[-1] and -1 or best[-2] and -2 or nil
    if best[-1] and best[-2] and best[-2] < best[-1] then
        goal = -2
    end

    if not goal then
        return nil
    end

    local steps = {}
    local state = goal
    while state do
        local p = s.prev[state]
        local id = state < 0 and -1 or math.floor(state / 2)
        local m = state < 0 and (-1 - state) % 2 or state % 2
        local step = { node = nodeOf(s, id), m = m, t = secondsTo(s, state) }
        step.how, step.extra, step.via = p and p.how, p and p.extra, p and p.via
        table.insert(steps, 1, step)
        state = p and p.from
    end

    return steps
end

-- Dijkstra on time from `from` to `to` under ctx. Returns the steps (pathOf), or nil.
local function search(from, to, ctx)
    local s = {
        from      = from,
        to        = to,
        ctx       = ctx,
        startNode = looseNode(from, 'start', 0),
        goalNode  = looseNode(to, 'target', -1),
        runSpeed  = ctx.runSpeed or route.RUN_SPEED,
        rideSpeed = ctx.rideSpeed or route.RIDE_SPEED,
        best      = { [0] = 0 },
        prev      = {},
        heap      = {},
    }
    push(s.heap, 0, 0)
    if from.home ~= nil and canEnter(from.home.zone, to.zone, ctx) then
        s.homeNode = looseNode(from.home, 'start', #nodes + 1)
        relax(s, route.SCROLL_S, 0, s.homeNode.id * 2, 'scroll')
    end

    while #s.heap > 0 do
        local top = pop(s.heap)
        local t, state = top[1], top[2]
        if state < 0 then
            break -- (the player reached)
        elseif t <= s.best[state] then
            local id, m = math.floor(state / 2), state % 2
            local node = nodeOf(s, id)
            areaMoves(s, t, state, node, m)
            passages(s, t, state, id, m)
            teleport(s, t, state, node)
            if node.kind == 'exit' then
                crossLine(s, t, state, node, m)
            elseif node.kind == 'renter' or node.kind == 'dock' then
                rentOrSail(s, t, state, node, m)
            else
                warp(s, t, state, node)
            end
        end
    end

    return pathOf(s)
end

local modeWords = { foot = 'on foot', ride = 'by chocobo', mount = 'on its mount' }

-- the steps as legs in plain words
local function legsOf(steps, from, to)
    local legs = {}
    local cur = nil
    local function close()
        if not cur then
            return
        end

        -- the areas it passes through: "A", "A and B", "A, B and C", "A, B and 3 more areas"
        -- (one crossed twice is named once)
        local names, named = {}, {}
        for _, z in ipairs(cur.zones) do
            if z ~= to.zone and z ~= from.zone and not named[z] then
                names[#names + 1] = route.name(z)
                named[z] = true
            end
        end

        local through = names[1]
        if #names > 3 then
            through = string.format('%s, %s and %d more areas', names[1], names[2], #names - 2)
        elseif #names > 1 then
            through = string.format('%s and %s', table.concat(names, ', ', 1, #names - 1), names[#names])
        end

        cur.text = through and string.format('%s through %s', modeWords[cur.mode], through) or modeWords[cur.mode]
        if cur.seconds >= 1 then
            legs[#legs + 1] = cur
        end

        cur = nil
    end

    for i = 2, #steps do
        local s, before = steps[i], steps[i - 1]
        local dt = s.t - before.t
        if s.how == 'move' then
            if cur and cur.mode ~= s.extra then
                close()
            end

            cur = cur or { kind = 'travel', mode = s.extra, zones = {}, seconds = 0 }
            cur.seconds = cur.seconds + dt
            if cur.zones[#cur.zones] ~= s.node.zone then
                cur.zones[#cur.zones + 1] = s.node.zone
            end
        elseif s.how == 'line' or s.how == 'scene' or s.how == 'mechanism' or s.how == 'door' then
            if cur then
                cur.seconds = cur.seconds + dt
            elseif s.how == 'line' or s.how == 'scene' then
                legs[#legs + 1] = { kind = 'line', seconds = dt, text = string.format('into %s', route.name(s.node.zone)) }
            else
                legs[#legs + 1] = { kind = s.how, seconds = dt, text = string.format('the %s', s.extra.name) }
            end
        else
            close()
            local leg = { kind = s.how, seconds = dt, zone = s.node.zone }
            if s.how == 'hp' then
                leg.text = string.format('Home Point to %s', route.name(s.node.zone))
            elseif s.how == 'scroll' then
                leg.text = string.format('warp scroll to %s', route.name(s.node.zone))
            elseif s.how == 'guide' then
                leg.text = string.format('Survival Guide to %s', route.name(s.node.zone))
            elseif s.how == 'outpost' then
                leg.text = string.format('outpost warp to %s', route.name(s.node.zone))
            elseif s.how == 'spell' then
                local name = s.node.spell
                leg.text = string.format('Teleport-%s%s', name:sub(1, 1), name:sub(2):lower())
            elseif s.how == 'rent' then
                leg.text = string.format('rents a chocobo in %s', route.name(s.extra))
            elseif s.how == 'ship' then
                leg.kind = s.extra.ship.kind
                leg.wait = s.extra.wait
                leg.text = string.format('the %s to %s', s.extra.ship.kind, route.name(s.node.zone))
            end

            legs[#legs + 1] = leg
        end
    end

    close()
    return legs
end

-- where it comes into the player's area: the last step that changed area or warped (everything after it is moving
-- inside that area, a mechanism or a door there included), or its start when it is there already. by: gate (a zone
-- line), scene (an event that moved it), hp, guide, outpost, scroll, ship, rent or start. Renting a chocobo where it
-- stands does not count.
local function arrivalOf(steps, to)
    for i = #steps, 2, -1 do
        local s = steps[i]
        if
            s.how ~= 'move' and
            s.how ~= 'mechanism' and
            s.how ~= 'door' and
            not (s.how == 'rent' and s.node.zone == steps[i - 1].node.zone)
        then
            local a = {
                zone  = to.zone,
                x     = s.node.px,
                y     = s.node.py,
                z     = s.node.pz,
                by    = s.how == 'line' and 'gate' or s.how,
                t     = s.t,
                index = i,
            }
            if s.how == 'line' then
                a.fromZone = s.node.from
            end

            return a
        end
    end

    local s = steps[1]
    return { zone = to.zone, x = s.node.px, y = s.node.py, z = s.node.pz, by = 'start', t = 0, index = 1 }
end

local stretchModes = { hp = 'warp', guide = 'warp', outpost = 'warp', spell = 'warp', scroll = 'warp' }

-- The route as stretches, in order, for a trip that moves a body over time (and can re-route from where it is):
--   { mode, how, area, toArea, from = { x, y, z }, to = { x, y, z }, t0, t1, points, wait }
--   mode: foot, ride, mount (moving inside `area`), line (a zone line), warp (how: hp, guide, outpost, spell, scroll), rent (at
--   the counter, maybe sent out to a field spot), ship. from and to: positions (on the mesh for route points); toArea:
--   the area it ends in (= area for a move). t0, t1: seconds from the trip start. points (moves on the mesh): { i, j } route
--   point indexes. mode mechanism: a lift, geyser or warp pad
--   inside `area` (name), the body is placed from `from` to `to` at t1; mode door: a door the same way (name). A scene
--   (an event that moves you to another area) is mode line, how 'scene' (name). Each stretch ends where and when the
--   next begins.
local function stretchesOf(steps)
    local list = {}
    for i = 2, #steps do
        local s, before = steps[i], steps[i - 1]
        local a, b = before.node, s.node
        local st = {
            how    = s.how,
            area   = a.zone,
            toArea = b.zone,
            from   = { x = a.px, y = a.py, z = a.pz },
            to     = { x = b.px, y = b.py, z = b.pz },
            t0     = before.t,
            t1     = s.t,
        }
        if s.how == 'move' then
            st.mode, st.points = s.extra, s.via
        elseif s.how == 'ship' then
            st.mode, st.wait = 'ship', s.extra.wait
        elseif s.how == 'mechanism' or s.how == 'door' then
            st.mode, st.name = s.how, s.extra.name
        elseif s.how == 'scene' then
            st.mode, st.name = 'line', s.extra.name
        else
            st.mode = stretchModes[s.how] or s.how
        end

        list[#list + 1] = st
    end

    -- each stretch starts where the one before ended (the same table)
    for i = 2, #list do
        list[i].from = list[i - 1].to
    end

    return list
end

local function copy(t)
    local c = {}
    for k, v in pairs(t or {}) do
        c[k] = v
    end

    return c
end

-- why there is no route: the first move with no walking path on the mesh, on a route found with straight lines
-- (the area, why)
local function firstGap(steps, ctx)
    for i = 2, #steps do
        local s, before = steps[i], steps[i - 1]
        if s.how == 'move' and not moveLength(before.node, s.node, ctx) then
            return before.node.zone, string.format('no walking path inside %s', route.name(before.node.zone))
        end
    end

    return nil
end

-- the areas behind the doors that open in the course of the Chains of Promathia missions (travel_ctx.lua)
local copWays =
{
    telepoint_holla = 'Promyvion-Holla',
    telepoint_dem   = 'Promyvion-Dem',
    telepoint_mea   = 'Promyvion-Mea',
    vahzl           = 'Promyvion-Vahzl',
    sacrarium       = 'the Sacrarium',
    huxzoi          = 'the Grand Palace of Hu\'Xzoi',
    ruhmet_back     = 'the way back from the Garden of Ru\'Hmet',
}

-- What a door, a line or a scene needs, in plain words ('CAST_METAL_PLATE': 'needs the key item Cast Metal Plate').
-- A loop over the names, kept apart so firstLock stays readable.
local function needsText(needs)
    local log, id = (needs.mission or ''):match('^(%w+)%.(.+)$')
    local names = {}
    for _, k in ipairs(type(needs.keyItem) == 'table' and needs.keyItem or { needs.keyItem or id }) do
        names[#names + 1] = k:lower():gsub('_', ' '):gsub('(%a)(%w*)', function(first, rest)
            return string.format('%s%s', first:upper(), rest)
        end)
    end

    if needs.keyItem then
        return string.format('needs the key item%s %s', #names > 1 and 's' or '', table.concat(names, ', '))
    elseif needs.mission then
        return string.format('needs the %s mission %s done', log, names[1])
    end

    if copWays[needs.access] then
        return string.format('your Promathia missions do not open %s now', copWays[needs.access])
    end

    return string.format('needs access (%s) the player does not have', needs.access)
end

-- why there is no route: the first missing pass or ticket, or door / line / scene need the player's access does not grant,
-- on a route found with them ignored (the area it stops at, why)
local function firstLock(steps, ctx)
    for i = 2, #steps do
        local s, before = steps[i], steps[i - 1]
        local gate = s.how == 'line' and before.node.gate
        local needs = gate and gate.needs
        local what = gate and gate.name
        if s.how == 'door' or s.how == 'scene' then
            needs, what = s.extra.needs, s.extra.name
        end

        if needs and not granted(needs, ctx) then
            return s.node.zone, string.format('%s, the %s', needsText(needs), what)
        end

        if s.how == 'ship' and not hasPass(s.extra.ship, ctx) then
            return s.node.zone, string.format('needs %s', passWords[s.extra.ship.pass])
        end
    end

    return nil
end

-- What is missing when no search finds a way, even with every need, pass and mesh gap ignored: nothing leads into the
-- player's area, nothing leads out of the start's, or the two are simply not joined (a loop over the area's nodes).
local function noWayText(from, to)
    local intoKinds = { entry = true, land = true, hp = true, guide = true, outpost = true, spell = true, rentout = true }
    local outKinds = { exit = true, dock = true, hp = true, guide = true, tele = true, warper = true }
    local into, out = false, false
    for _, n in ipairs(byZone[to.zone] or {}) do
        into = into or intoKinds[n.kind] or n.sceneIn or false
    end

    for _, n in ipairs(byZone[from.zone] or {}) do
        out = out or outKinds[n.kind] or sceneOf[n.id] ~= nil
    end

    if not into then
        return string.format('no zone line, warp or event in the travel data leads into %s', route.name(to.zone))
    elseif not out then
        return string.format('no zone line or event in the travel data leads out of %s', route.name(from.zone))
    end

    return string.format('the travel data joins no way from %s to %s', route.name(from.zone), route.name(to.zone))
end

-- Is this place in a Promyvion past its first floor: no way in (a scene, or a zone line from an area a route may pass: not the
-- Spire's) walks there. The floors open for a few minutes after a Memory Receptacle dies: not a place to call into
function route.pastFirstFloor(p)
    ensure()
    local z = travel.zones[p.zone]
    if z == nil or not z.key:find('^promyvion') then
        return false
    end

    local goal, open = looseNode(p, 'target', -1), { keyItems = {}, missions = {}, access = {} }
    for _, n in ipairs(byZone[p.zone] or {}) do
        local way = n.sceneIn or (n.kind == 'entry' and canEnter(n.from, -1))
        if way and moveLength(n, goal, open) then
            return false
        end
    end

    return true
end

-- a Spire: reached only from the last floor of its Promyvion
function route.spire(zone)
    local z = travel.zones[zone]
    return z ~= nil and z.key:find('^spire') ~= nil
end

-- No route: say why. A lock, a pass or a door's need first (on the mesh), then a gap in the mesh: a door cut out of
-- the mesh is also a gap when the mesh is ignored, and the need is the real reason.
local function whyNot(from, to, run)
    if route.pastFirstFloor(to) then
        return {
            ok = false, reason = 'unrealistic', zone = to.zone, name = route.name(to.zone),
            why = 'Call your party before you cross a memory stream.',
        }
    end

    local loose = copy(run)
    loose.ignoreLocks, loose.ignorePasses = true, true
    local steps = search(from, to, loose)
    local at, why = nil, nil
    if steps then
        at, why = firstLock(steps, run)
    end

    if not at then
        loose.ignoreLocks, loose.ignorePasses, loose.ignoreMesh = nil, nil, true
        steps = search(from, to, loose)
        if steps then
            at, why = firstGap(steps, run)
        end
    end

    if not at then
        loose.ignoreLocks, loose.ignorePasses = true, true
        steps = search(from, to, loose)
        if steps then
            at, why = firstLock(steps, run)
        end

        if steps and not at then
            at, why = firstGap(steps, run)
        end
    end

    return {
        ok = false, reason = 'unreachable', zone = to.zone, name = route.name(to.zone), why = why or noWayText(from, to),
        at = at,
    }
end

-- The trips refused before any search, or nil: an area the travel data does not know (reason 'unknown'), the player
-- at sea (a boat, an airship, a barge or the Manaclipper on its way: the member comes once it lands), or in a
-- battlefield, an instance, a cloister or Dynamis (reason 'battlefield': never called in, the player organizes first,
-- and not retargeted to the area outside). Kept apart from route.find for its list of the areas at sea.
local function refusal(from, to, ctx)
    local fz, tz = travel.zones[from.zone], travel.zones[to.zone]
    local result = { ok = false, reason = 'unreachable', zone = to.zone, name = route.name(to.zone) }
    if not tz or tz.key == 'unknown' or not fz or fz.key == 'unknown' then
        local which = (not tz or tz.key == 'unknown') and to.zone or from.zone
        result.reason, result.zone, result.name = 'unknown', which, route.name(which)
        result.why = string.format('area %d is not in the travel data', which)
        return result
    end

    -- an area whose content the server has off (ctx.contentOff) is never a destination. A member left in one may still leave
    -- it: its routes never come back in (canEnter)
    if ctx.contentOff and ctx.contentOff[to.zone] then
        result.why = string.format('%s is not part of this world (its content is off)', route.name(to.zone))
        return result
    end

    if route.atSea(to.zone) then
        result.why = 'you are at sea; call it when the ship lands'
        return result
    end

    if route.NO_PASS[tz.type] or ctx.inBattlefield then
        result.reason, result.why = 'battlefield', 'Call your party before you enter a battlefield.'
        return result
    end

    return nil
end

-- The fastest route from `from` to `to` ({ zone, x, y, z }; a missing position: route.spot), see the header.
-- No route: { ok = false, reason, zone, name, why, at }. reason 'unreachable': zone is the player's area, `at` the area
-- behind the lock or pass that stops it (if any).
function route.find(from, to, ctx)
    ensure()
    ctx = ctx or {}
    local home = from.home
    if from.x == nil then
        from = route.spot(from.zone)
    end

    if home ~= nil then
        home = home.x ~= nil and home or route.spot(home.zone)
        from = { zone = from.zone, x = from.x, y = from.y, z = from.z, home = home }
    end

    if to.x == nil then
        to = route.spot(to.zone)
    end

    local refused = refusal(from, to, ctx)
    if refused then
        return refused
    end

    -- the sets made whole: `true` holds every key, a missing set none
    local run = copy(ctx)
    for _, field in ipairs(setFields) do
        run[field] = (ctx[field] == true and everything) or (type(ctx[field]) == 'table' and ctx[field]) or {}
    end

    run.noSea = not inSea(from.zone) and not inSea(to.zone)
    local steps = search(from, to, run)
    if steps then
        local legs = legsOf(steps, from, to)
        local arrival = arrivalOf(steps, to)
        local last = steps[#steps]
        local words = {}
        for _, leg in ipairs(legs) do
            words[#words + 1] = leg.text
        end

        return {
            ok             = true,
            seconds        = arrival.t,
            walkIn         = last.t - arrival.t,
            total          = last.t,
            arrival        = arrival,
            mounted        = last.extra == 'ride' or last.extra == 'mount',
            legs           = legs,
            summary        = #words > 0 and table.concat(words, ', then ') or 'already there',
            stretches      = stretchesOf(steps),
            arrivalStretch = arrival.index - 1,
        }
    end

    if run.noReason then
        return { ok = false, reason = 'unreachable', zone = to.zone, name = route.name(to.zone) }
    end

    return whyNot(from, to, run)
end

-- one line for the player, e.g. "Ayame is on the way from Windurst Waters: Home Point to Selbina, then on foot. About
-- 3 min."
function route.describe(who, from, res)
    if res.ok then
        return string.format('%s is on the way from %s: %s. About %d min.', who, route.name(from.zone), res.summary,
            math.max(1, math.floor(res.total / 60 + 0.5)))
    elseif res.reason == 'battlefield' or res.reason == 'unrealistic' then
        return string.format("%s can't join you in %s. %s", who, res.name, res.why)
    end

    return string.format("%s can't reach you in %s (%s). %s waits in %s and comes when you are somewhere it can reach.",
        who, res.name, res.why, who, route.name(from.zone))
end

return route
