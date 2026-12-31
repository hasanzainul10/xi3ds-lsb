-- Realistic travel: the route finder (travel_route.lua) on the generated data (travel_data.lua, gates_data.lua,
-- travel_mesh.lua). Example trips against plausible ranges, not exact numbers. Then the walking table: lengths used in both
-- directions, every route point in it, the stretch list a trip moves a body along, and the hand entries
-- (travel_mesh_hand.txt, by travel_mesh_witness.lua): the Selbina pier, the Jugner enclave, the Metalworks lift, a re-snapped
-- Pso'Xja line, every entry used; the wall rule, La Theine's ravine through Ordelle's Caves, the battlefield refusal, doors
-- that need a key item, one-way doors, gated lines, the Chateau d'Oraguille gate; the barges and the Manaclipper (tickets),
-- scenes (Heaven's Tower, Delkfutt's Tower, the Hall of Transference and Promyvion by CoP progress), the reasons for no
-- route, a failed data load, loose ends (the best nearby route points), barred walks, the warp scroll. Run with LuaJIT:
--   luajit test_travel_route.lua <server root>
local root = assert(arg[1], 'usage: test_travel_route.lua <server root>')
local passed, failed = 0, 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local route = dofile(string.format('%s/modules/custom/lua/travel_route.lua', root))
local travel = dofile(string.format('%s/modules/custom/lua/travel_data.lua', root))
local gatesData = dofile(string.format('%s/modules/custom/lua/gates_data.lua', root))
local mesh = dofile(string.format('%s/modules/custom/lua/travel_mesh.lua', root))
route.setData(travel, gatesData, mesh)

local function zone(key)
    return assert(route.zoneId(key), key)
end

local function trip(fromKey, toKey, ctx)
    local res = route.find({ zone = zone(fromKey) }, { zone = zone(toKey) }, ctx)
    local line = route.describe('Ayame', { zone = zone(fromKey) }, res)
    io.write(string.format('  %s -> %s: %s\n', fromKey, toKey, line))
    return res
end

local function minutes(res)
    return res.ok and res.total / 60 or -1
end

local function hasLeg(res, kind, mode)
    for _, leg in ipairs(res.legs or {}) do
        if leg.kind == kind and (mode == nil or leg.mode == mode) then
            return leg
        end
    end

    return nil
end

local function hasStretch(res, mode, name)
    for _, st in ipairs(res.stretches or {}) do
        if
            st.mode == mode and
            (name == nil or (st.name or ''):find(name, 1, true))
        then
            return st
        end
    end
end

local function between(v, lo, hi, label)
    check(v >= lo and v <= hi, string.format('%s: %.1f not in %s-%s', label, v, lo, hi))
end

-- ---------------------------------------------------------------- the data
local count = function(t)
    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end

    return n
end

check(count(travel.zones) > 250, 'travel_data: zones')
check(count(travel.homepoints) > 100, 'travel_data: home points')
check(count(travel.guides) > 80, 'travel_data: survival guides')
check(#travel.ships == 21, 'travel_data: 14 boat and airship legs, 5 barge legs, 2 Manaclipper legs')
check(travel.locked == nil and travel.special == nil, 'travel_data: no lock list (gates in the mesh table instead)')
check(#travel.teleporters == 3, 'travel_data: three nation teleporters')
check(travel.zones[zone('valkurm_dunes')].ride and not travel.zones[zone('selbina')].ride, 'riding: Valkurm yes, Selbina no')
check(not travel.zones[zone('kuftal_tunnel')].ride, 'riding: no dungeon')
for _, s in ipairs(travel.ships) do
    check(s.voyage > 0 and s.voyage < s.every and s.depart >= 0 and s.depart < s.every,
        string.format('ship %s: departure and voyage inside the cycle', s.run))
end

-- the Selbina - Mhaura boat sails about 945 s every 1,152 s; an airship about 263-293 s every 864 s (design 4.3)
for _, s in ipairs(travel.ships) do
    if s.run == 'selbina_mhaura_boat' then
        check(s.every == 1152 and s.voyage == 945, 'Selbina boat: every 1152, voyage 945')
    elseif s.run == 'windurst_jeuno_airship' then
        check(s.every == 864 and s.voyage == 263, 'Windurst airship: every 864, voyage 263')
    end
end

-- ---------------------------------------------------------------- 1. San d'Oria to Valkurm Dunes (4 zone lines)
io.write('San d\'Oria to Valkurm\n')
local foot = trip('southern_san_doria', 'valkurm_dunes', { level = 30 })
check(foot.ok, 'Sandy to Valkurm on foot: a route')
between(minutes(foot), 12, 30, 'Sandy to Valkurm on foot (design: about 19 min)')
check(not foot.mounted and foot.arrival.by == 'gate' and foot.arrival.fromZone == zone('la_theine_plateau'),
    'Sandy to Valkurm on foot: comes in from La Theine, on foot')
check(foot.summary:find('La Theine Plateau', 1, true) ~= nil, 'Sandy to Valkurm: the legs name La Theine')

local ride = trip('southern_san_doria', 'valkurm_dunes', { level = 30, chocoboLicense = true })
check(ride.ok and ride.mounted, 'Sandy to Valkurm with the license: arrives on its chocobo')
between(minutes(ride), 6, 15, 'Sandy to Valkurm by chocobo (design: about 10 min)')
check(hasLeg(ride, 'rent') ~= nil and hasLeg(ride, 'travel', 'ride') ~= nil, 'Sandy to Valkurm: rents, then rides')
check(ride.total < foot.total, 'riding is faster than running')

-- ---------------------------------------------------------------- 2. Windurst to Valkurm, with and without Home Points
io.write('Windurst to Valkurm\n')
local far = trip('windurst_woods', 'valkurm_dunes', { level = 30 })
check(far.ok, 'Windurst to Valkurm overland: a route')
between(minutes(far), 30, 70, 'Windurst to Valkurm overland (design: about 54 min, or the Mhaura boat)')
check(hasLeg(far, 'hp') == nil, 'no Home Point warp without the setting')

local selbinaHp = 43
check(travel.homepoints[selbinaHp].zone == zone('selbina'), 'Home Point 43 is Selbina #1')
local warp = trip('windurst_woods', 'valkurm_dunes', { level = 30, homepointWarp = true, homepoints = { [selbinaHp] = true } })
check(warp.ok and hasLeg(warp, 'hp') ~= nil, 'Windurst to Valkurm: Home Point to Selbina')
between(minutes(warp), 0.5, 5, 'Windurst to Valkurm by Home Point (design: about 2-3 min)')
check(warp.arrival.fromZone == zone('selbina') and not warp.mounted, 'after a Home Point warp: on foot, in from Selbina')

-- the fast-travel settings off: touched Home Points and registered guides go unused
local off = trip('windurst_woods', 'valkurm_dunes', { level = 30, homepointWarp = false, homepoints = true,
    guideWarp = false, guides = true })
check(off.ok and hasLeg(off, 'hp') == nil and hasLeg(off, 'guide') == nil, 'settings off: no warps used')
check(math.abs(off.total - far.total) < 1, 'settings off: the same trip as no warps at all')

-- Home Point teleports on, but the Selbina crystal not touched by the player: overland
local untouched = trip('windurst_woods', 'valkurm_dunes', { level = 30, homepointWarp = true, homepoints = {} })
check(untouched.ok and hasLeg(untouched, 'hp') == nil, 'Home Points not touched: not used')

-- Survival Guide: Port Windurst's guide to Valkurm's
local guide = trip('port_windurst', 'valkurm_dunes', { level = 30, guideWarp = true, guides = { [11] = true } })
check(guide.ok and hasLeg(guide, 'guide') ~= nil and minutes(guide) < 5, 'Survival Guide to Valkurm Dunes')

-- outpost warp: a San d'Orian with Zulkheim's outpost, from Northern San d'Oria's teleporter
local op = trip('southern_san_doria', 'valkurm_dunes', { level = 30, nation = 0, outposts = { [1] = true } })
check(op.ok and hasLeg(op, 'outpost') ~= nil and minutes(op) < 8, 'outpost warp to Valkurm Dunes')
-- A white mage's Teleport, from a town
local spell = trip('southern_san_doria', 'valkurm_dunes', { level = 30, teleports = { HOLLA = true } })
check(spell.ok and hasLeg(spell, 'spell') ~= nil and minutes(spell) < minutes(foot), 'Teleport-Holla on the way to Valkurm Dunes')
check(spell.summary:find('Teleport-Holla', 1, true) ~= nil, string.format('... in words: %s', spell.summary))
check(hasStretch(spell, 'warp') ~= nil and hasStretch(spell, 'warp').how == 'spell' and hasStretch(spell, 'warp').toArea == zone('la_theine_plateau'),
    '... a warp to the crag')
local field = trip('west_ronfaure', 'valkurm_dunes', { level = 30, teleports = { DEM = true } })
local before = nil
for _, st in ipairs(field.stretches) do
    if st.how == 'spell' then
        before = st.area
    end
end

check(field.ok and (before == nil or route.MAGE_TOWNS[before]), '... only from a town')
local opOther = trip('southern_san_doria', 'valkurm_dunes', { level = 30, nation = 2, outposts = { [1] = true } })
check(opOther.ok and hasLeg(opOther, 'outpost') == nil, 'outpost warp only from the player\'s own nation')

-- ---------------------------------------------------------------- 3. San d'Oria to Windurst, on foot and riding
io.write('San d\'Oria to Windurst\n')
local long = trip('southern_san_doria', 'windurst_waters', { level = 50 })
between(minutes(long), 35, 70, 'Sandy to Windurst on foot (design: about 49 min)')
local longRide = trip('southern_san_doria', 'windurst_waters', { level = 50, chocoboLicense = true })
between(minutes(longRide), 18, 40, 'Sandy to Windurst by chocobo (design: 26 min whole ride, more with renting)')
check(longRide.total < long.total and not longRide.mounted, 'Sandy to Windurst: riding faster, on foot in the city')

-- mounts on versus off (the XIFO mounts feature: ride anywhere riding is allowed, no renting)
local mountOn = trip('southern_san_doria', 'windurst_waters', { level = 50, mounts = true })
check(mountOn.ok and hasLeg(mountOn, 'travel', 'mount') ~= nil and hasLeg(mountOn, 'rent') == nil,
    'mounts on: its own mount, no rental')
check(mountOn.total < long.total, 'mounts on: faster than on foot')
local mountLow = trip('southern_san_doria', 'windurst_waters', { level = 15, mounts = true })
check(math.abs(mountLow.total - long.total) < 1, 'mounts on, level 15: on foot (mounts from level 20)')

-- mounts on: it rides right after a Home Point warp; off: no chocobo there, it runs from the Home Point (Selbina has
-- no renter) ...
local hpMount = trip('windurst_woods', 'valkurm_dunes',
    { level = 50, mounts = true, homepointWarp = true, homepoints = { [selbinaHp] = true } })
local hpFoot = trip('windurst_woods', 'valkurm_dunes',
    { level = 50, chocoboLicense = true, homepointWarp = true, homepoints = { [selbinaHp] = true } })
check(hpMount.ok and hasLeg(hpMount, 'hp') and hpMount.mounted, 'mounts on: rides in after the Home Point warp')
check(hpFoot.ok and hasLeg(hpFoot, 'hp') and not hpFoot.mounted and hasLeg(hpFoot, 'rent') == nil,
    'mounts off: runs from the Home Point')
check(hpMount.total < hpFoot.total, 'mounts on: faster after the warp')
-- ... unless it passes a renter: Home Point to Bastok Mines, a chocobo there out to South Gustaberg
local hpRent = trip('windurst_woods', 'north_gustaberg',
    { level = 50, chocoboLicense = true, homepointWarp = true, homepoints = { [9] = true } })
check(hpRent.ok and hasLeg(hpRent, 'hp') and hasLeg(hpRent, 'rent') and hpRent.mounted, 'after a warp: rents in town')

-- ---------------------------------------------------------------- 4. the Kazham airship, with and without a pass
io.write('Kazham\n')
local noPass = trip('port_jeuno', 'kazham', { level = 50, airshipPass = true })
check(not noPass.ok and noPass.reason == 'unreachable' and noPass.why:find('Kazham', 1, true) ~= nil,
    'Kazham without its pass: unreachable, says the pass')
local pass = trip('port_jeuno', 'kazham', { level = 50, airshipPass = true, kazhamPass = true })
local fly = hasLeg(pass, 'airship')
check(pass.ok and fly ~= nil and pass.arrival.by == 'ship', 'Kazham with the pass: by airship')
between(minutes(pass), 6, 25, 'Port Jeuno to Kazham by airship (about 5 min flight plus the wait)')

-- The boat to Al Zahbi needs the Boarding Permit (Mhaura Zone.lua); the way back needs nothing
local noPermit = trip('mhaura', 'aht_urhgan_whitegate', { level = 75 })
check(not noPermit.ok and noPermit.why:find('boarding permit', 1, true) ~= nil, 'Mhaura to Whitegate without the permit: not by boat, says why')
check(trip('mhaura', 'aht_urhgan_whitegate', { level = 75, keyItems = { BOARDING_PERMIT = true } }).ok, '... with it: by boat')
check(trip('aht_urhgan_whitegate', 'mhaura', { level = 75 }).ok, 'Whitegate to Mhaura: without it')

-- a fixed clock: the wait is the real departure
local DEPART = 813 -- jeuno_kazham_airship leaves at this second of its 864 s cycle
for _, now in ipairs({ 0, 700, 864 * 1000 + 50 }) do
    local res = route.find({ zone = zone('port_jeuno') }, { zone = zone('kazham') },
        { level = 50, airshipPass = true, kazhamPass = true, now = now })
    local before = 0
    local leg
    for _, l in ipairs(res.legs) do
        if l.kind == 'airship' then
            leg = l
            break
        end

        before = before + l.seconds
    end

    check(leg and math.abs(leg.wait - (DEPART - (now + before)) % 864) < 0.01,
        string.format('airship at clock %d: waits for the %d s departure', now, DEPART))
end

-- the airship pass for the capitals: Port Windurst to Port Jeuno by air, or overland without it
local air = trip('port_windurst', 'port_jeuno', { level = 50, airshipPass = true, now = 0 })
local land = trip('port_windurst', 'port_jeuno', { level = 50, now = 0 })
check(air.ok and hasLeg(air, 'airship') and land.ok and not hasLeg(land, 'airship'), 'no pass, no airship')

-- ---------------------------------------------------------------- 5. unreachable areas
io.write('Unreachable\n')
local sky = trip('port_jeuno', 'ruaun_gardens', { level = 75, chocoboLicense = true })
check(not sky.ok and sky.reason == 'unreachable' and sky.zone == zone('ruaun_gardens') and
    sky.why:find('Moongate Pass', 1, true) ~= nil, 'Ru\'Aun Gardens: the Moongate needs the Moongate Pass')
local tower = trip('port_jeuno', 'upper_delkfutts_tower', { level = 75 })
check(tower.ok and hasStretch(tower, 'line', 'porter up') ~= nil and hasStretch(tower, 'mechanism', 'porter') ~= nil,
    'Upper Delkfutt\'s Tower: up the porters (Lower to Middle, 6F to 7F, 9F to Upper)')
local arena = trip('port_jeuno', 'horlais_peak', { level = 75 })
check(not arena.ok and arena.reason == 'battlefield', 'a battlefield: never a destination')
-- a Home Point the player touched there still counts (only if the player could)
-- (the player stands at the area's first Home Point; the gardens are islands, so it is that one)
local ruaunHp
for i, h in pairs(travel.homepoints) do
    if h.zone == zone('ruaun_gardens') and (not ruaunHp or i < ruaunHp) then
        ruaunHp = i
    end
end

if ruaunHp then
    local skyHp = trip('port_jeuno', 'ruaun_gardens', { level = 75, homepointWarp = true, homepoints = { [ruaunHp] = true } })
    check(skyHp.ok and hasLeg(skyHp, 'hp') ~= nil, 'Ru\'Aun Gardens by a Home Point the player touched')
end

-- ---------------------------------------------------------------- 6. no danger
-- travel times are distance and fast travel only: monsters never stop a trip and add no time, at any level
io.write('No danger\n')
check(travel.danger == nil, 'travel_data: no danger figures')
local weak = trip('southern_san_doria', 'selbina', { level = 1 })
local strong = trip('southern_san_doria', 'selbina', { level = 75 })
check(weak.ok and strong.ok and math.abs(weak.total - strong.total) < 1e-6, 'level 1 through Valkurm: the same trip as level 75')
local td = trip('xarcabard', 'uleguerand_range', { level = 10 })
check(td.ok, 'Uleguerand Range (true-detection monsters) at level 10: reached')
local kuftal = trip('western_altepa_desert', 'cape_teriggan', { level = 10 })
check(kuftal.ok and kuftal.summary:find('Kuftal Tunnel', 1, true) ~= nil, 'Kuftal Tunnel at level 10: through')
check(route.TD_MIN_COUNT == nil and route.ASSUME_SUPPLIES == nil, 'no danger constants left')

-- ---------------------------------------------------------------- 7. small trips
io.write('Small trips\n')
local near = trip('selbina', 'valkurm_dunes', { level = 30 })
between(minutes(near), 0.5, 4, 'Selbina to Valkurm (design: about 1 min)')
local same = route.find({ zone = zone('selbina'), x = 0, y = 0, z = 0 }, { zone = zone('selbina'), x = 20, y = 0, z = 0 }, {})
check(same.ok and same.arrival.by == 'start' and same.total < 10, 'same area: walks over')
local qufim = trip('port_jeuno', 'qufim_island', { level = 30 })
between(minutes(qufim), 2, 8, 'Port Jeuno to Qufim (design: about 5 min)')

-- ---------------------------------------------------------------- 8. the navmesh table
io.write('Navmesh table\n')
local points = route.routePoints()
local missing, noMeshAreas = 0, {}
for _, p in ipairs(points) do
    if mesh.areas[p.zone] then
        if not p.point or p.px == nil then
            missing = missing + 1
            io.write(string.format('  no table entry: area %d %s at %.1f %.1f %.1f\n', p.zone, p.kind, p.x, p.y, p.z))
        end
    else
        noMeshAreas[p.zone] = true
    end
end

check(missing == 0, 'every route point in an area with a navmesh has its table entry')
local noMeshList = {}
for z in pairs(noMeshAreas) do
    noMeshList[#noMeshList + 1] = z
end

table.sort(noMeshList)
check(#noMeshList == #mesh.nomesh, 'the areas without a navmesh are the ones the table lists')
io.write(string.format('  areas with route points and no navmesh: %d%s\n', #noMeshList,
    #noMeshList > 0 and string.format(' (%s)', table.concat(noMeshList, ', ')) or ''))
local sized = true
for z, a in pairs(mesh.areas) do
    local n = #a.keys
    sized = sized and #a.all == n * n and #a.snap == n * 3
end

check(sized, 'every area: n x n lengths, n snapped points')

-- a pair inside one area from the table, by a test on its lengths each way
local function findPair(test)
    local zones = {}
    for z in pairs(mesh.areas) do
        zones[#zones + 1] = z
    end

    table.sort(zones)
    for _, z in ipairs(zones) do
        local a = mesh.areas[z]
        local n = #a.keys
        local tz = travel.zones[z]
        if
            tz and
            not route.NO_PASS[tz.type] and
            a.snap[3]
        then
            for i = 1, n do
                for j = 1, n do
                    if i ~= j and a.snap[i * 3] and a.snap[j * 3] then
                        local ij, ji = (i - 1) * n + j, (j - 1) * n + i
                        if test(a.all[ij], a.all[ji]) then
                            local function at(k)
                                return { zone = z, x = a.snap[k * 3 - 2], y = a.snap[k * 3 - 1], z = a.snap[k * 3] }
                            end

                            return z, i, j, at(i), at(j), a.all[ij]
                        end
                    end
                end
            end
        end
    end
end

-- in the player's area: the table's length, no detour factor
local z1, _, _, pa, pb, meshLen = findPair(function(there)
    return there >= 200 and there <= 600
end)

local walk = route.find(pa, pb, {})
check(walk.ok and walk.arrival.by == 'start', string.format('same area (%s): walks over', route.name(z1)))
check(walk.ok and math.abs(walk.total - meshLen / route.RUN_SPEED) < 1,
    string.format('same area: mesh length %d / speed, no detour (got %.1f s)', meshLen, walk.total or -1))

-- one way: a pair connected one way only. The other way is no move inside the area (it may go around)
local z3, _, _, oa, ob = findPair(function(there, back)
    return there >= 50 and back < 0
end)

check(z3 ~= nil, 'the table has one-way pairs (both directions are stored)')
local there, back = route.find(oa, ob, {}), route.find(ob, oa, {})
check(there.ok, string.format('one way (%s): there', route.name(z3)))
local placed = false
for _, st in ipairs(back.stretches or {}) do
    placed = placed or st.mode == 'mechanism' or st.mode == 'door'
end

check(not back.ok or back.arrival.by ~= 'start' or placed,
    'one way: not back on foot inside the area (unless a mechanism or a door takes it)')

-- between start and arrival, the stretches take the length with drops: each move = table length / speed
local through = route.find({ zone = zone('southern_san_doria') }, { zone = zone('valkurm_dunes') }, { level = 30 })
local meshMoves, exact = 0, true
for i = 1, through.arrivalStretch do
    local st = through.stretches[i]
    if st.mode == 'foot' and st.points and st.area ~= zone('southern_san_doria') then
        local a = mesh.areas[st.area]
        local len = a.all[(st.points[1] - 1) * #a.keys + st.points[2]]
        meshMoves = meshMoves + 1
        exact = exact and math.abs((st.t1 - st.t0) - len / route.RUN_SPEED) < 0.01
    end
end

check(meshMoves >= 2 and exact, 'Sandy to Valkurm: each move through La Theine and West Ronfaure = table length / speed')

-- the table holds lengths, not times: the speed comes with the trip (map.BASE_SPEED / 10 in game, era 4, retail 5).
-- Doubling ctx.runSpeed halves every move on foot; zone lines keep their seconds
local function footSeconds(res)
    local sum = 0
    for _, st in ipairs(res.stretches) do
        if st.mode == 'foot' then
            sum = sum + (st.t1 - st.t0)
        end
    end

    return sum
end

local slow = route.find({ zone = zone('southern_san_doria') }, { zone = zone('valkurm_dunes') }, { level = 30, runSpeed = 4 })
local fast = route.find({ zone = zone('southern_san_doria') }, { zone = zone('valkurm_dunes') }, { level = 30, runSpeed = 8 })
check(slow.ok and fast.ok and math.abs(footSeconds(fast) * 2 - footSeconds(slow)) < 0.01,
    string.format('run speed 8 halves the time on foot (%.1f s vs %.1f s)', footSeconds(fast), footSeconds(slow)))
local retail = route.find({ zone = zone('southern_san_doria') }, { zone = zone('valkurm_dunes') }, { level = 30, runSpeed = 5 })
check(retail.ok and math.abs(footSeconds(retail) * 5 - footSeconds(slow) * 4) < 0.01, 'retail speed 5: 4/5 of the era time on foot')

-- ---------------------------------------------------------------- 9. the stretches
io.write('Stretches\n')
local tripsToCheck = {
    { 'southern_san_doria', 'valkurm_dunes', { level = 30 } },
    { 'southern_san_doria', 'valkurm_dunes', { level = 30, chocoboLicense = true } },
    { 'windurst_woods', 'valkurm_dunes', { level = 30 } },
    { 'windurst_woods', 'north_gustaberg', { level = 50, chocoboLicense = true, homepointWarp = true, homepoints = { [9] = true } } },
    { 'port_jeuno', 'kazham', { level = 50, airshipPass = true, kazhamPass = true, now = 0 } },
    { 'southern_san_doria', 'windurst_waters', { level = 50, mounts = true } },
}
for _, t in ipairs(tripsToCheck) do
    local res = route.find({ zone = zone(t[1]) }, { zone = zone(t[2]) }, t[3])
    local label = string.format('stretches %s -> %s', t[1], t[2])
    local sum, chained, timed = 0, true, true
    for i, st in ipairs(res.stretches or {}) do
        if i <= res.arrivalStretch then
            sum = sum + (st.t1 - st.t0)
        end

        local nxt = res.stretches[i + 1]
        if nxt then
            chained = chained and nxt.from == st.to and nxt.area == st.toArea
            timed = timed and nxt.t0 == st.t1
        end
    end

    local first, final = res.stretches[1], res.stretches[#res.stretches]
    check(res.ok and math.abs(sum - res.seconds) < 1e-6, string.format('%s: times to the arrival add up to res.seconds', label))
    check(res.ok and math.abs(final.t1 - res.total) < 1e-6 and first.t0 == 0, string.format('%s: from 0 to res.total', label))
    check(chained and timed, string.format('%s: each stretch ends where and when the next begins', label))
    local arr = res.stretches[res.arrivalStretch]
    check(arr and arr.toArea == zone(t[2]) and arr.to.x == res.arrival.x and arr.to.z == res.arrival.z,
        string.format('%s: the arrival stretch ends at res.arrival', label))
end

-- ---------------------------------------------------------------- 10. hand entries and mechanisms
-- travel_mesh_hand.txt: links closed and opened, bridges, a one-way drop, re-snapped
-- points and mechanisms (lifts, geysers, warp pads), each with the witness the generator measured
io.write('Hand entries\n')
-- the table index of a route point at data coordinates (gen_travel_mesh.py key_of)
local function pointIndex(z, x, y, z2)
    local key = string.format('%d,%d,%d', math.floor(x * 10 + 0.5), math.floor(y * 10 + 0.5), math.floor(z2 * 10 + 0.5))
    for i, k in ipairs(mesh.areas[z].keys) do
        if k == key then
            return i
        end
    end
end

local function length(z, i, j, col)
    local a = mesh.areas[z]
    return a[col or 'all'][(i - 1) * #a.keys + j]
end

local function lineOf(z, to, arrival)
    for _, g in ipairs(gatesData.gates[arrival and to or z]) do
        if arrival and g.to == z then
            return pointIndex(z, g.ax, g.ay, g.az)
        elseif not arrival and g.to == to then
            return pointIndex(z, g.x, g.y, g.z)
        end
    end
end

local function stretchOf(res, mode)
    for _, st in ipairs(res.stretches or {}) do
        if st.mode == mode then
            return st
        end
    end
end

-- Selbina: the pier stairs are open, the boat point walks to the town and back (a player's walk; a bot body also needs
-- the 3.40 link beside them, a jump on the server: the walk in stays flagged)
local selbina = zone('selbina')
local boat, selbinaHpPoint
for _, sh in ipairs(travel.ships) do
    if sh.from == selbina then
        boat = pointIndex(selbina, sh.x, sh.y, sh.z)
    end
end

selbinaHpPoint = pointIndex(selbina, travel.homepoints[selbinaHp].x, travel.homepoints[selbinaHp].y,
    travel.homepoints[selbinaHp].z)
check(boat and selbinaHpPoint and length(selbina, boat, selbinaHpPoint) > 0 and length(selbina, selbinaHpPoint, boat) > 0,
    'Selbina: the boat point and the Home Point walk to each other (pier stairs open)')
check(far.ok and hasLeg(far, 'boat') ~= nil and far.arrival.fromZone == selbina,
    'Windurst Woods to Valkurm overland: the Mhaura boat again, then out of Selbina')
local fromBoat = route.find({ zone = selbina, x = mesh.areas[selbina].snap[boat * 3 - 2], y = mesh.areas[selbina].snap[boat * 3 - 1],
    z = mesh.areas[selbina].snap[boat * 3] }, { zone = zone('valkurm_dunes') }, { level = 30 })
check(fromBoat.ok and fromBoat.arrival.fromZone == selbina, 'off the boat in Selbina: on foot to Valkurm Dunes')

-- Jugner Forest: the KRT enclave, exit only from KRT. The wall rule closes both its links (1.09 in, 1.50 out: they go
-- through a wall), so it is closed both ways, as the research asked
local jugner = zone('jugner_forest')
local krtLine = lineOf(jugner, zone('king_ranperres_tomb'))
local krtIn = lineOf(jugner, zone('king_ranperres_tomb'), true)
local jugnerGuide = pointIndex(jugner, travel.guides[16].x, travel.guides[16].y, travel.guides[16].z)
check(krtLine and krtIn and jugnerGuide, 'Jugner: the KRT line, its arrival and Survival Guide 16 are in the table')
check(length(jugner, krtIn, jugnerGuide) < 0,
    'Jugner: the KRT enclave does not walk out to the main forest')
check(length(jugner, jugnerGuide, krtLine) < 0,
    'Jugner: no way from the main forest into the enclave either (wall rule)')

-- Metalworks: the owner's elevator, a mechanism (the three "stair" links stay closed)
local metal = zone('metalworks')
local mUp = route.find({ zone = metal, x = -76, y = 2, z = 3 }, { zone = metal, x = 46, y = -14, z = -19 }, {})
local lift = mUp.ok and stretchOf(mUp, 'mechanism')
check(lift and lift.name:find('lift', 1, true) ~= nil and math.abs((lift.t1 - lift.t0) - 17.1) < 0.01,
    'Metalworks: up by the lift (17.1 s: the mean wait and ride), placed across')
check(mUp.ok and mUp.arrival.by == 'start', 'Metalworks: the rest walks, the arrival is its start')
local mDown = route.find({ zone = metal, x = 46, y = -14, z = -19 }, { zone = metal, x = -76, y = 2, z = 3 }, {})
check(mDown.ok and stretchOf(mDown, 'mechanism') ~= nil,
    'Metalworks: down by the lift too')
local hp16
for i, h in pairs(travel.homepoints) do
    if h.zone == metal and h.y < -10 then
        hp16 = pointIndex(metal, h.x, h.y, h.z)
    end
end

check(hp16 and length(metal, 1, hp16) < 0 or false, 'Metalworks: no walk up to the upper floor, only the lift')
check(hp16 and length(metal, hp16, 1) < 0 or false,
    'Metalworks: no drop from the upper floor either (the wall rule closes the shaft and rail links)')

-- Beaucedine Glacier: a Pso'Xja line re-snapped from behind the tower door to the floor by its arrival
local beau = zone('beaucedine_glacier')
local psoLine = pointIndex(beau, 238.8, 5.2, -20.0)
local psoIn = pointIndex(beau, 242.3, 5.0, -20.0)
check(psoLine and math.abs(mesh.areas[beau].snap[psoLine * 3 - 1] - 6.9) < 0.3,
    'Beaucedine: the Pso\'Xja line stands on the floor (y 6.9), not behind the door')
check(psoLine and psoIn and length(beau, psoIn, psoLine) > 0 and length(beau, psoLine, psoIn) > 0,
    'Beaucedine: the Pso\'Xja line and its arrival walk to each other')

-- every hand entry is used: the table holds what it changes (its witness), and the finder takes it
local witness = require('modules/custom/tools/travel_mesh_witness')
check(#witness.hand > 0, 'the generator lists the hand entries')
for k, e in ipairs(witness.hand) do
    local label = string.format('hand entry %d (%s in %s, %s %d-%d)', k, e.op, route.name(e.zone), e.why, e.i, e.j)
    local a = mesh.areas[e.zone]
    local ok = a ~= nil and e.i >= 1 and e.i <= #a.keys and e.j >= 1 and e.j <= #a.keys
    if e.drops then
        ok = ok and length(e.zone, e.i, e.j) >= 0 -- (joined without it too, by a drop: nothing more to see)
    elseif ok and e.op == 'mechanism' then
        local function at(i)
            return { zone = e.zone, x = a.snap[i * 3 - 2], y = a.snap[i * 3 - 1], z = a.snap[i * 3] }
        end

        -- by the mechanism, or out of the area and back (the Ru'Aun islands by Ru'Avitau's lines)
        -- (Riverne's islands: some lie behind the displacements a Giant Scale opens)
        local res = route.find(at(e.i), at(e.j), { access = { giant_scale = true } })
        local st = res.ok and (stretchOf(res, 'mechanism') or stretchOf(res, 'door') or res.arrival.by ~= 'start')
        ok = st and length(e.zone, e.i, e.j) < 0 or false
    elseif ok and e.op == 'door' then
        -- the cut's witness: the door's cut parts the pair (its own edge joins them in the finder), or makes it longer
        local len = length(e.zone, e.i, e.j)
        ok = (e.why == 'cuts' and len < 0) or (e.why == 'longer' and len > 0)
    elseif ok and e.why == 'joins' then
        ok = length(e.zone, e.i, e.j) >= 0
    elseif ok and e.why == 'cuts' then
        ok = length(e.zone, e.i, e.j) < 0
    elseif ok and (e.why == 'longer' or e.why == 'shorter') then
        ok = length(e.zone, e.i, e.j) > 0
    end

    check(ok, label)
end


-- ---------------------------------------------------------------- 11. second round, owner rules
io.write('Second round and owner rules\n')
local function handEntry(name)
    for _, e in ipairs(witness.hand) do
        if e.name == name then
            return e
        end
    end
end

-- the wall rule: the West Ronfaure watchtower walkway (the Northern San d'Oria watchtower line #6 and its arrival #16)
-- is sealed, the five links off it go through the walls; it was a free drop to the plain before
local wr = zone('west_ronfaure')
local towerLine = pointIndex(wr, -177.516, -68.461, 420.0)
local towerIn = pointIndex(wr, -180.473, -66.65, 419.995)
local wrGuide = pointIndex(wr, travel.guides[6].x, travel.guides[6].y, travel.guides[6].z)
check((witness.walls[wr] or 0) > 0, 'wall rule: West Ronfaure has links closed')
check(towerLine and towerIn and wrGuide and length(wr, towerIn, towerLine) >= 0 and length(wr, towerIn, wrGuide) < 0 and
    length(wr, wrGuide, towerIn) < 0 or false, 'wall rule: the West Ronfaure watchtower walkway is sealed both ways')
local walkway = route.find({ zone = wr, x = -180.5, y = -66.6, z = 420 }, { zone = wr, x = travel.guides[6].x,
    y = travel.guides[6].y, z = travel.guides[6].z }, { level = 30 })
check(walkway.ok and walkway.arrival.by ~= 'start', 'wall rule: off the walkway only through Northern San d\'Oria')

-- La Theine: the H-10 ravine (Ordelle's line #7, arrival #12) reaches the plateau only through Ordelle's Caves
local lt, oc = zone('la_theine_plateau'), zone('ordelles_caves')
local ravineIn = lineOf(lt, oc, true)
local ltGuide = pointIndex(lt, travel.guides[10].x, travel.guides[10].y, travel.guides[10].z)
local ravineSpot
for _, g in ipairs(gatesData.gates[oc]) do
    if g.to == lt and g.az < -300 then
        ravineSpot = { zone = lt, x = g.ax, y = g.ay, z = g.az }
        ravineIn = pointIndex(lt, g.ax, g.ay, g.az)
    end
end

check(ravineSpot and ltGuide and length(lt, ltGuide, ravineIn) < 0 and length(lt, ravineIn, ltGuide) < 0 or false,
    'La Theine: no walk between the plateau and the ravine')
local function through(res, z)
    for _, st in ipairs(res.stretches or {}) do
        if st.area == z then
            return true
        end
    end

    return false
end

local plateau = { zone = lt, x = travel.guides[10].x, y = travel.guides[10].y, z = travel.guides[10].z }
local down = ravineSpot and route.find(plateau, ravineSpot, { level = 30 })
check(down and down.ok and through(down, oc) and down.arrival.fromZone == oc or false,
    'La Theine plateau to the ravine: through Ordelle\'s Caves')
local up = ravineSpot and route.find(ravineSpot, plateau, { level = 30 })
check(up and up.ok and through(up, oc) or false, 'La Theine ravine to the plateau: through Ordelle\'s Caves')

-- battlefields, instances, cloisters: refused with reason 'battlefield', never retargeted outside
local bf = route.find({ zone = zone('port_jeuno') }, { zone = zone('horlais_peak') }, { level = 75 })
check(not bf.ok and bf.reason == 'battlefield' and bf.zone == zone('horlais_peak') and
    bf.why == 'Call your party before you enter a battlefield.', 'battlefield: refused, with why')
check(route.describe('Ayame', { zone = zone('port_jeuno') }, bf):find('Call your party before you enter a battlefield.', 1,
    true) ~= nil, 'battlefield: the line for the player says why')
local cloister = route.find({ zone = zone('port_jeuno') }, { zone = zone('cloister_of_storms') }, { level = 75 })
check(not cloister.ok and cloister.reason == 'battlefield', 'battlefield: a cloister is refused too')
local inside = route.find({ zone = zone('port_jeuno') }, { zone = zone('ghelsba_outpost') }, { level = 75, inBattlefield = true })
check(not inside.ok and inside.reason == 'battlefield' and inside.zone == zone('ghelsba_outpost'),
    'battlefield: a player inside a battlefield in an open area is refused, not retargeted')
check(route.find({ zone = zone('port_jeuno') }, { zone = zone('ghelsba_outpost') }, { level = 75 }).ok,
    'battlefield: the same area outside the battlefield is reached')

-- a key-item door: the Gates of Halvung (Cast Metal Plate), between its two sides
local gh = handEntry('Gates of Halvung _1p1')
local zh = zone('mount_zhayolm')
local ghA = gh and { zone = zh, x = gh.a[1], y = gh.a[2], z = gh.a[3] }
local ghB = gh and { zone = zh, x = gh.b[1], y = gh.b[2], z = gh.b[3] }
local withKey = gh and route.find(ghA, ghB, { keyItems = { CAST_METAL_PLATE = true } })
local noKey = gh and route.find(ghA, ghB, {})
check(withKey and withKey.ok and hasStretch(withKey, 'door', 'Gates of Halvung') ~= nil or false,
    'key-item door: with the Cast Metal Plate, through the Gates of Halvung')
check(noKey and not noKey.ok and noKey.why:find('Cast Metal Plate', 1, true) ~= nil or false,
    'key-item door: without it, no way, and why names the key item')
check(gh and route.find(ghB, ghA, { keyItems = true }).ok or false, 'key-item door: both ways (keyItems = true: all)')

-- a one-way door: the Arrapago Reef Iron Gate opens from the north side only
local ig = handEntry('Iron Gate _1ie')
local ar = zone('arrapago_reef')
local igA = ig and { zone = ar, x = ig.a[1], y = ig.a[2], z = ig.a[3] }
local igB = ig and { zone = ar, x = ig.b[1], y = ig.b[2], z = ig.b[3] }
local igThere = ig and route.find(igA, igB, {})
local igBack = ig and route.find(igB, igA, {})
check(igThere and igThere.ok and hasStretch(igThere, 'door', 'Iron Gate') ~= nil or false,
    'one-way door: through the Iron Gate from the north')
check(igBack and (not igBack.ok or hasStretch(igBack, 'door', 'Iron Gate') == nil) or false,
    'one-way door: never back through it from the south')

-- a gated line: Misareaux Coast to Sacrarium needs CoP 4-3 (the Iron Gate's cutscene)
local sac = route.find({ zone = zone('misareaux_coast') }, { zone = zone('sacrarium') }, { level = 75 })
local sacOk = route.find({ zone = zone('misareaux_coast') }, { zone = zone('sacrarium') },
    { level = 75, access = { sacrarium = true } })
check(not sac.ok and sac.why:find('do not open the Sacrarium now', 1, true) ~= nil, 'gated line: Sacrarium needs CoP 4-3')
check(sacOk.ok, 'gated line: with CoP 4-3, into Sacrarium')

-- Chateau d'Oraguille: no zone line from Northern San d'Oria, the castle gate is a trigger area with a rank check
local castle = route.find({ zone = zone('northern_san_doria') }, { zone = zone('chateau_doraguille') },
    { level = 10, access = { chateau = true } })
check(castle.ok and castle.arrival.by == 'scene' and hasStretch(castle, 'line', 'Chateau gate') ~= nil,
    'Chateau d\'Oraguille: reached from Northern San d\'Oria through the castle gate')
check(castle.ok and castle.total < 180, string.format('Chateau d\'Oraguille: a short walk (%.0f s)', castle.total or -1))
local noRank = route.find({ zone = zone('northern_san_doria') }, { zone = zone('chateau_doraguille') }, { level = 10 })
check(not noRank.ok and noRank.why:find('chateau', 1, true) ~= nil, 'Chateau d\'Oraguille: not without the access')
local far2 = route.find({ zone = zone('bastok_markets') }, { zone = zone('chateau_doraguille') },
    { level = 75, access = true, homepointWarp = true, homepoints = true })
check(far2.ok and far2.arrival.by == 'scene', 'Chateau d\'Oraguille: reached from far away too')

-- the needs the table uses, for the caller
local needs = route.needsList()
local function inList(list, v)
    for _, x in ipairs(list) do
        if x == v then
            return true
        end
    end

    return false
end

check(inList(needs.keyItems, 'CAST_METAL_PLATE') and inList(needs.missions, 'COP.THE_LOST_CITY') and
    inList(needs.access, 'chateau'), 'route.needsList names the key items, missions and access the table uses')

-- ---------------------------------------------------------------- 12. ferries, gates per line, scenes (third round)
do
    io.write('Ferries, gates per line and scenes\n')
    -- the Carpenters' Landing barges: the area's north, central and south parts are joined only by them, with a ticket
    local cl = zone('carpenters_landing')
    local north, south
    for _, g in ipairs(gatesData.gates[cl]) do
        if g.to == zone('northern_san_doria') then
            north = { zone = cl, x = g.x, y = g.y, z = g.z }
        end
    end

    for _, sh in ipairs(travel.ships) do
        if sh.run == 'barge_central_south_day' then
            south = { zone = cl, x = sh.ax, y = sh.ay, z = sh.az }
        end
    end

    -- with a barge about to leave and a ticket, the barge; without the ticket, no barge (here no way at all: the north
    -- landing's pier does not walk to the north part's zone line)
    local southDock, northLanding, leaves
    for _, sh in ipairs(travel.ships) do
        if sh.run == 'barge_south_north' then
            southDock, northLanding = { zone = cl, x = sh.x, y = sh.y, z = sh.z }, { zone = cl, x = sh.ax, y = sh.ay, z = sh.az }
            leaves = sh.depart
        end
    end

    local bargeNo = route.find(southDock, northLanding, { level = 30, now = leaves - 20 })
    local bargeYes = route.find(southDock, northLanding, { level = 30, now = leaves - 20, keyItems = { BARGE_TICKET = true } })
    -- (drops between route points of the player's area count, so the south dock leaves by a drop and walks
    -- round through four areas; never by the barge)
    check(north and south and (not bargeNo.ok and bargeNo.why:find('barge ticket', 1, true) ~= nil or
        bargeNo.ok and hasLeg(bargeNo, 'barge') == nil), 'barge: without a ticket, never the barge')
    check(bargeYes.ok and hasLeg(bargeYes, 'barge') ~= nil and bargeYes.total < 900,
        'barge: with a ticket and a barge about to leave, south to north by barge')
    -- the Manaclipper to Purgonorgo Isle (a part of Bibiki Bay), with its ticket; back without one
    local bb = zone('bibiki_bay')
    local isle, docks
    for _, sh in ipairs(travel.ships) do
        if sh.run == 'manaclip_bibiki_purgonorgo' then
            isle, docks = { zone = bb, x = sh.ax, y = sh.ay, z = sh.az }, { zone = bb, x = sh.x, y = sh.y, z = sh.z }
        end
    end

    check(not route.find(docks, isle, {}).ok, 'Manaclipper: no ticket, no Purgonorgo Isle')
    local clip = route.find(docks, isle, { keyItems = { MANACLIPPER_MULTI_TICKET = true } })
    check(clip.ok and hasLeg(clip, 'Manaclipper') ~= nil, 'Manaclipper: with the multi ticket, to Purgonorgo Isle')
    check(route.find(isle, docks, {}).ok, 'Manaclipper: back from Purgonorgo Isle needs no ticket')

    -- a gate on single lines: the Temple of Uggalepih to the Den of Rancor, each of the four lines on the Paintbrush
    local den = trip('temple_of_uggalepih', 'den_of_rancor', { level = 75 })
    local denOk = trip('temple_of_uggalepih', 'den_of_rancor', { level = 75, keyItems = { PAINTBRUSH_OF_SOULS = true } })
    -- Three of the four lines are gated; the one from the Temple's [3] leads to the
    -- Den's free Yhoator side (JP 1403, 1405)
    check(denOk.ok, 'gate per line: with the Paintbrush, into the Den of Rancor')
    local perLine, toDen = 0, 0
    for _, g in ipairs(mesh.gates) do
        perLine = perLine + (g.line and 1 or 0)
        toDen = toDen + ((g.line and g.to == zone('den_of_rancor')) and 1 or 0)
    end

    check(toDen == 3 and perLine == 7, string.format('gate per line: three to the Den, seven in all (%d, %d)', toDen, perLine))
    check(den.ok or den.why:find('Paintbrush Of Souls', 1, true) ~= nil, 'gate per line: without it, the free line or a word for the Paintbrush')
    -- refuted locks are gone: Ve'Lugannon Palace, Pso'Xja, the Throne Room are plain lines
    check(trip('ruaun_gardens', 'velugannon_palace', { level = 75 }).ok, 'no lock: Ru\'Aun Gardens to Ve\'Lugannon Palace')
    local f7 = { zone = zone('psoxja'), x = -299.995, y = -10.321, z = 197.504 } -- the F-7 tower's arrival
    check(route.find({ zone = zone('beaucedine_glacier') }, f7, { level = 75 }).ok, 'no lock: Beaucedine Glacier to Pso\'Xja')

    -- scenes: Heaven's Tower in and out, the Chateau way out
    local heaven = trip('windurst_waters', 'heavens_tower', { level = 10 })
    check(heaven.ok and heaven.arrival.by == 'scene', 'scene: into Heaven\'s Tower from Windurst Walls')
    check(trip('heavens_tower', 'windurst_waters', { level = 10 }).ok, 'scene: out of Heaven\'s Tower')
    local outOfCastle = trip('chateau_doraguille', 'west_ronfaure', { level = 10 })
    check(outOfCastle.ok and hasStretch(outOfCastle, 'line', 'Faurie') ~= nil, 'scene: out of the Chateau past Faurie')

    -- Promyvion: the Hall of Transference after CoP 1-3, the first floors at Below the Arks, Vahzl after CoP 5-2
    local cop = { ['COP.THE_MOTHERCRYSTALS'] = true, ['COP.THE_RITES_OF_LIFE'] = true }
    local hall = trip('la_theine_plateau', 'hall_of_transference', { level = 30 })
    check(not hall.ok and hall.why:find('Promyvion-Holla', 1, true) ~= nil, 'Promyvion: no Hall of Transference before CoP 1-2')
    local hollaOne = { zone = zone('promyvion_holla'), x = 92.033, y = 0, z = 80.38 } -- the first floor
    local holla = route.find({ zone = zone('la_theine_plateau') }, hollaOne, { level = 30, missions = cop, access = { telepoint_holla = true } })
    check(holla.ok and hasStretch(holla, 'line', 'Cermet Gate') ~= nil, 'Promyvion: Holla\'s first floor through the Hall')
    check(route.find(hollaOne, { zone = zone('la_theine_plateau') }, { level = 30, missions = cop }).ok,
        'Promyvion: back out to the crag')
    local vahzlOne = { zone = zone('promyvion_vahzl'), x = -14.744, y = 0.036, z = -119.736 }
    local vahzlNo = route.find({ zone = zone('beaucedine_glacier') }, vahzlOne, { level = 75, missions = cop })
    local vahzl = route.find({ zone = zone('beaucedine_glacier') }, vahzlOne,
        { level = 75, access = { vahzl = true } })
    check(not vahzlNo.ok and vahzlNo.why:find('Promyvion-Vahzl', 1, true) ~= nil, 'Promyvion-Vahzl: not before CoP 5-2')
    check(vahzl.ok and hasStretch(vahzl, 'mechanism', 'tower lift') ~= nil and hasStretch(vahzl, 'line', 'Stone Door') ~= nil,
        'Promyvion-Vahzl: up the Pso\'Xja tower lift, through the Stone Door')
end

-- ---------------------------------------------------------------- 13. reasons
io.write('Reasons\n')
local jeuno = { zone = zone('port_jeuno') }
local unknownTo = route.find(jeuno, { zone = 999, x = 0, y = 0, z = 0 }, {})
check(not unknownTo.ok and unknownTo.reason == 'unknown' and unknownTo.zone == 999 and unknownTo.why:find('999', 1, true),
    'reason unknown: the player\'s area is not in the data')
local unknownFrom = route.find({ zone = 999, x = 0, y = 0, z = 0 }, jeuno, {})
check(not unknownFrom.ok and unknownFrom.reason == 'unknown' and unknownFrom.zone == 999, 'reason unknown: the start area')
for _, key in ipairs({ 'san_doria_jeuno_airship', 'bastok_jeuno_airship', 'windurst_jeuno_airship', 'kazham_jeuno_airship',
    'manaclipper', 'phanauet_channel', 'ship_bound_for_selbina', 'open_sea_route_to_mhaura' }) do
    local sea = route.find(jeuno, { zone = zone(key) }, { level = 75 })
    check(not sea.ok and sea.reason == 'unreachable' and sea.why:find('at sea', 1, true) ~= nil,
        string.format('at sea: %s', key))
end

local spire = route.find(jeuno, { zone = zone('spire_of_holla') }, { level = 75 })
check(not spire.ok and spire.reason == 'battlefield', 'a Spire: refused as a battlefield')
local deep = route.find(jeuno, { zone = zone('promyvion_holla') }, { level = 75, missions = true })
check(not deep.ok and deep.reason == 'unrealistic' and deep.why == 'Call your party before you cross a memory stream.',
    'Promyvion past the first floor: call the party before crossing a memory stream')
check(route.describe('Ayame', jeuno, deep):find('memory stream', 1, true) ~= nil, 'Promyvion: the line for the player says why')
local deepNone = route.find(jeuno, { zone = zone('promyvion_holla') }, { level = 75 })
check(not deepNone.ok and deepNone.reason == 'unrealistic', 'Promyvion past the first floor: the same without CoP progress')
local firstNone = route.find(jeuno, { zone = zone('promyvion_holla'), x = 92.033, y = 0, z = 80.38 }, { level = 75 })
check(not firstNone.ok and firstNone.reason == 'unreachable' and firstNone.why:find('Promyvion-Holla', 1, true) ~= nil,
    'Promyvion\'s first floor without CoP progress: says the missions do not open it')
local isleSoA = route.find(jeuno, { zone = zone('abdhaljs_isle_purgonorgo') }, { level = 75, keyItems = true,
    missions = true, access = true })
check(not isleSoA.ok and isleSoA.why:find('leads into', 1, true) ~= nil, string.format('no way in: says so (%s)', isleSoA.why))

-- a failed load leaves nothing half built: broken mesh data raises, good data loads again after it
local broken = { areas = { [1] = { keys = { '0,0,0' }, snap = { 0, 0, 0 }, all = { 0 }, bot = { 0 } } },
    scenes = { { zone = 1, i = 1, toZone = 2, j = 5, seconds = 1, name = 'x' } } }
check(not pcall(route.setData, travel, gatesData, broken), 'setData: broken data raises')
route.setData(travel, gatesData, mesh)
check(route.find(jeuno, { zone = zone('qufim_island') }, {}).ok, 'setData: good data loads after a failure')

-- ---------------------------------------------------------------- 14. loose ends (the start, the player's spot)
io.write('Loose ends\n')
-- offline: tied to the best of the nearest route points, not the single nearest. Two spots 141 yalms apart in
-- Valkurm Dunes came to about 3.3 times that through their single nearest points
local valk = zone('valkurm_dunes')
local apart = math.sqrt(100 * 100 + 100 * 100)
local open = route.find({ zone = valk, x = 0, y = 0, z = 0 }, { zone = valk, x = 100, y = 0, z = 100 }, {})
check(open.ok and open.total * route.RUN_SPEED < apart * 2.5,
    string.format('Valkurm (0,0,0) to (100,0,100): %.0f yalms for %.0f apart, under 2.5 times', (open.total or 0) *
    route.RUN_SPEED, apart))

-- two spots nearest to the same route point: the straight line x route.DETOUR
local hpSpot = travel.homepoints[selbinaHp]
local nearA = { zone = selbina, x = hpSpot.x + 3, y = hpSpot.y, z = hpSpot.z }
local nearB = { zone = selbina, x = hpSpot.x - 3, y = hpSpot.y, z = hpSpot.z + 2 }
local shared = route.find(nearA, nearB, {})
check(shared.ok and math.abs(shared.total * route.RUN_SPEED - math.sqrt(40) * route.DETOUR) < 0.01,
    'two spots by the same route point: straight line x DETOUR')

-- riding in the player's own area: mounts on, it rides the walk in (twice the speed) and arrives mounted
local onFoot = route.find({ zone = valk, x = 0, y = 0, z = 0 }, { zone = valk, x = 100, y = 0, z = 100 }, { level = 30 })
local riding = route.find({ zone = valk, x = 0, y = 0, z = 0 }, { zone = valk, x = 100, y = 0, z = 100 },
    { level = 30, mounts = true })
check(riding.ok and riding.mounted and math.abs(riding.walkIn * 2 - onFoot.walkIn) < 0.01,
    'mounts on: rides the walk in inside the player\'s area, arrives mounted')

-- ---------------------------------------------------------------- 15. walks found barred, ctx.closed (synthetic data)
io.write('Barred walks\n')
local function synthetic(farLine, ctx)
    -- area 1 (start) with two lines into area 2, the player as far from both. farLine: where line B's exit is in area 1
    local tv = {
        zones = {
            [1] = { key = 'a', name = 'A', type = 'outdoors', ride = false },
            [2] = { key = 'b', name = 'B', type = 'outdoors', ride = false },
        },
        homepoints = {}, guides = {}, outposts = {}, teleporters = {}, renters = {}, ships = {},
    }
    local gt = {
        gates = {
            [1] = {
                { to = 2, x = 10, y = 0, z = 0, ax = 0, ay = 0, az = 0 },
                { to = 2, x = farLine, y = 0, z = 0, ax = 100, ay = 0, az = 0 },
            },
        },
    }
    -- area 2 points: 1 = A's spot (0,0,0), 2 = B's spot (100,0,0), 3 = the player's spot (50,0,0)
    local ms = { nomesh = {}, areas = {
        [1] = { keys = { '0,0,0', '100,0,0', string.format('%d,0,0', farLine * 10) },
                snap = { 0, 0, 0, 10, 0, 0, farLine, 0, 0 },
                all = { 0, 10, farLine, 10, 0, farLine, farLine, farLine, 0 } },
        [2] = { keys = { '0,0,0', '1000,0,0', '500,0,0' },
                snap = { 0, 0, 0, 100, 0, 0, 50, 0, 0 },
                all = { 0, -1, 50, -1, 0, 50, -1, -1, 0 } } } }
    ms.areas[1].keys = { '0,0,0', '100,0,0', string.format('%d,0,0', farLine * 10) }
    route.setData(tv, gt, ms)
    return route.find({ zone = 1, x = 0, y = 0, z = 0 }, { zone = 2, x = 50, y = 0, z = 0 }, ctx or {})
end

local open = synthetic(100)
check(open.ok and open.arrival.x == 0, 'nothing barred: over line A, the nearer')
local toB = { zone = 1, from = { x = 0, z = 0 }, to = { x = 100, z = 0 } }
local fromB = { zone = 2, from = { x = 100, z = 0 }, to = { x = 50, z = 0 }, goal = true }
local fromA = { zone = 2, from = { x = 0, z = 0 }, to = { x = 50, z = 0 }, goal = true }
local byA = synthetic(100, { closed = { toB } })
check(byA.ok and byA.arrival.x == 0, 'the walk to line B barred: over line A')
byA = synthetic(100, { closed = { fromB } })
check(byA.ok and byA.arrival.x == 0, 'the walk in from line B barred: in by line A')
local byB = synthetic(100, { closed = { fromA } })
check(byB.ok and byB.arrival.x == 100, 'the one from line A barred: by line B')
check(not synthetic(100, { closed = { fromA, fromB } }).ok, 'both barred: no route')
route.setData(travel, gatesData, mesh)

-- the warp scroll: out of Pashhow to a player in Sauromugue, with the Home Points of Bastok Markets and Port Jeuno touched
do
    local touched = {}
    for i, h in pairs(travel.homepoints) do
        touched[i] = (h.zone == zone('bastok_markets') or h.zone == zone('port_jeuno')) or nil
    end

    local home = { zone = zone('bastok_markets'), x = -330, y = -15, z = -77 }
    local marsh = { zone = zone('pashhow_marshlands'), x = -112, y = 24.5, z = -170 }
    local champaign = { zone = zone('sauromugue_champaign'), x = -480, y = 0, z = 201 }
    local ctx = { level = 30, mounts = true, homepointWarp = true, homepoints = touched }
    local ride = route.find(marsh, champaign, ctx)
    marsh.home = home
    local scroll = route.find(marsh, champaign, ctx)
    check(scroll.ok and hasLeg(scroll, 'scroll') ~= nil and scroll.total < ride.total / 2,
        string.format('the warp scroll first: %s (%d s, without %d s)', scroll.summary, scroll.total, ride.total))
    check(scroll.stretches[1].mode == 'warp' and scroll.stretches[1].toArea == home.zone and scroll.stretches[2].from.x == home.x,
        'it is placed at its Home Point and goes on from there')
    ctx.homepointWarp = false
    check(hasLeg(route.find(marsh, champaign, ctx), 'scroll') == nil, 'Home Points off, home far from the player: it rides, no scroll')
    local mines = route.find(marsh, { zone = zone('bastok_mines') }, ctx)
    check(hasLeg(mines, 'scroll') ~= nil and hasLeg(mines, 'hp') == nil, 'Home Points off, home near the player: the scroll all the same')
    marsh.home = { zone = zone('bastok_mines') }
    check(hasLeg(route.find(marsh, { zone = zone('bastok_mines') }, ctx), 'scroll') ~= nil, 'a home with no position: a spot of that area')
    ctx.contentOff = { [zone('bastok_mines')] = true }
    check(hasLeg(route.find(marsh, champaign, ctx), 'scroll') == nil, 'a home whose content is off: no scroll')
end

-- one more warp must save route.WARP_SAVES seconds: Al'Taieu to Valkurm Dunes over Bastok Mines
do
    local from = { zone = zone('altaieu'), x = -496, y = -0.1, z = -349.4, home = { zone = zone('bastok_mines'), x = 39, y = 0, z = -43 } }
    local dunes = { zone = zone('valkurm_dunes'), x = 208.7, y = -12, z = 175.5 }
    local ctx = { level = 75, mounts = true, homepointWarp = true, guideWarp = true,
        homepoints = { [9] = true, [30] = true, [43] = true }, guides = { [1] = true, [3] = true, [11] = true } }
    local plain = route.find(from, dunes, ctx)
    check(plain.ok and hasLeg(plain, 'hp') == nil and hasLeg(plain, 'guide') ~= nil, 'the Survival Guide in Bastok Mines, no second warp: ' .. plain.summary)
    local saves = route.WARP_SAVES
    route.WARP_SAVES = 0
    local hops = route.find(from, dunes, ctx)
    route.WARP_SAVES = saves
    check(hasLeg(hops, 'hp') ~= nil and plain.total - hops.total > 0 and plain.total - hops.total < saves, '... for the few seconds it would save')
    local seconds = 0
    for _, st in ipairs(plain.stretches) do
        seconds = seconds + st.t1 - st.t0
    end

    check(math.abs(seconds - plain.total) < 0.01, '... and its time is the time it takes')
    ctx.guides = {}
    local two = route.find(from, dunes, ctx)
    check(hasLeg(two, 'hp') ~= nil, 'no Survival Guide: the second warp, to Selbina, which saves far more: ' .. two.summary)
end

-- Al'Taieu is no short cut, but a place to go to and come from
local everywhere = { level = 75, keyItems = true, missions = true, access = true, airshipPass = true, kazhamPass = true }
local tower = trip('tahrongi_canyon', 'upper_delkfutts_tower', everywhere)
local through = false
for _, st in ipairs(tower.stretches or {}) do
    through = through or st.toArea == zone('altaieu')
end

check(tower.ok and not through, 'Tahrongi to Delkfutt: not through Al\'Taieu')
check(trip('tahrongi_canyon', 'altaieu', everywhere).ok, 'to Al\'Taieu itself: a route')
check(trip('altaieu', 'lower_jeuno', everywhere).ok, 'and out of it')
check(trip('temenos', 'lower_jeuno', everywhere).ok, 'left in Temenos: out over Al\'Taieu, its only way')

io.write(string.format('%d passed, %d failed\n', passed, failed))
if failed > 0 then
    error(string.format('%d failed', failed))
end
