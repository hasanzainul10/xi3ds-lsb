-- Discord easy fixes (2026-11-28): stand-in tests, no game, no server, no database; nothing is written.
--   1. !squad delay: mages wait 3 s unless the player chose a delay (squad.lua SQUAD_DELAY)
--   2. /heal: a player's resting ticks grow with map.PLAYER_HP_MULTIPLIER / PLAYER_MP_MULTIPLIER above 1.0 (healing.lua)
--   3. a squad Bard's buff songs reach 20 yalms (magic_aoe.lua)
--   4. "reraise" in party chat: each mate that knows it casts it on herself (squad_requests_data.lua / squad_requests.lua)
--   5. a request that finds a mate busy pauses that mate's rules until it gets the cast (SQUAD_REQ_HOLD)
--   6. bot players: real job ability recasts, self-only spells on themselves, Ranged / role include-exclude targets
--      (bots_party.lua)
-- The engine side (gambits_container.cpp reading SQUAD_REQ_HOLD, the song reach of the rules, the Ranger's weapon skills,
-- standing still for any attacker) is C++ and checked in game.
--   luajit test_squad_discord_easy_fixes.lua <server root>
--   lua    test_squad_discord_easy_fixes.lua <server root>      (Lua 5.4)
local SERVER = assert(arg[1], 'usage: test_squad_discord_easy_fixes.lua <server root>')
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
local realPrint = print
print = function() end

-- ================================================================= 1
section('1: the engage delay, mages 3 s by default')
do
    -- the SQUAD_DELAY block of the real squad.lua (it needs nothing else from the file)
    local src = readAll(LUA .. '/squad.lua')
    local a = assert(src:find('SQUAD_DELAY = SQUAD_DELAY or {}', 1, true), 'squad.lua without SQUAD_DELAY')
    local b = assert(src:find('SQUAD_IDLEREST = SQUAD_IDLEREST or {}', a, true))
    assert(load(src:sub(a, b - 1), '=SQUAD_DELAY'))()

    local function player(vars)
        return { vars = vars or {}, getCharVar = function(self, k) return self.vars[k] or 0 end }
    end
    local WAR, WHM, BLM, RDM, SCH, GEO, BRD = 1, 3, 4, 5, 20, 21, 10
    local p = player()
    check(SQUAD_DELAY.secs(p, 7, WHM) == 3 and SQUAD_DELAY.secs(p, 7, BLM) == 3 and SQUAD_DELAY.secs(p, 7, RDM) == 3
        and SQUAD_DELAY.secs(p, 7, SCH) == 3 and SQUAD_DELAY.secs(p, 7, GEO) == 3, 'nothing chosen: WHM BLM RDM SCH GEO wait 3 s')
    check(SQUAD_DELAY.secs(p, 7, WAR) == 0 and SQUAD_DELAY.secs(p, 7, BRD) == 0, 'nothing chosen: a Warrior or a Bard joins at once, as before')
    p = player({ SQUAD_DELAY_7 = 0, SQUAD_DELAYSET_7 = 1 })
    check(SQUAD_DELAY.secs(p, 7, WHM) == 0, 'the player chose 0 for a White Mage: 0 (a choice always wins)')
    p = player({ SQUAD_DELAY_7 = 6 })
    check(SQUAD_DELAY.secs(p, 7, BLM) == 6 and SQUAD_DELAY.chosen(p, 7), 'a delay set before this change (6, no marker): kept')
    p = player({ SQUAD_DELAY_7 = 1, SQUAD_DELAYSET_7 = 1 })
    check(SQUAD_DELAY.secs(p, 7, WAR) == 1, 'a chosen 1 s for a Warrior: 1')
    check(src:find("SQUAD_DELAY.secs(delayMaster, mob:getLocalVar('SQUAD_ID'), mob:getMainJob()) * 1000", 1, true) ~= nil,
        'the mate gets the delay through SQUAD_DELAY.secs when it is called')
    check(src:find("setCharVar('SQUAD_DELAYSET_' .. mate.id, 1)", 1, true) ~= nil, '!squad delay marks the choice')
    check(src:find("setCharVar('SQUAD_DELAYSET_' .. mate.id, 0)", 1, true) ~= nil, 'the mate reset clears the marker')
end

-- ================================================================= 2
section('2: /heal grows with the HP and MP multipliers')
do
    package.preload['scripts/quests/adoulin/Dances_with_Luopans'] = function() return true end
    xi = { objType = { PC = 1, TRUST = 2 }, effect = { HEALING = 1, DISEASE = 2, PLAGUE = 3, CURSE_II = 4, SIGNET = 5, SIGIL = 6, VISITANT = 7 },
           mod = { CLEAR_MIND = 1, MPHEAL = 2, HPHEAL = 3 }, region = { LIMBUS = 30, RONFAURE_FRONT = 40, VALDEAUNIA_FRONT = 47 },
           animation = { HEALING = 33, NONE = 0 }, settings = { main = { HEALING_TP_CHANGE = -100 }, map = {} },
           dancesWithLuopans = { onHealing = function() end, onEffectLose = function() end }, voidwalker = { onHealing = function() end },
           abyssea = { isInAbysseaZone = function() return false end }, roe = { onRecordTrigger = function() end },
           msg = { basic = {} } }
    local effectObject = dofile(SERVER .. '/scripts/effects/healing.lua')
    local function rester(objType)
        local t = { hp = 0, mp = 0, objType = objType }
        function t:getPet() return nil end
        function t:hasStatusEffect() return false end
        function t:getCurrentRegion() return 0 end
        function t:getMod() return 0 end
        function t:isAutomaton() return false end
        function t:addTP() end
        function t:getObjType() return self.objType end
        function t:getEminenceProgress() return false end
        function t:addHPLeaveSleeping(n) self.hp = self.hp + n end
        function t:updateEnmityFromCure() end
        function t:addMP(n) self.mp = self.mp + n end
        return t
    end
    local tick3 = { getTickCount = function() return 3 end }
    local function heal(objType, hpRate, mpRate)
        xi.settings.map.PLAYER_HP_MULTIPLIER, xi.settings.map.PLAYER_MP_MULTIPLIER = hpRate, mpRate
        local t = rester(objType)
        effectObject.onEffectTick(t, tick3)
        return t.hp, t.mp
    end
    local hp, mp = heal(xi.objType.PC, 1.0, 1.0)
    check(hp == 11 and mp == 13, 'at 1.0 (the default) the third tick is the retail 11 HP / 13 MP: ' .. hp .. ' / ' .. mp)
    hp, mp = heal(xi.objType.PC, 2.0, 1.5)
    check(hp == 22 and mp == 19, '2x HP, 1.5x MP: 22 HP / 19 MP: ' .. hp .. ' / ' .. mp)
    hp, mp = heal(xi.objType.PC, 0.5, 0.5)
    check(hp == 11 and mp == 13, 'below 1.0: the retail amounts, unchanged')
    hp = heal(xi.objType.PC, nil, nil)
    check(hp == 11, 'no setting at all: the retail amount')
    hp = heal(xi.objType.TRUST, 3.0, 3.0)
    check(hp == 11, 'not a player (a trust resting through the effect): unchanged')
end

-- ================================================================= 3
section('3: a squad Bard\'s buff songs reach 20 yalms')
do
    xi = { combat = {}, magic = { aoe = { NONE = 0, RADIAL = 1, CONAL = 2, RADIAL_MANI = 3, RADIAL_ACCE = 4, PIANISSIMO = 5, DIFFUSION = 6 },
                                  spellGroup = { SONG = 5, BLUE = 6 }, spellFamily = { CURE = 1, PROTECT = 2, NA = 3, FIRA = 10, WATERA = 15 },
                                  spell = { ERASE = 143 } },
           effect = {}, mod = {}, trait = {} }
    local okAoe, errAoe = pcall(dofile, SERVER .. '/scripts/combat/basic/magic_aoe.lua')
    check(okAoe, 'magic_aoe.lua loads: ' .. tostring(errAoe))
    if okAoe then
        xi.combat.magicAoE.calculateSongRadius = function() return 10 end -- (the strings bonus: none here)
        local function caster(trust, squad)
            local c = { vars = { SQUAD_ID = squad and 7 or 0 } }
            function c:isPC() return not trust end
            function c:isTrust() return trust end
            -- (unified gambits) the server's shared test: a squad mate here (a trust with a squad id)
            function c:playsBySquadRules() return trust and squad end
            function c:hasStatusEffect() return false end
            function c:getLocalVar(k) return self.vars[k] or 0 end
            function c:getMod() return 0 end
            function c:hasTrait() return false end
            return c
        end
        local function song(aoe)
            return { getAoE = function() return aoe end, getRadius = function() return 10 end, getSpellFamily = function() return 50 end,
                     getSpellGroup = function() return 5 end, getID = function() return 394 end }
        end
        local r = xi.combat.magicAoE.calculateTypeAndRadius(caster(true, true), song(xi.magic.aoe.PIANISSIMO))
        check(r[1] == xi.magic.aoe.RADIAL and r[2] == 26, 'a squad Bard\'s March: 26 yalms (2026-12-05; was 20), got ' .. tostring(r[2]))
        r = xi.combat.magicAoE.calculateTypeAndRadius(caster(false, false), song(xi.magic.aoe.PIANISSIMO))
        check(r[2] == 10, 'a player Bard: 10, as before')
        r = xi.combat.magicAoE.calculateTypeAndRadius(caster(true, false), song(xi.magic.aoe.PIANISSIMO))
        check(r[2] == 10, 'another trust (not a squad mate): 10, as before')
        r = xi.combat.magicAoE.calculateTypeAndRadius(caster(true, true), song(xi.magic.aoe.RADIAL))
        check(r[2] == 10, 'Horde Lullaby (an area song on the enemy): 10, not widened')
    end
    local cpp = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    local reachH = readAll(SERVER .. '/src/map/ai/helpers/gambits_reach.h')
    check(cpp:find('constexpr float kSquadSongReach = gambits::reach::SquadSongReach;', 1, true) ~= nil and
        reachH:find('constexpr float SquadSongReach     = 26.0f;', 1, true) ~= nil, 'the rules count members out to the same 26 yalms (C++)')
    local walk = readAll(LUA .. '/squad_bard_walk.lua')
    check(walk:find('range = 19,', 1, true) ~= nil, 'the bard walk places her for the 20-yalm reach')
end

-- ================================================================= 4 + 5
section('4: reraise in party chat')
local ids = { RERAISE = 135, RERAISE_II = 141, RERAISE_III = 142, BLINK = 53 }
xi = { objType = { PC = 1, TRUST = 2 }, squad = {}, effect = { RERAISE = 113, BLINK = 36 }, magic = { spell = ids } }
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_requests_data'] = function() return dofile(LUA .. '/squad_requests_data.lua') end
GetSpell = function() return { getCastTime = function() return 1000 end } end
SquadSpellIdByName = function(name) return ids[string.upper(name)] end
SquadSpellKind = function() return 'self' end
local CASTS, KNOWS, BUSY, TIMERS = {}, {}, {}, {}
SquadCastSpell = function(player, mate, id, named)
    if not (KNOWS[mate.name] or {})[id] then
        return 'unknown'
    end

    if (BUSY[mate.name] or 0) > 0 then
        BUSY[mate.name] = BUSY[mate.name] - 1
        return 'busy'
    end

    CASTS[#CASTS + 1] = { mate = mate.name, id = id, target = named and named.name or 'player' }
    return 'cast'
end
local function entity(name, objType, job)
    local e = { name = name, effects = {}, hpp = 100, vars = {}, said = {} }
    function e:getName() return self.name end
    function e:getPacketName() return self.name end
    function e:getID() return #self.name * 1000 + string.byte(self.name, 1) end
    function e:getObjType() return objType end
    function e:getMainJob() return job or 1 end
    function e:getMP() return 100 end
    function e:checkDistance() return 3 end
    function e:getZoneID() return 116 end
    function e:isDead() return false end
    function e:getHPP() return self.hpp end
    function e:hasStatusEffect(id) return self.effects[id] == true end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:timer(ms, fn) TIMERS[#TIMERS + 1] = fn end
    function e:printToPlayer(text, _, who) self.said[#self.said + 1] = (who and (who .. ': ') or '') .. text end
    return e
end
local player, shiva, ayame
local function world()
    player = entity('Tester', 1)
    shiva = entity('Shiva', 2, 3)  -- WHM: Reraise I-III, Blink
    ayame = entity('Ayame', 2, 5)  -- RDM: Blink only
    KNOWS = { Shiva = { [ids.RERAISE] = true, [ids.RERAISE_II] = true, [ids.RERAISE_III] = true, [ids.BLINK] = true },
              Ayame = { [ids.BLINK] = true } }
    CASTS, BUSY, TIMERS = {}, {}, {}
    if SQUAD_REQ then SQUAD_REQ.claims, SQUAD_REQ.lines = {}, {} end
    local party = { player, shiva, ayame }
    function player:getPartyWithTrusts() return party end
    SQUAD_LOGIC = { mates = function() return { shiva, ayame } end }
end
assert(loadfile(LUA .. '/squad_requests.lua'))()
local R = SQUAD_REQ
local function runTimers()
    local list = TIMERS
    TIMERS = {}
    for _, fn in ipairs(list) do fn() end
end
local function saidHas(text)
    for _, l in ipairs(player.said) do if l:find(text, 1, true) then return true end end
    return false
end
do
    world()
    check(R.pre(player, 'reraise', false) == true, '"reraise" is a request')
    check(#CASTS == 1 and CASTS[1].mate == 'Shiva' and CASTS[1].id == ids.RERAISE_III and CASTS[1].target == 'Shiva',
        'the White Mage casts her best Reraise (III) on herself: ' .. (CASTS[1] and (CASTS[1].mate .. ' ' .. CASTS[1].id .. ' on ' .. CASTS[1].target) or 'nothing'))
    check(not saidHas('cannot put it on you'), 'no longer the old refusal')

    world()
    shiva.effects[xi.effect.RERAISE] = true
    R.pre(player, 'reraise', false)
    check(#CASTS == 0, 'she already has Reraise: no cast')

    world()
    R.pre(player, 'reraise me', false)
    check(#CASTS == 1 and CASTS[1].target == 'Shiva', '"reraise me" works like "blink me": she casts it on herself')

    world()
    local momo = entity('Momo', 1)
    local party = { player, momo, shiva, ayame }
    function player:getPartyWithTrusts() return party end
    R.pre(player, 'reraise momo', false)
    check(#CASTS == 0 and saidHas('only'), '"reraise Momo" (another player): the self-only answer, nothing cast')

    world()
    KNOWS.Shiva[ids.RERAISE_III] = nil
    R.pre(player, 'reraise', false)
    check(#CASTS == 1 and CASTS[1].id == ids.RERAISE_II, 'without Reraise III: Reraise II')
end

section('5: a request that finds the mate busy pauses its rules')
do
    world()
    BUSY.Ayame = 1
    R.pre(player, 'Ayame blink', false)
    check(#CASTS == 0, 'Ayame is casting: the Blink waits')
    check(ayame.vars.SQUAD_REQ_HOLD ~= nil and ayame.vars.SQUAD_REQ_HOLD > os.time(), 'her rules are paused (SQUAD_REQ_HOLD ahead of now)')
    check(ayame.vars.SQUAD_REQ_HOLD <= os.time() + R.HOLD_SECS, '... for at most ' .. R.HOLD_SECS .. ' s from the last try')
    for _ = 1, 3 do runTimers() end
    check(#CASTS == 1 and CASTS[1].mate == 'Ayame', 'the retry gets the cast')
    check(ayame.vars.SQUAD_REQ_HOLD == 0, 'and her rules run again at once')
    check((shiva.vars.SQUAD_REQ_HOLD or 0) == 0, 'another mate is never paused')
    local cpp = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    check(cpp:find('GetLocalVar("SQUAD_REQ_HOLD") > nowSeconds()', 1, true) ~= nil, 'the engine reads SQUAD_REQ_HOLD (C++)')
end

section('7: a refused cast is said once, not "busy" for 12 s')
do
    world()
    local REPORTS = {}
    xi.squad.onSpellCommand = function(player, mate, spell, result) REPORTS[#REPORTS + 1] = { mate = mate.name, result = result } end
    local realCast = SquadCastSpell
    local tries = 0
    SquadCastSpell = function(player, mate, id, named) tries = tries + 1 return 'refused' end
    R.pre(player, 'Ayame blink', false)
    for _ = 1, 3 do runTimers() end
    check(tries == 1, 'one try only (before: retried every second for 12 s as "busy"), got ' .. tries)
    check(#REPORTS == 1 and REPORTS[1].result == 'refused' and REPORTS[1].mate == 'Ayame', 'answered once with the refusal')
    check((ayame.vars.SQUAD_REQ_HOLD or 0) == 0, 'her rules are not paused for a refusal')

    -- (Rysan's test: a WHM 30 answered "Raise III will not work") the answer names the tier that was tried, not the best one
    world()
    REPORTS = {}
    xi.squad.onSpellCommand = function(player, mate, spell, result) REPORTS[#REPORTS + 1] = { spell = spell, result = result } end
    SquadCastSpell = function(player, mate, id)
        if mate.name ~= 'Shiva' then return 'unknown' end
        return id == ids.RERAISE and 'refused' or 'unknown' -- (III and II not known; I refused)
    end
    R.pre(player, 'Shiva reraise', false)
    check(#REPORTS == 1 and REPORTS[1].result == 'refused' and REPORTS[1].spell == 'reraise',
        'the refusal names the tier tried (reraise), not the best of the family: ' .. tostring(REPORTS[1] and REPORTS[1].spell))

    -- (the owner's test: a WHM 30 after a Raise, "I cannot cast Reraise III right now") Reraise I lacked the MP: that tier is named
    world()
    REPORTS = {}
    SquadCastSpell = function(player, mate, id)
        if mate.name ~= 'Shiva' then return 'unknown' end
        return id == ids.RERAISE and 'notready' or 'unknown'
    end
    R.pre(player, 'Shiva reraise', false)
    check(#REPORTS == 1 and REPORTS[1].result == 'notready' and REPORTS[1].spell == 'reraise',
        'not enough MP for Reraise I: "Reraise" is named, not Reraise III: ' .. tostring(REPORTS[1] and REPORTS[1].spell))
    world()
    REPORTS = {}
    SquadCastSpell = function() return 'unknown' end
    R.pre(player, 'Shiva reraise', false)
    check(#REPORTS == 1 and REPORTS[1].result == 'unknown' and REPORTS[1].spell == 'reraise',
        'no tier known: the lowest tier is named ("I have not learned Reraise"): ' .. tostring(REPORTS[1] and REPORTS[1].spell))
    SquadCastSpell = realCast
    local sq = readAll(LUA .. '/squad.lua')
    check(sq:find("refused = 'spellrefused'", 1, true) ~= nil and sq:find("spellraisewaiting", 1, true) ~= nil,
        'the mate says "will not take on that target" / "already has a Raise waiting"')
    local cpp = readAll(LUA .. '/../cpp/squad.cpp')
    check(cpp:find('SpellCastResult::Refused', 1, true) ~= nil and cpp:find('m_hasRaise != 0 || PDeadChar->m_hasTractor != 0', 1, true) ~= nil,
        'squad.cpp: a Raise already waiting is "refused" (reason 1), not "busy" (C++)')
end

-- ================================================================= 6
section('6: bot players in your party')
do
    dofile(SERVER .. '/scripts/globals/gambits.lua')
    xi = rawget(_G, 'xi') or {}
    xi.recast = { ABILITY = 1 }
    xi.magic = { spell = { PROTECTRA = 125, CURE = 1 } }
    local PROFILE = {} -- (one table: bots_party.lua keeps the list it got per job and level)
    local function setProfile(list) for i = #PROFILE, 1, -1 do PROFILE[i] = nil end for i, g in ipairs(list) do PROFILE[i] = g end end
    xi.squad = { profileFor = function() return PROFILE end }
    package.preload['modules/custom/lua/squad_jobs'] = function() return dofile(LUA .. '/squad_jobs.lua') end
    package.preload['modules/custom/lua/squad_rulesets'] = function() error('not needed') end
    GetSpell = function(id)
        if id == 125 or id == 1 then
            return { getMPCost = function() return 5 end, getLevel = function() return 1 end, getSpellFamily = function() return 0 end }
        end
        return nil
    end
    local RECAST_IDS = { [46] = 5, [31] = 4 } -- Provoke recast id 5, Berserk 4 (stand-ins)
    GetAbility = function(id) return RECAST_IDS[id] and { getRecastID = function() return RECAST_IDS[id] end } or nil end
    SquadSpellOnCaster = function(id) return id == 125 end -- Protectra only goes on its caster
    local USED, CASTED = {}, {}
    BotAbility = function(id, ja, who) USED[#USED + 1] = { ja = ja, who = who } end
    BotCast = function(id, spell, who) CASTED[#CASTED + 1] = { spell = spell, who = who } end

    local okP, P = pcall(dofile, LUA .. '/bots_party.lua')
    check(okP, 'bots_party.lua loads: ' .. tostring(P))
    if okP then
        local clock = 5000
        os.time = function() return clock end
        local function member(id, name, job, role)
            local m = { id = id, name = name, job = job, vars = { SQUAD_ROLE = role or 0 }, hpp = 100, recasts = {} }
            function m:getID() return self.id end
            function m:getName() return self.name end
            function m:getMainJob() return self.job end
            function m:getMainLvl() return 75 end
            function m:getSubJob() return 0 end
            function m:getSubLvl() return 0 end
            function m:getZoneID() return 1 end
            function m:isAlive() return true end
            function m:isDead() return false end
            function m:getPos() return { x = 0, y = 0, z = 0 } end
            function m:getHPP() return self.hpp end
            function m:getHP() return self.hpp end
            function m:getMaxHP() return 100 end
            function m:getMP() return 100 end
            function m:getMaxMP() return 100 end
            function m:getMPP() return 100 end
            function m:getTP() return 0 end
            function m:hasStatusEffect() return false end
            function m:getLocalVar(k) return self.vars[k] or 0 end
            function m:setLocalVar(k, v) self.vars[k] = v end
            function m:hasSpell(sp) return sp == 125 or sp == 1 end
            function m:addSpell() end
            function m:hasRecast(kind, rid) return (self.recasts[rid] or 0) > clock end
            function m:getEquipID() return 0 end
            return m
        end
        local bot = member(1, 'Bot', 7)       -- a Paladin bot
        local tank = member(2, 'Tank', 7)      -- PLD
        local rng = member(3, 'Shooter', 11)   -- RNG
        local whm = member(4, 'Healer', 3)     -- WHM
        local party = { bot, tank, rng, whm }
        function bot:getPartyWithTrusts() return party end
        function bot:getParty() return party end
        local mob = member(99, 'Goblin', 1)

        -- (a) Protectra aimed at the party by its rule goes on the bot itself
        setProfile({ { target = ai.t.PARTY, condition = { ai.c.ALWAYS, 0 }, action = { ai.r.MA, ai.s.SPECIFIC, 125 } } })
        local st = {}
        P.act(bot, st, tank, mob)
        check(#CASTED == 1 and CASTED[1].spell == 125 and CASTED[1].who == bot, 'Protectra for the party: cast on the bot itself (was aimed at a member)')
        CASTED = {}
        setProfile({ { target = ai.t.PARTY, condition = { ai.c.HPP_LT, 50 }, action = { ai.r.MA, ai.s.SPECIFIC, 1 } } })
        whm.hpp = 40
        clock = clock + 10
        P.act(bot, {}, tank, mob)
        check(#CASTED == 1 and CASTED[1].spell == 1 and CASTED[1].who == whm, 'a Cure still goes on the hurt member')

        -- (b) Ranged and role include / exclude
        CASTED = {}
        whm.hpp, rng.hpp = 100, 40
        setProfile({ { target = ai.t.RANGED, condition = { ai.c.HPP_LT, 50 }, action = { ai.r.MA, ai.s.SPECIFIC, 1 } } })
        clock = clock + 10
        P.act(bot, {}, tank, mob)
        check(#CASTED == 1 and CASTED[1].who == rng, 'a Ranged rule finds the Ranger (before: nobody)')
        CASTED = {}
        rng.hpp, tank.hpp, whm.hpp = 40, 40, 40
        -- PARTY, exclude TANK (bit 1): target | 1 << 12
        setProfile({ { target = ai.t.PARTY + 1 * 4096, condition = { ai.c.HPP_LT, 50 }, action = { ai.r.MA, ai.s.SPECIFIC, 1 } } })
        clock = clock + 10
        P.act(bot, {}, tank, mob)
        check(#CASTED == 1 and CASTED[1].who ~= tank and CASTED[1].who ~= bot, 'PARTY without the Tank role: the Paladins are left out')
        CASTED = {}
        -- PARTY, include CASTER (bit 4): target | 4 << 8
        setProfile({ { target = ai.t.PARTY + 4 * 256, condition = { ai.c.HPP_LT, 50 }, action = { ai.r.MA, ai.s.SPECIFIC, 1 } } })
        clock = clock + 10
        P.act(bot, {}, tank, mob)
        check(#CASTED == 1 and CASTED[1].who == whm, 'PARTY, Casters only: the White Mage')
        rng.hpp, tank.hpp, whm.hpp = 100, 100, 100

        -- (c) a job ability follows its own recast, not a 60 s lock
        setProfile({ { target = ai.t.TARGET, condition = { ai.c.ALWAYS, 0 }, action = { ai.r.JA, ai.s.SPECIFIC, 46 } } })
        st = {}
        clock = clock + 10
        P.act(bot, st, tank, mob)
        check(#USED == 1 and USED[1].ja == 46, 'Provoke is used')
        bot.recasts[5] = clock + 30 -- (it went: its 30 s recast runs)
        clock = clock + 10
        st.partyWait = 0
        P.act(bot, st, tank, mob)
        check(#USED == 1, 'inside its recast: not again')
        clock = clock + 25 -- (its recast is over 35 s after the use)
        st.partyWait = 0
        P.act(bot, st, tank, mob)
        check(#USED == 2, 'its recast over (35 s after the first): used again (before: only after 60 s)')

        -- an ability the server refused (no recast started) backs off for a minute
        USED = {}
        setProfile({ { target = ai.t.SELF, condition = { ai.c.ALWAYS, 0 }, action = { ai.r.JA, ai.s.SPECIFIC, 31 } } })
        st = {}
        clock = clock + 100
        P.act(bot, st, tank, mob)
        check(#USED == 1, 'Berserk is tried')
        for _ = 1, 4 do clock = clock + 6; st.partyWait = 0; P.act(bot, st, tank, mob) end
        check(#USED == 1, 'no recast came (refused): not tried again within the minute')
        clock = clock + 60
        st.partyWait = 0
        P.act(bot, st, tank, mob)
        check(#USED == 2, 'after the minute: tried again')
    end
end

-- ================================================================= 8
section('8: a squad thief\'s Steal and Mug go to you')
do
    xi = { objType = { PC = 1, TRUST = 2 }, job = { THF = 6 }, jp = { MUG_EFFECT = 1 }, mod = { STEAL = 1, MUG_EFFECT = 2, AGI = 3, DEX = 4 },
           mobMod = { MUG_GIL = 1 }, itemFlag = { RARE = 0x8000 }, msg = { basic = { STEAL_SUCCESS = 1, STEAL_FAIL = 2, MUG_SUCCESS = 3, MUG_FAIL = 4 } },
           trait = { AURA_STEAL = 1 }, job_utils = {} }
    -- (thief.lua reads more enums at load: any other one is a table of zeros)
    setmetatable(xi, { __index = function(t, k)
        local v = setmetatable({}, { __index = function() return 0 end })
        rawset(t, k, v)
        return v
    end })
    utils = { getActiveJobLevel = function() return 75 end }
    bit = bit or { band = function(a, b) return (a % (2 * b) >= b) and b or 0 end }
    math.randomInt = function(a, b) return a end
    GetItemByID = function() return {} end
    GetItemFlagsByID = function() return 0 end
    package.preload['scripts/globals/quests'] = function() return true end
    local okT, errT = pcall(dofile, SERVER .. '/scripts/globals/job_utils/thief.lua')
    check(okT, 'thief.lua loads: ' .. tostring(errT))
    if okT then
        local function holder(objType)
            local h = { items = {}, gil = 0, objType = objType }
            function h:getObjType() return self.objType end
            function h:addItem(id) self.items[#self.items + 1] = id return true end
            function h:addGil(n) self.gil = self.gil + n end
            function h:hasItem(id) for _, i in ipairs(self.items) do if i == id then return true end end return false end
            function h:getMod() return 0 end
            function h:getJobPointLevel() return 0 end
            function h:getMainJob() return 6 end
            function h:hasTrait() return false end
            return h
        end
        local you = holder(xi.objType.PC)
        local thf = holder(xi.objType.TRUST)
        function thf:getMaster() return you end
        local mob = { stolen = false }
        function mob:getID() return 99 end
        function mob:getMainLvl() return 10 end
        function mob:isMob() return true end
        function mob:getStealItem() return 5555 end
        function mob:itemStolen() self.stolen = true end
        function mob:triggerListener() end
        function mob:getMobMod() return 300 end
        function mob:setMobMod() end
        function mob:getGil() return 400 end
        local ability = { setMsg = function() end }
        local action = { getParam = function() return 0 end, setAnimation = function() end }
        local got = xi.job_utils.thief.useSteal(thf, mob, ability, action)
        check(got == 5555 and #you.items == 1 and you.items[1] == 5555 and #thf.items == 0, 'Steal by a squad thief: the item is in your inventory')
        local gil = xi.job_utils.thief.useMug(thf, mob, ability, action)
        check(gil > 0 and you.gil == gil and thf.gil == 0, 'Mug by a squad thief: the gil is yours (' .. tostring(gil) .. ')')
        local me = holder(xi.objType.PC)
        xi.job_utils.thief.useSteal(me, mob, ability, action)
        check(#me.items == 1, 'your own Steal: unchanged')

        -- (2026-12-13, Discord Altair) a mate out as a character: to its owner when squad_recruits.lua says so
        local T, body, boss = xi.job_utils.thief, holder(xi.objType.PC), holder(xi.objType.PC)
        local gives, free = true, { [body] = 10, [boss] = 10 }
        for _, h in ipairs({ body, boss, me }) do function h:getFreeSlotsCount() return free[self] or 10 end end
        function body:getDespoilDebuff() return 1 end
        function me:getDespoilDebuff() return 1 end
        function mob:getDespoilItem() return 6666 end
        function mob:itemDespoiled() end
        function mob:addStatusEffect() end
        function mob:getStat() return 10 end
        function body:getStat() return 10 end
        function me:getStat() return 10 end
        rawset(xi, 'recruits', { lootOwner = function(who) return who == body and gives and boss or nil end })
        T.useSteal(body, mob, ability, action)
        check(#body.items == 0 and boss.items[1] == 5555, 'Steal by a New mate: the item is its owner\'s')
        T.useDespoil(body, mob, ability, action)
        check(#body.items == 0 and boss.items[2] == 6666, 'Despoil by a New mate: the item is its owner\'s')
        GetItemFlagsByID = function() return 0x8000 end
        check(T.useSteal(body, mob, ability, action) == 0 and #boss.items == 2 and #body.items == 0, 'a Rare item its owner holds: not stolen')
        GetItemFlagsByID = function() return 0 end
        free[boss] = 0
        check(T.checkSteal(body, mob, ability) == xi.msg.basic.FULL_INVENTORY and T.checkDespoil(body, mob, ability) == xi.msg.basic.FULL_INVENTORY
            and #boss.items == 2, 'its owner\'s inventory is full: refused')
        gives = false
        T.useSteal(body, mob, ability, action)
        check(body.items[1] == 5555 and #boss.items == 2, '"Gil and drops" off: the mate keeps it')
        rawset(xi, 'recruits', { lootOwner = function() error('broken') end })
        T.useSteal(me, mob, ability, action)
        T.useDespoil(me, mob, ability, action)
        check(#me.items == 3, 'the owner lookup fails: the thief keeps it, nothing is lost')
    end
end

-- ================================================================= 9
section('9: pulls, the thrower\'s look, bots taking a Raise (the code is in place)')
do
    local sq = readAll(LUA .. '/squad.lua')
    local a = sq:find("puller:setLocalVar('SQUAD_PULL_SHOT_AT', 0)", 1, true)
    local b = sq:find("puller:setLocalVar('SQUAD_PULL_PHASE', 1)", 1, true)
    check(a ~= nil and b ~= nil and a < b and sq:find("puller:setLocalVar('SQUAD_PULL_SHOTS', 0)", 1, true) ~= nil,
        'a pull starts with its own three shots (the count is reset before the pull begins)')
    check(sq:find('SquadPathLength, player, from.x, from.y, from.z, pos.x, pos.y, pos.z', 1, true) ~= nil and sq:find('SQUAD_CAMPX.noWalk(player, c, pos, d, zone)', 1, true) ~= nil,
        'the pull pick asks for a walkable way to the monster')
    local tc = readAll(SERVER .. '/src/map/ai/controllers/trust_controller.cpp')
    check(tc:find('PathTo(camp, PATHFLAG_RUN)', 1, true) ~= nil and tc:find('PathAround(PMob->loc.p, 2.0f, PATHFLAG_RUN)', 1, true) ~= nil
        and tc:find('PATHFLAG_NONE', 1, true) == nil, 'the puller runs out and back (no walking path left)')
    check(tc:find('tick - m_CampPullTry > 4s && PTrust->CanSeeTarget(PMob)', 1, true) ~= nil, 'a pull shot or spell only with the monster in sight')
    local scpp = readAll(LUA .. '/../cpp/squad.cpp')
    check(scpp:find('thrown->isThrowing()', 1, true) ~= nil, 'throwing ammo is drawn in the ranged slot when that is empty')
    local bots = readAll(LUA .. '/bots.lua')
    check(bots:find('BotAcceptRaise(id)', 1, true) ~= nil, 'a dead bot accepts a Raise offered to it')
    local bcpp = readAll(LUA .. '/../cpp/bots.cpp')
    check(bcpp:find('"BotAcceptRaise"', 1, true) ~= nil, 'bots.cpp: BotAcceptRaise')
end

print = realPrint
io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
