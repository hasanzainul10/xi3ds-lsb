-- Alliances (2026-12-13): the raid calls of party chat (modules/custom/lua/alliance_calls.lua) with the real word reader
-- (custom/v2/words.lua), and the real alliance state (alliance.lua), against stand-in characters and a recorder where bots.lua's own
-- handler would run. What is checked: talk stays talk, every who-word form, each call and its "off", reset, the hints,
-- calls only for the caller's members, !p, and the !squad commands.
--   luajit test_alliance_calls_words.lua <server root>
local ROOT = assert(arg[1], 'usage: test_alliance_calls_words.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local realPrint = print
print = function() end

package.path = ROOT .. '/?.lua;' .. package.path

local JOB = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BST = 9, BRD = 10, RNG = 11, SAM = 12, NIN = 13 }
COMMANDS = {}
xi = { objType = { PC = 1, TRUST = 2, MOB = 3 }, job = JOB, effect = { WEAKNESS = 1 }, recast = { MAGIC = 1, ABILITY = 2 }, msg = { channel = { SYSTEM_3 = 6 } },
    element = { FIRE = 1, ICE = 2, WIND = 3, EARTH = 4, THUNDER = 5, WATER = 6, LIGHT = 7, DARK = 8 },
    magic = { spell = { CURE = 1, STONE = 159, SLEEP = 253, HASTE = 57, BURN = 235, HORRID_ROAR = 700 } }, mobSkill = { ABSOLUTE_TERROR = 1300 },
    jobAbility = { PROVOKE = 35, READY = 46 }, bots = {}, v2 = { party = {} }, module = { registerCommand = function(name, c) COMMANDS[name] = c end } }
SquadSpellKind = function(id) return (id == 159 or id == 253 or id == 235) and 'enemy' or 'party' end
BotAbilityNeedsEnemy = function(id) return id == 35 end

local byId, listeners, answers = {}, {}, {}
local function entity(id, name, objType, job)
    local e = { id = id, name = name, vars = {}, charVars = {}, job = job or 1, lines = {}, recasts = {} }
    byId[id] = e
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getPacketName() return self.name end
    function e:getObjType() return objType end
    function e:getMainJob() return self.job end
    function e:getZoneID() return 1 end
    function e:isAlive() return not self.dead end
    function e:hasStatusEffect(effect) return self.effects ~= nil and self.effects[effect] == true end
    function e:isDead() return self.dead == true end
    function e:isSpawned() return true end
    function e:getHP() return self.dead and 0 or 100 end
    function e:checkDistance() return 5 end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getCharVar(k) return self.charVars[k] or 0 end
    function e:setCharVar(k, v) self.charVars[k] = v end
    function e:hasRecast(_, id) return self.recasts[id] == true end
    function e:hasSpell(id) return self.unlearned == nil or not self.unlearned[id] end
    function e:getMainLvl() return self.level or 75 end
    function e:getSubJob() return 0 end
    function e:getSubLvl() return 0 end
    function e:getParty() return self.party end
    function e:getPartyWithTrusts() return self.party end
    function e:getAlliance() return self.alliance or self.party end
    function e:checkSoloPartyAlliance() return (self.alliance and 2) or (self.party and #self.party > 1 and 1) or 0 end
    function e:getPartyLeader() return self.party[1] end
    function e:getCursorTarget() return self.target end
    function e:getTarget() return self.fights end
    function e:getNotorietyList() return self.foes or {} end
    function e:getZone() return { getMobs = function() return self.near or {} end } end
    function e:getInstance() return nil end
    function e:printToPlayer(text) self.lines[#self.lines + 1] = text end
    function e:addListener(event, _, fn) listeners[#listeners + 1] = { mob = self, event = event, fn = fn } end
    return e
end

GetSystemTime = function() return 1000 end
-- (the level a job casts a spell at: Sleep, a Black Mage at 20 and a Red Mage at 25)
GetSpell = function(id) return { getLevel = function(_, job) return id == 253 and ({ [JOB.BLM] = 20, [JOB.RDM] = 25 })[job] or 0 end } end
GetPlayerByID = function(id) return byId[id] end
GetMobByID, GetEntityByID = GetPlayerByID, GetPlayerByID
BotIsBot = function(id) return byId[id] ~= nil and byId[id].bot == true end
BotChat = function(id, _, text) answers[#answers + 1] = string.format('%s> %s', byId[id].name, text) end
GetSquad = function() return { { slot = 1, name = 'Oriel' }, { slot = 2, name = 'Mira' }, { slot = 4, name = 'Benched' } } end

-- the real files: the word reader, the alliance state, the calls
local function load(rel) return assert(loadfile(ROOT .. '/modules/custom/' .. rel))() end
local W = require('modules/custom/v2/words')
local wordsBefore = #W.LIST
xi.v2.requests = { mob = function(_, id) return byId[id] end }
xi.squad = rawget(xi, 'squad') or {}
xi.squad.alliancesOn = function() return true end -- (2026-12-14: alliances switched on, squad.lua's switch)
local A = load('lua/alliance.lua')
A.setKiting(true) -- (kiting is switched off in the build, alliance.lua A.KITING: the calls below are read with it on; off at the end)
check(A.calls == nil and type(A.callsOf) == 'function', 'alliance.lua alone: a member\'s standing calls are A.callsOf, xi.alliance.calls is free for the module')
-- (review A, hardening) a load that stops half way leaves no xi.alliance.calls: bots.lua's hooks ask for the table and skip it
do
    local file = assert(io.open(ROOT .. '/modules/custom/lua/alliance_calls.lua', 'rb'))
    local source = file:read('*a'):gsub('\r\n', '\n')
    file:close()
    local half = assert(source:find('\nfunction C.line(', 1, true), 'alliance_calls.lua: C.line has moved')
    local okHalf, whyHalf = pcall(assert(loadstring(source:sub(1, half) .. 'error("stopped half way")\n', 'half')))
    check(not okHalf and tostring(whyHalf):find('stopped half way', 1, true) ~= nil and xi.alliance.calls == nil and xi.bots.partyOrder == nil,
        'alliance_calls.lua stopped half way: no xi.alliance.calls, and party chat is not wrapped')
end
local C = load('lua/alliance_calls.lua')
check(xi.alliance.calls == C and type(C.line) == 'function', 'the module loads with no marks and no plans module')
check(#W.LIST > wordsBefore, '!squad words gains the raid words')
check(A.RESERVED.hold and A.RESERVED.readycheck and A.RESERVED.default and A.RESERVED.now and A.RESERVED.boss and A.RESERVED.twohour,
    'the call words, and the words the reader skips, are no names')
check(COMMANDS.p ~= nil, '!p is a command')
local events = {}
A.listen('watchlist', function(_, _, detail) events[#events + 1] = detail end, 'test')

-- where bots.lua's handler would read the old words: what it was given
local passedOn = {}
local state = {}
xi.bots.state = function(id) state[id] = state[id] or {} return state[id] end
xi.bots.partyWords = function(_, line)
    local names = {}
    for _, e in ipairs(C.party(nil, 'act')) do names[#names + 1] = e.name end
    local on = {}
    for _, e in ipairs(C.party(nil, 'on')) do on[#on + 1] = e.name end
    passedOn[#passedOn + 1] = { line = line, to = table.concat(names, ' '), on = table.concat(on, ' '), group = C.scope.group }
end

local you, vee, tiamat, crab, wyrm
local m = {}
-- formed: three parties. pt1 and pt2 are yours; pt3 is yours too unless `shared` (then Vee leads it with her own members).
-- Not formed: you and the three of pt1 in one party
local function world(formed, shared)
    byId, listeners, passedOn, answers, events, m = {}, {}, {}, {}, {}, {}
    for k in pairs(state) do state[k] = nil end
    A.records, A.index, A.cache, C.seen, A.marks, A.tacticChecker = {}, {}, {}, {}, nil, nil
    A.sleepKept, A.sleepBy, A.sleeperKept = {}, {}, {}
    you, vee = entity(1, 'Tester', 1), entity(50, 'Vee', 1)
    local rows = { { 'Oriel', JOB.PLD, 1 }, { 'Mira', JOB.WHM, 1 }, { 'Wabu', JOB.BLM, 1 }, { 'Koten', JOB.NIN, 2 }, { 'Paku', JOB.BLM, 2 },
        { 'Lina', JOB.WHM, 2 }, { 'Sten', JOB.WAR, 3 }, { 'Hera', JOB.WHM, 3 } }
    local parties = { { you }, {}, { shared and vee or nil } }
    for n, row in ipairs(rows) do
        if formed or row[3] == 1 then
            local e = entity(10 + n, row[1], 1, row[2])
            e.bot = true
            m[row[1]] = e
            table.insert(parties[row[3]], e)
        end
    end

    local alliance = {}
    for _, party in ipairs(parties) do
        for _, e in ipairs(party) do
            e.party, e.alliance = party, formed and alliance or nil
            alliance[#alliance + 1] = e
        end
    end

    vee.party = vee.party or { vee }
    for _, row in ipairs(formed and rows or {}) do
        if not (shared and row[3] == 3) then
            A.register(you, m[row[1]], row[3])
        end
    end

    if formed then
        A.setFormed(you)
    end

    tiamat, crab, wyrm = entity(100, 'Tiamat', 3), entity(101, 'Tiny_Crab', 3), entity(102, 'Wyrm', 3)
    you.target, you.foes, you.near = tiamat, { tiamat, crab }, { tiamat, crab, wyrm }
end

local function say(text, who) return C.line(who or you, text) end
local function answered(part)
    for _, line in ipairs(answers) do
        if line:find(part, 1, true) then return true end
    end

    return false
end
local function held(e) local v = A.call(e, 'hold') or {} return (v.melee and 'm' or '-') .. (v.magic and 'g' or '-') end
local function quiet() return #answers == 0 and #passedOn == 0 and A.record(you) == nil end

-- ---------------------------------------------------------------- one party, no alliance: talk and the old words are not ours
for _, line in ipairs({ 'hold on a sec', 'hello there', 'go', 'go go go', 'back', 'brb', 'to the left', 'kill me now', 'mb', 'mb sorry',
    'support me', 'we should hold', 'swap places', 'tactic is good tonight', 'side', 'stack', 'spread out', 'away', 'ready', 'release me',
    'hold it', 'hold the line everyone', 'sleep adds are annoying', 'keep asleep', 'layout', 'war is hell', 'melee', 'healers are great',
    'party 2 was fun', 'Oriel is cool', 'all good', 'everyone ok?', 'reset the pop', 'whm', 'please', '!p hold', '/p hold',
    -- (review A, 2026-12-14) "everyone" in one party, and what could only get a hint or a refusal from a player who has used none of this
    'everyone ready?', 'everyone go ahead', 'everyone fire', 'everyone hide', 'everyone boost', 'everybody ready', 'to me', 'go to sleep',
    'tactics?', 'tactic', 'Mira go', 'Mira back', 'Oriel go ahead', 'everyone go', 'whm go', 'whm back', 'blm go ahead', 'healers back up',
    'swap', 'swap Wabu', 'Wabu swap', 'mages swap', 'stop casting', 'stop melee', 'stop dps', 'Mira stop casting', 'hold off', 'kill',
    'Mira kill it', 'mages kill Wyrm', 'kite it', 'kite Tiamat loop', 'layout ok', 'bring food', 'bring it', 'healers hold on',
    'mages mb purple', 'pt1 hold on', 'sam go', 'rdm back' }) do
    world(false)
    local took = say(line)
    if line == 'keep asleep' then
        -- (2026-12-16: "keep asleep" alone was the call "sleep adds": the switch is gone, so its one plain answer)
        check(took and answered(C.SLEEP_GONE), '"keep asleep": the one answer of the sleep adds switch that is gone')
    else
        check(took == false and quiet(), string.format('"%s" is talk: not taken, nothing answered or changed', line))
    end
end

for _, line in ipairs({ 'follow', 'stay', 'attack', 'stop', 'stop attacking', 'release', 'cure', 'cure me', 'all stone', 'Mira cure me',
    'Oriel provoke', '2hr', 'all 2hr', 'Wabu 2hr', 'haste all', 'haste us', 'sleep 2', 'stone it', 'can you cure me please', 'Mira stay',
    'all follow', 'provoke Tiamat', 'Mira echo drops' }) do
    world(false)
    check(say(line) == false and quiet(), string.format('"%s": an old word in one party is left to the old handler, untouched', line))
end

-- the first look, in front of the bots' job talk: only what is surely a raid line
world(true)
check(C.line(you, 'follow', false, true) == false and C.line(you, 'Koten stay', false, true) == false and C.line(you, 'all stone', false, true) == false and
    C.line(you, 'can someone go whm?', false, true) == false and #answers == 0 and #passedOn == 0, 'the first look leaves an old word and talk to the job talk and the old handler')
check(C.line(you, 'whm stay', false, true) and passedOn[1].line == 'stay' and C.line(you, 'blm 2hr please', false, true) and passedOn[2].line == '2hr' and
    C.line(you, 'whm hold magic', false, true) and held(m.Mira) == '-g', 'and takes a raid call, and an old word behind a who-word')

-- a player who leads nobody
world(false)
check(say('hold', vee) == false and quiet(), 'a player with no members: never taken')

-- ---------------------------------------------------------------- review A (2026-12-14): one party, nothing used yet
-- the same lines through both looks (the first in front of the job talk, the second from bots.lua's handler), with the
-- marks module there: nothing is taken, answered or changed, so the job talk and the chat get them as before
local function marksStandIn(sent)
    local stand = { CALLS = {}, get = function(_, _, name) return name == 'camp' and { x = 0, y = 0, z = 0 } or nil end,
        layout = function(_, _, name) return name == 'air' and { 'camp' } or nil end }
    for _, word in ipairs({ 'to', 'layout', 'away', 'side', 'front', 'spread', 'stack', 'bring', 'kite' }) do
        stand.CALLS[word] = function(controller, members, args)
            sent[#sent + 1] = string.format('%s %s', word, table.concat(args, ' '))
            A.setCall(controller, members, word, args[1] or true)
            return string.format('%s ok', word)
        end
    end

    return stand
end
for _, line in ipairs({ 'to me', 'go to sleep', 'move to the back', 'Mira to me', 'tactics?', 'Mira go', 'Mira back', 'swap', 'swap Wabu', 'stop casting',
    'stop melee', 'stop dps', 'everyone ready?', 'everyone go ahead', 'everyone fire', 'layout ok', 'bring food', 'kite it', 'hold off', 'kill',
    'whm go', 'Mira kill it', 'healers hold on', 'to off', 'hold on a sec', 'hold it', 'hold the line' }) do
    world(false)
    local reached = {}
    A.marks = marksStandIn(reached)
    check(C.line(you, line, false, true) == false and C.line(you, line) == false and quiet() and #reached == 0,
        string.format('"%s" from a player who has used none of this: talk at both looks, nothing answered or changed', line))
end

-- (2026-12-14, the owner: marks run A, B, C ... with no gap) the word after "to" is read as it is: "to a" with a mark A goes
-- there; with no mark A it is talk; "i need cure" and "can u raise" are what they were, also with marks I and U here
do
    world(false)
    local reached = {}
    A.marks = marksStandIn(reached)
    A.marks.get = function(_, _, name) return (name == 'a' or name == 'i' or name == 'u') and { x = 0, y = 0, z = 0 } or nil end
    check(C.line(you, 'to a') == true and reached[1] == 'to a' and answered('to ok'), '"to a" with a mark A: they go to mark A')
    world(true)
    reached = {}
    A.marks = marksStandIn(reached)
    A.marks.get = function(_, _, name) return name == 'a' and { x = 0, y = 0, z = 0 } or nil end
    check(C.line(you, 'pt2 to a') == true and reached[1] == 'to a' and A.call(m.Koten, 'to') == 'a' and A.call(m.Oriel, 'to') == nil, '"/p pt2 to a": pt2 goes to mark A')
    world(false)
    reached = {}
    A.marks = marksStandIn(reached)
    check(C.line(you, 'to a', false, true) == false and C.line(you, 'to a') == false and #reached == 0 and #answers == 0, '"to a" with no mark A: talk, nothing done')
    for _, line in ipairs({ 'i need cure', 'can u raise' }) do
        world(false)
        reached = {}
        A.marks = marksStandIn(reached)
        A.marks.get = function(_, _, name) return (name == 'a' or name == 'i' or name == 'u') and { x = 0, y = 0, z = 0 } or nil end
        check(C.line(you, line) == false and #reached == 0 and #answers == 0, string.format('"%s" with marks A, I and U here: no call, read as before', line))
    end
end

-- what stays a call there, from the first use: it does something, or says how it is set up
for _, row in ipairs({ { 'hold', 'holding' }, { 'hold please', 'holding' }, { 'please hold', 'holding' }, { 'hold melee', 'holding melee' },
    { 'hold magic', 'holding magic' }, { 'hold 2hr', 'holding 2hr' }, { 'everyone hold', 'everyone: holding' }, { 'reset', 'reset: no holds, attacks or primary target; positions and switches kept' },
    { 'reset all', 'reset all: no calls; Defaults: follow, assist on' }, { 'reset calls', 'reset: no holds' }, { 'reset tactics', 'reset: no tactics' }, { 'Mira reset', 'Mira> reset: no holds' },
    { 'kill Tiamat', 'primary target: Tiamat' }, { 'kill it', 'primary target: Tiamat' }, { 'spread', 'spread ok' }, { 'spread 8', 'spread ok' }, { 'stack', 'stack ok' },
    { 'side', 'side ok' }, { 'front', 'front ok' }, { 'away 15', 'away ok' }, { 'to camp', 'to ok' }, { 'go to camp', 'to ok' },
    { 'keep asleep crab', 'keeping Tiny Crab asleep' },
    { 'tank swap', 'no other tank' }, { 'readycheck', 'the ready check is not available' }, { 'ready check', 'the ready check is not available' },
    { 'Wabu tank', 'tanking now' }, { 'mb thunder', 'bursting thunder only' }, { 'support pt2', 'no alliance is formed' },
    { 'tactic air', 'tactic air on' }, { 'whm hold magic', 'whm: holding magic' }, { 'Mira hold', 'Mira> holding' } }) do
    world(false)
    A.marks = marksStandIn({})
    check(C.line(you, row[1], false, true) == true and answered(row[2]), string.format('"%s" is a call from the first use: %s', row[1], row[2]))
end

-- (2026-12-14) the hint switch is something the player can see: an alliance, or "!p". In one party these lines are talk
-- however many calls the player has used (before: they turned into hints for good after the first call)
world(false)
local reached2 = {}
A.marks = marksStandIn(reached2)
check(say('hold') and say('go') and say('kill it') and say('kill off') and say('tactic air') and say('tactic air off') and A.record(you) ~= nil,
    'calls were used: there is a record')
local before2 = #answers
for _, line in ipairs({ 'to me', 'tactics?', 'tactic', 'swap', 'swap Wabu', 'stop casting', 'stop melee', 'Mira go', 'go', 'whm go', 'hold off', 'kill', 'Mira kill it',
    'healers hold on', 'layout ok', 'bring food', 'kite it', 'to off', 'Mira back', 'whm tank swap', 'mages mb purple', 'pt1 hold on', 'sam go' }) do
    check(C.line(you, line, false, true) == false and say(line) == false and #answers == before2 and #passedOn == 0 and #reached2 == 0,
        string.format('"%s" in one party, after calls were used: still talk, no hint', line))
end
-- and what does something there still does
check(say('hold') and say('go') and held(m.Oriel) == '--' and answered('hold off'), 'one party: "go" with something held ends the hold')
check(say('hold magic') and say('hold off') and held(m.Oriel) == '--', 'one party: "hold off" with something held')
check(say('kill it') and say('kill') and #answers > before2 and answers[#answers]:find('primary target: Tiamat', 1, true) ~= nil, 'one party: "kill" with a kill order shows it')
check(say('tactic air') and say('tactic') and answered('tactics on: pt1 air'), 'one party: "tactic" with one on lists them')
check(say('to camp') and say('to off') and reached2[#reached2] == 'to off', 'one party: "to off" with a position call standing is the call')
check(say('layout air') and answered('layout ok'), 'one party: a layout that is there is a call')
check(say('sam hold') and answered('no sam here') and say('tank swap') and answered('no other tank'), 'one party: a call that reaches nobody, or cannot be done, still says why')
before2 = #answers
passedOn = {}
check(say('everyone ready?') == false and say('everyone go ahead') == false and say('everyone fire') == false and #answers == before2 and #passedOn == 0,
    'but "everyone" is no who-word of ours in one party: those lines are read as before')
-- "!p" is never talk: it answers a player who has used nothing too
world(false)
COMMANDS.p.onTrigger(you, 'swap')
check(answered('tank swap = the next tank takes over'), '!p swap: the hint, also with nothing used yet')
COMMANDS.p.onTrigger(you, 'everyone', 'stay')
check(passedOn[1] ~= nil and passedOn[1].line == 'all stay', '!p everyone stay: "everyone" is a who-word for !p in one party too')

-- review A, 3: a member's name goes before a job (or a role) of that name
for _, name in ipairs({ 'Sam', 'War', 'Nin', 'Cor', 'Geo', 'Pup', 'Melee' }) do
    world(false)
    m.Oriel.name = name
    m.Wabu.job = A.JOB_ID[string.lower(name)] or m.Wabu.job -- (and another member is on that job)
    check(say(string.format('%s hold', name)) and held(m.Oriel) == 'mg' and held(m.Wabu) == '--' and held(m.Mira) == '--' and
        answered(string.format('%s> holding', name)), string.format('"%s hold" reaches the member called %s, not the job', name, name))
    world(false)
    m.Oriel.name = name
    check(C.line(you, string.format('%s follow', name), false, true) == false and say(string.format('%s follow', name)) == false and quiet(),
        string.format('"%s follow": a name the old handler knows, left to it (no "no %s here")', name, string.lower(name)))
    world(true)
    m.Koten.name = name
    check(say(string.format('%s stay', name)) and passedOn[1].line == string.format('%s stay', name) and not passedOn[1].group,
        string.format('in an alliance "%s stay" goes on with the name in it', name))
end

world(false)
m.Wabu.job = JOB.SAM
check(say('sam hold') and held(m.Wabu) == 'mg' and held(m.Oriel) == '--' and answered('sam: holding'), 'with no member of that name the job word works as before')
world(false)
check(say('sam hold') and answered('no sam here'), 'and says so when nobody is on that job')

-- ---------------------------------------------------------------- the calls, in one party
world(false)
check(say('hold') and held(m.Oriel) == 'mg' and held(m.Wabu) == 'mg' and answered('holding'), '"hold": all damage, everyone')
check(say('hold melee off') and held(m.Oriel) == '-g', '"hold melee off": magic stays held')
check(say('hold off') and held(m.Oriel) == '--' and A.call(m.Oriel, 'hold') == nil and answered('hold off'), '"hold off" ends it')
check(say('hold off') == false and not answered('not holding'), '"hold off" with nothing held is talk in one party')
world(false)
check(say('hold melee') and held(m.Mira) == 'm-' and say('hold magic') and held(m.Mira) == 'mg', '"hold melee" then "hold magic": both')
check(say('go') and held(m.Mira) == '--' and answered('hold off'), '"go" is "hold off"')
world(false)
check(say('hold 2hr') and A.call(m.Wabu, 'hold2hr') == true and answered('holding 2hr'), '"hold 2hr"')
check(say('hold') and say('go') and A.call(m.Wabu, 'hold2hr') == true, '"go" never ends the two-hour hold')
check(say('hold') and say('hold off') and A.call(m.Wabu, 'hold2hr') == true, 'nor does "hold off"')
check(say('hold 2hr off') and A.call(m.Wabu, 'hold2hr') == nil and answered('2hr hold off'), '"hold 2hr off" does')
world(false)
check(say('mages hold magic') and held(m.Wabu) == '-g' and held(m.Oriel) == '--' and answered('mages: holding magic'), 'a role in front: "mages hold magic"')
check(say('please hold') and held(m.Oriel) == 'mg', 'a polite word around a call is fine')
check(say('Oriel hold please') and answered('Oriel> holding') and not answered('oriel:'), 'one member by name; no label for a name')

-- the tank swap says that it is about tanking: "tank swap", "swap tank", "tankswap", and "<name> tank"
world(false)
check(say('tank swap') and answered('no other tank'), '"tank swap" with one tank: said')
A.setRole(you, 'tanks', { 'oriel', 'wabu' })
local function first() return A.roleNames(you, 'tanks')[1] end
check(say('tank swap') and first() == 'wabu' and answered('Wabu> tanking now'), '"tank swap": the next tank, who says so')
check(say('swap tank') and first() == 'oriel', '"swap tank"')
check(say('tankswap') and first() == 'wabu', '"tankswap"')
check(say('tank swap Oriel') and first() == 'oriel', '"tank swap Oriel" names the new tank')
check(say('swap tank Wabu') and first() == 'wabu', '"swap tank Wabu"')
check(say('Oriel tank swap') and first() == 'oriel', '"Oriel tank swap"')
check(say('tankswap Wabu') and first() == 'wabu' and say('Oriel swap tank') and first() == 'oriel', '"tankswap Wabu", "Oriel swap tank"')
check(say('Wabu tank') and first() == 'wabu' and answered('Wabu> tanking now'), 'the short form: "Wabu tank"')
check(say('Mira tank please') and first() == 'mira' and answered('Mira> tanking now'), 'a member that was no tank is one now')
local before = #answers
for _, line in ipairs({ 'tank', 'tank please', 'tank it here', 'Mira tank it', 'tank Mira', 'whm tank', 'Mira and Wabu tank', 'tank swap now and then',
    'tank swap Nobody', 'swap tank places', 'Mira tank swap Wabu', 'we need a tank', 'nice tank' }) do
    check(say(line) == false and first() == 'mira' and #answers == before, string.format('"%s" is talk', line))
end
check(say('whm tank swap') == false and #answers == before and first() == 'mira', 'a group in front of tank swap: talk in one party')
COMMANDS.p.onTrigger(you, 'whm', 'tank', 'swap')
check(answered('whm: tank swap is for the tanks') and first() == 'mira', 'and by !p a hint')
m.Mira.job = JOB.BLM
A.clearRole(you, 'tanks')
m.Oriel.job = JOB.BLM
check(say('tank swap') and answered('no tank here: <name> tank makes that member the tank'), '"tank swap" with no tank names the call that makes one')

-- "swap" alone is no call in one party: talk in party chat, the hint by "!p", and nothing changes (in an alliance it is the tank swap, below)
world(false)
A.setRole(you, 'tanks', { 'oriel', 'wabu' })
check(say('swap') == false and say('swap Wabu') == false and say('Wabu swap') == false and say('mages swap') == false and #answers == 0 and first() == 'oriel',
    '"swap", "swap Wabu", "Wabu swap": talk in one party')
local function silently(...) COMMANDS.p.onTrigger(you, ...) end
silently('swap')
check(answered('tank swap = the next tank takes over; <name> tank = that member takes over') and first() == 'oriel', '!p swap: the hint')
silently('swap', 'Wabu')
check(answered('tank swap = the next tank takes over; Wabu tank = Wabu takes over') and first() == 'oriel', '!p swap Wabu: the hint, with the name')
silently('Wabu', 'swap')
silently('mages', 'swap')
check(#answers == 4 and first() == 'oriel', '!p Wabu swap, !p mages swap too')
check(say('swap places') == false and say('swap Nobody') == false and say('Wabu swap Oriel') == false and say('swap Wabu now ok') == false and
    say('pt1 swap places') == false and #answers == 4, 'a line that was no call before is still talk')
check(A.RESERVED.swap and A.RESERVED.tankswap and A.RESERVED.tank, 'swap, tankswap and tank are no names for a mark')

world(false)
check(say('kill Tiamat') and A.kill(you)[1] == 100 and answered('primary target: Tiamat'), '"kill <t>": first')
check(say('kill crab next') and A.kill(you)[2] == 101, '"kill crab next": a word of its name, second')
check(say('kill wyrm last') and A.kill(you)[3] == 102, 'a monster of that name that stands near, not fighting yet: last')
check(say('kill wyrm 1') and A.kill(you)[1] == 102 and answered('primary target: Wyrm, then Tiamat, Tiny Crab'), 'a number places it')
check(say('kill it') and A.kill(you)[1] == 100, '"kill it": what you target')
-- (2026-12-15, kiting play test) the player's word goes first: a kill order that names a kited monster ends the kite
-- (alliance_marks.lua M.release) and the answer says so; one that names another monster leaves the kite alone
do
    local kept, released = A.marks, {}
    A.marks = { release = function(_, mob)
        released[#released + 1] = mob:getID()
        return mob:getID() == 101
    end }
    check(say('kill crab') and released[#released] == 101 and answers[#answers]:find('(kite off)', 1, true) ~= nil,
        '"kill <t>" on the kited monster: the kite ends, "(kite off)" in the answer: ' .. tostring(answers[#answers]))
    check(say('kill Tiamat') and released[#released] == 100 and answers[#answers]:find('kite', 1, true) == nil,
        '"kill <t>" on another monster: no kite ended, nothing said of it')
    A.marks = kept
end
-- (fix 4, item 10) "nan" and "inf" are numbers to tonumber: never a place in the kill order
local placeOk = true
for _, word in ipairs({ 'nan', 'inf', '-inf' }) do
    say(string.format('kill wyrm %s', word))
    for _, id in ipairs(A.kill(you)) do
        placeOk = placeOk and id == id
    end
end

check(placeOk and #A.kill(you) == 3, '"kill wyrm nan" puts no "nan" into the kill order')
check(say('kill off') and #A.kill(you) == 0 and answered('primary target cleared'), '"kill off"')
check(say('kill') == false and not answered('no primary target'), '"kill" alone with no kill order: talk in one party')
you.target = nil
you.foes = {}
check(say('kill it') and answered('no target to make primary'), 'no target: said')
check(say('kill bill') == false, 'a name no monster has: talk')
check(say('mages kill Wyrm') == false and not answered('the primary target is for everyone'), 'a who in front of kill: talk in one party')

-- (2026-12-16, the owner with wildthing) "sleep adds" is no switch any more: the words get one plain answer and nothing changes
-- ("keep asleep" and "keep asleep adds", its old spellings, too), with plans and without
world(false)
check(say('sleep adds') and answered(C.SLEEP_GONE) and A.call(m.Wabu, 'keepasleep') == nil, 'plans off: "sleep adds" gets the same plain answer')
local plansWas = xi.squad.plansOn
xi.squad.plansOn = function() return true end
for _, line in ipairs({ 'sleep adds', 'sleep adds off', 'keep asleep', 'keep asleep adds', 'pt1 sleep adds off', 'Wabu sleep adds' }) do
    world(false)
    check(say(line) and answered(C.SLEEP_GONE) and A.call(m.Wabu, 'keepasleep') == nil and m.Wabu.vars.ALLY_SLEEP ~= 1 and next(A.roles(you)) == nil,
        string.format('plans: "%s" gets the one plain answer, nothing changes', line))
end

world(false)
check(say('sleep adds are annoying') == false, 'plans: "sleep adds are annoying" is talk')
check(C.check(you, 'sleep adds') == C.SLEEP_GONE and C.check(you, 'sleep adds off') == C.SLEEP_GONE and C.check(you, 'tactic sleepadds') == C.SLEEP_GONE,
    'plans: no call in a tactic\'s list either')
xi.squad.plansOn = plansWas
-- "keep asleep <t>": the sleepers keep that monster asleep. (fix 10) a member whose rules have no sleep row takes none
world(false)
A.roleChecker = function() return false end
check(say('keep asleep crab') and answered('no sleep rule here: give a mage the Stock Alliance set in Gambits, or a sleep rule of your own') and
    A.call(m.Wabu, 'keepasleep') == nil, 'no sleep row in a party: the answer says where sleep rules come from')
local hint = answers[#answers] or ''
check(#hint <= A.SAY_MAX, 'and the answer is within one chat line')
world(false)
A.setRole(you, 'sleepers', { 'mira' })
check(say('keep asleep crab') and A.call(m.Mira, 'keepasleep') == nil and
    answered('no sleep rule: Mira. Give a mage the Stock Alliance set in Gambits, or a sleep rule of your own'), '(fix 10) the only named sleeper has no sleep row: named')
world(true)
A.setRole(you, 'sleepers', { 'mira', 'paku' })
check(say('keep asleep crab') and answered('nobody here can sleep. No sleep rule: Mira, Paku') and A.call(m.Paku, 'keepasleep') == nil,
    '(fix 10) a formed alliance whose named sleepers have no sleep row: they are named')
world(false)
A.roleChecker = function(member)
    return member == m.Wabu
end
A.setRole(you, 'sleepers', { 'wabu', 'mira' })
check(say('keep asleep crab') and answered('keeping Tiny Crab asleep: Wabu. No sleep rule: Mira') and A.call(m.Mira, 'keepasleep') == nil and
    A.call(m.Wabu, 'keepasleep') == 101, '(fix 10) one sleeper with a row keeps that one asleep; the other is named as having none')
check(say('Mira keep asleep crab') and answered('no sleep rule: Mira') and A.call(m.Mira, 'keepasleep') == nil, '(fix 10) a member named in the call: the same')
-- (a long list stays within one chat line: "and n more")
world(true)
for _, row in ipairs({ { 'Oriel', 'Orielabcdefghij' }, { 'Mira', 'Miraabcdefghijk' }, { 'Koten', 'Kotenabcdefghij' }, { 'Lina', 'Linaabcdefghijk' },
    { 'Sten', 'Stenabcdefghijk' }, { 'Hera', 'Heraabcdefghijk' }, { 'Wabu', 'Wabuabcdefghijk' }, { 'Paku', 'Pakuabcdefghijk' } }) do
    m[row[1]].name = row[2]
end
A.roleChecker = function(member)
    return member == m.Wabu or member == m.Paku
end
A.setRole(you, 'sleepers', { 'wabuabcdefghijk', 'pakuabcdefghijk', 'orielabcdefghij', 'miraabcdefghijk', 'kotenabcdefghij', 'linaabcdefghijk',
    'stenabcdefghijk', 'heraabcdefghijk' })
answers = {}
say('keep asleep crab')
local long = (answers[#answers] or ''):gsub('^[^>]*> ', '')
check(#long <= A.SAY_MAX and long:find('keeping Tiny Crab asleep: Wabuabcdefghijk, Pakuabcdefghijk. No sleep rule: ', 1, true) ~= nil and
    long:find(' more', 1, true) ~= nil and long:sub(-3) ~= '...', string.format('(fix 10) many without a row: one line of %d bytes, "and n more": %s', #long, long))
A.roleChecker = nil
world(false)
A.setRole(you, 'sleepers', { 'wabu' })
check(say('Mira keep asleep crab') and A.call(m.Mira, 'keepasleep') == 101 and answered('keeping Tiny Crab asleep'), 'one add, one sleeper, by name')
check(say('keep asleep off') and A.call(m.Mira, 'keepasleep') == nil and answered('keep asleep off'), '"keep asleep off" ends it')

-- (2026-12-14, review 2-B finding 4) a call naming a member calls it in from its rest after a Raise; one for everyone does not
world(false)
local calledIn, keepForm = {}, A.form
A.form = { callIn = function(member) calledIn[#calledIn + 1] = member:getName() end }
check(say('hold') and say('keep asleep crab') and say('hold off') and #calledIn == 0, 'hold, keep asleep for everyone: nobody is called in')
check(say('Mira hold') and table.concat(calledIn, ',') == 'Mira', '"Mira hold": the call names her, she is called in')
A.form = keepForm
state[m.Mira.id] = { order = 101 }
check(table.concat(A.status(you), ' | '):find('Mira WHM: attack Tiny Crab', 1, true) ~= nil, '(2026-12-14) !squad status shows an attack order from party chat')
state[m.Mira.id] = nil

world(false)
check(say('mb thunder') and A.call(m.Wabu, 'mb') == 5 and answered('bursting thunder only'), '"mb thunder"')
check(say('mb off') and A.call(m.Wabu, 'mb') == nil and answered('mb limit off'), '"mb off"')
check(say('support pt1') and A.call(m.Mira, 'support') == 1 and A.call(m.Oriel, 'support') == nil and answered('supporting pt1'), '"support pt1": the healers')
check(say('support off') and A.call(m.Mira, 'support') == nil, '"support off"')
check(say('support pt2') and answered('no alliance is formed'), 'another party with no alliance: said')
-- (fix 8, regression 2 finding 8) a party-addressed call to pt2 / pt3 with no alliance says the same, not "nobody is in pt2"
check(say('pt2 hold') and answered('no alliance is formed') and not answered('nobody is in pt2') and A.call(m.Wabu, 'hold') == nil,
    '(fix 8) "pt2 hold" in one party: no alliance is formed, and nobody holds')
check(say('pt3 healers support pt1') and answered('no alliance is formed'), '(fix 8) "pt3 healers ..." in one party: the same')
check(say('pt1 hold') and A.call(m.Wabu, 'hold') ~= nil and say('hold off'), '(fix 8) "pt1 hold" in one party still reaches the party')

world(false)
check(say('tactic air') and A.tacticsOf(m.Oriel).air and answered('tactic air on'), '"tactic air" (no checker yet: taken as it is)')
check(say('tactics') and answered('tactics on: pt1 air'), 'the list names them by party')
check(say('tactic air off') and not A.tacticsOf(m.Oriel).air and answered('tactic air off'), '"tactic air off"')
check(say('tactic') == false and not answered('no tactics on'), '"tactic" alone with none on: talk in one party')
A.tacticChecker = function(_, name) return name == 'air' end
check(say('tactic burnn') and answered('no rule uses burnn') and not A.tacticsOf(m.Oriel).burnn, 'a tactic no rule uses: said, not set')
-- (fix 4, item 12) the refusal makes no record for a player who has none
do
    local kept = A.records[you:getID()]
    A.records[you:getID()] = nil
    check(say('tactic burnn') and answered('no rule uses burnn') and A.record(you) == nil, 'a refused tactic creates no record')
    A.records[you:getID()] = kept
end

A.plan(you).tactics.ground = 'on the ground'
check(say('tactic ground') and A.tacticsOf(m.Oriel).ground, 'a tactic the plan describes is known')
check(say('tactic air') and say('tactic off') and next(A.tacticsOf(m.Oriel)) == nil and answered('tactics off'), '"tactic off": all of them')
check(say('tactic sleepadds') and answered(C.SLEEP_GONE) and A.tacticsOf(m.Oriel).sleepadds == nil,
    '"tactic sleepadds": no tactic (the switch is gone, 2026-12-16), the plain answer')
check(say('tactic alliance') and answered('alliance is built in: it is on in a formed alliance') and A.tacticsOf(m.Oriel).alliance == nil,
    '"tactic alliance": built in, not set by the tactic call')

world(false)
say('hold') say('hold 2hr') say('tactic air') say('mb fire') say('Mira support pt1')
state[m.Oriel.id] = { mode = 'stay' }
-- (2026-12-14, the owner) "reset" ends what the members do and moves nobody; "reset all" also ends the positions and they follow
A.marks = marksStandIn({})
say('to camp') say('Wabu away 15') say('kill it')
A.setCall(you, { m.Wabu }, 'kite', { mob = 101, route = 'loop' })
check(say('reset') and A.tacticsOf(m.Wabu).air and held(m.Oriel) == '--' and A.call(m.Oriel, 'hold2hr') == nil and A.call(m.Wabu, 'mb') == nil and
    A.call(m.Mira, 'support') == nil and #A.kill(you) == 0, '(fix 6) "reset": the holds, support, the burst limit and the kill order end; the tactics stay')
check(A.call(m.Oriel, 'to') == 'camp' and A.call(m.Wabu, 'away') == '15' and A.call(m.Wabu, 'kite') ~= nil and state[m.Oriel.id].mode == 'stay',
    'and nobody moves: the position calls and kiting stand, and who was told to stay stays')
check(answered('reset: no holds, attacks or primary target; positions and switches kept (reset all also calls everyone back)'), 'its answer says what was done, and names "reset all"')
say('kill it') say('hold') -- (2026-12-14: a kill target named after "hold" ends it: the later call wins)
check(say('Wabu reset') and held(m.Wabu) == '--' and held(m.Oriel) == 'mg' and A.tacticsOf(m.Wabu).air and A.tacticsOf(m.Oriel).air and #A.kill(you) == 1 and
    A.call(m.Wabu, 'away') == '15' and answered('Wabu> reset: no holds or attacks; positions and switches kept'), '"Wabu reset": that member only; the kill order is everyone\'s and stays')
check(say('reset calls') and held(m.Oriel) == '--' and #A.kill(you) == 0 and A.call(m.Oriel, 'to') == 'camp', '"reset calls" is the same call')
say('hold')
check(say('reset tactics') and held(m.Oriel) == 'mg' and not A.tacticsOf(m.Oriel).air and A.call(m.Oriel, 'to') == 'camp', '(fix 6) "reset tactics": the tactics end, the hold stays')
say('reset')
passedOn = {}
check(say('reset positions') and #passedOn == 1 and passedOn[1].line == 'follow', '"reset positions" is "follow"')
say('hold') say('tactic air') say('kill it')
check(say('reset all') and next(A.callsOf(m.Oriel)) == nil and next(A.callsOf(m.Mira)) == nil and next(A.callsOf(m.Wabu)) == nil and
    next(A.tacticsOf(m.Wabu)) == nil and #A.kill(you) == 0 and state[m.Oriel.id].mode == 'follow' and answered('reset all: no calls; Defaults: follow, assist on'),
    '"reset all": every standing call and tactic ends, the positions too, and they follow')
say('to camp') say('hold')
check(say('Wabu reset all') and next(A.callsOf(m.Wabu)) == nil and A.call(m.Oriel, 'to') == 'camp' and held(m.Oriel) == 'mg' and
    answered('Wabu> reset all: no calls; Defaults: follow, assist on'), '"Wabu reset all": that member only')
for _, line in ipairs({ 'reset the pop', 'reset all of it', 'reset everything now', 'reset my password', 'reset all calls' }) do
    local before = #answers
    check(say(line) == false and #answers == before and held(m.Oriel) == 'mg', string.format('"%s" is talk', line))
end
A.marks = nil

world(false)
check(say('readycheck') and answered('the ready check is not available'), '"readycheck" without the marks module: said')
A.marks = { readyCheck = function(_, members) return string.format('%d ready', #members) end }
check(say('ready check') and answered('3 ready'), '"ready check" goes to the marks module')

-- every standing call of this file reads in !squad status, and ends by its off form
world(false)
A.setRole(you, 'sleepers', { 'wabu' })
say('hold melee') say('hold 2hr') say('keep asleep crab') say('support pt1') say('mb ice')
local status = table.concat(A.status(you), ' | ')
check(status:find('holding melee') and status:find('holding 2hr') and status:find('keeping one asleep') and status:find('supporting pt1') and
    status:find('bursting ice only'), 'each standing call has its status text: ' .. status)
say('hold off') say('hold 2hr off') say('keep asleep off') say('support off') say('mb off')
check(next(A.callsOf(m.Oriel)) == nil and next(A.callsOf(m.Mira)) == nil and next(A.callsOf(m.Wabu)) == nil, 'and each ends with the same call plus "off"')

-- ---------------------------------------------------------------- hints: in an alliance, or by "!p" (in one party these lines are talk, above)
world(true)
check(say('pt1 hold on') and answered('hold | hold melee'), 'in an alliance: a who-word, a call word and words that do not fit get the usage')
check(say('mages mb purple') and answered('mb fire | ice'), 'the same for mb')
check(say('hold off') and answered('not holding') and say('Mira go') and answered('Mira> not holding'), '"hold off" and "Mira go" with nothing held: said')
check(say('kill') and answered('no primary target') and say('mages kill Wyrm') and answered('the primary target is for everyone'), '"kill" alone, and a who in front of kill')
check(say('tactic') and answered('no tactics on') and say('whm tank swap') and answered('whm: tank swap is for the tanks'), '"tactic" alone, a group in front of tank swap')
A.marks = marksStandIn({})
check(say('kite it') and answered('kite who?') and say('layout ok') and answered('layout ok'), '"kite it" says what is missing; a position call goes to the marks module')
A.marks = nil
world(false)
silently('pt1', 'hold', 'on')
silently('hold', 'off')
silently('kill')
silently('tactic')
check(answered('hold | hold melee') and answered('not holding') and answered('no primary target') and answered('no tactics on'), 'by !p the same hints are given in one party')

-- ---------------------------------------------------------------- positions: read here, done by the marks module
world(false)
check(say('to ledge') == false and say('pt1 to ledge') == false and quiet(), 'no marks module: a position word is talk')
A.setCall(you, { m.Oriel }, 'away', 18)
check(say('away off') and A.call(m.Oriel, 'away') == nil and answered('away off'), 'but "<call> off" still ends one that stands')
local sent = {}
A.marks = { CALLS = {} }
for _, word in ipairs({ 'to', 'layout', 'away', 'side', 'front', 'spread', 'stack', 'bring', 'kite' }) do
    A.marks.CALLS[word] = function(_, members, args, who)
        sent[#sent + 1] = { word = word, n = #members, first = members[1] and members[1].name, args = table.concat(args, ' '), who = who,
            target = args.target, rest = args.rest and table.concat(args.rest, ' ') }
        if args[1] == 'lege' then return nil, 'no mark called lege' end
        if args[1] ~= 'off' then return string.format('%s ok', word) end
    end
end
check(say('to ledge') and sent[1].word == 'to' and sent[1].n == 3 and sent[1].args == 'ledge' and answered('to ok'), '"to ledge": everyone, to the marks module')
check(say('to lege') == false and not answered('no mark called lege'), '"to lege" in one party: no such mark, talk')
silently('to', 'lege')
check(answered('no mark called lege'), 'by !p its problem is said')
check(say('go to ledge') and sent[#sent].word == 'to' and sent[#sent].args == 'ledge', '"go to ledge" is "to ledge"')
check(say('Mira move to ledge') and sent[#sent].word == 'to' and sent[#sent].n == 1 and sent[#sent].first == 'Mira', '"move to" too, for one member')
check(say('to the left') == false and say('to') == false, '"to the left" is talk')
check(say('mages away 18') and sent[#sent].word == 'away' and sent[#sent].args == '18' and sent[#sent].who[1].role == 'mages', '"mages away 18": who goes along')
check(say('away we go') == false and say('away') == false, '"away we go" is talk')
check(say('layout air') and say('side') and say('pt1 front') and say('stack') and say('spread 6') and say('spread'), 'layout, side, front, stack, spread')
A.setRole(you, 'tanks', { 'oriel' })
check(say('bring to pillar') and sent[#sent].word == 'bring' and sent[#sent].n == 1 and sent[#sent].first == 'Oriel' and sent[#sent].args == 'to pillar',
    '"bring to pillar": the main tank')
check(say('kite Tiamat loop') == false and not answered('kite who?'), 'kite with nobody named and no kiters role: talk in one party')
silently('kite', 'Tiamat', 'loop')
check(answered('kite who?'), 'by !p: kite needs a name, or a kiters role')
A.setRole(you, 'kiters', { 'wabu' })
check(say('kite Tiamat loop') and sent[#sent].word == 'kite' and sent[#sent].first == 'Wabu' and sent[#sent].target == tiamat, 'the kiters role')
check(say('Oriel kite Tiamat loop') and sent[#sent].word == 'kite' and sent[#sent].target == tiamat and sent[#sent].rest == 'loop',
    '"Oriel kite <t> loop": the target is found, the rest is the route')
check(say('Oriel kite tiny crab around pillar 15') and sent[#sent].target == crab and sent[#sent].rest == 'around pillar 15', 'a name of two words')
A.setCall(you, { m.Mira }, 'spread', 6)
check(say('spread off') and A.call(m.Mira, 'spread') == nil and answered('spread off'), '"spread off": ended here when the marks module leaves it')
A.setCall(you, { m.Mira }, 'to', 'ledge')
-- (2026-12-14) "back" is no alias of "follow" any more: it reads as "back off" as much as "come back"
local backAt = #passedOn
check(say('back') == false and say('Mira back') == false and say('whm back') == false and #passedOn == backAt and A.call(m.Mira, 'to') == 'ledge',
    '"back" in one party is talk, also with a position call standing: nobody is called in')
check(say('follow') and passedOn[#passedOn].line == 'follow' and passedOn[#passedOn].to == 'Oriel Mira Wabu' and A.call(m.Mira, 'to') == nil,
    '"follow" in one party ends a position call too, and is still done by the old handler')
check(say('follow') == false, 'with none standing "follow" is the old handler\'s alone again')

-- ---------------------------------------------------------------- who-words, with an alliance formed
world(true)
check(say('hold') and held(m.Oriel) == 'mg' and held(m.Koten) == 'mg' and held(m.Hera) == 'mg' and answered('holding'), 'nothing in front: everyone you control')
world(true)
check(say('pt2 hold melee') and held(m.Koten) == 'm-' and held(m.Lina) == 'm-' and held(m.Oriel) == '--' and held(m.Sten) == '--' and
    answered('Koten> pt2: holding melee'), '"pt2 hold melee": that party, one of it answers with the who in front')
world(true)
check(say('party 3 hold') and held(m.Sten) == 'mg' and held(m.Koten) == '--', '"party 3"')
check(say('pt 2 hold') and held(m.Koten) == 'mg', '"pt 2"')
world(true)
A.plan(you).partyNames[2] = 'north'
check(say('north hold') and held(m.Koten) == 'mg' and held(m.Oriel) == '--' and answered('north: holding'), 'a party by its name')
world(true)
check(say('all hold') and held(m.Hera) == 'mg' and say('everyone hold off') and held(m.Hera) == '--', '"all", "everyone"')
world(true)
check(say('whm hold magic') and held(m.Mira) == '-g' and held(m.Lina) == '-g' and held(m.Hera) == '-g' and held(m.Wabu) == '--' and
    answered('whm: holding magic'), 'a job: "whm hold magic"')
world(true)
check(say('healers hold') and held(m.Mira) == 'mg' and held(m.Hera) == 'mg' and held(m.Paku) == '--', 'a role: "healers hold"')
world(true)
check(say('pt3 healers hold') and held(m.Hera) == 'mg' and held(m.Mira) == '--' and held(m.Sten) == '--' and answered('pt3 healers: holding'),
    'a party and a role: "pt3 healers"')
world(true)
check(say('pt2 blm hold') and held(m.Paku) == 'mg' and held(m.Wabu) == '--' and held(m.Koten) == '--', 'a party and a job: "pt2 blm"')
world(true)
check(say('pt2 and pt3 hold') and held(m.Koten) == 'mg' and held(m.Sten) == 'mg' and held(m.Oriel) == '--' and answered('pt2 and pt3: holding'),
    'several, joined by "and"')
world(true)
check(say('Koten and Mira and blm hold') and held(m.Koten) == 'mg' and held(m.Mira) == 'mg' and held(m.Paku) == 'mg' and held(m.Lina) == '--',
    'names and a job, joined by "and"')
world(true)
check(say('Koten hold') and held(m.Koten) == 'mg' and held(m.Paku) == '--', 'a member of another party by name')
world(true)
check(say('pt3 healers support pt1') and A.call(m.Hera, 'support') == 1 and A.call(m.Mira, 'support') == nil and
    answered('pt3 healers: supporting pt1'), '"pt3 healers support pt1"')
check(say('support pt2') and A.call(m.Mira, 'support') == 2 and A.call(m.Lina, 'support') == 2, '"support pt2": every healer')
world(true)
check(say('pt2 reset') and answered('pt2: reset'), '"pt2 reset"')
check(say('rdm hold') and answered('no rdm here') and held(m.Oriel) == '--', 'a job nobody is on: said, nothing done')
check(say('stunners hold') and answered('no stunners here'), 'a role nobody holds')
check(say('pt2 pld hold') and answered('no pld in pt2'), 'a party without that job')
check(say('pt2 and rdm hold') and answered('no rdm here') and not answered('no members here'),
    '(review C5) a job after a selector with no job: the answer names the word typed')
check(say('Koten and stunners and rdm hold') and answered('no stunners here'), '(review C5) and the first that reaches nobody is named')
check(say('rdm are fun') == false, 'but only for a line that is a call')
world(true)
check(say('pt2 tactic air') and A.tacticsOf(m.Koten).air and not A.tacticsOf(m.Oriel).air and say('tactic') and answered('tactics on: pt2 air'),
    'a tactic for one party')

-- (2026-12-16) no sleep duty: ALLY_SLEEP is the engine's sleep safety (alliance.lua refresh), 0 here without plans; "keep asleep
-- <t>" names the one monster, ended by "keep asleep off", a reset or "reset all"
world(true)
local function duty(e) return e.vars.ALLY_SLEEP or 0 end
local function statusOf() return table.concat(A.status(you), ' | ') end
check(duty(m.Wabu) == 1 and duty(m.Paku) == 1 and duty(m.Mira) == 1 and duty(m.Oriel) == 1 and #answers == 0 and A.call(m.Wabu, 'keepasleep') == nil,
    'formed: the group has sleepers, so every member has the sleep safety (1), with no call and nothing said')
check(statusOf():find('sleep adds', 1, true) == nil and statusOf():find('Wabu BLM: sleeper 1', 1, true) ~= nil, '!squad status: no "sleep adds"')
check(say('Wabu keep asleep crab') and duty(m.Wabu) == 101 and say('Wabu keep asleep off') and duty(m.Wabu) == 1 and
    A.call(m.Wabu, 'keepasleep') == nil, '"Wabu keep asleep off" (the chip) ends the one monster')
check(say('Wabu keep asleep crab') and say('keep asleep off') and duty(m.Wabu) == 1 and A.call(m.Wabu, 'keepasleep') == nil,
    '"keep asleep off" with no who: every one-monster keep-asleep ends')
check(say('Wabu keep asleep crab') and say('reset') and duty(m.Wabu) == 1 and
    answered('reset: no holds, attacks or primary target; positions and switches kept (reset all also calls everyone back)'), '"reset" ends it')
check(say('Wabu keep asleep crab') and say('reset all') and duty(m.Wabu) == 1 and answered('reset all: no calls; Defaults: follow, assist on'),
    '"reset all" ends it, and names the Defaults')
check(say('pt3 reset') and answered('pt3: reset: no holds, attacks or primary target; positions and switches kept') and say('pt3 reset all') and
    answered('pt3: reset all: no calls; Defaults: follow, assist on'), 'a party: "reset all" names the Defaults')
A.marks = marksStandIn({})
state[m.Koten.id] = { mode = 'stay' }
check(say('pt2 to camp') and say('pt2 hold') and say('pt2 reset') and A.call(m.Koten, 'to') == 'camp' and held(m.Koten) == '--' and
    state[m.Koten.id].mode == 'stay', 'in an alliance too: "pt2 reset" ends what that party does and leaves it where it stands')
check(say('pt2 reset all') and A.call(m.Koten, 'to') == nil and state[m.Koten.id].mode == 'follow', 'and "pt2 reset all" calls it back')
A.marks = nil
check(say('hold magic') and say('kill it') and say('reset') and duty(m.Wabu) == 1 and held(m.Wabu) == '--' and #A.kill(you) == 0, '(fix 6) "reset" undoes every call')
world(false)
check(say('hold') and duty(m.Wabu) == 1 and duty(m.Oriel) == 1 and say('reset') and answered('reset: no holds, attacks or primary target; positions and switches kept') and
    say('reset all') and answered('reset all: no calls; Defaults: follow, assist on') and duty(m.Mira) == 1, 'one party with a sleeper (Wabu knows Sleep): the safety for everyone')
world(false)
m.Wabu.unlearned = { [253] = true }
check(say('hold') and duty(m.Wabu) == 0 and duty(m.Oriel) == 0, 'one party with no sleeper: 0 for everyone')
for _, line in ipairs({ 'sleep adds are annoying', 'sleep adds off now', 'sleep adds please off ok' }) do
    world(false)
    check(say(line) == false and quiet(), string.format('"%s" is talk', line))
end

-- (2026-12-14) the words players type: "stop melee" holds, "swap" is the tank swap, "back" is no call. In an alliance only
world(true)
check(say('stop melee') and held(m.Oriel) == 'm-' and held(m.Hera) == 'm-' and answered('holding melee'), 'in an alliance "stop melee" is "hold melee"')
check(say('stop magic') and held(m.Oriel) == 'mg' and say('go') and held(m.Oriel) == '--', '"stop magic" is "hold magic", and "go" ends both')
check(say('pt2 stop casting') and held(m.Paku) == '-g' and held(m.Wabu) == '--' and answered('pt2: holding magic'), '"pt2 stop casting": that party holds its magic')
check(say('stop dps') and held(m.Wabu) == 'mg' and say('hold off'), '"stop dps": all damage')
passedOn = {}
check(say('stop') and #passedOn == 1 and passedOn[1].line == 'stop' and say('melee stop') and passedOn[2].line == 'stop' and passedOn[2].to == 'Koten Sten' and
    held(m.Sten) == '--', '"stop" alone and "melee stop" are the old word still: they disengage')
check(say('stop the melee') and passedOn[3].line == 'stop the melee' and say('stop melee now ok') and #passedOn == 4 and held(m.Sten) == '--',
    'more words than the call: not a hold, read as before')
world(true)
A.setRole(you, 'tanks', { 'oriel', 'koten' })
check(say('swap') and first() == 'koten' and answered('Koten> tanking now'), 'in an alliance "swap" is the tank swap')
check(say('swap Oriel') and first() == 'oriel' and say('Koten swap') and first() == 'koten', '"swap Oriel", "Koten swap": that member')
local swapAt = #answers
check(say('mages swap') and answered('mages: tank swap is for the tanks') and first() == 'koten', 'a group in front: the hint, nothing swapped')
passedOn = {}
for _, line in ipairs({ 'swap places', 'swap to whm', 'swap gear', 'swap Nobody', 'Koten swap Oriel', 'swap Oriel now ok', 'lets swap' }) do
    local before = #answers
    check(say(line) and #answers == before and first() == 'koten' and passedOn[#passedOn].line == line, string.format('"%s" is talk in an alliance too', line))
end
world(true)
m.Sten.vars.SQUAD_ROLE = 1 -- (ticked Tank in the editor)
check(say('swap') and A.role(you, 'tanks')[1] == m.Sten and A.mainTank(you) == m.Sten and answered('Sten> tanking now'), 'with no tanks named: the Paladin hands over to the next tank by job or tick')
-- (2026-12-14, review 2-B finding 9) that swap turns the order read from the jobs: no list is written into the plan
check(#A.roleNames(you, 'tanks') == 0 and not A.record(you).dirty, 'a swap with no list named writes no list, and the plan is not changed')
m.Sten.vars.SQUAD_ROLE = 0
check(A.mainTank(you) == m.Oriel, 'the order stays live: the Warrior no longer ticked Tank is no tank, the Paladin tanks again')
m.Sten.vars.SQUAD_ROLE = 1
check(A.mainTank(you) == m.Sten and say('swap') and A.mainTank(you) == m.Oriel and #A.roleNames(you, 'tanks') == 0, 'swapping again turns it on')
check(say('swap') and A.mainTank(you) == m.Sten and A.setRole(you, 'tanks', { 'oriel', 'sten' }) and A.mainTank(you) == m.Oriel,
    '"!squad role tanks" names a list: the turn a swap made is over')
A.setRole(you, 'tanks', {})
m.Sten.vars.SQUAD_ROLE = 1 -- (taken off a named list, it went back to by job: ticked again)
check(say('swap') and A.mainTank(you) == m.Sten and (A.end_(you) or true) and A.record(you).tankLead == nil, 'the end of the alliance ends the turn')
world(true)
check(say('swap') and answered('no other tank'), 'and with one tank only it says so')
-- (2026-12-14, review 2-B finding 13) a game alliance this feature never formed (/acmd): swap, stop casting and the hints are talk
world(true)
A.record(you).formed = false
A.cache = {}
passedOn = {}
local heldBefore = held(m.Paku)
check(say('swap') and #passedOn == 1 and passedOn[1].line == 'swap' and not answered('tanking now'), 'an alliance never formed: "swap" is talk')
check(say('pt2 stop casting') == false or held(m.Paku) == heldBefore, '"pt2 stop casting" holds nothing there')
check(say('pt2 back') == false or not answered('pt2: back = ?'), 'and no hint')
world(true)
passedOn = {}
check(say('back') and #answers == 0 and passedOn[1].line == 'back', '"back" alone in an alliance: talk')
check(say('pt2 back') and answered('pt2: back = ? use follow (come to me) or away <n> (stand back)') and #passedOn == 1, '"pt2 back": the two calls it could mean')
check(say('Koten back') and answered('Koten> back = ? use follow') and say('pt2 back off') == false and #passedOn == 1 and say('whm back me up') == false,
    'for a member by name too; with more words it is talk')
world(false)
COMMANDS.p.onTrigger(you, 'whm', 'back')
check(answered('whm: back = ? use follow (come to me) or away <n> (stand back)'), '!p whm back: the hint in one party too')
COMMANDS.p.onTrigger(you, 'stop', 'melee')
check(held(m.Oriel) == 'm-' and answered('holding melee'), '!p stop melee holds in one party too')

-- the old words in an alliance: handed to the old handler with the members the line reaches
world(true)
check(say('follow') and #passedOn == 1 and passedOn[1].line == 'follow' and passedOn[1].to == 'Oriel Mira Wabu Koten Paku Lina Sten Hera' and
    not passedOn[1].group, '"follow" in an alliance: all three parties, by the old handler')
check(say('pt2 stay') and passedOn[2].line == 'stay' and passedOn[2].to == 'Koten Paku Lina' and passedOn[2].group, '"pt2 stay": the who-word is taken off')
check(say('Koten stay') and passedOn[3].line == 'Koten stay' and passedOn[3].to:find('Koten'), 'a name stays in the line: the old reader knows it')
check(say('all stone') and passedOn[4].line == 'all stone', '"all" too')
check(say('everyone attack') and passedOn[5].line == 'all attack' and not passedOn[5].group, '"everyone" becomes "all"')
check(say('blm stone') and passedOn[6].line == 'stone' and passedOn[6].to == 'Wabu Paku' and passedOn[6].group, '"blm stone": the Black Mages')
check(say('pt3 healers cure me') and passedOn[7].line == 'cure me' and passedOn[7].to == 'Hera', '"pt3 healers cure me"')
check(say('hello everyone') and passedOn[8].line == 'hello everyone' and passedOn[8].to:find('Hera'), 'talk in an alliance goes on to the old handler as it is')
check(say('pt2 what do you think') == false and #passedOn == 8, 'a who-word and then talk: talk, not taken')
check(say('haste us') and passedOn[9].on == 'Tester Oriel Mira Wabu', '"us": your own party can be named')
check(say('haste all') and passedOn[10].on:find('Hera') and passedOn[10].on:find('Koten'), '"all": the alliance')
world(true)
C.scope = nil
local read
xi.bots.partyWords = function(player, line) read = W.read(player, line) end
say('blm stone')
check(read and read.kind == 'spell' and read.everyone == true and read.foe == tiamat, 'a group in front of an attack spell: each of them casts')
say('pt2 cure me')
check(read and read.kind == 'spell' and not read.everyone and read.who == you, 'in front of a cure: one of them')
say('Koten provoke')
check(read and read.asked == m.Koten, 'a member of another party can be asked by name')
say('cure Hera')
check(read and read.who == m.Hera, 'and named as the one it is for')
xi.bots.partyWords = function(_, line)
    passedOn[#passedOn + 1] = { line = line, to = '', on = '', group = C.scope.group }
end

-- 2hr: the 2hr role takes turns
world(true)
passedOn = {}
xi.bots.partyWords = function(_, line) passedOn[#passedOn + 1] = { line = line } end
A.setRole(you, '2hr', { 'wabu', 'oriel' })
check(say('2hr') and passedOn[1].line == 'Wabu 2hr', '"2hr": the first of the 2hr role')
m.Wabu.recasts[0] = true
check(say('2hr') and passedOn[2].line == 'Oriel 2hr', 'on recast: the next one')
m.Oriel.recasts[0] = true
check(say('2hr') and #passedOn == 2 and answered('no two-hour is ready in the 2hr role'), 'none ready: said')
check(say('blm 2hr') and passedOn[3].line == '2hr', '"blm 2hr" goes to the Black Mages')
check(say('all 2hr') and passedOn[4].line == 'all 2hr', '"all 2hr" as before')

-- release: by name and with "yes" in an alliance
world(true)
passedOn = {}
check(say('release') and #passedOn == 0 and answered('release who?'), '"release" in an alliance needs a name')
check(say('Koten release yes') and answered('nobody is down'), 'nobody down: said')
m.Koten.dead = true
check(say('Koten release') and #passedOn == 0 and answered('Koten> sure? I cannot come back in here. Say "Koten release yes"'), 'without "yes": the warning, from the fallen one, with its name')
xi.bots.partyWords = function(_, line)
    passedOn[#passedOn + 1] = { line = line, to = C.party(nil, 'act')[1].name, n = #C.party(nil, 'act') }
end
check(say('Koten release yes') and passedOn[1].line == 'release' and passedOn[1].to == 'Koten' and passedOn[1].n == 1,
    '"Koten release yes": the old handler sends it home, and only it')
-- (round 7) "release all": asks first, then sends every fallen member of the player's own home (F.releaseFallen)
do
    local keepForm, released = A.form, 0
    A.form = { releaseFallen = function() released = released + 1 return 1 end, staysDown = function() return true end }
    passedOn = {}
    check(say('release all') and released == 0 and #passedOn == 0 and answered('release all yes sends the 1 down to their Home Points; they come back to you'),
        '(round 7) "release all" says what it does and waits for yes')
    check(say('release all yes') and released == 1 and #passedOn == 0 and answered('1 released: they come back to you from their Home Points'),
        '(round 7) "release all yes" releases the fallen and says how many')
    check(say('all release yes') and released == 2, '(round 7) "all release yes" is the same call')
    m.Koten.getBattlefield = function() return {} end
    check(say('release all') and released == 2 and answered('sure? 1 of the 1 down cannot come back in here. Say "release all yes"'),
        '(round 7) in a battlefield it says they cannot come back')
    m.Koten.getBattlefield = nil
    A.form = keepForm
end
world(false)
passedOn = {}
m.Mira.dead = true
check(say('release') == false, 'in one party "release" is the old handler\'s, as before')
A.form = { staysDown = function(member) return member.inside == true end }
m.Mira.inside = true
check(say('release') and #passedOn == 0 and answered('Mira> sure? I cannot come back in here. Say "release yes"'), 'in a battlefield it asks first')
check(say('release yes') and passedOn[1].line == 'release' and passedOn[1].to == 'Mira', '"release yes" works there too')
A.form = nil

-- ---------------------------------------------------------------- two players: calls reach only the caller's members
world(true, true)
check(say('hold') and held(m.Koten) == 'mg' and held(m.Sten) == '--' and held(m.Hera) == '--', 'your "hold" leaves the other player\'s members alone')
check(say('pt3 hold') and answered('pt3 is not yours') and held(m.Sten) == '--', '"pt3 hold": pt3 is not yours')
check(say('Sten hold') and answered('Sten is not yours'), 'nor is its member by name')
check(say('Sten is strong') == false, '(a line that is no call: talk)')
check(say('hold', vee) and held(m.Sten) == 'mg' and held(m.Hera) == 'mg', 'the other player\'s "hold" reaches hers')
check(say('pt2 hold magic', vee) and answered('pt2 is not yours') and held(m.Koten) == 'mg', 'and pt2 is not hers')
check(say('pt3 hold off', vee) and held(m.Sten) == '--' and held(m.Oriel) == 'mg', '(her own party is pt3, for her as for the host: the parties are numbered alike for both)')
world(true, true)
say('whm hold magic')
check(held(m.Mira) == '-g' and held(m.Lina) == '-g' and held(m.Hera) == '--', 'a job reaches only your own members on it')

-- review C, 16: the parties are numbered as the game numbers them, for a visitor too (alliance.lua A.partyOf gives the game
-- party, A.partyOfPlayer the caller's own): "ptN is not yours" is about a party the caller has no member in, whatever its number
world(true, true)
check(A.partyOf(m.Oriel) == 1 and A.partyOf(m.Koten) == 2 and A.partyOf(m.Sten) == 3 and A.partyOfPlayer(vee) == 3 and A.partyOfPlayer(you) == 1,
    'alliance.lua numbers the parties alike for the host and the visitor: hers is pt3')
check(say('pt3 hold', vee) and held(m.Sten) == 'mg' and held(m.Hera) == 'mg' and held(m.Oriel) == '--' and answered('pt3: holding'),
    'a visitor\'s own party is pt3 when the game numbers it so: "pt3 hold" reaches her members')
check(say('pt1 hold', vee) and answered('pt1 is not yours') and held(m.Oriel) == '--', 'and pt1, the host\'s, is not hers')
check(say('pt2 hold', vee) and answered('pt2 is not yours') and held(m.Koten) == '--', 'nor pt2')
check(say('pt3 hold') and answered('pt3 is not yours') and say('pt1 hold') and held(m.Oriel) == 'mg', 'for the host: pt3 is not yours, pt1 is')
check(say('support pt1', vee) and A.call(m.Hera, 'support') == 1, 'a visitor can name another party of the alliance she is in ("support pt1")')

-- review C, 3: the words party chat knew before reach only the caller's members in an alliance, and in one party with
-- another real player in it, also for a player with no members there (then nobody acts)
world(true, true)
passedOn = {}
xi.bots.partyWords = function(_, line)
    local names = {}
    for _, e in ipairs(C.party(nil, 'act')) do names[#names + 1] = e.name end
    passedOn[#passedOn + 1] = { line = line, to = table.concat(names, ' ') }
end
check(C.line(vee, 'stay', false, true) == false and #passedOn == 0, 'a visitor\'s "stay" at the first look: left to the job talk, as an old word is')
check(say('stay', vee) and passedOn[1].line == 'stay' and passedOn[1].to == 'Sten Hera', 'a visitor in an alliance says "stay": her members only')
check(say('follow') and passedOn[2].to == 'Oriel Mira Wabu Koten Paku Lina', 'the host\'s "follow": his')
-- one party: you with your three members, and a visitor with one of her own (a squadmate) or with none
local owners = {}
xi.recruits = { ownerOf = function(id) return owners[id] end }
local function coop(withMember)
    world(false)
    passedOn = {}
    local party = { you, m.Oriel, m.Mira, m.Wabu, vee }
    if withMember then
        m.Zed = entity(60, 'Zed', 1, JOB.WHM)
        m.Zed.bot, owners[60] = true, vee.id
        party[#party + 1] = m.Zed
    end

    for _, e in ipairs(party) do
        e.party = party
    end
end
coop(false)
check(C.line(vee, 'stay', false, true) == false and say('stay', vee) and #passedOn == 1 and passedOn[1].to == '' and A.record(vee) == nil,
    'a visitor with no members says "stay" in your party: read for nobody, so your members do not obey')
check(say('Mira stay', vee) and #passedOn == 1 and vee.lines[#vee.lines] == 'Mira is not yours', 'your member by name: not hers, and she is told')
check(say('all cure me', vee) and #passedOn == 1, '"all" from her reaches nobody')
check(say('hold', vee) and passedOn[2].to == '' and held(m.Oriel) == '--' and A.record(vee) == nil, 'her "hold" is no call (she leads nobody): talk for nobody')
check(say('hello there', vee) and passedOn[3].line == 'hello there' and passedOn[3].to == '', 'her talk goes on to the old handler, with the same reach')
check(say('stay') and passedOn[4].to == 'Oriel Mira Wabu' and say('hold') and held(m.Oriel) == 'mg', 'your own words and calls reach your members, as alone')
coop(true)
check(say('stay', vee) and passedOn[1].to == 'Zed' and say('stay') and passedOn[2].to == 'Oriel Mira Wabu',
    'with a member of her own: each player\'s "stay" reaches their own')
check(say('hold', vee) and held(m.Zed) == 'mg' and held(m.Oriel) == '--' and say('Zed hold') and answered('Zed is not yours'), 'and so do the calls')
check(say('to me', vee) and passedOn[#passedOn].line == 'to me' and passedOn[#passedOn].to == 'Zed' and #answers == 2,
    'what is talk for a player who has used nothing stays talk here too, within her reach')
owners, xi.recruits = {}, nil
-- alone in one party: nothing of this (the old words are not this file's line)
world(false)
passedOn = {}
check(say('stay') == false and say('follow') == false and say('hello there') == false and #passedOn == 0,
    'a player alone in a party: the old words are left alone, as before')

-- C.scope never outlives a line: an error on the way out of the old words clears it, and the line is not read twice
world(true)
passedOn = {}
local realFollow = A.follow
A.follow = function() error('test: follow failed') end
check(say('follow') == true and C.scope == nil and #passedOn == 0, 'an error while a line of ours runs: the line is ours, and the reach is cleared')
A.follow = realFollow
check(say('stay') and passedOn[1].to:find('Hera') and C.scope == nil, 'the next line has its own reach')
local realAll = A.all
A.all = function() error('test: no members') end
check(say('stay') == false and C.scope == nil, 'an error before the old words: not taken, so the old handler reads the line')
A.all = realAll
C.scope = { members = {}, acts = {}, on = {} }
check(say('hold') == false and C.scope ~= nil, 'while a line runs (bots.lua asks again from inside it) a second look is refused and the reach stays')
C.scope = nil

-- ---------------------------------------------------------------- !p: the same handler, and only calls
world(true)
passedOn = {}
xi.bots.partyWords = function(_, line) passedOn[#passedOn + 1] = { line = line } end
COMMANDS.p.onTrigger(you, 'pt2', 'hold', 'melee')
check(held(m.Koten) == 'm-' and answered('pt2: holding melee'), '!p pt2 hold melee')
COMMANDS.p.onTrigger(you, 'follow')
check(passedOn[1] and passedOn[1].line == 'follow', '!p follow: an old word, silently')
COMMANDS.p.onTrigger(you, 'hello', 'there')
check(#passedOn == 1 and you.lines[#you.lines]:find('is not a call', 1, true), '!p with talk: told so, nothing passed on')
COMMANDS.p.onTrigger(vee, 'hold')
check(vee.lines[#vee.lines]:find('you lead no members', 1, true), '!p from a player with no members')
world(false)
passedOn = {}
COMMANDS.p.onTrigger(you, 'stay')
check(passedOn[1] and passedOn[1].line == 'stay', '!p works in one party too')

-- ---------------------------------------------------------------- what a monster started last
world(false)
say('kill Tiamat')
check(#listeners == 2 and tiamat.vars.ALLY_WATCHED == 1, 'a monster named in a call is watched')
say('hold')
check(#listeners == 2, 'once')

-- ---------------------------------------------------------------- !squad
local told = {}
local function squad(action, ...)
    told = {}
    return C.command(you, action, { ... }, function(_, line) told[#told + 1] = line end)
end
local function heard(part) return table.concat(told, '\n'):find(part, 1, true) ~= nil end

world(true)
check(squad('panel', 'all') == false and squad('call', '1') == false and squad('engage', 'first') == false and squad('follow', 'close') == false and
    squad('defend', 'on') == false, 'other !squad commands, and engage / follow / defend with no party, are not taken')
check(squad('role') and heard('tanks: Oriel (by job') and heard('stunners: -') and heard('2hr: -'), '!squad role lists every role')
-- (2026-12-14) the roles read from jobs and spells are shown, marked; a list the player sets is the override
check(heard('tanks: Oriel (by job)') and heard('healers: Mira, Lina, Hera (by job)') and heard('sleepers: Wabu, Paku (by job)') and heard('kiters: -') and
    not heard('pullers:') and heard('(by job): read from jobs and spells'), '!squad role: each role with its members, the ones nobody named marked "(by job)"; (fix 6) not pullers')
check(squad('role', 'pullers', 'Wabu') and heard('Stored for later: nothing uses this role yet.'), '(fix 6) "!squad role pullers": stored for later, said so')
squad('role', 'pullers', 'off')
check(squad('role', 'sleepers') and heard('sleepers: Wabu, Paku (by job)'), '!squad role sleepers shows the same')
check(squad('role', 'sleepers', 'Paku') and squad('role') and heard('sleepers: Paku') and not heard('sleepers: paku (by job)') and m.Paku.vars.ALLY_TURN_SLEEP == 1 and
    m.Wabu.vars.ALLY_TURN_SLEEP == 0, 'a list the player set: shown without the mark, and the only turn order')
check(squad('role', 'sleepers', 'off') and heard('Nobody is named now. sleepers: Wabu, Paku (by job)') and m.Wabu.vars.ALLY_TURN_SLEEP == 1 and
    m.Paku.vars.ALLY_TURN_SLEEP == 2, '!squad role sleepers off: read from the spells again')
check(squad('role', 'tanks', 'Oriel', 'Koten') and A.roleNames(you, 'tanks')[2] == 'koten' and heard('tanks: Oriel, Koten (the first is the main tank)'),
    '!squad role tanks Oriel Koten')
check(squad('role', 'stunners', '2', 'Paku') and A.roleNames(you, 'stunners')[1] == 'mira', 'a member by its slot number')
check(squad('role', 'tank', 'Koten') and A.roleNames(you, 'tanks')[1] == 'koten', 'the singular works')
check(squad('role', 'tanks') and heard('tanks: Koten'), '!squad role tanks shows one')
check(squad('role', 'tanks', 'off') and #A.roleNames(you, 'tanks') == 0, '!squad role tanks off')
check(squad('role', '2', 'tank') and heard('Rule Set') and heard('!squad role tanks Oriel Koten'), 'the old form gets the new one explained')
check(squad('role', 'tanks', 'Nobody') and heard('Who is nobody?') and #A.roleNames(you, 'tanks') == 0, 'an unknown name: asked, nothing set')
check(squad('role', 'healers', 'Benched') and A.roleNames(you, 'healers')[1] == 'benched', 'a squadmate that is not out can hold a role')
check(squad('role', 'fishers', 'Oriel') and heard('Roles: tanks healers'), 'an unknown role: the list')
-- (fix 10, the owner) naming a member for a role it has no row for: stored, and the answer says so. Wabu's rules have no
-- sleep or Stun row (its Stock set), the Stock Alliance set of its job has them; Mira's rules are not known; Benched is not out
do
    A.roleChecker = function(member, _, _, rows)
        if rows ~= nil then
            return #rows > 0
        end

        if member == m.Wabu then
            return false
        end

        return nil
    end
    check(squad('role', 'sleepers', 'Wabu', 'Mira', 'Benched') and A.roleNames(you, 'sleepers')[1] == 'wabu' and #A.roleNames(you, 'sleepers') == 3 and
        heard('Wabu has no sleep rule: its Rule Set needs one (the Stock Alliance set has it), or it will not sleep.') and not heard('Mira has no') and
        not heard('Benched has no'), '(fix 10) a named sleeper out with no sleep row: stored, and one line says it will not sleep')
    check(squad('role', 'stunners', 'Wabu') and heard('Wabu has no Stun rule: its Rule Set needs one (the Stock Alliance set has it), or it will not Stun.'),
        '(fix 10) the same for a stunner')
    check(squad('role', 'healers', 'Wabu') and not heard('has no') and squad('role', 'healers', 'off'), '(fix 10) a role that works by no row: no such line')
    A.roleChecker = function(member)
        if member == m.Wabu then
            return false
        end

        return nil
    end
    check(squad('role', 'raisers', 'Wabu') and heard('Wabu has no Raise rule: its Rule Set needs one, or it will not Raise.'),
        '(fix 10) the Stock Alliance set is named only when it has such a row')
    A.roleChecker = function() return true end
    check(squad('role', 'sleepers', 'Wabu') and not heard('has no'), '(fix 10) a sleeper with a sleep row: no line')
    -- (fix 11, regression 4) after plan load the set the plan gives is judged, not the rules the member still runs
    A.roleChecker = function(_, _, _, rows)
        if rows ~= nil then
            return rows[1] == 'sleep row'
        end

        return true
    end
    A.chosenRules = function(member)
        return member == m.Wabu and { 'no sleep row' } or nil
    end
    local now = table.concat(A.noRuleLines(you, 'sleepers'), ' / ')
    local planned = table.concat(A.noRuleLines(you, 'sleepers', true), ' / ')
    check(now == '' and planned:find('Wabu has no sleep rule', 1, true) ~= nil,
        string.format('(fix 11) its rules now have a sleep row, the set it is given has none: named after plan load (%s | %s)', now, planned))
    A.chosenRules = function()
        return { 'sleep row' }
    end
    check(#A.noRuleLines(you, 'sleepers', true) == 0, '(fix 11) the set it is given has a sleep row: no line')
    A.chosenRules = nil
    A.roleChecker = nil
    A.clearRole(you, 'sleepers')
    A.clearRole(you, 'stunners')
    A.clearRole(you, 'raisers')
end

-- (fix 11, regression 4) "get up" in a wipe: the member that gets up answers, not the first of the party (dead, not concerned)
do
    local all = {}
    for _, e in ipairs(you:getAlliance()) do
        if e ~= you then
            all[#all + 1] = e
        end
    end

    local holder = all[#all]
    for _, e in ipairs(all) do
        e.dead = true
    end

    xi.bots.state(holder:getID()).getUpWait = 'call'
    answers = {}
    say('get up')
    check(#all > 1 and answers[1] ~= nil and answers[1]:find(string.format('^%s> getting up: %s', holder:getName(), holder:getName())) ~= nil,
        '(fix 11) the member that gets up says so: ' .. tostring(answers[1]))
    for _, e in ipairs(all) do
        e.dead = nil
        xi.bots.state(e:getID()).getUpWait, xi.bots.state(e:getID()).getUp = nil, nil
    end

    answers = {}
end

say('pt2 hold')
check(squad('status') and #told == 11 and heard('pt2:') and heard('Koten NIN: holding') and heard('Oriel PLD: main tank'), '!squad status: ' .. table.concat(told, ' / '))
check(squad('status', 'pt2') and #told == 4 and not heard('Oriel'), '!squad status pt2')
check(squad('status', 'Koten') and #told == 2 and heard('Koten'), '!squad status Koten')
check(squad('status', '1') and #told == 2 and heard('Oriel'), '!squad status <slot>')
check(squad('status', 'nobody') and heard('!squad status | !squad status pt2'), 'an unknown name: the usage')
-- (fix 10, the owner) a named sleeper or stunner of a plain party whose rules have no row for it: status says so
do
    world(false)
    A.roleChecker = function(member)
        return member ~= m.Wabu
    end
    A.setRole(you, 'sleepers', { 'wabu', 'mira' })
    A.setRole(you, 'stunners', { 'wabu' })
    check(squad('status') and heard('Wabu BLM: stunner 1 (no Stun rule), sleeper 1 (no sleep rule)') and heard('Mira WHM: sleeper 2') and
        not heard('Mira WHM: sleeper 2 (no'), string.format('(fix 10) !squad status in a party: %s', table.concat(told, ' / ')))
    A.roleChecker = nil
    check(squad('status') and heard('Wabu BLM: stunner 1, sleeper 1'), '(fix 10) rules not known: as before')
    world(true)
end

-- (2026-12-14) the careful setting is gone: an older Squads menu's "!squad careful Wabu on" is answered once and changes nothing
check(squad('careful', 'Wabu', 'on') and #told == 1 and heard('Careful is gone') and heard('My hate below') and A.plan(you).careful == nil and
    m.Wabu.vars.ALLY_CAREFUL == nil and A.careful == nil, '!squad careful: answered, nothing kept, nothing written')
check(squad('careful') and #told == 1 and heard('Careful is gone'), '!squad careful alone: the same answer')

events = {}
A.ensure(you).dirty = false
check(squad('watchlist', 'stun', 'add', 'Absolute', 'Terror') and A.plan(you).watchlists.stun[1] == 'absolute terror' and
    events[1] == 'stun' and A.ensure(you).dirty and A.watchlist(you, 'stun')[1] == 'absolute terror', '!squad watchlist stun add Absolute Terror')
check(not heard('check the spelling'), 'a move the game knows')
check(squad('watchlist', 'stun', 'add', 'Horrid', 'Roar') and #A.plan(you).watchlists.stun == 2, 'a spell too')
check(squad('watchlist', 'stun', 'add', 'Horid', 'Rore') and heard('check the spelling'), 'an unknown name is added, with a warning')
check(squad('watchlist', 'stun', 'remove', 'Horid', 'Rore') and #A.plan(you).watchlists.stun == 2, 'remove')
check(squad('watchlist', 'stun', 'remove', 'nothing') and heard('nothing is not on stun'), 'remove what is not there')
check(squad('watchlist') and heard('stun: absolute terror, horrid roar'), '!squad watchlist lists them')
check(squad('watchlist', 'save', 'add', 'Tail', 'Swing') and heard('cannot be called save') and A.plan(you).watchlists.save == nil, 'a command word is refused as a name')
you.target = wyrm
check(squad('watchlist', 'stun', 'add', 'last') and heard('Nothing seen from Wyrm yet') and wyrm.vars.ALLY_WATCHED == 1, '"add last" with nothing seen: it is watched from now')
for _, l in ipairs(listeners) do
    if l.mob == wyrm and l.event == 'WEAPONSKILL_STATE_ENTER' then l.fn(wyrm, 1300) end
end
A.plan(you).watchlists.swap = {}
check(squad('watchlist', 'swap', 'add', 'last') and A.plan(you).watchlists.swap[1] == 'absolute terror', '"add last": the move it readied last')
for _, l in ipairs(listeners) do
    if l.mob == wyrm and l.event == 'MAGIC_START' then l.fn(wyrm, nil, { getID = function() return 700 end }) end
end
check(squad('watchlist', 'swap', 'add', 'last') and A.plan(you).watchlists.swap[2] == 'horrid roar', 'or the spell it started last')
check(squad('watchlist', 'delete', 'swap') and A.plan(you).watchlists.swap == nil, '!squad watchlist delete swap')

-- a party's own value
check(squad('engage', 'normal', 'pt2') and C.value(m.Koten, you, 'engage') == 2 and C.value(m.Oriel, you, 'engage') == nil and
    A.plan(you).defaults[2].engage == 2, '!squad engage normal pt2: that party only, kept with the plan')
check(squad('follow', 'close', 'pt3') and C.value(m.Sten, you, 'follow') == 1, '!squad follow close pt3')
check(squad('defend', 'off', 'pt2') and C.value(m.Koten, you, 'defend') == 0, '!squad defend off pt2')
check(squad('engage', 'default', 'pt2') and C.value(m.Koten, you, 'engage') == nil, '"default" gives it back')
A.ensure(you).party = {}
A.plan(you).defaults[3] = { follow = 2 }
check(C.value(m.Sten, you, 'follow') == 2, 'a value that came with a plan counts')
world(false)
check(squad('engage', 'first', 'pt1') and heard('No alliance is formed') and C.value(m.Oriel, you, 'engage') == nil, 'no alliance: no party values')
A.ensure(you).party = { [1] = { engage = 2 } }
check(C.value(m.Oriel, you, 'engage') == nil, 'and one left over is not read')

-- review C, 7: a squadmate's character can have a name of its own (after !squad rename): roles are kept under
-- the character's name, which is what the members answer to, and the answers use the name the player knows.
-- With the real alliance_form.lua (F.find), loaded here so that the checks above ran without it
world(false)
local F = load('lua/alliance_form.lua')
check(xi.alliance.form == F and type(F.find) == 'function', 'alliance_form.lua loads here, and is published')
m.Oriel.name, m.Mira.name = 'Orielx', 'Miranda' -- (the characters of the squadmates Oriel, slot 1, and Mira, slot 2)
xi.recruits = { of = function() return { m.Oriel.id, m.Mira.id } end, loadState = function()
    return { [m.Oriel.id] = { name = 'Orielx', mn = 'Oriel' }, [m.Mira.id] = { name = 'Miranda', mn = 'Mira' } }
end }
BotList = function() return {} end
check(squad('role', 'tanks', 'Oriel', 'Wabu') and A.roleNames(you, 'tanks')[1] == 'orielx' and A.role(you, 'tanks')[1] == m.Oriel and
    A.mainTank(you) == m.Oriel and heard('tanks: Oriel, Wabu (the first is the main tank)'),
    '!squad role tanks Oriel: kept as its character, shown as the player knows it')
check(squad('role', 'healers', '2') and A.roleNames(you, 'healers')[1] == 'miranda' and A.role(you, 'healers')[1] == m.Mira and heard('healers: Mira'),
    'a squadmate by its slot number: its character too')
check(squad('role', 'stunners', 'Miranda') and A.roleNames(you, 'stunners')[1] == 'miranda' and heard('stunners: Mira'), 'and by the character\'s name')
check(squad('role') and heard('tanks: Oriel, Wabu') and heard('healers: Mira') and squad('role', 'tanks') and heard('tanks: Oriel, Wabu'),
    'the lists show the names the player knows')
check(squad('status', 'Oriel') and heard('Orielx'), '!squad status Oriel finds its character')
-- (fix 8, regression 2 finding 7) a name kept in lower case is shown as the game writes it
check(A.shownName(you, 'orielx') == 'Oriel' and A.shownName(you, string.lower(you:getName())) == you:getName() and A.shownName(you, 'nobodyhere') == 'Nobodyhere',
    '(fix 8) A.shownName: the squadmate name, the player\'s own name, else a capital first letter')
xi.recruits, xi.alliance.form, BotList = nil, nil, nil

-- a squadmate by its name where a command takes its slot
local function words(...) return table.concat({ C.slotWords(you, ...) }, ' ') end
check(words('range', 'Mira', 'far') == '2 far' and words('equip', 'oriel', 'Bronze', 'Sword') == '1 Bronze Sword', '!squad range Mira far: the name becomes the slot')
check(words('range', '2', 'far') == '2 far' and words('range', 'Nobody', 'far') == 'Nobody far', 'a slot number, or a name nobody has, goes on as it is')
check(words('new', 'Mira', 'WAR') == 'Mira WAR' and words('give', 'Oriel') == 'Oriel' and words('camp') == '', 'a command that takes no slot is left alone')

-- ---------------------------------------------------------------- the hooks in the shared files
local function text(rel)
    local f = assert(io.open(ROOT .. '/modules/custom/' .. rel, 'rb'))
    local body = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return body
end
local botsLua, squadLua, helpLua = text('lua/bots.lua'), text('lua/squad.lua'), text('late/help_command.lua')
-- (review A, hardening) each module names itself under xi.alliance once, as its last statement: one that stops half way is not there
for name, publish in pairs({ form = 'A.form = F', marks = 'xi.alliance.marks = M', calls = 'A.calls = C', plans = 'xi.alliance.plans = plans',
    entry = 'xi.alliance.entry = entry' }) do
    local body = text(string.format('lua/alliance_%s.lua', name))
    local own = string.format('\n%s\n', publish)
    local at = body:find(own, 1, true)
    local rest = at ~= nil and body:sub(at + #own) or ''
    check(at ~= nil and rest:match('^\nreturn %a+\n$') ~= nil, string.format('alliance_%s.lua names itself xi.alliance.%s as its last statement', name, name))
    check(not body:find(string.format('\nxi%%.alliance%%.%s = xi', name)) and not body:find(string.format('\nA%%.%s = type', name)),
        string.format('alliance_%s.lua does not name itself at the top any more', name))
end
-- and a second load (the map server runs a changed file again) keeps the table
check(load('lua/alliance_calls.lua') == C and xi.alliance.calls == C, 'alliance_calls.lua run again: the same table')
local top = botsLua:find('xi.bots.partyOrder = function(player, text)', 1, true)
local hook = botsLua:find('if calls ~= nil and calls.line(player, text) then', top, true)
check(top ~= nil and hook ~= nil and hook - top < 900, 'bots.lua: the party chat handler asks the raid calls first')
check(botsLua:find('\nxi.bots.partyWords = xi.bots.partyOrder\n', 1, true) ~= nil, 'and names itself for them, before bots_live_jobtalk.lua wraps it')
check(select(2, botsLua:gsub("xi%.bots%.lineParty%(player, 'act'%)", '')) == 5 and select(2, botsLua:gsub("calls%.party%(player, 'act'%)", '')) == 4, -- (2026-12-14: and "stay", Hold here; 2026-12-15: an attack that cannot be carried out)
    'bots.lua: its request and order handlers take their members from the line\'s reach')
check(select(2, botsLua:gsub("calls%.party%(player, 'on'%) or player:getParty%(%)", '')) == 1, 'and party talk goes to every bot that hears the line')
check(select(2, botsLua:gsub("calls%.value%(bot, leader, '%a+'%)", '')) == 4, 'bots.lua: engage, defend (twice: and fighting back) and follow ask for the party\'s own value')
check(not botsLua:find('xi.alliance.calls ~= nil', 1, true) and not squadLua:find('xi.alliance.calls ~= nil', 1, true),
    'the hooks ask for the table: with alliance.lua alone that name is a function')
local wrap = squadLua:find('calls.command(player, action, { ... }, say)', 1, true)
check(wrap ~= nil and wrap < squadLua:find("xi.module.registerCommand('squad', commandObj)", 1, true), 'squad.lua: !squad asks the raid commands first')
check(helpLua:find("{ 'raid', ", 1, true) ~= nil and helpLua:find('calls.HELP_MORE or calls.HELP', 1, true) ~= nil, '!help raid reads the lines of this module, both pages')
local _, locals = botsLua:gsub('\nlocal ', '')
check(locals <= 200, 'bots.lua: no more file-level locals than Lua allows')

-- ---------------------------------------------------------------- Assist (2026-12-14, the owner)
-- "assist off": they wait for an order; "assist on": they join fights by themselves (the default). A switch: a bare "reset"
-- keeps it, "reset all" gives back the plan's value. In one party too
world(false)
check(A.assists(m.Oriel) == true and A.assists(m.Wabu) == true, 'Assist: on when nothing says otherwise')
check(say('assist off') and A.assists(m.Oriel) == false and A.assists(m.Mira) == false and answered('auto-assist off: waiting for your order'),
    '"assist off" in one party: every member waits for an order')
check(#answers == 1, '"assist off" is answered once')
check(say('reset') and A.assists(m.Oriel) == false, 'a bare "reset" keeps the switch')
check(table.concat(A.status(you), ' | '):find('assist off', 1, true) ~= nil, '!squad status names it')
check(say('reset all') and A.assists(m.Oriel) == true, '"reset all" ends it: on again (no plan value)')
check(say('Mira assist off') and A.assists(m.Mira) == false and A.assists(m.Oriel) == true, 'by name: that member only')
check(say('assist on') and A.assists(m.Mira) == true and answered('auto-assist on: joining fights'), '"assist on"')
check(say('assist') == false and say('assist me please') == false and say('can you assist') == false, '"assist" alone or in a sentence is talk')
world(true)
check(say('pt2 assist off') and A.assists(m.Koten) == false and A.assists(m.Paku) == false and A.assists(m.Oriel) == true and
    answered('pt2: auto-assist off'), '"pt2 assist off": that party only')
check(A.partyAssist(you, 2) == 0 and A.partyAssist(you, 1) == 1, 'a party\'s Assist as the menu reads it')
-- (2026-12-15) the plan's Defaults say it in a row of their own (no hidden per-party value any more)
A.plan(you).defaults[3] = { assist = 0 }
check(A.assists(m.Sten) == true, 'the old per-party value of a plan is not read: the Defaults rows are')
A.plan(you).defaultCalls = { 'follow', 'assist on', 'pt3 assist off' }
check(say('reset all') and A.assists(m.Sten) == false and A.partyAssist(you, 3) == 0 and A.assists(m.Koten) == true and
    answered('Defaults: follow, assist on (+1 more)'), 'a Defaults row "pt3 assist off": reset all starts that party with Assist off')
check(say('pt3 assist on') and A.assists(m.Sten) == true, 'a call wins over the Defaults')
check(say('reset all') and A.assists(m.Sten) == false and A.assists(m.Koten) == true, '"reset all": back to the Defaults (pt3 off, pt2 on)')
A.plan(you).defaultCalls = { 'follow', 'assist off', 'sleep adds' }
-- (code review 2026-12-15: every row of the Defaults is made when they are applied, row 2 too; none is read live)
check(say('reset all') and A.assists(m.Sten) == false and A.assists(m.Koten) == false and A.call(m.Koten, 'assist') == 'off',
    'the base row "assist off": made as a call when the Defaults are applied, as every row')
check(table.concat(A.status(you), ' | '):find('auto-assist off', 1, true) ~= nil, '!squad status: off')
A.plan(you).defaultCalls = { 'follow', 'assist on', 'sleep adds' }
check(A.assists(m.Koten) == false, 'the row is not read live: changed behind the commands\' back, nothing changes until it is applied')

-- (2026-12-17, the owner) a primary target never touches a hold; an attack order lifts it (test_alliance_row_order.lua)
world(true)
check(say('hold') and held(m.Oriel) == 'mg' and say('kill it') and held(m.Oriel) == 'mg' and held(m.Koten) == 'mg' and say('hold off'), 'a primary target after "hold": they still hold')
check(say('hold melee') and held(m.Koten) == 'm-' and say('kill it') and held(m.Koten) == 'm-' and say('hold off'), 'and after "hold melee": the mages cast on it, the melee stay')
check(say('kill it') and say('hold magic') and held(m.Koten) == '-g', '"hold" after the kill order still holds')
check(say('kill') and held(m.Koten) == '-g', '"kill" alone (the order as it is) ends no hold')

-- positions end at the log in (A.endPlaces): "to", "away", a kite; the switches stay
world(true)
A.setCall(you, { m.Oriel }, 'to', 'camp')
A.setCall(you, { m.Koten }, 'away', '15')
A.setCall(you, { m.Koten }, 'assist', 'off')
A.setCall(you, { m.Wabu }, 'kite', { route = 'loop' })
A.endPlaces(you)
check(A.call(m.Oriel, 'to') == nil and A.call(m.Koten, 'away') == nil and A.call(m.Wabu, 'kite') == nil and A.call(m.Koten, 'assist') == 'off',
    'at the log in the position calls end; the Assist switch stays')

-- ---------------------------------------------------------------- the help: two pages (2026-12-14)
check(#C.HELP <= 12 and #C.HELP_MORE <= 12, '!help raid: a dozen short lines at most, and as many behind "more"')
for _, page in ipairs({ C.HELP, C.HELP_MORE, C.WORDS }) do
    for _, line in ipairs(page) do
        check(#line <= 150 and not line:find('[^\32-\126]'), 'a help line fits a chat line and is plain ASCII: ' .. line:sub(1, 40))
    end
end

local help, more = table.concat(C.HELP, ' '), table.concat(C.HELP_MORE, ' ')
for _, word in ipairs({ '!squad alliance form', 'add <name> pt2', 'move <name> pt3', 'fill  all by job, nobody is called', 'pt1 pt2 pt3', 'a job (whm)', 'a name', 'hold melee', 'hold magic', '/p go', 'tank swap', '<name> tank',
    'keep asleep <t>', 'kill <t>', '/p 2hr', 'all 2hr', 'hold 2hr', 'readycheck', 'to <mark>', '/p follow', '/p reset', 'reset tactics', 'reset all', 'tank swap:', '!squad status', '!squad role',
    'more: !help raid more' }) do
    check(help:find(word, 1, true) ~= nil, '!help raid names ' .. word)
end

-- (2026-12-14, the owner) form calls exactly the line-up: no help line says it builds the parties itself
check(help:find('calls exactly your line-up', 1, true) ~= nil and help:find('builds the parties', 1, true) == nil and help:find('suggest', 1, true) == nil,
    '!help raid: form calls exactly the line-up; fill lines up by job, nobody called')

for _, word in ipairs({ 'away', 'spread', 'stack', 'side', 'bring', 'support', 'mb ', 'tactic <', 'watchlist', 'plan', 'route', '!p' }) do
    check(help:find(word, 1, true) == nil and more:find(word, 1, true) ~= nil, string.format('"%s" is on the second page only', word))
end

for _, word in ipairs({ 'a role (tanks healers', 'pt2 and pt3', 'front', 'release yes', 'role tanks <names in turn order>', '!squad mark <name>', 'engage first pt2',
    'fill pt3 <preset>' }) do
    check(more:find(word, 1, true) ~= nil, '!help raid more names ' .. word)
end

check(help:find('back', 1, true) == nil or help:find('(or back)', 1, true) == nil, '"back" is no call the help teaches')
local wordsText = table.concat(C.WORDS, ' ')
check(wordsText:find('"tank swap"', 1, true) ~= nil and wordsText:find('!help raid more', 1, true) ~= nil and wordsText:find('tactic', 1, true) == nil and
    wordsText:find('support', 1, true) == nil and wordsText:find('"mb', 1, true) == nil, '!squad words lists the core calls and points to the rest')

-- the real !help command, with the two pages
do
    local kept, keptLoaded = Module, package.loaded['modules/module_utils']
    package.loaded['modules/module_utils'] = true
    Module = { new = function() return { addOverride = function() end } end }
    world(false)
    load('late/help_command.lua')
    Module, package.loaded['modules/module_utils'] = kept, keptLoaded
    COMMANDS.help.onTrigger(you, 'raid', '')
    local page1 = table.concat(you.lines, '\n')
    check(#you.lines == #C.HELP + 1 and #you.lines <= 13 and page1:find('[Help] raid:', 1, true) ~= nil and page1:find('more: !help raid more', 1, true) ~= nil and
        page1:find('watchlist', 1, true) == nil, '!help raid: the heading and the first page only')
    you.lines = {}
    COMMANDS.help.onTrigger(you, 'raid', 'more')
    local page2 = table.concat(you.lines, '\n')
    check(#you.lines == #C.HELP_MORE + 1 and page2:find('watchlist', 1, true) ~= nil and page2:find('!squad alliance form', 1, true) == nil,
        '!help raid more: the second page')
    you.lines = {}
    COMMANDS.help.onTrigger(you, 'RAID', 'More')
    check(#you.lines == #C.HELP_MORE + 1, 'in any case')
    you.lines = {}
    COMMANDS.help.onTrigger(you, 'chat', 'more')
    check(#you.lines > 1 and table.concat(you.lines, '\n'):find('/p cure', 1, true) ~= nil, 'a topic with one page shows it for "more" too')
    local calls = xi.alliance.calls
    xi.alliance.calls = nil
    you.lines = {}
    COMMANDS.help.onTrigger(you, 'raid', 'more')
    check(#you.lines == 2 and you.lines[2]:find('not loaded on this server', 1, true) ~= nil, 'with the raid calls not loaded both pages say so')
    xi.alliance.calls = calls
end

-- ---------------------------------------------------------------- (2026-12-15) !squad getup: Getting up, for the squad and per member
do
    local f = assert(io.open(arg[1] .. '/modules/custom/lua/bots.lua', 'rb'))
    local botsSrc = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local a = assert(botsSrc:find('xi.bots.RERAISE_HOLD_VAR = ', 1, true))
    local _, b = botsSrc:find('-- (end of the Reraise hold)', a, true)
    xi.v2 = xi.v2 or {}
    xi.v2.party = xi.v2.party or {}
    local hadOn = xi.v2.party.alliancesOn
    xi.v2.party.alliancesOn = function() return true end
    assert((loadstring or load)(botsSrc:sub(a, b), '=bots.lua (Getting up)'))()
    world(true)
    -- (the owner, 2026-12-15) not chosen: when safe in an alliance, at once in a plain party
    local kind = 2
    you.checkSoloPartyAlliance = function()
        return kind
    end
    you:setCharVar(xi.bots.GETUP_VAR, 0)
    check(squad('getup') and heard('Getting up, your squad: when safe: once no monster fights your party or alliance within 30 yalms of it (the default in an alliance; at once in a plain party).')
          and heard('Exceptions: none'), '!squad getup: not chosen, in an alliance: when safe, and it says it is the default; no exceptions')
    check(xi.bots.squadGetUp(you) == 'safe' and xi.bots.squadGetUpChosen(you) == false, 'squadGetUp: the word in force; squadGetUpChosen: false')
    kind = 1
    check(squad('getup') and heard('Getting up, your squad: at once (the default in a plain party; when safe in an alliance)') and
          xi.bots.squadGetUp(you) == 'now', '!squad getup: not chosen, a plain party: at once, as the release does')
    check(squad('getup', 'call') and you:getCharVar(xi.bots.GETUP_VAR) == 1 and heard('on my call: it stays down until "/p get up"'),
          '!squad getup call: the squad waits for the call')
    local mira = nil
    for _, m in ipairs(xi.alliance.all(you)) do
        mira = m:getName() == 'Mira' and m or mira
    end
    check(squad('getup', 'Mira', 'now') and mira:getCharVar(xi.bots.RERAISE_HOLD_VAR) == 2 and heard('Mira gets up at once.'),
          '!squad getup Mira now: her exception')
    check(squad('getup') and heard('Exceptions: Mira at once'), 'listed as an exception')
    check(xi.bots.getUpMode(mira, you) == 'now', 'and it decides for her')
    check(squad('getup', 'Mira', 'squad') and mira:getCharVar(xi.bots.RERAISE_HOLD_VAR) == 0 and heard('Mira gets up as your squad does: on my call'),
          '!squad getup Mira squad: back to the squad\'s choice')
    check(squad('getup', 'safe') and you:getCharVar(xi.bots.GETUP_VAR) == 3 and xi.bots.squadGetUp(you) == 'safe' and
          xi.bots.squadGetUpChosen(you) and heard('Getting up, your squad: when safe: once no monster fights your party or alliance within 30 yalms of it. "/p'),
          '!squad getup safe: stored 3, chosen, so when safe in a plain party too, with no "default" note')
    check(squad('getup', 'default') and you:getCharVar(xi.bots.GETUP_VAR) == 0 and not xi.bots.squadGetUpChosen(you) and
          xi.bots.squadGetUp(you) == 'now' and heard('at once (the default in a plain party'), '!squad getup default: back to not chosen')
    kind = 2
    check(xi.bots.squadGetUp(you) == 'safe' and xi.bots.getUpMode(mira, you) == 'safe', 'and in an alliance that is when safe again')
    check(squad('getup', 'Mira', 'later') and heard('!squad getup safe | call | now | default'), 'a wrong word: the usage')
    xi.v2.party.alliancesOn = hadOn
end

-- ---------------------------------------------------------------- (2026-12-15) near misses: one plain answer, nothing done
do
    local hadOn = xi.v2 and xi.v2.party and xi.v2.party.alliancesOn
    xi.v2 = xi.v2 or {}
    xi.v2.party = xi.v2.party or {}
    xi.v2.party.alliancesOn = function() return true end
    -- typos and wrong forms, with the answer each gets
    local CAUGHT = {
        { 'twnk swap koten', 'not a call: did you mean "tank swap koten"? Nothing was done.' },
        { 'tank swpa', 'not a call: did you mean "tank swap"? Nothing was done.' },
        { 'tankswp', 'not a call: did you mean "tank swap"? Nothing was done.' },
        { 'atack', 'not a call: did you mean "attack"? Nothing was done.' },
        { 'attakc', 'not a call: did you mean "attack"? Nothing was done.' },
        { 'folow', 'not a call: did you mean "follow"? Nothing was done.' },
        { 'pt2 folow', 'not a call: did you mean "pt2 follow"? Nothing was done.' },
        { 'to makrs', 'not a call: did you mean "to marks"? Nothing was done.' },
        { 'hold meele', 'not a call: did you mean "hold melee"? Nothing was done.' },
        { 'pt3 hold magc', 'not a call: did you mean "pt3 hold magic"? Nothing was done.' },
        { 'sleep ads off', nil }, -- (2026-12-16: no call "sleep adds" any more, so no near miss of it)
        { 'keep alseep', 'not a call: did you mean "keep asleep"? Nothing was done.' },
        { 'redaycheck', 'not a call: did you mean "readycheck"? Nothing was done.' },
        { 'asist off', 'not a call: did you mean "assist off"? Nothing was done.' },
        { 'reset al', nil }, -- (reset: 5 letters, "reset" itself: not a typo)
        { 'tank swap me', 'not a call: tank swap is tank swap | <name> tank. Nothing was done.' },
        { 'sleep adds are annoying', nil },
        { 'getup', 'not a call. Reraise on:' },
        { 'reraise', 'not a call. Reraise on:' },
        { 'reraise rasaint', 'not a call. Reraise on:' },
        { 'does anyone have reraise?', 'not a call. Reraise on:' },
        { 'use reraise rasamurai', 'not a call. Reraise on:' },
    }
    -- talk: never caught
    local TALK = { 'thanks', 'thank you', 'nice one', 'back in a minute', 'brb', 'lol', 'good job everyone', 'that was close', 'hello there',
        'how was your day?', 'hold on a sec', 'follow the leader', 'fellow adventurers', 'attach it', 'nice attack', 'great tank',
        'swap places', 'what a fight', 'see you tomorrow', 'ready?', 'anyone hungry', 'let me check', 'hold it', 'wait for me', 'go go go',
        'well played', 'oops', 'my bad', 'tactics?', 'layout ok', 'spread out', 'stacking up', 'support me', 'reset the pop', 'release me',
        'Mira is great', 'whm back', 'hollow', 'presets are nice', 'attacks hurt', 'one more pull', 'mages rest', 'sorry about that' }
    for _, formed in ipairs({ true, false }) do
        world(formed)
        for _, row in ipairs(CAUGHT) do
            answers = {}
            local took = C.nearMiss(you, row[1])
            if row[2] == nil then
                check(took == false and #answers == 0, string.format('"%s": not caught', row[1]))
            else
                check(took == true and answered(row[2]) and #answers == 1,
                      string.format('%s "%s": %s (%s)', formed and 'alliance' or 'one party', row[1], row[2], tostring(answers[1])))
            end
        end

        for _, line in ipairs(TALK) do
            answers = {}
            check(C.nearMiss(you, line) == false and #answers == 0, string.format('talk is never caught: "%s" (%s)', line, tostring(answers[1])))
        end
    end

    -- the Reraise line: the facts
    world(true)
    xi.effect = xi.effect or {}
    xi.effect.RERAISE = xi.effect.RERAISE or 113
    m.Mira.effects = { [xi.effect.RERAISE] = true }
    m.Koten.dead = true
    answers = {}
    C.nearMiss(you, 'reraise rasaint')
    check(answered('Reraise on: Mira;') and answered('down: Koten') and answered('getting up: when safe') and answered('To bring the fallen up: /p get up. Nothing was done.'),
          'the Reraise line: who has it, who is down, the squad\'s Getting up, how to bring them up: ' .. tostring(answers[1]))
    -- nothing is ever run, and nothing with alliances switched off
    check(A.call(m.Koten, 'tank') == nil, 'the guessed call is not run')
    xi.v2.party.alliancesOn = function() return false end
    answers = {}
    check(C.nearMiss(you, 'twnk swap koten') == false and #answers == 0, 'alliances switched off: not caught, as the release')
    xi.v2.party.alliancesOn = hadOn
end

-- (2026-12-15, the owner) kiting is left out of the first release: the call says so, a tactic may not hold it, the role is
-- kept and not shown, and no help line names it
A.setKiting(false)
do
    world(true)
    answers = {}
    check(C.line(you, 'Oriel kite Tiamat loop') == true and answered('kiting is not in this build yet') and A.call(m.Oriel, 'kite') == nil,
        'kiting off: the call says it is not in this build, and nothing is set')
    check(C.check(you, 'Oriel kite Tiamat loop', 'x') == 'kiting is not in this build yet', 'a tactic may not hold a kite')
    local shown = table.concat(A.SHOWN_ROLES, ' ')
    check(shown:find('kiters', 1, true) == nil and A.STORED_ONLY.kiters == true, 'the kiters role is kept and not shown')
    check(table.concat(C.HELP, ' '):find('kite', 1, true) == nil and table.concat(C.HELP_MORE, ' '):find('kite', 1, true) == nil, 'no help line names kiting')
end

print = realPrint
print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
