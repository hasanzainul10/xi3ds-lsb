-----------------------------------
-- FFXI Offline: bot players - adds are put to sleep (2026-12-05: "the blackmage, rdm, brd, whm can sleep the
-- aggro if they have one blm"; party brain stage 3). Used by bots_hunt.lua for a bot party (or a mage alone).
--
-- A second monster on the party while it fights its target (an add: a link, an aggro, a wanderer) is slept by the
-- best sleeper in range, as players did: a Black Mage first, then a Red Mage, a Bard, a White Mage (Repose: only
-- when it knows it - a Wings of the Goddess spell, so not in the 2007 era), each also through its support job.
--   * a monster immune to dark sleep (Sleep, Sleepga) is lulled (light: Foe / Horde Lullaby), and the other way round;
--   * two adds side by side, far enough from the target: Sleepga / Horde Lullaby on both at once;
--   * resisted (still awake SLEEP_WAIT s after the cast): again, the next sleeper free; after GIVE_UP tries: fought;
--   * re-slept RESLEEP_AT s before it would wake;
--   * nobody touches a sleeping add (or one being slept) while the target lives (S.held); once the target is dead,
--     the party takes the adds one by one (bots_hunt.lua: its usual look for monsters on the party).
-- Cost: one look per second in a fight with 2+ monsters on the party (a few server calls per add and per sleeper).
-----------------------------------
local S = {}

-- spell id, name, seconds asleep, dark / light, area (Sleepga, Horde Lullaby), MP, { job = level }
local SPELLS = {
    { id = 274, name = 'Sleepga II',    dur = 90, kind = 'dark',  aoe = true, mp = 58, lvl = { BLM = 56 } },
    { id = 259, name = 'Sleep II',      dur = 90, kind = 'dark',  mp = 29, lvl = { BLM = 41, RDM = 46, DRK = 56 } },
    { id = 273, name = 'Sleepga',       dur = 60, kind = 'dark',  aoe = true, mp = 38, lvl = { BLM = 31 } },
    { id = 253, name = 'Sleep',         dur = 60, kind = 'dark',  mp = 19, lvl = { BLM = 20, RDM = 25, DRK = 30 } },
    { id = 376, name = 'Horde Lullaby', dur = 30, kind = 'light', aoe = true, mp = 0, lvl = { BRD = 25 } },
    { id = 463, name = 'Foe Lullaby',   dur = 30, kind = 'light', mp = 0, lvl = { BRD = 16 } },
    { id = 98,  name = 'Repose',        dur = 90, kind = 'light', mp = 26, lvl = { WHM = 48 } },
}
S.SPELLS = SPELLS

local JOB_RANK  = { BLM = 1, RDM = 2, BRD = 3, WHM = 4, DRK = 5 } -- who sleeps first
local SUB_EXTRA = 4            -- a support job's sleep comes after every main job's
local JOB_NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local EFFECT    = { SLEEP_I = 2, SLEEP_II = 19, LULLABY = 193, SILENCE = 6 }
local IMMUNE    = { dark = 0x1000, light = 0x800 } -- xi.immunity.DARK_SLEEP / LIGHT_SLEEP

local SLEEP_RANGE = 20    -- yalms from the caster to the add
local AOE_RADIUS  = 10    -- yalms around the add that an area sleep reaches
local AOE_CLEAR   = 13    -- ... so the party's target must be farther than this (it would sleep too)
local SLEEP_WAIT  = 6     -- seconds after a cast before the add counts as resisted (cast time + the spell landing)
local RESLEEP_AT  = 6     -- seconds of sleep left: put back to sleep
local GIVE_UP     = 6     -- casts that did not hold: it is fought instead
local BUSY        = 4     -- seconds a sleeper is left alone after a cast (its cast must not be cut)

local busy = {}           -- [bot id] = time it is free again

local function d2(a, b)
    return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2
end

local function effectId(name)
    return (xi and xi.effect and xi.effect[name]) or EFFECT[name]
end

local function has(e, name)
    local ok, yes = pcall(function()
        return e:hasStatusEffect(effectId(name))
    end)
    return ok and yes == true
end

-- seconds of sleep this monster has left (0: awake)
function S.sleepLeft(mob)
    local best = 0
    for _, name in ipairs({ 'SLEEP_I', 'SLEEP_II', 'LULLABY' }) do
        local ok, left = pcall(function()
            local eff = mob:getStatusEffect(effectId(name))
            if not eff then
                return 0
            end

            local ms = eff:getTimeRemaining()
            return (ms and ms > 0) and ms / 1000 or 30 -- (no time known: as good as a fresh one)
        end)
        if ok and type(left) == 'number' and left > best then
            best = left
        end
    end

    return best
end

local function immune(mob, kind)
    local ok, yes = pcall(function()
        return mob:hasImmunity((xi and xi.immunity and xi.immunity[kind == 'dark' and 'DARK_SLEEP' or 'LIGHT_SLEEP']) or IMMUNE[kind])
    end)
    return ok and yes == true
end

-- the sleep spells this bot can cast now, best first: { spell, rank }
function S.options(bot)
    local out = {}
    local ok = pcall(function()
        local main, mlvl = JOB_NAMES[bot:getMainJob()], bot:getMainLvl()
        local sub, slvl = JOB_NAMES[bot:getSubJob() or 0], bot:getSubLvl() or 0
        local mp = bot:getMP()
        for _, sp in ipairs(SPELLS) do
            local rank
            if main and sp.lvl[main] and sp.lvl[main] <= mlvl then
                rank = JOB_RANK[main]
            elseif sub and sp.lvl[sub] and sp.lvl[sub] <= slvl then
                rank = JOB_RANK[sub] + SUB_EXTRA
            end

            if rank and mp >= sp.mp and bot:hasSpell(sp.id) then
                out[#out + 1] = { spell = sp, rank = rank }
            end
        end
    end)
    return ok and out or {}
end

local function canAct(bot, t)
    if t < (busy[bot:getID()] or 0) or has(bot, 'SILENCE') then
        return false
    end

    local casting = xi and xi.bots and xi.bots.isCasting and xi.bots.isCasting(bot)
    return not casting
end

-- the best sleeper and spell for this add. `others`: the other adds (awake) an area sleep may take along.
-- Returns bot, spell, list of adds it reaches - or nil.
function S.pick(members, add, main, others, t)
    local ap = add:getPos()
    local mainFar = not main or d2(main:getPos(), ap) > AOE_CLEAR * AOE_CLEAR
    local near = {}
    for _, o in ipairs(others or {}) do
        if o:getID() ~= add:getID() and d2(o:getPos(), ap) <= AOE_RADIUS * AOE_RADIUS then
            near[#near + 1] = o
        end
    end

    local best
    for _, m in ipairs(members) do
        local ok, fit = pcall(function()
            return m:isAlive() and m:getZoneID() == add:getZoneID() and d2(m:getPos(), ap) <= SLEEP_RANGE * SLEEP_RANGE
        end)
        if ok and fit and canAct(m, t) then
            for _, o in ipairs(S.options(m)) do
                local sp = o.spell
                if not immune(add, sp.kind) and (not sp.aoe or (mainFar and #near > 0)) then
                    -- best: the lower rank; then an area sleep when it takes others along; then the longer sleep
                    local score = o.rank * 1000 - (sp.aoe and 500 or 0) - sp.dur
                    if not best or score < best.score then
                        best = { m = m, spell = sp, score = score }
                    end
                end
            end
        end
    end

    if not best then
        return nil
    end

    local reach = { add }
    if best.spell.aoe then
        for _, o in ipairs(near) do
            if not immune(o, best.spell.kind) then
                reach[#reach + 1] = o
            end
        end
    end

    return best.m, best.spell, reach
end

-- this add is not to be touched now: asleep, or a sleep is on its way (h.cc: the leader's book of adds)
function S.held(h, mob, t)
    local c = h and h.cc and mob and h.cc[mob:getID()]
    if not c or c.fight then
        return false
    end

    return S.sleepLeft(mob) > 0 or (c.castAt ~= nil and t < c.castAt + SLEEP_WAIT)
end

-- one look (the party's leader, in a fight): `foes` the monsters on the party, `main` the party's target.
-- `say(text)` gets a line for the server log. Returns the number of sleeps cast.
function S.turn(h, members, foes, main, t, say)
    h.cc = h.cc or {}
    local live = {}
    for _, m in ipairs(foes) do
        live[m:getID()] = true
    end

    for id in pairs(h.cc) do
        if not live[id] or (main and id == main:getID()) then
            h.cc[id] = nil -- (dead, gone, or the party's target now)
        end
    end

    if not main or #foes < 2 then
        return 0
    end

    local awake = {}
    for _, m in ipairs(foes) do
        if m:getID() ~= main:getID() then
            local c = h.cc[m:getID()]
            if not c then
                c = { tries = 0 }
                h.cc[m:getID()] = c
            end

            local left = S.sleepLeft(m)
            local pending = c.castAt ~= nil and t < c.castAt + SLEEP_WAIT
            if not c.fight and left <= RESLEEP_AT and not pending then
                if c.tries >= GIVE_UP or (immune(m, 'dark') and immune(m, 'light')) then
                    c.fight = true -- (it does not sleep: the party fights it after its target)
                else
                    awake[#awake + 1] = m
                end
            end
        end
    end

    local casts = 0
    local done = {}
    for _, add in ipairs(awake) do
        if not done[add:getID()] then
            local who, spell, reach = S.pick(members, add, main, awake, t)
            if who then
                local again = S.sleepLeft(add) > 0
                busy[who:getID()] = t + BUSY
                BotCast(who:getID(), spell.id, add)
                casts = casts + 1
                local names = {}
                for _, r in ipairs(reach) do
                    local c = h.cc[r:getID()]
                    c.castAt, c.by, c.tries = t, who:getID(), c.tries + 1
                    done[r:getID()] = true
                    names[#names + 1] = r:getName()
                end

                if say then
                    say(string.format('%s casts %s on %s (%s)', who:getName(), spell.name, table.concat(names, ', '),
                        again and 'waking soon' or 'an add'))
                end
            end
        end
    end

    return casts
end

function S.reset()
    busy = {}
end

return S
