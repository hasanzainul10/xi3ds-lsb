-- Discord #suggestions round (2026-12-10): stand-in tests, no game, no server, no database; nothing is written.
--   S1 out of combat rules quiet in towns: the Summoner's own support pass (squad_summoner.lua S.inTown)
--   S2 a food you gave can be forgotten, room for 60 (squad_meals.lua M.forget, M.givenId, !squad food forget)
--   S3/S4 the conditions UNDER_TWO_HOUR, WEAK_TO / RESISTS_TO in Rule Sets (squad_rulesets.lua, gambits_squad.lua, squad.lua)
--   S5 Auto-attack and Rest in fights kept per job (squad_jobs.lua J.PER_JOB_VARS, J.swapJobSettings)
--   S6 !squad position <slot> tank (squad.lua)
-- The engine side (InTown, the conditions, Behind the tank, Banish last in a burst) is C++: squad_weakness_tests.cpp,
-- squad_position_tests.cpp, squad_burst_pick_tests.cpp, and in game.
--   luajit test_squad_suggestions_1210.lua <server root>
--   lua    test_squad_suggestions_1210.lua <server root>      (Lua 5.4)
local SERVER = assert(arg[1], 'usage: test_squad_suggestions_1210.lua <server root>')
local LUA = SERVER .. '/modules/custom/lua'

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function section(n) io.write('\n== ', n, '\n') end
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

package.path = SERVER .. '/?.lua;' .. package.path

local function player(vars)
    local p = { vars = vars or {}, said = {} }
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:printToPlayer(text) self.said[#self.said + 1] = text end
    function p:getGil() return 0 end
    return p
end

-- ================================================================= S2
section('S2: forget a food you gave, room for 60')
do
    xi = { msg = { channel = { SYSTEM_3 = 1 } } }
    GetReadOnlyItem = function(id)
        local names = { [4271] = 'rice_dumpling', [5149] = 'fish_mithkabob' }
        return { getName = function() return names[id] end }
    end
    -- (levels 1-2: the squad bags are off, so a forgotten pick goes back to the mate's own)
    package.loaded['modules/custom/lua/squad_bags'] = { mode = function() return false end }
    local M = dofile(LUA .. '/squad_meals.lua')
    check(M.EXTRA_MAX == 60, 'room for 60 foods you gave (was 30)')

    local p = player({ SQUAD_FOODX_1 = 4271, SQUAD_FOODD_4271 = 1800, SQUAD_FOODX_2 = 5149, SQUAD_FOODD_5149 = 1800,
                       SQUAD_FOOD_11 = 5149, SQUAD_FOOD_12 = 4271 })
    local squad = { { id = 11, slot = 1, name = 'Aria' }, { id = 12, slot = 2, name = 'Bram' } }
    local said = {}
    local deps = { say = function(_, text) said[#said + 1] = text end, trusts = {} }

    check(M.givenId(p, 'Fish Mithkabob') == 5149 and M.givenId(p, 'fish_mithkabob') == 5149 and M.givenId(p, '5149') == 5149,
        'a food you gave is found by its name (any case, spaces or _) or its item id')
    check(M.givenId(p, 'Bread') == nil, 'a food you did not give is not found')

    local ok, words = M.forget(p, squad, 'fish mithkabob', deps)
    check(ok and p.vars.SQUAD_FOODX_2 == 0 and p.vars.SQUAD_FOODD_5149 == 0, 'forget: its slot and its length are cleared')
    check(p.vars.SQUAD_FOODX_1 == 4271, 'forget: the other food you gave stays')
    check(p.vars.SQUAD_FOOD_11 == 0 and p.vars.SQUAD_FOOD_12 == 4271, 'forget: the mate told to eat it picks its own food again, the other keeps its pick')
    check(words:find('Aria', 1, true) ~= nil, 'forget: it says which mate picks its own food again')
    ok = M.forget(p, squad, 'fish mithkabob', deps)
    check(not ok, 'forget twice: refused (not one of the foods you gave)')

    -- the command
    said = {}
    check(M.command(p, squad, 'forget', 'Rice Dumpling', deps) == true and p.vars.SQUAD_FOODX_1 == 0, '!squad food forget Rice Dumpling')
    said = {}
    M.command(p, squad, 'forget', nil, deps)
    check(said[1] and said[1]:find('no food of its own', 1, true) ~= nil, '!squad food forget with nothing given: says so')

    -- the Food tab change
    local p2 = player({ SQUAD_FOODX_5 = 4271, SQUAD_FOODD_4271 = 1800 })
    local lines = M.uiLines(p2, squad, '1', 'forget', '4271', { food = { enabled = true, foods = {}, kinds = {} }, say = function() end, trusts = {} })
    local note = nil
    for _, l in ipairs(lines) do note = l:match('^squadfood:note|ok|(.*)$') or note end
    check(note ~= nil and p2.vars.SQUAD_FOODX_5 == 0, 'the Food tab: forget <id> answers ok and frees the slot')

    -- the 61st food: the message tells how to make room
    local full = player({})
    for i = 1, M.EXTRA_MAX do full.vars['SQUAD_FOODX_' .. i] = 9000 + i end
    local src = readAll(LUA .. '/squad_meals.lua')
    check(src:find('Forget one first', 1, true) ~= nil, 'a full list: the message says how to make room')

    -- squad.lua passes a food name of several words
    local sq = readAll(LUA .. '/squad.lua')
    check(sq:find("string.lower(arg1) == 'forget' and arg3 ~= nil", 1, true) ~= nil, 'squad.lua joins the words of the food name')
end

-- ================================================================= S5
section('S5: Auto-attack and Rest in fights kept per job')
do
    local J = dofile(LUA .. '/squad_jobs.lua')
    local has = {}
    for _, v in ipairs(J.PER_JOB_VARS) do has[v] = true end
    check(has.SQUAD_RANGE_ and has.SQUAD_POS_ and has.SQUAD_AUTOATK_ and has.SQUAD_RESTFIGHT_,
        'Range, Position, Attack and Rest are all kept per job')

    local WHM, BLM = 3, 4
    local p = player({ SQUAD_AUTOATK_7 = 2, SQUAD_RESTFIGHT_7 = 20, SQUAD_RANGE_7 = 3, SQUAD_POS_7 = 1 })
    check(J.swapJobSettings(p, 7, WHM, BLM) == false, 'a job never used: nothing loaded')
    check(p.vars.SQUAD_AUTOATK_7 == 2 and p.vars.SQUAD_RESTFIGHT_7 == 20, '... and the mate keeps what it had')
    p.vars.SQUAD_AUTOATK_7, p.vars.SQUAD_RESTFIGHT_7 = 1, 0 -- (the BLM's own choices: attacks on, no rest)
    check(J.swapJobSettings(p, 7, BLM, WHM) == true, 'back to WHM: its saved values are loaded')
    check(p.vars.SQUAD_AUTOATK_7 == 2 and p.vars.SQUAD_RESTFIGHT_7 == 20, 'WHM: Attack off and Rest 20 again')
    J.swapJobSettings(p, 7, WHM, BLM)
    check(p.vars.SQUAD_AUTOATK_7 == 1 and p.vars.SQUAD_RESTFIGHT_7 == 0, 'BLM: its own Attack on and Rest 0 (0 kept as a choice)')
end

-- ================================================================= S3/S4
section('S3/S4: the 2-hour and weakness conditions in Rule Sets')
do
    xi = { effect = { HASTE = 33 }, mobFamily = {}, ecosystem = {}, immunity = {}, mod = {}, ja = {}, effectFlag = {} }
    ai = { c = { UNDER_TWO_HOUR = 83, WEAK_TO = 84, RESISTS_TO = 85, HPP_LT = 1, ALWAYS = 0 } }
    local R = dofile(LUA .. '/squad_rulesets.lua')
    check(R.CONDITIONS.UNDER_TWO_HOUR == 'twohour' and R.CONDITIONS.WEAK_TO == 'dmgtype' and R.CONDITIONS.RESISTS_TO == 'dmgtype',
        'the three conditions are known')
    -- (the owner, 2026-12-10) one 2-hour or any: the names are the effect ids of squad_weakness.h TwoHourEffects
    local h = readAll(SERVER .. '/src/map/ai/helpers/squad_weakness.h')
    local ids, n = {}, 0
    for id in (h:match('TwoHourEffects = {([^}]*)}') or ''):gmatch('%d+') do ids[tonumber(id)] = true; n = n + 1 end
    local same, m = R.TWO_HOUR_TYPES.ANY == 0, 0
    for name, id in pairs(R.TWO_HOUR_TYPES) do if name ~= 'ANY' then m = m + 1; same = same and ids[id] == true end end
    check(same and n == 15 and m == 15, 'R.TWO_HOUR_TYPES: ANY = 0 and the 15 effect ids of TwoHourEffects (' .. m .. '/' .. n .. ')')
    check(R.TWO_HOUR_TYPES.CHAINSPELL == 48 and R.TWO_HOUR_TYPES.MIGHTY_STRIKES == 44, 'Chainspell 48, Mighty Strikes 44')
    check(R.WEAKNESS_TYPES.SLASHING == 1 and R.WEAKNESS_TYPES.MAGIC == 5 and R.WEAKNESS_TYPES.FIRE == 6 and R.WEAKNESS_TYPES.DARK == 13,
        'the damage types are numbered as squad_weakness.h')
    check(not R.suggestReady(), 'without the map server: not ready')
    local src = readAll(LUA .. '/squad_rulesets.lua')
    check(src:find("needs the updated map server (xi_map, 2026-12-10)", 1, true) ~= nil, 'an older map server refuses them out loud')
    check(src:find("needs a damage type: SLASHING", 1, true) ~= nil, 'a wrong damage type is refused with the list')

    local sq = readAll(LUA .. '/squad.lua')
    check(sq:find("spec[1] == 'WEAK_TO' or spec[1] == 'RESISTS_TO'", 1, true) ~= nil, 'squad.lua gives the engine the type number')
    check(sq:find("spec[1] == 'UNDER_TWO_HOUR'", 1, true) ~= nil and sq:find("and 'ANY' or spec[2]", 1, true) ~= nil,
        'squad.lua gives the engine the 2-hour effect id, none given = ANY')

    -- (the owner, 2026-12-10) a smart pick with nothing to cast on one member tries the next (Remove ailment, Erase, Cure to fit)
    local gc = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    local at = gc:find('"Remove ailment" only ever cleansed the player', 1, true)
    -- (alliances, fix 5: the pick is kept for the Cure-coming check, so the test is written in two steps there)
    check(at ~= nil and (gc:find('action.select == G_SELECT::SQUAD_PICK && !SquadPickSpell(potentialTarget, action.select_arg)', at, true) ~= nil or
        (gc:find('if (action.select == G_SELECT::SQUAD_PICK)', at, true) ~= nil and
         gc:find('SquadPickSpell(potentialTarget, action.select_arg);\n', at, true) ~= nil and gc:find('targetMatchAllPredicates = picked.has_value();', at, true) ~= nil)),
        'the engine tries the next member when the smart pick has nothing for this one')
    check(sq:find("kind == 'erase'", 1, true) ~= nil and sq:find('ai.s.SQUAD_PICK, smart.arg(smart.KIND.ERASE, mask)', 1, true) ~= nil,
        'Erase goes through the same SQUAD_PICK, so it gets the same fix')

    local gs = readAll(LUA .. '/gambits_squad.lua')
    check(gs:find("words[#words + 1] = 'sugg1'", 1, true) ~= nil, 'the editor is told sugg1')
    check(gs:find("name .. ':k'", 1, true) ~= nil, 'a damage type condition is listed with kind k')
end

-- ================================================================= S1 / S6
section('S1 / S6: towns, Behind the tank')
do
    local S = readAll(LUA .. '/squad_summoner.lua')
    check(S:find('and not S.inTown(mob) then', 1, true) ~= nil, 'the Summoner\'s support pass is quiet in a town')
    local a = assert(S:find('function S.inTown(mob)', 1, true))
    local b = assert(S:find('\nend\n', a, true))
    local Sx = {}
    assert(load('local S = ...\n' .. S:sub(a, b + 4), '=inTown'))(Sx)
    local function mob(mask) return { getZone = function() return { getTypeMask = function() return mask end } end } end
    check(Sx.inTown(mob(1)) and Sx.inTown(mob(1 + 4)), 'City bit set: in town')
    check(not Sx.inTown(mob(2)) and not Sx.inTown(mob(0x100)), 'outdoors / instanced: not in town')
    check(not Sx.inTown({ getZone = function() return nil end }), 'no zone: not in town (no error)')

    local sq = readAll(LUA .. '/squad.lua')
    check(sq:find("tank = 4, behindtank = 4", 1, true) ~= nil, '!squad position <slot> tank is 4')
    check(sq:find("'Behind the tank needs the updated map server.'", 1, true) ~= nil, 'an older map server refuses it out loud')
    check(sq:find("squadpanel:cap3|", 1, true) ~= nil, 'the menu is told behindtank / foodforget / perjob on a cap3 line')
end

-- D10 (Discord Jaymz, "Avatars dismiss between fights on keep"): camp rest counts a Summoner's MP by its Between pulls choice
section('D10: camp rest and an avatar out')
do
    local S = readAll(LUA .. '/squad_summoner.lua')
    local a = assert(S:find('S.CAMP_REST_KEEP_MPP = 25', 1, true))
    local b = assert(S:find('\nend\n', S:find('function S.campRestMpLow', a, true), true))
    local avatar, between, byRules = true, 0, false
    local Sx = { getSettings = function() return { between = between } end }
    assert(load('local S, currentAvatar, petByRules = ...\n' .. S:sub(a, b + 4), '=campRestMpLow'))(Sx,
        function() return avatar end, function() return byRules end)
    local function smn(mp) return { getMaxMP = function() return 190 end, getMP = function() return mp end, getLocalVar = function() return 1 end } end
    local master = {}
    check(not Sx.campRestMpLow(smn(175), master), 'Keep: 175/190 right after a summon does not sit it down (Jaymz log)')
    check(Sx.campRestMpLow(smn(40), master), 'Keep: below 25 % it rests')
    between = 2
    check(not Sx.campRestMpLow(smn(120), master) and Sx.campRestMpLow(smn(90), master), 'Release when MP < 50%: the 50 % line')
    between = 1
    check(Sx.campRestMpLow(smn(175), master), 'Release it: any missing MP, as before')
    between, byRules = 1, true
    check(not Sx.campRestMpLow(smn(175), master), 'pets in Gambits: kept, the 25 % line')
    avatar, byRules = false, false
    check(Sx.campRestMpLow(smn(189), master) and not Sx.campRestMpLow(smn(190), master), 'no avatar out: any missing MP, as before')
    local sq = readAll(LUA .. '/squad.lua')
    check(sq:find('pcall(xi.squad.summoner.campRestMpLow, mob, master)', 1, true) ~= nil, 'squad.lua camp rest asks it')

    -- r102: the log line names the rest; sitting with you (/heal) uses the same line
    local c = assert(S:find('function S.onRest(mob, why)', 1, true))
    local d = assert(S:find('\nend\n', c, true))
    local released, cancelled = nil, nil
    local Sr = { release = function(_, why) released = why end }
    assert(load('local S, currentAvatar, cancelIntent = ...\n' .. S:sub(c, d + 4), '=onRest'))(Sr,
        function() return avatar end, function(_, _, why) cancelled = why end)
    local m = { getMaster = function() return {} end }
    avatar = true
    Sr.onRest(m, 'camp')
    check(released == 'resting: camp' and cancelled == 'resting', 'onRest: "released Carbuncle (resting: camp)"')
    Sr.onRest(m)
    check(released == 'resting', 'onRest without a why: "(resting)" as before')
    released = nil
    avatar = false
    Sr.onRest(m, 'you rest')
    check(released == nil, 'onRest: nothing released without an avatar')
    local _, calls = sq:gsub('pcall%(xi%.squad%.summoner%.campRestMpLow, mob, master%)', '')
    check(calls == 2, 'squad.lua asks campRestMpLow for camp rest and for sitting with you (2 calls, got ' .. calls .. ')')
    check(sq:find("pcall(xi.squad.summoner.onRest, mob, restWhy)", 1, true) ~= nil
        and sq:find("pcall(xi.squad.summoner.onRest, mob, 'in a fight')", 1, true) ~= nil
        and sq:find("restWhy = 'camp'", 1, true) ~= nil and sq:find("local restWhy = 'you rest'", 1, true) ~= nil,
        'squad.lua passes the rest it is: camp / you rest / idle / in a fight')
    local _, sits = S:gsub("S%.onRest%(mob, 'sitting'%)", '')
    check(sits == 2, "squad_summoner.lua: an already sitting mate logs 'sitting' (plan and idle tick)")
end

-- S6 for bots (the owner: "Ja ta med det"): bots.lua xi.bots.behindTankSpot / behindTankTurn, run from bots.lua itself
do
    local src = readAll(LUA .. '/bots.lua')
    local a = assert(src:find('local thiefSpots = {}', 1, true))
    local b = assert(src:find('xi.bots.thiefTurn = function', a, true))
    local saved = { xi = xi, BotMoveTo = BotMoveTo, BotIsMoving = BotIsMoving, BotCombatMoveTo = BotCombatMoveTo }
    xi = { bots = { isCasting = function() return false end } }
    local moves = {}
    BotIsMoving = function() return false end
    BotMoveTo = function() end
    BotCombatMoveTo = function(id, x, y, z) moves[#moves + 1] = { x = x, z = z } end
    assert((loadstring or load)(src:sub(a, b - 1), '=bots.lua behindTank'))()
    local B = xi.bots

    local function ent(id, x, z, pos)
        local e = { id = id, p = { x = x, y = 0, z = z }, pos = pos or 0 }
        function e:getID() return self.id end
        function e:getPos() return { x = self.p.x, y = 0, z = self.p.z, rot = 0 } end
        function e:isAlive() return true end
        function e:getZoneID() return 100 end
        function e:getTarget() return self.tgt end
        function e:getLocalVar() return self.pos end
        function e:getGambitsEnabled() return true end
        return e
    end

    local s = B.behindTankSpot({ x = 0, z = 0 }, { x = 2, y = 0, z = 0 }, 15, false)
    check(s and math.abs(s.x - 15) < 0.01 and math.abs(s.z) < 0.01, 'bot caster: on the line monster -> tank, at its range')
    s = B.behindTankSpot({ x = 0, z = 0 }, { x = 14, y = 0, z = 0 }, 10, false)
    check(s and math.abs(s.x - 15.5) < 0.01, 'bot caster: at least 1.5 yalms past a far tank')
    s = B.behindTankSpot({ x = 0, z = 0 }, { x = 0, y = 0, z = 2 }, 1.5, true)
    check(s and math.abs(s.z - 1.5) < 0.01 and math.abs(s.x) < 0.01, 'bot melee: at its swing distance on the tank side')
    check(B.behindTankSpot({ x = 0, z = 0 }, { x = 20, y = 0, z = 0 }, 15, false) == nil, 'bot: a tank over 18 yalms away: no spot')

    local mob, tank, bot = ent(1, 0, 0), ent(2, 2, 0), ent(3, -5, 0, 4)
    mob.tgt = tank
    check(B.behindTankTurn(bot, mob, 15, false) and #moves == 1 and math.abs(moves[1].x - 15) < 0.01,
        'bot with position tank walks behind the tank')
    mob.tgt = bot; moves = {}
    check(not B.behindTankTurn(bot, mob, 15, false) and #moves == 0, 'bot the monster is on: its usual place')
    mob.tgt = tank; bot.pos = 0
    check(not B.behindTankTurn(bot, mob, 15, false), 'bot without position tank: untouched')

    xi, BotMoveTo, BotIsMoving, BotCombatMoveTo = saved.xi, saved.BotMoveTo, saved.BotIsMoving, saved.BotCombatMoveTo
end

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
