-----------------------------------
-- Bot parties camp at the camps of the era leveling guides (camp step 4, 2026-12-10)
--
-- The camp table (bots_camps_data.lua, made by modules/custom/tools/gen_bots_camps_data.py from the guides and our
-- zone data) lists each camp's spots: one party each, its monsters' mob ids and levels, and the aggressive monsters
-- around it. Here a party (3+ members) takes a free spot that fits it, before the old camp finder:
--  * fits: the spot's monster levels reach into the party's window (bots_hunt.lua H.partyLevels: at least a decent
--    challenge to its highest member, at most its cap over the guard and the lowest member; a Level Sync party: the
--    usual window by its level);
--  * free: no other party camps within SPOT_TAKEN yalms of it, no real player within CAMP_SPACE + 20 (you and your party
--    keep the zone to yourselves, as before);
--  * safe: no aggressive monster around it SAFE_OVER+ levels over the party's guard, those of the night counted at night;
--    a spot whose own monsters are aggressive (AGGRO_SPOT+ of them) only for a party that outlevels them, its guard and
--    its lowest member (the 14:21 session: Gusgen's 8 aggressive Skeletons Lv15-17 killed a Lv11-14 party 229 times;
--    the 15:53 one: a Lv13-16 party, guard Lv16, sat there 9 minutes with no pull: the hunt pulls no linking pack);
--  * alive: at least MIN_FIT of its monsters up now that the party would pull (the 14:21 session: spots with 1-2 of them
--    sent parties off again after one pull);
--  * not blocked: BLOCK_DEATHS deaths at a spot within BLOCK_WINDOW s block it for BLOCK_FOR s (H.onCampDeath);
--  * drawn: Standard camps (the classic ones) weigh STANDARD_W, Alternate ones 1, twice as much when the spot has monsters
--    at or over the party's highest level (better exp).
-- The camp itself is then placed by the old finder (H.findCamp with `only` = the spot's monsters): walkable ground, away
-- from strong roamers, spaced from the other camps. No table spot (all taken, none safe; the table holds Lv10-75 since 2026-12-16): the old finder,
-- zone list and all, as before. Solo bots: as before.
-----------------------------------
local C = {}

C.SPOT_TAKEN = 60  -- yalms: another party's camp this close takes the spot
C.PLAYER_NEAR = 80 -- yalms: a real player this close keeps the spot (CAMP_SPACE 60 + 20, as bots_hunt.lua)
C.SAFE_OVER = 6    -- an aggressive monster this many levels over the guard near the spot: not this spot
C.EXP_UNDER = 2    -- the spot's highest monster at least the party's highest level - this (about "decent challenge")
C.AGGRO_SPOT = 3   -- a spot with this many aggressive monsters of its own: only when its highest is under the guard + 2
-- (2026-12-16, the Lv30-75 camps: most of their spots from Lv50 are aggressive monsters - Robber Crabs, raptors, Puks,
-- erucas, weapons - the era's usual camps from the 30s on: the puller brings one at a time and the camp itself stands
-- clear of their range, H.findCamp) the rule above holds for a party whose lowest member is under AGGRO_FROM
C.AGGRO_FROM = 30
                   -- and at most the lowest member + 1
C.MIN_FIT = 3      -- monsters of the spot up now that the party would pull, at least
C.BLOCK_DEATHS, C.BLOCK_WINDOW, C.BLOCK_FOR = 4, 600, 1800
-- (2026-12-11; the table now holds 262 spots in 29 zones) was 3
C.STANDARD_W = 2   -- a Standard camp's weight (Alternate: 1)
C.CROWD_NEAR, C.CROWD_W = 200, 1 -- yalms; each other party's camp that near: the weight / (1 + CROWD_W a camp)
C.TRIES = 6        -- spots tried (drawn) before the old finder

local data -- the table, read once
C.blocked = {} -- [spot] = os.time() it is blocked until (deaths there)
local deaths = {} -- [spot] = { os.time() of each death }
function C.camps()
    if data == nil then
        local ok, t = pcall(require, 'modules/custom/lua/bots_camps_data')
        data = (ok and type(t) == 'table') and t or false
    end

    return data or {}
end

local function d2(a, b)
    local dx, dz = a.x - b.x, a.z - b.z
    return dx * dx + dz * dz
end

-- night / evening now (for the dangers that spawn at those times), from the Vana'diel hour
function C.timeNow()
    local ok, hour = pcall(VanadielHour)
    if not ok or type(hour) ~= 'number' then
        return { at_night = false, at_evening = false }
    end

    -- (2026-12-12) from 2 Vana'diel hours before (5 min): a hunt lasts longer than that (bots_hunt.lua H.nightNow)
    return { at_night = hour >= 18 or hour < 4, at_evening = hour >= 16 or hour < 6 }
end

-- the party's window: lowest useful monster level (for exp) and highest (safety); its guard (the lower of tank and healer)
function C.window(H, lvl, partyLvl, levels)
    if levels then
        return levels.high - C.EXP_UNDER, levels.cap, levels.guard, levels.high, levels.low or levels.guard
    end

    local lo, hi = H.levelRange(lvl, partyLvl)
    return lo, hi, lvl, lvl, lvl
end

-- whether a spot fits, is free and safe; returns its weight (nil: not this spot)
function C.spotWeight(camp, spot, win, others, players, time)
    local lo, hi, guard, high = win[1], win[2], win[3], win[4]
    local low = win[5] or guard
    if spot.hi < lo or spot.lo > hi then
        return nil
    end

    if (spot.aggro or 0) >= C.AGGRO_SPOT and low < C.AGGRO_FROM and (spot.hi >= guard + 2 or spot.hi > low + 1) then
        return nil -- (its own monsters come at the party in a pack)
    end

    if (C.blocked[spot] or 0) > os.time() then
        return nil
    end

    -- (2026-12-16) a party member fell on its way here to a monster far above it: closed to parties up to its level
    local wb = C.wayBlocked[spot]
    if wb and wb.untilT > os.time() and low <= wb.lvl then
        return nil
    end

    local at = { x = spot.x, z = spot.z }
    for _, c in ipairs(others) do
        if d2(c, at) <= C.SPOT_TAKEN * C.SPOT_TAKEN then
            return nil
        end
    end

    for _, p in ipairs(players) do
        if d2(p, at) <= C.PLAYER_NEAR * C.PLAYER_NEAR then
            return nil
        end
    end

    for _, d in ipairs(spot.danger or {}) do
        local up = d[5] == nil or time[d[5]] == true -- (weather and fog: the live check where the camp is placed)
        if up and d[3] >= guard + C.SAFE_OVER then
            return nil
        end
    end

    local w = camp.kind == 'standard' and C.STANDARD_W or 1
    if math.min(spot.hi, hi) >= high then
        w = w * 2
    end

    -- (2026-12-17, the 11:35 session: half the Valkurm camps on its east side, 10% by Selbina, where the table has
    -- fewer spots) each other party camped within CROWD_NEAR yalms makes a spot weigh less, so
    -- the parties spread over the zone (a spot is never closed for it: the safety rules above still decide)
    local crowd = 0
    for _, c in ipairs(others) do
        if d2(c, at) <= C.CROWD_NEAR * C.CROWD_NEAR then
            crowd = crowd + 1
        end
    end

    return w / (1 + crowd * C.CROWD_W)
end

-- the spots of one zone (zoneId) or all zones (nil) that fit, with their weights
function C.choices(H, zoneId, lvl, partyLvl, levels, otherCamps, avoid)
    local lo, hi, guard, high, low = C.window(H, lvl, partyLvl, levels)
    local win = { lo, hi, guard, high, low }
    local time = C.timeNow()
    local out, total = {}, 0
    local othersOf, playersOf = {}, {}
    for _, camp in ipairs(C.camps()) do
        if (zoneId == nil or camp.zone == zoneId) and camp.zone ~= avoid then
            local z = camp.zone
            if not othersOf[z] then
                othersOf[z] = (zoneId ~= nil and otherCamps) or (H.campsIn and H.campsIn(z)) or {}
                local ps = {}
                local zone = GetZone(z)
                if zone and H.realPlayersIn then
                    for _, p in ipairs(H.realPlayersIn(zone)) do
                        ps[#ps + 1] = p:getPos()
                    end
                end

                playersOf[z] = ps
            end

            for i, spot in ipairs(camp.spots) do
                local w = C.spotWeight(camp, spot, win, othersOf[z], playersOf[z], time)
                if w then
                    out[#out + 1] = { camp = camp, spot = spot, n = i, w = w }
                    total = total + w
                end
            end
        end
    end

    return out, total
end

-- a weighted draw, taken out of the list
local function draw(list, total)
    local r = math.random() * total
    for i, e in ipairs(list) do
        r = r - e.w
        if r <= 0 then
            table.remove(list, i)
            return e, total - e.w
        end
    end

    local e = table.remove(list)
    return e, total - (e and e.w or 0)
end

-- how many of the spot's monsters are up now and would be pulled by this party (H.partyFit)
function C.fitNow(H, spot, lvl, partyLvl, probe, levels)
    local n = 0
    for _, id in ipairs(spot.ids) do
        local mob = GetMobByID(id)
        local ok, up = pcall(function()
            return mob ~= nil and mob:isAlive()
        end)
        if ok and up then
            if type(probe) == 'number' or probe == nil or not H.partyFit then
                n = n + 1
            else
                local okF, f = pcall(H.partyFit, probe, mob, type(partyLvl) == 'number' and partyLvl or 3, lvl, levels)
                n = n + ((okF and f ~= nil) and 1 or 0)
            end
        end
    end

    return n
end

-- the camp at a drawn spot: the old finder among the spot's monsters (and its chain fillers)
function C.place(H, e, lvl, partyLvl, probe, otherCamps, levels)
    if C.fitNow(H, e.spot, lvl, partyLvl, probe, levels) < C.MIN_FIT then
        return nil
    end

    local only = { name = string.format('%s (spot %d of %d, guide Lv%d-%d)', e.camp.name, e.n, #e.camp.spots,
        e.camp.guide[1], e.camp.guide[2]) }
    for _, id in ipairs(e.spot.ids) do
        only[id] = true
    end

    for _, id in ipairs(e.spot.fill or {}) do
        only[id] = true
    end

    local spot = { x = e.spot.x, y = e.spot.y, z = e.spot.z }
    return H.findCamp(e.camp.zone, lvl, partyLvl, probe, otherCamps, spot, levels, only)
end

-- H.tableCamp: a camp in this zone from the table (findCamp asks it first for a party); nil: the old finder
C.NEAR_SPOT = 250 -- yalms: a camp asked for near a place (the party moving camp in its zone): the spots this close first

function C.inZone(H, zoneId, lvl, partyLvl, probe, otherCamps, near, levels)
    local list, total = C.choices(H, zoneId, lvl, partyLvl, levels, otherCamps, nil)
    if near and type(near) == 'table' and near.x then
        local close, sum = {}, 0
        for _, e in ipairs(list) do
            if d2(e.spot, near) <= C.NEAR_SPOT * C.NEAR_SPOT then
                close[#close + 1] = e
                sum = sum + e.w
            end
        end

        if #close > 0 then
            list, total = close, sum
        end
    end

    for _ = 1, C.TRIES do
        if #list == 0 then
            return nil
        end

        local e
        e, total = draw(list, total)
        local camp = e and C.place(H, e, lvl, partyLvl, probe, otherCamps, levels)
        if camp then
            return camp
        end
    end

    return nil
end

-- the wrapped H.partyCamp: a zone and a camp from the table first (any zone with a free spot that fits)
function C.anyZone(H, huntLvl, size, probe, avoid, levels)
    local list, total = C.choices(H, nil, huntLvl, size, levels, nil, avoid)
    local all = total
    for _ = 1, C.TRIES do
        if #list == 0 then
            return nil
        end

        local e
        local w = 0
        e, total = draw(list, total)
        w = e and e.w or 0
        local camp = e and C.place(H, e, huntLvl, size, probe, nil, levels)
        if camp then
            local there = H.campsIn and #H.campsIn(e.camp.zone) or 0
            return e.camp.zone, camp, all > 0 and w / all or nil, there
        end
    end

    return nil
end

-- the table spot a camp is at (within SPOT_TAKEN yalms), or nil
function C.spotAt(zoneId, camp)
    if not camp or not camp.x then
        return nil
    end

    for _, c in ipairs(C.camps()) do
        if c.zone == zoneId then
            for _, spot in ipairs(c.spots) do
                if d2(spot, camp) <= C.SPOT_TAKEN * C.SPOT_TAKEN then
                    return spot, c
                end
            end
        end
    end

    return nil
end

-- H.onCampDeath: a party member fell at its camp; BLOCK_DEATHS at one table spot within BLOCK_WINDOW s block it
function C.onDeath(zoneId, camp, t)
    local spot, c = C.spotAt(zoneId, camp)
    if not spot then
        return
    end

    t = t or os.time()
    local list = deaths[spot] or {}
    local keep = {}
    for _, at in ipairs(list) do
        if t - at <= C.BLOCK_WINDOW then
            keep[#keep + 1] = at
        end
    end

    keep[#keep + 1] = t
    deaths[spot] = keep
    if #keep >= C.BLOCK_DEATHS and (C.blocked[spot] or 0) <= t then
        C.blocked[spot] = t + C.BLOCK_FOR
        print(string.format('[bots] camp table: %s - %d deaths there in %d minutes: no party camps there for %d minutes',
            c.name, #keep, math.floor(C.BLOCK_WINDOW / 60), math.floor(C.BLOCK_FOR / 60)))
    end
end

-- H.onWayBlockSpot (bots_hunt.lua H.onWayDeath): the table spot a party walked to when a member fell on the way, to a
-- monster of `lvl`: closed to parties whose lowest is up to `lvl` until `untilT`
C.wayBlocked = C.wayBlocked or {}
function C.onWayBlock(zoneId, camp, lvl, untilT)
    local spot = C.spotAt(zoneId, camp)
    if spot then
        C.wayBlocked[spot] = { lvl = lvl, untilT = untilT }
    end
end

-- H.campBlocked: the camp is at a blocked table spot
function C.isBlocked(zoneId, camp)
    local spot = C.spotAt(zoneId, camp)
    return spot ~= nil and (C.blocked[spot] or 0) > os.time()
end

function C.hook(H)
    if type(H) ~= 'table' or H.campTableHooked or type(H.findCamp) ~= 'function' then
        return
    end

    H.campTableHooked = true
    H.onCampDeath = C.onDeath
    H.onWayBlockSpot = C.onWayBlock
    H.campBlocked = C.isBlocked
    H.tableCamp = function(zoneId, lvl, partyLvl, probe, otherCamps, near, levels)
        return C.inZone(H, zoneId, lvl, partyLvl, probe, otherCamps, near, levels)
    end

    local partyCamp = H.partyCamp
    H.partyCamp = function(huntLvl, size, probe, avoid, levels)
        local ok, zoneId, camp, chance, there = pcall(C.anyZone, H, huntLvl, size, probe, avoid, levels)
        if ok and zoneId and camp then
            return zoneId, camp, chance, there
        end

        return partyCamp(huntLvl, size, probe, avoid, levels)
    end
end

return C
