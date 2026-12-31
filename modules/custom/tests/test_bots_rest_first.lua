-- (2026-12-17, the owner: "if rest is on, and they aren't executing a gambit, they should rest") Rest between fights with a plan's row:
-- the part of bots.lua that sits a member down, cut out of the file and run a second at a time on stand-ins. A member below its row's
-- % of HP or MP sits until it is full; a rule that acts stands it up, and it sits again a few seconds later; a rule that cannot act
-- leaves it seated; the same at camp. Without plans, or on a map server without the rules of a seated member: the numbers of before.
--   luajit test_bots_rest_first.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_rest_first.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local f = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
local source = f:read('*a'):gsub('\r\n', '\n')
f:close()
local function between(from, to)
    local a = assert(source:find(from, 1, true), from)
    local b = assert(source:find(to, a, true), to)
    return source:sub(a, b - 1)
end

local now = 1000
os.time = function() return now end
xi = { bots = { REST_NEAR = 20 }, animation = { NONE = 0, HEALING = 33 }, v2 = { party = { alliancesOn = function() return true end, campRestOn = function() return CAMP_REST end } } }
CAMP_REST = true
xi.effect = { LEAVEGAME = 'leaving' }
assert(loadstring(between('xi.bots.REST_AGAIN = 4', 'xi.bots.fightPause = function')))()
xi.bots.isCasting = function(bot) return bot.casting > 0 end
xi.bots.steppingIn = function(bot) return bot.walksIn == true end
xi.bots.stepIn = function() end
local turn = assert(loadstring([[
local petsMod, partyPlay, REST_STILL_S, campSpot, campStuck = ...
return function(bot, st, leader, camp, id)
]] .. between('            -- resting with you: when you /heal, or when it is low', '\n        end\n    elseif st.attacking then\n        if bot:isEngaged() then') .. '\nend'))

-- one member and its player; rules: what its gambit engine does this second while it sits or stands (gambit_char_controller.cpp)
local function world(hp, mp, row, engine, pets)
    SquadRestRulesEngine = engine ~= false and function() return 1 end or nil
    local W = { sits = 0, stands = 0, log = {}, synced = 0 }
    local bot = { hp = hp, mp = mp, anim = 0, casting = 0, vars = {}, maxMp = 100 }
    function bot:getHPP() return self.hp end
    function bot:getMPP() return self.mp end
    function bot:getMaxMP() return self.maxMp end
    function bot:getAnimation() return self.anim end
    function bot:getLocalVar(k) return self.vars[k] or 0 end
    function bot:setLocalVar(k, v) self.vars[k] = v end
    function bot:getGambitsEnabled() return true end
    function bot:checkDistance() return self.far or 3 end
    function bot:getPos() return { x = 0, y = 0, z = 0 } end
    function bot:getParty() return {} end
    local leader = { anim = 0, x = 0, vars = {} }
    function leader:hasStatusEffect(effect)
        return effect == xi.effect.LEAVEGAME and self.leaving == true
    end
    function leader:getPos() return { x = self.x, y = 0, z = 0 } end
    function leader:getAnimation() return self.anim end
    function leader:getCharVar(k) return self.vars[k] or 0 end
    function leader:getLocalVar() return 0 end
    xi.alliance = row ~= nil and { calls = { planValue = function(_, _, key) return key == 'rest' and W.row or nil end, value = function() return nil end } } or nil
    W.row, W.bot, W.leader, W.st = row, bot, leader, { mode = 'follow' }
    BotHeal = function(_, on)
        if on and bot.anim ~= 33 then W.sits = W.sits + 1 elseif not on and bot.anim == 33 then W.stands = W.stands + 1 end
        bot.anim = on and 33 or 0
        return true
    end
    BotStop, BotFollow, BotMoveTo, BotIsMoving = function() end, function() end, function() end, function() return false end
    local partyPlay = { engineDrives = function() W.synced = W.synced + 1 return true end, juice = function() return false end, act = function() end }
    W.meals = 0
    function partyPlay.eatBeforeRest()
        W.meals = W.meals + 1
        return false
    end
    W.think = turn(pets or {}, partyPlay, 8,
        function() return { x = 0, y = 0, z = 0 } end, function() return false end)
    -- n seconds; rule(): true when a rule can act this second
    function W.run(n, rule, camp)
        for _ = 1, n do
            now = now + 1
            if bot.casting > 0 then
                bot.casting = bot.casting - 1
                if bot.casting == 0 then bot.mp = math.max(0, bot.mp - 5) end
            elseif rule ~= nil and (bot.anim ~= 33 or bot.vars.SQUAD_REST_RULES == 1) and rule() then
                bot.anim, bot.casting = 0, 2 -- (the engine stands it up and casts)
            end
            W.think(bot, W.st, leader, camp, 1)
        end
    end
    return W
end
local function sitting(W) return W.bot.anim == 33 and W.st.resting == true end

-- A Super Ether takes ten seconds. At 5% MP the 20% rest row must wait
-- until the action ends, both in the field and in camp.
xi.action = { category = { ITEM_USING = 28 } }
for _, atCamp in ipairs({ false, true }) do
    local patient = world(100, 5, 20)
    local camp = atCamp and {} or nil
    local label = atCamp and 'camp' or 'follow'
    patient.bot.vars.GAMBIT_ITEM_AT = now
    patient.bot.action = xi.action.category.ITEM_USING
    function patient.bot:getCurrentAction()
        return self.action
    end

    patient.run(10, nil, camp)
    check(patient.sits == 0, string.format('%s: no rest during the ten second item', label))
    check(patient.meals == 0, string.format('%s: no food attempted during the item', label))
    patient.bot.action = 0
    patient.run(2, nil, camp)
    check(sitting(patient) and patient.sits == 1, string.format('%s: rests once if still low afterwards', label))
end

-- 1. the line is the row's own, for HP and MP; down until both are full
local W = world(100, 99, 100)
W.run(7)
check(not sitting(W), 'rest 100: not before you stood still 8 seconds')
W.run(3)
check(sitting(W) and W.sits == 1, 'rest 100: 99 % MP sits')
W.bot.mp = 100
W.run(1)
check(not sitting(W) and W.stands == 1, 'full: up')
W = world(99, 100, 100) W.run(12)
check(sitting(W), 'rest 100: 99 % HP sits')
W = world(100, 100, 100) W.run(30)
check(W.sits == 0, 'full: it stands')
W = world(100, 85, 80) W.run(30)
check(W.sits == 0, 'rest 80: 85 % stands')
W.bot.mp = 79 W.run(2)
check(sitting(W), 'rest 80: 79 % MP sits')
W.bot.mp = 95 W.run(5)
check(sitting(W), '... and stays down past 80, until it is full')
W.bot.mp = 100 W.run(1)
check(not sitting(W), '... then up')
W = world(79, 100, 80) W.run(12)
check(sitting(W), 'rest 80: HP counts too')
W = world(30, 30, 0) W.run(30)
check(W.sits == 0, 'rest off: it stands at 30 %')
W.leader.anim = 33 W.run(1)
check(sitting(W), '... and sits when you rest')
W = world(100, 60, 100) W.bot.maxMp = 0 W.run(20)
check(W.sits == 0, 'no MP of its own: MP does not count')
W = world(100, 60, 100) W.bot.far = 25 W.run(20)
check(W.sits == 0, 'more than 20 yalms from you: no')
W = world(100, 60, 100) W.run(10) W.leader.x = 10 W.run(1)
check(not sitting(W), 'you move: up at once')
W = world(100, 60, 100) W.st.requestUntil = now + 100 W.run(20)
check(W.sits == 0, 'it works on a request of yours: no')
W = world(100, 60, nil) W.leader.vars.SQUAD_IDLEREST_PCT = 40 W.run(20)
check(W.sits == 0, 'without plans, !squad idlerest 40: 60 % stands')
W.bot.mp = 39 W.run(2)
check(sitting(W) and W.bot.vars.SQUAD_REST_RULES == 1, '... 39 % sits, and its rules come first as with a plan')
W = world(100, 39, 30) W.leader.vars.SQUAD_IDLEREST_PCT = 40 W.run(20)
check(W.sits == 0, 'a plan in use: its row decides, not that %')
W = world(100, 60, 50, false) W.run(20)
check(W.sits == 0, 'its rules cannot run while it sits, row 50: 60 % stands')

-- 2. its rules first
W = world(100, 50, 100) W.run(10)
check(sitting(W) and W.bot.vars.SQUAD_REST_RULES == 1, 'it sits, and its engine is told that its rules come first')
local once = true
W.run(1, function() local go = once once = false return go end)
check(W.bot.casting > 0 and W.bot.anim == 0 and W.stands == 0, 'a rule acts: up for it, and nothing sits it down in the middle of the spell')
W.run(3)
check(W.bot.casting == 0 and not sitting(W), '... still up right after')
W.run(6)
check(sitting(W) and W.sits == 2, '... and down again a few seconds later')
local seconds, sits = 0, W.sits
W.run(60, function() seconds = seconds + 1 return false end)
check(seconds == 60 and W.sits == sits and W.bot.anim == 33, 'a rule that cannot act: asked every second, it stays seated for the whole minute')
W.run(60, function() return true end)
check(W.bot.mp == 0 and W.sits <= sits + 1, 'rules without end (a healer in a bad minute): it keeps casting, no sitting down between two spells: ' .. W.sits - sits)
check(W.synced > 0, 'its rules are kept up to date while it sits')
W = world(100, 50, 100) W.run(10) W.bot.walksIn = true W.run(1)
check(not sitting(W), 'an area spell it must walk in for: up, and it walks')
W.run(2) check(W.sits == 1, '... no sitting down on the way')
W.bot.walksIn = false W.run(6)
check(sitting(W), '... then it rests again')
-- an ability: no spell to see, it just stands
W = world(100, 50, 100) W.run(10) W.bot.anim = 0 W.run(3)
check(W.bot.anim == 0, 'stood up by an ability: up for a few seconds')
W.run(4) check(W.bot.anim == 33, '... then down again')

-- 3. at camp the same row
local camp = {}
for _, atCamp in ipairs({ false, true }) do
    local spot = atCamp and camp or nil
    local where = atCamp and 'camp' or 'field'
    W = world(100, 45, nil)
    W.st.stillSince = now - 10
    W.st.requestUntil = now + 4
    W.bot.casting = 9
    W.run(8, nil, spot)
    check(W.sits == 0 and W.meals == 0, string.format('%s: a long cast outlasts the request timer', where))
    W.run(1, nil, spot)
    check(sitting(W) and W.meals == 1, string.format('%s: it rests after the cast', where))

    for _, row in ipairs({ false, 100 }) do
        local mode = row and 'plans on' or 'plans off'
        W = world(100, 45, row or nil, nil, { pactBusy = function() return true end })
        W.run(30, nil, spot)
        check(W.sits == 0 and W.meals == 0, string.format('%s, %s: pending Blood Pact prevents rest', where, mode))
        W = world(100, 100, row or nil)
        W.leader.anim, W.leader.leaving = 33, true
        W.run(30, nil, spot)
        check(W.sits == 0 and W.meals == 0, string.format('%s, %s: shutdown triggers no meal or rest', where, mode))
        W.leader.leaving = false
        W.run(1, nil, spot)
        check(sitting(W) and W.meals == 1, string.format('%s, %s: normal /heal still checks for food and rests', where, mode))
    end
end

W = world(100, 95, 100) W.run(2, nil, camp)
check(sitting(W), 'camp, rest 100: 95 % sits')
CAMP_REST = false
W.run(1, nil, camp)
check(not sitting(W), 'switching camp rest off stands a seated member up before full MP')
CAMP_REST = true
local height = 30
function W.bot:getPos() return { x = 0, y = height, z = 0 } end
W.run(6, nil, camp)
check(not sitting(W), 'the same map coordinates on another floor are outside the camp')
height = 0
W.run(1, nil, camp)
check(sitting(W), 'the member rests after reaching the right floor')
W = world(100, 95, 100)
function W.bot:getPos() return { x = 0, y = 3.5, z = 0 } end
W.run(2, nil, camp)
check(sitting(W), 'a camp on a slope: a member a few yalms higher than the spot sits at once')
W = world(100, 70, 50) W.run(5, nil, camp)
check(W.sits == 0, 'camp, rest 50: 70 % stands (the row, not the 75 % of before)')
W = world(60, 60, 0) W.run(5, nil, camp)
check(W.sits == 0, 'camp, rest off: it stands')
W.run(2, nil, { waitIds = { 1 == 1 } })
check(sitting(W), '... but it sits when the next pull waits for it')
CAMP_REST = false
W = world(100, 50, 100) W.run(5, nil, camp)
check(W.sits == 0, 'the camp\'s own switch off: nobody sits at camp')
CAMP_REST = true

-- 4. as before: no plans; an older map server
for _, case in ipairs({ { nil, true, 'without plans' }, { 100, false, 'a map server without the rules of a seated member' } }) do
    W = world(100, 80, case[1], case[2]) W.run(20)
    check(W.sits == 0, case[3] .. ': 80 % MP stands')
    W.bot.mp = 74 W.run(1)
    check(sitting(W) and W.bot.vars.SQUAD_REST_RULES == nil, case[3] .. ': below 75 % MP it sits, its engine is told nothing')
    W.bot.anim = 0 W.run(1)
    check(W.bot.anim == 33, case[3] .. ': stood up, it sits down at once')
    W = world(76, 100, case[1], case[2]) W.run(20)
    check(W.sits == 0, case[3] .. ': 76 % HP stands (2026-12-21: one line for HP and MP)')
    W = world(100, 76, case[1], case[2]) W.run(3, nil, camp)
    check(W.sits == 0, case[3] .. ', camp: 76 % MP stands')
    W.bot.hp = 74 W.run(1, nil, camp)
    check(sitting(W), case[3] .. ', camp: below 75 % HP it sits, as away from camp')
end
W = world(100, 50, nil) W.leader.vars.SQUAD_IDLEREST_OFF = 1 W.run(20)
check(W.sits == 0, 'without plans, !squad idlerest off: it stands')

-- (2026-12-17, the owner: "a rule that fires wins") its HP cures run while it sits or stands by: the engine's one switch asks the mark
-- this code sets on the members of a player with plans, whatever the row says (gambits_support.h: src/test squad_threat_tests.cpp)
do
    local R = world(100, 50, 0)
    R.run(1)
    check(R.bot.vars.SQUAD_REST_RULES == 1, 'Rest between fights off: the member is marked all the same')
    R = world(100, 50, nil)
    R.run(1)
    check((R.bot.vars.SQUAD_REST_RULES or 0) == 0, 'no plans: not marked, the engine does as the release')
    local f = assert(io.open(ROOT .. '/src/map/ai/helpers/gambits_container.cpp', 'rb'))
    local engine = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    check(engine:find('auto HpRulesAreSupport(const CBattleEntity* PMember) -> bool\n{\n    return PMember->GetLocalVar("SQUAD_REST_RULES") != 0;\n}', 1, true) ~= nil,
        'gambits_container.cpp: one switch decides for whom')
    -- The Sneak and Trick Attack window also checks support. Check the three rest conditions directly.
    check(engine:find('restRules && IsSupportGambit(gambit, hpRules)', 1, true) and
        engine:find('supportOnly && !wakeOnly && !IsSupportGambit(gambit, hpRules)', 1, true) and
        engine:find('OutOfPlace && squadMate && !supportOnly && !wakeOnly && !IsSupportGambit(gambit, hpRules)', 1, true) and
        not engine:find('IsSupportGambit(gambit))', 1, true),
        '... for a member that sits, stands by, or is on its way to its spot')
end

-- (2026-12-17, review) a Summoner whose set has "no avatar, out of combat: summon": it sat and let the avatar go, stood up and called it,
-- sat ... The real Pets.idle and Pets.rest (bots_pets.lua); resting gives 2 % MP a second, the avatar takes 1
do
    local f = assert(io.open(ROOT .. '/modules/custom/lua/bots_pets.lua', 'rb'))
    local petSrc = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local from = assert(petSrc:find('function Pets.idle(bot, st)', 1, true))
    local avatar, calls = false, 0
    local Pets = assert(loadstring('local SMN, petOf, avatarOut, now = ...\nlocal Pets = {}\n' .. petSrc:sub(from)))(15,
        function() return avatar or nil end, function() return avatar or nil end, function() return now end)
    Pets.byRules = function() return true end
    Pets.finishPact = function() end
    Pets.smnPrefs = function() return { S = {}, settings = { between = 0 } } end
    local function summoner(mp, row)
        avatar, calls = false, 0
        local W = world(100, mp, row, true, Pets)
        W.bot.vars.SQUAD_PET_RULES = 1
        function W.bot:getMainJob() return 15 end
        function W.bot:getMP() return self.mp end
        function W.bot:despawnPet() avatar = false end
        W.seconds = function(n, rule)
            for _ = 1, n do
                Pets.idle(W.bot, W.st)
                W.run(1, rule and function()
                    if avatar then
                        return false
                    end

                    avatar, calls = true, calls + 1
                    return true
                end or nil)
                W.bot.mp = math.max(0, math.min(100, W.bot.mp + (W.bot.anim == 33 and 2 or 0) - (avatar and 1 or 0)))
            end
        end
        return W
    end

    local S = summoner(60, 100)
    S.seconds(60, true)
    check(calls == 1 and avatar, 'Summoner at 60 % MP, rest 100: it calls its avatar once and keeps it: ' .. calls)
    check(sitting(S) and S.sits <= 2, '... and rests with it, down: sat down ' .. S.sits)
    -- (2026-12-17, soak) the row wins over the 25 % line of "Between pulls"
    S = summoner(60, 100)
    avatar, S.st.petNoneAt, S.st.petFightAt = true, now - 100, now - 1
    S.seconds(12, false)
    check(not avatar and sitting(S) and S.sits == 1, 'an avatar from the last fight at 60 % MP, rest 100: it lets it go and sits')
    S.seconds(60, false)
    check(S.bot.mp >= 98 and S.sits <= 2, '... until it is full')
    S = summoner(60, 100)
    avatar, S.st.petNoneAt, S.st.petFightAt = true, now - 100, now - 1
    S.seconds(90, true)
    check(calls == 1 and avatar and sitting(S), 'with a rule that calls one between fights: let go and called once, then it rests with it: called ' .. calls)
    S = summoner(80, 50)
    avatar = true
    S.seconds(15, false)
    check(avatar and S.sits == 0, 'rest 50 at 80 % MP: up, with its avatar')
    S = summoner(60, 0)
    avatar = true
    S.seconds(15, false)
    check(avatar and S.sits == 0, 'rest off: up, with its avatar')
    -- (2026-12-21, the owner) the same without plans: no line of its own for a Summoner any more
    S = summoner(60, nil)
    avatar = true
    S.seconds(15, false)
    check(not avatar and sitting(S), 'without plans: below 75 % it lets the avatar go and rests, as every job')
    S = summoner(80, nil)
    avatar = true
    S.seconds(4, false)
    check(avatar and S.sits == 0, '... above it: up, with its avatar')
    S = summoner(20, 100)
    S.seconds(60, true)
    check(calls == 1 and avatar, 'Summoner at 20 % MP: the avatar its rule called is kept: called ' .. calls)
    check(sitting(S) and S.sits == 1, '... and it rests with it, down: sat down ' .. S.sits)
    S = summoner(20, 100)
    avatar, S.st.petNoneAt, S.st.petFightAt = true, now - 100, now - 1
    S.seconds(12, false)
    check(not avatar and sitting(S), 'an avatar from the last fight: it lets it go and rests, as before')
end

print(string.format('test_bots_rest_first: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
