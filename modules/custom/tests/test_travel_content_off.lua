-- Ctx.contentOff: an area whose content the server has off is never a stop, a warp target
-- or a destination. Before it, with every Home Point and Survival Guide marked touched, the finder warped members into
-- and through Wings of the Goddess [S] and Adoulin areas. Run with LuaJIT:
--   luajit test_travel_content_off.lua <server root>
local root = assert(arg[1], 'usage: test_travel_content_off.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end
end

local route = dofile(root .. '/modules/custom/lua/travel_route.lua')
route.setData(dofile(root .. '/modules/custom/lua/travel_data.lua'), dofile(root .. '/modules/custom/lua/gates_data.lua'),
    dofile(root .. '/modules/custom/lua/travel_mesh.lua'))
local z = function(key) return assert(route.zoneId(key), key) end
local allWarps = { level = 75, homepointWarp = true, homepoints = true, guideWarp = true, guides = true, outposts = true,
    jeunoWarper = true, keyItems = true, missions = true, access = true, mounts = true, nation = 1 }
local off = {}
for _, key in ipairs({ 'batallia_downs_s', 'southern_san_doria_s', 'bastok_markets_s', 'windurst_waters_s', 'jugner_forest_s',
    'castle_zvahl_keep_s', 'xarcabard_s', 'western_adoulin', 'eastern_adoulin', 'yahse_hunting_grounds', 'marjami_ravine' }) do
    off[z(key)] = true
end
local function with(extra)
    local c = {}
    for k, v in pairs(allWarps) do c[k] = v end
    for k, v in pairs(extra) do c[k] = v end
    return c
end

-- without the filter the finder reaches a [S] area by a warp (the bug)
local before = route.find({ zone = z('bastok_markets') }, { zone = z('batallia_downs_s') }, allWarps)
check(before.ok, 'without contentOff a [S] area is reached (warp)')
-- with it: refused, and said why
local after = route.find({ zone = z('bastok_markets') }, { zone = z('batallia_downs_s') }, with({ contentOff = off }))
check(not after.ok and after.reason == 'unreachable' and tostring(after.why):find('content is off'), 'a [S] destination is refused')
local fromOff = route.find({ zone = z('yahse_hunting_grounds') }, { zone = z('bastok_markets') }, with({ contentOff = off }))
check(fromOff.ok, 'a member left in an off area may leave it')
-- era trips with every warp on never stop in an off area
for _, pair in ipairs({ { 'bastok_markets', 'valkurm_dunes' }, { 'windurst_waters', 'xarcabard' }, { 'southern_san_doria', 'jugner_forest' },
    { 'port_jeuno', 'batallia_downs' }, { 'bastok_markets', 'castle_zvahl_keep' } }) do
    local res = route.find({ zone = z(pair[1]) }, { zone = z(pair[2]) }, with({ contentOff = off }))
    local clean = res.ok
    for _, st in ipairs(res.stretches or {}) do
        if off[st.area] or off[st.toArea] then clean = false end
    end
    check(clean, pair[1] .. ' -> ' .. pair[2] .. ': found, and no stop in an off area')
end
-- On foot, by ship and by a scene neither: Promathia's areas off, every pair of a spread of areas
local cop, some = {}, {}
for id, zone in pairs(dofile(root .. '/modules/custom/lua/travel_data.lua').zones) do
    if zone.content == 'cop' then
        cop[id] = true
    elseif zone.content == nil and (zone.type == 'outdoors' or zone.type == 'city') then
        some[#some + 1] = id
    end
end

table.sort(some)
for _, access in ipairs({ { homepointWarp = false, guideWarp = false }, { homepointWarp = false, guideWarp = false, keyItems = {}, missions = {} } }) do
    access.contentOff = cop
    local ctx, found, through = with(access), 0, 0
    for i = 1, #some, 3 do
        for j = 2, #some, 5 do
            local res = route.find({ zone = some[i] }, { zone = some[j] }, ctx)
            found = found + (res.ok and 1 or 0)
            for _, st in ipairs(res.stretches or {}) do
                if cop[st.area] or cop[st.toArea] then
                    through = through + 1
                end
            end
        end
    end

    check(found > 50 and through == 0, string.format('Promathia off: %d routes, %d stops in its areas', found, through))
end

-- nil contentOff: unchanged (the same route as before)
local same = route.find({ zone = z('bastok_markets') }, { zone = z('valkurm_dunes') }, allWarps)
local same2 = route.find({ zone = z('bastok_markets') }, { zone = z('valkurm_dunes') }, with({ contentOff = {} }))
check(same.ok and same2.ok and same.total == same2.total, 'an empty contentOff changes nothing')

io.write(string.format('test_travel_content_off: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
