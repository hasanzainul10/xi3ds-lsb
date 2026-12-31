-----------------------------------
-- FFXI Offline: bot players out hunting, part "util" of bots_hunt.lua.
-- What every part uses: weapon skill ids, the other bot modules it loads (senses, sleep, chain),
-- random and time, distances, the ground, the monsters of a zone, walking; market errands;
-- spells, weapon and weapon skills.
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

local DATA_PATH = P.DATA_PATH
local JOB_NAMES = P.JOB_NAMES
local PLAYER_SPACE = P.PLAYER_SPACE
local START_WEAPON = P.START_WEAPON
local WATCH_RANGE = P.WATCH_RANGE

-- weapon skill ids by weapon type: skill type 1-12 (hand-to-hand ... staff) use ids (type-1)*16 + 1..16
local function wsFitsWeapon(wsId, skillType)
    if not skillType or skillType < 1 or skillType > 12 then
        return false
    end

    local lo = (skillType - 1) * 16
    return wsId >= lo and wsId <= lo + 15
end

local NUKES = { 'thunder', 'blizzard', 'fire', 'aero', 'water', 'stone' }   -- best first
local CURES = { 'cure_iv', 'cure_iii', 'cure_ii', 'cure' }

-- (2026-12-05: "they know when to pull while looking at the monster if it will chain or aggro") what the bots
-- see of the monsters: links and aggro by the server's own rules (bots_senses.lua). Without it they hunt as before.
local sensesOk, senses = pcall(require, 'modules/custom/lua/bots_senses')
if not sensesOk or type(senses) ~= 'table' then
    print('[bots] bots_senses.lua could not be loaded (bots pull without looking for links): ' .. tostring(senses))
    senses = nil
end

-- (2026-12-05, stage 3) adds are put to sleep (bots_sleep.lua). Without it they are fought as before.
local sleepOk, sleeper = pcall(require, 'modules/custom/lua/bots_sleep')
if not sleepOk or type(sleeper) ~= 'table' then
    print('[bots] bots_sleep.lua could not be loaded (adds are not slept): ' .. tostring(sleeper))
    sleeper = nil
end

-- (2026-12-05, stage 4) skillchains, magic bursts, 2-hours (bots_chain.lua). Without it: weapon skills at 1000 TP.
local chainOk, chain = pcall(require, 'modules/custom/lua/bots_chain')
if not chainOk or type(chain) ~= 'table' then
    print('[bots] bots_chain.lua could not be loaded (no skillchains): ' .. tostring(chain))
    chain = nil
end

local PULL_LOOKS = 8       -- nearest candidates looked at for links / adds per scan (the rest wait for the next)
local RISKY_KEEP = 20        -- seconds a monster that would link or bring adds is passed over before a new look

local data
local state                  -- the brains' state table from bots.lua ([bot id] = st)
local mobCache = {}          -- [zone id] = { at = os.time(), list = mobs }
local claimed = {}           -- [mob id] = bot id that went for it (so two bots do not run at the same monster)

local function rnd(a, b)
    return math.random(a, b)
end

local function now()
    return os.time()
end

-- (2026-12-05, 16:56-17:12: a bot sat down and stood up 49 times in 2 minutes, four others the same) a damage-over-time
-- effect (a monster's Poison, Dia, Bio ...) wakes a resting character at each tick, so a bot under one sat, was woken,
-- sat again every 3 s. As a player does, it does not sit while one is on it: it waits it out standing. (BotHeal is
-- wrapped once for every caller.)
-- (2026-12-05, 17:53: a bot still sat 9 times under poison: at server start this file loads before bots.cpp registers
-- BotHeal, so there was nothing to wrap; it is wrapped again from H.tick, once BotHeal is there)
local DOT_NAMES = { 'POISON', 'BIO', 'DIA', 'BURN', 'FROST', 'CHOKE', 'RASP', 'SHOCK', 'DROWN', 'HELIX' }
local function guardHeal()
    if type(BotHeal) ~= 'function' or rawget(_G, 'BotHealRaw') then
        return
    end

    BotHealRaw = BotHeal
    BotHeal = function(id, on, ...)
        if on and xi and xi.effect then
            local ok, dot = pcall(function()
                local p = GetPlayerByID(id)
                if not p then
                    return false
                end

                for _, n in ipairs(DOT_NAMES) do
                    if xi.effect[n] and p:hasStatusEffect(xi.effect[n]) then
                        return true
                    end
                end

                return false
            end)
            if ok and dot then
                return false
            end
        end

        return BotHealRaw(id, on, ...)
    end
end

guardHeal()

local function d2(a, b)
    return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2
end

local function pick(list)
    return list[rnd(1, #list)]
end

local function gameData()
    if data == nil then
        local ok, d = pcall(require, DATA_PATH)
        data = (ok and type(d) == 'table') and d or {}
        data.spells, data.ws = data.spells or {}, data.ws or {}
        -- (2026-12-04) Raise, which crowds_data.lua does not list: learnt like the other spells (prepare)
        data.spells.raise = data.spells.raise or { 12, { WHM = 25, RDM = 35 } }
        data.spells.raise_ii = data.spells.raise_ii or { 13, { WHM = 56 } }
        data.spells.raise_iii = data.spells.raise_iii or { 140, { WHM = 70 } }
        -- (2026-12-05, stage 3) the area sleeps, for adds (bots_sleep.lua; Sleep, Sleep II, Foe Lullaby are listed)
        data.spells.sleepga = data.spells.sleepga or { 273, { BLM = 31 } }
        data.spells.sleepga_ii = data.spells.sleepga_ii or { 274, { BLM = 56 } }
        data.spells.horde_lullaby = data.spells.horde_lullaby or { 376, { BRD = 25 } }
        -- (2026-12-05: "Also add that whitemage casts poisona if the bot is poisoned")
        data.spells.poisona = data.spells.poisona or { 14, { WHM = 6 } }
    end

    return data
end

-- (2026-12-05: "the bots wait for the server to be online for at least 5 minutes before starting the sequence of
-- getting into parties because when I start the servers, not enough bots are loaded in. In the meantime, they can check
-- the shops, craft, mining, logging, fishing") WARMUP s after the server came up (this file loaded; kept across a
-- reload of the file) no party forms or tops up, no bot looks for one or sets out to level (bots.lua); a player's
-- "!bots hunt" still works at once
local WARMUP = 300
BotsServerUp = rawget(_G, 'BotsServerUp') or os.time()
function H.warmingUp()
    return os.time() - BotsServerUp < WARMUP
end

function H.setup(brainState)
    state = brainState
    for _, set in ipairs(P.onSetup) do
        set(brainState)
    end
end

-----------------------------------
-- (2026-12-03, DelicateCode) a market errand: a bag full in the middle of a hunt
-- Its hunt is not over: it goes to the auction house (bots_craft.lua sells until it has room again), then back to
-- the same camp, with the time it had left when it went (the timer waits for it).
-- (2026-12-05) only a bot hunting ALONE does this. A bot in a party stays with it, full bag or not (the others
-- would stand and wait): it sells once the party is over (bots_craft.lua C.choose: a full bag goes to market first).
-- Gathering and fishing stop on a full bag the same way (bots_craft.lua).
-- Once per hunt (no back and forth), only with something to sell, never in a fight or on a quest hunt.
-----------------------------------
local ERRAND_CHECK = 5 * 60 -- seconds between two looks at its bag while hunting (a full bag waits at most this long)
local craftMod          -- bots_craft.lua (the market)

function H.setCraft(c)
    craftMod = c
    for _, set in ipairs(P.onSetCraft) do
        set(c)
    end
end

local function wantsErrand(bot, st, h, t)
    if h.errandDone or st.quest or not craftMod or not craftMod.start or not craftMod.hasSellables then
        return false
    end

    -- its bag is looked at once every ERRAND_CHECK (in between: only this time comparison); a look that falls in a fight
    -- waits for the end of that fight, not for the next ERRAND_CHECK
    if t < (h.bagCheckAt or 0) or h.phase == 'fight' or bot:isEngaged() then
        return false
    end

    h.bagCheckAt = t + ERRAND_CHECK
    if bot:getFreeSlotsCount() > 0 then
        return false
    end
    -- a real player in its party (a bot party that asked you along): it stays, full bag or not - nobody walks out on you
    for _, m in pairs(bot:getParty() or {}) do
        if m:getObjType() == xi.objType.PC and not BotIsBot(m:getID()) then
            return false
        end
    end

    local ok, has = pcall(craftMod.hasSellables, bot)
    return ok and has == true
end

-- forward: H.resume (below) is used here when no market can be reached
local function startErrand(bot, st, h, role, leaderId)
    local t = now()
    if h.target and claimed then
        claimed[h.target] = nil
    end

    h.target, h.attacking, h.phase, h.errandDone = nil, nil, 'find', true
    st.errand = { role = role, leaderId = leaderId, remaining = math.max(0, h.untilT - t), h = h }
    st.hunt = nil
    BotStop(bot:getID())
    BotHeal(bot:getID(), false)
    print(string.format('[bots] %s has a full bag: off to the auction house, then back to its hunt (%s, %d min left)', bot:getName(),
        role == 'solo' and 'alone' or 'its party', math.floor(st.errand.remaining / 60)))
    local ok, r = pcall(craftMod.start, bot, st, 'market')
    if ok and r == 'zoning' then
        return 'zoning'
    elseif ok and r then
        return nil
    end

    return H.resume(bot, st) -- (no auction house it can reach: straight back)
end

local function jobOf(bot)
    return JOB_NAMES[bot:getMainJob()] or 'WAR'
end

local function isBot(e)
    return e and BotIsBot(e:getID())
end

local function realPlayersIn(zone)
    local out = {}
    for _, p in ipairs(zone:getPlayers()) do
        if not isBot(p) then
            out[#out + 1] = p
        end
    end

    return out
end

local function mobsOf(zone)
    local zid = zone:getID()
    local c = mobCache[zid]
    if not c or now() - c.at >= 3 then
        c = { at = now(), list = zone:getMobs() }
        mobCache[zid] = c
    end

    return c.list
end

-- (2026-12-05, the 13:10 session: a dozen parties in Valkurm Dunes announced pull after pull for 15 minutes and never
-- touched a monster) in a zone where a real player is, the server walks bots by its strict rule (bots.cpp planPath): a
-- bot more than 0.75 yalm beside the walking map, or 1.5 above or below it, gets no way at all and waits for good; so
-- does a monster that far off it (one that flies). The camp was the spot 12-22 yalms from a monster, at the monster's
-- height, and the members came to its side (+1, +1), unchecked: on the dunes that is often off the ground.
-- groundPoint: the walking map's spot right there (nil: none near, or only another floor / a cave below).
local function groundPoint(zone, p)
    if not zone or not p then
        return nil
    end

    local ok, q = pcall(function()
        return zone:findClosestNavPoint({ x = p.x, y = p.y or 0, z = p.z })
    end)
    if not ok or type(q) ~= 'table' or type(q.x) ~= 'number' then
        return nil
    end

    if (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 > 8 * 8 or math.abs((q.y or 0) - (p.y or 0)) > 10 then
        return nil
    end

    return q
end

H.groundPoint = groundPoint

-- is the spot on the walking map as the strict rule wants it (a little inside its limits)? true when unknown
local function onWalkingMap(zone, p, up)
    local q = groundPoint(zone, p)
    if not q then
        return zone == nil or type(zone.findClosestNavPoint) ~= 'function' -- (no answer from the server: as before)
    end

    return (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 <= 0.6 * 0.6 and math.abs(q.y - (p.y or 0)) <= (up or 1.3)
end

H.onWalkingMap = onWalkingMap

-- a spot put on the ground (for a teleport): the walking map's spot there, else the spot itself
local function grounded(zone, p)
    local q = groundPoint(zone, p)
    return q and { x = q.x, y = q.y, z = q.z } or p
end

-- (2026-12-06, the 13:20 session: a real player in Valkurm Dunes, four members stood 45 s twice on a 21-yalm walk to their camp,
-- then were put there; a puller "came 0 nearer" twice) with a real player in the zone the strict walk (bots.cpp
-- planPath) also refuses a GOAL more than 0.75 yalm beside the walking map or 2.0 above / below it, and our goals (camp
-- slots, the points of a way around monsters, a spot beside a monster) were sent at whatever height they had. Every walk
-- of a hunting bot goes through here: in a zone with a real player, the goal is put on the walking map first (elsewhere
-- the server's own walk does that). Real players per zone are looked up once a second.
H.playerSeen = {}
function H.playerHere(zone)
    local zid = zone:getID()
    local c = H.playerSeen[zid]
    local t = now()
    if not c or c.at ~= t then
        c = { at = t, yes = #realPlayersIn(zone) > 0 }
        H.playerSeen[zid] = c
    end

    return c.yes
end

function H.moveTo(id, x, y, z)
    local bot = GetPlayerByID(id)
    local zone = bot and bot:getZone()
    if zone then
        local okP, here = pcall(H.playerHere, zone)
        if okP and here then
            local q = groundPoint(zone, { x = x, y = y, z = z })
            if q then
                x, y, z = q.x, q.y, q.z
            end
        end
    end

    return BotMoveTo(id, x, y, z)
end

-- (2026-12-06) a walk that has not come nearer for a few seconds, in a zone with a real player: the bot is put on the
-- walking map under it once (the strict walk refuses to start more than 0.75 yalm beside it), and its next turn sends
-- the walk again. True when it was moved.
function H.nudge(bot, why)
    local zone = bot:getZone()
    if not zone or not H.playerHere(zone) then
        return false
    end

    local p = bot:getPos()
    local q = groundPoint(zone, p)
    if not q or ((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 <= 0.1 * 0.1 and math.abs(q.y - p.y) <= 0.3) then
        return false
    end

    local ok = pcall(function()
        bot:setPos(q.x, q.y, q.z, p.rot or 0)
    end)
    if ok then
        print(string.format('[bots] %s stalls on its walk (%s): put on the walking map, on its way again', bot:getName(), why))
    end

    return ok
end

-- a hunting bot standing still just off the walking map (the walls guard, nav_guard.lua, lets 1.5 yalm beside it and
-- 2.5 above or below it pass; the strict walk does not) is put on the ground under it. One look per GROUND_EVERY s
-- while it stands still (a walking bot is on the map); nothing when the server cannot tell.
local GROUND_EVERY = 5
local function onGround(bot, h, t)
    if t < (h.groundAt or 0) or (BotIsMoving and BotIsMoving(bot:getID())) then
        return
    end

    h.groundAt = t + GROUND_EVERY
    local zone = bot:getZone()
    local p = bot:getPos()
    local q = groundPoint(zone, p)
    -- (2026-12-06, 16:05: 942 in 2 hours, a quarter of them 1.3-1.5 above or below, which the strict walk takes) 1.5
    if not q or ((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 <= 0.6 * 0.6 and math.abs(q.y - p.y) <= 1.5) then
        return
    end

    local ok = pcall(function()
        bot:setPos(q.x, q.y, q.z, p.rot or 0)
    end)
    if ok then
        h.grounded = (h.grounded or 0) + 1
        print(string.format('[bots] %s stood off the walking map (%.1f yalms beside it, %.1f above / below): put back on the ground',
            bot:getName(), math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2), math.abs(q.y - p.y)))
    end
end

H.onGround = onGround

local function isEnemy(mob)
    local ok, a = pcall(function()
        return mob:getAllegiance()
    end)
    return ok and a == ((xi.allegiance and xi.allegiance.MOB) or 0)
end

-- a monster this bot (or its party) may take
local function freeMob(mob, bot, players, partyIds)
    if not isEnemy(mob) or not mob:isAlive() then
        return false
    end

    local ok, busy = pcall(function()
        -- (2026-11-26, Art-Machine) the monsters that grow into an NM when left alone (custom/late/grow_nms.lua) are
        -- left alone by bots: a fight begins the monster's count again, and Vilma never came
        return mob:isNM() or mob:isEngaged() or mob:getTarget() ~= nil or
            (xi.growNm ~= nil and xi.growNm.leave ~= nil and xi.growNm.leave[mob:getID()] == true)
    end)
    if not ok or busy then
        return false
    end

    local owner = claimed[mob:getID()]
    if owner and not (partyIds and partyIds[owner]) and owner ~= bot:getID() then
        local e = GetPlayerByID(owner)
        if e and e:isAlive() then
            return false
        end
    end

    local mp, bp = mob:getPos(), bot:getPos()
    for _, p in ipairs(players) do
        -- An opener can claim the target before it engages. A nearby spectator
        -- who has that claim is already fighting, even within WATCH_RANGE.
        if p:hasClaim(mob) and not bot:hasClaim(mob) then
            return false
        end

        local pp = p:getPos()
        if d2(pp, mp) <= PLAYER_SPACE * PLAYER_SPACE and d2(pp, bp) > WATCH_RANGE * WATCH_RANGE then
            return false
        end
    end

    return true
end

-----------------------------------
-- spells, weapon, weapon skills
-----------------------------------
-- learns its job's spells up to its level (as if it bought the scrolls) and equips its weapon
local function prepare(bot)
    local job, lvl = jobOf(bot), bot:getMainLvl()
    -- (2026-12-04) out to fight: the fishing rod comes off, and a pulling job puts on its bow / throwing items
    -- (bought if it has none: bots_gear.lua)
    local okG, gearMod = pcall(require, 'modules/custom/lua/bots_gear')
    if okG and type(gearMod) == 'table' and gearMod.offRod then
        gearMod.offRod(bot)
        pcall(gearMod.pullKit, bot)
    end

    for _, s in pairs(gameData().spells) do
        local need = s[2] and s[2][job]
        -- (spells from scrolls on: 18+ only bought as scrolls, bots_party.lua)
        local scrolls = xi.bots and xi.bots.scrollsOn and xi.bots.scrollsOn(bot)
        if need and need <= lvl and (need < 18 or not scrolls) and not bot:hasSpell(s[1]) then
            pcall(function()
                bot:addSpell(s[1], { silentLog = true })
            end)
        end
    end

    local weapon = START_WEAPON[job]
    if weapon and xi.item and xi.item[weapon] and xi.slot and bot:getEquipID(xi.slot.MAIN) == 0 then
        pcall(function()
            bot:equipItem(xi.item[weapon])
        end)
    end
end

local function bestSpell(bot, names)
    local job, lvl = jobOf(bot), bot:getMainLvl()
    for _, name in ipairs(names) do
        local s = gameData().spells[name]
        if s and s[2][job] and s[2][job] <= lvl and bot:hasSpell(s[1]) then
            return s[1]
        end
    end

    return nil
end

-- the weapon skills it can use now with its weapon (ids, lowest level first)
local function weaponSkills(bot)
    local skillType = xi.slot and bot:getWeaponSkillType(xi.slot.MAIN) or nil
    if skillType == 0 then
        skillType = 1 -- no weapon: hand-to-hand
    end

    local out = {}
    for _, w in ipairs(gameData().ws[jobOf(bot)] or {}) do
        if w[1] <= bot:getMainLvl() and wsFitsWeapon(w[2], skillType) then
            out[#out + 1] = w[2]
        end
    end

    return out
end

local function weaponSkill(bot, h)
    if bot:getTP() < 1000 or now() < (h.wsWait or 0) then
        return nil
    end

    local list = weaponSkills(bot)
    return list[#list]
end

-- for the parts after this one
P.CURES = CURES
P.NUKES = NUKES
P.PULL_LOOKS = PULL_LOOKS
P.RISKY_KEEP = RISKY_KEEP
P.bestSpell = bestSpell
P.chain = chain
P.claimed = claimed
P.d2 = d2
P.freeMob = freeMob
P.groundPoint = groundPoint
P.grounded = grounded
P.guardHeal = guardHeal
P.isBot = isBot
P.isEnemy = isEnemy
P.jobOf = jobOf
P.mobsOf = mobsOf
P.now = now
P.onGround = onGround
P.onWalkingMap = onWalkingMap
P.pick = pick
P.prepare = prepare
P.realPlayersIn = realPlayersIn
P.rnd = rnd
P.senses = senses
P.sleeper = sleeper
P.startErrand = startErrand
P.wantsErrand = wantsErrand
P.weaponSkill = weaponSkill
P.weaponSkills = weaponSkills
