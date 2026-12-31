-----------------------------------
-- FFXI Offline: bot players - what a bot "sees" of the monsters around it (2026-12-05, party brain step 2).
--
-- The map server's own aggro and link rules (mob_controller.cpp CanAggroTarget / CanDetectTarget, mob_entity.cpp
-- CanLink, zone_entities.cpp link groups), read from the monsters themselves, so a bot knows before it moves:
--   S.linkers(target, mobs, at)        the monsters that would join a fight with this one (link) if it is fought at
--                                      `at` (default: where it stands now)
--   S.watchers(pos, mobs, probe, ...)  the aggressive monsters that would notice a player standing at pos and attack
--                                      (adds): its sight / sound range covers pos and it does not check "too weak"
--   S.pullRisk(target, mobs, camp, probe)  both, along the way from the camp to the monster and back (a pull)
--   S.campRisk(camp, mobs, probe)      the aggressive monsters whose range covers a camp spot (where they stand and
--                                      where they spawn: they roam back)
-- What the monsters cannot tell Lua (aggressive, true detection) comes from bots_senses_data.lua, generated from the
-- zone data (modules/custom/tools/gen_bots_senses_data.py).
-- Only reads: nothing here moves a bot or changes a monster. A monster that cannot be read (a test world, a monster
-- gone mid-look) is left out (it neither links nor aggroes).
-- Cost: one look at a monster's numbers (about 10 server calls) is kept INFO_KEEP seconds; a pull check is distance
-- arithmetic over the zone's monsters (a few hundred), done for the nearest candidates only, one leader every 4 s.
-----------------------------------
local S = {}

local DETECT = { SIGHT = 0x01, HEARING = 0x02, LOWHP = 0x04, MAGIC = 0x20, ABILITY = 0x40, SCENT = 0x100 }
local AGGRO_AMBUSH = 0x200            -- xi.behavior.AGGRO_AMBUSH: worms, antlions (aggro within 3 yalms)
-- mobMod ids (scripts/enum/mob_mod.codegen.lua), read from xi.mobMod when it is there
local MOD = { SIGHT_RANGE = 4, SOUND_RANGE = 5, SUBLINK = 10, LINK_RADIUS = 11, DETECTION = 16, SUPERLINK = 26,
              NO_LINK = 69, MAGIC_RANGE = 72, NO_AGGRO = 67, ALWAYS_AGGRO = 37 }
-- the server's defaults when a monster has no range of its own (mob_entity.h)
local DEFAULT_SIGHT, DEFAULT_SOUND, DEFAULT_MAGIC, DEFAULT_LINK = 15, 8, 20, 10

local INFO_KEEP  = 30    -- seconds a monster's numbers are kept
local MARGIN     = 3     -- yalms added to a range: monsters roam, players are not points
local PATH_STEP  = 5     -- yalms between two points checked on the way to a pull
local TOO_WEAK   = 0     -- EMobDifficulty::TooWeak (charutils.h)

local data
local info = {}          -- [mob id] = { at = time, ... }

local function now()
    return os.time()
end

local function flagsOf(pool)
    if data == nil then
        local ok, d = pcall(require, 'modules/custom/lua/bots_senses_data')
        data = (ok and type(d) == 'table') and d or {}
    end

    return data[pool] or 0
end

local function band(a, b)
    if bit and bit.band then
        return bit.band(a, b)
    end

    local r, p = 0, 1
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then
            r = r + p
        end

        a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2
    end

    return r
end

local function modId(name)
    return (xi and xi.mobMod and xi.mobMod[name]) or MOD[name]
end

local function d2(a, b)
    return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2
end

-- A nearby monster can disappear between the zone scan and the pull check.
-- Ignore that entry and keep checking the other monsters on the route.
local function nearbyPosition(mob)
    local pos = mob:getPos()
    if pos and pos.x and pos.z then
        return pos
    end

    return nil
end

-- a monster's numbers (nil: it cannot be read)
function S.info(mob)
    local id = mob:getID()
    local i = info[id]
    local t = now()
    if i and t - i.at < INFO_KEEP then
        return i
    end

    local ok, r = pcall(function()
        local function mm(name, default)
            local v = mob:getMobMod(modId(name))
            if (v == nil or v == 0) and default then
                return default
            end

            return v or 0
        end

        local f = flagsOf(mob:getPool())
        return {
            aggressive = band(f, 1) ~= 0 or mm('ALWAYS_AGGRO') > 0,
            noAggro    = mm('NO_AGGRO') > 0,
            trueDetect = band(f, 2) ~= 0,
            detects    = mm('DETECTION'),
            sight      = mm('SIGHT_RANGE', DEFAULT_SIGHT),
            sound      = mm('SOUND_RANGE', DEFAULT_SOUND),
            magic      = mm('MAGIC_RANGE', DEFAULT_MAGIC),
            linkRadius = mm('LINK_RADIUS', DEFAULT_LINK),
            noLink     = mm('NO_LINK') > 0,
            sublink    = mm('SUBLINK'),
            superlink  = mm('SUPERLINK'),
            link       = (mob:getLink() or 0) > 0,
            family     = mob:getFamily(),
            ambush     = band(mob:getBehavior() or 0, AGGRO_AMBUSH) ~= 0,
        }
    end)
    if not ok or type(r) ~= 'table' then
        info[id] = nil
        return nil
    end

    r.at = t
    info[id] = r
    return r
end

-- how far away this monster notices a player who walks by (no sneak, no invisible: bots use neither yet), at rest
-- or walking; 0 when it does not aggro at all. Casting (magic) and low HP / abilities are not counted here.
function S.noticeRange(i)
    if not i or not i.aggressive or i.noAggro then
        return 0
    end

    local r = 0
    if band(i.detects, DETECT.SIGHT) ~= 0 then
        r = math.max(r, i.sight)
    end

    if band(i.detects, DETECT.HEARING) ~= 0 then
        r = math.max(r, i.sound)
    end

    if i.ambush then
        r = math.max(r, 3)
    end

    return r
end

local function roaming(mob)
    local ok, busy = pcall(function()
        return not mob:isAlive() or mob:isEngaged() or mob:getTarget() ~= nil
    end)
    return ok and not busy
end

local function isEnemy(mob)
    local ok, a = pcall(function()
        return mob:getAllegiance()
    end)
    return ok and a == ((xi and xi.allegiance and xi.allegiance.MOB) or 0)
end

-- same link group as the server forms it (zone_entities.cpp): superlink, else family (both link) or sublink
local function sameGroup(t, m)
    if t.superlink ~= 0 then
        return m.superlink == t.superlink
    end

    if t.link and m.link and t.family == m.family then
        return true
    end

    return t.sublink ~= 0 and m.sublink == t.sublink
end

-- the monsters that would join a fight with `target` if it is fought at `at` (default: where it stands).
-- (CanLink: a roaming member of its link group within that member's link radius of the fight, that can see it.
--  A member that sees only (no hearing) must also face it: monsters turn as they roam, so that is not counted.)
function S.linkers(target, mobs, at)
    local t = S.info(target)
    if not t then
        return {}
    end

    local here = at == nil
    at = at or target:getPos()
    local out = {}
    local tid = target:getID()
    for _, m in ipairs(mobs) do
        if m:getID() ~= tid and isEnemy(m) and roaming(m) then
            local i = S.info(m)
            if i and not i.noLink and sameGroup(t, i) then
                local r = i.linkRadius + MARGIN
                local pos = nearbyPosition(m)
                if pos and d2(pos, at) <= r * r then
                    local seen = true
                    if here then
                        local ok, s = pcall(function()
                            return m:canSee(target)
                        end)
                        seen = not ok or s ~= false
                    end

                    if seen then
                        out[#out + 1] = m
                    end
                end
            end
        end
    end

    return out
end

-- levels under a player's at which a monster checks "too weak" (no exp), roughly and on the careful side: for a
-- probe given as a level only (a camp chosen before the bots are in the zone)
local function weakGap(lvl)
    return (lvl <= 20 and 4) or (lvl <= 40 and 6) or 8
end

-- would this monster attack `probe` (the weakest player of the party, or just its level) at all? Monsters do not
-- aggro a player they check "too weak" to (zone_entities.cpp), unless it is resting.
function S.aggroesOn(mob, probe)
    local i = S.info(mob)
    if S.noticeRange(i) <= 0 then
        return false
    end

    if not probe then
        return true
    end

    if type(probe) == 'number' then
        local ok, ml = pcall(function()
            return mob:getMainLvl()
        end)
        return not ok or ml == nil or ml > probe - weakGap(probe)
    end

    local ok, c = pcall(function()
        return probe:checkDifficulty(mob)
    end)
    if not ok or c == nil then
        return true
    end

    return c > TOO_WEAK
end

-- the aggressive monsters that would notice a player standing at pos (adds), but `skip` (a monster id -> true table)
function S.watchers(pos, mobs, probe, skip, margin)
    local out = {}
    margin = margin or MARGIN
    for _, m in ipairs(mobs) do
        if not (skip and skip[m:getID()]) and isEnemy(m) and roaming(m) and S.aggroesOn(m, probe) then
            local r = S.noticeRange(S.info(m)) + margin
            local here = nearbyPosition(m)
            if here and d2(here, pos) <= r * r then
                out[#out + 1] = m
            end
        end
    end

    return out
end

local function points(a, b)
    local d = math.sqrt(d2(a, b))
    local n = math.max(1, math.ceil(d / PATH_STEP))
    local out = {}
    for k = 0, n do
        local f = k / n
        out[#out + 1] = { x = a.x + (b.x - a.x) * f, y = a.y + (b.y - a.y) * f, z = a.z + (b.z - a.z) * f }
    end

    return out
end

-----------------------------------
-- (2026-12-05, stage 2) walking around them: a way from a to b that keeps out of every aggressive monster's notice
-- range (a circle), as a player walks around a goblin instead of past it. The straight line when it is clear; else a
-- detour beside the first monster in the way, on either side (the shorter one that works), a few times over.
-- Returns the points to walk to in order (the last one is b), or nil when there is no clear way.
-----------------------------------
local ROUTE_DEPTH = 4     -- detours on detours (2 sides x 2 halves per level: at most a few hundred line checks)
local ROUTE_SIDE  = 2     -- yalms outside a monster's circle where a detour passes

local function circlesFor(a, b, mobs, probe, skip, extra)
    local minX, maxX = math.min(a.x, b.x) - 40, math.max(a.x, b.x) + 40
    local minZ, maxZ = math.min(a.z, b.z) - 40, math.max(a.z, b.z) + 40
    local out = {}
    for _, c in ipairs(extra or {}) do
        out[#out + 1] = c
    end
    for _, m in ipairs(mobs) do
        if not (skip and skip[m:getID()]) then
            local p = nearbyPosition(m)
            if p and p.x >= minX and p.x <= maxX and p.z >= minZ and p.z <= maxZ and isEnemy(m) and roaming(m) and S.aggroesOn(m, probe) then
                out[#out + 1] = { x = p.x, z = p.z, r = S.noticeRange(S.info(m)) + MARGIN, mob = m }
            end
        end
    end

    return out
end

-- distance from c to the segment a-b, and the closest point on it
local function segDist(a, b, c)
    local dx, dz = b.x - a.x, b.z - a.z
    local len2 = dx * dx + dz * dz
    local f = len2 > 0 and math.max(0, math.min(1, ((c.x - a.x) * dx + (c.z - a.z) * dz) / len2)) or 0
    local q = { x = a.x + dx * f, y = a.y and b.y and (a.y + (b.y - a.y) * f) or a.y, z = a.z + dz * f }
    return math.sqrt((c.x - q.x) ^ 2 + (c.z - q.z) ^ 2), q, f
end

local function inside(p, circles)
    for _, c in ipairs(circles) do
        if (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2 < c.r * c.r then
            return c
        end
    end

    return nil
end

local function pathLength(a, list)
    local len, prev = 0, a
    for _, p in ipairs(list) do
        len = len + math.sqrt(d2(prev, p))
        prev = p
    end

    return len
end

local function plan(a, b, circles, nav, depth)
    -- the first circle in the way (nearest to a along the line); circles a stands in are left out (it is already there)
    local block, blockF
    for _, c in ipairs(circles) do
        if (a.x - c.x) ^ 2 + (a.z - c.z) ^ 2 >= c.r * c.r then
            local dist, _, f = segDist(a, b, c)
            if dist < c.r and (not block or f < blockF) then
                block, blockF = c, f
            end
        end
    end

    if not block then
        return { b }
    end

    if depth <= 0 then
        return nil
    end

    local _, q = segDist(a, b, block)
    local nx, nz = q.x - block.x, q.z - block.z
    local n = math.sqrt(nx * nx + nz * nz)
    if n < 0.01 then -- (the line runs through its centre: step aside, square to the line)
        nx, nz = -(b.z - a.z), b.x - a.x
        n = math.sqrt(nx * nx + nz * nz)
        if n < 0.01 then
            return nil
        end
    end

    nx, nz = nx / n, nz / n
    local best, bestLen
    for _, s in ipairs({ 1, -1 }) do
        local w = { x = block.x + s * nx * (block.r + ROUTE_SIDE), y = q.y, z = block.z + s * nz * (block.r + ROUTE_SIDE) }
        if not inside(w, circles) and (not nav or nav(w)) then
            local first = plan(a, w, circles, nav, depth - 1)
            local rest = first and plan(w, b, circles, nav, depth - 1)
            if rest then
                for _, p in ipairs(rest) do
                    first[#first + 1] = p
                end

                local len = pathLength(a, first)
                if not best or len < bestLen then
                    best, bestLen = first, len
                end
            end
        end
    end

    return best
end

-- a way from a to b out of the notice range of the aggressive monsters (but those in `skip`) that would attack
-- `probe`; nav(p) says whether a detour point is walkable (zone:isNavigablePoint). nil: none (b itself is in a range).
-- `extra`: more circles to keep out of ({ x, z, r }), such as the link circles of the pulled monster's kin (pullRisk)
function S.route(a, b, mobs, probe, skip, nav, extra)
    local circles = circlesFor(a, b, mobs, probe, skip, extra)
    if inside(b, circles) then
        return nil
    end

    return plan(a, b, circles, nav, ROUTE_DEPTH)
end

-- every point every PATH_STEP yalms along a walk (from a through the route's points)
local function along(a, route)
    local out, prev = {}, a
    for _, p in ipairs(route) do
        for k, q in ipairs(points(prev, p)) do
            if k > 1 or #out == 0 then
                out[#out + 1] = q
            end
        end

        prev = p
    end

    return out
end

-- a pull of `target` to `camp`: the monsters that would link on the way back (the target follows the puller) and
-- the aggressive ones that would notice the puller on the way out and back. With nav (zone:isNavigablePoint) the
-- way may go around aggressive monsters (S.route); without it a straight line stands for the path.
-- Returns links, adds (lists of monsters) - both empty: a clean pull - and the way out (points from the camp to the
-- monster, the last one the monster's spot; nil without camp or when there is none).
function S.pullRisk(target, mobs, camp, probe, nav)
    local links, adds, seen = {}, {}, {}
    local tid = target:getID()
    local skip = { [tid] = true }
    for _, m in ipairs(S.linkers(target, mobs)) do
        if not seen[m:getID()] then
            seen[m:getID()] = true
            links[#links + 1] = m
        end
    end

    if not camp then
        return links, adds, nil
    end

    -- (2026-12-06: "they can pull aggressive monster or chain link monsters, they just have to look around and
    -- make sure they are not too close to link when they pull it to camp") the way back keeps the pulled monster out of
    -- the link circles of its kin (the roaming monsters of its link group), as a player drags it around them; only kin
    -- by the monster itself (above: they join at once) or with no way around make it a risky pull
    local tp = target:getPos()
    local kin = nil
    if nav and #links == 0 then
        local t = S.info(target)
        kin = {}
        for _, m in ipairs(mobs) do
            if m:getID() ~= tid and isEnemy(m) and roaming(m) then
                local i = S.info(m)
                if t and i and not i.noLink and sameGroup(t, i) then
                    local p = nearbyPosition(m)
                    if p then
                        kin[#kin + 1] = { x = p.x, z = p.z, r = i.linkRadius + MARGIN, mob = m }
                    end
                end
            end
        end
    end
    local way = nav and S.route(camp, tp, mobs, probe, skip, nav, kin) or nil
    local walk = along(camp, way or { tp })
    for _, p in ipairs(walk) do
        for _, m in ipairs(S.linkers(target, mobs, p)) do
            if not seen[m:getID()] then
                seen[m:getID()] = true
                links[#links + 1] = m
            end
        end

        if not way then
            for _, m in ipairs(S.watchers(p, mobs, probe, skip)) do
                if not seen[m:getID()] then
                    seen[m:getID()] = true
                    adds[#adds + 1] = m
                end
            end
        end
    end

    return links, adds, way
end

-- the aggressive monsters whose range covers a camp spot, where they stand now and where they spawn
function S.campRisk(camp, mobs, probe)
    local out = {}
    for _, m in ipairs(mobs) do
        if isEnemy(m) and m:isAlive() and S.aggroesOn(m, probe) then
            local r = S.noticeRange(S.info(m)) + MARGIN * 2
            local pos = nearbyPosition(m)
            local near = pos and d2(pos, camp) <= r * r
            if not near then
                local ok, sp = pcall(function()
                    return m:getSpawnPos()
                end)
                near = ok and type(sp) == 'table' and sp.x ~= nil and sp.z ~= nil and d2(sp, camp) <= r * r
            end

            if near then
                out[#out + 1] = m
            end
        end
    end

    return out
end

-- the weakest standing member of a party (the one monsters aggro first: "too weak" is checked per player)
function S.probe(party)
    local best
    for _, m in ipairs(party) do
        local ok, alive = pcall(function()
            return m:isAlive()
        end)
        if ok and alive and (not best or m:getMainLvl() < best:getMainLvl()) then
            best = m
        end
    end

    return best
end

function S.forget()
    info = {}
end

return S
