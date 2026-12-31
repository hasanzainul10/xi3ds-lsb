-----------------------------------
-- Camp step 4 (bots_camps.lua): a bot party's camp from the camp table. The real table, a stand-in hunt (H).
-- Run with the server root as the current folder.
-----------------------------------
local passed, failed = 0, 0
local function check(ok, what, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. what .. (detail ~= nil and (' (' .. tostring(detail) .. ')') or ''))
    end
end

package.loaded['modules/custom/lua/bots_camps_data'] = dofile('modules/custom/lua/bots_camps_data.lua')
local C = dofile('modules/custom/lua/bots_camps.lua')
local camps = C.camps()

local hour = 12
function VanadielHour()
    return hour
end

local players = {} -- [zone id] = { {x, z} }
function GetZone(id)
    return { getPlayers = function()
        return players[id] or {}
    end }
end

local dead = {} -- [mob id] = true: down now
function GetMobByID(id)
    return { isAlive = function()
        return not dead[id]
    end, getID = function()
        return id
    end }
end

local taken = {} -- [zone id] = { camps }
local placed
local H = {
    levelRange = function(lvl, party)
        return lvl - 3, lvl + 4
    end,
    campsIn = function(z)
        return taken[z] or {}
    end,
    realPlayersIn = function(zone)
        local out = {}
        for _, p in ipairs(zone:getPlayers()) do
            out[#out + 1] = { getPos = function()
                return p
            end }
        end

        return out
    end,
    partyFit = function()
        return 0
    end,
    findCamp = function(zoneId, lvl, partyLvl, probe, others, near, levels, only)
        placed = { zone = zoneId, near = near, only = only }
        return { x = near.x + 15, y = near.y, z = near.z }
    end,
}
H.partyCamp = function()
    return 'old', 'old camp'
end

local function camp(name)
    for _, c in ipairs(camps) do
        if c.name == name then
            return c
        end
    end
end

-- a Lv15-16 party, tank and healer Lv16: exp from Lv13 (its highest 16 - 3), cap Lv19
local lv16 = { low = 15, high = 16, guard = 16, cap = 19 }

-- 1. what fits: every spot drawn reaches into the window; Valkurm's Snippers fit, Yhoator's Lv35 Mandragoras do not
local list, total = C.choices(H, nil, 15, 6, lv16, nil, nil)
local outside, names = 0, {}
for _, e in ipairs(list) do
    if e.spot.hi < 13 or e.spot.lo > 19 then
        outside = outside + 1
    end

    names[e.camp.name] = true
end

check(#list > 5 and total > 0 and outside == 0, '1. the spots that fit a Lv15-16 party, all in its window', #list)
check(names['Valkurm Dunes: Snippers and Star Bats'] and not names['Yhoator Jungle: Mandragoras'],
    '1. Valkurm Snippers fit it, Yhoator Mandragoras (Lv35-37) do not')

-- 2. weights: Standard 3, Alternate 1, twice when the spot reaches the party's highest level
local snip = camp('Valkurm Dunes: Snippers and Star Bats')
-- (a spot without aggressive monsters 6+ over a Lv16 guard: Valkurm's first Snipper spot has Lv22-23 goblins by it)
local sp
for _, s in ipairs(snip.spots) do
    local worst = 0
    for _, d in ipairs(s.danger) do
        worst = math.max(worst, d[5] == nil and d[3] or 0)
    end

    sp = sp or (worst < 22 and s or nil)
end

check(C.spotWeight(snip, snip.spots[1], { 13, 19, 16, 16 }, {}, {}, {}) == nil, '2. the first Snipper spot (Lv22-23 goblins by it) is refused')
local w = C.spotWeight(snip, sp, { 13, 19, 16, 16 }, {}, {}, { at_night = false })
check(w == 4, '2. a Standard spot with monsters at its highest level: 2 x 2 (STANDARD_W 2 since 2026-12-11)', w)
local alt = camp('Ordelle\'s Caves: Blood Bunnies')
local wa = C.spotWeight(alt, alt.spots[1], { 13, 19, 16, 16 }, {}, {}, { at_night = false })
check(wa == 2, '2. an Alternate spot with monsters at its highest level: 1 x 2', wa)

-- 3. a spot another party camps at (within 60 yalms), or by a real player (80), is not free
check(C.spotWeight(snip, sp, { 13, 19, 16, 16 }, { { x = sp.x + 30, z = sp.z } }, {}, {}) == nil, '3. another party camps there: taken')
check(C.spotWeight(snip, sp, { 13, 19, 16, 16 }, { { x = sp.x + 90, z = sp.z } }, {}, {}) ~= nil, '3. another party 90 yalms off: free')
-- (2026-12-17) other parties within CROWD_NEAR (200) yalms make a spot weigh less, so parties spread over the zone
local w1 = C.spotWeight(snip, sp, { 13, 19, 16, 16 }, { { x = sp.x + 90, z = sp.z } }, {}, { at_night = false })
local w2 = C.spotWeight(snip, sp, { 13, 19, 16, 16 }, { { x = sp.x + 90, z = sp.z }, { x = sp.x, z = sp.z + 150 } }, {}, { at_night = false })
local wFar = C.spotWeight(snip, sp, { 13, 19, 16, 16 }, { { x = sp.x + 250, z = sp.z } }, {}, { at_night = false })
check(w1 == 2, '3b. one party 90 yalms off: the weight halved (4 / 2)', w1)
check(w2 and math.abs(w2 - 4 / 3) < 1e-9, '3b. two parties within 200 yalms: a third (4 / 3)', w2)
check(wFar == 4, '3b. a party 250 yalms off: full weight', wFar)
check(C.spotWeight(snip, sp, { 13, 19, 16, 16 }, {}, { { x = sp.x, z = sp.z + 50 } }, {}) == nil, '3. you 50 yalms away: not there')

-- 4. dangers: one 6+ over the guard keeps a party out; one of the night only at night
local fake = { kind = 'alternate', spots = {} }
local nightSpot = { x = 0, z = 0, lo = 15, hi = 17, danger = { { 'Bogy', 23, 25, 1, 'at_night' } } }
check(C.spotWeight(fake, nightSpot, { 13, 19, 16, 16 }, {}, {}, { at_night = false }) ~= nil, '4. Bogy (Lv25) by day: the spot is fine')
check(C.spotWeight(fake, nightSpot, { 13, 19, 16, 16 }, {}, {}, { at_night = true }) == nil, '4. Bogy at night: not this spot')
local alwaysSpot = { x = 0, z = 0, lo = 15, hi = 17, danger = { { 'Goblin_Mugger', 20, 21, 2, nil } } }
check(C.spotWeight(fake, alwaysSpot, { 13, 19, 16, 16 }, {}, {}, {}) ~= nil, '4. goblins Lv21 with a Lv16 guard (+5): allowed')
alwaysSpot.danger[1][3] = 22
check(C.spotWeight(fake, alwaysSpot, { 13, 19, 16, 16 }, {}, {}, {}) == nil, '4. goblins Lv22 (+6 over the guard): not this spot')
hour = 22
check(C.timeNow().at_night == true and C.timeNow().at_evening == true, '4. 22:00 is night')
hour = 12

-- 5. the zone and the camp: placed by the old finder among the spot's monsters, the camp named
C.hook(H)
local zoneId, c, chance = H.partyCamp(15, 6, nil, nil, lv16)
local only = placed and placed.only
local ids = 0
for k in pairs(only or {}) do
    ids = ids + (type(k) == 'number' and 1 or 0)
end

check(type(zoneId) == 'number' and c and c.x and chance and chance > 0, '5. a zone and a camp from the table', zoneId)
check(only and ids >= 3 and type(only.name) == 'string' and only.name:find('guide Lv', 1, true) ~= nil,
    '5. the finder gets the spot\'s monsters and the camp\'s name', only and only.name)
local all = 0
for k in pairs(only or {}) do
    if type(k) == 'number' and math.floor((k - 16777216) / 4096) ~= zoneId then
        all = all + 1
    end
end

check(all == 0, '5. all of those monsters in the zone drawn')

-- 6. nothing fits (a Lv95 party: the table ends with Lv82 monsters): the old zone list and finder, as before
local z95, c95 = H.partyCamp(95, 6, nil, nil, { low = 95, high = 95, guard = 95, cap = 98 })
check(z95 == 'old' and c95 == 'old camp', '6. no table camp for Lv95: the old way')
-- (2026-12-16, camp step 6) the table holds Lv30-75 camps too
local z70, c70 = H.partyCamp(70, 6, nil, nil, { low = 70, high = 70, guard = 70, cap = 73 })
check(z70 ~= 'old' and c70 ~= 'old camp', '6. a Lv70 party: a table camp now', z70)

-- 7. a zone is avoided (a party leaving it)
local seen = {}
for _ = 1, 40 do
    local z = H.partyCamp(15, 6, nil, 103, lv16)
    seen[z] = true
end

check(not seen[103], '7. the zone it leaves is not drawn again')

-- 8. in one zone (findCamp asks first): only that zone's spots; near a place: the spots within 250 yalms first
local valkurm = 103
placed = nil
local cz = H.tableCamp(valkurm, 15, 6, nil, nil, nil, lv16)
check(cz and placed and placed.zone == valkurm, '8. a camp in Valkurm from its own spots')
local beach = camp('Valkurm Dunes: Beach Pugils').spots[3] -- (the east beach)
local farther = 0
for _ = 1, 30 do
    placed = nil
    H.tableCamp(valkurm, 18, 6, nil, nil, { x = beach.x, y = beach.y, z = beach.z }, { low = 18, high = 19, guard = 19, cap = 22 })
    if placed and (placed.near.x - beach.x) ^ 2 + (placed.near.z - beach.z) ^ 2 > 250 * 250 then
        farther = farther + 1
    end
end

check(farther == 0, '8. asked near the east beach: a spot within 250 yalms of it', farther)

-- 9. every spot taken: nil, so findCamp goes on the old way
taken[valkurm] = {}
for _, cc in ipairs(camps) do
    if cc.zone == valkurm then
        for _, s in ipairs(cc.spots) do
            table.insert(taken[valkurm], { x = s.x, z = s.z })
        end
    end
end

check(H.tableCamp(valkurm, 15, 6, nil, taken[valkurm], nil, lv16) == nil, '9. every Valkurm spot taken: the old finder')

-- 10. a Level Sync party (no party levels): the usual window by its level (lvl - 3 .. lvl + 4 here)
local syncList = C.choices(H, nil, 20, 6, nil, nil, nil)
local bad = 0
for _, e in ipairs(syncList) do
    if e.spot.hi < 17 or e.spot.lo > 24 then
        bad = bad + 1
    end
end

check(#syncList > 0 and bad == 0, '10. a Level Sync party at 20: spots in Lv17-24', #syncList)

-- 11. a spot whose own monsters are aggressive (Gusgen's 8 Skeletons Lv15-17): not for a party they outnumber
local gus = camp('Gusgen Mines: Skeletons')
check(gus and gus.spots[1].aggro >= 3, '11. Gusgen Skeletons: the table knows they are aggressive', gus and gus.spots[1].aggro)
check(C.spotWeight(gus, gus.spots[1], { 11, 19, 14, 14 }, {}, {}, {}) == nil, '11. a guard Lv14 party: not Gusgen Skeletons')
check(C.spotWeight(gus, gus.spots[1], { 15, 21, 16, 18, 16 }, {}, {}, {}) ~= nil, '11. a Lv16-18 party, guard Lv16: allowed')
check(C.spotWeight(gus, gus.spots[1], { 14, 18, 16, 16, 13 }, {}, {}, {}) == nil, '11. a Lv13-16 party, guard Lv16 (the 15:53 session): not there')
check(camp('Meriphataud Mountains: Saplings and Jubjubs') == nil, '11. Meriphataud Saplings and Jubjubs left out (Lv24-27 roamers)')

-- 11b. (2026-12-16) from Lv30 a party camps aggressive monsters as the era's did (C.AGGRO_FROM): Cape Teriggan's crabs
local crabs = camp('Cape Teriggan: Robber Crabs, Velociraptors and Terror Pugils')
local cs = crabs and crabs.spots[1]
check(cs and cs.aggro >= 3, '11b. the crab spot is aggressive', cs and cs.aggro)
check(cs and C.spotWeight(crabs, cs, { cs.hi - 2, cs.hi + 3, cs.hi - 3, cs.hi - 1, cs.hi - 3 }, {}, {}, {}) ~= nil,
    '11b. a party 1-3 under the crabs camps there')
check(C.spotWeight(gus, gus.spots[1], { 14, 18, 16, 16, 13 }, {}, {}, {}) == nil, '11b. Gusgen Skeletons still not for the Lv13-16 party')

-- 12. at least 3 of the spot's monsters up now: else another spot
local e = { camp = gus, spot = gus.spots[1], n = 1 }
for i, id in ipairs(gus.spots[1].ids) do
    dead[id] = i > 2
end

check(C.place(H, e, 16, 6, {}, nil, { low = 16, high = 18, guard = 16, cap = 21 }) == nil, '12. only 2 of the spot\'s monsters up: not placed')
dead = {}
check(C.place(H, e, 16, 6, {}, nil, { low = 16, high = 18, guard = 16, cap = 21 }) ~= nil, '12. all up: placed')

-- 13. deaths at a spot (a step aside still counts: within 60 yalms): 4 in 10 minutes block it for 30 minutes
local bs = gus.spots[1]
local zid = gus.zone
local t0 = os.time()
for i = 1, 3 do
    C.onDeath(zid, { x = bs.x + i * 5, z = bs.z }, t0 + i * 60)
end

check(not C.isBlocked(zid, { x = bs.x, z = bs.z }), '13. 3 deaths: still open')
C.onDeath(zid, { x = bs.x - 20, z = bs.z + 10 }, t0 + 240)
check(C.isBlocked(zid, { x = bs.x + 15, z = bs.z }), '13. the 4th death within 10 minutes: blocked')
check(C.spotWeight(gus, bs, { 15, 21, 16, 18, 16 }, {}, {}, {}) == nil, '13. a blocked spot is not drawn')
C.blocked[bs] = os.time() - 1
check(C.spotWeight(gus, bs, { 15, 21, 16, 18, 16 }, {}, {}, {}) ~= nil, '13. 30 minutes later: open again')
check(H.onCampDeath == C.onDeath and H.campBlocked == C.isBlocked, '13. the hunt\'s death hooks are set')

print(string.format('%d passed, %d failed', passed, failed))
