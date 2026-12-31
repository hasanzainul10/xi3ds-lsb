-----------------------------------
-- FFXI Offline: bot players out hunting, part "pull" of bots_hunt.lua.
-- Pulling: who pulls, rounds, ranged pulls, safe walks and routes; the monsters on the party
-- and adds; a bot falls in a party.
--
-- bots_hunt.lua loads its parts in this order with its H table (what other files call) and P (what the
-- parts share): data, util, camps, fight, pull, think, parties. A part takes the names it uses from the
-- parts before it through P (the copies below) and hands its own on at its end. (2026-12-18: the one file
-- had reached Lua's limit of 200 locals; the code itself is as it was.)
-----------------------------------
local H, P = ...
if P == nil then
    return -- run on its own (the server's FileWatcher re-runs a file that changed): bots_hunt.lua loads it
end

local GR_AMMO_LOW = P.GR_AMMO_LOW
local HEALERS = P.HEALERS
local HEAL_JOBS = P.HEAL_JOBS
local NO_WAY_MOVE = P.NO_WAY_MOVE
local PROVOKE_RANGE = P.PROVOKE_RANGE
local PROVOKE_RECAST = P.PROVOKE_RECAST
local SHOOT_RANGE = P.SHOOT_RANGE
local SHOOT_TRIES = P.SHOOT_TRIES
local TANK_JOBS = P.TANK_JOBS
local canProvoke = P.canProvoke
local canShoot = P.canShoot
local chain = P.chain
local claimed = P.claimed
local d2 = P.d2
local findCamp = P.findCamp
local grounded = P.grounded
local isEnemy = P.isEnemy
local jobOf = P.jobOf
local mobsOf = P.mobsOf
local now = P.now
local partyBots = P.partyBots
local pick = P.pick
local pullScore = P.pullScore
local pullSpell = P.pullSpell
local rnd = P.rnd
local senses = P.senses
local sleeper = P.sleeper
local stopHunt = P.stopHunt

local state -- the brains' state table from bots.lua (H.setup, bots_hunt_util.lua, hands it to every part)
P.onSetup[#P.onSetup + 1] = function(v)
    state = v
end

local walkSafe -- (defined below with the pull walks; bots_hunt_fight.lua gets it through P.setWalkSafe)

-----------------------------------
-- (2026-12-04) the pull passes on, as in a player party. Between two fights the leader looks at who pulls best now
-- and hands the party lead (camp, timer, level) to that member; it stays on as a member:
--   * it has nothing left to pull with at range (out of arrows, no MP for its spell): to the best one that can, and
--     when nobody can shoot any more, to a mage that pulls with a spell
--   * it pulls with a spell and a member can shoot: to that member
--   * its rounds run low (under AMMO_LOW): to a member with more
--   * two or more with a boomerang or a chakram (no rounds to run out): they take turns, every few pulls
-- Never in a Level Sync party (the sync is its leader's own) and never with a real player in the party.
-----------------------------------
local PASS_CHECK = 20       -- seconds between two looks
local TURN_PULLS = { 3, 6 } -- pulls before a boomerang thrower lets the next one pull
local gearModule

local function rounds(bot)
    if not canShoot(bot) then
        return 0
    end

    if gearModule == nil then
        local ok, g = pcall(require, 'modules/custom/lua/bots_gear')
        gearModule = (ok and type(g) == 'table' and g.pullRounds) and g or false
    end

    if not gearModule then
        return math.huge -- (no gear module: anything it can shoot with counts as enough)
    end

    local ok, n = pcall(gearModule.pullRounds, bot)
    return (ok and n) or 0
end

H.rounds = rounds

local function handOff(bot, st, h, heir, why)
    local id, t = bot:getID(), now()
    local hst = state[heir:getID()]
    if not hst or not BotMakeLeader or not BotMakeLeader(id, heir:getName()) then
        return false
    end

    local nl = bot:getPartyLeader()
    if not nl or nl:getID() ~= heir:getID() then
        return false
    end

    if h.target then
        claimed[h.target] = nil
    end

    hst.hunt = { zone = h.zone, camp = h.camp, phase = 'find', untilT = h.untilT, scanAt = t + 5, lastHP = 0, leaderOf = true,
                 huntLvl = h.huntLvl, size = h.size, passAt = t + PASS_CHECK * 3, turnPulls = rnd(TURN_PULLS[1], TURN_PULLS[2]),
                 errandDone = hst.hunt and hst.hunt.errandDone or nil,
                 -- (a lent lead stays lent when it passes on: the fallen leader still gets it back)
                 tempFor = h.tempFor ~= heir:getID() and h.tempFor or nil }
    st.hunt = { zone = h.zone, camp = h.camp, phase = 'find', untilT = h.untilT, errandDone = h.errandDone }
    print(string.format('[bots] %s hands the pull to %s (%s)', bot:getName(), heir:getName(), why))
    return true
end

-- between two fights: true when it handed the lead on (it is a member from now on)
local function maybePass(bot, st, h, party, t)
    if #party < 2 or h.sync or bot:isEngaged() or t < (h.passAt or 0) then
        return false
    end

    h.passAt = t + PASS_CHECK
    for _, m in pairs(bot:getParty() or {}) do
        if m:getObjType() == xi.objType.PC and not BotIsBot(m:getID()) then
            return false
        end
    end

    local mine = rounds(bot)
    local mySpell = pullSpell(bot) ~= nil
    local shooters, spellers = {}, {}
    for _, m in ipairs(party) do
        if m:getID() ~= bot:getID() and state[m:getID()] and m:isAlive() and m:getZoneID() == bot:getZoneID() then
            local r = rounds(m)
            if r > 0 then
                shooters[#shooters + 1] = { m = m, r = r }
            elseif pullSpell(m) then
                spellers[#spellers + 1] = m
            end
        end
    end

    table.sort(shooters, function(a, b)
        if a.r ~= b.r then
            return a.r > b.r
        end

        return pullScore(a.m) < pullScore(b.m)
    end)

    local best = shooters[1]
    if mine == 0 and not mySpell then
        if best then
            return handOff(bot, st, h, best.m, 'nothing left to pull with')
        elseif spellers[1] then
            return handOff(bot, st, h, spellers[1], 'nobody can shoot any more: a spell pull')
        end
    elseif mine == 0 and best and best.r >= GR_AMMO_LOW then
        return handOff(bot, st, h, best.m, 'it can shoot')
    elseif mine > 0 and mine < GR_AMMO_LOW and best and best.r > mine then
        return handOff(bot, st, h, best.m, string.format('low on ammunition: %d left', mine))
    elseif mine == math.huge and (h.pulls or 0) >= (h.turnPulls or TURN_PULLS[2]) then
        local turn = {}
        for _, s in ipairs(shooters) do
            if s.r == math.huge then
                turn[#turn + 1] = s.m
            end
        end

        if #turn > 0 then
            return handOff(bot, st, h, pick(turn), 'taking turns')
        end

        h.pulls = 0
    end

    return false
end

H.maybePass = maybePass

-- a ranged pull: walks up to SHOOT_RANGE, then shoots (or Provokes, or casts its pull spell) until the monster comes.
-- Returns false when it gives up (nothing lands: no line of sight, out of ammo or MP ...) and pulls by hand instead.
local function rangedPullTurn(bot, h, target, t)
    local id = bot:getID()
    local shoot = canShoot(bot)
    local provoke = not shoot and canProvoke(bot, h)
    local range = (provoke and PROVOKE_RANGE) or SHOOT_RANGE
    if d2(target:getPos(), bot:getPos()) > range * range then
        if not BotIsMoving(id) then
            BotFollow(id, target, range - 3)
        end

        return true
    end

    if t < (h.shotAt or 0) then
        return true
    end

    local spell = not shoot and not provoke and pullSpell(bot) or nil
    if (h.shots or 0) >= SHOOT_TRIES or not (shoot or provoke or spell) then
        h.pullRanged = nil
        return false
    end

    BotStop(id)
    h.shots, h.shotAt = (h.shots or 0) + 1, t + (spell and 6 or 4)
    if spell then
        BotCast(id, spell, target)
    elseif provoke then
        h.provokeAt = t + PROVOKE_RECAST
        BotAbility(id, (xi.jobAbility and xi.jobAbility.PROVOKE) or 35, target)
    else
        BotShoot(id, target)
    end

    return true
end

-- (2026-12-05, stage 2) walks the next point of a way around aggressive monsters (bots_senses.lua route): true while
-- there is a point left to walk to. A point it cannot reach (it stops short, again and again) is left out.
local ROUTE_REACHED = 3
local ROUTE_TRIES   = 6

local function walkRoute(bot, list)
    if not list then
        return false
    end

    local id = bot:getID()
    while list[1] and d2(bot:getPos(), list[1]) <= ROUTE_REACHED * ROUTE_REACHED do
        table.remove(list, 1)
        list.tries = 0
    end

    local p = list[1]
    if not p then
        return false
    end

    if not BotIsMoving(id) then
        list.tries = (list.tries or 0) + 1
        if list.tries > ROUTE_TRIES then
            table.remove(list, 1)
            list.tries = 0
            return walkRoute(bot, list)
        end

        H.moveTo(id, p.x, p.y, p.z)
    end

    return true
end

-- (2026-12-05, after the first evening with the combat log: 17 of 51 bots that fell were attacked while walking or
-- resting, mostly by goblins 5+ levels up) a walk to its camp goes around the aggressive monsters too, as the pulls
-- do. The way is planned once (again after WALK_REPLAN s, monsters roam); no way around: straight, as before.
local WALK_REPLAN = 10

-- (2026-12-16, the 13:15 session: 33 bots fell 200+ yalms from their camp, twice as many as the session before: a
-- Malboro Lv27 in Pashhow killed 11 of two Lv13-19 parties walking 800 yalms to their camp, and White Mages walking back
-- alone from their Home Point fell to goblins and a Bogy on the way. The way around was planned once at the start of a
-- walk, from where the monsters stood then, or not at all on a long one) on every walk it looks ahead as
-- a player does: every LOOK_EVERY s, the next LOOK_AHEAD yalms of its way; an aggressive monster that would attack it
-- there (bots_senses.lua watchers: its notice range, "too weak" left out) and it walks around it (a short way past it,
-- S.route); no way around, it stops and waits up to LOOK_WAIT s for the monster to move on, then goes on.
H.LOOK_EVERY = 2
H.LOOK_AHEAD = 40
H.LOOK_PAST  = 15
H.LOOK_WAIT  = 30
H.LOOK_STEP  = 5

-- the first aggressive monster that would notice it on the next LOOK_AHEAD yalms from `pos` towards `toward`: mob, the
-- distance along the way to it
function H.lookAheadFoe(bot, pos, toward, mobs)
    local dx, dz = toward.x - pos.x, toward.z - pos.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 1 then
        return nil
    end

    local reach = math.min(len, H.LOOK_AHEAD)
    -- (only the monsters near enough to matter: one distance check each, the senses only for those)
    local near, far2 = {}, (reach + 60) ^ 2
    for _, m in ipairs(mobs) do
        local okP, mp = pcall(function()
            return m:getPos()
        end)
        if okP and mp and d2(mp, pos) <= far2 then
            near[#near + 1] = m
        end
    end

    if #near == 0 then
        return nil
    end

    mobs = near
    for k = 0, math.ceil(reach / H.LOOK_STEP) do
        local f = math.min(k * H.LOOK_STEP, reach) / len
        local p = { x = pos.x + dx * f, y = pos.y, z = pos.z + dz * f }
        local ok, list = pcall(senses.watchers, p, mobs, bot)
        if ok and list and list[1] then
            return list[1], f * len
        end
    end

    return nil
end

-- true: it waits this turn (a monster in the way, no way around yet)
function H.lookAhead(bot, h, dest)
    if not senses or type(senses.watchers) ~= 'function' then
        return false
    end

    local t = now()
    if h.lookWaitUntil and t >= h.lookWaitUntil then
        h.lookWaitUntil, h.lookSkipUntil = nil, t + H.LOOK_WAIT -- (waited long enough: it goes on, and looks again later)
        return false
    end

    if t < (h.lookAt or 0) or t < (h.lookSkipUntil or 0) then
        return h.lookWaitUntil ~= nil
    end

    h.lookAt = t + H.LOOK_EVERY
    local zone = bot:getZone()
    if not zone then
        return false
    end

    local mobs = mobsOf(zone)
    local pos = bot:getPos()
    local w = h.safeWalk
    local toward = (w and w.route and w.route[1]) or dest
    local foe, along = H.lookAheadFoe(bot, pos, toward, mobs)
    if not foe then
        if h.lookWaitUntil then
            h.lookWaitUntil = nil -- (it moved on: the way is clear)
        end

        return false
    end

    -- a short way around it: to a point LOOK_PAST yalms beyond it on the way (or the destination, if nearer)
    local dx, dz = dest.x - pos.x, dest.z - pos.z
    local len = math.sqrt(dx * dx + dz * dz)
    local r = 15
    pcall(function()
        r = senses.noticeRange(senses.info(foe))
    end)
    local past = math.min(len, along + r + H.LOOK_PAST)
    local goal = len > 0 and { x = pos.x + dx * past / len, y = dest.y, z = pos.z + dz * past / len } or dest
    local nav = function(p)
        local okN, yes = pcall(function()
            return zone:isNavigablePoint(p)
        end)
        return okN and yes == true
    end
    local ok, way = pcall(senses.route, pos, goal, mobs, bot, nil, nav)
    local name = foe:getName()
    if ok and way and #way > 0 then
        h.directTo = nil
        h.safeWalk = { dest = { x = dest.x, y = dest.y, z = dest.z }, route = way }
        h.lookWaitUntil = nil
        if h.lookSaid ~= foe:getID() then
            h.lookSaid = foe:getID()
            print(string.format('[bots] %s walks around %s Lv%d on its way', bot:getName(), name, foe:getMainLvl()))
        end

        BotStop(bot:getID())
        return false
    end

    if not h.lookWaitUntil then
        h.lookWaitUntil = t + H.LOOK_WAIT
        print(string.format('[bots] %s stops: %s Lv%d is in its way and there is no way around; it waits for it to move on',
            bot:getName(), name, foe:getMainLvl()))
    end

    BotStop(bot:getID())
    return true
end

walkSafe = function(bot, h, dest)
    local id = bot:getID()
    if H.lookAhead(bot, h, dest) then
        return
    end
    -- (2026-12-05, 17:09: a party "running around trying to find a camp": the way around the aggressive
    -- monsters was planned again every WALK_REPLAN s, each time another way through Valkurm's roaming goblins, so it
    -- zigzagged and never got nearer) one plan per destination, walked to its end, then straight on; a camp the
    -- server's path finder already said it can walk to (h.directTo) is walked to on that way, no detours
    if h.directTo and d2(h.directTo, dest) < 1 then
        if not BotIsMoving(id) then
            H.moveTo(id, dest.x, dest.y, dest.z)
        end

        return
    end

    local w = h.safeWalk
    if w and d2(w.dest, dest) < 1 then
        if not walkRoute(bot, w.route) and not BotIsMoving(id) then
            H.moveTo(id, dest.x, dest.y, dest.z) -- (the way around walked, or given up: straight on)
        end

        return
    end

    if senses and now() >= (h.safeWalkAt or 0) then
        h.safeWalkAt = now() + WALK_REPLAN
        local zone = bot:getZone()
        local ok, way = pcall(senses.route, bot:getPos(), dest, zone and mobsOf(zone) or {}, bot, nil, function(p)
            local okN, yes = pcall(function()
                return zone:isNavigablePoint(p)
            end)
            return okN and yes == true
        end)
        if ok and way and #way > 1 then
            local route = {}
            for k = 1, #way - 1 do
                route[k] = way[k]
            end

            h.safeWalk = { dest = { x = dest.x, y = dest.y, z = dest.z }, route = route }
            if walkRoute(bot, route) then
                return
            end
        end
    end

    h.safeWalk = nil
    if not BotIsMoving(id) then
        H.moveTo(id, dest.x, dest.y, dest.z)
    end
end

P.setWalkSafe(walkSafe)

-----------------------------------
-- (2026-12-05, stage 3) the monsters on the party (one pass over the area's monsters, cached 3 s), and the adds
-----------------------------------
local function foesOnParty(bot, party)
    local ids, out = {}, {}
    for _, m in ipairs(party) do
        ids[m:getID()] = true
    end

    for _, m in ipairs(mobsOf(bot:getZone())) do
        local ok, tg = pcall(function()
            return m:isAlive() and m:isEngaged() and m:getTarget()
        end)
        if ok and tg and ids[tg:getID()] and isEnemy(m) then
            out[#out + 1] = m
        end
    end

    return out
end

-- once a second in a fight: an add on the party is put to sleep while the party fights `target`
local function sleepTurn(bot, h, party, target, t)
    if (not sleeper and not chain) or t < (h.sleepAt or 0) then
        return
    end

    h.sleepAt = t + 1
    local foes = foesOnParty(bot, party)
    -- (2026-12-05, stage 4) does the fight go badly? (the members read it: weapon skills at once, 2-hours)
    if chain then
        local here, held = {}, 0
        for _, m in ipairs(party) do
            if m:getZoneID() == bot:getZoneID() then
                here[#here + 1] = m
            end
        end

        for _, m in ipairs(foes) do
            if m:getID() ~= target:getID() and sleeper and sleeper.held(h, m, t) then
                held = held + 1
            end
        end

        local ok, bad = pcall(chain.badFight, here, foes, held, target, #party)
        local was = h.bad
        h.bad = ok and bad == true or nil
        if h.bad and not was then
            print(string.format('[bots] %s%s: the fight goes badly (weapon skills at once, 2-hours)', bot:getName(), #party > 1 and '\'s party' or ''))
        end
    end

    if not sleeper or (#foes < 2 and not h.cc) then
        return
    end

    local ok, err = pcall(sleeper.turn, h, party, foes, target, t, function(line)
        print('[bots] ' .. line)
    end)
    if not ok then
        print('[bots] sleeping adds failed: ' .. tostring(err))
    end
end

-- a monster the party leaves alone for now: asleep (or being slept) while the party's target lives
local function heldAdd(lh, mob, t)
    if not sleeper or not lh or not mob or lh.target == mob:getID() then
        return false
    end

    local main = lh.target and GetMobByID(lh.target)
    return main ~= nil and main:isAlive() and sleeper.held(lh, mob, t)
end

H.heldAdd = heldAdd

-----------------------------------
-- (2026-12-04) a bot falls in a party
-----------------------------------
-- who leads while the leader is down: the best puller standing (bots-smart-pullranged), else anyone but a healer
local function standIn(list)
    if H.bestPuller then
        return H.bestPuller(list[1], list)
    end

    for _, m in ipairs(list) do
        if not HEALERS[jobOf(m)] then
            return m
        end
    end

    return list[1]
end

-- a member is down or away (on its run back from its Home Point): the party pulls on only while those standing here
-- still have a puller (the leader itself), a healer and a tank - each one the party set out with. Else it holds the
-- camp (it rests, and fights what comes at it) until the missing ones are back.
local function canCarryOn(bot, party)
    local had, have, short = {}, {}, false
    for _, m in ipairs(party) do
        local j = jobOf(m)
        local role = TANK_JOBS[j] and 'tank' or (HEAL_JOBS[j] and 'healer') or nil
        local ms = state[m:getID()]
        local here = m:isAlive() and m:getZoneID() == bot:getZoneID() and not (ms and ms.hunt and ms.hunt.backAt)
        if role then
            had[role] = true
            have[role] = have[role] or here
        end

        short = short or not here
    end

    return not short or ((not had.tank or have.tank) and (not had.healer or have.healer))
end
H.canCarryOn = canCarryOn

-- returns 'zoning' when the bot changes area, 'home' when it stopped hunting and should go home
-- (2026-12-06: "a safeguard for 'a way does NOT exist' ... if it happens x amount of time, choose any camping
-- spot, or change zone completely") NO_WAY_MOVE pulls in a row it could not get to (Ordelles Caves: monsters on another
-- level of the cave, a few yalms away). Each time, one step further: 1) a new camp near where it stands, 2) a camp
-- anywhere in the zone, 3) another zone of its band (a bot alone ends this hunt). A pull that lands starts it over.
-- Returns 'zoning' when the party left the zone, else nil.
function H.noWayEscape(bot, st, h, why)
    local party = partyBots(bot)
    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
    local probe = senses and senses.probe(party)
    local who = bot:getName() .. (#party > 1 and "'s party" or '')
    h.noWayMoves = (h.noWayMoves or 0) + 1
    local camp
    if h.noWayMoves == 1 then
        camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, bot:getPos(), H.partyLevels(party, h))
    elseif h.noWayMoves == 2 then
        camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, nil, H.partyLevels(party, h))
    end

    if camp then
        h.camp = camp
        print(string.format('[bots] %s: %d pulls in a row it could not get to: a new camp%s', who, NO_WAY_MOVE,
            h.noWayMoves == 2 and ' elsewhere in the zone' or ''))
        return nil
    end

    if #party <= 1 then
        print(string.format('[bots] %s: pulls it could not get to, camp after camp: it ends this hunt', who))
        stopHunt(bot, st, true)
        return nil
    end

    local zoneId, newCamp = H.partyCamp(lvl, #party, probe, bot:getZoneID(), H.partyLevels(party, h))
    if not zoneId then
        -- (no other zone of its band has a camp for it: a camp anywhere here, and the count starts over)
        camp = findCamp(bot:getZoneID(), lvl, #party >= 3 and #party, probe, nil, nil, H.partyLevels(party, h))
        if camp then
            h.camp = camp
        end

        h.noWayMoves = 0
        print(string.format('[bots] %s: pulls it could not get to, camp after camp, and no other zone for it: a camp elsewhere in the zone', who))
        return nil
    end

    local okZ, zName = pcall(function()
        return GetZone(zoneId):getName()
    end)
    print(string.format('[bots] %s: %s: it leaves for %s', who, why or 'pulls it could not get to, camp after camp', okZ and zName or ('zone ' .. zoneId)))
    h.zone, h.camp, h.noWayMoves, h.skip, h.risky, h.riskyWhy = zoneId, newCamp, 0, {}, nil, nil
    for _, m in ipairs(party) do
        local mst = m:getID() ~= bot:getID() and state[m:getID()]
        if mst and mst.hunt then
            mst.hunt.zone, mst.hunt.camp = zoneId, newCamp -- (the members follow their leader into the zone)
        end
    end

    BotStop(bot:getID())
    local g = grounded(GetZone(zoneId), newCamp)
    bot:setPos(g.x, g.y, g.z, 0, zoneId)
    return 'zoning'
end

-- for the parts after this one
P.canCarryOn = canCarryOn
P.handOff = handOff
P.heldAdd = heldAdd
P.maybePass = maybePass
P.rangedPullTurn = rangedPullTurn
P.sleepTurn = sleepTurn
P.standIn = standIn
P.walkRoute = walkRoute
P.walkSafe = walkSafe
