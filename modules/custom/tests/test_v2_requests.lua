-- Squadmates V2 (2026-12-12): what you ask for in party chat. The real words and reading (squad_requests.lua, its data), the real
-- custom/v2/requests.lua and the real request runner of bots.lua, against a small stand-in server: a clock, cast times, the 2.5 s
-- pause after a spell, recasts, MP, interrupts. Its Gambits start a long song whenever GAMBIT_REQUEST_UNTIL lets them, as
-- gambit_char_controller.cpp does.
--   luajit test_v2_requests.lua <server root>
local ROOT = assert(arg[1], 'usage: test_v2_requests.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local realPrint = print
print = function() end

local now = 1000 -- seconds, with decimals
os.time = function() return math.floor(now) end
math.random = function(a) return a or 0 end

local IDS = { CURE = 1, CURE_II = 2, CURE_III = 3, SNEAK = 137, INVISIBLE = 136, HASTE = 57, BLINK = 53, RAISE = 12, STONE = 159, REPOSE = 98,
    PROTECTRA = 125, DISPEL = 260, SLEEP = 253, SLEEP_II = 259, SLOW = 56, STONESKIN = 54, PRISHE = 900, CARBUNCLE = 296 }
local EFF = { SNEAK = 71, INVISIBLE = 69, HASTE = 33, BLINK = 36, PROTECT = 40, SLEEP_I = 2, SLEEP_II = 19, LULLABY = 193 }
local LEAVES = { [137] = 71, [136] = 69, [57] = 33, [53] = 36, [125] = 40 }
-- (2026-12-14) squad.alliancesOn: alliances switched on (squad.lua's switch)
xi = { objType = { PC = 1, TRUST = 2, MOB = 3 }, squad = { alliancesOn = function() return true end }, effect = EFF, magic = { spell = IDS }, recast = { MAGIC = 1, ABILITY = 2 },
    animation = { HEALING = 33 }, action = { category = { MAGIC_CASTING = 30 } }, bots = {}, v2 = {},
    job = { SMN = 15 }, recastID = { BLOOD_PACT_RAGE = 173, BLOOD_PACT_WARD = 174 },
    jobAbility = { PROVOKE = 35, BENEDICTION = 18, MIGHTY_STRIKES = 16, SNEAK_ATTACK = 44, READY = 46, STEAL = 41, POISON_NAILS = 513 }, effectFlag = { ERASABLE = 1 } }
package.preload['modules/custom/lua/squad_summoner'] = function()
    return dofile(string.format('%s/modules/custom/lua/squad_summoner.lua', ROOT))
end
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_requests_data'] = function() return dofile(ROOT .. '/modules/custom/lua/squad_requests_data.lua') end
package.preload['modules/custom/lua/squad_ja_jobs_data'] = function()
    return { abilities = { [35] = { 1, 5 }, [18] = { 3, 0, sp = true }, [16] = { 1, 0, sp = true }, [44] = { 6, 15 }, [46] = { 9, 25 }, [41] = { 6, 5 }, [513] = { 15, 5 },
        [79] = { 4, 15 }, [74] = { 3, 15 }, [61] = { 5, 40 } } }
end

local COST = { [1] = 8, [2] = 24, [3] = 46 }
GetSpell = function(id)
    return { getCastTime = function() return 1000 end, getMPCost = function() return COST[id] or 10 end, getLevel = function() return 1 end,
        getRadius = function() return 10 end, getAoE = function() return 1 end,
        getSpellFamily = function() return id == 57 and 13 or id end }
end
GetAbility = function(id) return { getRecastID = function() return id == 513 and 173 or id end, getRange = function() return (id == 513 or id == 41) and 3 or id == 35 and 16 or 0 end } end
SquadSpellIdByName = function(name) return IDS[name:upper()] end
SquadSpellKind = function(id) return id == 12 and 'dead' or (id == 159 or id == 98 or id == 260 or id == 253 or id == 259 or id == 56) and 'enemy' or id == 53 and 'self' or 'party' end
SquadSpellOnCaster = function(id) return id == 125 end

local all, timers, casts, said = {}, {}, {}, {}
local function entity(id, name, objType, job)
    local e = { id = id, name = name, effects = {}, vars = {}, hpp = 50, mp = 500, spells = {}, recast = {}, pause = 0, dist = 5, job = job or 1, used = {} }
    all[id] = e
    function e:getID() return self.id end
    function e:getTargID() return self.id % 4096 end -- (an attack order notes it on the member: bots.lua)
    function e:getName() return self.name end
    function e:getPacketName() return self.name end
    function e:getObjType() return objType end
    function e:getMainJob() return self.job end
    function e:getSubJob() return 0 end
    function e:getMainLvl() return 75 end
    function e:getSubLvl() return 37 end
    function e:getMP() return self.mp end
    function e:getMaxMP() return 500 end
    function e:getHPP() return self.hpp end
    function e:getZoneID() return self.zone or 1 end
    function e:getPos() return { x = 0, y = 0, z = 0 } end -- (2026-12-14: "stay" keeps the spot, bots.lua stayOrFollow)
    function e:isAlive() return not self.dead end
    function e:isDead() return self.dead == true end
    function e:isEngaged() return false end
    function e:getAnimation() return 0 end
    function e:getHitboxSize() return 0.5 end
    function e:checkDistance() return self.dist end
    function e:getUntargetable() return self.untargetable == true end
    function e:hasSpell(s) return self.spells[s] == true end
    function e:hasStatusEffect(x) return self.effects[x] == true end
    function e:hasStatusEffectByFlag() return false end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:hasRecast(kind, r) return (self.recast[kind .. ':' .. r] or 0) > now end
    function e:timer(ms, fn) timers[#timers + 1] = { at = now + ms / 1000, fn = fn, who = self } end
    function e:getParty() return self.party end
    function e:getPartyWithTrusts() return self.party end
    function e:getCursorTarget() return self.target end
    function e:getTarget() return self.fights end
    function e:getNotorietyList() return self.foes or {} end
    function e:getZone() return { getMobs = function() return self.near or {} end } end
    function e:getCurrentAction() return self.casting and 30 or (self.ability or 0) > now and 6 or 16 end
    function e:getTP() return math.floor(self.tp or 0) end
    return e
end

GetPlayerByID = function(id) return all[id] end
GetMobByID = GetPlayerByID
BotIsBot = function(id) return all[id].bot == true end
BotStop, BotFollow, BotHeal, BotAttackOff = function() end, function() end, function() end, function() end
local attacks = {}
BotAttack = function(id, mob) attacks[#attacks + 1] = all[id].name .. '>' .. mob.name end
local function startCast(e, id, target, seconds, own)
    e.casting = { id = id, target = target, done = now + seconds }
    casts[#casts + 1] = { who = e.name, id = id, target = target.name, at = now, own = own }
end
BotCast = function(id, spellId, target)
    local e = all[id]
    if not e.silenced and not e.casting and (e.ability or 0) <= now and now >= e.pause and not e:hasRecast(1, spellId) then
        startCast(e, spellId, target, 2)
    end

    return true -- (the packet was valid: that is all the real one says)
end
BotAbilityNeedsEnemy = function(id) return id == 35 or id == 41 or id == 513 end
BotAbility = function(id, ability, target)
    local e = all[id]
    if e.amnesia and not e.casting and now >= e.pause then
        e.tries, e.ability = (e.tries or 0) + 1, now + 0.4 -- (the state begins, and is left at the next tick)
        return true
    end

    if not e.casting and now >= e.pause and not e:hasRecast(2, ability) then
        e.used[#e.used + 1] = { id = ability, at = now, on = target and target.name }
        e.ability, e.recast['2:' .. ability] = now + 1, now + 60
    end

    return true
end

-- 0.1 s at a time
local function run(seconds)
    for _ = 1, seconds * 10 do
        now = now + 0.1
        for _, e in pairs(all) do
            local c = e.casting
            if c and now >= c.done then
                e.casting, e.pause, e.recast['1:' .. c.id], e.mp = nil, now + 2.5, now + (c.id == 137 and 10 or 3), e.mp - 10
                if e.fizzles and e.fizzles > 0 then
                    e.fizzles = e.fizzles - 1
                elseif LEAVES[c.id] then
                    c.target.effects[LEAVES[c.id]] = true
                end
            elseif e.song and not c and now >= e.pause and e:getLocalVar('GAMBIT_REQUEST_UNTIL') <= os.time() then
                startCast(e, 999, e, 8, true)
            end

            -- (weapon skills) TP from its swings; its own Gambits use a weapon skill at 1000 unless SQUAD_WS_ASKED_UNTIL holds them
            -- (gambit_char_controller.cpp ScriptHolds)
            e.tp = math.min(3000, (e.tp or 0) + (e.tpRate or 0) / 10)
            if e.ownWs and e.tp >= 1000 and not e.casting and e:getLocalVar('SQUAD_WS_ASKED_UNTIL') <= os.time() then
                e.ownUsed, e.tp = (e.ownUsed or 0) + 1, 0
            end
        end

        local due = {}
        for i = #timers, 1, -1 do
            if timers[i].at <= now then table.insert(due, 1, table.remove(timers, i)) end
        end
        for _, t in ipairs(due) do t.fn(t.who) end
    end
end

-- ---------------------------------------------------------------- the real code
local function load(rel) return assert(loadfile(ROOT .. '/modules/custom/' .. rel))() end
load('lua/squad_requests.lua')
load('v2/party.lua')
local Q = load('v2/requests.lua')
load('v2/words.lua')
load('v2/chain.lua')
local file = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
local source = file:read('*a'):gsub('\r\n', '\n')
file:close()
local from = assert(source:find('local function requestCanCast', 1, true))
local order = assert(source:find('xi.bots.partyOrder = function', from, true))
local to = select(2, source:find('\nend\n', order, true))
local state, talked = {}, 0
-- (2026-12-15) an attack order that cannot be carried out is not given (bots.lua xi.bots.orderProblem, above the cut)
local problemAt = assert(source:find('xi.bots.orderProblem = function', 1, true))
assert(loadstring(source:sub(problemAt, select(2, source:find('\nend\n', problemAt, true)))))()
local stopAt = assert(source:find('xi.bots.planned = function', 1, true)) -- (2026-12-17: Stop with plans; here there are none)
assert(loadstring(source:sub(stopAt, assert(source:find('-- (alliances, 2026-12-13, soak: "attack <t>" in party chat', stopAt, true)) - 1)))()
xi.bots.ORDER_LEASH = xi.bots.ORDER_LEASH or 60
xi.bots.isCasting = function(b) return b.casting ~= nil end
xi.bots.partyMember = function(_, id) return all[id] end
local DUE = {} -- (2026-12-19) who was told that a Raise is on its way
xi.bots.raiseDue = function(fallen, seconds) DUE[fallen.name] = math.max(DUE[fallen.name] or 0, seconds) end
-- (2026-12-13) a request's answers are said through answer() (QUIET_CHATTER keeps them): the same record as chat()
local function record(b, _, text)
    said[#said + 1] = b.name .. ': ' .. text
end
assert(loadstring('local state, chat, talk, MELEE_STOP, tele, teleOk, answer = ...\n' .. source:sub(from, to)))(state, record,
    { onParty = function() talked = talked + 1 end }, 3, nil, false, record)

local you, mira, lina, sten
local function world()
    all, timers, casts, said, talked = {}, {}, {}, {}, 0
    now = now + 1000
    for k in pairs(state) do state[k] = nil end
    Q.pending, Q.waiting, Q.open, SQUAD_REQ.claims, SQUAD_REQ.lines = {}, {}, {}, {}, {}
    you = entity(1, 'Tester', 1)
    mira, lina, sten = entity(2, 'Mira', 1, 3), entity(3, 'Lina', 1, 5), entity(4, 'Sten', 1, 1)
    for _, b in ipairs({ mira, lina, sten }) do
        b.bot, state[b.id] = true, {}
    end
    for _, b in ipairs({ mira, lina }) do
        for _, id in pairs(IDS) do b.spells[id] = true end
    end
    you.party = { you, mira, lina, sten }
    for _, b in ipairs({ mira, lina, sten }) do b.party = you.party end
end
local function say(text) xi.bots.partyOrder(you, text) end
local function asked() local out = {} for _, c in ipairs(casts) do if not c.own then out[#out + 1] = c end end return out end
local function heard(part) for _, l in ipairs(said) do if l:find(part, 1, true) then return true end end return false end

-- ---------------------------------------------------------------- words
for _, line in ipairs({ 'invis', 'inv please', 'can you give me invis', 'Invisible' }) do
    world() say(line) run(6)
    check(#asked() == 1 and asked()[1].id == 136 and asked()[1].target == 'Tester', '"' .. line .. '": one Invisible on you')
end
for _, line in ipairs({ 'sneak and invis', 'sneak invis', 'stealth', 'invis and sneak me pls' }) do
    world() say(line) run(15)
    local c = asked()
    check(#c == 2 and c[1].who == c[2].who and c[1].id ~= c[2].id and you.effects[71] and you.effects[69], '"' .. line .. '": both, one caster')
    check(c[2] and c[2].at - c[1].at < 6, '"' .. line .. '": the second follows the pause, not the first one\'s recast')
end
for _, line in ipairs({ 'sneak', 'snk', 'sneaky' }) do
    world() you.effects[71] = true say(line) run(5)
    check(#casts == 0 and heard('you already have sneak') and not heard('you already has'), line .. ': second-person reply and no duplicate cast')
end
world() say('we should sneak past the undead') run(5)
check(#casts == 0 and talked == 1, 'conversation stays conversation')
world() say('cure') run(5)
check(asked()[1] and asked()[1].id == 3 and asked()[1].who == 'Mira', '"cure": the best tier, from the White Mage')
world() say('cure 2') run(5)
check(asked()[1] and asked()[1].id == 2, '"cure 2": that tier')
world() mira.mp, lina.mp = 30, 30 say('cure') run(5)
check(asked()[1] and asked()[1].id == 2, 'too little MP for the best tier: the next one')
world() you.hpp = 100 say('cure') run(5)
check(#casts == 0 and heard("you don't need cure"), 'not hurt: says so')
world() you.effects[33] = true say('haste') run(5)
check(#casts == 0 and heard('you already have haste'), 'already on: says so')
world() say('raise') run(5)
check(#casts == 0 and heard('nobody is down'), 'nobody down: says so')
world() sten.dead = true say('rez') run(5)
check(#asked() >= 1 and asked()[1].id == 12 and asked()[1].target == 'Sten', '"rez": the one who is down')
check(DUE.Sten == 20 and DUE.Mira == nil, '"rez": and it is told to wait for it')
world() say('blink') run(6)
check(mira.effects[36] and lina.effects[36] and not you.effects[36] and #asked() == 2, '"blink": each on itself')
world() say('Lina sneak') run(5)
check(asked()[1] and asked()[1].who == 'Lina', 'a named one is the one asked')
world() say('Sten sneak') run(5)
check(#casts == 0 and heard("Sten: don't have sneak"), 'a named one that cannot: says so')
world() you.vars.SQREQ_MORE_OFF = 1 say('invis') run(5)
check(#casts == 0, '!sqreq more off: the old words only')
world() you.vars.SQREQ_MORE_OFF = 1 say('sneak') run(5)
check(#asked() == 1, '... and those still work')
world() you.target = entity(9, 'Crab', 3) say('stone') run(5)
check(#asked() == 1 and asked()[1].target == 'Crab', 'an attack spell goes on your target')
world() say('Mira stone') run(5)
check(#casts == 0 and heard('no enemy targeted'), 'no target: says so')

-- ---------------------------------------------------------------- before the Gambits
world() mira.song, lina.song = true, true
say('sneak and invis') run(0.5)
check(#asked() == 1 and asked()[1].at - now < 0.5, 'the cast starts at once')
run(8)
local who = asked()[1].who
local between = 0
for _, c in ipairs(casts) do between = between + (c.own and c.who == who and 1 or 0) end
check(#asked() == 2 and between <= 1, 'no song of its own between the two')
for i, c in ipairs(casts) do if c.own and c.who == who then check(c.at > asked()[2].at, 'its song comes after both') end end
run(12)
check(all[who == 'Mira' and 2 or 3]:getLocalVar('GAMBIT_REQUEST_UNTIL') <= os.time(), 'then its own rules go on')

world() mira.song = true lina.spells = {} run(1)
check(mira.casting and mira.casting.id == 999, 'in the middle of a long song')
local ends = mira.casting.done
say('sneak') run(13)
check(asked()[1] and asked()[1].at >= ends and asked()[1].at < ends + 3.1, 'the song is finished, then the request, before the next song')
check(casts[2] and not casts[2].own and heard('right after this'), 'and it says it comes after this')

world() mira.song = true run(1) say('cure') run(3)
check(asked()[1] and asked()[1].who == 'Lina', 'a free one goes before a better one that is casting')
world() mira.song = true run(1) say('Mira cure') run(14)
check(asked()[1] and asked()[1].who == 'Mira', 'but the one you name is the one asked')

world() say('sneak') say('sneak') run(1) say('snk') run(10)
check(#asked() == 1, 'the same thing asked three times: one cast')
world() mira.fizzles, lina.spells = 1, {} say('haste') run(12)
check(#asked() == 2 and you.effects[33], 'an interrupted one is cast again')
world() mira.fizzles, lina.spells = 99, {} say('haste') run(40)
check(#asked() == 3 and heard("couldn't get haste off"), 'three casts that did not land: it gives up and says so')
check(mira:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0 and state[2].requestBusy == nil, 'and is free again')
world() mira.recast['1:57'], lina.spells = now + 500, {} say('haste') run(25)
check(#casts == 0 and heard('not ready yet') and mira:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0, 'a long recast: says so, and does not stand waiting')
world() mira.song, lina.spells = true, {} say('protectra') run(15)
check(asked()[1] and asked()[1].id == 125 and not casts[1].own, 'a spell around its caster goes first too')

-- ---------------------------------------------------------------- abilities
world() mira.song = true run(1)
ends = mira.casting.done
say('Mira 2hr') run(1)
check(#mira.used == 0, 'a two-hour asked in the middle of a cast waits')
mira.casting.done = now + 2 run(6)
check(#mira.used == 1 and mira.used[1].id == 18, 'and is used once, right after it')
check(not heard("can't do that"), 'with no refusal')
world() mira.song = true run(1) mira.casting.done = now + 15 say('Mira 2hr') run(19)
check(#mira.used == 1 and heard('right after this'), 'a cast of 15 s is waited out too')
for i, c in ipairs(casts) do if i > 1 then check(c.at > mira.used[1].at, 'before its next song') end end
world() mira.song = true say('Mira cure') say('Mira 2hr') run(9)
local early = false
for _, c in ipairs(casts) do early = early or (c.own and c.at < math.max(asked()[1].at, mira.used[1] and mira.used[1].at or 1e9)) end
check(#mira.used == 1 and #asked() == 1 and not early, 'a spell and a two-hour asked together: both before its own rules')
world() say('2 hour') run(3)
check(#mira.used == 1, '"2 hour" is the two-hour')
for _, line in ipairs({ '2hr', '2 hr', '2-hour', '2hour', 'two hour', 'Two Hours', '2 hours', '2hours', '2hrs', '2 hrs', 'two hrs', 'two-hour', 'twohour', '2h',
                        'two hour ability', '2hr ability', 'Mira two hours', 'use your 2 hour please' }) do
    world() say(line) run(3)
    check(#mira.used == (line:find('your') and 0 or 1), '"' .. line .. '" (Discord blitz)')
end
for _, line in ipairs({ 'give me 2 hours', 'i need two hours', 'back in 2 hours', '2 hours left', 'two hours ago', 'we have 2hrs' }) do
    world() say(line) run(3)
    check(#mira.used == 0, '"' .. line .. '" is a time: talk')
end
world() say('all 2hr') run(3)
check(#mira.used == 1 and #sten.used == 1 and sten.used[1].id == 16, '"all 2hr": everyone who can')
world() sten.fights = you say('provoke') run(3)
check(#sten.used == 1, '"provoke"')

-- ---------------------------------------------------------------- the review of 2026-12-12
world() lina.job, sten.fights = 1, you say('provoke') run(3)
check(#sten.used == 1 and #lina.used == 0, '"provoke": the one that fights, not the first one')
world() sten.fights, lina.job, lina.fights, lina.casting = you, 1, you, { id = 999, target = lina, done = now + 30 } say('provoke') run(3)
check(#sten.used == 1 and #lina.used == 0, 'a free one before one that is busy')
world() sten.fights, lina.job, lina.fights, lina.amnesia = you, 1, you, true say('provoke') run(14)
check((lina.tries or 0) > 1 and #sten.used == 1, 'one the server refuses: the next one is asked')
world() sten.fights, sten.amnesia = you, true say('Sten provoke') run(14)
check(heard("can't do that right now") and sten:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0, 'refused a tick later (Amnesia, too far): says so and lets go')

local drop = Q.drop
local function zone(b) -- (bots.lua startBrain: a new object, the old one's timers are gone)
    for i = #timers, 1, -1 do if timers[i].who == b then table.remove(timers, i) end end
    b.casting, b.vars, b.ability = nil, {}, 0
    local st = state[b.id]
    st.requestBusy, st.requestNext, st.requestUntil = nil, nil, nil
    drop(b.id)
end
world() lina.spells = {} say('sneak and invis') run(1) zone(mira) casts = {} say('sneak and invis') run(15)
check(#asked() == 2 and you.effects[71] and you.effects[69], 'it changed area in the middle: asked again, it does both at once')
world() mira.casting = { id = 999, target = mira, done = now + 50 } say('Mira 2hr') run(1) zone(mira)
say('Mira cure') run(6)
check(mira:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0, 'and nothing that was lost keeps its own rules waiting')
check(source:find('requestBusy, st.requestNext, st.requestUntil = nil, nil, nil', 1, true) ~= nil and source:find('xi.v2.requests.drop(bot:getID())', 1, true) ~= nil,
    'bots.lua does so when its brain starts')

world() mira.silenced, lina.spells = true, {} say('protectra') run(12)
check(#casts == 0 and heard("couldn't get protectra off") and mira:getLocalVar('GAMBIT_REQUEST_UNTIL') <= os.time() and state[2].requestBusy == nil,
    'Protectra while silenced: says so within 12 s and lets go')
world() mira.song, lina.spells = true, {} run(1) say('protectra') mira.mp = 5 run(15)
check(heard('out of mp'), 'out of MP when its turn comes: says so')
-- (2026-12-23, Discord Sethy "Low MP Manafont (Manual Cast)") under Manafont a spell is free: no MP is no reason to refuse
EFF.MANAFONT = 47
world() lina.spells = {} mira.mp = 0 mira.effects[47] = true say('protectra') run(15)
check(#casts > 0 and not heard('out of mp') and not heard('not enough mp'), 'no MP under Manafont: Protectra is cast')
world() lina.spells = {} mira.mp = 0 say('protectra') run(15)
check(#casts == 0 and heard('not enough mp'), 'no MP without it: still refused')

world() say('for 1 hour') say('1 hour') run(3)
check(#mira.used == 0 and #sten.used == 0, '"1 hour" is no two-hour')
world() say('for 2 hours') run(3)
check(#mira.used == 0, '"for 2 hours" neither')
world() lina.job = 6 say('sneak attack') run(4)
check(#casts == 0 and #lina.used == 1 and lina.used[1].id == 44, '"sneak attack": the ability, not Sneak')
world() say('sneak me') run(1)
check(SQUAD_REQ.taken(you, 137, you), 'a Classic mate that waited to cast the same finds it taken')
run(5)
check(not SQUAD_REQ.taken(you, 137, you), 'and may be asked again when it is done')

local gave = nil
local plainMob = GetMobByID
GetMobByID = function(_, instance) gave = instance end
Q.mob({ getInstance = function() return 'arena' end }, 5)
check(gave == 'arena', 'a monster in an instance is looked for there')
GetMobByID = plainMob
world() mira.song = true run(1) mira.casting.done = now + 100 say('Mira 2hr') run(62)
check(#mira.used == 0 and heard("can't do that right now") and mira:getLocalVar('GAMBIT_REQUEST_UNTIL') <= os.time(), 'never free: says so, and lets go')

-- ---------------------------------------------------------------- one reading of a line (custom/v2/words.lua; Discord Crea: "/p dispel <t>")
local crab, ouryu, rat
local function fight()
    world()
    ouryu, crab, rat = entity(9, 'Ouryu', 3), entity(10, 'Tiny_Crab', 3), entity(11, 'Wild_Rat', 3)
    you.target, sten.fights, mira.foes, you.near = ouryu, ouryu, { crab, ouryu }, { ouryu, crab, rat }
    sten.foes, attacks = {}, {}
end
local function one(line, id, on, who)
    fight() say(line) run(6)
    local c = asked()
    check(#c == 1 and c[1].id == id and c[1].target == on and (who == nil or c[1].who == who), '"' .. line .. '": one cast, on ' .. on)
end
for _, line in ipairs({ 'dispel', 'dispel Ouryu', 'dispel on Ouryu!', 'dispel it', 'Dispel him please', 'can you dispel', 'i need dispel', 'hey dispel that now' }) do
    one(line, 260, 'Ouryu')
end
one('Lina dispel Ouryu', 260, 'Ouryu', 'Lina')
one('Lina can you dispel it', 260, 'Ouryu', 'Lina')
one('dispel Tiny Crab', 260, 'Tiny_Crab')
one('dispel crab', 260, 'Tiny_Crab')
one('sleep 2', 259, 'Ouryu')
one('sleep 2 crab', 259, 'Tiny_Crab')
one('sleep 1', 253, 'Ouryu')
one('stone', 159, 'Ouryu')

-- Copycat: a named mage may Sleep the party member controlled by Osschaart, never an ordinary ally.
do
    local oldMob, oldCast, oldKind = GetMobByID, BotCast, SquadSpellKind
    local queries = 0
    xi.allegiance, EFF.CHARM_I, IDS.SLEEPGA = { PLAYER = 1, MOB = 0 }, 14, 273
    SquadSpellKind = function(id) return id == 273 and 'enemy' or oldKind(id) end
    GetMobByID = function(id)
        if id == sten.id then
            queries = queries + 1
            return ouryu -- a mob with the same low slot in an instance must never receive this order
        end
        return oldMob(id)
    end
    local function charmed()
        fight()
        queries = 0
        for _, who in ipairs(you.party) do
            who.getAllegiance = function(self) return self.side or 1 end
            who.isCharmed = function(self) return self.charmed == true end
        end
        sten.side, sten.charmed, sten.effects[14] = 0, true, true
    end

    for _, line in ipairs({ 'Lina sleep Sten', 'Lina sleep2 on Sten' }) do
        charmed() say(line) run(6)
        local c = asked()
        check(#c == 1 and c[1].who == 'Lina' and c[1].target == 'Sten' and c[1].id == (line:find('2') and 259 or 253), line)
        check(queries == 0, 'the charmed member is resolved through the party, not a monster slot')
    end
    for _, line in ipairs({ 'Lina stone Sten', 'Lina dispel Sten', 'Lina sleepga Sten', 'Lina provoke Sten',
                            'Lina attack Sten', 'Lina sleep me', 'all sleep Sten' }) do
        charmed() say(line) run(5)
        check(#casts == 0 and #attacks == 0 and #lina.used == 0 and heard('goes on an enemy'), line .. ' still refused')
    end
    for label, change in pairs({
        friendly = function() sten.side = 1 end,
        expired = function() sten.effects[14] = nil end,
        uncontrolled = function() sten.charmed = false end,
        fallen = function() sten.dead = true end,
        hostileCaster = function() lina.side = 0 end,
    }) do
        charmed() change() say('Lina sleep Sten') run(5)
        check(#casts == 0 and heard('goes on an enemy'), label .. ' is refused')
    end
    -- Stand in for the native enemy check when a queued cast is sent after Charm wore off.
    BotCast = function(id, spellId, target)
        if target:getAllegiance() == all[id]:getAllegiance() then return false end
        return oldCast(id, spellId, target)
    end
    charmed() lina.recast['1:253'] = now + 2
    say('Lina sleep Sten') run(1)
    sten.side, sten.charmed, sten.effects[14] = 1, false, nil
    run(12)
    check(#asked() == 0 and queries == 0, 'late Sleep cannot land on a friendly member or redirect to a monster')
    all[sten.id] = nil
    check(Q.mob(lina, sten.id) == nil and queries == 1, 'a departed member cannot alias another entity with the same slot')
    GetMobByID, BotCast, SquadSpellKind = oldMob, oldCast, oldKind
    xi.allegiance, EFF.CHARM_I, IDS.SLEEPGA = nil, nil, nil
end

-- short forms (Discord Dexee)
one('c1', 1, 'Tester')
one('C2 please', 2, 'Tester')
one('Lina c3 Sten', 3, 'Sten', 'Lina')
one('cure2 me', 2, 'Tester')
one('sleep2', 259, 'Ouryu')
for _, line in ipairs({ 'sneak/invis', 'Sneak / Invis pls' }) do
    fight() say(line) run(15)
    check(#asked() == 2 and you.effects[71] and you.effects[69], '"' .. line .. '": both')
end

-- talk stays talk: no cast, no order, and the bots may talk back
for _, line in ipairs({ 'sleep well everyone', 'slow down', 'go slow', 'dispel was late', 'stone is the best spell', 'nice dispel', 'dont dispel yet',
    'i need to sleep', 'we will sleep now', 'stop using dispel', 'can we stop', 'stay safe', 'attack of the clones', 'follow the quest', 'on stone',
    'dispel 2 times', 'Prishe', 'provoke is on recast', 'haste was good', 'ready?', 'c u', 'c4 is a bomb', 'vitamin c2' }) do
    fight() say(line) run(6)
    check(#casts == 0 and #sten.used == 0 and #attacks == 0 and #said == 0 and talked == 1, '"' .. line .. '": talk')
end

-- a request that cannot be done is answered
for line, answer in pairs({ ['haste Stne'] = 'did you mean Sten', ['sneak Ouryu'] = "sneak doesn't go on an enemy", ['cure Ouryu'] = "cure doesn't go on an enemy",
    ['dispel Sten'] = 'dispel goes on an enemy, not on Sten', ['sleep me'] = 'not on you', ['dispel Wild Rat'] = "wild rat isn't fighting us",
    ['dispel 2'] = 'there is no dispel 2', ['dispel Ouryuu'] = 'did you mean Ouryu', ['haste it'] = 'haste on who', ['provoke Sten'] = 'provoke goes on an enemy',
    ['follow Sten'] = 'i only follow you' }) do
    fight() say(line) run(6)
    check(#casts == 0 and #sten.used == 0 and #said == 1 and heard(answer) and talked == 0, '"' .. line .. '": says why not, once')
end
world() say('dispel') run(3)
check(#casts == 0 and #said == 1 and heard('no enemy targeted'), 'nothing to dispel: says so, also when nobody was named')
world() say('attack') run(3)
check(#said == 1 and heard('no enemy targeted'), '"attack" with no enemy: says so, not "on it"')
fight() you.target = nil say('dispel') run(6)
check(asked()[1] and asked()[1].target == 'Ouryu', 'you target nothing: what the bots fight')
fight() mira.spells, lina.spells = {}, {} say('dispel') run(3)
check(#said == 1 and heard("don't have dispel"), 'nobody has it: one of them says so')
fight() sten.job = 3 say('provoke') run(3)
check(#said == 1 and heard('none of us can do provoke'), 'nobody can provoke: one of them says so')

-- "cure him": the member you target, with the best tier
fight() you.target = sten say('cure him') run(6)
check(#asked() == 1 and asked()[1].id == 3 and asked()[1].target == 'Sten', '"cure him": the member you target')

-- all
fight() say('all stone') run(6)
check(#asked() == 2 and asked()[1].who ~= asked()[2].who and asked()[1].target == 'Ouryu' and asked()[2].target == 'Ouryu' and #said == 1, '"all stone": both mages, one voice')
fight() say('all dispel crab') run(6)
check(#asked() == 2 and asked()[2].target == 'Tiny_Crab', '"all dispel crab"')

-- (2026-12-16, Discord blitz) everyone, everybody, every1, party, us: the same as "all"
for _, line in ipairs({ 'everyone stone', 'Everybody stone', 'every1 stone', 'party stone', 'us stone', 'can everyone stone please' }) do
    fight() say(line) run(6)
    check(#asked() == 2 and asked()[1].who ~= asked()[2].who and asked()[1].target == 'Ouryu' and #said == 1, '"' .. line .. '": both mages, one voice')
end
fight() say('everyone dispel crab') run(6)
check(#asked() == 2 and asked()[2].target == 'Tiny_Crab', '"everyone dispel crab"')
world() say('everyone 2hr') run(3)
check(#mira.used == 1 and #sten.used == 1, '"everyone 2hr": everyone who can')
fight() say('everybody stop') run(3)
check(sten:getLocalVar('SQUAD_FIGHT_ON_HOLD') > os.time() + 20, '"everybody stop": the order "stop", as "all stop"')
for _, line in ipairs({ 'everyone ready?', 'everyone ready now', 'everybody focus', 'party time', 'us too', 'everyone hello', 'everyone stone is fun',
    'Mira everyone stone', 'everyone Mira stone' }) do
    fight() say(line) run(6)
    check(#casts == 0 and #sten.used == 0 and #attacks == 0 and #said == 0 and talked == 1, '"' .. line .. '": talk')
end

-- abilities on a target
for line, on in pairs({ ['provoke'] = 'Ouryu', ['provoke it'] = 'Ouryu', ['provoke Ouryu'] = 'Ouryu', ['Sten provoke crab please'] = 'Tiny_Crab' }) do
    fight() say(line) run(4)
    check(#sten.used == 1 and sten.used[1].id == 35 and sten.used[1].on == on, '"' .. line .. '": Provoke on ' .. on)
end
fight() you.target, sten.fights = crab, ouryu say('provoke') run(4)
check(#sten.used == 1 and sten.used[1].on == 'Ouryu', '"provoke": what it fights goes before what you target')
fight() you.target, sten.fights = crab, ouryu say('provoke it') run(4)
check(#sten.used == 1 and sten.used[1].on == 'Tiny_Crab', '"provoke it": what you target')
fight() sten.fights = nil say('provoke') run(4)
check(#sten.used == 1 and sten.used[1].on == 'Ouryu', 'it fights nothing: what you target')

-- orders
fight() say('attack') run(3)
check(#attacks == 3 and attacks[1] == 'Mira>Ouryu', '"attack": all, on your target')
fight() say('Sten attack crab') run(3)
check(#attacks == 1 and attacks[1] == 'Sten>Tiny_Crab', '"Sten attack crab": only that one, on that monster')
-- (2026-12-21, Discord mark devlin: the map server crashed) not one that is down or on its way to another zone
fight() lina.dead, sten.zone = true, 2 say('attack') run(3)
check(#attacks == 1 and attacks[1] == 'Mira>Ouryu', '"attack": not to a fallen member or one in another zone')
check(state[sten.id].order ~= nil and state[lina.id].order ~= nil, '... which keep the order for when they are back')
fight() say('Mira stay here') run(3)
check(state[2].mode == 'stay' and state[3].mode == nil, '"Mira stay here": only that one')
fight() say('follow me please') run(3)
check(state[2].mode == 'follow' and state[4].mode == 'follow', '"follow me please"')
fight() say('stop attacking') run(3)
check(sten:getLocalVar('SQUAD_FIGHT_ON_HOLD') > os.time() + 20, '"stop attacking": Defend the party does not send it back at once')
say('attack')
check(sten:getLocalVar('SQUAD_FIGHT_ON_HOLD') == 0, 'and "attack" ends that')

-- (alliances, 2026-12-14, the owner: the later call wins) "attack" after "hold", "hold melee" or "hold magic" ends that hold for
-- the members the attack reached; the hold itself is alliance.lua's (a stand-in here)
do
    local cleared = {}
    local keptAlliance = xi.alliance
    -- (2026-12-17) the attack marks the monster their holds are lifted for, and the alliance writes it at once (alliance.lua A.liftOf)
    xi.alliance = { calls = { line = function() return false end, party = function() return nil end }, refresh = function(_, members)
        for _, member in ipairs(members) do cleared[#cleared + 1] = string.format('%s:%s', member.name, state[member.id].lift == state[member.id].order and 'lift' or 'none') end
    end }
    fight() say('Sten attack crab') run(3)
    check(#cleared == 1 and cleared[1] == 'Sten:lift', '"Sten attack crab" lifts Sten\'s hold (and nobody else\'s)')
    cleared = {}
    fight() say('attack') run(3)
    check(#cleared == 3, '"attack" lifts the hold of everyone it reached')
    cleared = {}
    fight() say('follow') run(3)
    check(#cleared == 0, '"follow" ends no hold')

    -- (2026-12-17, review) with plans "stop" for everyone ends a !squad attack as well
    local everyone, on = true, true
    local calls = xi.alliance.calls
    calls.forEveryone, calls.plansOn, calls.plansFor = function() return everyone end, function() return on end, function() return on end
    fight()
    you:setLocalVar('SQUAD_ATTACK_TARGET', 7)
    say('stop') run(3)
    check(you:getLocalVar('SQUAD_ATTACK_TARGET') == 0 and state[sten.id].stopped ~= nil, '"stop" ends your !squad attack, and they are stopped')
    fight()
    you:setLocalVar('SQUAD_ATTACK_TARGET', 7)
    everyone = false
    say('stop') run(3)
    check(you:getLocalVar('SQUAD_ATTACK_TARGET') == 7 and state[sten.id].stopped ~= nil, 'a stop for some: what a Classic mate was sent at stands')
    everyone, on = true, false
    fight()
    you:setLocalVar('SQUAD_ATTACK_TARGET', 7)
    say('stop') run(3)
    check(you:getLocalVar('SQUAD_ATTACK_TARGET') == 7 and state[sten.id].stopped == nil, 'without plans: as before')
    xi.alliance = keptAlliance
end

-- (2026-12-14, Discord Jaymz) "steal": it walks to the monster, and says why when it cannot
local plainFollow, plainStop = BotFollow, BotStop
local function thief(dist) fight() sten.fights = nil lina.job, lina.dist, lina.follows = 6, dist, nil end
BotFollow = function(id, target, stop) all[id].follows = { target.name, stop } end
BotStop = function(id) all[id].follows = nil end
local function walk(seconds) for _ = 1, seconds do run(1) if lina.follows then lina.dist = math.max(lina.follows[2], lina.dist - 5) end end end
for _, line in ipairs({ 'steal', 'steal Ouryu', 'Lina steal' }) do
    thief(2) say(line) walk(3)
    check(#lina.used == 1 and lina.used[1].on == 'Ouryu' and lina.follows == nil, '"' .. line .. '" beside it: at once')
    thief(20) say(line) walk(2)
    check(#lina.used == 0 and lina.follows and lina.follows[1] == 'Ouryu' and state[3].requestWalk > os.time(), '"' .. line .. '" 20 yalms away: it walks there')
    walk(6)
    check(#lina.used == 1 and lina.used[1].on == 'Ouryu', '"' .. line .. '": and steals when it is there')
    walk(6)
    check(state[3].requestWalk == nil and state[3].requestUntil <= os.time() and lina:getLocalVar('GAMBIT_REQUEST_UNTIL') <= os.time(), 'then its own things again')
end
thief(20) say('steal') run(28)
check(#lina.used == 0 and heard("can't get to it") and state[3].requestWalk <= os.time(), 'no way there: says so, and lets go')
thief(20) state[3].mode = 'stay' say('steal') run(10)
check(#lina.used == 0 and lina.follows == nil and heard('you told me to stay'), 'told to stay: it stays, and says so')
thief(2) lina.recast['2:41'] = now + 100 say('steal') run(3)
check(#lina.used == 0 and #said == 1 and heard("steal isn't ready yet"), 'on recast: says so')
thief(2) you.target = nil say('steal') run(3)
check(#lina.used == 0 and #said == 1 and heard('no enemy targeted'), 'nothing to steal from: says so')
-- An incoming hit can precede the leader and the thief selecting a target.
do
    local function incoming(distance)
        thief(distance)
        you.target = nil
        ouryu.fights = mira
        function you:hasClaim(mob) return not mob.foreign end
    end

    incoming(20) say('steal') walk(2)
    check(lina.follows and lina.follows[1] == 'Ouryu', 'approaches the only attacker without a cursor target')
    walk(6)
    check(#lina.used == 1 and lina.used[1].on == 'Ouryu', 'steals exactly once from the attacker')
    incoming(2) say('Lina steal') run(3)
    check(#lina.used == 1 and lina.used[1].on == 'Ouryu', 'an addressed Steal uses the attacker')
    incoming(2) crab.fights = mira say('steal') run(3)
    check(#lina.used == 0 and heard('no enemy targeted'), 'two attackers require a target')
    incoming(2) crab.fights = mira say('steal Tiny Crab') run(3)
    check(#lina.used == 1 and lina.used[1].on == 'Tiny_Crab', 'an explicit target still wins')
    incoming(2) ouryu.effects[xi.effect.SLEEP_I] = true say('steal') run(3)
    check(#lina.used == 0, 'never guesses a sleeping target')
    incoming(2) ouryu.foreign = true say('steal') run(3)
    check(#lina.used == 0 and heard('no enemy targeted'), 'never guesses a foreign or unclaimed enemy')
    incoming(20) say('steal') walk(2)
    ouryu.foreign = true
    walk(10)
    check(#lina.used == 0, 'claim loss cancels the walk before any ability')
    check(not lina.follows and not state[3].requestWalk, 'claim loss also stops the approach')
    for _, change in ipairs({ 'claim', 'sleep', 'second', 'party', 'zone' }) do
        incoming(20)
        local oldMember = xi.bots.partyMember
        say('Lina steal')
        walk(1)
        if change == 'claim' then
            ouryu.foreign = true
        elseif change == 'sleep' then
            ouryu.effects[xi.effect.SLEEP_II] = true
        elseif change == 'second' then
            crab.fights = mira
        elseif change == 'party' then
            xi.bots.partyMember = function() return nil end
        else
            lina.zone = 2
        end

        walk(1)
        check(not lina.follows and not state[3].requestWalk and lina:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0,
            change .. ': a cancelled guess stops walking and releases its rules immediately')
        xi.bots.partyMember = oldMember
        ouryu.foreign, ouryu.effects[xi.effect.SLEEP_II], crab.fights, lina.zone = nil, nil, nil, nil
        walk(10)
        check(#lina.used == 0, change .. ': an old order cannot revive after the target is eligible again')
    end
    incoming(20)
    say('Lina steal')
    run(1)
    say('Lina steal Tiny Crab')
    ouryu.foreign = true
    run(1)
    check(lina.follows and lina.follows[1] == 'Tiny_Crab' and lina:getLocalVar('GAMBIT_REQUEST_UNTIL') > os.time(),
        'a cancelled inference leaves a newer named order in control')
    walk(8)
    check(#lina.used == 1 and lina.used[1].on == 'Tiny_Crab', 'only the newer named order goes through')
    incoming(2) ouryu.untargetable = true say('steal') run(3)
    check(#lina.used == 0, 'never guesses an untargetable enemy')
    incoming(2) ouryu.zone = 2 say('steal') run(3)
    check(#lina.used == 0, 'never searches a different zone')
    incoming(2) you.dist = 55 say('steal') run(3)
    check(#lina.used == 0, 'does not exceed request range')
    incoming(20) say('steal') walk(2)
    ouryu.fights, crab.fights = nil, mira
    walk(10)
    check(#lina.used == 0, 'does not transfer a pending Steal to another attacker')
    incoming(20) state[3].mode = 'stay' say('steal') run(5)
    check(#lina.used == 0 and lina.follows == nil, 'inferred target obeys Stay')
    incoming(2) say('stone') run(3)
    check(#asked() == 0, 'no automatic spell target')
end

-- A Steal walk has already picked its enemy. A change of the thief's
-- normal combat target must not send the order to another monster.
do
    thief(20)
    say('Lina steal')
    walk(1)
    lina.fights = crab
    walk(7)
    check(#lina.used == 1 and lina.used[1].on == 'Ouryu', 'a cursor Steal stays on the monster it walked to')
    thief(2)
    lina.fights = crab
    say('Lina steal')
    walk(3)
    check(#lina.used == 1 and lina.used[1].on == 'Tiny_Crab', 'a thief already fighting still prefers its own target')

    for _, change in ipairs({ 'party', 'zone', 'enemy zone', 'death', 'hidden' }) do
        thief(20)
        local oldMember = xi.bots.partyMember
        say('Lina steal Ouryu')
        walk(1)
        if change == 'party' then
            xi.bots.partyMember = function() return nil end
        elseif change == 'zone' then
            you.zone = 2
        elseif change == 'enemy zone' then
            ouryu.zone = 2
        elseif change == 'death' then
            ouryu.dead = true
        else
            ouryu.untargetable = true
        end
        walk(1)
        check(not lina.follows and not state[3].requestWalk and lina:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0,
            change .. ': a named Steal stops walking on cancellation')
        xi.bots.partyMember, you.zone, ouryu.zone, ouryu.dead, ouryu.untargetable = oldMember, nil, nil, nil, nil
        walk(8)
        check(#lina.used == 0, change .. ': the named order is gone on return')
    end
end

-- The master orders Poison Nails from 20 yalms. Its short hit range belongs to Carbuncle.
thief(17) lina.job = 15 say('Lina poison nails') run(3)
check(#lina.used == 1 and lina.used[1].on == 'Ouryu' and lina.follows == nil, 'the Summoner orders a pact from casting distance')
thief(26) lina.job = 15 say('Lina poison nails') run(1)
check(#lina.used == 0 and lina.follows and lina.follows[2] == 20, 'outside command range the Summoner walks just into range')
walk(5)
check(#lina.used == 1 and lina.used[1].on == 'Ouryu' and lina.dist == 21, 'issues the command at the edge including both hitboxes')
thief(26) lina.job = 15 state[3].mode = 'stay' say('Lina poison nails') run(10)
check(#lina.used == 0 and lina.follows == nil and heard('you told me to stay'), 'the command still respects Stay')
BotFollow, BotStop = plainFollow, plainStop

do
    local saved = petsMod
    petsMod = { orderAvatar = function(b, index) b.orders, b.which = (b.orders or 0) + 1, index return true end }
    world()
    for _, b in ipairs({ mira, lina }) do
        b.job = 15
        b:setLocalVar('GAMBIT_LEADER', you:getID())
    end
    say('all carbuncle') run(10)
    check(mira.orders == 1 and lina.orders == 1 and lina.which == 1 and #casts == 0, 'all Carbuncle orders each Summoner once')
    say('Lina carbuncle') run(10)
    check(mira.orders == 1 and lina.orders == 2, 'a named avatar order only reaches the named Summoner')
    startCast(lina, 1, lina, 3, true)
    say('Lina carbuncle') run(1)
    lina:setLocalVar('GAMBIT_LEADER', 55)
    run(8)
    check(lina.orders == 2, 'a deferred order is cancelled on change of leader')
    petsMod = saved
end

-- (2026-12-15, Discord tealeah) "food": as with a Classic squad mate, they eat now, in or out of a fight, once they are free
EFF.FOOD = 251
local ate = {}
package.loaded['modules/custom/lua/bots_party'] = {
    mealFor = function(b) return (b.meal and not b.effects[251]) and { slot = 1 } or nil end,
    eat = function(b) if b.casting or not b.meal or b.effects[251] then return false end b.effects[251] = true ate[#ate + 1] = b.name return true end,
}
local function fed(...) local want = { ... } table.sort(ate) return table.concat(ate, ',') == table.concat(want, ',') end
world() ate = {} mira.meal, lina.meal = true, true say('food') run(3)
check(fed('Lina', 'Mira') and #casts == 0, '"food": each one with food eats, out of a fight too')
world() ate = {} mira.meal, lina.meal = true, true say('Lina eat') run(3)
check(fed('Lina'), '"Lina eat": only the one named')
world() ate = {} mira.meal = true mira.casting = { id = 1, target = mira, done = now + 2 } say('food') run(4)
check(fed('Mira'), 'one casting: eats once the cast is over')
world() ate = {} say('food') run(3)
check(#ate == 0 and heard('no food to eat on me'), 'no food at all: says so')
world() ate = {} for _, b in ipairs({ mira, lina, sten }) do b.effects[251] = true end say('food') run(3)
check(#ate == 0 and heard('we ate already'), 'all fed already: says so')
package.loaded['modules/custom/lua/bots_party'] = nil

-- (2026-12-15, Discord "WS commands in party chat"; the owner) a weapon skill by name: it waits for 1000 TP, its own wait with it
xi.weaponskill = { FAST_BLADE = 32, BURNING_BLADE = 33, RAGING_AXE = 65, STARLIGHT = 163 }
GetSquadWeaponSkillIds = function(b) return b.wsList or {} end
BotWeaponSkill = function(id, ws, target)
    local e = all[id]
    if (e.tp or 0) >= 1000 and not e.casting and now >= e.pause and not e.refusesWs then
        e.ws = e.ws or {}
        e.ws[#e.ws + 1] = { id = ws, on = target and target.name, tp = math.floor(e.tp) }
        e.tp = 0
    end

    return true
end
local function blade(...) -- (names: fight() makes the bots anew)
    fight()
    local by = { Mira = mira, Lina = lina, Sten = sten }
    for _, name in ipairs({ ... }) do local b = by[name] b.wsList, b.dist, b.ws, b.tp = { { id = 32, name = 'Fast_Blade' } }, 2, {}, 0 end
end
local function used(b) return b.ws and #b.ws or 0 end
local function var(b) return b:getLocalVar('SQUAD_WS_ASKED_UNTIL') end

blade('Sten') sten.tp = 1500 say('Sten fast blade') run(2)
check(used(sten) == 1 and sten.ws[1].id == 32 and sten.ws[1].on == 'Ouryu' and heard('Sten: ok') and var(sten) == 0, '"Sten fast blade" with 1500 TP: at once, on what it fights')
blade('Sten') sten.tp, sten.tpRate, sten.ownWs = 400, 100, true say('Sten fast blade') run(3)
check(used(sten) == 0 and heard('fast blade at 1000 tp') and var(sten) > os.time(), 'with 400 TP: it says it waits for 1000, and its own weapon skills wait')
run(6)
check(used(sten) == 1 and sten.ws[1].tp >= 1000 and (sten.ownUsed or 0) == 0, 'at 1000 TP: the one you asked for, not its own')
run(1)
check(var(sten) == 0, 'then its own weapon skills again')
run(12)
check((sten.ownUsed or 0) >= 1, 'and it uses them as before')
blade('Lina', 'Sten') lina.tp, sten.tp = 1200, 300 say('fast blade') run(2)
check(used(lina) == 1 and used(sten) == 0, '"fast blade": the one with 1000 TP')
blade('Lina', 'Sten') lina.tp, sten.tp, lina.fights = 300, 500, nil say('fast blade') run(1)
check(heard('Sten: ok, fast blade at 1000 tp') and not heard('Lina'), 'none with 1000 TP: one that fights, then the most TP')
blade('Lina', 'Sten') lina.fights, lina.tp, sten.tp = ouryu, 1100, 1100 say('all fast blade') run(2)
check(used(lina) == 1 and used(sten) == 1, '"all fast blade": each one that can')
blade('Sten') sten.tp = 1500 say('Sten fast blade crab') run(2)
check(used(sten) == 1 and sten.ws[1].on == 'Tiny_Crab', '"Sten fast blade crab": on the monster you named')
blade('Sten') say('Mira fast blade') run(3)
check(#said == 1 and heard("Mira: i can't use fast blade"), 'a mate that cannot use it: says so')
blade() say('fast blade') run(3)
check(#said == 1 and heard('none of us can use fast blade'), 'nobody can: one says so')
blade('Sten') sten.fights, you.target = nil, nil say('Sten fast blade') run(3)
check(used(sten) == 0 and heard('no enemy targeted'), 'nothing to use it on: says so')
blade('Sten') say('Sten fast blade') run(Q.WS_WAIT + 2)
check(used(sten) == 0 and heard('never got to 1000 tp for fast blade') and var(sten) == 0, 'no 1000 TP in time: says so, and lets go')
blade('Sten') sten.tp, sten.tpRate = 500, 100 say('Sten fast blade') run(2) ouryu.dead = true sten.fights = nil run(8)
check(used(sten) == 0 and #said == 1 and var(sten) == 0, 'the enemy is gone: it stops without a word')
blade('Sten') sten.tp, sten.refusesWs = 1500, true say('Sten fast blade') run(Q.TRY_SECS + 3)
check(used(sten) == 0 and heard("can't do fast blade right now") and var(sten) == 0, 'the server refuses it: tried a while, then says so')
do
    local plain = BotFollow
    BotFollow = function(id, target) all[id].follows = target.name end
    blade('Sten') sten.tp, sten.dist = 1500, 20 say('Sten fast blade') run(2)
    check(used(sten) == 0 and sten.follows == 'Ouryu', 'out of reach: it walks to the monster')
    sten.dist = 2 run(2)
    check(used(sten) == 1, 'and uses it there')
    BotFollow = plain
end
blade('Sten') sten.wsList, sten.tp = { { id = 163 } }, 1200 say('Sten starlight') run(2)
check(used(sten) == 1 and sten.ws[1].on == 'Sten', '"Sten starlight": on itself')
blade('Sten') sten.wsList, sten.tp = { { id = 163 } }, 1200 say('Sten starlight Ouryu') run(2)
check(used(sten) == 0 and heard('starlight goes on myself'), '"Sten starlight Ouryu": says it goes on itself')
for _, line in ipairs({ 'nice fast blade', 'fast blade was late', 'i love raging axe' }) do
    blade('Sten') sten.tp = 1500 say(line) run(3)
    check(used(sten) == 0 and #said == 0 and talked == 1, '"' .. line .. '": talk')
end
blade('Sten') sten.tp = 1500 sten.casting = { id = 1, target = sten, done = now + 2 } say('Sten fast blade') run(1)
check(used(sten) == 0 and heard('ok, right after this'), 'in a cast: right after it')
run(5)
check(used(sten) == 1, 'and then it does')

for _, line in ipairs(xi.v2.words.LIST) do check(#line <= 170, 'a line of !squad words is not too long: ' .. line) end

-- (2026-12-16, Discord blitz) the camp's top-up (squad.lua SQUAD_CAMPX.topUp): a body that rests is cured by a body's healer, up to
-- the camp's Ready HP, quietly; nothing here is a Classic mate (SQUAD_LOGIC is not loaded: R.pre takes nothing)
do
    local sq = assert(io.open(ROOT .. '/modules/custom/lua/squad.lua', 'rb'))
    local squad = sq:read('*a'):gsub('\r\n', '\n')
    sq:close()
    local a = assert(squad:find('SQUAD_CAMPX.READY_HP = CAMP_READY_HP', 1, true))
    local b = assert(squad:find('-- B1: the monsters fighting the party', a, true))
    SQUAD_CAMPX, CAMP_READY_HP, CAMP_READY_MP = {}, 60, 30
    squadTrusts = function() return {} end
    percentOf = function(e, now_, max) return math.floor(e[now_](e) * 100 / e[max](e)) end
    -- (who is a healer is squad.lua's own business: here Mira is)
    local need = assert(squad:match('\n(function SQUAD_CAMPX%.mpNeed.-\nend)\n'))
    assert(loadstring(need, '=squad.lua mpNeed'))()
    assert(loadstring(squad:sub(a, b - 1), '=squad.lua topUp'))()
    SQUAD_CAMPX.mates = function() return { mira } end
    SQUAD_CAMPX.healerSet = function(p) return p:getCharVar('SQUAD_PULL_HEALER_MP') > 0 and { [mira:getID()] = true } or nil end
    local function resting(e) e.getAnimation = function() return 33 end end
    local c = {}

    world() resting(sten) sten.hpp = 50
    check(SQUAD_CAMPX.topUp(you, c, sten) == true, 'a body that rests at camp: the top-up is taken')
    run(5)
    check(asked()[1] and asked()[1].id <= 3 and asked()[1].target == 'Sten', '... and a healer cures it')
    check(#said == 1 and heard('for Sten coming'), 'one answer, as for a request in chat')
    check(SQUAD_CAMPX.topUp(you, c, sten) == false, 'not again within TOP_UP_EVERY seconds')

    world() c = {} sten.hpp, you.vars.SQUAD_CAMP_READY_HP = 92, 96
    check(SQUAD_CAMPX.topUp(you, c, sten) == true, 'Ready HP 95, Sten at 92%: asked (over the 90% of a request in chat)')
    run(5)
    check(asked()[1] and asked()[1].target == 'Sten', '... and cured')
    check(SQUAD_REQ.campTopUp == nil, 'the camp\'s HP line is gone again after the top-up')
    world() sten.hpp = 92 say('cure Sten') run(5)
    check(#asked() == 0 and heard("Sten doesn't need cure"), 'in chat the 90% line stays')

    world() c = {} you.vars.SQUAD_CAMP_READY_HP = 96 sten.hpp = 99
    mira.spells, lina.spells = {}, {}
    SQUAD_CAMPX.topUp(you, c, sten) run(5)
    check(#casts == 0 and #said == 0, 'nobody can, or nothing to do: no word at all')

    -- (2026-12-21, Discord Goozmania) a healer below the MP the camp waits for rests to that first: Others MP (30 %) ...
    world() c = {} sten.hpp, lina.spells = 50, {} mira.mp = 145
    SQUAD_CAMPX.topUp(you, c, sten) run(5)
    check(#casts == 0 and #said == 0, 'the only healer at 29% MP: no cure and no word')
    check(SQUAD_REQ.campTopUp == nil, '... and the camp\'s HP line is gone again')
    say('cure Sten') run(5)
    check(#asked() == 1 and asked()[1].who == 'Mira', '... but a cure you ask for in chat it casts')
    world() c = {} sten.hpp, lina.spells = 50, {} mira.mp = 150
    SQUAD_CAMPX.topUp(you, c, sten) run(5)
    check(asked()[1] and asked()[1].who == 'Mira', 'at 30% MP: it cures')
    world() c = {} sten.hpp, mira.mp = 50, 20
    SQUAD_CAMPX.topUp(you, c, sten) run(5)
    check(asked()[1] and asked()[1].who == 'Lina', 'another one that has the MP cures instead')
    -- ... or Healer MP, for a healer
    world() c = {} sten.hpp, lina.spells = 50, {} mira.mp, you.vars.SQUAD_PULL_HEALER_MP = 300, 70
    SQUAD_CAMPX.topUp(you, c, sten) run(5)
    check(#casts == 0, 'Healer MP 70, it has 60%: no cure')
    world() c = {} sten.hpp, lina.spells = 50, {} mira.mp, you.vars.SQUAD_PULL_HEALER_MP = 350, 70
    SQUAD_CAMPX.topUp(you, c, sten) run(5)
    check(asked()[1] and asked()[1].who == 'Mira', 'Healer MP 70, it has 70%: it cures')
    world() c = {} sten.hpp, lina.spells = 50, {} mira.mp, you.vars.SQUAD_CAMP_OTHERS_MP = 20, 1
    SQUAD_CAMPX.topUp(you, c, sten) run(5)
    check(asked()[1] and asked()[1].who == 'Mira', 'the camp waits for nobody\'s MP: it cures at any MP')
    world() c = {} sten.hpp, lina.spells = 50, {} mira.mp, you.vars.SQUAD_CAMP_NOREST = 20, 1
    SQUAD_CAMPX.topUp(you, c, sten) run(5)
    check(asked()[1] and asked()[1].who == 'Mira', 'camp rest off (it does not sit down for its MP): it cures at any MP')

    world() c = {} resting(you) you.hpp = 40
    check(SQUAD_CAMPX.topUp(you, c, you) == false and #casts == 0, 'you, a real player, resting: left alone, as before')
    you.getAnimation = function() return 0 end
    local saved = xi.bots.bodyRequest
    xi.bots.bodyRequest = nil
    world() c = {}
    check(SQUAD_CAMPX.topUp(you, c, sten) == false, 'no bodies\' request runner (older bots.lua): nothing, no error')
    xi.bots.bodyRequest = saved
end

-- (2026-12-18, Discord Jaymz "squad can't command buff a silenced player") a silenced caster says so, and nothing is cast
do
    EFF.SILENCE, EFF.MUTE = 6, 29
    world() mira.effects[6], lina.effects[29] = true, true say('haste') run(5)
    check(#asked() == 0 and heard("i'm silenced, can't cast haste"), 'both silenced (Silence, Mute): "i\'m silenced", no cast')
    world() mira.effects[6] = true say('haste') run(5)
    check(#asked() == 1 and asked()[1].who == 'Lina', 'one silenced: the other one casts')
    EFF.SILENCE, EFF.MUTE = nil, nil
end

-- ---------------------------------------------------------------- "elemental seal then sleepga", "sleepga add" (2026-12-26, blitz)
do
    local JA = xi.jobAbility
    JA.ELEMENTAL_SEAL, JA.DIVINE_SEAL, JA.CONVERT = 79, 74, 61
    EFF.ELEMENTAL_SEAL, EFF.DIVINE_SEAL = 79, 78
    IDS.SLEEPGA, IDS.CURE_IV = 273, 4
    local GIVES = { [79] = 79, [74] = 78 } -- (ability -> effect)
    local kindOf, useAbility = SquadSpellKind, BotAbility
    SquadSpellKind = function(id) return id == 273 and 'enemy' or kindOf(id) end
    local late, fails = 0.8, false -- (the effect comes this long after the ability)
    BotAbility = function(id, ability, target)
        local n = #all[id].used
        local out = useAbility(id, ability, target)
        if #all[id].used > n and GIVES[ability] and not fails then
            timers[#timers + 1] = { at = now + late, who = all[id], fn = function(b) b.effects[GIVES[ability]] = true end }
        end
        return out
    end

    local addIds, asks = {}, {}
    SquadRequestAdds = function(b, spellId)
        asks[#asks + 1] = { b.name, spellId }
        return addIds
    end

    local main, add, add2
    local function fight()
        world()
        late, fails, addIds, asks = 0.8, false, {}, {}
        lina.job, mira.job = 4, 3 -- (Lina a Black Mage, Mira a White Mage)
        main, add, add2 = entity(9, 'Main_Crab', 3), entity(10, 'Small_Crab', 3), entity(11, 'Other_Crab', 3)
        you.target, you.fights = main, main
    end

    -- the ability first, its effect on, then the spell; no song between them
    fight() lina.song = true
    say('Lina elemental seal then sleepga <t>') -- (<t> goes out as the name, below; as typed it is "t": unknown)
    run(0.1)
    fight() lina.song = true say('Lina elemental seal then sleepga Main Crab') run(12)
    local c = asked()
    check(#lina.used == 1 and lina.used[1].id == 79 and #c == 1 and c[1].id == 273 and c[1].target == 'Main_Crab', 'Seal, then Sleepga on the target')
    check(c[1] and c[1].at >= lina.used[1].at + late, 'the cast begins only when the Seal is on it')
    local between = false
    for _, one in ipairs(casts) do between = between or (one.own and one.at > lina.used[1].at and one.at < c[1].at) end
    check(not between and heard('elemental seal, then sleepga on Main Crab'), 'its own rules cast nothing between, and it says what it does')
    run(15)
    check(lina:getLocalVar('GAMBIT_REQUEST_UNTIL') <= os.time() and state[3].requestBusy == nil and (Q.waiting[3] or 0) == 0, 'then its own rules go on')

    fight() lina.song = true run(1)
    local ends = lina.casting.done
    say('Lina elemental seal then sleepga') run(14)
    check(#lina.used == 1 and lina.used[1].at >= ends and asked()[1] and asked()[1].target == 'Main_Crab' and heard('right after this'), 'in the middle of a cast: that first; no target named: yours')

    fight() say('elemental seal, then sleepga') run(8)
    check(#lina.used == 1 and #mira.used == 0 and #asked() == 1 and asked()[1].who == 'Lina', 'nobody named: the one that can do both')
    fight() you.hpp = 40 say('Mira divine seal then cure 2 me') run(8)
    check(#mira.used == 1 and asked()[1] and asked()[1].id == 2 and asked()[1].target == 'Tester', 'Divine Seal, then that Cure on you')
    fight() sten.hpp = 40 say('divine seal then cure Sten') run(8)
    check(#mira.used == 1 and asked()[1] and asked()[1].id == 4 and asked()[1].target == 'Sten', '"cure": the best tier, as alone; on the one named')
    fight() lina.job, you.hpp = 5, 40 say('Lina convert then cure me') run(8)
    check(#lina.used == 1 and lina.used[1].id == 61 and #asked() == 1, 'an ability that leaves no effect: the cast after it')

    fight() DUE.Sten, sten.dead = nil, true say('Mira divine seal then raise Sten') run(4)
    check(asked()[1] and asked()[1].id == 12 and (DUE.Sten or 0) >= 12, 'a Raise after the ability: the fallen one is told to wait for it')

    -- nothing is used when the spell cannot be cast
    fight() you.hpp = 100 say('Mira divine seal then cure me') run(6)
    check(#mira.used == 0 and #casts == 0 and heard("you don't need cure"), 'not hurt: no Seal')
    fight() lina.mp = 3 say('Lina elemental seal then sleepga') run(6)
    check(#lina.used == 0 and heard('not enough mp for sleepga'), 'no MP: no Seal')
    fight() lina.recast['1:273'] = now + 100 say('Lina elemental seal then sleepga') run(30)
    check(#lina.used == 0 and #casts == 0 and heard('i keep elemental seal') and lina:getLocalVar('GAMBIT_REQUEST_UNTIL') <= os.time(), 'the spell on a long recast: no Seal, says so, lets go')
    fight() lina.recast['1:273'] = now + 5 say('Lina elemental seal then sleepga') run(16)
    check(#lina.used == 1 and #asked() == 1 and lina.used[1].at >= now - 16 + 4.9, 'a short recast is waited out before the Seal')
    fight() lina.recast['2:79'] = now + 100 say('Lina elemental seal then sleepga') run(5)
    check(#casts == 0 and heard("elemental seal isn't ready yet"), 'the Seal on recast: no Sleepga without it')
    fight() lina.recast['2:79'] = now + 100 lina.effects[79] = true say('Lina elemental seal then sleepga') run(5)
    check(#lina.used == 0 and #asked() == 1, 'the Seal is on it already: the cast')
    fight() lina.casting = { id = 999, target = lina, done = now + 4 } say('Lina elemental seal then sleepga') run(1) main.dead = true run(8)
    check(#lina.used == 0 and #asked() == 0 and heard('Main Crab is down, i keep elemental seal'), 'the target dies while it is busy: no Seal, says why')
    fight() fails = true say('Lina elemental seal then sleepga') run(12)
    check(#lina.used == 1 and #asked() == 0 and heard("elemental seal didn't take, no sleepga") and state[3].requestBusy == nil, 'the Seal never comes on: no cast, says so')
    fight() lina.amnesia = true say('Lina elemental seal then sleepga') run(16)
    check(#asked() == 0 and heard("can't use elemental seal right now") and state[3].requestBusy == nil and (Q.waiting[3] or 0) == 0, 'Amnesia: gives up and lets go')
    fight() say('Lina elemental seal then sleepga') run(0.6) main.dead = true run(8)
    check(#asked() == 0 and heard('Main Crab is down, no sleepga'), 'the target dies after the Seal: no cast on another')

    -- in line with other requests; the same line twice; a change of area
    fight() lina.spells[137], mira.spells = true, {} say('Lina sneak') say('Lina elemental seal then sleepga') say('Lina haste') run(22)
    c = asked()
    check(#c == 3 and c[1].id == 137 and c[2].id == 273 and c[3].id == 57 and lina.used[1].at > c[1].at and c[2].at > lina.used[1].at, 'the request before it and the one after it do not take the Seal')
    fight() say('Lina elemental seal then sleepga') say('Lina elemental seal then sleepga') run(12)
    check(#lina.used == 1 and #asked() == 1 and not heard("isn't ready"), 'typed twice: once')
    fight() say('Lina elemental seal then sleepga') run(0.3) zone(lina) run(1)
    check((Q.waiting[3] or 0) == 0 and xi.v2.chain.open[3] == nil, 'it changed area in the middle: nothing is left waiting')
    fight() say('Lina elemental seal then sleepga') run(0.3) lina.dead = true run(3)
    check(state[3].requestBusy == nil and (Q.waiting[3] or 0) == 0, 'it dies in the middle: nothing is left waiting')

    -- what it does not do
    for line, answerPart in pairs({
        ['Lina elemental seal then sleepga then stone'] = 'two steps at most',
        ['Lina elemental seal then Mira sleepga'] = 'one of us has to do both',
        ['Lina provoke then sleepga'] = 'goes on an enemy',
        ['Lina elemental seal then provoke'] = 'an ability, then a spell',
        ['Mira divine seal then haste all'] = 'one spell on one target',
        ['Lina elemental seal then slepgaa'] = "i don't know what to do after elemental seal",
        ['Sten elemental seal then sleepga'] = "can't use elemental seal on this job",
        ['Mira elemental seal then sleepga'] = "can't use elemental seal on this job",
    }) do
        fight() say(line) run(6)
        check(#casts == 0 and #lina.used == 0 and #mira.used == 0 and heard(answerPart), '"' .. line .. '": nothing done, says "' .. answerPart .. '" - ' .. table.concat(said, ' / '))
    end
    for _, line in ipairs({ 'we kill it then sleep', 'then sleepga', 'ok then', 'first the crab then the boss', 'focus then fire' }) do
        fight() say(line) run(4)
        check(#casts == 0 and #lina.used == 0 and #mira.used == 0 and #said == 0, '"' .. line .. '": talk')
    end

    -- the add
    fight() addIds = { 10, 11 } say('Lina sleepga add') run(6)
    check(#asked() == 1 and asked()[1].target == 'Small_Crab' and asks[1][1] == 'Lina' and asks[1][2] == 273, '"sleepga add": the nearest add, not your target, chosen for that spell')
    fight() addIds = { 10 } say('sleepga the add please') run(6)
    check(#asked() == 1 and asked()[1].target == 'Small_Crab', '"sleepga the add please"')
    fight() say('Lina sleepga add') run(6)
    check(#casts == 0 and heard('no add to use sleepga on'), 'no add: says so, and nothing on the main target')
    fight() addIds = { 10 } say('cure add') run(6)
    check(#casts == 0 and heard("cure doesn't go on an enemy"), 'a cure goes on no add')
    fight() addIds = { 10 } lina.casting = { id = 999, target = lina, done = now + 4 } say('Lina sleepga add') run(1) addIds = { 11 } run(8)
    check(#asked() == 0 and heard('Small Crab is no add to go on now'), 'it stopped being an add before the cast: skipped, no other one instead')
    fight() addIds = { 10, 11 } say('Lina elemental seal then sleepga add') run(8)
    check(#lina.used == 1 and #asked() == 1 and asked()[1].target == 'Small_Crab' and lina.used[1].at < asked()[1].at, 'the Seal, then Sleepga on the add')
    fight() addIds = { 10, 11 } say('Lina elemental seal then sleepga add') run(0.6) addIds = { 11, 10 } run(8)
    check(asked()[1] and asked()[1].target == 'Small_Crab', 'the add is the one chosen when you asked, also when another one is nearer now')
    fight() say('Lina elemental seal then sleepga add') run(6)
    check(#lina.used == 0 and heard('no add to use sleepga on'), 'no add: no Seal')
    fight() addIds = { 10 } lina.casting = { id = 999, target = lina, done = now + 4 } say('Lina elemental seal then sleepga add') run(1) addIds = {} run(8)
    check(#lina.used == 0 and #asked() == 0 and heard('is no add to go on now, i keep elemental seal'), 'no add any more: no Seal')
    fight() SquadRequestAdds = nil say('Lina sleepga add') run(4)
    check(#casts == 0, 'an older map server: "add" is no word')
    SquadSpellKind, BotAbility = kindOf, useAbility
end

-- Run the real chat parser, bot dispatcher, Call Beast check and use hooks.
-- Only the engine ability state and the characters below are simulated.
do
    xi.job.BST = 9
    xi.jobAbility.CALL_BEAST = 85
    xi.slot = { AMMO = 3 }
    xi.zoneMisc = { PET = 128 }
    xi.recastID.SIC = 102
    xi.msg = { basic = { ALREADY_HAS_A_PET = 1, NO_JUG_PET_ITEM = 2, CANT_BE_USED_IN_AREA = 3 } }
    xi.pet = { spawnPet = function(b, id)
        b:spawnPet(id)
    end }
    package.path = string.format('%s/?.lua;%s', ROOT, package.path)
    dofile(string.format('%s/scripts/enum/pet_id.codegen.lua', ROOT))
    local jobs = require('modules/custom/lua/squad_ja_jobs_data')
    jobs.abilities[xi.jobAbility.CALL_BEAST] = { xi.job.BST, 23 }
    local recastID = 104
    local getAbility = GetAbility
    GetAbility = function(id)
        if id == xi.jobAbility.CALL_BEAST then
            return { getRecastID = function() return recastID end }
        end

        return getAbility(id)
    end
    local f = assert(io.open(string.format('%s/scripts/globals/job_utils/beastmaster.lua', ROOT), 'rb'))
    local code = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    xi.job_utils = { beastmaster = {} }
    local bst = xi.job_utils.beastmaster
    local chunks = {}
    for _, marker in ipairs({ 'local getValidJugPetID =', 'xi.job_utils.beastmaster.checkCallBeast =', 'xi.job_utils.beastmaster.useCallBeast =' }) do
        local start = assert(code:find(marker, 1, true))
        chunks[#chunks + 1] = code:sub(start, select(2, code:find('\nend\n', start, true)))
    end
    assert(loadstring(table.concat(chunks, '\n')))()
    for _, job in ipairs({ 'beastmaster', 'paladin', 'thief' }) do
        package.loaded[string.format('scripts/globals/job_utils/%s', job)] = true
    end

    Module = {}
    function Module:new()
        return self
    end

    function Module:addOverride(name, fn)
        local key = name:match('^xi%.job_utils%.beastmaster%.(%w+)$')
        if key then
            bst[key] = setfenv(fn, setmetatable({ super = bst[key] }, { __index = _G }))
        end
    end

    load('late/squad_abilities.lua')
    local function arena(id, area)
        return {
            getID = function() return id end,
            getArea = function() return area end,
        }
    end

    local function team(five)
        world()
        mira.job, lina.job = xi.job.BST, xi.job.BST
        if five then
            sten.job = xi.job.BST
            for _, name in ipairs({ 'Four', 'Five' }) do
                local member = entity(#you.party + 1, name, xi.objType.PC, xi.job.BST)
                member.bot, member.party, state[member.id] = true, you.party, {}
                table.insert(you.party, member)
            end
        end

        for _, b in ipairs(you.party) do
            b:setLocalVar('GAMBIT_LEADER', you:getID())
            b:setLocalVar('SQUAD_FREE_SUPPLIES', 1)
            b.level, b.pets, b.calls, b.usedAmmo, b.packets = 30, true, 0, 0, 0
            b.battle = arena(1, 1)
            b.getBattlefield = function(self) return self.battle end
            b.getMainLvl = function(self) return self.level end
            b.getPet = function(self) return self.pet end
            b.getEquippedItem = function(self) return self.ammo end
            b.getWeaponSkillType = function() return 0 end
            b.getWeaponSubSkillType = function(self) return self.ammo and self.ammo.pet or 0 end
            b.canUseMisc = function(self, flag) return self.pets and flag == xi.zoneMisc.PET end
            b.removeAmmo = function(self, n) self.usedAmmo = self.usedAmmo + n end
            b.addRecast = function(self, kind, id, duration)
                self.recast[string.format('%d:%d', kind, id)] = now + duration
            end
            b.spawnPet = function(self, id)
                self.calls = self.calls + 1
                if not self.refuse then
                    self.pet = id
                end
            end
        end
    end

    BotAbility = function(id, ja, target)
        local b = all[id]
        assert(ja == xi.jobAbility.CALL_BEAST and target == b)
        b.packets = b.packets + 1
        if b:hasRecast(xi.recast.ABILITY, recastID) then
            return false
        end

        b.ability = now + 0.4
        b:timer(200, function(later)
            if not later.amnesia and bst.checkCallBeast(later, later, nil) == 0 then
                bst.useCallBeast(later, later, nil)
                later:addRecast(xi.recast.ABILITY, recastID, 300)
            end
        end)
        return true
    end

    team()
    say('Call Beast')
    run(10)
    check(mira.pet == xi.petId.TIGER_FAMILIAR and not lina.pet, 'level 30 order chooses the first eligible Beastmaster and the 28 tier')
    check(mira.calls == 1 and mira.usedAmmo == 0 and #said == 1, 'one successful order, one answer, no item creation or consumption')
    say('Call Beast')
    run(10)
    check(lina.calls == 1 and mira.calls == 1, 'the second request reaches the next Beastmaster')
    team()
    mira.pet = xi.petId.CRAB_FAMILIAR
    say('Call Beast')
    run(2)
    check(mira.calls == 0 and lina.calls == 1 and mira.pet == xi.petId.CRAB_FAMILIAR, 'skip the member that already has a pet')
    team(true)
    say('all call beast')
    run(3)
    for i = 2, 6 do
        local b = you.party[i]
        check(b.calls == 1 and b.pet == xi.petId.TIGER_FAMILIAR, string.format('all calls once for member %d', i - 1))
        check(b.packets == 1, 'one packet per member')
        check(b:getLocalVar('BOT_BEAST_ORDER') == 0 and b:hasRecast(xi.recast.ABILITY, recastID), 'order cleared and recast active')
    end
    team()
    mira.pet, lina.pet = xi.petId.CRAB_FAMILIAR, xi.petId.HARE_FAMILIAR
    say('Call Beast')
    run(3)
    check(mira.calls == 0 and lina.calls == 0 and heard('already out'), 'existing pets are left alone and reported')
    team()
    say('Lina call beast')
    say('Lina call beast')
    run(4)
    check(lina.calls == 1 and lina.usedAmmo == 0 and lina.packets == 1, 'two pending requests cannot produce two pets')
    team()
    startCast(lina, 1, lina, 3, true)
    say('Lina call beast')
    say('Lina call beast')
    run(1)
    check(lina.packets == 0 and Q.waiting[lina:getID()] == 1, 'duplicate orders collapse while busy')
    run(4)
    check(lina.packets == 1 and lina:getLocalVar('BOT_BEAST_PENDING') == 0, 'one deferred dispatch clears the pending flag')
    team()
    lina:setLocalVar('SQUAD_FREE_SUPPLIES', 0)
    say('Lina call beast')
    run(12)
    check(lina.packets == 0 and lina.calls == 0 and not heard(': ok'), 'no free jug when supplies are off or gear is level three')
    team()
    lina:setLocalVar('SQUAD_FREE_SUPPLIES', 0)
    lina.ammo = { pet = xi.petId.HARE_FAMILIAR, getReqLvl = function() return 23 end }
    say('Lina call beast')
    run(3)
    check(lina.pet == xi.petId.HARE_FAMILIAR and lina.usedAmmo == 1 and mira.calls == 0, 'named order uses and consumes a real jug once')
    team()
    lina.ammo = { pet = xi.petId.AMIGO_SABOTENDER, getReqLvl = function() return 75 end }
    say('Lina call beast')
    run(12)
    check(lina.packets == 0 and lina.calls == 0 and lina.usedAmmo == 0 and not heard(': ok'), 'unusable equipped jug is left alone')
    team()
    lina.ammo = { pet = xi.petId.HARE_FAMILIAR, getReqLvl = function() return 23 end }
    lina.refuse = true
    say('Lina call beast')
    run(12)
    check(lina.packets == 1 and lina.usedAmmo == 1 and not heard(': ok'), 'no second jug charge on refused native spawn')
    for _, reason in ipairs({ 'outside', 'other', 'room', 'far' }) do
        team()
        lina.ammo = { pet = xi.petId.HARE_FAMILIAR, getReqLvl = function() return 23 end }
        if reason == 'outside' then
            lina.battle = nil
        elseif reason == 'other' then
            lina.battle = arena(2, 1)
        elseif reason == 'room' then
            lina.battle = arena(1, 2)
        else
            lina.dist = 240
        end

        say('Lina call beast')
        run(3)
        check(lina.packets == 0 and lina.usedAmmo == 0, string.format('member away at entry, %s', reason))
    end

    team()
    startCast(lina, 1, lina, 3, true)
    say('Lina call beast')
    run(1)
    lina.battle = nil
    run(4)
    check(lina.packets == 0 and lina:getLocalVar('BOT_BEAST_PENDING') == 0, 'member left the room during the wait')
    team()
    you.battle, lina.battle = nil, nil
    say('Lina call beast')
    run(3)
    check(lina.calls == 1, 'same-zone order still works outside battlefields')
    for _, block in ipairs({ 'pets', 'recast', 'level', 'amnesia', 'refuse' }) do
        team()
        if block == 'recast' then
            lina:addRecast(xi.recast.ABILITY, recastID, 60)
        elseif block == 'level' then
            lina.level = 22
        elseif block == 'pets' then
            lina.pets = false
        else
            lina[block] = true
        end

        say('Lina call beast')
        run(12)
        check(not lina.pet and not heard(': ok') and #said == 1, string.format('%s blocks the call without false success', block))
        check(lina.calls == (block == 'refuse' and 1 or 0), string.format('no retry through recast for %s', block))
        check(lina.packets == ((block == 'refuse' or block == 'amnesia') and 1 or 0), string.format('bounded packet count for %s', block))
    end

    team()
    startCast(lina, 1, lina, 3, true)
    say('Lina call beast')
    run(1)
    lina:setLocalVar('GAMBIT_LEADER', 55)
    run(12)
    check(lina.calls == 0 and not heard(': ok'), 'a delayed request does not follow a member to another leader')
    team()
    local gate = now + 2.5
    BotCanAct = function(id)
        return id == lina:getID() and now > gate
    end
    say('Lina call beast')
    say('Lina call beast')
    run(2)
    check(lina.packets == 0 and lina:getLocalVar('BOT_BEAST_ORDER') == 0, 'controller lock does not arm or send')
    check(Q.waiting[lina:getID()] == 1, 'one pending order during lock')
    run(3)
    check(lina.packets == 1 and lina.calls == 1 and Q.waiting[lina:getID()] == 0, 'one packet after unlock')
    team()
    gate = now + 50
    say('Lina call beast')
    run(12)
    check(lina.packets == 0 and Q.waiting[lina:getID()] == 0, 'unavailable controller eventually releases waiting')
    check(lina:getLocalVar('BOT_BEAST_PENDING') == 0 and lina:getLocalVar('BOT_BEAST_ORDER') == 0, 'timeout clears both markers')
    BotCanAct = nil
    team()
    you.job = xi.job.BST
    you:setLocalVar('BOT_BEAST_ORDER', you:getID())
    Q.waiting[you:getID()] = 1
    check(bst.checkCallBeast(you, you, nil) == xi.msg.basic.NO_JUG_PET_ITEM, 'ordinary players still need a jug')
    lina:setLocalVar('BOT_BEAST_ORDER', you:getID())
    check(bst.checkCallBeast(lina, lina, nil) == xi.msg.basic.NO_JUG_PET_ITEM, 'an ordinary job ability outside the order still needs a jug')
end


print = realPrint
print(string.format('test_v2_requests: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
