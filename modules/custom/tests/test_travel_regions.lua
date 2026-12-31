-- Realistic travel, travel zones: the route finder joins a loose end (where a member stands, where the
-- player stands) only to route points whose region reaches it (travel_regions.lua, gen_travel_regions.py). On the
-- generated data. Run with LuaJIT:
--   luajit test_travel_regions.lua <server root>
local root = assert(arg[1], 'usage: test_travel_regions.lua <server root>')
local route = dofile(string.format('%s/modules/custom/lua/travel_route.lua', root))
local travel = dofile(string.format('%s/modules/custom/lua/travel_data.lua', root))
local gatesData = dofile(string.format('%s/modules/custom/lua/gates_data.lua', root))
local mesh = dofile(string.format('%s/modules/custom/lua/travel_mesh.lua', root))
local regions = dofile(string.format('%s/modules/custom/lua/travel_regions.lua', root))
route.setData(travel, gatesData, mesh)
route.setRegions(regions)
local passed, failed = 0, 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

-- the table covers the mesh table's route points, and the lookup finds each route point's own region
local same, total, sized = 0, 0, true
for zone, r in pairs(regions.areas) do
    local a = mesh.areas[zone]
    sized = sized and a ~= nil and #r.pts == #a.keys
    for i = 1, a and #a.keys or 0 do
        if r.pts[i] ~= 0 then
            total = total + 1
            if route.regionOf(zone, a.snap[i * 3 - 2], a.snap[i * 3 - 1], a.snap[i * 3]) == r.pts[i] then
                same = same + 1
            end
        end
    end
end

check(sized, 'every area of the region table has a region per route point')
check(total > 0 and same / total >= 0.97, string.format('the lookup finds a route point\'s own region (%d of %d)', same, total))

-- North Gustaberg: the west plateau (about 33 yalms above the east side) meets the east only through other areas. A
-- member on the plateau called to a spot on the east side below the cliff never walks straight at it
local ng = 106
local plateau = { zone = ng, x = -225.5, y = 38.1, z = 503.5 }
local below = { zone = ng, x = 197.1, y = -40.0, z = 501.9 }
local rp, rb = route.regionOf(ng, plateau.x, plateau.y, plateau.z), route.regionOf(ng, below.x, below.y, below.z)
check(rp ~= nil and rb ~= nil and rp ~= rb, string.format('North Gustaberg: the plateau and the east side are two regions (%s, %s)',
    tostring(rp), tostring(rb)))
local res = route.find(plateau, below, { level = 30 })
check(res.ok and res.arrival.by ~= 'start', string.format('... from the plateau: out of the area and back in (%s)',
    tostring(res.summary)))

-- Bastok Markets: under the streets there is ground with no way up; the street above it is 18 yalms away. No walk is promised:
-- a member would stand there until it gave up
local street = { zone = 235, x = -363.5, y = -10.6, z = -183.5 }
local under = route.find({ zone = 235, x = -359.5, y = 7.8, z = -183.5 }, street, { level = 75 })
check(not under.ok, string.format('Bastok Markets: no walk up from under the street (%s)', tostring(under.why or under.summary)))
local down = route.find(street, { zone = 235, x = -359.5, y = 7.8, z = -183.5 }, { level = 75 })
check(down.ok, string.format('... and down to it there is one (%s)', tostring(down.why or down.summary)))

-- Phomiuna Aqueducts: past the entrance hall there is only the way over the wooden ladders, up by a cutscene and down off the edge
local hall = { zone = 27, x = 137.0, y = 0.0, z = -240.0 }
for _, deep in ipairs({
    { 'main floor',        -142.0, -0.4,  60.0 },
    { 'east upper floor',  107.9,  -24.2, 9.4 },
    { 'west upper floor',  -108.0, -24.1, 60.0 },
    { 'west walkway',      -216.0, -6.2,  62.0 },
}) do
    local spot = { zone = 27, x = deep[2], y = deep[3], z = deep[4] }
    local there, back = route.find(hall, spot, { level = 75 }), route.find(spot, hall, { level = 75 })
    check(there.ok, string.format('Phomiuna: from the hall to the %s (%s)', deep[1], tostring(there.why or there.summary)))
    check(back.ok, string.format('... and back (%s)', tostring(back.why or back.summary)))
end

-- Al'Taieu: a spot whose nearest route points lie in a region that cannot reach it. With the regions the walk in
-- starts from a route point whose region reaches the spot; by distance alone it did not
local sea = 33
local spot = { zone = sea, x = 564.0, y = -0.1, z = -392.0 }
local ctx = { level = 75, homepointWarp = true, homepoints = true }
local function joinReaches(res)
    local st = res.ok and res.stretches[#res.stretches]
    local i = st and st.points and st.points[2]
    local r = regions.areas[sea]
    local rs = route.regionOf(sea, spot.x, spot.y, spot.z)
    if not i or not rs then
        return false
    end

    local jr = r.pts[i]
    if jr == rs then
        return true
    end

    for _, x in ipairs(r.reach[jr] or {}) do
        if x == rs then
            return true
        end
    end

    return false
end

local withRegions = route.find({ zone = 246, x = -6, y = 0, z = -10 }, spot, ctx)
check(joinReaches(withRegions), 'Al\'Taieu: the walk in starts from a route point whose region reaches the spot')
route.setRegions(false)
local byDistance = route.find({ zone = 246, x = -6, y = 0, z = -10 }, spot, ctx)
route.setRegions(regions)
check(byDistance.ok and not joinReaches(byDistance), '... (by distance alone it did not)')

-- Places nothing led to: the finder joined them to a point behind a one-way door (Halvung), or the walking map
-- lacks the way in (portals, a slide, holes in the sand)
for _, place in ipairs({
    { "Halvung, the east part",            62, -35.0,  9.7,   336.0 },
    { "Ru'Aun Gardens, the main island",  130, 20.2,   -41.4, -340.1 },
    { "Ru'Aun Gardens, Byakko's island",  130, -437.0, -70.9, 334.0 },
    { "Dragon's Aery",                    154, -10.8,  -3.9,  61.5 },
    { "Quicksand Caves, Home Point 56",   208, -984.0, 16.7,  -289.0 }, -- out by the desert hollow and its ramp
    { "Eldieme, the Hume Bones",          195, 300.0,  -0.2,  20.0 }, -- down the pit in the middle of the gate hub
    { "Eldieme, the island's exit",       195, 442.0,  -48.5, -300.0 },
}) do
    local goal = { zone = place[2], x = place[3], y = place[4], z = place[5] }
    local jeuno = { zone = 246, x = 0, y = 8, z = 0 }
    local all = { level = 75, keyItems = true, missions = true, access = true }
    check(route.find(jeuno, goal, all).ok, string.format('%s: a way in', place[1]))
    check(route.find(goal, jeuno, all).ok, string.format('%s: a way out', place[1]))
end

-- the hollows the Quicksand Caves' exits lead to: a ramp out to the desert, no way back in
for _, hollow in ipairs({
    { 'emerald', 125, -884.0, 8.8,  -421.0, -546.9, 0.3,  -435.5 },
    { 'ruby',    125, 220.0,  14.2, 13.2,   -546.9, 0.3,  -435.5 },
    { 'sapphire', 125, -379.0, 14.4, 186.9, -546.9, 0.3,  -435.5 },
    { 'topaz',   125, -325.2, 8.8,  -220.9, -546.9, 0.3,  -435.5 },
    { 'eastern', 114, 126.6,  8.2,  -20.0,  20.0,   16.5, -321.0 },
}) do
    local inside = { zone = hollow[2], x = hollow[3], y = hollow[4], z = hollow[5] }
    local desert = { zone = hollow[2], x = hollow[6], y = hollow[7], z = hollow[8] }
    local out = route.find(inside, desert, { level = 75 })
    check(out.ok and out.summary == 'on foot', string.format('Altepa, the %s hollow: out to the desert on foot', hollow[1]))
end

-- a floor one can fall onto and never leave on foot: no route, not a straight line through the wall
local sunken = route.find({ zone = 33, x = -413.3, y = -0.1, z = -101.0 }, { zone = 33, x = -640.9, y = -1.5, z = 284.7 }, { level = 75 })
check(not sunken.ok, "Al'Taieu's sunken floor: no way out on foot")
local across = route.find({ zone = 33, x = -413.3, y = -0.1, z = -101.0 }, { zone = 33, x = -485.5, y = -0.1, z = 53.0 }, { level = 75 })
check(across.ok, '... but across that floor')

-- Riverne: the displacements between the floating islands, the unstable ones only with a Giant Scale
local misareaux = { zone = 25, x = -538.5, y = -29.5, z = 359.2 }
local homePoint73 = { zone = 29, x = -520.0, y = -19.1, z = 505.0 }
local cop = { level = 75, missions = true, keyItems = true }
local noScale = route.find(misareaux, homePoint73, cop)
check(not noScale.ok, 'Riverne B01, Home Point 73 without a Giant Scale: no way')
local scale = route.find(misareaux, homePoint73, { level = 75, missions = true, keyItems = true, access = { giant_scale = true } })
check(scale.ok, '... with one: by the displacements')
check(route.find(misareaux, { zone = 30, x = 219.6, y = 95.5, z = -893.9 }, cop).ok, 'Riverne A01: an island in the middle, none needed')

-- a target in a region no route point reaches: joined by distance, as before (never no route for a lookup miss)
local r = regions.areas[ng]
check(r and r.main ~= nil, 'North Gustaberg has a main region')

print(string.format('test_travel_regions: %d passed, %d failed', passed, failed))
