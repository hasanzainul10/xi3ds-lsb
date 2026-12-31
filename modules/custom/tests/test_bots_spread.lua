-- (2026-12-11) bots_hunt.lua partyArea: the zone a bot party is drawn to (the 15:22 session: 16-17 parties each in Valkurm and Buburimu). Run on the
-- real code, cut out of the file (PARTY_AREAS, the zone caps and partyArea).
--   luajit test_bots_spread.lua <server root>
local root = assert(arg[1], 'usage: test_bots_spread.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)

local okC, errC = HT.compiles(root)
check(okC ~= nil, 'bots_hunt.lua compiles', errC)

local a1 = assert(hunt:find('\nlocal PARTY_AREAS = {', 1, true))
local _, a2 = assert(hunt:find('\n}\n', a1, true))
local c1 = assert(hunt:find('\nlocal ZONE_FULL_BIG, ZONE_FULL_SMALL = ', 1, true))
local _, c2 = assert(hunt:find('\n', c1 + 1, true))
local p1 = assert(hunt:find('\nlocal function partyArea(', 1, true))
local _, p2 = assert(hunt:find('\nH.SPREAD_NEAR = [^\n]*\n', p1))
local src = 'local H, partiesIn = ...\n' .. hunt:sub(a1, a2) .. hunt:sub(c1, c2) .. hunt:sub(p1, p2) ..
    '\nreturn partyArea, PARTY_AREAS, ZONE_FULL_BIG, ZONE_FULL_SMALL\n'
local H = {}
local partyArea, AREAS, BIG, SMALL = assert((loadstring or load)(src, '=partyArea'))(H, function() return 0 end)
check(BIG == 10 and SMALL == 4, 'a main camp holds 10 parties, any other zone 4', BIG .. '/' .. SMALL)

local VALKURM, BUBURIMU, LA_THEINE, JUGNER = 103, 118, 102, 104
local function bandOf(lvl)
    local out = {}
    for _, a in ipairs(AREAS) do
        if lvl >= a[1] and lvl <= a[2] then
            out[a[3]] = a[4]
        end
    end

    return out
end

local function draws(lvl, counts, n)
    local got = {}
    local crowd = function(z) return counts[z] or 0 end
    for _ = 1, n or 4000 do
        local z = partyArea(lvl, crowd)
        got[z] = (got[z] or 0) + 1
    end

    return got
end

-- 1. an empty world: the band's zones only, Valkurm the most often (it is the classic camp)
do
    local got = draws(13, {})
    local band = bandOf(13)
    local only = true
    for z in pairs(got) do
        only = only and band[z] ~= nil
    end
    check(only, 'an empty world: only the zones of its band')
    local most, mostZ = 0, nil
    for z, k in pairs(got) do
        if k > most then
            most, mostZ = k, z
        end
    end
    check(mostZ == VALKURM, 'an empty world: Valkurm the most often', mostZ)
end

-- 2. a zone's share goes down to nothing as it fills
do
    local half = draws(13, { [VALKURM] = 5 })
    local empty = draws(13, {})
    check(half[VALKURM] < empty[VALKURM] * 0.75, 'Valkurm half full: drawn much less', half[VALKURM] .. ' vs ' .. empty[VALKURM])
    local full = draws(13, { [VALKURM] = 10 })
    check((full[VALKURM] or 0) == 0, 'Valkurm full (10): never, while its band has room', full[VALKURM])
    local small = draws(13, { [LA_THEINE] = 4 })
    check((small[LA_THEINE] or 0) == 0, 'La Theine full (4): never, while its band has room')
end

-- 3. the whole band full: the zones of the bands next to it (levels within 2), not more into the full ones
do
    local counts = {}
    for z, w in pairs(bandOf(14)) do
        counts[z] = w >= 25 and 10 or 4
    end
    local got = draws(14, counts)
    local band = bandOf(14)
    local inBand = 0
    for z, k in pairs(got) do
        if band[z] then
            inBand = inBand + k
        end
    end
    check(inBand == 0, 'Lv14, its band full: none into its full zones', inBand)
    check((got[JUGNER] or 0) > 0, 'Lv14, its band full: Jugner (the 15-19 band) is drawn', got[JUGNER])
end

-- 4. every zone it may go to full: the least crowded ones only, as before
do
    local counts = {}
    for _, a in ipairs(AREAS) do
        counts[a[3]] = (a[4] >= 25 and 10 or 4) + 3
    end
    counts[BUBURIMU] = 10 -- (full, but the least crowded for what it holds)
    local got = draws(13, counts)
    check(got[BUBURIMU] == 4000, 'all full: the least crowded one', got[BUBURIMU])
end

-- 5. every zone tried: nil
do
    local skip = {}
    for _, a in ipairs(AREAS) do
        skip[a[3]] = true
    end
    check(partyArea(13, function() return 0 end, skip) == nil, 'every zone tried: none')
end

-- 6. inside a zone: the camp's monster is drawn by room (H.roomWeights / H.roomyPick), not the lowest group
check(hunt:find("local anchor = H.roomyPick(candidates, weights)", 1, true) ~= nil, 'findCamp draws its monster by room')
check(hunt:find("if math.random() < 0.4 then", 1, true) == nil, 'no more lowest group / 4-in-10 tougher draw')
do
    local r1 = assert(hunt:find('\nfunction H%.spawnOf%(', 1))
    local _, r2 = assert(hunt:find('\nfunction H%.roomyPick%(.-\nend\n', r1))
    local H4 = {}
    assert((loadstring or load)('local H = ...\n' .. hunt:sub(r1, r2), '=room'))(H4)
    local function mob(x, z) return { getSpawnPos = function() return { x = x, y = 0, z = z } end, getPos = function() return { x = 0, y = 0, z = 0 } end } end
    local camps = { { x = 0, z = 0 } }
    local room = function(p)
        local best = math.huge
        for _, c in ipairs(camps) do best = math.min(best, (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2) end
        return math.sqrt(best)
    end
    local crowded, empty = mob(10, 0), mob(300, 0)
    local list = { crowded, empty }
    local w = H4.roomWeights(list, room)
    local n = 0
    for _ = 1, 2000 do
        if H4.roomyPick(list, w) == empty then n = n + 1 end
    end
    check(n > 1900, 'the monster 300 yalms from any camp is drawn far more than the one 10 yalms from one', n)
    camps = {}
    w = H4.roomWeights(list, function() return math.huge end)
    check(w[1] == w[2], 'no other camp: every monster the same weight')
    check(H4.spawnOf(empty).x == 300, 'a monster counts where it spawns')
end

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
