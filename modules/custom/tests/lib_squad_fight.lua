-----------------------------------
-- Squad fights in xi_test: helpers to let a Squadmates V2 mate (a character body, not a trust) fight a monster.
--
-- The tests run in xi_test: the real map server code with a mock player, no game client. The mate comes the way it does in
-- play: a squad row, "New" chosen, the squad's Call, its log in, its build from the row, the party, then its own brain
-- (bots.lua think) and the gambit engine. Nothing here tells the mate what to do: only the player and the monster are steered.
--
-- Not for a server people play on: xi_test creates characters, and this file moves the clock (os.time).
-- How to run it: xi_test --file <a test file> (with a database of its own).
-----------------------------------
local F = {}

F.TICK = 0.4 -- seconds one world:tick() moves the server on (kLogicUpdateInterval)

-----------------------------------
-- the clock: xi_test moves the server's own clock, the squad's and the bots' Lua asks os.time. Both go on together here.
-----------------------------------
local realTime = F.realTime or os.time
F.realTime = realTime
F.ahead = 0

-- startClock(true): real time, for what the engine measures with the program's clock (gambits_container.cpp nowSeconds: the wait
-- before a weapon skill, Sneak / Trick Attack). Slow; with the fast clock those waits never end and such requests are too old at once.
F.startClock = function(real)
    F.real = real == true
    F.ahead = 0
    F.now = 0
    os.time = function(t)
        if t ~= nil then
            return realTime(t)
        end

        return realTime() + math.floor(F.ahead)
    end
end

F.stopClock = function()
    os.time = realTime
end

-- A walking bot is moved by a timer of the program (bots.cpp stepWalkingBots, ten times a second), and that one runs on the
-- real clock. So while a mate of the test walks, each tick waits one such step in real time. A mate that only just
-- got its order has no path yet (BotIsMoving is false) and needs a step to plan one: so F.hurry (called, not in the fight yet)
-- waits on every tick, and otherwise every fifth does.
F.WALK_STEP = 0.11
F.bodies = {}
F.hurry = false
F.ticks = 0
F.letWalk = function()
    F.ticks = F.ticks + 1
    for id in pairs(F.bodies) do
        if BotIsOnline(id) and (F.hurry or F.ticks % 5 == 0 or BotIsMoving(id)) then
            local till = os.clock() + F.WALK_STEP
            while os.clock() < till do
            end

            return
        end
    end
end

-- the world goes on for this many seconds; each(seconds gone) after every tick, and it stops early when each returns true
F.advance = function(seconds, each)
    local gone = 0
    while gone < seconds do
        if F.real then
            local till = os.clock() + F.TICK
            while os.clock() < till do
            end
        else
            F.letWalk()
            F.ahead = F.ahead + F.TICK
        end

        xi.test.world:tick()
        gone = gone + F.TICK
        F.now = F.now + F.TICK
        if each and each(gone) == true then
            return true, gone
        end
    end

    return false, gone
end

-----------------------------------
-- Rule Sets: the ones a test needs, instead of the world's file
-----------------------------------
F.useRuleSets = function(sets)
    local R = require('modules/custom/lua/squad_rulesets')
    local list = {}
    for i, set in ipairs(sets) do
        list[i] =
        {
            format = R.SET_FORMAT, version = R.VERSION, num = set.num or i, id = set.id or ('test.set' .. i),
            name = set.name or ('Test ' .. i), job = set.job, rules = set.rules,
        }

        local problems = R.setProblems(list[i])
        assert(#problems == 0, 'the Rule Set "' .. list[i].name .. '" is not valid: ' .. table.concat(problems, '; '))
    end

    package.preload[R.DATA_MODULE] = function()
        return { format = R.STORE_FORMAT, version = R.VERSION, sets = list }
    end

    return list
end

-----------------------------------
-- the player, and its mate
-----------------------------------
F.player = function(opts)
    opts = opts or {}
    local player = xi.test.world:spawnPlayer({
        zone = opts.zone or xi.zone.WEST_RONFAURE, job = opts.job or xi.job.WAR, level = opts.level or tonumber(os.getenv('FOUR_JOBS_LEVEL')) or 75, race = xi.race.HUME_M })
    player:setUnkillable(true)
    player:setCharVar('SQUAD_BODYMODE', 2) -- "New": its squad mates come as characters
    return player
end

local made, lastSlot = 0, 0
local LETTERS = 'abcdefghijklmnopqrstuvwxyz'
local function newName()
    made = made + 1
    local n = made + math.random(0, 600000) * 20
    local out = 'T'
    for _ = 1, 6 do
        local i = n % 26 + 1
        out = out .. LETTERS:sub(i, i)
        n = math.floor(n / 26)
    end

    return out
end

-- a V2 mate of this job and level in the player's party, with this gear on and this Rule Set chosen
-- opts: job, level, sub, subLevel, gear = { { item id, slot }, ... }, set = one of F.useRuleSets
F.mate = function(player, opts)
    local R = require('modules/custom/lua/squad_rulesets')
    lastSlot = lastSlot % 18 + 1 -- (a slot of its own: the same slot would bring the last test's mate back)
    local slot = opts.slot or lastSlot
    local id = SaveSquadMate(player:getID(), slot, { name = newName(), race = opts.race or xi.race.HUME_M, face = 0, nation = 0,
        mjob = opts.job, sjob = opts.sub or 0, template = 0 })
    assert((tonumber(id) or 0) > 0, 'no squad row for the mate')
    SetSquadJob(id, opts.job, opts.level or 75, 0)
    if (opts.sub or 0) ~= 0 then
        SetSquadJob(id, opts.sub, opts.subLevel or math.floor((opts.level or 75) / 2), 0)
    end

    if opts.set then
        R.select(player, id, opts.job, opts.set)
    end

    local row
    for _, one in pairs(GetSquad(player:getID())) do
        if one.id == id then
            row = one
        end
    end

    assert(row, 'the squad row is not there')
    assert(xi.recruits and xi.recruits.callMate(player, row), 'the mate was not called as a character')

    local body
    local here = F.advance(opts.wait or 40, function()
        for _, member in pairs(player:getParty() or {}) do
            if member:getID() ~= player:getID() and not F.bodies[member:getID()] then
                body = member
            end
        end

        return body ~= nil
    end)
    assert(here and body, 'the mate did not join the party')

    local bodyId = body:getID()
    local m = { id = bodyId, mateId = id, row = row }
    F.bodies[bodyId] = true

    -- always asked again: the body is another object after a change of area
    m.body = function()
        return GetPlayerByID(bodyId)
    end

    assert(BotIsBot(bodyId), 'the mate is not a V2 body')
    -- it joins first; its row is put on it a few seconds later (squad_recruits.lua R.SETTLE_S)
    local built = F.advance(30, function()
        local b = m.body()
        return b ~= nil and b:getMainJob() == opts.job and b:getMainLvl() == (opts.level or 75)
    end)
    assert(built, string.format('the mate was not built: it is job %d level %d', m.body():getMainJob(), m.body():getMainLvl()))

    for _, piece in ipairs(opts.gear or {}) do
        F.wear(m, piece[1], piece[2])
    end

    -- its brain's first turns: the engine on, its rules in
    local ready = F.advance(90, function() -- (2026-12-25: 90 s, was 20: a Paladin with a support job often needed longer)
        return m.body() ~= nil and m.body():getGambitsEnabled()
    end)
    assert(ready, 'the gambit engine did not start on the mate')
    -- (2026-12-26) a character of an earlier test (the slots go round after 18) logs in where it was saved and walks to the player
    local near = F.advance(120, function()
        return m.body() ~= nil and m.body():checkDistance(player) < 20
    end)
    assert(near, 'the mate did not reach the player')
    F.watch(m)
    return m
end

F.wear = function(m, item, slot)
    local body = m.body()
    if not body:hasItem(item) then
        body:addItem(item)
    end

    body:equipItem(item, nil, slot)
end

-----------------------------------
-- what happens, with the second it happened
-----------------------------------
F.log = {}

F.note = function(fmt, ...)
    F.log[#F.log + 1] = string.format('%7.1f  ', F.now) .. string.format(fmt, ...)
end

F.story = function()
    return '\n  ' .. table.concat(F.log, '\n  ')
end

-- counts what the mate does: m.used[ability id], m.cast[spell id], m.swings
F.watch = function(m)
    m.used, m.cast, m.swings = {}, {}, 0
    local body = m.body()
    body:addListener('ABILITY_USE', 'TEST_ABILITY', function(entity, target, ability)
        local a = ability:getID()
        m.used[a] = (m.used[a] or 0) + 1
        m.lastUse = { ability = a, target = target and target:getID() or 0, at = F.now }
        F.note('%s uses ability %d on %s', entity:getName(), a, target and target:getName() or '?')
    end)
    body:addListener('MAGIC_USE', 'TEST_MAGIC', function(entity, target, spell)
        local s = spell:getID()
        m.cast[s] = (m.cast[s] or 0) + 1
        F.note('%s casts spell %d on %s', entity:getName(), s, target and target:getName() or '?')
    end)
    m.skills = 0
    body:addListener('WEAPONSKILL_USE', 'TEST_WS', function(entity, _, skill)
        m.skills = m.skills + 1
        F.note('%s uses weapon skill %d, %.1f yalms away', entity:getName(), skill:getID(), entity:checkDistance(entity:getTarget() or entity))
    end)
    body:addListener('ATTACK', 'TEST_ATTACK', function()
        m.swings = m.swings + 1
    end)
end

F.uses = function(m, ability)
    return m.used[ability] or 0
end

-----------------------------------
-- the monster
-----------------------------------
-- a monster of the area, next to the player, that does not die and is not interrupted by hits (a stun still stops it)
-- (a known open spot in West Ronfaure: a monster comes out somewhere in its area, and from some places the mate finds no way)
F.SPOT = { x = -302.8, y = -50.2, z = 238.9 }

F.monster = function(player, name, opts)
    opts = opts or {}
    local mob = player.entities:get(name)
    assert(mob, 'no monster ' .. tostring(name))
    -- a new one each time: the one an earlier test fought belongs to that player still. And first out, then the player to it: a
    -- monster that is not out stands at 0, 0, 0
    mob:despawn()
    F.advance(1)
    local at = opts.at or F.SPOT
    mob:setSpawn(at.x, at.y, at.z, 0)
    mob:respawn()
    mob:setMobMod(xi.mobMod.NO_MOVE, 1) -- (it stands still: one out for a walk went on walking, as fast as the mate came after it)
    F.advance(1)
    mob:clearPath() -- (NO_MOVE starts no new walk, but one already begun goes on)
    mob:setPos(at.x, at.y, at.z, 0)
    assert(mob:isSpawned() and mob:isAlive(), 'the monster did not come out')
    -- (2026-12-26) a worm that had dived before NO_MOVE stayed underground: nobody can cast on it (untargetable)
    if mob:getUntargetable() then
        mob:setUntargetable(false)
        mob:hideName(false)
        mob:setStatus(xi.status.UPDATE)
        mob:setAnimationSub(0)
        F.surfaced = (F.surfaced or 0) + 1
    end

    player.entities:moveTo(name)
    F.advance(1)
    assert(player:checkDistance(mob) < 5, 'the player does not stand by the monster')

    mob:setUnkillable(true)
    if opts.size then
        mob:setHitboxSize(opts.size) -- (yalms: mob_pools modelHitboxSize / 10)
    end

    mob:setLocalVar('TEST_STOPPED', 0) -- (the same monster may have served an earlier test)
    mob:setLocalVar('TEST_CAST', 0)
    mob:setMod(xi.mod.SPELLINTERRUPT, 100)
    mob:addMod(xi.mod.MP, 5000) -- (most monsters have none, and then they cannot cast)
    mob:updateHealth()
    mob:setMP(5000)
    mob:addListener('MAGIC_START', 'TEST_MAGIC', function(_, _, spell)
        F.note('the enemy starts spell %d', spell:getID())
    end)
    mob:addListener('MAGIC_INTERRUPTED', 'TEST_STOPPED', function(entity, _, spell)
        entity:setLocalVar('TEST_STOPPED', entity:getLocalVar('TEST_STOPPED') + 1)
        F.note('the enemy is stopped in spell %d', spell:getID())
    end)
    mob:addListener('MAGIC_USE', 'TEST_CAST', function(entity, _, spell)
        entity:setLocalVar('TEST_CAST', entity:getLocalVar('TEST_CAST') + 1)
        F.note('the enemy finishes spell %d', spell:getID())
    end)
    return mob
end

F.isCasting = function(entity)
    return entity:getCurrentAction() == xi.action.category.MAGIC_CASTING
end

-- the player draws its weapon on the monster; waits until the mate fights it too, by its own choice
F.engage = function(player, m, mob, seconds)
    mob:clearPath()
    player.actions:engage(mob)
    F.advance(1)
    assert(player:isEngaged() and player:getTarget() and player:getTarget():getID() == mob:getID(), 'the player is not fighting the monster')
    F.hurry = true
    local last = -10
    local _, gone = F.advance(seconds or 20, function(sofar)
        if sofar - last >= 4 then
            last = sofar
            local p, q, r = m.body():getPos(), mob:getPos(), player:getPos()
            F.note('mate (%.0f %.0f %.0f) zone %d, monster (%.0f %.0f %.0f), player (%.0f %.0f %.0f) zone %d, walking %s, engaged %s, player engaged %s',
                p.x, p.y, p.z, m.body():getZoneID(), q.x, q.y, q.z, r.x, r.y, r.z, player:getZoneID(), tostring(BotIsMoving(m.id)),
                tostring(m.body():isEngaged()), tostring(player:isEngaged()))
        end

        local target = m.body():isEngaged() and m.body():getTarget() or nil
        return target ~= nil and target:getID() == mob:getID() and m.swings > 0
    end)
    F.hurry = false
    local b = m.body()
    F.note('%s after %.1f s: %.1f yalms from the monster, engaged %s, walking %s, HP %d',
        m.swings > 0 and 'the mate fights' or 'the mate does NOT fight', gone, b:checkDistance(mob), tostring(b:isEngaged()),
        tostring(BotIsMoving(m.id)), b:getHP())
    return m.swings > 0
end

-- send the mate home, so the next test starts clean
F.cleanUp = function(player)
    if xi.recruits and player then
        pcall(function()
            player:disengage()
        end)
        pcall(xi.recruits.dismissAllMates, player)
        pcall(F.advance, 8)
    end

    F.bodies = {}

    F.log = {}
end

return F
