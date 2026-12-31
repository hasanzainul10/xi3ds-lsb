-----------------------------------
-- Squadmates V2 (2026-12-13, Discord blitz and Ryenoh: "Squadmates are just super far back after you run a distance"): keeping up
-- with the player.
--
-- A bot runs at its own walking pace (bots.cpp stepMovement), so each yalm it lost - a cast, a blocked place behind you, a slow
-- moment of the server - stayed lost until you stopped, and your Flee or movement gear was never matched. A Classic mate runs
-- faster than you to catch up, and is put beside you 30 yalms away (CTrustController WarpDistance).
--   * While it follows you it has your pace, and runs faster the further behind it is.
--   * More than 30 yalms behind for a few seconds in the same area, out of a fight: it is put behind you.
--   * (Discord Jaymz) You dropped off a ledge and it stands still up there: a bot's route never takes a drop (bots.cpp planPath,
--     AvoidLinks::Yes; a Classic mate's does), so it is put behind you as well. Not again at the same place for a while.
--   * (2026-12-14, Discord Quaiton) the same in a fight, when it cannot get down to the monster it should fight, or to you. One
--     whose monster is on its own level fights on.
--   * Realistic travel: out of a fight it is never put behind you. Far behind, it runs on; cut off, it makes its way to you, down
--     the ledge (travel_party.lua P.catchUp), and only where no way leads is it put there. In an arena, and
--     where the game itself moved you (a portal, a scene), it is as without realistic travel (P.comesAlong).
--   * (alliances, 2026-12-13) Each one that is put beside you gets a free place of its own (P.beside): rows of three behind you,
--     and where the ground behind you cannot be walked, at your side or in front. Seventeen members called over at once stood on
--     one spot before. "Far behind" and "stuck" count from the end of the line behind you (P.line): with 17 followers its last
--     places are further than 30 yalms, and those members were put behind you and walked back out, again and again.
-- Not at a camp, on an errand, while it rests, or while something holds or slows it.
-- The pace is the mod MOVE_SPEED_OVERRIDE (what !speed sets); no bot has it from anything else, so one left over is always ours.
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.pace = xi.v2.pace or {}
local P = xi.v2.pace

P.STEPS   = { { 25, 2.0 }, { 15, 1.6 }, { 8, 1.25 } } -- { further behind than this (yalms), times your pace }
P.PLACE   = 30  -- yalms
P.PLACE_S = 3   -- seconds that far away before it is put behind you
P.STUCK   = 20  -- yalms: standing still this far behind is stuck (further than any place in the line behind you)
P.LEVEL   = 2   -- yalms up or down: on another level than you
P.STUCK_S = 4   -- seconds
P.STILL   = 1.5 -- yalms: one that moves less than this stands still (at an edge its route starts over again and again)
P.AGAIN_S = 15  -- seconds before it is put behind you at the same place again
P.MAX     = 255 -- (the engine's own top speed)
-- (2026-12-18, the owner: on worlds with a faster Run speed V2 mates fall behind) the steps above are in yalms, and a bot
-- re-plans its way to you only twice a second, so the faster you run the further behind it trails, and any shortfall in its
-- pace stayed under the first step. Now it also watches the gap itself: while you run and the gap keeps opening, it runs a
-- little faster each turn (gain), and the gain settles back once it holds its place. Works at any Run speed, Flee or gear.
P.GAIN    = { up = 0.1, down = 0.05, max = 1.6, widen = 0.75, moving = 1.5, near = 4 } -- up/down per turn; widen: yalms the gap must open in a turn; moving: yalms you must move in a turn; near: closer than this it never speeds up
P.LINE    = { first = 2.5, step = 1.9, far = 5, still = 3 } -- the line behind you (bots.cpp followPosition, one behind the other): its first place, each next one, and how far past its end is "far behind" / "stuck" (yalms)
P.BESIDE  = { back = 3, row = 1.5, side = 1.5, rows = 6, apart = 1.2, recent = 10, tries = 24 } -- the places of P.beside (yalms; recent: seconds a place stays taken for one that is not there yet; tries: free places checked on the walking map at most, per arrival)

P.placed = P.placed or {} -- [leader id] = { { id, x, z, at }, ... }: the places given in the last seconds
P.lines  = P.lines or {}  -- [leader id] = { at, far, still }: the distances of P.line, reckoned once a second

local function clear(bot, st)
    if bot:getMod(xi.mod.MOVE_SPEED_OVERRIDE) ~= 0 then
        bot:setMod(xi.mod.MOVE_SPEED_OVERRIDE, 0)
    end

    st.farSince, st.stuckSince, st.stillAt = nil, nil, nil
    st.gain, st.lastFar, st.lastLeader = nil, nil, nil
end

-- (2026-12-18) how much faster than its steps say it runs: up while you run and the gap opens, back down otherwise
local function gain(st, leader, far)
    local G   = P.GAIN
    local you = leader:getPos()
    local g   = st.gain or 1
    if st.lastFar and st.lastLeader then
        local moved = math.sqrt((you.x - st.lastLeader.x) ^ 2 + (you.z - st.lastLeader.z) ^ 2)
        if moved >= G.moving and far > G.near and far > st.lastFar + G.widen then
            g = math.min(G.max, g + G.up)
        elseif far <= st.lastFar or moved < G.moving or far <= G.near then
            g = math.max(1, g - G.down)
        end
    end

    st.gain, st.lastFar, st.lastLeader = g, far, { x = you.x, z = you.z }
    return g
end

local function factor(far)
    for _, step in ipairs(P.STEPS) do
        if far > step[1] then
            return step[2]
        end
    end

    return 1
end

-- A free place beside the leader for a member that is put there (called over, caught up, after a teleporter, into a
-- battlefield): rows of three behind it; where that ground cannot be walked in a straight line from it (a wall, a ledge), at
-- its sides, then in front. Free: no other member of its party or alliance stands there, and none was given it in the last
-- seconds (one that changes areas is not there yet). With no free place left: behind it, pulled in to walkable ground, as before.
-- (2026-12-14) Each free place is checked with one probe (xi.navguard.check, no search around it), at most B.tries of them;
-- when none is good as it is, the first free place is pulled in to walkable ground once (xi.navguard.snap), and that place
-- is taken. Before, every place was searched around and then thrown away when it had moved: hundreds of probes in a
-- corridor, for each of 17 members arriving together.
-- -> x, y, z
function P.beside(bot, leader)
    local B       = P.BESIDE
    local pos     = leader:getPos()
    -- (2026-12-14) with alliances switched off (xi.v2.party.alliancesOn) the one spot of the release before them: beside the
    -- leader, put on the walking map
    -- (2026-12-15) exactly as squad_recruits.lua spotBy did there: the area by its id, the spot put on the walking map
    if not xi.v2.party.alliancesOn() then
        local x, y, z = pos.x + 1, pos.y, pos.z + 1
        if xi.navguard and xi.navguard.spot then
            local ok, nx, ny, nz = pcall(xi.navguard.spot, leader:getZoneID(), x, y, z, pos)
            if ok and nx and ny and nz then
                x, y, z = nx, ny, nz
            end
        end

        return x, y, z
    end

    local zone    = leader:getZoneID()
    local heading = -pos.rot * 2 * math.pi / 256
    local now     = os.time()
    local id      = type(bot) == 'number' and bot or bot:getID() -- (one that is offline is known by its id only)
    local taken   = {}
    for _, member in pairs(leader:getAlliance() or {}) do
        if
            member:getID() ~= id and
            member:getID() ~= leader:getID() and
            member:getZoneID() == zone
        then
            taken[#taken + 1] = { x = member:getXPos(), z = member:getZPos() }
        end
    end

    local recent = {}
    for _, spot in ipairs(P.placed[leader:getID()] or {}) do
        if
            spot.id ~= id and
            spot.zone == zone and
            now - spot.at <= B.recent
        then
            recent[#recent + 1] = spot
            taken[#taken + 1] = spot
        end
    end

    P.placed[leader:getID()] = recent
    local guard = xi.navguard
    local tries, fallback = B.tries, nil
    -- the walking map, when this area has one and the server can be asked (nil: the places are taken as before)
    local okNav, nav = pcall(function()
        return leader:getZone()
    end)
    local navFrom = nil
    if okNav and nav ~= nil and nav.findClosestNavPoint ~= nil and nav.canReach ~= nil then
        navFrom = nav:findClosestNavPoint({ x = pos.x, y = pos.y, z = pos.z })
    end

    if navFrom == nil then
        nav = nil
    end

    for _, turn in ipairs({ 0, math.pi / 2, -math.pi / 2, math.pi }) do
        local dx, dz = math.cos(heading + turn), math.sin(heading + turn)
        for row = 0, B.rows - 1 do
            for _, side in ipairs({ 0, B.side, -B.side }) do
                local back = B.back + row * B.row
                local x, z = pos.x - dx * back - dz * side, pos.z - dz * back + dx * side
                local free = true
                for _, spot in ipairs(taken) do
                    free = free and (spot.x - x) ^ 2 + (spot.z - z) ^ 2 >= B.apart * B.apart
                end

                if free and tries > 0 then
                    tries = tries - 1
                    fallback = fallback or { x = x, y = pos.y, z = z }
                    local sx, sy, sz, how = x, pos.y, z, 'unknown'
                    if guard and guard.check then
                        sx, sy, sz, how = guard.check(leader, { x = x, y = pos.y, z = z }, pos)
                    end

                    -- (soak 2026-12-14) and a bot can walk from it: it is put on the walking map's point under it
                    -- (bots.cpp planPath takes no route from a spot further than 0.75 yalms sideways or 1.5 up or down
                    -- from the map), which is a little above or below and has a route to you. A place under a rock
                    -- passed the probe above, and three members stood frozen there through a whole fight
                    if (how == 'ok' or how == 'unknown') and nav ~= nil then
                        local g = nav:findClosestNavPoint({ x = sx, y = sy, z = sz })
                        if
                            g == nil or
                            (g.x - sx) ^ 2 + (g.z - sz) ^ 2 > 0.75 * 0.75 or
                            math.abs(g.y - sy) > 3 or
                            not nav:canReach(g, navFrom)
                        then
                            how = 'no route'
                        else
                            sx, sy, sz = g.x, g.y, g.z
                        end
                    end

                    if how == 'ok' or how == 'unknown' then
                        table.insert(recent, { id = id, x = sx, z = sz, zone = zone, at = now })

                        return sx, sy, sz
                    end
                end
            end
        end
    end

    -- (none good as it is: the first free place, pulled in to walkable ground once; a place the search moved is kept)
    if fallback ~= nil and guard and guard.snap then
        local sx, sy, sz, how = guard.snap(leader, fallback, pos, 'anchor')
        if how == 'ok' or how == 'moved' or how == 'unknown' then
            table.insert(recent, { id = id, x = sx, z = sz, zone = zone, at = now })

            return sx, sy, sz
        end
    end

    local dx, dz = math.cos(heading), math.sin(heading)
    if guard and guard.spot then
        return guard.spot(leader, pos.x - dx * B.back, pos.y, pos.z - dz * B.back, pos)
    end

    return pos.x - dx * B.back, pos.y, pos.z - dz * B.back
end

-- how far behind the leader is "far behind" and "stuck" for its followers: at least P.PLACE and P.STUCK, and past the end of
-- the line they stand in behind it (one place each, bots.cpp reserveFollowPosition). -> far, still
function P.line(leader)
    if not xi.v2.party.alliancesOn() then
        return P.PLACE, P.STUCK -- (2026-12-14: alliances switched off, the distances of the release before them)
    end

    local id, now = leader:getID(), os.time()
    local kept = P.lines[id]
    if kept == nil or kept.at ~= now then
        local followers = 0
        for _, member in pairs(leader:getAlliance() or {}) do
            if member:getID() ~= id and BotIsBot(member:getID()) then
                followers = followers + 1
            end
        end

        local last = P.LINE.first + followers * P.LINE.step
        kept = { at = now, far = math.max(P.PLACE, last + P.LINE.far), still = math.max(P.STUCK, last + P.LINE.still) }
        P.lines[id] = kept
    end

    return kept.far, kept.still
end

-- behind you, each on a free place of its own, on the walking map and not through a wall
local function place(bot, st, leader)
    local pos = leader:getPos()
    BotStop(bot:getID())
    if xi.v2.party.alliancesOn() then
        local x, y, z = P.beside(bot, leader)
        bot:setPos(x, y, z, pos.rot)
        if xi.navguard then
            xi.navguard.forget(bot)
        end
    else
        -- (2026-12-14) alliances switched off: as before them, behind you, each a little to its own side
        local heading = -pos.rot * 2 * math.pi / 256
        local dx, dz  = math.cos(heading), math.sin(heading)
        local side    = (bot:getID() % 3 - 1) * 1.5
        local x, z    = pos.x - dx * 3 - dz * side, pos.z - dz * 3 + dx * side
        if xi.navguard then
            xi.navguard.setPos(bot, x, pos.y, z, pos.rot, nil, pos)
            xi.navguard.forget(bot)
        else
            bot:setPos(x, pos.y, z, pos.rot)
        end
    end

    st.farSince, st.stuckSince = nil, nil
    st.lastFar = nil -- (it was put beside you: the gap starts over)
end

-- on another level than that spot, with no straight way to walk between
local function cutOff(bot, me, spot)
    if math.abs(me.y - spot.y) < P.LEVEL or xi.navguard == nil then
        return false
    end

    return xi.navguard.segClear(bot, me, spot) == false or
        (xi.navguard.walkClear ~= nil and xi.navguard.walkClear(bot, me, spot) == false)
end

-- it stands still and has not come to you: too far for its place in the line (out of a fight), or cut off from you, and from
-- the monster it should fight
local function stuck(bot, st, leader, far)
    local me, you = bot:getPos(), leader:getPos()
    local at = st.stillAt
    if at == nil or (me.x - at.x) ^ 2 + (me.y - at.y) ^ 2 + (me.z - at.z) ^ 2 > P.STILL ^ 2 then
        st.stillAt, st.stuckSince = { x = me.x, y = me.y, z = me.z }, nil
        return false
    end

    if far < 4 then
        return false
    end

    local _, still = P.line(leader)

    local from = st.stuckFrom
    if from and os.time() < from.till and (you.x - from.x) ^ 2 + (you.z - from.z) ^ 2 < 5 * 5 and math.abs(you.y - from.y) < P.LEVEL then
        return false -- (it was put here a moment ago)
    end

    local mob = bot:isEngaged() and bot:getTarget() or nil
    if bot:isEngaged() or leader:isEngaged() then
        return cutOff(bot, me, you) and (mob == nil or cutOff(bot, me, mob:getPos()))
    end

    return (far > still and not BotIsMoving(bot:getID())) or cutOff(bot, me, you)
end

-- -> true when it was put behind you
local function unstick(bot, st, leader, far)
    local now = os.time()
    st.stuckSince = stuck(bot, st, leader, far) and (st.stuckSince or now) or nil
    if st.stuckSince == nil or now - st.stuckSince < P.STUCK_S then
        return false
    end

    local you = leader:getPos()
    st.stuckFrom = { x = you.x, y = you.y, z = you.z, till = now + P.AGAIN_S }
    local real = xi.callTimer ~= nil and xi.callTimer.realistic() or nil
    if real ~= nil and not real.comesAlong(leader) and not leader:isEngaged() and not bot:isEngaged() and real.catchUp(leader, bot) then
        st.stuckSince, st.stillAt, st.stuckFrom = nil, nil, nil -- (P.catchUp itself knows where it tried)
        return true
    end

    place(bot, st, leader)
    st.stillAt = nil
    return true
end

-- one turn of a living bot (bots.lua think). follows: it is meant to run after leader now (not at a camp, hunting, told to stay)
function P.tick(bot, st, leader, follows)
    if
        not follows or not leader or leader:getZoneID() ~= bot:getZoneID() or leader:inMogHouse() or leader:isDead() or
        st.resting or (st.requestUntil or 0) > os.time() or
        bot:hasStatusEffect(xi.effect.MOUNTED) or -- (riding has its own pace)
        bot:getBaseSpeed() == 0 or bot:getMod(xi.mod.MOVE_SPEED_WEIGHT_PENALTY) > 0 -- (bound, Gravity, Curse)
    then
        clear(bot, st)
        return
    end

    if bot:isEngaged() then -- (its own pace in a fight)
        if bot:getMod(xi.mod.MOVE_SPEED_OVERRIDE) ~= 0 then
            bot:setMod(xi.mod.MOVE_SPEED_OVERRIDE, 0)
        end

        st.farSince = nil
        if leader:isInEvent() or xi.bots.isCasting(bot) then
            st.stuckSince = nil
        else
            unstick(bot, st, leader, bot:checkDistance(leader))
        end

        return
    end

    if bot:getMod(xi.mod.MOVE_SPEED_OVERRIDE) == 0 then
        st.ownPace = bot:getSpeed()
    end

    local yours = leader:getSpeed()
    if leader:hasStatusEffect(xi.effect.MOUNTED) then
        yours = yours * 2 -- (a rider's speed is sent at half its pace)
    end

    local far  = bot:checkDistance(leader)
    local own  = st.ownPace or bot:getBaseSpeed()
    local want = math.min(P.MAX, math.floor(math.max(own, yours) * factor(far) * gain(st, leader, far)))
    want       = want > own and want or 0
    if bot:getMod(xi.mod.MOVE_SPEED_OVERRIDE) ~= want then
        bot:setMod(xi.mod.MOVE_SPEED_OVERRIDE, want)
    end

    if leader:isInEvent() or xi.bots.isCasting(bot) then
        st.farSince, st.stuckSince = nil, nil
        return
    end

    local now = os.time()
    local real = xi.callTimer ~= nil and xi.callTimer.realistic() or nil
    st.farSince = far > P.line(leader) and not leader:isEngaged() and (st.farSince or now) or nil
    if unstick(bot, st, leader, far) then
        return
    elseif st.farSince and now - st.farSince >= P.PLACE_S and (real == nil or real.comesAlong(leader)) then
        place(bot, st, leader)
    end
end
return P
