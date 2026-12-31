-----------------------------------
-- Optional jobs (2026-12-25): measured fights for the balance tests. On top of lib_squad_fight.lua (a Squadmates V2 mate,
-- called the way it is in play, fights by its own Rule Set); this file adds a monster of a chosen level that keeps
-- count of who hurt it, and counts for what a mate takes and heals.
--
-- Not for a server people play on (xi_test only). Run with xi_test (--file <this file>)
-----------------------------------
local F = require('modules/custom/tests/lib_squad_fight')
local M = {}

-- The level of every mate and of the monster: 75, or what the run names (run-tests.ps1 -Level 99: the reference at the
-- level Geomancer and Rune Fencer were made for, with the core's own values).
M.LEVEL = tonumber(os.getenv('FOUR_JOBS_LEVEL')) or 75

M.F = F

-- A monster for a measured fight: level, a big HP pool that never empties, standing still. It hits back unless
-- opts.passive. Returns the monster; mob.tally is filled by M.tally.
M.monster = function(player, opts)
    opts = opts or {}
    -- (the fight before is ended and its mates sent home first: its monster would otherwise be taken away under the new one)
    M.clear(player)
    local mob = F.monster(player, opts.name or 'Wild_Rabbit', opts)
    M.lastMob, M.fought = mob, false
    local hp = opts.hp or 25000 -- (added to its own HP; the sum must stay under 32767 or it turns negative)
    mob:setMobLevel(opts.level or 77)
    F.note('monster after its level: alive %s, HP %d of %d', tostring(mob:isAlive()), mob:getHP(), mob:getMaxHP())
    mob:setMod(xi.mod.HP, hp)
    mob:updateHealth()
    mob:setHP(mob:getMaxHP())
    -- (its new level took the MP F.monster gave it: without MP it casts nothing)
    mob:setMod(xi.mod.MP, 5000)
    mob:updateHealth()
    mob:setMP(5000)
    F.note('monster ready: alive %s, HP %d of %d, level %d', tostring(mob:isAlive()), mob:getHP(), mob:getMaxHP(), mob:getMainLvl())
    assert(mob:isAlive(), 'the monster did not survive being made ready' .. F.story())
    if opts.damage then
        mob:setDamage(opts.damage, xi.slot.MAIN) -- (its weapon damage: a level 77 rabbit hits like one)
    end

    if opts.passive then
        mob:setAutoAttackEnabled(false)
        mob:setMobAbilityEnabled(false)
        mob:setMagicCastingEnabled(false)
    end

    return mob
end

-- counts the damage each attacker does to the monster: t.by[attacker id], t.total
M.tally = function(mob)
    local t = { by = {}, total = 0, hits = {} }
    mob:addListener('TAKE_DAMAGE', 'TEST_TALLY', function(_, amount, attacker)
        local id = attacker and attacker:getID() or 0
        t.by[id] = (t.by[id] or 0) + amount
        t.hits[id] = (t.hits[id] or 0) + 1
        t.total = t.total + amount
    end)

    return t
end

-- counts what an entity takes: t.taken, t.hits
M.taken = function(entity)
    local t = { taken = 0, hits = 0 }
    entity:addListener('TAKE_DAMAGE', 'TEST_TAKEN', function(_, amount)
        t.taken = t.taken + amount
        t.hits = t.hits + 1
    end)

    return t
end

-- The player draws its weapon on the monster; then waits until the mate fights it too, by its own choice (as F.engage).
-- The player's own engage does not always take on the first try in xi_test, so it is asked until it has (asking again
-- while engaged would put the weapon away: F.engage is not called here).
M.engage = function(player, m, mob, seconds)
    local function fighting()
        return player:isEngaged() and player:getTarget() ~= nil and player:getTarget():getID() == mob:getID()
    end

    for _ = 1, 10 do
        if fighting() then
            break
        end

        mob:clearPath()
        player.entities:moveTo(mob)
        player.actions:engage(mob)
        F.advance(1.2)
    end

    F.note('the player: engaged %s, %.1f yalms from the monster, the monster alive %s, level %d', tostring(player:isEngaged()),
        player:checkDistance(mob), tostring(mob:isAlive()), mob:getMainLvl())
    assert(fighting(), 'the player is not fighting the monster' .. F.story())

    F.hurry = true
    local _, gone = F.advance(seconds or 30, function()
        local body = m.body()
        local target = body and body:isEngaged() and body:getTarget() or nil
        return target ~= nil and target:getID() == mob:getID() and m.swings > 0
    end)
    F.hurry = false
    local b = m.body()
    if b == nil then
        F.note('the mate is gone after %.1f s', gone)
        return false
    end

    F.note('%s after %.1f s: %.1f yalms from the monster, engaged %s, walking %s, HP %d',
        m.swings > 0 and 'the mate fights' or 'the mate does NOT fight', gone, b:checkDistance(mob), tostring(b:isEngaged()),
        tostring(BotIsMoving(m.id)), b:getHP())
    return m.swings > 0
end

-- the fight goes on for this many seconds; each(seconds gone) as in F.advance. The monster's HP pool is refilled as it goes.
M.run = function(mob, seconds, each)
    M.fought = true
    return F.advance(seconds, function(gone)
        if mob:getHPP() < 50 then
            mob:setHP(mob:getMaxHP())
        end

        return each and each(gone)
    end)
end

-- What the recruit code tells the player when it refuses a call ("[Recruit] ..."): a test's player has no chat log to
-- read, so the lines are also kept in M.told and put in the fight's story. Call once, before the first F.mate.
M.told = {}
M.hearRecruits = function()
    local R = rawget(xi, 'recruits')
    if M.heard or type(R) ~= 'table' or type(R.callMate) ~= 'function' or not debug or not debug.getupvalue then
        return M.heard == true
    end

    -- callMate may be wrapped by another module (hardcore.lua): the "tell" of the recruit file is looked for in the
    -- functions it holds too. The local is shared by every function of that file, so one change reaches them all.
    local seen = {}
    local function search(fn, depth)
        if seen[fn] or depth > 4 then
            return false
        end

        seen[fn] = true
        for i = 1, 200 do
            local name, value = debug.getupvalue(fn, i)
            if name == nil then
                break
            end

            if name == 'tell' and type(value) == 'function' then
                debug.setupvalue(fn, i, function(player, text)
                    M.told[#M.told + 1] = tostring(text)
                    F.note('the server tells the player: %s', tostring(text))
                    return value(player, text)
                end)

                return true
            end
        end

        for i = 1, 200 do
            local name, value = debug.getupvalue(fn, i)
            if name == nil then
                break
            end

            if type(value) == 'function' and search(value, depth + 1) then
                return true
            end
        end

        return false
    end

    M.heard = search(R.callMate, 1)
    return M.heard
end

-- One more mate while others are out: F.mate takes "the member that is not the player", which is the first mate again
-- when there are two. This asks for the member that was not there before, then goes on exactly as F.mate does.
M.mate = function(player, opts)
    local before = {}
    for _, member in pairs(player:getParty() or {}) do
        before[member:getID()] = true
    end

    if next(before) == nil or (#(player:getParty() or {}) <= 1) then
        return F.mate(player, opts)
    end

    local R = require('modules/custom/lua/squad_rulesets')
    local id = SaveSquadMate(player:getID(), opts.slot or M.nextSlot(), { name = opts.name or M.newName(),
        race = opts.race or xi.race.HUME_M, face = 0, nation = 0, mjob = opts.job, sjob = opts.sub or 0, template = 0 })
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

    assert(row and xi.recruits.callMate(player, row), 'the mate was not called')
    local body
    local here = F.advance(opts.wait or 60, function()
        for _, member in pairs(player:getParty() or {}) do
            if not before[member:getID()] then
                body = member
            end
        end

        return body ~= nil
    end)
    assert(here and body, 'the second mate did not join the party' .. F.story())

    local bodyId = body:getID()
    local m = { id = bodyId, mateId = id, row = row }
    F.bodies[bodyId] = true
    m.body = function()
        return GetPlayerByID(bodyId)
    end

    -- (2026-12-26, on r216's sources: a character of an earlier test logs in where it was saved and walks to the player,
    -- and its row is put on it later; 30 s was too short there)
    local built = F.advance(150, function()
        local b = m.body()
        return b ~= nil and b:getMainJob() == opts.job and b:getMainLvl() == (opts.level or 75)
    end)
    assert(built, string.format('the second mate was not built: it is job %d level %d, %.0f yalms away%s', m.body() and m.body():getMainJob() or -1,
        m.body() and m.body():getMainLvl() or -1, m.body() and m.body():checkDistance(player) or -1, F.story()))
    for _, piece in ipairs(opts.gear or {}) do
        F.wear(m, piece[1], piece[2])
    end

    local ready = F.advance(20, function()
        return m.body() ~= nil and m.body():getGambitsEnabled()
    end)
    assert(ready, 'the gambit engine did not start on the second mate')
    F.watch(m)
    return m
end

-- a mate with a support job: F.mate sets the job levels, the support job itself is on the squad row
-- counts by kind what an entity takes: t.physical, t.magical, t.hits, t.low (its lowest HP in percent)
M.takenByKind = function(entity)
    local t = { physical = 0, magical = 0, hits = 0, low = 100 }
    entity:addListener('TAKE_DAMAGE', 'TEST_TAKEN_KIND', function(self, amount, _, attackType)
        if attackType == xi.attackType.MAGICAL then
            t.magical = t.magical + amount
        else
            t.physical = t.physical + amount
        end

        t.hits = t.hits + 1
        t.low = math.min(t.low, self:getHPP())
    end)

    return t
end

-- F.mate, and once more when the first call did not come through (its engine not started in time: seen now and then)
-- One count of squad places for every mate the tests call (F.mate has its own count, and a second mate's place then fell
-- on the first one's: "is with you already"). And a name of its own for each.
-- Every mate out of the party, asked again every 15 s until the player stands alone (a mate in the middle of a cast or a
-- fight does not always go at the first asking; the test before leaves its mates to the next test's player, which has
-- the same character id).
M.clear = function(player)
    local function alone()
        return #(player:getParty() or {}) <= 1
    end

    if alone() then
        return true
    end

    -- the fight must be over first: a mate the monster still hunts does not go home
    if M.lastMob ~= nil and M.fought then -- (a monster just made for the next fight stays)
        pcall(function()
            M.lastMob:setUnkillable(false)
            M.lastMob:despawn()
        end)
        M.lastMob = nil
        F.advance(3)
    end

    for try = 1, 8 do
        if alone() then
            F.bodies = {}
            return true
        end

        pcall(function()
            player:disengage()
        end)
        pcall(xi.recruits.dismissAllMates, player)
        F.advance(15, alone)
    end

    if not alone() then
        F.note('mates of the fight before are still in the party: %d members', #(player:getParty() or {}))
    end

    F.bodies = {}
    return alone()
end

M.places, M.named = 0, 0
M.nextSlot = function()
    M.places = M.places % 18 + 1
    return M.places
end

M.newName = function()
    M.named = M.named + 1
    local n, out = M.named + math.random(0, 400000) * 30, 'Tq'
    for _ = 1, 6 do
        out = out .. string.char(97 + n % 26)
        n = math.floor(n / 26)
    end

    return out
end

M.callMate = function(player, opts)
    opts.slot = opts.slot or M.nextSlot()
    -- The mate of the fight before must be out of the party first: F.mate takes "the member that is not the player", and a
    -- mate on its way out was taken for the new one. It then vanished and the run measured nothing (the runs at 0 damage
    -- and "the mate is gone" of 2026-12-25).
    M.clear(player)

    local ok, m = pcall(F.mate, player, opts)
    if not ok then
        F.note('the mate did not come (%s): sent home and called again', tostring(m))
        pcall(xi.recruits.dismissAllMates, player)
        -- (until it has left the party: F.mate takes the first member that is not the player)
        pcall(F.advance, 60, function()
            return #(player:getParty() or {}) <= 1
        end)
        F.bodies = {}
        ok, m = pcall(F.mate, player, opts)
    end

    return ok, m
end

-- the story of a fight to a file beside the measured lines (FOUR_JOBS_OUT + .story.txt): for a run that went oddly,
-- since xi_test shows a story only for a failed test
M.keepStory = function(label)
    local path = os.getenv('FOUR_JOBS_OUT')
    if path and path ~= '' then
        local file = io.open(path .. '.story.txt', 'a')
        if file then
            file:write('==== ', tostring(label), F.story(), '\n')
            file:close()
        end
    end
end

-- The mate's Range setting, as "!squad range <slot> near" sets it (SQUAD_RANGE_<id>; squad.lua SQUAD_RANGE_SPEC: 5 = near,
-- 10 yalms). For supports of a comparison: every one at the same distance. A rule whose spell is picked for its target
-- (Cure to fit, Remove ailment, Erase) reaches only 15 yalms (gambits_container.cpp RuleSpellReach), and a White Mage
-- stands 16 from the fighters at its job's own distance: it then never cures by such a rule.
M.near = function(player, m, choice)
    player:setCharVar('SQUAD_RANGE_' .. m.mateId, choice or 5)
    local body = m.body()
    if body ~= nil then
        body:setLocalVar('SQUAD_RANGE', choice or 5)
    end
end

M.mean = function(list)
    local sum, low, high = 0, math.huge, -math.huge
    for _, v in ipairs(list) do
        sum = sum + v
        low = math.min(low, v)
        high = math.max(high, v)
    end

    return #list > 0 and sum / #list or 0, low, high
end

-- Each job's own artifact armour +1 (level 74; the Limbus rewards of Sagheera's list). Geomancer's and Rune Fencer's are
-- this world's own items (modules/custom/tools/gen_optional_jobs_gear.py), as their relic sets below.
M.AF1 =
{
    WAR = { head = 15225, body = 14473, hands = 14890, legs = 15561, feet = 15352 },
    WHM = { head = 15227, body = 14475, hands = 14892, legs = 15563, feet = 15354 },
    BLM = { head = 15228, body = 14476, hands = 14893, legs = 15564, feet = 15355 },
    THF = { head = 15230, body = 14478, hands = 14895, legs = 15566, feet = 15357 },
    PLD = { head = 15231, body = 14479, hands = 14896, legs = 15567, feet = 15358 },
    DRK = { head = 15232, body = 14480, hands = 14897, legs = 15568, feet = 15359 },
    BRD = { head = 15234, body = 14482, hands = 14899, legs = 15570, feet = 15361 },
    DNC = { head = 11475, body = 11302, hands = 15035, legs = 16357, feet = 11393 },
    SCH = { head = 11477, body = 11304, hands = 15037, legs = 16359, feet = 11395 },
    GEO = { head = 24360, body = 24362, hands = 24358, legs = 24361, feet = 24359 },
    RUN = { head = 24374, body = 24377, hands = 24373, legs = 24376, feet = 24375 },
}

M.RELIC =
{
    GEO = { head = 24357, body = 24356, hands = 24353, legs = 24355, feet = 24354 },
    RUN = { head = 24369, body = 24372, hands = 24368, legs = 24371, feet = 24370 },
}

-- a set as F.mate's gear list: { { item id, slot }, ... }, with more pieces (a weapon) after it
M.wearing = function(set, ...)
    local out = {}
    for name, slot in pairs({ head = xi.slot.HEAD, body = xi.slot.BODY, hands = xi.slot.HANDS, legs = xi.slot.LEGS, feet = xi.slot.FEET }) do
        if set and set[name] then
            out[#out + 1] = { set[name], slot }
        end
    end

    for _, piece in ipairs({ ... }) do
        out[#out + 1] = piece
    end

    return out
end

-- how many pieces of a set the mate really wears (a piece its job or level may not wear stays off)
M.worn = function(m, set)
    local body, n = m.body(), 0
    for name, slot in pairs({ head = xi.slot.HEAD, body = xi.slot.BODY, hands = xi.slot.HANDS, legs = xi.slot.LEGS, feet = xi.slot.FEET }) do
        if body and set and set[name] and body:getEquipID(slot) == set[name] then
            n = n + 1
        end
    end

    return n
end

-- a measured value: to the file the run script names (FOUR_JOBS_OUT; xi_test keeps a passing test's print to itself)
M.line = function(fmt, ...)
    local text = string.format(fmt, ...)
    print('BALANCE ' .. text)
    local path = os.getenv('FOUR_JOBS_OUT')
    if path and path ~= '' then
        local file = io.open(path, 'a')
        if file then
            file:write(text, '\n')
            file:close()
        end
    end
end

return M
