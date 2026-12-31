-- Alliances, plans (2026-12-16, the owner's changes): what an order given by hand does, and "In force". An order by hand stays
-- over the plan's Defaults and over a tactic that is on, until a reset or a tactic turned on that orders the same kind; turning a
-- tactic off never undoes it; In force lists each tactic on and each order by hand, and removing a chip gives that kind back.
-- Also the six kinds of the Defaults as standing values, the orders list (aldw) and the release's words as row edits. The real
-- alliance.lua, alliance_calls.lua, alliance_plans.lua and custom/v2/words.lua (the harness of test_alliance_tactics.lua).
--   luajit test_alliance_inforce.lua <server root>
local ROOT = assert(arg[1], 'usage: test_alliance_inforce.lua <server root>')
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
PLANS = true
xi.squad.plansOn = function() return PLANS end -- (2026-12-16: plans, New squadmates)
xi.bots.GETUP_WORDS = { safe = 'when safe', call = 'on my call', now = 'at once' }
local A = load('lua/alliance.lua')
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

local function tactic(name, on)
    A.plan(you).tactics[name] = { about = '', on = on or {} }
end

local function count(part)
    local n = 0
    for _, line in ipairs(answers) do
        n = n + (line:find(part, 1, true) and 1 or 0)
    end

    return n
end


local function standIn(sent)
    local stand = { CALLS = {}, get = function(_, _, name) return (name == 'camp' or name == 'ledge') and { x = 0, y = 0, z = 0 } or nil end }
    for _, word in ipairs({ 'to', 'layout', 'away', 'side', 'front', 'spread', 'stack' }) do
        stand.CALLS[word] = function(controller, members, args)
            sent[#sent + 1] = string.format('%s %s', word, table.concat(args, ' '))
            if args[1] == 'off' then
                A.clearCall(controller, members, word)
                return string.format('%s off', word)
            end

            A.setCall(controller, members, word, args[1] or true)
            return string.format('%s ok', word)
        end
    end

    return stand
end

local BASE = { 'follow', 'join defend', 'engagedist 20', 'tankpos front', 'meleepos behind', 'rangedpos any', 'spacing 3', 'raisewait 3', 'getup now', 'weakness rest', 'rest 100' }
local function defaults(rows)
    local list = {}
    for _, row in ipairs(BASE) do list[#list + 1] = row end
    for _, row in ipairs(rows or {}) do list[#list + 1] = row end
    A.plan(you).defaultCalls = list
    C.applyDefaults(you, nil, 'plan load', true)
    return list
end
local function orders()
    local keys = {}
    for key in pairs(A.record(you).orders or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    return table.concat(keys, ',')
end
local function at(e) return tostring(A.call(e, 'to')) end
local function start(formed)
    world(formed)
    A.marks = standIn({})
    defaults()
    answers = {}
end

-- ================================================================ the six kinds of the plan's Defaults, as standing values
start(false)
check(A.call(m.Oriel, 'defend') == 'on' and A.call(m.Mira, 'getup') == 'now' and A.call(m.Wabu, 'rest') == 100 and A.call(m.Oriel, 'engage') == 1 and
    A.assists(m.Oriel), 'a new plan\'s six rows are made for every member out: defend on, getup now, rest on, join engage')
check(C.planValue(m.Oriel, you, 'defend') == 'on', 'C.planValue: what bots.lua reads first')
check(say('defend off') and A.call(m.Oriel, 'defend') == 'off' and answered('with you only') and A.assists(m.Oriel), 'defend off: from "with me, or if attacked" to "with me only" (one party too)')
check(say('join first') and A.call(m.Mira, 'engage') == 1 and C.joinOf(m.Mira) == 'defend' and answered('own Wait'), 'join first: gone, the answer names the member\'s Wait')
check(say('join order') and C.joinOf(m.Mira) == 'order' and not A.assists(m.Mira) and A.call(m.Mira, 'defend') == 'off', 'join order: never by themselves, also not to defend')
check(say('defend on') and C.joinOf(m.Mira) == 'order' and answered('only on your order: "join defend"'), '"defend on" does not change that, the answer says what does')
check(say('join me') and C.joinOf(m.Mira) == 'me' and say('defend on') and C.joinOf(m.Mira) == 'defend', 'join me, then defend on: with me, or if attacked')
check(say('assist off') and C.joinOf(m.Mira) == 'order' and say('assist on') and C.joinOf(m.Mira) == 'defend' and say('join engage') and C.joinOf(m.Mira) == 'defend',
    'the old words set the same one value')
check(say('engage distance 35') and A.call(m.Mira, 'engagedist') == 35 and C.check(you, 'engagedist 4') ~= nil and C.check(you, 'engagedist 61') ~= nil, 'engage distance: 5 to 60')
check(say('join order') and not A.assists(m.Mira) and A.call(m.Mira, 'engage') == nil, 'join order: only on your order (assist off)')
check(say('assist on') and A.assists(m.Mira), 'assist on: the same kind')
check(say('mira getup call') and A.call(m.Mira, 'getup') == 'call' and A.call(m.Oriel, 'getup') == 'now', 'getup call for one member')
check(say('rest off') and A.call(m.Wabu, 'rest') == 0, 'rest off')
check(say('follow far') and A.call(m.Wabu, 'followdist') == 2, 'follow far: the follow distance')
check(say('wabu stand back 15') and A.call(m.Wabu, 'away') == '15', 'stand back 15: the release\'s Position "Away 15" as an order')
local _, standKind = C.check(you, 'stand back 20')
local _, joinKind = C.check(you, 'pt2 join order')
local _, getupOnce = C.check(you, 'getup')
check(standKind == 'away' and joinKind == 'join' and getupOnce == 'once', 'C.check: stand back is away, join is join, getup alone is "get up" (once)')
local calls = {}
for _, call in ipairs({ 'join engage', 'defend off', 'getup now', 'rest on', 'stand back 10', 'follow close' }) do
    local why = C.check(you, call, 'x')
    calls[#calls + 1] = why == nil and call or nil
end
check(#calls == 6, 'every new word is a call a tactic may make: ' .. table.concat(calls, ', '))
PLANS = false
A.fire('plan', you) -- (C.planValue reads it again at a plan event)
local before = A.call(m.Oriel, 'defend')
check(not say('defend on') and A.call(m.Oriel, 'defend') == before and C.planValue(m.Oriel, you, 'defend') == nil, 'without plans: talk, and no value is read')
check(C.check(you, 'rest off') ~= nil, 'without plans: no call a tactic may make')
PLANS = true

-- per-party rows, in one party too
start(false)
defaults({ 'pt1 follow close', 'mira getup call', 'wabu defend off' })
check(A.call(m.Oriel, 'followdist') == 1 and A.call(m.Mira, 'getup') == 'call' and A.call(m.Oriel, 'getup') == 'now' and A.call(m.Wabu, 'defend') == 'off' and
    A.call(m.Oriel, 'defend') == 'on', 'per-party and per-member rows work in one party (no alliance formed)')
start(true)
defaults({ 'pt2 join order', 'pt3 rest off' })
check(not A.assists(m.Koten) and A.assists(m.Oriel) and A.call(m.Sten, 'rest') == 0 and A.call(m.Koten, 'rest') == 100, 'and in a formed alliance')
-- (2026-12-16, review) what bots.lua reads for a member of party 2 or 3: its leader there is the party's leader, not you
check(C.planValue(m.Sten, m.Sten.party[1], 'rest') == 0 and C.planValue(m.Paku, m.Koten, 'rest') == 100,
    'C.planValue for members of parties 2 and 3, asked with their own party leader: the plan\'s rows')

-- ================================================================ item 3: an order given by hand
-- "An order given by hand stays (chat or the orders bar), over the Defaults and over a tactic that is on"
start(true)
tactic('x', { 'pt2 to ledge' })
check(say('tactic x') and at(m.Koten) == 'ledge', '(tactic x sends pt2 to the mark ledge)')
check(say('pt2 to camp') and at(m.Koten) == 'camp' and orders() == 'pt2|place', '3: an order by hand stays over a tactic that is on, kept as pt2|place')
check(say('pt3 defend off') and A.call(m.Sten, 'defend') == 'off' and orders() == 'pt2|place,pt3|join', '3: and over the Defaults')
-- "Turning OFF a tactic does not undo an order the player gave by hand after it"
check(say('tactic x off') and at(m.Koten) == 'camp' and at(m.Paku) == 'camp', '3: tactic x off: pt2 keeps the mark camp the player gave by hand')
-- the owner's example: tactic X sends pt2 to ledge; "pt2 follow"; tactic X off: pt2 keeps following
start(true)
state[m.Koten.id] = { mode = 'follow' }
tactic('x', { 'pt2 to ledge' })
say('tactic x')
check(say('pt2 follow') and at(m.Koten) == 'nil' and orders() == 'pt2|place', '3: "pt2 follow" after tactic x: an order by hand (it differs from what the tactic said)')
passedOn = {}
check(say('tactic x off') and at(m.Koten) == 'nil' and #passedOn == 0, '3: tactic x off: pt2 keeps following, nothing is made again for it')
-- "a hand order takes those members out of every running tactic's record for that kind (so tactic off gives back only what is
-- still the tactic's)"
start(true)
tactic('x', { 'to ledge' })
tactic('y', { 'pt2 to ledge', 'hold' })
say('tactic x')
say('tactic y')
say('pt2 to camp')
local runs = A.record(you).tacticRuns
check(not runs.x.kinds.place[m.Koten.id] and not runs.y.kinds.place[m.Koten.id] and runs.x.kinds.place[m.Oriel.id] and runs.y.kinds.hold[m.Koten.id],
    '3: the order takes pt2 out of every running tactic\'s record of that kind only (its hold stays the tactic\'s)')
check(say('tactic x off') and at(m.Oriel) == 'nil' and at(m.Koten) == 'camp', '3: tactic x off gives back what is still its own (Oriel), not pt2')
check(say('tactic y off') and at(m.Koten) == 'camp' and held(m.Koten) == '--', '3: tactic y off: its hold goes back for pt2, the mark camp stays')
-- "until a reset"
start(true)
check(say('pt2 hold magic') and held(m.Koten) == '-g' and orders() == 'pt2|hold', '(an order by hand: pt2 hold magic)')
say('pt3 to camp')
check(say('reset') and held(m.Koten) == '--' and orders() == 'pt3|place' and at(m.Sten) == 'camp', '3: a bare reset ends the hold given by hand; the place stays')
check(say('reset all') and at(m.Sten) == 'nil' and orders() == '', '3: reset all ends every order given by hand')
say('pt2 defend off')
check(say('reset') and A.call(m.Koten, 'defend') == 'off' and orders() == 'pt2|join', '3: a bare reset keeps the Defaults kinds\' orders (defend)')
-- "or until a tactic is turned on that orders the same kind differently"
start(true)
say('pt2 to camp')
tactic('z', { 'pt2 to ledge' })
check(say('tactic z') and at(m.Koten) == 'ledge' and orders() == '', '3: a tactic turned on that orders the same kind ends the order by hand')
check(say('tactic z off') and at(m.Koten) == 'nil', '3: and turning it off returns to the Defaults, not to the old order')
start(true)
say('pt2 to camp')
tactic('w', { 'pt2 hold' })
check(say('tactic w') and at(m.Koten) == 'camp' and orders() == 'pt2|place', '3: a tactic of another kind leaves it')
-- "An edit of the Defaults row of that kind is a newer word and applies"
start(true)
check(say('pt2 defend off') and orders() == 'pt2|join', '(an order by hand: pt2 defend off)')
local edited = defaults()
local after = { unpack(edited) }
after[#after + 1] = 'pt2 defend on'
A.plan(you).defaultCalls = after
C.defaultsEdited(you, edited, after)
check(A.call(m.Koten, 'defend') == 'on' and orders() == '', '3: a Defaults row of that kind edited: the newer word applies, the order by hand ends')

-- ================================================================ item 4: In force
package.preload['modules/module_utils'] = function() return true end
Module = Module or { new = function() return { addOverride = function() end } end }
local okP, plans = pcall(function()
    assert(loadfile(ROOT .. '/modules/custom/lua/alliance_plans.lua'))()
    return xi.alliance.plans
end)
check(okP and type(plans) == 'table' and type(plans.chips) == 'function', 'alliance_plans.lua loads beside the real calls: ' .. tostring(okP and '' or plans))
local function chips()
    you.lines = {}
    local n = plans.chips(you, A.record(you), (plans.members(you)))
    return n, table.concat(you.lines, '\n')
end
-- "In force lists what differs from the Defaults now: each tactic that is on, and each order given by hand, one chip per (who,
-- kind), with the chat line that made it"
start(true)
tactic('x', { 'pt2 to ledge' })
say('tactic x')
say('pt3 hold magic')
say('pt3 hold melee')
local n, text = chips()
check(n == 2 and text:find('squadpanel:alin|tactic x off|tactic x|all|tactic', 1, true) ~= nil and
    text:find('squadpanel:alin|-|pt3 hold magic; pt3 hold melee|pt3|hold', 1, true) ~= nil, '4: a chip for the tactic on and one for pt3\'s holds (one who and kind, its chat lines): ' .. text)
say('hera hold')
n, text = chips()
check(n == 3 and text:find('|hera hold|hera|hold', 1, true) ~= nil and A.record(you).orders['pt3|hold'].ids[m.Hera.id] == nil,
    '4: a narrower who is a chip of its own (Hera leaves the pt3 chip): ' .. text)
-- "chip only for a difference"
start(true)
say('follow')
say('pt2 defend on')
say('join engage')
n, text = chips()
check(n == 0 and orders() == '', '4: an order that says what the Defaults say is no chip: ' .. text)
say('pt2 defend off')
n, text = chips()
check(n == 1 and text:find('|pt2 defend off|pt2|join', 1, true) ~= nil, '4: one that differs is')
check(say('pt2 defend on') and orders() == '', '4: said back to what the Defaults say: the chip goes')
-- "Removing a chip cancels just that order: the kind returns, for those members, to the Defaults"
start(true)
say('pt2 to camp')
say('pt2 defend off')
local done = C.cancelOrder(you, 'pt2', 'place')
check(done ~= nil and at(m.Koten) == 'nil' and A.call(m.Koten, 'defend') == 'off' and orders() == 'pt2|join', '4: removing pt2|place: pt2 follows again; its defend off stays')
check(C.cancelOrder(you, 'pt2', 'hold') == nil, '4: no such order: nil')
-- "... and to what a tactic still on says"
start(true)
tactic('x', { 'pt2 to ledge' })
say('tactic x')
say('pt2 to camp')
C.cancelOrder(you, 'pt2', 'place')
check(at(m.Koten) == 'ledge' and A.record(you).tacticRuns.x.kinds.place[m.Koten.id], '4: removing the chip while tactic x is on: pt2 goes back to the mark ledge, in its record again')
check(say('tactic x off') and at(m.Koten) == 'nil', '4: and tactic x off then gives it back to the Defaults')
-- "Reset to defaults is /p reset all"
start(true)
tactic('x', { 'pt2 to ledge' })
say('tactic x')
say('pt3 defend off')
check(say('reset all') and orders() == '' and A.tacticsOf(m.Koten).x == nil and A.call(m.Sten, 'defend') == 'on' and select(1, chips()) == 0,
    '4: reset all: no tactic, no order by hand, the Defaults; nothing in force')
-- a member that went home: its orders end
start(true)
say('koten defend off')
A.fire('member', you, { m.Koten }, 'left')
check(orders() == '', 'a member gone home: its orders by hand end')
-- forming, a member coming out, a plan load: the Defaults again
start(true)
say('pt2 defend off')
C.applyDefaults(you, nil, 'plan load')
check(orders() == '' and A.call(m.Koten, 'defend') == 'on', 'a plan loaded (or the alliance formed): the Defaults, no order by hand')

-- ================================================================ the orders list (aldw): built from C.rowKey, never a copy
local list = C.catalogue()
local bad = {}
for _, entry in ipairs(list) do
    for value in string.gmatch(entry.values == '-' and '' or entry.values, '[^,]+') do
        local call = C.orderCall({ call = entry.call }, value)
        local okR, _, kind = pcall(C.rowKey, call, true)
        local id = C.orderOf(call)
        if not okR or (entry.kind == '-' and kind ~= 'once' and kind ~= nil) or (entry.kind ~= '-' and kind ~= entry.kind) or (id ~= entry.id and value ~= 'normal') then
            bad[#bad + 1] = string.format('%s %s (%s, %s)', entry.id, call, tostring(kind), tostring(id))
        end
    end
end
check(#list >= 20 and #bad == 0, 'every entry and value of the orders list: its kind is C.rowKey\'s, and it reads back as that entry: ' .. table.concat(bad, '; '))
local bases = {}
for _, entry in ipairs(list) do
    bases[#bases + 1] = entry.base and entry.kind or nil
end
check(table.concat(bases, ',') == 'place,place,place,place,join,engagedist,tankpos,meleepos,rangedpos,spacing,raisewait,getup,weakness,rest,restfight', 'the base entries: the twelve kinds of the Defaults (2026-12-16: no sleep adds): ' .. table.concat(bases, ','))
check(C.orderOf('stay') == 'here' and select(2, C.orderOf('to ledge')) == 'ledge' and C.orderOf('to marks') == 'tomarks' and select(2, C.orderOf('pt2 join order')) == 'order',
    'C.orderOf: a row read back as an order and a value (a mark by its name)')
check(plans.rowFields('pt2 join order') == 'pt2|join|join|order' and plans.rowFields('follow') == 'all|place|follow|normal' and
    plans.rowFields('koten and mira stand back 15') == 'koten_and_mira|away|standback|15' and plans.rowFields('keep asleep it') == 'all|keepasleep|keepasleep|on', 'aldf fields: who, kind, id, value: ' .. plans.rowFields('koten and mira stand back 15'))
-- the conflict rule (D11): one row per who and kind; a narrower who is no conflict
check(C.rowKey('defend on') == C.rowKey('defend off') and C.rowKey('pt2 defend off') ~= C.rowKey('defend on') and C.rowKey('follow far') == C.rowKey('to marks') and
    C.rowKey('getup safe') == '|getup' and C.rowKey('rest off') == '|rest' and C.rowKey('stand back 15') == '|away', 'D11: the keys of the new rows')

-- ================================================================ the release's words with plans: rows of the Defaults
local rowSet = {}
A.plans = { setRow = function(_, who, kind, call) rowSet[#rowSet + 1] = string.format('%s|%s|%s', who, kind, tostring(call)) end }
local said = function()
    return nil
end

check(C.command(you, 'engage', { 'normal' }, said) and C.command(you, 'follow', { 'far', 'pt2' }, said) and C.command(you, 'fighton', { 'off' }, said) and
    C.command(you, 'idlerest', { 'on' }, said) and C.command(you, 'defend', { 'default', 'pt3' }, said), 'engage, follow, fighton, idlerest, defend: row edits')
check(table.concat(rowSet, ';') == '|join|join defend;pt2|place|follow far;|join|join me;|rest|rest 100;pt3|join|nil', 'the rows: ' .. table.concat(rowSet, ';'))
-- (2026-12-17) !squad defend with members that wait for my order: an answer, the row stays
do
    local rowsKept, told = #rowSet, nil
    local planNow = A.plan(you)
    local keptRows = planNow.defaultCalls
    planNow.defaultCalls = { 'follow', 'join order' }
    check(C.command(you, 'defend', { 'on' }, function(_, text) told = text end) and #rowSet == rowsKept and told:find('only on your order', 1, true) ~= nil, '!squad defend on, "on my order": says so, changes nothing')
    planNow.defaultCalls = { 'follow', 'join me' }
    C.command(you, 'defend', { 'on' }, function() end)
    check(#rowSet == rowsKept + 1, '... from "with me only" it changes the row')
    planNow.defaultCalls = keptRows
end

check(not C.command(you, 'engage', { 'sideways' }, said), 'a word with no such value: the release answers')
PLANS = false
check(not C.command(you, 'engage', { 'normal' }, said), 'without plans: the release command')
PLANS = true

-- ================================================================ review of 2026-12-16, its findings by number
-- 6: what bots.lua reads per bot per turn costs no database read: whether plans are on is kept on the leader's record
start(true)
local asked, realOn = 0, xi.squad.plansOn
xi.squad.plansOn = function()
    asked = asked + 1 -- (the real one may read a server variable: R.bodyMode)
    return PLANS
end
A.fire('plan', you)
for _ = 1, 1000 do
    C.planValue(m.Oriel, you, 'defend')
end
check(asked == 1, string.format('6: 1000 reads of a standing value ask whether plans are on once (was 1000): %d', asked))
check(C.planValue(vee, you, 'defend') == nil and C.planValue(m.Oriel, nil, 'defend') == nil, '6: no leader, or a bot that is not yours: nil')
xi.squad.plansOn = realOn

-- 10: the tick does not build a new plan's rows every second to tell whether the plan's differ (General from your settings)
start(false)
defaults({ 'pt1 defend off' })
local built, realNew = 0, A.newDefaults
A.newDefaults = function(...)
    built = built + 1
    return realNew(...)
end
for t = 1, 10 do
    A.record(you).calls = {} -- (nobody out: the rows decide whether the record ticks)
    A.tick(1000 + t)
end
check(built <= 1, string.format('10: ten ticks compare the rows once (was every tick): %d', built))
A.touch(you)
A.tick(1011)
check(built <= 2, '10: a plan change compares them again')
A.newDefaults = realNew

-- 5: (2026-12-16, F5: changed from D11, a narrower who held whatever the order) the rows are read from the top: the first row
-- that fits a member decides, in the Defaults, a tactic's list and the test whether an order by hand differs
start(false)
defaults({ 'mira defend off', 'pt1 defend on' })
check(A.call(m.Mira, 'defend') == 'off' and A.call(m.Oriel, 'defend') == 'on', '5: "mira defend off" above "pt1 defend on": Mira does not defend')
defaults({ 'pt1 defend on', 'mira defend off' })
check(A.call(m.Mira, 'defend') == 'on', '5: below "pt1 defend on" it decides nothing for her (F5: the first fitting row)')
say('mira defend on')
check(orders() == '', '5: "mira defend on" by hand says what the Defaults say for her: no order')
say('mira defend off')
check(orders() ~= '', '5: "mira defend off" by hand differs from the row that decides for her: an order')
start(false)
tactic('nn', { 'mira rest off', 'rest on' })
say('tactic nn')
check(A.call(m.Mira, 'rest') == 0 and A.call(m.Oriel, 'rest') == 100, '5: in a tactic\'s list too ("mira rest off" before "rest on")')
check(type(C.whoStrength) == 'function' and C.whoStrength('') == 0 and C.whoStrength('pt2') == 1 and C.whoStrength('pt3 healers') == 2 and C.whoStrength('whm') == 2 and
    C.whoStrength('mira') == 3 and C.whoStrength('koten pt2') == 1, '5: the strength of a who: everyone, a party, a job or role, a name')

-- 4: an order's way back into a tactic is that run, not a later one of the same name
start(true)
tactic('aa', { 'hold melee' })
say('pt2 tactic aa')
say('pt2 hold magic')
say('pt2 tactic aa off')
check(orders() == 'pt2|hold' and next(A.record(you).orders['pt2|hold'].back) == nil, '4: the run ended for pt2: the order no longer names it')
say('pt3 tactic aa')
C.cancelOrder(you, 'pt2', 'hold')
check(held(m.Koten) == '--' and held(m.Sten) == 'm-' and not A.record(you).tacticRuns.aa.kinds.hold[m.Koten.id],
    '4: the chip removed: pt2 back to the Defaults, not into pt3\'s later run of aa: ' .. held(m.Koten))

-- 9: no stale chips. (a) an order that says again what would be in force without it ends
start(true)
tactic('t1', { 'hold magic' })
tactic('t2', { 'hold melee' })
say('tactic t1')
say('tactic t2')
say('hold off')
say('tactic t1 off')
check(orders() == 'all|hold', '9a: t2 still on: "hold off" still differs, it stays')
say('tactic t2 off')
check(orders() == '' and held(m.Mira) == '--', '9a: both off: "hold off" is what the Defaults say now: no chip')
-- (b) the who as C.rowKey reads it; holds that add up are one order
start(true)
say('koten and mira hold magic')
say('mira and koten hold melee')
local okC = A.record(you).orders['koten_mira|hold']
check(orders() == 'koten_mira|hold' and okC ~= nil and okC.said == 'hold' and okC.line:find('hold magic', 1, true) ~= nil and okC.line:find('hold melee', 1, true) ~= nil,
    '9b: one order for "koten and mira" however written, saying both holds: ' .. orders() .. ' ' .. tostring(okC and okC.line))
-- (c) a member that moves to another party: its party's order no longer holds for it; its new party's rows do
start(true)
defaults({ 'pt3 defend off' })
say('pt2 hold magic')
say('koten rest off')
A.register(you, m.Koten, 3)
check(held(m.Koten) == '--' and held(m.Paku) == '-g' and not A.record(you).orders['pt2|hold'].ids[m.Koten.id],
    '9c: Koten moved to pt3: pt2\'s hold no longer holds for it')
check(A.call(m.Koten, 'defend') == 'off' and A.call(m.Koten, 'rest') == 0 and orders() == 'koten|rest,pt2|hold',
    '9c: pt3\'s row holds for it now; its own order (by name) stays')

-- (soak of round 2) orders over each other: ending one takes only that one away; what is still in force counts again
start(true)
say('mages hold')
say('healers hold')
check(held(m.Mira) == 'mg' and orders() == 'healers|hold,mages|hold', 'overlap: two orders in force: ' .. orders())
local said = C.cancelOrder(you, 'healers', 'hold')
check(held(m.Mira) == 'mg' and held(m.Lina) == 'mg' and held(m.Wabu) == 'mg' and held(m.Oriel) == '--' and orders() == 'mages|hold' and
    said[#said] == 'mages hold', 'overlap: the x on healers: the White Mages hold as the mages do: ' .. held(m.Mira))
C.cancelOrder(you, 'mages', 'hold')
check(held(m.Mira) == '--' and held(m.Wabu) == '--' and orders() == '', 'overlap: the x on mages: all free')
start(true)
say('mages hold')
say('healers hold')
C.cancelOrder(you, 'mages', 'hold')
check(held(m.Mira) == 'mg' and held(m.Wabu) == '--' and orders() == 'healers|hold', 'overlap: the x on the wider one: the healers go on holding')
C.cancelOrder(you, 'healers', 'hold')
check(held(m.Mira) == '--' and orders() == '', 'overlap: and then they are free')
start(true)
say('mages hold magic')
say('healers hold melee')
check(held(m.Mira) == 'mg', 'overlap: two kinds of hold add up')
C.cancelOrder(you, 'mages', 'hold')
check(held(m.Mira) == 'm-' and held(m.Wabu) == '--', 'overlap: without the mages\' order she holds melee alone: ' .. held(m.Mira))
start(true)
say('mages hold magic')
say('healers hold melee')
say('mira hold off')
check(held(m.Mira) == '--', 'overlap: Mira off')
check(held(m.Lina) == 'mg', 'overlap: Lina on')
C.cancelOrder(you, 'healers', 'hold')
check(held(m.Lina) == '-g' and orders():find('mages|hold', 1, true) ~= nil, 'overlap: back to the mages\' hold of magic: ' .. held(m.Lina))
-- three deep, the middle one ended first
start(true)
say('hold magic')
say('mages hold melee')
say('mira hold')
C.cancelOrder(you, 'mages', 'hold')
check(held(m.Mira) == 'mg' and held(m.Wabu) == '-g', 'overlap: three orders, the middle one ends: ' .. held(m.Mira) .. held(m.Wabu))
C.cancelOrder(you, 'mira', 'hold')
check(held(m.Mira) == '-g' and orders() == 'all|hold', 'overlap: ... then hers: she holds as everyone')
-- the other kinds
for _, case in ipairs({ { 'mages range far', 'healers range mid', 'range' }, { 'mages position behind', 'healers position side', 'side' }, { 'mages support pt2', 'healers support pt3', 'support' },
    { 'mages autoattack off', 'healers autoattack melee', 'autoattack' }, { 'mages away 20', 'healers away 12', 'away' }, { 'mages rest 50', 'healers rest 80', 'rest' }, { 'mages spacing 8', 'healers spacing 5', 'spacing' },
    { 'mages to camp', 'healers to ledge', 'place' } }) do
    start(true)
    local function values(e)
        local out = { tostring(xi.bots.state(e.id) and xi.bots.state(e.id).mode) }
        for key, value in pairs(A.callsOf(e)) do
            out[#out + 1] = string.format('%s=%s', key, tostring(value))
        end

        table.sort(out)
        return table.concat(out, ' ')
    end

    local free = values(m.Mira)
    say(case[1])
    local one = values(m.Mira)
    say(case[2])
    local two, list = values(m.Mira), orders()
    C.cancelOrder(you, 'healers', case[3])
    check(one ~= free and two ~= one and values(m.Mira) == one and orders() == string.format('mages|%s', case[3]),
        string.format('overlap, %s: %s | %s | %s | after the x %s (%s, %s)', case[3], free, one, two, values(m.Mira), list, orders()))
    C.cancelOrder(you, 'mages', case[3])
    check(values(m.Mira) == free and orders() == '', string.format('overlap, %s: and all over: %s (%s)', case[3], values(m.Mira), orders()))
end

-- a tactic below both: it counts again only when both are over
start(true)
tactic('ov', { 'hold magic' })
say('tactic ov')
say('mages hold off')
say('healers hold melee')
C.cancelOrder(you, 'healers', 'hold')
check(held(m.Mira) == '--' and orders() == 'mages|hold', 'overlap over a tactic: back to the mages\' "hold off": ' .. held(m.Mira))
C.cancelOrder(you, 'mages', 'hold')
check(held(m.Mira) == '-g' and orders() == '', 'overlap over a tactic: then to the tactic: ' .. held(m.Mira))
say('tactic ov off')
-- a party's order ends for a member that leaves it: what it was under counts again
start(true)
say('mages hold magic')
say('pt2 hold')
A.register(you, m.Lina, 3)
check(held(m.Lina) == '-g' and held(m.Koten) == 'mg', 'overlap: Lina moved out of pt2: she holds as the mages do: ' .. held(m.Lina))

-- (2026-12-17) a tactic over an order by hand: off again, the order counts again, for every kind
start(true)
tactic('hh', { 'healers hold' })
say('mages hold')
say('tactic hh')
check(held(m.Mira) == 'mg' and orders() == 'mages|hold', 'tactic over an order: both in force: ' .. orders())
say('tactic hh off')
check(held(m.Mira) == 'mg' and held(m.Lina) == 'mg' and held(m.Wabu) == 'mg' and held(m.Oriel) == '--' and orders() == 'mages|hold',
    'tactic over an order: off, the White Mages hold as the mages do: ' .. held(m.Mira))
C.cancelOrder(you, 'mages', 'hold')
check(held(m.Mira) == '--' and orders() == '', 'tactic over an order: and the x on mages frees them')
for _, case in ipairs({ { 'mages range far', 'healers range mid', 'range' }, { 'mages position behind', 'healers position side', 'side' }, { 'mages support pt2', 'healers support pt3', 'support' },
    { 'mages autoattack off', 'healers autoattack melee', 'autoattack' }, { 'mages away 20', 'healers away 12', 'away' }, { 'mages rest 50', 'healers rest 80', 'rest' }, { 'mages spacing 8', 'healers spacing 5', 'spacing' },
    { 'mages to camp', 'healers to ledge', 'place' }, { 'mages join order', 'healers join me', 'join' } }) do
    start(true)
    local function value(e)
        local out = {}
        for key, one in pairs(A.callsOf(e)) do
            out[#out + 1] = string.format('%s=%s', key, tostring(one))
        end

        table.sort(out)
        return table.concat(out, ' ')
    end

    local free = value(m.Lina)
    tactic('hh', { case[2] })
    say(case[1])
    local one = value(m.Lina)
    say('tactic hh')
    local two = value(m.Lina)
    say('tactic hh off')
    check(one ~= free and two ~= one and value(m.Lina) == one and orders() == string.format('mages|%s', case[3]),
        string.format('tactic over an order, %s: %s | %s | %s | off: %s (%s)', case[3], free, one, two, value(m.Lina), orders()))
    say('tactic hh')
    C.cancelOrder(you, 'mages', case[3])
    check(value(m.Lina) == two, string.format('tactic over an order, %s: the order ended under it: the tactic holds on: %s', case[3], value(m.Lina)))
    say('tactic hh off')
    check(value(m.Lina) == free and orders() == '', string.format('tactic over an order, %s: all over: %s', case[3], value(m.Lina)))
end

-- "reset all" for a party, a member that moves, a tactic deleted or renamed
start(true)
tactic('hh', { 'healers hold' })
say('mages hold magic')
say('tactic hh')
C.renameTactic(you, 'hh', 'gg')
A.plan(you).tactics.gg = A.plan(you).tactics.hh
C.endTactic(you, 'gg')
check(held(m.Mira) == '-g' and orders() == 'mages|hold', 'a tactic renamed, then deleted: the order counts again: ' .. held(m.Mira))
start(true)
tactic('hh', { 'healers hold' })
say('pt2 hold magic')
say('tactic hh')
A.register(you, m.Lina, 3)
say('tactic hh off')
check(held(m.Lina) == '--' and held(m.Koten) == '-g', 'Lina left pt2 under the tactic: pt2\'s order is none of hers after it: ' .. held(m.Lina))

-- In force is always true: whatever is said in whatever order, each member has what the newest order or tactic in force says that
-- names it, else the Defaults (holds: all of them, one after the other)
do
    local seed = 7
    local function random(n)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return math.floor(seed / 65536) % n + 1
    end

    local names = { all = {}, mages = {}, healers = {}, pt1 = {}, pt2 = {}, mira = {}, lina = {}, wabu = {} }
    local jobMage, party = { Mira = true, Wabu = true, Paku = true, Lina = true, Hera = true }, { Oriel = 1, Mira = 1, Wabu = 1, Koten = 2, Paku = 2, Lina = 2, Sten = 3, Hera = 3 }
    for name in pairs(party) do
        names.all[name], names.mages[name], names.healers[name] = true, jobMage[name], (name == 'Mira' or name == 'Lina' or name == 'Hera') or nil
        names.pt1[name], names.pt2[name] = party[name] == 1 or nil, party[name] == 2 or nil
    end

    names.mira.Mira, names.lina.Lina, names.wabu.Wabu = true, true, true
    local whos = { 'all', 'mages', 'healers', 'pt1', 'pt2', 'mira', 'lina', 'wabu' }
    local wrong, steps = {}, 0
    local function play(kind, words, first)
        start(true)
        local at, clock, tactics, log = {}, 0, {}, {}
        for n, who in ipairs({ 'healers', 'mages', 'pt2', 'all' }) do
            local name = string.format('r%s', string.sub('abcd', n, n))
            tactics[name] = { who = who, call = string.format('%s%s', who == 'all' and '' or who .. ' ', words[n]) }
            tactic(name, { tactics[name].call })
        end

        for _ = 1, 25 do
            clock, steps = clock + 1, steps + 1
            local pick = random(10)
            if pick <= 5 then
                local who = whos[random(#whos)]
                local line = string.format('%s%s', who == 'all' and '' or who .. ' ', words[random(#words)])
                at[who], log[#log + 1] = clock, line
                say(line)
            elseif pick <= 8 then
                local name = string.format('r%s', string.sub('abcd', random(4), -1):sub(1, 1))
                local on = A.playerTactics(m.Oriel)[name]
                log[#log + 1] = string.format('%s %s', name, on and 'off' or 'on')
                at[name] = clock
                say(string.format('tactic %s%s', name, on and ' off' or ''))
            else
                local keys = {}
                for key in pairs(A.record(you).orders or {}) do keys[#keys + 1] = key end
                table.sort(keys)
                if #keys > 0 then
                    local who = keys[random(#keys)]:match('^(.-)|')
                    log[#log + 1] = 'x ' .. who
                    C.cancelOrder(you, who, kind)
                end
            end

            local inForce = {}
            for _, order in pairs(A.record(you).orders or {}) do
                inForce[#inForce + 1] = { at = at[order.who], who = order.who, line = order.line }
            end

            for name, one in pairs(tactics) do
                inForce[#inForce + 1] = A.playerTactics(m.Oriel)[name] and { at = at[name], who = one.who, line = one.call } or nil
            end

            table.sort(inForce, function(a, b) return a.at < b.at end)
            for name in pairs(party) do
                local want = first
                for _, one in ipairs(inForce) do
                    for line in string.gmatch(names[one.who][name] and one.line or '', '[^;]+') do
                        if kind ~= 'hold' then
                            want = string.match(line, '%d+$')
                        elseif string.find(line, 'off') then
                            want = '--'
                        else
                            local what = string.match(line, 'hold (%a+)')
                            want = string.format('%s%s', (what ~= 'magic' or want:find('m')) and 'm' or '-', (what ~= 'melee' or want:find('g')) and 'g' or '-')
                        end
                    end
                end

                local has = kind == 'hold' and held(m[name]) or tostring(A.call(m[name], kind))
                if has ~= want then
                    wrong[#wrong + 1] = string.format('%s has %s, in force says %s after: %s', name, has, want, table.concat(log, ' / '))
                end
            end

            if #wrong > 0 then
                return
            end
        end
    end

    for _ = 1, 30 do
        play('rest', { 'rest 11', 'rest 22', 'rest 33', 'rest 44', 'rest 55', 'rest 66' }, '100')
        play('hold', { 'hold magic', 'hold melee', 'hold', 'hold magic', 'hold off', 'hold melee' }, '--')
    end

    check(#wrong == 0, string.format('In force is true after %d orders, tactics and ends: %s', steps, tostring(wrong[1])))
end

-- 7: a tactic renamed or deleted while it is on
start(true)
tactic('old', { 'hold magic' })
say('tactic old')
A.plan(you).tactics.new, A.plan(you).tactics.old = A.plan(you).tactics.old, nil
if C.renameTactic ~= nil then C.renameTactic(you, 'old', 'new') end
say('mira hold off')
C.cancelOrder(you, 'mira', 'hold')
check(held(m.Mira) == '-g' and A.tacticsOf(m.Mira).new == true and A.tacticsOf(m.Mira).old == nil, '7: renamed while on: the chip gives Mira back to it')
check(say('tactic new off') and held(m.Mira) == '--' and held(m.Oriel) == '--', '7: and turning it off by its new name gives back what it changed')
start(true)
tactic('gone', { 'hold magic' })
say('tactic gone')
if C.endTactic ~= nil then C.endTactic(you, 'gone') end
check(held(m.Oriel) == '--' and A.tacticsOf(m.Oriel).gone == nil and A.record(you).tacticRuns.gone == nil, '7: deleted while on: off first, its hold back to the Defaults')

-- 2 and 3: Save as changes nothing in play; Load and New put another plan in use: its tactics off, its Defaults, no order
local keepWorking = plans.keepWorking
plans.keepWorking = function() return true end -- (no store here)
start(true)
tactic('t', { 'pt2 hold melee' })
say('tactic t')
say('mira hold magic')
local copy = plans.clean(A.plan(you), true)
copy.name = 'copy2'
plans.use(you, copy, 'plan save as')
check(A.plan(you).name == 'copy2' and held(m.Mira) == '-g' and held(m.Koten) == 'm-' and orders() == 'mira|hold' and A.tacticsOf(m.Koten).t == true,
    '2: Save as: the plan in use is the copy, nothing in play changes (order by hand, tactic on)')
local other = plans.clean({ tactics = { t = { about = '', on = { 'hold magic' } } }, defaultCalls = { 'follow', 'join engage', 'defend off' } }, true)
other.name = 'other'
plans.use(you, other, 'plan load')
check(held(m.Koten) == '--' and held(m.Mira) == '--' and orders() == '' and A.tacticsOf(m.Koten).t == nil and A.record(you).tacticRuns == nil and
    A.call(m.Oriel, 'defend') == 'off', '3: Load: every tactic off, no order by hand, the new plan\'s Defaults (defend off)')
say('tactic t')
local fresh = plans.clean({}, true)
fresh.name = 'fresh'
plans.use(you, fresh, 'plan new')
check(held(m.Oriel) == '--' and A.tacticsOf(m.Oriel).t == nil and select(1, plans.chips(you, A.record(you), (plans.members(you)))) == 0,
    '3: New: the tactics of the plan before are off and out of the chips')
plans.keepWorking = keepWorking

-- 8: the orders list says which entries without values take " off" (and nothing offered is refused)
local offered, refused = {}, {}
for _, entry in ipairs(C.catalogue()) do
    offered[entry.id] = entry.off
    if entry.off and C.check(you, string.format('%s off', entry.call), 'x') ~= nil then
        refused[#refused + 1] = entry.id
    end
end
check(offered.here == false and offered.tomarks == false and offered.kill == false and offered.keepasleep == false and offered.sleep == nil and offered.side == nil and offered.spread == nil and offered.stack == true and
    offered.hold2hr == true and offered.twohour == false and #refused == 0, '8: "off" offered only where it is a call: ' .. table.concat(refused, ','))

-- ================================================================ (2026-12-17) Stop is in force until I attack or engage again
do
    local function stopChips()
        you.lines = {}
        plans.chips(you, A.record(you), (plans.members(you)))
        local found = {}
        for _, line in ipairs(you.lines) do
            found[#found + 1] = line:match('^squadpanel:alin|(.*|stop)$')
        end

        return table.concat(found, ';')
    end

    plans.writeStore = function() return true end -- (no store here: the command saves the plan in use)
    local TEXT = '-|Stopped: until you attack or engage again|'
    start(true)
    check(stopChips() == '', 'stop: nobody told to stop: nothing in force')
    for _, name in ipairs({ 'Koten', 'Paku', 'Lina' }) do
        xi.bots.state(m[name].id).stopped = { zone = 1 }
    end

    check(stopChips() == TEXT .. 'pt2|stop', 'stop: "pt2 stop": in force for pt2: ' .. stopChips())
    xi.bots.state(m.Mira.id).stopped = { zone = 1 }
    local field = stopChips():match('([^|]+)|stop$')
    check(field:find('pt2', 1, true) ~= nil and field:lower():find('mira', 1, true) ~= nil, 'stop: and Mira: ' .. field)
    you.lines = {}
    plans.command(you, { 'inforce', 'off', 'pt2', 'stop' })
    check(state[m.Koten.id].stopped == nil and state[m.Paku.id].stopped == nil and state[m.Mira.id].stopped ~= nil, 'stop: its x for pt2: pt2 fights again, Mira is still stopped')
    plans.command(you, { 'inforce', 'off', 'mira', 'stop' })
    check(stopChips() == '' and state[m.Mira.id].stopped == nil, 'stop: and Mira: nothing in force any more')
    you.lines = {}
    plans.command(you, { 'inforce', 'off', 'pt2', 'stop' })
    check(table.concat(you.lines, ';'):find('None of them is stopped.', 1, true) ~= nil, 'stop: nobody is stopped: it says so: ' .. table.concat(you.lines, ';'))
    for _, e in pairs(m) do
        xi.bots.state(e.id).stopped = { zone = 1 }
    end

    check(stopChips():find(TEXT, 1, true) == 1, 'stop: for everyone')
    local whoAll = stopChips():match('([^|]+)|stop$')
    plans.command(you, { 'inforce', 'off', whoAll, 'stop' })
    check(stopChips() == '', 'stop: the x of that line ends it for all (' .. whoAll .. ')')
    -- the x of an attack ends that order alone: no stop
    for _, e in pairs(m) do
        xi.bots.state(e.id).order = tiamat.id
    end

    plans.command(you, { 'inforce', 'off', 'pt2', 'attack' })
    check(state[m.Koten.id].order == nil and state[m.Koten.id].stopped == nil and state[m.Oriel.id].order == tiamat.id, 'attack: its x for pt2: that order is over, they are not stopped')
    you:setLocalVar('SQUAD_ATTACK_TARGET', 5)
    plans.command(you, { 'inforce', 'off', 'all', 'attack' })
    check(state[m.Oriel.id].order == nil and you:getLocalVar('SQUAD_ATTACK_TARGET') == 0, 'attack: for all: a !squad attack too')
end

realPrint(string.format('test_alliance_inforce: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
