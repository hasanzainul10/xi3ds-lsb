-- Alliances (2026-12-15): a tactic is a phase of the fight the player defines and calls with one press. Turned on, its rules
-- gate goes first, then the calls of its list, in order, now; off, the gate goes and what its calls changed goes back to the
-- plan's Defaults, then the tactics still on are made again (alliance_calls.lua CALL.tactic, runList, release, C.restore,
-- C.applyDefaults, C.check). The real alliance.lua, alliance_calls.lua and custom/v2/words.lua against stand-in
-- characters (the harness of test_alliance_calls_words.lua). Without plans (xi.squad.plansOn absent: a player whose squadmates
-- are Classic): no order is kept as given by hand; test_alliance_inforce.lua has what plans add.
--   luajit test_alliance_tactics.lua <server root>
local ROOT = assert(arg[1], 'usage: test_alliance_tactics.lua <server root>')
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

-- ---------------------------------------------------------------- on and off: the gate, then the list, one answer
world(true)
tactic('fb', { 'hold', 'support pt1' })
answers = {}
check(say('tactic fb') and A.tacticsOf(m.Oriel).fb == true, 'tactic fb: the gate is on')
check(held(m.Oriel) == 'mg' and held(m.Sten) == 'mg' and A.call(m.Mira, 'support') == 1 and A.call(m.Lina, 'support') == 1,
    'and its on-list ran: hold for everyone, the healers support pt1')
check(#answers == 1 and answered('fb on: hold; support pt1'), 'one answer that names what was done: ' .. tostring(answers[1]))
answers = {}
check(say('tactic fb') and #answers == 1 and answered('tactic fb is already on'), 'called again while on: said, nothing runs')
A.clearCall(you, A.all(you), 'hold')
answers = {}
say('tactic fb')
check(held(m.Oriel) == '--', 'already on: the list did not run again (the hold ended by hand stays ended)')
answers = {}
check(say('tactic fb off') and A.tacticsOf(m.Oriel).fb == nil and A.call(m.Mira, 'support') == nil and held(m.Oriel) == '--' and #answers == 1 and
    answered('fb off: back to the Defaults for holds, support'), 'tactic fb off: the gate goes, what it changed is back to the Defaults, one answer: ' .. tostring(answers[1]))
answers = {}
check(say('tactic fb off') and answered('tactic fb is already off') and #answers == 1, 'off while off: said, nothing runs')

-- a tactic with no lists answers as before
tactic('plain')
answers = {}
check(say('tactic plain') and answered('tactic plain on') and A.tacticsOf(m.Oriel).plain, 'a tactic with no calls: as before')
say('tactic plain off')

-- ---------------------------------------------------------------- who: the tactic call's who is the who of its calls
world(true)
tactic('fb', { 'hold', 'mages hold magic' })
answers = {}
check(say('pt2 tactic fb') and A.tacticsOf(m.Koten).fb and not A.tacticsOf(m.Oriel).fb, 'pt2 tactic fb: the gate for pt2 only')
check(held(m.Koten) == 'mg' and held(m.Paku) == 'mg' and held(m.Oriel) == '--' and held(m.Wabu) == '-g' and held(m.Sten) == '--',
    'hold went to pt2; "mages hold magic" names its own who and reached the mages of every party')
check(#answers == 1 and answered('pt2: fb on: pt2 hold; mages hold magic'), 'one answer with the who in front: ' .. tostring(answers[1]))

-- (item 5) a party-wide tactic reaches a member that joins the party later: its gate, not a re-run of the list
local late = entity(40, 'Zeno', 1, JOB.WAR)
late.bot = true
table.insert(m.Koten.party, late)
late.party, late.alliance = m.Koten.party, m.Koten.alliance
A.register(you, late, 2)
check(A.tacticsOf(late).fb == true and held(late) == '--', 'a member that joins pt2 later has the tactic on (its gate), and no hold from the list')
local other = entity(41, 'Yuki', 1, JOB.WAR)
other.bot = true
other.party, other.alliance = m.Sten.party, m.Sten.alliance
A.register(you, other, 3)
check(A.tacticsOf(other).fb == nil, 'one that joins pt3 does not')
check(say('pt2 reset tactics') and A.tacticsOf(late).fb == nil and A.tacticsOf(m.Koten).fb == nil, 'pt2 reset tactics: the party\'s tactic ends')
local later = entity(42, 'Xan', 1, JOB.WAR)
later.bot = true
later.party, later.alliance = m.Koten.party, m.Koten.alliance
A.register(you, later, 2)
check(A.tacticsOf(later).fb == nil, 'and a member that joins pt2 after that has none')
-- a job, not a whole party: the members it reaches only
world(true)
tactic('fb', {})
say('whm tactic fb')
local late2 = entity(43, 'Wen', 1, JOB.WHM)
late2.bot = true
late2.party, late2.alliance = m.Oriel.party, m.Oriel.alliance
A.register(you, late2, 1)
check(A.tacticsOf(m.Mira).fb and A.tacticsOf(m.Lina).fb and not A.tacticsOf(m.Oriel).fb and A.tacticsOf(late2).fb == nil,
    'whm tactic fb: the White Mages out now, not one that comes later')

-- ---------------------------------------------------------------- problems: said, and the rest still runs
world(true)
A.marks = { CALLS = { to = function(_, _, args)
    if args[1] == 'ledge' then
        return 'to ledge'
    end

    return nil, string.format('no mark %s here', args[1])
end } }
tactic('fb', { 'to nowhere', 'hold', 'pt3 support pt1' })
answers = {}
check(say('tactic fb') and held(m.Oriel) == 'mg' and A.call(m.Hera, 'support') == 1, 'a call that fails does not stop the rest')
check(#answers == 1 and answered('fb on: hold; pt3 support pt1 | to nowhere: no mark nowhere here'), 'the problem is named in the one answer: ' .. tostring(answers[1]))
A.marks = nil

-- a long list: the calls done are counted, the problems kept
world(true)
tactic('fb', { 'hold', 'support pt1', 'mb thunder', 'keep asleep it', 'assist off', 'kill off', 'bogus words here' })
answers = {}
say('tactic fb')
check(#answers == 1 and answered('bogus words here: not a call'), 'a call that is no call is a problem: ' .. tostring(answers[1]))

-- ---------------------------------------------------------------- a list may call another tactic, never one running
world(true)
tactic('x', { 'tactic y' })
tactic('y', { 'tactic x', 'hold' })
answers = {}
check(say('tactic x') and A.tacticsOf(m.Oriel).x and A.tacticsOf(m.Oriel).y and held(m.Oriel) == 'mg', 'x calls y: both on, y\'s hold ran')
check(#answers == 1 and answered('x on'), 'one answer: ' .. tostring(answers[1]))
check(C.running == nil, 'nothing is left running after the press')
answers = {}
check(say('tactic x off') and not A.tacticsOf(m.Oriel).x and not A.tacticsOf(m.Oriel).y and held(m.Oriel) == '--', 'x off turns y off (its list turned it on), and y\'s hold is back to the Defaults')

-- ---------------------------------------------------------------- reset tactics and "tactic off": back to the Defaults
world(true)
tactic('fb', { 'hold' })
say('tactic fb')
answers = {}
check(say('reset tactics') and not A.tacticsOf(m.Oriel).fb and held(m.Oriel) == '--' and answered('reset: no tactics; fb off: back to the Defaults for holds'),
    'reset tactics: off, and what it changed is back to the Defaults: ' .. tostring(answers[1]))
say('tactic fb')
answers = {}
check(say('reset all') and not A.tacticsOf(m.Oriel).fb and held(m.Oriel) == '--', 'reset all: the tactic ends')
tactic('fb2', { 'hold magic' })
say('tactic fb')
say('tactic fb2')
answers = {}
check(say('tactic off') and held(m.Oriel) == '--' and answered('tactics off; fb off: back to the Defaults for holds; fb2 off: back to the Defaults for holds'),
    '"tactic off" (all of them): every one back to the Defaults: ' .. tostring(answers[1]))

-- ---------------------------------------------------------------- the session record gets a line
world(true)
local recorded = {}
xi.record = { sessions = { [1] = true }, read = function(_, text) recorded[#recorded + 1] = text end }
tactic('fb', { 'hold' })
say('tactic fb')
local seen = false
for _, line in ipairs(recorded) do
    seen = seen or line:find('tactic fb on ran its list: hold', 1, true) ~= nil
end
check(seen, 'the record has the line of what the tactic called')
xi.record = nil

-- ---------------------------------------------------------------- C.check: is it a call a tactic may make? nothing is done
world(true)
answers = {}
local before = A.record(you).calls
for _, line in ipairs({ 'hold', 'hold melee', 'hold magic', 'hold 2hr', 'go', 'pt2 hold melee', 'mages away 20', 'away 25', 'to ledge', 'to marks',
    'layout fight', 'follow', 'stay', 'spread', 'spread 6', 'stack', 'side', 'front', 'keep asleep it', 'keep asleep off', 'assist off', 'assist on',
    'kill off', 'support pt1', 'support off', 'mb thunder', 'mb off', 'tactic other', 'tactic other off', 'pt2 and pt3 to ledge', 'whm follow',
    'Mira hold', 'away off', 'reset', 'reset tactics', 'stop melee', 'all 2hr', 'tank swap', 'Koten tank' }) do
    check(C.check(you, line, 'fb') == nil, 'a call a tactic may make: ' .. line)
end

for _, pair in ipairs({ { 'release all yes', 'release' }, { 'Mira release yes', 'release' }, { 'readycheck', 'ready check' }, { 'reset all', 'reset all' },
    { 'tactic fb', 'does not call itself' }, { 'tactic fb off', 'does not call itself' }, { 'hold the line', 'does not read' }, { 'hello there', 'not a call' },
    { 'back', 'back is no call' }, { 'tactic sleepadds', 'no switch now' }, { 'sleep adds', 'no switch now' }, { 'pt2 sleep adds off', 'no switch now' }, { 'assist maybe', 'does not read' }, { '/p hold', 'without' }, { 'mb purple', 'does not read' } }) do
    local why = C.check(you, pair[1], 'fb')
    check(why ~= nil and why:find(pair[2], 1, true) ~= nil, string.format('refused: %s (%s)', pair[1], tostring(why)))
end

check(#answers == 0 and held(m.Oriel) == '--' and A.record(you).calls == before and next(A.playerTactics(m.Oriel)) == nil, 'checking did nothing and said nothing')
world(false)
check(C.check(you, 'hold', 'fb') == nil and A.record(you) == nil, 'a check makes no record')
-- a name the line-up holds for a member at home
world(true)
A.plan(you).lineup[2][#A.plan(you).lineup[2] + 1] = 'zed'
check(C.check(you, 'zed hold', 'fb') == nil, 'a member lined up and not out: its name is a who')

-- ================================================================ code review 2026-12-15
-- a tactic whose on-list ends the other tactics stays on itself
world(true)
tactic('old', { 'hold' })
tactic('phase2', { 'tactic off', 'hold magic' })
say('tactic old')
answers = {}
check(say('tactic phase2') and A.tacticsOf(m.Oriel).phase2 == true and A.tacticsOf(m.Oriel).old == nil and held(m.Oriel) == '-g',
    '"tactic off" in a list ends the other tactics (back to the Defaults), not the one being turned on: ' .. tostring(answers[1]))
tactic('phase3', { 'reset tactics' })
answers = {}
check(say('tactic phase3') and A.tacticsOf(m.Oriel).phase3 == true and A.tacticsOf(m.Oriel).phase2 == nil,
    '"reset tactics" in an on-list likewise: ' .. tostring(answers[1]))
check(C.running == nil, 'nothing is left running')

-- a call no tactic may make never runs from a list (a plan from a share code is not typed through "on add")
world(true)
tactic('bad', { 'release all yes', 'reset all', 'ready check', 'hold' })
answers = {}
check(say('tactic bad') and held(m.Oriel) == 'mg' and A.tacticsOf(m.Oriel).bad == true, 'the barred calls did not run (reset all would have ended the tactic), the rest did')
check(#answers == 1 and count('bad on: 1 call | release all yes: release needs its own') == 1 and count('reset all: reset all ends every call itself') == 1,
    'and they are named as problems (a long answer counts the calls done): ' .. tostring(answers[1]))
check(C.barred('pt2 release all yes') ~= nil and C.barred('mira and koten readycheck') ~= nil and C.barred('healers reset all') ~= nil and
    C.barred('tactic bad', 'bad') ~= nil and C.barred('back') ~= nil, 'C.barred: told from the words alone, behind any who')
check(C.barred('pt2 hold magic') == nil and C.barred('reset') == nil and C.barred('reset tactics') == nil and C.barred('tactic other', 'bad') == nil and
    C.barred('to ledge') == nil and C.barred('nonsense words') == nil, 'and nothing else is barred by it')

-- the who in front of a tactic is not put in front of a call that is for everyone
world(true)
tactic('burn', { 'kill off', 'hold' })
answers = {}
check(say('pt2 tactic burn') and held(m.Koten) == 'mg' and held(m.Oriel) == '--', 'pt2 tactic burn: the hold is for pt2')
check(#answers == 1 and count('primary target is for everyone') == 0 and count('pt2 kill off') == 0 and count('kill off') == 1,
    'kill off is called as it stands, and is not listed as a problem: ' .. tostring(answers[1]))

-- a call that is turned down is a problem, not "done"
world(true)
tactic('sw', { 'pt2 tank swap', 'pt2 kill off', 'hold' })
answers = {}
check(say('tactic sw') and held(m.Oriel) == 'mg', 'the rest runs')
check(#answers == 1 and count('sw on: 1 call | pt2 tank swap: tank swap is for the tanks') == 1 and count('pt2 kill off: the primary target is fo') == 1,
    'the calls turned down are named as problems, only the hold counts as done: ' .. tostring(answers[1]))

-- ================================================================ 2026-12-15: off returns to the plan's Defaults
-- (the owner: "shouldn't turning it off simply reverse what it did when turning it on?")
local function standIn(sent)
    local stand = { CALLS = {}, get = function(_, _, name) return (name == 'camp' or name == 'ledge') and { x = 0, y = 0, z = 0 } or nil end }
    for _, word in ipairs({ 'to', 'layout', 'away', 'side', 'front', 'spread', 'stack' }) do
        stand.CALLS[word] = function(controller, members, args)
            sent[#sent + 1] = string.format('%s %s', word, table.concat(args, ' '))
            if args[1] == 'nowhere' then
                return nil, 'no mark nowhere here'
            end

            A.setCall(controller, members, word, args[1] or true)
            return string.format('%s ok', word)
        end
    end

    return stand
end
local function duty(e) return e.vars.ALLY_SLEEP or 0 end

-- a new plan's Defaults: the two rows, as a record makes them (2026-12-16: no sleep adds)
world(true)
local rows = A.plan(you).defaultCalls
check(type(rows) == 'table' and #rows == 2 and rows[1] == 'follow' and rows[2] == 'assist on', 'a new plan\'s Defaults: follow, assist on')

-- positions, holds and assist go back for the members the tactic reached; the others keep what they have
world(true)
local sent = {}
A.marks = standIn(sent)
check(say('Oriel away 15') and A.call(m.Oriel, 'away') == '15', '(by hand: Oriel stands back 15)')
check(say('pt3 mb thunder') and A.call(m.Sten, 'mb') ~= nil, '(by hand: pt3 bursts thunder)')
tactic('move', { 'pt2 away 20', 'pt2 to ledge', 'pt2 assist off', 'hold' })
check(say('tactic move') and A.call(m.Koten, 'away') == '20' and A.assists(m.Koten) == false and held(m.Oriel) == 'mg',
    'move on: pt2 stands back 20, waits for orders; everyone holds')
state[m.Koten.id] = { mode = 'stay' }
passedOn, answers = {}, {}
check(say('tactic move off') and A.call(m.Koten, 'away') == nil and A.call(m.Paku, 'away') == nil and A.assists(m.Koten) == true and
    held(m.Oriel) == '--' and held(m.Sten) == '--', 'move off: pt2 follows again, assists; nobody holds')
check(A.call(m.Oriel, 'away') == '15', 'Oriel was not reached by "pt2 away 20": its own away 15 stays')
check(A.call(m.Sten, 'mb') ~= nil, 'a call of another kind set by hand (pt3 mb thunder) survives')
check(#passedOn == 1 and passedOn[1].line == 'follow' and passedOn[1].to == 'Koten', 'the Defaults\' follow goes as a call only to the member told to stay: ' ..
    (passedOn[1] and passedOn[1].to or 'none'))
check(#answers == 1 and answered('move off: back to the Defaults for positions, holds, join fights'), 'one answer: ' .. tostring(answers[1]))

-- a hand change of the same kind for a member the tactic reached ends when the tactic goes off
check(say('tactic move') and say('Koten away 5') and say('tactic move off') and A.call(m.Koten, 'away') == nil,
    'a hand change of the same kind, for a member it reached, goes back to the Defaults with it')

-- two tactics on, one off: the other one's calls are made again
world(true)
tactic('t1', { 'hold magic' })
tactic('t2', { 'hold' })
say('tactic t1')
say('tactic t2')
check(held(m.Oriel) == 'mg', 't1 and t2 on: everyone holds both')
answers = {}
check(say('tactic t2 off') and held(m.Oriel) == '-g' and held(m.Koten) == '-g' and A.tacticsOf(m.Oriel).t1 == true and
    answered('made again: hold magic'), 't2 off: t1, still on, holds magic again: ' .. tostring(answers[1]))
check(say('tactic t1 off') and held(m.Oriel) == '--', 't1 off: the Defaults hold nothing')
-- the order they were turned on: the later one wins where both speak
tactic('a1', { 'hold magic' })
tactic('a2', { 'hold melee off' })
tactic('a3', { 'hold' })
say('tactic a1') say('tactic a2') say('tactic a3')
check(say('tactic a3 off') and held(m.Oriel) == '-g', 'a3 off: a1 then a2 made again, in the order they were turned on')

-- the Defaults' own rows: "pt2 hold magic" stands when no tactic is on
world(true)
A.plan(you).defaultCalls = { 'follow', 'assist on', 'pt2 hold magic' }
tactic('all', { 'hold' })
say('tactic all')
check(say('tactic all off') and held(m.Koten) == '-g' and held(m.Oriel) == '--', 'off: pt2 back to the Defaults\' "pt2 hold magic", pt1 to no hold')

-- a call that happens once is not undone
world(true)
tactic('swap', { 'Wabu tank', 'hold' })
check(say('tactic swap') and A.mainTank(you) == m.Wabu, 'Wabu tank: Wabu is the main tank')
check(say('tactic swap off') and A.mainTank(you) == m.Wabu and held(m.Oriel) == '--', 'off: the hold goes back, the tank stays as called')
local _, onceKind = C.check(you, 'all 2hr', 'x')
local _, swapKind = C.check(you, 'tank swap', 'x')
local _, holdKind = C.check(you, 'pt2 hold magic', 'x')
local _, awayKind = C.check(you, 'mages away 20', 'x')
local _, killKind = C.check(you, 'kill off', 'x')
check(onceKind == 'once' and swapKind == 'once' and holdKind == 'hold' and awayKind == 'away' and killKind == 'kill', 'C.check says the kind of a call')

-- the kill order: the monsters a tactic put in go out with it, one set by hand stays
world(true)
check(say('kill crab') and #A.kill(you) == 1, '(by hand: kill the crab)')
tactic('k', { 'kill it' })
check(say('tactic k') and #A.kill(you) == 2, 'k on: Tiamat in the kill order too')
check(say('tactic k off') and #A.kill(you) == 1 and A.kill(you)[1] == crab.id, 'k off: Tiamat out again, the crab stays')

-- reset all applies the Defaults
world(true)
A.plan(you).defaultCalls = { 'follow', 'assist off', 'pt2 hold magic' }
say('hold')
answers = {}
check(say('reset all') and held(m.Koten) == '-g' and held(m.Oriel) == '--' and A.assists(m.Oriel) == false and duty(m.Wabu) == 1,
    'reset all: the Defaults (no assist, pt2 holds magic): ' .. tostring(answers[1]))
check(answered('reset all: no calls; Defaults: follow, assist off (+1 more)'), 'and it names them')

-- form applies the Defaults; a member that comes out later gets them; a problem is said in one line
world(true)
A.plan(you).defaultCalls = { 'follow', 'assist on', 'pt3 hold', 'pt1 to nowhere' }
A.marks = standIn({})
answers = {}
A.setFormed(you)
check(held(m.Sten) == 'mg' and held(m.Hera) == 'mg' and held(m.Oriel) == '--', 'form: the Defaults\' "pt3 hold"')
check(#answers == 1 and answered('defaults: pt1 to nowhere: no mark nowhere here'), 'a problem of the Defaults is said in one line: ' .. tostring(answers[1]))
local newcomer = entity(44, 'Ruu', 1, JOB.WAR)
newcomer.bot = true
newcomer.party, newcomer.alliance = m.Sten.party, m.Sten.alliance
table.insert(m.Sten.party, newcomer)
table.insert(m.Sten.alliance, newcomer)
A.register(you, newcomer, 3)
A.fire('member', you, { newcomer }, 'out')
check(held(newcomer) == 'mg', 'a member that comes out in pt3 for the first time gets the Defaults')
say('pt3 hold off')
A.fire('member', you, { m.Sten }, 'out')
check(held(m.Sten) == '--', 'one back from another area keeps what it has')
A.marks = nil

-- the session record: Defaults applied, and what a tactic's off gave back
world(true)
local lines = {}
xi.record = { sessions = { [1] = true }, read = function(_, text) lines[#lines + 1] = text end }
tactic('fb', { 'hold' })
say('tactic fb')
say('tactic fb off')
say('reset all')
local offLine, defLine = false, false
for _, line in ipairs(lines) do
    offLine = offLine or line:find('tactic fb off for 8: back to the Defaults', 1, true) ~= nil
    defLine = defLine or line:find('defaults applied (reset all) for 8: follow; assist on', 1, true) ~= nil
end
check(offLine and defLine, 'the record says what a tactic\'s off gave back, and when the Defaults were applied')
xi.record = nil

-- a tactic with no calls: off says so plainly
world(true)
tactic('none', {})
say('tactic none')
answers = {}
check(say('tactic none off') and answered('tactic none off') and #answers == 1, 'a tactic that calls nothing: "tactic none off"')

-- ================================================================ code review of the Defaults, 2026-12-15
local function defaults(rows)
    local list = { 'follow', 'assist on' }
    for _, row in ipairs(rows or {}) do
        list[#list + 1] = row
    end

    A.plan(you).defaultCalls = list
end

-- 1: a row made again for some members only reads its who-words against everyone
world(true)
defaults({ 'mira and koten hold magic' })
say('reset all')
check(held(m.Mira) == '-g' and held(m.Koten) == '-g', '(the Defaults: Mira and Koten hold magic)')
tactic('k', { 'koten hold' })
say('tactic k')
answers = {}
check(say('tactic k off') and held(m.Koten) == '-g' and held(m.Mira) == '-g' and count('not a call') == 0,
    '1: made again for Koten alone, "mira and koten hold magic" is still a call: ' .. tostring(answers[1]))
check(C.lineFor(you, 'mira and koten hold melee', { [m.Koten.id] = true }) == nil and held(m.Koten) == 'mg' and held(m.Mira) == '-g',
    '1: C.lineFor: the who read against everyone, only Koten reached')

-- 2: a member whose calls were dropped gets the Defaults again when it comes out
world(true)
defaults({ 'pt3 hold' })
say('reset all')
check(held(m.Sten) == 'mg', '(the Defaults: pt3 holds)')
A.unregister(m.Sten)
check(held(m.Sten) == '--', '(Sten let go: its calls are gone)')
A.register(you, m.Sten, 3)
A.fire('member', you, { m.Sten }, 'out')
check(held(m.Sten) == 'mg', '2: let go and back: it comes out with the Defaults again')
-- a member not out at a load gets them when it comes out
local stenAt
for i, e in ipairs(m.Sten.alliance) do
    stenAt = e == m.Sten and i or stenAt
end
table.remove(m.Sten.alliance, stenAt)
defaults({ 'pt3 hold magic' })
C.applyDefaults(you, nil, 'plan load')
table.insert(m.Sten.alliance, m.Sten)
A.fire('member', you, { m.Sten }, 'out')
check(held(m.Sten) == '-g', '2: a member not out at a plan load gets that plan\'s Defaults when it comes out')

-- 3: the run ends: every member its calls changed goes back, also one the off call did not reach
world(true)
tactic('x', { 'hold', 'pt3 hold magic' })
say('pt2 tactic x')
check(held(m.Koten) == 'mg' and held(m.Sten) == '-g' and held(m.Oriel) == '--', '(pt2 tactic x: pt2 holds, pt3 holds magic)')
check(say('pt2 tactic x off') and held(m.Koten) == '--' and held(m.Sten) == '--', '3: off for pt2, the run ends: pt3 is back to the Defaults too')
check(A.record(you).tacticRuns.x == nil, '3: and the run is gone')
say('pt2 tactic x')
check(say('pt2 reset all') and held(m.Koten) == '--' and held(m.Sten) == '--' and A.record(you).tacticRuns.x == nil,
    '3: "pt2 reset all" ends the run: pt3 is back to the Defaults too')

-- 4: the alliance ends: the runs go with the tactics, and the next form makes none of their calls
world(true)
tactic('x', { 'hold' })
say('tactic x')
A.end_(you)
check(A.record(you).tacticRuns == nil, '4: the breakup drops the runs')
for _, name in ipairs({ 'Oriel', 'Mira', 'Wabu', 'Koten', 'Paku', 'Lina', 'Sten', 'Hera' }) do
    A.register(you, m[name], A.partyOf(m[name]))
end
A.setFormed(you)
check(held(m.Oriel) == '--' and held(m.Koten) == '--' and next(A.playerTactics(m.Oriel)) == nil, '4: formed again: the tactic is off, its hold is not made')
-- (second review 2026-12-15, finding 5) a run's calls are made again while it is on for anyone, for the members its calls hold
world(true)
tactic('x', { 'pt3 hold magic' })
tactic('y', { 'hold' })
say('pt2 tactic x')
say('tactic y')
check(say('tactic y off') and held(m.Sten) == '-g' and held(m.Koten) == '--', 'R5: y off: x is on for pt2, its "pt3 hold magic" holds pt3 again')
say('hold')
check(say('reset') and held(m.Sten) == '-g' and held(m.Hera) == '-g' and held(m.Oriel) == '--', 'R5: a bare reset: x still on, pt3 holds magic again')
check(say('pt2 tactic x off') and held(m.Sten) == '--', 'R5: x off for pt2 (the run ends): pt3 back to the Defaults')
tactic('z', { 'hold magic' })
say('tactic z')
say('pt2 tactic z off')
say('hold')
check(say('reset') and held(m.Koten) == '--' and held(m.Oriel) == '-g', 'R5: z turned off for pt2 only: a reset makes its call again for the others, not for pt2')

-- 5: the Defaults for a member that comes out in a plain party, and after a load with nobody out
world(false)
defaults({ 'pt1 assist off' })
C.applyDefaults(you, nil, 'plan load')
check(A.assists(m.Oriel) == false, '(a plain party: the Defaults say pt1 assist off)')
local joiner = entity(45, 'Tavi', 1, JOB.WAR)
joiner.bot = true
joiner.party = you.party
table.insert(you.party, joiner)
A.fire('member', you, { joiner }, 'out')
check(A.assists(joiner) == false, '5: a member that comes out in a plain party gets the Defaults')
world(false)
local party = you.party
you.party = { you }
A.plan(you).defaultCalls = { 'follow', 'assist off' }
C.applyDefaults(you, nil, 'plan load')
you.party = party
for _, e in ipairs(party) do
    e.vars.ALLIANCE_SEEN = 0
end
A.tick(1000)
check(A.assists(m.Oriel) == false and A.assists(m.Mira) == false, '5: loaded with nobody out: the members get the Defaults as they come out (the tick)')

-- 6: a call is recorded for the members it changed, not for everyone a line with no who could mean
world(true)
check(say('Oriel support pt2') and A.call(m.Oriel, 'support') == 2, '(by hand: Oriel supports pt2)')
tactic('s', { 'support pt1' })
say('tactic s')
check(A.call(m.Mira, 'support') == 1 and A.call(m.Oriel, 'support') == 2, '(s on: the healers support pt1)')
check(say('tactic s off') and A.call(m.Mira, 'support') == nil and A.call(m.Oriel, 'support') == 2,
    '6: s off: the healers back to the Defaults; Oriel\'s own call stays')

-- 7: a plan loaded puts every kind back, also one the new plan does not name
world(true)
defaults({ 'hold 2hr' })
say('reset all')
check(A.call(m.Oriel, 'hold2hr') == true, '(the old plan: hold 2hr)')
A.usePlan(you, {})
C.applyDefaults(you, nil, 'plan load')
check(A.call(m.Oriel, 'hold2hr') == nil and A.call(m.Koten, 'hold2hr') == nil, '7: the new plan\'s Defaults: no 2hr hold')

-- 9: a bare reset makes the Defaults' rows (and the tactics still on) of the kinds it ended again
world(true)
defaults({ 'pt2 hold magic', 'pt3 mb thunder' })
say('reset all')
say('hold')
answers = {}
check(say('reset') and held(m.Koten) == '-g' and held(m.Oriel) == '--' and A.call(m.Sten, 'mb') ~= nil,
    '9: reset: the Defaults\' pt2 hold magic and pt3 mb thunder hold again: ' .. tostring(answers[1]))
check(answered('made again: pt2 hold magic; pt3 mb thunder'), '9: and the answer says so: ' .. tostring(answers[1]))
tactic('h', { 'hold melee' })
say('tactic h')
say('reset')
check(held(m.Oriel) == 'm-' and held(m.Koten) == 'mg', '9: a tactic still on: its hold melee holds again')

-- 14: an edit of a Defaults row takes effect at once for the members out, row 2 as every row
world(true)
local before = { 'follow', 'assist on', 'pt3 hold' }
A.plan(you).defaultCalls = before
say('reset all')
local after = { 'follow', 'assist off', 'pt2 hold magic' }
A.plan(you).defaultCalls = after
local made, wrong, out = C.defaultsEdited(you, before, after)
check(A.assists(m.Oriel) == false and A.call(m.Oriel, 'assist') == 'off' and held(m.Koten) == '-g' and held(m.Sten) == '--' and out == 8 and #wrong == 0,
    '14: row 2 to assist off, pt3 hold out, pt2 hold magic in: in force now: ' .. table.concat(made, '; '))
check(say('Oriel hold melee') and C.defaultsEdited(you, after, after) and held(m.Oriel) == 'm-', '14: an edit that changes no row leaves the calls alone')

-- one row per who and kind: C.rowKey
for text, key in pairs({ ['pt2 hold magic'] = 'pt2|hold', hold = '|hold', ['party 2 hold'] = 'pt2|hold', ['all hold'] = '|hold', go = '|hold',
    ['koten and mira to ledge'] = 'koten mira|place', stay = '|place', follow = '|place', ['layout air'] = '|place', ['away 20'] = '|away',
    side = '|side', front = '|side', ['hold 2hr'] = '|hold2hr', ['pt3 assist off'] = 'pt3|join',
    ['stop melee'] = '|hold', ['healers support pt1'] = 'healers|support', ['mb thunder'] = '|mb' }) do
    check(C.rowKey(text) == key, string.format('C.rowKey(%s) = %s: %s', text, key, tostring(C.rowKey(text))))
end
for _, text in ipairs({ 'kill it', 'all 2hr', 'tactic x', 'tank swap', 'keep asleep crab', 'hello there', 'sleep adds', 'sleep adds off' }) do
    check(C.rowKey(text) == nil, string.format('C.rowKey(%s): no rule', text))
end

-- ================================================================ second review of the Defaults, 2026-12-15
-- R1: the alliance breaks up: the members left in your party get the Defaults again
world(true)
defaults({ 'pt1 hold magic' })
A.plan(you).defaultCalls[2] = 'assist off'
say('reset all')
check(A.assists(m.Oriel) == false and held(m.Mira) == '-g', '(the Defaults: assist off, pt1 holds magic)')
for _, e in ipairs({ m.Koten, m.Paku, m.Lina, m.Sten, m.Hera }) do
    e.alliance = nil
end
for _, e in ipairs({ you, m.Oriel, m.Mira, m.Wabu }) do
    e.alliance = nil
end
A.end_(you)
check(A.assists(m.Oriel) == false and A.assists(m.Wabu) == false and held(m.Mira) == '-g', 'R1: after the breakup pt1 keeps the Defaults (assist off, hold magic)')
check(A.call(m.Koten, 'assist') == nil and held(m.Koten) == '--', 'R1: a member that left the party gets no call')

-- R2: one row per who and kind: spread / stack and bring are kinds of their own; a hold says what it holds
for text, key in pairs({ spread = '|spacing', ['spread 6'] = '|spacing', spacing = '|spacing', stack = '|spread', ['bring to camp'] = '|bring', ['pt2 stack'] = 'pt2|spread' }) do
    check(C.rowKey(text) == key, string.format('R2: C.rowKey(%s) = %s: %s', text, key, tostring(C.rowKey(text))))
end
for text, held in pairs({ hold = 'all', ['hold melee'] = 'melee', ['pt2 hold magic'] = 'magic', ['stop melee'] = 'melee', ['stop casting'] = 'magic',
    ['stop dps'] = 'all' }) do
    local _, _, got = C.rowKey(text)
    check(got == held, string.format('R2: %s holds %s: %s', text, held, tostring(got)))
end
for _, text in ipairs({ 'hold off', 'hold melee off', 'go', 'hold 2hr' }) do
    local _, _, got = C.rowKey(text)
    check(got == nil, string.format('R2: %s holds nothing: %s', text, tostring(got)))
end
local _, _, _, whoText = C.rowKey('please party 2 hold melee')
check(whoText == 'please party 2', 'R2: the who as typed: ' .. tostring(whoText))

-- R3: a Defaults row that names a member lined up and not out reaches nobody
world(true)
A.plan(you).lineup[2][#A.plan(you).lineup[2] + 1] = 'zed'
check(say('Oriel hold melee') and held(m.Oriel) == 'm-', '(by hand: Oriel holds melee)')
local base = { 'follow', 'assist on' }
local withZed = { 'follow', 'assist on', 'zed hold' }
C.defaultsEdited(you, base, withZed)
check(held(m.Oriel) == 'm-', 'R3: adding "zed hold" (Zed at home) leaves the others\' holds alone')
C.defaultsEdited(you, withZed, base)
check(held(m.Oriel) == 'm-', 'R3: and removing it too')
check(C.lineFor(you, 'zed hold', { [m.Oriel.id] = true }) == nil and held(m.Oriel) == 'm-', 'R3: C.lineFor: "zed hold" reaches nobody')

-- R7: moving a Defaults row changes which row of a kind wins (2026-12-16, F5: changed from D11 and from holds that added up:
-- the rows are read from the top, the first that fits a member decides)
world(true)
local order1 = { 'follow', 'assist on', 'pt2 hold melee', 'hold magic' }
A.plan(you).defaultCalls = order1
say('reset all')
check(held(m.Koten) == 'mg' and held(m.Oriel) == '-g', '(the Defaults: pt2 holds both, everyone else magic; holds add up, 2026-12-17): ' .. held(m.Koten))
local off1, off2 = { 'follow', 'assist on', 'pt2 hold off', 'hold magic' }, { 'follow', 'assist on', 'hold magic', 'pt2 hold off' }
A.plan(you).defaultCalls = off1
C.defaultsEdited(you, order1, off1)
check(held(m.Koten) == '--' and held(m.Oriel) == '-g', 'R7: "pt2 hold off" above "hold magic": pt2 holds nothing: ' .. held(m.Koten))
A.plan(you).defaultCalls = off2
C.defaultsEdited(you, off1, off2)
check(held(m.Koten) == '-g' and held(m.Oriel) == '-g', 'R7: "hold magic" moved above "pt2 hold off": it decides for pt2 too: ' .. held(m.Koten))
local order3 = { 'follow', 'assist on', 'mb thunder', 'pt2 mb ice' }
A.plan(you).defaultCalls = order3
say('reset all')
check(A.call(m.Koten, 'mb') == A.call(m.Oriel, 'mb'), 'R7: "mb thunder" above "pt2 mb ice": pt2 bursts thunder too')
local order4 = { 'follow', 'assist on', 'pt2 mb ice', 'mb thunder' }
A.plan(you).defaultCalls = order4
C.defaultsEdited(you, order3, order4)
check(A.call(m.Koten, 'mb') ~= A.call(m.Oriel, 'mb'), 'R7: "pt2 mb ice" moved above "mb thunder": pt2 bursts ice now: ' ..
    tostring(A.call(m.Koten, 'mb')))

-- R8: a row made again for some members calls in only those inside the limit, and only for a call that moves them
world(true)
local calledIn = {}
A.form = { callIn = function(e) calledIn[#calledIn + 1] = e:getName() end }
defaults({ 'mira and koten hold magic' })
say('reset all')
tactic('k', { 'koten hold' })
say('tactic k')
calledIn = {}
say('tactic k off')
check(held(m.Koten) == '-g' and #calledIn == 0, 'R8: "mira and koten hold magic" made again for Koten: nobody called in: ' .. table.concat(calledIn, ','))
calledIn = {}
say('reset')
check(#calledIn == 0, 'R8: a bare reset calls in nobody: ' .. table.concat(calledIn, ','))
A.marks = standIn({})
calledIn = {}
check(C.lineFor(you, 'mira and koten away 10', { [m.Koten.id] = true }) == nil and #calledIn == 1 and calledIn[1] == 'Koten',
    'R8: a position row made again for Koten calls in Koten only: ' .. table.concat(calledIn, ','))
calledIn = {}
say('mira hold')
check(#calledIn == 1 and calledIn[1] == 'Mira', 'R8: a call typed by the player still calls in the member it names')
A.form, A.marks = nil, nil

realPrint(string.format('test_alliance_tactics: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
