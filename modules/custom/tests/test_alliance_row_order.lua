-- Alliances, plans (2026-12-16, after the first client session, F5): which row of a list wins. The rows of the plan's Defaults
-- and of a tactic's list are read from the top; for each member the first row of a kind that fits it decides; the base rows are
-- read last. Rest in fights is the seventh base row. A plan saved before is put in the order that gives every member what it had.
-- The real alliance.lua, alliance_calls.lua, alliance_plans.lua and custom/v2/words.lua (the harness of test_alliance_inforce.lua).
--   luajit test_alliance_row_order.lua <server root>
local ROOT = assert(arg[1], 'usage: test_alliance_row_order.lua <server root>')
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

local BASE = { 'follow', 'join defend', 'engagedist 20', 'tankpos front', 'meleepos behind', 'rangedpos any', 'spacing 3', 'raisewait 3', 'getup now', 'weakness rest', 'rest 100', 'restfight off' }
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

-- a list of the Defaults as it is stored: the base rows (with these values), then the player's own rows from the top
local function stored(baseRows, own)
    local list = {}
    for i, row in ipairs(BASE) do
        list[i] = baseRows[i] or row
    end

    for _, row in ipairs(own) do
        list[#list + 1] = row
    end

    return list
end

local function rows(baseRows, own)
    local list = stored(baseRows, own)
    A.plan(you).defaultCalls = list
    C.applyDefaults(you, nil, 'plan load', true)
    return list
end

-- ================================================================ the owner's example (FEEDBACK-client-1.md, Defaults)
-- "everyone rest between fights off", then "mages rest between fights on", then "sleepers rest between fights off"; a Black
-- Mage that is a mage and a sleeper. Each new row went to the top: the sleepers' row is row 1
start(false)
A.plan(you).roles.sleepers = { 'wabu' }
local owner = rows({ [5] = 'rest off' }, { 'sleepers rest off', 'mages rest on' })
check(A.call(m.Wabu, 'rest') == 0, 'owner: the Black Mage sleeper: row 1 "sleepers rest off" fits it first: no resting: ' .. tostring(A.call(m.Wabu, 'rest')))
check(A.call(m.Oriel, 'rest') == 0, 'owner: a Paladin is neither: the base row "rest off" decides')
check(C.defaultSaid(you, A.record(you), 'rest', m.Wabu.id) == 'rest off', 'owner: C.defaultSaid says the same')
-- moving "mages rest on" up changes the answer
local moved = stored({ [5] = 'rest off' }, { 'mages rest on', 'sleepers rest off' })
A.plan(you).defaultCalls = moved
C.defaultsEdited(you, owner, moved)
check(A.call(m.Wabu, 'rest') == 100 and A.call(m.Oriel, 'rest') == 0, 'owner: "mages rest on" moved to row 1: the Black Mage rests now, the Paladin does not')
check(C.defaultSaid(you, A.record(you), 'rest', m.Wabu.id) == 'rest 100', 'owner: and C.defaultSaid follows the move')
-- the base row for everyone is read last, wherever it is stored
check(table.concat(C.readOrder({ 'follow', 'mages rest on', 'rest off', 'sleepers rest off' }), ';') == 'mages rest on;sleepers rest off;follow;rest off',
    'C.readOrder: own rows from the top, then the base rows')
check(C.isBaseRow('rest off') and C.isBaseRow('to marks') and C.isBaseRow('restfight 40') and not C.isBaseRow('mages rest on') and not C.isBaseRow('hold'),
    'C.isBaseRow: a row for everyone of a base kind')

-- a narrower who no longer wins by itself: its place does
start(false)
rows({}, { 'pt1 defend off', 'wabu defend on' })
check(A.call(m.Wabu, 'defend') == 'off' and A.call(m.Oriel, 'defend') == 'off', 'a party row above a member row decides for that member too')
rows({}, { 'wabu defend on', 'pt1 defend off' })
check(A.call(m.Wabu, 'defend') == 'on' and A.call(m.Oriel, 'defend') == 'off', 'the member row above it decides for the member')

-- (2026-12-17) holds add up, melee and magic each by the first row that speaks of it
start(false)
rows({}, { 'wabu hold melee', 'hold magic' })
check(held(m.Wabu) == 'mg' and held(m.Oriel) == '-g', 'holds add up: Wabu holds melee and magic, the others magic: ' .. held(m.Wabu))
rows({}, { 'wabu hold off', 'hold magic' })
check(held(m.Wabu) == '--' and held(m.Oriel) == '-g', '"wabu hold off" above "hold magic": Wabu holds nothing: ' .. held(m.Wabu))
rows({}, { 'wabu hold melee off', 'hold' })
check(held(m.Wabu) == '-g' and held(m.Oriel) == 'mg', '"wabu hold melee off" above "hold": Wabu holds magic only: ' .. held(m.Wabu))
rows({}, { 'hold magic', 'wabu hold off' })
check(held(m.Wabu) == '-g', '"hold magic" above "wabu hold off": it holds for Wabu too: ' .. held(m.Wabu))

-- ================================================================ a tactic's list: read from the top too
start(false)
rows({}, {})
tactic('t', { 'wabu hold melee', 'hold magic' })
check(say('tactic t') and held(m.Wabu) == 'mg' and held(m.Oriel) == '-g' and held(m.Mira) == '-g', 'tactic: its holds add up: ' ..
    held(m.Wabu) .. held(m.Oriel))
check(say('reset') and held(m.Wabu) == 'mg' and held(m.Oriel) == '-g', 'tactic: made again after a bare reset (C.restore), by the same rule')
check(say('tactic t off') and held(m.Wabu) == '--' and held(m.Oriel) == '--', 'tactic off: back to the Defaults (no hold)')
tactic('u', { 'pt1 to ledge', 'wabu to camp' })
check(say('tactic u') and at(m.Wabu) == 'ledge' and at(m.Oriel) == 'ledge', 'tactic: a call above covers Wabu: "wabu to camp" is not made for it')
say('tactic u off')
tactic('u', { 'wabu to camp', 'pt1 to ledge' })
check(say('tactic u') and at(m.Wabu) == 'camp' and at(m.Oriel) == 'ledge', 'tactic: moved above, "wabu to camp" decides for Wabu')
check(A.record(you).tacticRuns.u.kinds.place[m.Wabu.id] and A.record(you).tacticRuns.u.kinds.place[m.Oriel.id], 'tactic: its run holds both members for the kind')
say('tactic u off')

-- the calls that happen once keep their listed order and are always made
start(false)
rows({}, {})
local sent = {}
A.marks = standIn(sent)
tactic('w', { 'stack', 'to ledge', 'side', 'front off', 'wabu to camp' })
say('tactic w')
check(table.concat(sent, ';') == 'stack ;to ledge', 'tactic: calls of different kinds are made in the listed order; "front off" (covered by "side", a Position now) and ' ..
    '"wabu to camp" (covered by "to ledge") are not made: ' .. table.concat(sent, ';'))

-- ================================================================ hand orders keep their rule (a narrower who wins)
start(false)
rows({}, {})
say('wabu hold melee')
say('hold magic')
check(held(m.Wabu) == 'mg' and held(m.Oriel) == '-g' and orders() == 'all|hold,wabu|hold', 'hand orders: holds by hand add up, and both stay in force: ' ..
    held(m.Wabu) .. ' ' .. orders())
check(C.whoStrength('wabu') == 3 and C.whoStrength('mages') == 2 and C.whoStrength('pt2') == 1 and C.whoStrength('') == 0, 'C.whoStrength as before')

-- ================================================================ Rest in fights: the seventh base row
start(false)
rows({}, { 'wabu restfight 40' })
check(A.call(m.Wabu, 'restfight') == 40 and A.call(m.Oriel, 'restfight') == 0, 'restfight: the base row off for everyone, Wabu\'s own row 40')
check(C.planValue(m.Wabu, you, 'restfight') == 40 and C.planValue(m.Oriel, you, 'restfight') == 0, 'restfight: C.planValue, what bots.lua fightPause reads first')
check(say('mira restfight 30') and A.call(m.Mira, 'restfight') == 30, 'restfight <n>: a call by hand')
check(say('mira restfight off') and A.call(m.Mira, 'restfight') == 0, 'restfight off: by hand')
check(C.check(you, 'restfight 101') ~= nil and C.check(you, 'restfight 5') ~= nil and C.check(you, 'restfight 45.5') ~= nil and C.check(you, 'restfight 50') == nil,
    'restfight: 10 to 100 whole numbers, or off')
check(C.orderOf('restfight 45') == 'restfight' and select(2, C.orderOf('restfight 45')) == '45' and select(2, C.orderOf('restfight off')) == 'off',
    'restfight: read back as the catalogue entry, any value')
local entry = nil
for _, e in ipairs(C.catalogue()) do
    entry = e.id == 'restfight' and e or entry
end
check(entry ~= nil and entry.base and entry.kind == 'restfight' and entry.row and entry.values == 'off,10,20,30,40,50,60,70,80,90,100', 'restfight: in the orders catalogue (aldw), a base entry')
PLANS = false
A.fire('plan', you)
check(C.planValue(m.Wabu, you, 'restfight') == nil and not say('restfight 50'), 'without plans: no value read (the release\'s own setting), and the word is talk')
PLANS = true
A.fire('plan', you)
do
    local file = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
    local source = file:read('*a')
    file:close()
    local body = source:match('xi%.bots%.fightPause = function.-\nend\n') or ''
    check(body:find("calls.planValue(bot, leader, 'restfight')", 1, true) ~= nil and body:find('threshold = planned', 1, true) ~= nil,
        'bots.lua fightPause takes the plan\'s value before the member\'s own setting')
end

-- ================================================================ item 7: Position, Range and Attack as calls
-- squad.lua's reader, taken from the file as it is (the rule build reads a member's settings through it)
do
    local file = assert(io.open(ROOT .. '/modules/custom/lua/squad.lua', 'rb'))
    local source = file:read('*a'):gsub('\r\n', '\n')
    file:close()
    local body = assert(source:match('\n(xi%.squad%.settingNow = function.-\nend\n)'), 'squad.lua: xi.squad.settingNow is missing')
    assert(loadstring(body, 'settingNow'))()
end

start(false)
rows({}, {})
m.Mira.charVars = {}
you.charVars[string.format('SQUAD_POS_%d', m.Mira.id)] = 0
you.charVars[string.format('SQUAD_RANGE_%d', m.Mira.id)] = 3
local function ownVars()
    return string.format('%s/%s/%s', tostring(you.charVars[string.format('SQUAD_POS_%d', m.Mira.id)]),
        tostring(you.charVars[string.format('SQUAD_RANGE_%d', m.Mira.id)]), tostring(you.charVars[string.format('SQUAD_AUTOATK_%d', m.Mira.id)]))
end
local stand = { entity = m.Mira } -- (the rule build's stand-in: gambits_member.lua M.proxy)
check(xi.squad.settingNow(you, stand, 'pos') == 0 and xi.squad.settingNow(you, m.Mira, 'range') == nil, 'item 7: no call: her own Range holds; a Position is never her own (2026-12-17)')
tactic('ta', { 'mira position ta', 'mira range melee' })
check(say('tactic ta') and A.call(m.Mira, 'pos') == 2 and A.call(m.Mira, 'range') == 1, 'item 7: tactic ta on: Mira position ta (2), range melee (1)')
check(xi.squad.settingNow(you, stand, 'pos') == 2 and xi.squad.settingNow(you, m.Mira, 'range') == 1 and xi.squad.settingNow(you, m.Oriel, 'pos') == 0,
    'item 7: the rule build reads ta / melee for Mira through xi.squad.settingNow, nothing for Oriel')
check(ownVars() == '0/3/nil', 'item 7: her own settings (the char vars) are not written: ' .. ownVars())
check(A.record(you).tacticRuns.ta.kinds.side[m.Mira.id] and A.record(you).tacticRuns.ta.kinds.range[m.Mira.id], 'item 7: the tactic holds the kinds side (her position) and range for her')
check(say('mira position behind') and A.call(m.Mira, 'pos') == 1 and orders() == 'mira|side', 'item 7: an order by hand over the tactic: behind (1), a chip: ' .. orders())
local inForceText = nil
do
    local okPl, pl = pcall(function()
        package.preload['modules/module_utils'] = function() return true end
        Module = Module or { new = function() return { addOverride = function() end } end }
        assert(loadfile(ROOT .. '/modules/custom/lua/alliance_plans.lua'))()
        return xi.alliance.plans
    end)
    if okPl then
        you.lines = {}
        pl.chips(you, A.record(you), (pl.members(you)))
        inForceText = table.concat(you.lines, '\n')
    end
end
check(inForceText ~= nil and inForceText:find('|mira position behind|mira|side', 1, true) ~= nil, 'item 7: In force lists it as a chip of its own: ' .. tostring(inForceText))
check(say('tactic ta off') and A.call(m.Mira, 'pos') == 1 and A.call(m.Mira, 'range') == nil, 'item 7: tactic off: range back to her own, the order by hand stays')
check(C.cancelOrder(you, 'mira', 'side') ~= nil and A.call(m.Mira, 'pos') == nil and xi.squad.settingNow(you, stand, 'pos') == 0 and ownVars() == '0/3/nil',
    'item 7: the chip removed: back to her own Position, nothing rewritten')
check(say('mira autoattack off') and A.call(m.Mira, 'autoattack') == 5 and say('reset') and A.call(m.Mira, 'autoattack') == 5,
    'item 7: autoattack off by hand; a bare reset keeps it (positions and switches kept)')
check(say('reset all') and A.call(m.Mira, 'autoattack') == nil, 'item 7: reset all: back to her own setting')
-- the row rule: the first fitting call decides
tactic('tb', { 'mira range far', 'range melee' })
check(say('tactic tb') and A.call(m.Mira, 'range') == 3 and A.call(m.Oriel, 'range') == 1, 'item 7: first fitting row: Mira far, the others melee')
say('tactic tb off')
-- "position front | side" are the calls front | side: one kind
local _, kFront = C.check(you, 'mira position front')
local _, kTa = C.check(you, 'mira position ta')
local _, kRange = C.check(you, 'range near')
local _, kAttack = C.check(you, 'autoattack auto')
check(kFront == 'side' and kTa == 'side' and kRange == 'range' and kAttack == 'autoattack', 'item 7: kinds: every position is kind side (review: one kind), range, autoattack')
check(select(5, C.rowKey('mira side')) == 'position side' and C.rowKey('mira position side') == C.rowKey('mira side'), 'item 7: "position side" is the row "side"')
check(C.check(you, 'position away') ~= nil and C.check(you, 'range 12') ~= nil and C.check(you, 'autoattack maybe') ~= nil, 'item 7: other values refused')
check(C.check(you, 'attack') == nil and select(2, C.check(you, 'attack')) == 'once', 'item 7: "attack" stays the order to attack (once)')
local cat = {}
for _, e in ipairs(C.catalogue()) do
    cat[e.id] = e
end
check(cat.position ~= nil and cat.position.kind == 'side' and cat.position.values == 'any,behind,side,front,ta,withyou,tank' and not cat.position.row and
    cat.range ~= nil and cat.range.kind == 'range' and cat.range.values == 'auto,melee,close,near,mid,long,far' and
    cat.autoattack ~= nil and cat.autoattack.kind == 'autoattack' and cat.autoattack.values == 'auto,melee,ranged,off' and not cat.autoattack.base,
    'item 7: the catalogue entries (tactic rows and orders, not Defaults rows)')
check(C.orderOf('mira position ta') == 'position' and select(2, C.orderOf('range melee')) == 'melee', 'item 7: read back as entries')
PLANS = false
A.fire('plan', you)
check(not say('mira position ta') and xi.squad.settingNow(you, stand, 'pos') == nil, 'item 7: without plans: talk, and the rule build reads her own setting')
PLANS = true
A.fire('plan', you)

-- ================================================================ item 8: a tank swap to a named member; the who each order takes
start(true)
rows({}, {})
A.setRole(you, 'tanks', { 'oriel', 'koten', 'sten' })
local function mainTank()
    local t = A.mainTank(you)
    return t and t:getName() or '-'
end
check(mainTank() == 'Oriel', 'item 8: three tanks in turn order, Oriel first')
answers = {}
local tookSwap = say('tank swap sten')
check(tookSwap and mainTank() == 'Sten', 'item 8: "tank swap sten": Sten takes over: ' .. tostring(tookSwap) .. ' ' .. mainTank() .. ' | ' .. table.concat(answers, ' / ') .. ' | ' .. table.concat(A.plan(you).roles.tanks or {}, ','))
check(say('tank swap') and mainTank() == 'Oriel', 'item 8: a plain swap after it goes on from Sten: the one after Sten is Oriel (the ring): ' .. mainTank() ..
    ' ' .. table.concat(A.plan(you).roles.tanks, ','))
check(say('tank swap') and mainTank() == 'Koten', 'item 8: and then Koten')
A.plan(you).lineup[2] = { 'zed' }
answers = {}
check(say('tank swap zed') and mainTank() == 'Koten' and answered('zed is not out'), 'item 8: a lined-up name that is not out: refused with why, nothing changes')
m.Sten.dead = true
answers = {}
check(say('tank swap sten') and mainTank() == 'Koten' and answered('Sten is knocked out'), 'item 8: a knocked-out tank named: refused, nothing changes')
m.Sten.dead = nil
check(say('mira tank') and mainTank() == 'Mira' and A.plan(you).roles.tanks[1] == 'mira',
    'item 8: a member outside the tank role named: tank now, in front of the order (as before): ' .. table.concat(A.plan(you).roles.tanks, ','))
check(say('tank swap') and mainTank() == 'Sten', 'item 8: a plain swap then goes back into the ring after the tank Mira took over from (Koten): ' .. mainTank())
-- in a tactic's list, with item 7's rows: "mira position ta", then "tank swap mira"
start(true)
rows({}, {})
A.setRole(you, 'tanks', { 'oriel', 'koten', 'sten' })
tactic('swp', { 'mira position ta', 'tank swap mira' })
check(say('tactic swp') and mainTank() == 'Mira' and A.call(m.Mira, 'pos') == 2, 'item 8: a tactic: Mira position ta, then the swap to her: she tanks')
check(say('tactic swp off') and mainTank() == 'Mira' and A.call(m.Mira, 'pos') == nil, 'item 8: tactic off: her position goes back; the swap (once) is not undone')
-- the who forms, from what the calls really take (C.check), against the catalogue's field
local whoProblems = {}
for _, e in ipairs(C.catalogue()) do
    local first = string.match(e.values, '^([^,]+)')
    local call = C.orderCall(e, e.values == '-' and nil or first)
    local took = {}
    for _, prefix in ipairs({ 'pt2', 'mages', 'whm', 'mira' }) do
        took[#took + 1] = C.check(you, string.format('%s %s', prefix, call)) == nil and prefix or nil
    end

    local said = table.concat(took, ',')
    local want = ({ all = 'pt2,mages,whm,mira', member = 'mira', none = '' })[e.who]
    if said ~= want or C.check(you, call) ~= nil then
        whoProblems[#whoProblems + 1] = string.format('%s (%s): %s', e.id, tostring(e.who), said)
    end
end
check(#whoProblems == 0, 'item 8: every catalogue entry takes exactly the who its field says: ' .. table.concat(whoProblems, '; '))
local whoOf = {}
for _, e in ipairs(C.catalogue()) do
    whoOf[e.id] = e.who
end
check(whoOf.tankswap == 'member' and whoOf.kill == 'none' and whoOf.hold == 'all' and whoOf.position == 'all', 'item 8: tank swap member, kill none, hold all')

-- ================================================================ the plans side (alliance_plans.lua, alliance_members.lua)
package.preload['modules/module_utils'] = function() return true end
Module = Module or { new = function() return { addOverride = function() end } end }
local okP, plans = pcall(function()
    assert(loadfile(ROOT .. '/modules/custom/lua/alliance_plans.lua'))()
    return xi.alliance.plans
end)
check(okP and type(plans) == 'table', 'alliance_plans.lua loads beside the real calls: ' .. tostring(okP and '' or plans))
local errorsBefore = plans.errors or 0

-- a plan saved before (no rowOrder): put in the order that gives every member what it had
local old = plans.clean({ defaultCalls = { 'follow', 'assist on', 'sleep adds', 'mb thunder', 'pt2 mb ice', 'mages hold', 'wabu hold magic' },
    tactics = { x = { on = { 'hold', 'pt2 hold magic', 'attack' } } } }, true)
check(table.concat(old.defaultCalls, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness act;rest 100;restfight off;pt2 mb ice;mb thunder;wabu hold magic;mages hold',
    'old plan: of each kind the narrowest first, in the places that kind had: ' .. table.concat(old.defaultCalls, ';'))
check(table.concat(old.tactics.x.on, ';') == 'pt2 hold magic;hold;attack' and old.rowOrder == plans.ROW_ORDER, 'old plan: a tactic\'s list the same, the once call in its place; marked')
local again = plans.clean(old, true)
check(table.concat(again.defaultCalls, ';') == table.concat(old.defaultCalls, ';') and table.concat(again.tactics.x.on, ';') == 'pt2 hold magic;hold;attack',
    'a plan marked rowOrder is read as it is (no second sort)')
local equal = plans.clean({ defaultCalls = { 'follow', 'mages hold', 'sleepers hold magic' } }, true)
check(table.concat(equal.defaultCalls, ';', 13) == 'sleepers hold magic;mages hold', 'old plan: equal whos, the later first (it won before)')
local slotsPlan = plans.clean({ lineup = { { 'mira', 'wabu' } },
    slots = { { { name = 'mira', job = 'WHM', s = { WHM = { rest = 0 } } }, { name = 'wabu', job = 'BLM', s = { BLM = { rest = 40 }, WHM = { rest = 70 } } } } } }, true)
check(table.concat(slotsPlan.defaultCalls, ';', 12) == 'restfight off;wabu restfight 40', 'old plan: a member\'s own Rest in fights (its slot\'s job) is a row for it: ' ..
    table.concat(slotsPlan.defaultCalls, ';'))

-- the release word and the Members setter with plans: the member's own row (plans.memberRow)
start(false)
plans.working(you).defaultCalls = stored({}, { 'mages restfight 50' })
check(plans.memberRow(you, 'wabu', 'restfight', 'restfight 20') == nil, 'memberRow: kept')
check(table.concat(plans.working(you).defaultCalls, ';', 13) == 'wabu restfight 20;mages restfight 50' and A.call(m.Wabu, 'restfight') == 20,
    'memberRow: its row at the top, in force at once: ' .. table.concat(plans.working(you).defaultCalls, ';', 13))
plans.memberRow(you, 'wabu', 'restfight', 'restfight 60')
check(table.concat(plans.working(you).defaultCalls, ';', 13) == 'wabu restfight 60;mages restfight 50' and A.call(m.Wabu, 'restfight') == 60,
    'memberRow again: the one row changes, no second row')
plans.working(you).defaultCalls = stored({}, {})
plans.memberRow(you, 'wabu', 'restfight', 'restfight off')
check(#plans.working(you).defaultCalls == #BASE, 'memberRow: off, as the base row, with no other row of the kind: no row needed')
plans.memberRow(you, 'wabu', 'restfight', 'restfight 30')
plans.memberRow(you, 'wabu', 'restfight', 'restfight off')
check(#plans.working(you).defaultCalls == #BASE and A.call(m.Wabu, 'restfight') == 0, 'memberRow: back to the base value: its row goes')
-- !squad restfight and the Members setter's rest= tell alliance_members.lua S.changed: with plans it writes the member's row
local okS, S = pcall(function()
    return assert(loadfile(ROOT .. '/modules/custom/lua/alliance_members.lua'))()
end)
check(okS and type(S) == 'table' and type(S.restRow) == 'function', 'alliance_members.lua loads: ' .. tostring(okS and '' or S))
plans.working(you).defaultCalls = stored({}, {})
local wabuRec = { kind = 'b', id = m.Wabu.id, name = 'wabu', shown = 'Wabu', entity = m.Wabu }
you.charVars[string.format('SQUAD_RESTFIGHT_%d', m.Wabu.id)] = 70
local okC, whyC = pcall(S.changed, you, wabuRec, 'rest')
check(okC and table.concat(plans.working(you).defaultCalls, ';', 13) == 'wabu restfight 70' and A.call(m.Wabu, 'restfight') == 70,
    'S.changed rest: the value just set is the member\'s row, in force: ' .. tostring(whyC) .. ' ' .. table.concat(plans.working(you).defaultCalls, ';'))
check(S.restInForce(you, wabuRec, 1) == 70 and S.restInForce(you, { kind = 'm', id = 999, name = 'zed', mate = { mjob = JOB.BLM } }, 1) == 0,
    'S.restInForce: a member out by its calls, one at home by the rows (the base row off)')
plans.working(you).defaultCalls = stored({}, { 'blm restfight 30' })
check(S.restInForce(you, { kind = 'm', id = 999, name = 'zed', mate = { mjob = JOB.BLM } }, 1) == 30, 'S.restInForce: a member at home, by a row for its job')
PLANS = false
A.fire('plan', you)
plans.working(you).defaultCalls = stored({}, {})
pcall(S.changed, you, wabuRec, 'rest')
check(#plans.working(you).defaultCalls == #BASE, 'S.changed without plans: no row (the release)')
PLANS = true
A.fire('plan', you)
-- (2026-12-17, the owner) "!squad position <name> <v>" with plans writes the person's row of the Defaults: the kind by its Range now
do
    local told = nil
    local partyBefore = package.loaded['modules/custom/lua/bots_party']
    local back = true
    package.loaded['modules/custom/lua/bots_party'] = { stayBack = function() return back end }
    plans.working(you).defaultCalls = stored({}, {})
    told = S.position(you, wabuRec, 'side')
    check(table.concat(plans.working(you).defaultCalls, ';', 13) == 'wabu rangedpos side' and A.call(m.Wabu, 'rangedpos') == 'side', 'position side for Wabu, who stands back: ' .. tostring(told))
    back = false
    told = S.position(you, wabuRec, 'ta')
    check(table.concat(plans.working(you).defaultCalls, ';', 13) == 'wabu meleepos ta;wabu rangedpos side' and xi.squad.settingNow(you, m.Wabu, 'pos') == 2,
        'up close now: Trick Attack partner, its Melee position')
    told = S.position(you, wabuRec, 'normal')
    check(#plans.working(you).defaultCalls == #BASE and xi.squad.settingNow(you, m.Wabu, 'pos') == 0, 'normal: no row of its own any more')
    told = S.position(you, wabuRec, 'left')
    check(#plans.working(you).defaultCalls == #BASE and told:find('any | behind | side | front', 1, true) ~= nil, 'another word: what it takes')
    package.loaded['modules/custom/lua/bots_party'] = partyBefore
end

-- the words of before for where they stand
start(true)
rows({}, { 'pt2 meleepos side' })
check(A.call(m.Koten, 'meleepos') == 'side' and A.call(m.Mira, 'meleepos') == 'behind' and A.call(m.Mira, 'rangedpos') == 'any' and A.call(m.Mira, 'spacing') == 3 and
    A.call(m.Mira, 'tankpos') == 'front', 'the four rows hold for everyone, a row above for its party')
check(say('mages side') and A.call(m.Koten, 'pos') == nil and A.call(m.Wabu, 'pos') == 6 and orders() == 'mages|side', '"side" in chat: a Position given by an order: ' .. orders())
check(say('mages side off') and A.call(m.Wabu, 'pos') == nil and orders() == '', '"side off": over')
check(say('spread 8') and A.call(m.Mira, 'spacing') == 8 and orders() == 'all|spacing', '"spread 8": the spacing: ' .. orders())
check(say('spread off') and A.call(m.Mira, 'spacing') == 3 and orders() == '', '"spread off": what the Defaults say')
check(say('stack') and A.call(m.Mira, 'stack') == true and say('spread 5') and A.call(m.Mira, 'stack') == nil and orders() == 'all|spacing', '"spread" after "stack" ends it')
check(say('spacing 3') and orders() == '', 'said back to what the Defaults say: nothing in force')
check(say('tank position front') and say('meleepos any') and A.call(m.Koten, 'meleepos') == 'any', 'meleepos any')
check(C.check(you, 'spacing 21') ~= nil and C.check(you, 'meleepos left') ~= nil and C.check(you, 'tankpos') ~= nil and C.check(you, 'tankpos a') == nil, 'what they do not take')
for text, id in pairs({ ['tankpos front'] = 'tankpos front', ['tankpos a'] = 'tankpos a', ['pt2 meleepos side'] = 'meleepos side', ['rangedpos any'] = 'rangedpos any',
    ['spacing 7'] = 'spacing 7', ['mira side'] = 'position side', ['mira position normal'] = 'position any', stack = 'stack on', ['mira autoattack on'] = 'autoattack melee' }) do
    local entry, value = C.orderOf(text)
    check(string.format('%s %s', tostring(entry), tostring(value)) == id, string.format('the menu reads %s as %s: %s %s', text, id, tostring(entry), tostring(value)))
end

check((plans.errors or 0) == errorsBefore, 'no error was swallowed by plans.guard')

-- ================================================================ review 2026-12-16
-- finding 5 (reviewer R3): front, side and "position <v>" are one kind: the later replaces the other, the first fitting row decides
start(false)
rows({}, {})
say('mira position front')
local frontBefore = A.call(m.Mira, 'pos')
say('mira position normal')
check(frontBefore == 5 and A.call(m.Mira, 'front') == nil and A.call(m.Mira, 'pos') == 7, 'R3: "position front" then "position normal": in any direction, front ended')
say('mira front')
check(A.call(m.Mira, 'pos') == 5, 'R3: "front" after it: front')
check(orders() == 'mira|side', 'R3: one order by hand for her position (one kind): ' .. orders())
start(false)
rows({}, {})
tactic('pf', { 'mira position front', 'mira position behind' })
say('tactic pf')
check(A.call(m.Mira, 'pos') == 5, 'R3: in one list the first fitting position decides; the other is not made for her')
say('tactic pf off')
check(A.call(m.Mira, 'front') == nil and A.call(m.Mira, 'pos') == nil, 'R3: the tactic off ends her position (both forms)')
tactic('pb', { 'mira position behind', 'mira position front' })
say('tactic pb')
check(A.call(m.Mira, 'pos') == 1 and A.call(m.Mira, 'front') == nil, 'R3: the other order: behind decides')
say('tactic pb off')

-- finding 6 (reviewer t3): a member's own settings are no rows of the Defaults, wherever the plan came from
start(false)
rows({}, { 'mira position ta', 'mira autoattack off', 'koten range melee', 'mira meleepos front' })
check(A.call(m.Mira, 'pos') == nil and A.call(m.Mira, 'autoattack') == nil and A.call(m.Mira, 'meleepos') == 'front',
    't3: Defaults rows of position, range or attack are never applied; "mira meleepos front" is')
check(C.notDefault('mira position ta') ~= nil and C.notDefault('pt2 range far') ~= nil and C.notDefault('autoattack off') ~= nil and
    C.notDefault('mira front') ~= nil and C.notDefault('mira position side') ~= nil and C.notDefault('stand back 15') ~= nil and C.notDefault('stack') ~= nil and
    C.notDefault('mira meleepos ta') == nil and C.notDefault('spacing 5') == nil and C.notDefault('tankpos a') == nil and C.notDefault('hold') == nil, 't3: C.notDefault says which')
local catRow = {}
for _, e in ipairs(C.catalogue()) do
    catRow[e.id] = e.row
end
check(catRow.position == false and catRow.range == false and catRow.autoattack == false and catRow.standback == false and catRow.stack == false and catRow.side == nil and
    catRow.tankpos and catRow.meleepos and catRow.rangedpos and catRow.spacing, 't3: the catalogue offers position, range, attack, stand back and gather as tactic rows and orders only; where they stand by the four rows')

-- the plans store in memory (squad_rulesets_store.lua's file functions): nothing is written to disk
local disk = {}
package.loaded['modules/custom/lua/squad_rulesets_store'] = { fs = {
    exists = function(path) return disk[path] ~= nil end,
    read = function(path) return disk[path] end,
    write = function(path, text) disk[path] = text return true end,
    remove = function(path) disk[path] = nil return true end,
    replace = function(from, to) disk[to], disk[from] = disk[from], nil return true end,
} }
local function J(t) return table.concat(t or {}, ';') end
local function own(list) return table.concat(list, ';', #BASE + 1) end

-- finding 1 (reviewer R1, R1b): a plan in the new order keeps its order through the store and a share code; only a plan of the
-- rule before (no rowOrder) is put in order, once
local newOrder = plans.clean({ rowOrder = 1, defaultCalls = { 'follow', 'mira join first', 'koten mira join order' },
    tactics = { x = { on = { 'mira hold melee', 'koten mira hold off' } } } }, true)
check(own(newOrder.defaultCalls) == 'mira join defend;koten mira join order' and newOrder.rowOrder == 1, 'R1: a marked plan is read as it is')
check(plans.keep(9, 'neworder', newOrder) == true, 'R1: kept in the store')
local stored1 = plans.saved(plans.readStore(), 9, 'neworder').plan
local stored2 = plans.clean(plans.saved(plans.readStore(), 9, 'neworder').plan, true)
check(own(stored1.defaultCalls) == 'mira join defend;koten mira join order' and J(stored1.tactics.x.on) == 'mira hold melee;koten mira hold off' and
    own(stored2.defaultCalls) == own(stored1.defaultCalls) and stored1.rowOrder == 1, 'R1b: read from the store twice, the order stays: ' .. own(stored2.defaultCalls))
local code = assert(plans.encode(newOrder))
local imported = plans.clean(plans.parse(code), false)
check(own(imported.defaultCalls) == 'mira join defend;koten mira join order' and J(imported.tactics.x.on) == 'mira hold melee;koten mira hold off' and
    imported.rowOrder == 1, 'R1: a share code of this build carries the mark: the import keeps the order (the code format is unchanged)')
local oldCode = assert(plans.encode({ defaultCalls = { 'follow', 'mira join first', 'koten mira join order' } }))
local oldImport = plans.clean(plans.parse(oldCode), false)
local again2 = plans.clean(oldImport, false)
check(own(oldImport.defaultCalls) == 'koten mira join order;mira join defend' and oldImport.rowOrder == 1 and own(again2.defaultCalls) == own(oldImport.defaultCalls),
    'R1: a code of a build before: put in order once at the import (the later of equal rows won), then marked: ' .. own(oldImport.defaultCalls))
check(plans.keep(9, 'unmarked', { defaultCalls = { 'follow', 'mira join first', 'koten mira join order' } }) == true and
    own(plans.saved(plans.readStore(), 9, 'unmarked').plan.defaultCalls) == 'koten mira join order;mira join defend' and
    plans.saved(plans.readStore(), 9, 'unmarked').plan.rowOrder == 1, 'R1: plans.keep marks a plan it is given without the mark (read first, as plans.clean reads it)')
local dropped = plans.clean({ defaultCalls = newOrder.defaultCalls }, true)
check(own(dropped.defaultCalls) == 'koten mira join order;mira join defend', 'R1: a plan that LOST its mark (the launcher before its fix) is taken for old: the kit must keep rowOrder')

-- finding 2 (reviewer R4): a row may name a squadmate of the roster that is at home and not lined up; a name that is nobody's not
start(false)
plans.working(you).defaultCalls = stored({}, {})
check(plans.memberRow(you, 'benched', 'restfight', 'restfight 50') == nil and own(plans.working(you).defaultCalls) == 'benched restfight 50',
    'R4: Benched (a squadmate at home, not lined up): its row is kept: ' .. own(plans.working(you).defaultCalls))
check(A.call(m.Oriel, 'restfight') == 0 and A.call(m.Mira, 'restfight') == 0, 'R4: and it fits nobody out')
check(plans.memberRow(you, 'zed', 'restfight', 'restfight 50') ~= nil, 'R4: a name that is nobody\'s is refused')
check(C.check(you, 'benched hold', 't') == nil and C.check(you, 'zed hold', 't') ~= nil, 'R4: in a tactic too: Benched is a who, Zed is not')
you.charVars[string.format('SQUAD_RESTFIGHT_%d', 4)] = 70
pcall(S.changed, you, { kind = 'm', id = 4, name = 'benched', shown = 'Benched', mate = { id = 4, slot = 4, name = 'Benched', mjob = JOB.WAR } }, 'rest')
check(own(plans.working(you).defaultCalls) == 'benched restfight 70', 'R4: !squad restfight for it writes its row: ' .. own(plans.working(you).defaultCalls))

-- finding 3: with plans a slot's Rest in fights is neither written to the char var at a load nor kept as a value
do
    local slot = { s = { WHM = { rest = 60, range = 2 } } }
    local rec = { kind = 'm', id = 777, name = 'tess', mate = { id = 777, mjob = JOB.WHM, sjob = 0 } }
    pcall(S.applyValues, you, rec, slot)
    check(you.charVars.SQUAD_RESTFIGHT_777 == nil and you.charVars.SQUAD_RANGE_777 == 2, 'finding 3: a plan load writes its Range, not its Rest in fights')
    you.charVars.SQUAD_RESTFIGHT_777 = 40
    local into = {}
    pcall(S.captureInto, you, rec, into)
    check(type(into.s) == 'table' and into.s.WHM ~= nil and into.s.WHM.rest == nil, 'finding 3: the plan keeps no Rest in fights per member')
    local conv = plans.clean({ lineup = { { 'wabu' } }, slots = { { { name = 'wabu', job = 'BLM', s = { BLM = { rest = 40, range = 3 } } } } } }, true)
    check(conv.slots[1][1].s.BLM.rest == nil and conv.slots[1][1].s.BLM.range == 3, 'finding 3: an old plan\'s slot value is read for its rows, then not kept')
end

-- findings 4 and 7 (reviewer R5): the value in force and where it comes from; a member at home by the roles of its job
start(false)
plans.working(you).defaultCalls = stored({ [6] = 'restfight 20' }, { 'mira restfight 50', 'mages restfight 30' })
C.applyDefaults(you, nil, 'plan load', true)
local wabuRec = { kind = 'b', id = m.Wabu.id, name = 'wabu', shown = 'Wabu', entity = m.Wabu }
local miraRec = { kind = 'b', id = m.Mira.id, name = 'mira', shown = 'Mira', entity = m.Mira }
local oriRec = { kind = 'b', id = m.Oriel.id, name = 'oriel', shown = 'Oriel', entity = m.Oriel }
local rWabu, rMira, rOriel = S.restReport(you, wabuRec), S.restReport(you, miraRec), S.restReport(you, oriRec)
check(tostring(rWabu):find('below 30% MP (the row for mages, row 2', 1, true) ~= nil, 'finding 4: Wabu: the row for mages: ' .. tostring(rWabu))
check(tostring(rMira):find('below 50% MP (a row of its own, row 1', 1, true) ~= nil, 'finding 4: Mira: a row of its own: ' .. tostring(rMira))
check(tostring(rOriel):find('below 20% MP (the row for everyone, row 8', 1, true) ~= nil, 'finding 4: Oriel: the row for everyone: ' .. tostring(rOriel))
say('wabu restfight 80')
check(tostring(S.restReport(you, wabuRec)):find('below 80% MP (an order or a tactic', 1, true) ~= nil, 'finding 4: an order by hand: said so')
local zedBlm = { kind = 'm', id = 999, name = 'zed', mate = { id = 999, mjob = JOB.BLM } }
local zedWar = { kind = 'm', id = 998, name = 'zud', mate = { id = 998, mjob = JOB.WAR } }
check(S.restInForce(you, zedBlm, 1) == 30 and S.restInForce(you, zedWar, 1) == 20, 'R5: a Black Mage at home: the row for mages (30), as once out; a Warrior: everyone (20)')
do
    local file = assert(io.open(ROOT .. '/modules/custom/lua/squad.lua', 'rb'))
    local source = file:read('*a')
    file:close()
    check(source:find('members.restReport(player, mate)', 1, true) ~= nil, 'finding 4: !squad restfight <slot> with no value says S.restReport with plans')
end

-- finding 8: seeding, the limit, rename and delete
do
    local seed = plans.empty()
    seed.slots[1] = { { name = 'aa', job = 'WHM' }, { name = 'bb', job = 'BLM' }, { name = 'cc', job = 'WAR' } }
    local values = { aa = 40, bb = 40, cc = 0 }
    plans.restRows(seed, {}, function(slot) return values[slot.name] end, {})
    check(seed.defaultCalls[#BASE] == 'restfight 40' and own(seed.defaultCalls) == 'cc restfight off', 'finding 8a: the base row takes what most have (40); only cc gets a row: ' ..
        J(seed.defaultCalls))
    local full = plans.empty()
    for i = #full.defaultCalls + 1, plans.DEFAULT_CALLS do
        full.defaultCalls[i] = string.format('pt%d hold', 1 + i % 3) .. string.rep(' ', 0)
    end
    for i = #BASE + 1, plans.DEFAULT_CALLS do
        full.defaultCalls[i] = string.format('m%s hold', string.rep('x', i))
    end
    full.slots[1] = { { name = 'aa', job = 'WHM' }, { name = 'bb', job = 'BLM' } }
    local notes = {}
    plans.restRows(full, {}, function(slot) return slot.name == 'aa' and 50 or 0 end, notes)
    check(#full.defaultCalls == plans.DEFAULT_CALLS and #notes == 1 and notes[1]:find('aa keep the row for everyone', 1, true) ~= nil,
        'finding 8b: no room: the player is told once who keeps the row for everyone: ' .. tostring(notes[1]))
end
start(false)
plans.working(you).defaultCalls = stored({}, { 'rafael restfight 40' })
local filled = plans.working(you).defaultCalls
for i = #filled + 1, plans.DEFAULT_CALLS do
    filled[i] = string.format('m%s hold', string.rep('y', i))
end
check(tostring(plans.memberRow(you, 'mira', 'restfight', 'restfight 40')):find('30 rows at most: remove a row first', 1, true) ~= nil,
    'finding 8d: the refusal at the limit says what to do')
start(false)
plans.working(you).defaultCalls = stored({}, { 'benched restfight 50', 'mira and benched hold' })
plans.working(you).tactics.t = { about = '', on = { 'benched position ta', 'koten and benched hold magic' } }
plans.keep(you.id, 'other', plans.clean({ rowOrder = 1, defaultCalls = stored({}, { 'benched restfight 30' }) }, true))
plans.characterRenamed(nil, 'Benched', 'Bench', you.id, true)
check(own(plans.working(you).defaultCalls) == 'bench restfight 50;mira and bench hold' and J(plans.working(you).tactics.t.on) == 'bench position ta;koten and bench hold magic',
    'finding 8c: renamed: its rows follow the new name: ' .. own(plans.working(you).defaultCalls))
check(own(plans.saved(plans.readStore(), you.id, 'other').plan.defaultCalls) == 'bench restfight 30', 'finding 8c: in the other plans of the store too')
plans.memberGone(you, { 'bench' })
check(own(plans.working(you).defaultCalls) == 'mira hold' and J(plans.working(you).tactics.t.on) == 'koten hold magic' and
    own(plans.saved(plans.readStore(), you.id, 'other').plan.defaultCalls) == '', 'finding 8c: deleted: its rows go, the others name the rest: ' ..
    own(plans.working(you).defaultCalls))

-- finding 6 told once: a plan read with a member's own setting in its Defaults
local withOwn = plans.clean({ rowOrder = 1, defaultCalls = { 'follow', 'mira range melee', 'mira front' } }, true)
check(own(withOwn.defaultCalls) == 'mira meleepos front;mira rangedpos front' and plans.notesOf[withOwn] ~= nil and plans.notesOf[withOwn][1]:find('mira range melee', 1, true) ~= nil,
    'finding 6: dropped when the plan is read, and a line for the player when it is put in use')

-- the reviewer's note: how close they follow, in a tactic's list after a row that sends them to a mark
start(false)
rows({}, {})
tactic('fd', { 'wabu to camp', 'follow far' })
say('tactic fd')
check(at(m.Wabu) == 'camp' and A.call(m.Wabu, 'followdist') == 2 and A.call(m.Oriel, 'followdist') == 2,
    'note: "wabu to camp" above "follow far": Wabu at camp, and still follows far when the mark ends (as before)')
say('tactic fd off')
check(A.call(m.Wabu, 'followdist') ~= 2, 'note: tactic off: back to the Defaults distance')

-- reviewer t2: what C.check refuses for the who of an order is what the order itself refuses (the catalogue's who field)
start(true)
rows({}, {})
check(C.check(you, 'all kill tiamat') ~= nil and C.check(you, 'everyone kill tiamat') ~= nil and C.check(you, 'pt2 tank swap') ~= nil and
    C.check(you, 'mira swap') == nil and C.check(you, 'koten tank swap') == nil and C.check(you, 'kill tiamat') == nil, 't2: C.check: kill takes no who, a swap one member')
answers = {}
say('everyone kill tiamat')
check(#(A.kill(you) or {}) == 0 and answered('the primary target is for everyone'), 't2: by hand the order refuses the same')
A.plan(you).tactics.k = { about = '', on = { 'all kill tiamat' } }
answers = {}
say('tactic k')
check(#(A.kill(you) or {}) == 0 and answered('the primary target is for everyone'), 't2: and in a tactic\'s list (a plan from outside the game)')

-- (2026-12-16) a tactic switch the menu sent is answered at once: refused, alno|tactic|<name>|-|<why>; done, its alts line;
-- already so, its alts line as it is
local function panelLine(prefix)
    for i = #you.lines, 1, -1 do
        if string.sub(you.lines[i], 1, #prefix) == prefix then
            return you.lines[i]
        end
    end

    return nil
end

start(false)
rows({}, {})
A.plan(you).name = 'general' -- (a plan in use: plans.command does not make General over it)
tactic('tt', { 'hold magic' })
you.lines = {}
say('tactic tt')
check(panelLine('squadpanel:alts|tt|all') ~= nil and panelLine('squadpanel:alno|') == nil, 'turned on: its alts line, no alno')
you.lines = {}
say('tactic tt')
check(panelLine('squadpanel:alts|tt|all') ~= nil, 'turned on again (it was on): its alts line as it is, so the menu settles')
you.lines = {}
say('tactic sleepadds')
check(panelLine('squadpanel:alno|tactic|sleepadds|-|') ~= nil, 'a built-in tactic: alno')
you.lines = {}
say('pt3 tactic tt off')
check(panelLine('squadpanel:alno|tactic|tt|-|') ~= nil, 'a who that reaches nobody (pt3 in one party): alno')
you.lines = {}
local okInf = pcall(plans.command, you, { 'inforce', 'off', 'all', 'tactic', 'tt' })
check(okInf and panelLine('squadpanel:alts|tt|off') ~= nil, 'In force: the chip of a tactic removed (inforce off all tactic tt): alts|tt|off')
you.lines = {}
say('tactic tt off')
check(panelLine('squadpanel:alts|tt|off') ~= nil, 'turned off again (it was off): alts|tt|off')
PLANS = false
A.fire('plan', you)
you.lines = {}
say('tactic sleepadds')
check(panelLine('squadpanel:') == nil, 'without plans: no menu line, as before')
PLANS = true
A.fire('plan', you)

-- (2026-12-16, the orders bar's own buttons) "!squad plan check call <order>": would it be taken? Nothing changes
local function checkCall(...)
    you.lines = {}
    plans.command(you, { 'check', 'call', ... })
    return you.lines[#you.lines] or ''
end

start(false)
rows({}, {})
A.plan(you).name = 'general'
local callsBefore = J(A.callsOf(m.Mira) and {} or {})
check(checkCall('mira', 'hold', 'magic') == 'squadpanel:alok|call|1|1|hold' and A.call(m.Mira, 'hold') == nil, 'check call: a standing order: alok|call|1|1|hold, nothing done')
check(checkCall('mira_position_ta') == 'squadpanel:alok|call|1|1|side', 'check call: blanks as _; a position is kind side: ' .. checkCall('mira_position_ta'))
check(checkCall('2hr') == 'squadpanel:alok|call|1|0|-', 'check call: an order that happens once: alok|call|1|0|-: ' .. checkCall('2hr'))
check(checkCall('kill', 'it') == 'squadpanel:alok|call|1|0|kill', 'check call: the kill order: once, kind kill')
check(checkCall('pt2', 'tank', 'swap'):find('^squadpanel:alno|call|%-|%-|tank swap is for the tanks') ~= nil, 'check call: a who the order does not take: alno')
check(checkCall('mira', 'dance') :find('^squadpanel:alno|call|%-|%-|') ~= nil, 'check call: not an order: alno')
check(checkCall('!squad', 'camp', 'on') == 'squadpanel:alno|call|-|-|not an order', 'check call: a ! command line: alno|call|-|-|not an order')
check(checkCall('release', 'all', 'yes'):find('^squadpanel:alno|call|%-|%-|release needs') ~= nil, 'check call: as a tactic row: release is refused')
check(A.record(you).orders == nil and callsBefore == '', 'check call changed nothing')

-- the In force chip of an order by hand carries the who as it was said (C.rowKey's spelling), and ends by that who
local function chipOf(kind)
    you.lines = {}
    plans.chips(you, A.record(you), (plans.members(you)))
    for _, line in ipairs(you.lines) do
        local ends, text, who, chipKind = string.match(line, '^squadpanel:alin|([^|]*)|([^|]*)|([^|]*)|([^|]*)$')
        if chipKind == kind and ends == '-' then
            return who, text
        end
    end

    return nil
end

A.plan(you).roles.sleepers = nil
for _, case in ipairs({ { 'hold magic', 'all' }, { 'pt1 hold magic', 'pt1' }, { 'party 1 hold magic', 'pt1' }, { 'mages hold magic', 'mages' },
    { 'blm hold magic', 'blm' }, { 'wabu hold magic', 'wabu' }, { 'mira and wabu hold magic', 'mira_wabu' }, { 'wabu and mira hold magic', 'mira_wabu' } }) do
    start(false)
    rows({}, {})
    A.plan(you).name = 'general'
    say(case[1])
    local who = chipOf('hold')
    check(who == case[2], string.format('"%s": the chip says who %s: %s', case[1], case[2], tostring(who)))
    you.lines = {}
    plans.command(you, { 'inforce', 'off', who or '-', 'hold' })
    local answer = you.lines[#you.lines] or ''
    check(chipOf('hold') == nil and next(A.record(you).orders or {}) == nil and answer:find('^squadpanel:alok|inforce|') ~= nil,
        string.format('"%s": ended by that who and kind: the chip is gone (%s)', case[1], answer))
end

start(false)
rows({}, {})
A.plan(you).name = 'general'
say('mira and wabu hold magic')
plans.command(you, { 'inforce', 'off', 'wabu_and_mira', 'hold' })
check(chipOf('hold') == nil, 'inforce off with the who in another spelling (wabu_and_mira): the same order ends')
check(C.whoKey('koten and mira') == 'koten_mira' and C.whoKey('party 2') == 'pt2' and C.whoKey('everyone') == 'all' and C.whoKey('') == 'all' and
    C.whoKey('mages') == 'mages', 'C.whoKey: one spelling for a who')

-- (2026-12-16, the owner with wildthing) "sleep adds" is no switch: a plan read with its rows drops them and says so once
local withSleep = plans.clean({ rowOrder = 1, defaultCalls = { 'follow', 'join defend', 'engagedist 20', 'sleep adds off', 'getup now', 'pt2 sleep adds', 'mira hold' },
    tactics = { quiet = { on = { 'hold magic', 'sleep adds off', 'keep asleep it' } } } }, true)
check(own(withSleep.defaultCalls) == 'mira hold' and J(withSleep.tactics.quiet.on) == 'hold magic;keep asleep it',
    'sleep adds: its rows go from the Defaults and a tactic\'s list; "keep asleep <t>" stays: ' .. J(withSleep.defaultCalls) .. ' / ' .. J(withSleep.tactics.quiet.on))
local sleepNotes = plans.notesOf[withSleep] or {}
check(#sleepNotes == 2 and sleepNotes[1]:find('sleep adds off, pt2 sleep adds. Sleep adds is no switch', 1, true) ~= nil and
    sleepNotes[2]:find('You had sleep adds off', 1, true) ~= nil and #sleepNotes[1] <= 140 and #sleepNotes[2] <= 140,
    'sleep adds: two notes, the second because it was off: ' .. J(sleepNotes))
start(false)
rows({}, {})
you.lines = {}
local okUse = pcall(plans.use, you, withSleep, 'plan load')
local saidNotes = 0
for _, line in ipairs(you.lines) do
    saidNotes = saidNotes + ((line:find('Left out of the plan: sleep adds off', 1, true) or line:find('You had sleep adds off', 1, true)) and 1 or 0)
end

check(okUse and saidNotes == 2 and plans.notesOf[withSleep] == nil, 'sleep adds: the notes are said when the plan is put in use: ' .. saidNotes)
you.lines = {}
pcall(plans.use, you, withSleep, 'plan load')
saidNotes = 0
for _, line in ipairs(you.lines) do
    saidNotes = saidNotes + (line:find('sleep adds', 1, true) and 1 or 0)
end

check(saidNotes == 0, 'sleep adds: once only')
local onlyOn = plans.clean({ rowOrder = 1, defaultCalls = { 'follow', 'sleep adds' } }, true)
check(#(plans.notesOf[onlyOn] or {}) == 1, 'a plan that had sleep adds on: one note, no "you had it off"')
-- the catalogue and the check
local catalogueIds = {}
for _, e in ipairs(C.catalogue()) do
    catalogueIds[e.id] = e
end
check(catalogueIds.sleep == nil and catalogueIds.keepasleep ~= nil and catalogueIds.keepasleep.kind == 'keepasleep' and catalogueIds.keepasleep.call == 'keep asleep it' and
    not catalogueIds.keepasleep.row and not catalogueIds.keepasleep.off, 'the catalogue: no "Sleep adds"; "Keep my target asleep" (keep asleep it), a kind of its own, no Defaults row')
check(C.check(you, 'sleep adds', 't') == C.SLEEP_GONE and C.check(you, 'keep asleep', 't') ~= nil and C.check(you, 'keep asleep it', 't') == nil,
    'C.check: the sleep adds words refused in a tactic\'s list; "keep asleep <t>" taken')
-- keep asleep <t> by hand is an In force chip of its own kind, ended alone
start(false)
rows({}, {})
A.plan(you).name = 'general'
say('wabu keep asleep it')
local keepWho = chipOf('keepasleep')
check(keepWho == 'wabu' and A.call(m.Wabu, 'keepasleep') == tiamat.id, 'keep asleep <t> by hand: a chip, who wabu, kind keepasleep')
plans.command(you, { 'inforce', 'off', 'wabu', 'keepasleep' })
check(chipOf('keepasleep') == nil and A.call(m.Wabu, 'keepasleep') == nil, 'and ended by that chip')

-- (2026-12-16, final review B: review5 t1) "keep asleep off" by hand, and the monster dying, end the chip too ("keep asleep off" is
-- what no order of that kind says, C.NONE; the tick's end of the call ends the order by hand, the event 'woke')
local function keepChips()
    you.lines = {}
    plans.chips(you, A.record(you), (plans.members(you)))
    local out = {}
    for _, line in ipairs(you.lines) do
        out[#out + 1] = line:find('alin|', 1, true) and line or nil
    end

    return table.concat(out, ' ; ')
end

start(false)
rows({}, {})
A.plan(you).name = 'general'
say('wabu keep asleep it')
check(keepChips() == 'squadpanel:alin|-|wabu keep asleep it|wabu|keepasleep', 'keep asleep it: its chip: ' .. keepChips())
say('wabu keep asleep off')
check(keepChips() == '' and A.call(m.Wabu, 'keepasleep') == nil, '"wabu keep asleep off": the call and its chip end (no chip "keep asleep off"): ' .. keepChips())
start(false)
rows({}, {})
A.plan(you).name = 'general'
say('wabu keep asleep it')
tiamat.dead = true
A.tick(2000)
check(A.call(m.Wabu, 'keepasleep') == nil and keepChips() == '', 'the monster died: the tick ends the call and its chip: ' .. keepChips())
tiamat.dead = false
-- (final review E) the check of an order: "keep asleep it" a standing order with a chip; its old spellings as chat answers them
check(checkCall('keep', 'asleep', 'it') == 'squadpanel:alok|call|1|1|keepasleep', 'check call: keep asleep it: alok|call|1|1|keepasleep: ' .. checkCall('keep', 'asleep', 'it'))
local goneLine = string.sub(string.format('squadpanel:alno|call|-|-|%s', C.SLEEP_GONE), 1, plans.LINE)
check(checkCall('keep', 'asleep') == goneLine and checkCall('keep', 'asleep', 'adds') == goneLine and checkCall('sleep_adds_off') == goneLine,
    'check call: keep asleep, keep asleep adds, sleep adds off: alno with the one plain line: ' .. checkCall('keep', 'asleep'))
check(C.check(you, 'keep asleep') == C.SLEEP_GONE and C.check(you, 'wabu keep asleep it') == nil, 'C.check: the same')
-- (2026-12-17, the owner: player words, not our design words) a name with no order, and an order that takes no name
check(checkCall('mira') == 'squadpanel:alno|call|-|-|and then what? (pt2 hold)', 'check call: a name alone: ' .. checkCall('mira'))
check(C.check(you, 'pt2 kill it') == nil or not tostring(C.check(you, 'pt2 kill it')):find('who', 1, true), 'no "who" as a noun in a refusal')
you.lines = {}
plans.command(you, { 'inforce', 'off', 'wabu', 'hold' })
check(table.concat(you.lines, ' ; '):find('No command of yours for wabu is in force (hold).', 1, true) ~= nil and
    table.concat(you.lines, ' ; '):find('by hand', 1, true) == nil, 'inforce off with nothing in force: in plain words: ' .. table.concat(you.lines, ' ; '))

-- (final review A: review5 t2) the sleep safety of a plain party, plans on and off: Wabu (BLM, Sleep) leaves, and within one
-- sweep Oriel and Mira are 0, and Wabu is 0 too. No record is made by rule builds; a rule build reads the group again at the
-- next second
local function sleepVars()
    local out = {}
    for _, name in ipairs({ 'Oriel', 'Mira', 'Wabu' }) do
        out[#out + 1] = string.format('%s=%s', name, tostring(m[name]:getLocalVar('ALLY_SLEEP')))
    end

    return table.concat(out, ' ')
end

for _, planned in ipairs({ true, false }) do
    PLANS = planned
    world(false)
    A.readRolesAgain(m.Wabu)
    check(next(A.records) == nil and sleepVars() == 'Oriel=0 Mira=0 Wabu=0', string.format('plans %s: a rule build writes nothing and makes no record', tostring(planned)))
    A.tick(1000, { you })
    check(sleepVars() == 'Oriel=1 Mira=1 Wabu=1' and next(A.records) == nil, string.format('plans %s: the sweep: Wabu sleeps, 1 for the three: %s', tostring(planned), sleepVars()))
    local p = you.party
    for i = #p, 1, -1 do
        if p[i] == m.Wabu then
            table.remove(p, i)
        end
    end

    m.Wabu.party = { m.Wabu }
    A.tick(1000 + A.SLEEP_EVERY, { you })
    check(sleepVars() == 'Oriel=0 Mira=0 Wabu=0', string.format('plans %s: Wabu left: within one sweep the two are 0, and Wabu is 0: %s', tostring(planned), sleepVars()))
end

PLANS = true
-- (final review 7) a player with bodies whose rules are built, who never used an alliance word: no record, no example tactic
world(false)
for _, name in ipairs({ 'Oriel', 'Mira', 'Wabu' }) do
    A.readRolesAgain(m[name])
end

A.tick(1000, { you })
check(A.records[you:getID()] == nil and next(A.records) == nil, 'rule builds and sweeps: no alliance record, so no plan and no example tactic added')

-- (2026-12-17, the owner) Rest between fights and Rest in fights read alike: off, or below 10 to 100 %; "on" is 100
start(false)
rows({}, {})
A.plan(you).name = 'general'
check(C.restValue('off') == 0 and C.restValue('on') == 100 and C.restValue('10') == 10 and C.restValue('100') == 100 and C.restValue('9') == nil and C.restValue('101') == nil and
    C.restValue('50.5') == nil and C.restValue(nil) == nil, 'one reader for both: off, on, 10 to 100')
check(say('mira rest 80') and A.call(m.Mira, 'rest') == 80 and C.planValue(m.Mira, you, 'rest') == 80 and answered('rest between fights below 80% HP or MP'), 'rest 80: a command, and its answer')
check(say('mira rest off') and A.call(m.Mira, 'rest') == 0 and answered('no rest between fights (only when you rest)'), 'rest off')
check(say('mira restfight 100') and A.call(m.Mira, 'restfight') == 100 and answered('rest in fights below 100% MP'), 'restfight 100')
check(not say('mira rest 5') or A.call(m.Mira, 'rest') == 0, 'rest 5: no call')
check(select(5, C.rowKey('mira rest on')) == 'rest 100' and C.rowKey('rest on') == C.rowKey('rest 100') and C.rowKey('rest 80') == C.rowKey('rest off'), 'rest on and rest 100 are one row')
check(C.orderOf('rest 85') == 'rest' and select(2, C.orderOf('rest 85')) == '85' and select(2, C.orderOf('rest on')) == '100' and select(2, C.orderOf('rest off')) == 'off', 'read back as the catalogue entry')
for _, e in ipairs(C.catalogue()) do
    if e.id == 'rest' or e.id == 'restfight' then
        check(e.values == 'off,10,20,30,40,50,60,70,80,90,100' and e.base and e.row, string.format('the catalogue: %s, the same values', e.id))
    end
end
check(A.describe.rest(80) == 'rest between fights below 80% HP or MP' and A.describe.restfight(40) == 'rest in fights below 40% MP' and A.describe.restfight(0) == 'no rest in fights', 'the status says it in the same words')
check(table.concat(plans.cleanDefaults({ 'follow', 'rest on', 'mages rest on', 'pt2 rest off' }), ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off;mages rest 100;pt2 rest off' and
    plans.cleanTactic({ on = { 'wabu rest on' } }).on[1] == 'wabu rest 100', 'a plan from before: "rest on" is "rest 100", in every row and list')
-- the file of plans from before is written back once, at the log in
plans.keep(you.id, 'general', plans.clean({ name = 'general', rowOrder = 1, defaultCalls = { 'rest 100', 'mages rest 100' } }, true))
plans.keep(you.id, plans.WORKING, { inUse = 'general' })
disk[plans.PATH] = string.gsub(disk[plans.PATH], 'rest 100', 'rest on')
local writes, write = 0, plans.writeStore
plans.writeStore = function(...) writes = writes + 1 return write(...) end
local function logIn()
    A.records = {}
    for _, map in ipairs({ plans.looked, plans.unwritten, plans.written, plans.pointed, plans.unread }) do map[you.id] = nil end
    writes = 0
    return plans.restore(you)
end
check(disk[plans.PATH]:find('rest on', 1, true) ~= nil and logIn() == true and writes >= 1 and not disk[plans.PATH]:find('rest on', 1, true) and disk[plans.PATH]:find('mages rest 100', 1, true) ~= nil,
    'written back once at the log in: ' .. writes)
check(logIn() == true and writes == 0, '... and not again: ' .. writes)
plans.writeStore = write

-- ================================================================ (2026-12-17, the "plain meaning" audit) holds, attack, follow
-- bots.lua's part of "attack": the order stands on the members the line reached, and lifts their holds
local before = xi.bots.partyWords
xi.bots.partyWords = function(player, line)
    before(player, line)
    local word = line:match('attack') or line:match('stop')
    local reached = {}
    for _, e in ipairs(word ~= nil and C.party(nil, 'act') or {}) do
        local st = xi.bots.state(e:getID())
        st.order, st.lift = word == 'attack' and you.target.id or nil, word == 'attack' and you.target.id or st.lift
        reached[#reached + 1] = e
    end

    A.refresh(player, reached)
end

-- what the engine reads: the hold that counts against the monster the order names
local function holds(e) return e.vars.ALLY_LIFT == tiamat.id and 'lifted' or held(e) end
local function liftLine()
    you.lines = {}
    plans.chips(you, A.record(you), (plans.members(you)))
    local found = {}
    for _, line in ipairs(you.lines) do
        found[#found + 1] = line:match('^squadpanel:alin|%-|(Holds lifted.*)|lift$')
    end

    return table.concat(found, ';')
end

start(true)
plans.command(you, { 'inforce' }) -- (the first command of a session reads the saved plans)
rows({}, { 'mages hold magic' })
check(say('pt1 hold melee') and held(m.Wabu) == 'mg' and held(m.Oriel) == 'm-', 'my order "hold melee" adds to the mages\' row "hold magic"')
check(say('kill tiamat') and holds(m.Wabu) == 'mg' and holds(m.Oriel) == 'm-', 'a primary target touches no hold, neither mine nor the row\'s')
check(say('pt1 attack tiamat') and holds(m.Oriel) == 'lifted' and holds(m.Wabu) == 'lifted' and holds(m.Paku) == '-g',
    'pt1 attack: the holds of pt1 are lifted, whatever made them; pt2 was not reached')
check(m.Wabu.vars.ALLY_GATES == 3, '... for that monster: the engine still knows the hold (an add)')
check(orders() == 'pt1|hold' and liftLine() == 'Holds lifted for the attack on Tiamat|pt1', 'In force: my hold, and that it is lifted: ' .. liftLine())
xi.bots.state(m.Oriel.id).order, xi.bots.state(m.Mira.id).order, xi.bots.state(m.Wabu.id).order = nil, nil, nil -- (dead: bots.lua memberOrder)
A.tickRecord(you, A.record(you), 1001)
check(holds(m.Oriel) == 'm-' and holds(m.Wabu) == 'mg' and liftLine() == '', 'it is dead: they hold again by themselves')
tactic('careful', { 'hold melee' })
say('reset')
say('tactic careful')
say('attack tiamat')
check(holds(m.Koten) == 'lifted' and held(m.Koten) == 'm-', 'a tactic\'s hold is lifted by an attack as well')
say('pt2 hold magic')
check(holds(m.Koten) == 'mg' and holds(m.Oriel) == 'lifted', '"pt2 hold magic" during the attack: pt2 holds, the later order counts')
plans.command(you, { 'inforce', 'off', 'all', 'lift' })
check(holds(m.Oriel) == 'm-' and liftLine() == '' and xi.bots.state(m.Oriel.id).order ~= nil, 'the x of that line: they hold again although the attack goes on')
say('attack tiamat')
check(holds(m.Oriel) == 'lifted', '(attack again)')
say('stop')
A.tickRecord(you, A.record(you), 1002)
check(holds(m.Oriel) == 'm-', 'stop: they hold again')
say('hold 2hr')
say('attack tiamat')
check(A.call(m.Oriel, 'hold2hr') == true and m.Oriel.vars.ALLY_GATES == 5, '"hold two-hours" is not lifted (the engine: squad_alliance.h LiftedGates)')
say('stop')
say('tactic careful off')
say('reset')

-- two rows
start(false)
local two = rows({}, { 'pt1 hold melee', 'mages hold magic' })
check(held(m.Wabu) == 'mg' and held(m.Oriel) == 'm-', 'Defaults "pt1 hold melee" and "mages hold magic": the Black Mage of pt1 holds both')
check(C.defaultSaid(you, A.record(you), 'hold', m.Wabu.id) == 'hold' and C.defaultSaid(you, A.record(you), 'hold', m.Oriel.id) == 'hold melee',
    'and C.defaultSaid says the same')
local said, row = C.rowFor(you, 'hold', { name = 'wabu', jobId = JOB.BLM, party = 1, id = m.Wabu.id })
check(said == 'hold' and row == 'pt1 hold melee', 'C.rowFor, for a member at home: the sum, and the first row of it: ' .. tostring(said))
check(say('wabu hold') and orders() == '', 'an order that says what the rows say together is no order')
-- (2026-12-17, the owner: one meaning) tanks, healers, melee, mages, ranged: the ticks of Plan > Roles, by job until I tick
start(false)
check(say('tanks hold') and held(m.Oriel) == 'mg' and held(m.Mira) == '--', 'nobody ticked: the tanks are the Paladin, by job')
start(false)
A.plan(you).roles.tanks = { 'oriel' }
m.Mira.vars.SQUAD_ROLE = 16 + 1 + 16 -- (Tank and Healer ticked)
check(say('tanks hold') and held(m.Oriel) == 'mg' and held(m.Mira) == 'mg', 'Mira ticked as a Tank as well: "tanks hold" reaches her, though the list names Oriel alone')
check(A.role(you, 'tanks')[1] == m.Oriel, '... the list still says who goes first')
say('reset')
m.Oriel.vars.SQUAD_ROLE = 2
check(say('tanks hold') and held(m.Oriel) == '--' and held(m.Mira) == 'mg', 'Oriel ticked Melee only: no tank any more, for an order as for a rule')
rows({}, { 'mages hold magic' })
check(held(m.Mira) ~= '-g' and held(m.Wabu) == '-g', 'a row too: Mira has no tick Mage now, Wabu is one by job')
m.Oriel.vars.SQUAD_ROLE, m.Mira.vars.SQUAD_ROLE = nil, nil
A.plan(you).roles.tanks = nil

-- "position here" is what the menu says for "stay"
start(true)
passedOn = {}
check(say('pt2 position here') and #passedOn == 1 and passedOn[1].line == 'stay' and orders() == 'pt2|place', 'pt2 position here: as "pt2 stay": ' .. tostring(passedOn[1] and passedOn[1].line))
check(C.rowKey('position here') == C.rowKey('stay') and C.orderOf('position here') == 'here' and C.check(you, 'position behind') == nil, 'one order with two words; "position behind" is still the other')

-- the plan check says who holds more since hold rows add up
start(false)
local function holdLine()
    for _, line in ipairs((plans.check(you))) do
        if line:find('rows add up now', 1, true) then
            return line
        end
    end

    return nil
end

rows({}, { 'mira hold melee', 'hold' })
check(holdLine() == 'Mira holds magic too: rows add up now', 'Check: a row "mira hold melee" above "hold": ' .. tostring(holdLine()))
rows({}, { 'hold', 'mira hold melee' })
check(holdLine() == nil, 'Check: the other way round nothing changed')
rows({}, { 'mira hold melee' })
check(holdLine() == nil, 'Check: one row: no line')
rows({}, {})
tactic('both', { 'wabu hold magic', 'mira hold magic', 'hold melee' })
check(holdLine() == 'Mira, Wabu hold melee too: rows add up now' or holdLine() == 'Wabu, Mira hold melee too: rows add up now', 'Check: a tactic\'s rows, one line for both: ' .. tostring(holdLine()))
A.plan(you).tactics.both = nil

-- (2026-12-17) the rows about a fallen member
start(true)
rows({}, { 'mages weakness act', 'weakness rest', 'pt2 raisewait 10' })
check(A.call(m.Wabu, 'weakness') == 'act' and A.call(m.Oriel, 'weakness') == 'rest', 'Weakness: the mages act, everyone else rests')
check(A.call(m.Koten, 'raisewait') == 10 and A.call(m.Oriel, 'raisewait') == 3, 'Wait for Raise: 10 minutes for pt2, 3 for the others (the row for everyone)')
check(say('raisewait 7') and A.call(m.Koten, 'raisewait') == 7 and orders() == 'all|raisewait', 'any whole number, as an order too')
check(C.check(you, 'raisewait 2000') ~= nil and C.check(you, 'weakness sit') ~= nil, 'not 2000 minutes, not a word it does not know')
-- (2026-12-20, the owner) "Don't wait": 0 minutes, in the row, by chat for everyone, in words
check(C.check(you, 'raisewait 0') == nil, '0 minutes: no wait')
answers = {}
check(say('raisewait 0') and A.call(m.Koten, 'raisewait') == 0 and A.call(m.Oriel, 'raisewait') == 0 and A.call(m.Hera, 'raisewait') == 0 and
    A.call(m.Paku, 'raisewait') == 0 and orders() == 'all|raisewait', '"raisewait 0" by chat: every member, of every party')
check(answered('does not wait for a Raise, goes to its Home Point at once'), '... and it is said in words: ' .. table.concat(answers, ' / '))
rows({ [8] = 'raisewait 0' }, { 'pt2 raisewait 10' })
check(A.call(m.Oriel, 'raisewait') == 0 and A.call(m.Koten, 'raisewait') == 10, 'the row for everyone at 0: no wait, pt2\'s own row still 10')
check(select(2, C.orderOf('raisewait 0')) == '0', 'the menu reads 0 back')
check(A.describe.raisewait(0) == 'does not wait for a Raise, goes to its Home Point at once' and A.describe.raisewait('0') == A.describe.raisewait(0) and
    A.describe.raisewait(1) == 'waits 1 minute for a Raise, then goes to its Home Point' and A.describe.raisewait(5) == 'waits 5 minutes for a Raise, then goes to its Home Point',
    'describe: 0, 1 and 5 minutes')
local raiseEntry
for _, entry in ipairs(C.ORDER_LIST) do
    if entry.id == 'raisewait' then raiseEntry = entry end
end
check(raiseEntry ~= nil and raiseEntry.values == '0,1,3,5,10,30,60', 'the order list offers 0 first')
check(select(1, C.orderOf('raisewait 7')) == 'raisewait' and select(2, C.orderOf('raisewait 7')) == '7' and select(2, C.orderOf('pt2 weakness rest')) == 'rest',
    'the menu reads them back')

-- follow
start(true)
rows({}, { 'pt2 spacing 5' })
tactic('wide', { 'mages away 20', 'pt2 stack', 'pt1 spread 8', 'pt3 to camp' })
say('tactic wide')
check(say('follow') and A.call(m.Wabu, 'away') == '20' and A.call(m.Oriel, 'spacing') == 8 and A.call(m.Koten, 'spacing') == 5, 'follow: the tactic\'s "stand back 20" and "spread" and the Defaults\' spacing stay')
check(at(m.Sten) == 'nil' and A.call(m.Koten, 'stack') == nil, 'follow: the mark and the stack end: they come to me')
check(orders() == 'all|place', 'In force: follow')
C.pruneOrders(you)
check(orders() == 'all|place', '... for as long as it holds the stack or the mark off')
C.cancelOrder(you, 'all', 'place')
check(at(m.Sten) == 'camp' and A.call(m.Koten, 'stack') == true, 'follow taken out of In force: the tactic\'s mark and its stack are back')
say('tactic wide off')
start(true)
check(say('stack') and orders() == 'all|spread' and say('follow') and A.call(m.Koten, 'stack') == nil and orders() == '',
    'my own "stack up", then "follow": the stack is over and not in force any more: ' .. orders())
-- (2026-12-17, soak: the line left the list and everybody stayed stacked)
check(say('stack') and A.call(m.Koten, 'stack') == true and C.cancelOrder(you, 'all', 'spread') ~= nil and
    A.call(m.Koten, 'stack') == nil and A.call(m.Wabu, 'stack') == nil and orders() == '', 'a stack taken out of In force ends for everyone')
check(say('pt2 stack') and orders() == 'pt2|spread' and C.cancelOrder(you, 'pt2', 'spread') ~= nil and A.call(m.Koten, 'stack') == nil and
    orders() == '', '... and one for a party')
tactic('near', { 'pt2 stack' })
say('tactic near')
check(say('stack') and A.call(m.Wabu, 'stack') == true and C.cancelOrder(you, 'all', 'spread') ~= nil and A.call(m.Wabu, 'stack') == nil and
    A.call(m.Koten, 'stack') == true, '... and the stack of a tactic is back for those it names')
say('tactic near off')

-- (review of round 4) a shared plan names places, never members; a row of a place nobody has, or of somebody who is not here, reaches nobody
start(true)
defaults({ 'gone spacing 9', 'slot12 spacing 8' })
check(A.call(m.Oriel, 'spacing') == 3 and A.call(m.Mira, 'spacing') == 3, 'a row for a place nobody has, or for a name that is not here, reaches nobody')
check(C.check(you, 'slot12 spacing 8') == nil, 'and such a row of a place is no mistake')
local mine = plans.clean({ rowOrder = 1, attackWords = 1, lineup = { { 'oriel', 'mira' }, { 'koten' }, {} },
    slots = { { { name = 'oriel', job = 'PLD' }, { name = 'mira', job = 'WHM' } }, { { name = 'koten', job = 'NIN' } }, {} },
    partyNames = { 'alpha' },
    defaultCalls = { 'follow', 'join defend', 'mira rangedpos behind', 'oriel and koten spacing 6', 'alpha hold 2hr', 'stranger mb fire', 'pt2 healers rest 50' },
    tactics = { burn = { on = { 'koten autoattack off', 'support oriel', 'tank swap koten', 'mages spacing 6' } } },
    macros = { '/p koten provoke', '/p hold' } }, true)
local shared = plans.toShare(mine, function(name) return ({ oriel = { name = 'oriel', job = 'PLD', party = 1 }, mira = { name = 'mira', job = 'WHM', party = 1 },
    koten = { name = 'koten', job = 'NIN', party = 2 } })[name] end)
local sharedText = assert(plans.fileText(shared))
for _, name in ipairs({ 'oriel', 'mira', 'koten', 'stranger' }) do
    check(string.find(sharedText, name, 1, true) == nil, 'a shared plan does not say ' .. name)
end

check(string.find(own(shared.defaultCalls), 'slot12 rangedpos behind', 1, true) ~= nil and string.find(own(shared.defaultCalls), 'alpha hold 2hr', 1, true) ~= nil and
    string.find(own(shared.defaultCalls), 'pt2 healers rest 50', 1, true) ~= nil, 'its rows name places; parties, jobs and roles stay: ' .. own(shared.defaultCalls))
local theirs = assert(plans.parse(assert(plans.encode(shared))))
plans.fill(theirs, { { name = 'zora', job = 'WHM', party = 1 }, { name = 'ysolde', job = 'PLD', party = 1 }, { name = 'xeno', job = 'NIN', party = 2 } })
check(string.find(own(theirs.defaultCalls), 'zora rangedpos behind', 1, true) ~= nil and string.find(own(theirs.defaultCalls), 'ysolde and xeno spacing 6', 1, true) ~= nil and
    J(theirs.tactics.burn.on) == 'xeno autoattack off;support ysolde;tank swap xeno;mages spacing 6', 'and they are for who sits there: ' .. own(theirs.defaultCalls) .. ' | ' .. J(theirs.tactics.burn.on))
check(string.find(own(mine.defaultCalls), 'mira rangedpos behind', 1, true) ~= nil, 'the plan itself keeps its names')
local nine = {}
for n = 1, 9 do
    nine[n] = string.format('slot%d%d', math.floor((n - 1) / 6) + 1, (n - 1) % 6 + 1)
end

local long = plans.rowWords(table.concat(nine, ' ') .. ' meleepos side', 9, function(word)
    return string.match(word, '^slot') and 'abcdefghijklmno' or word
end)
check(#long == 2 and string.match(long[1], ' meleepos side$') ~= nil and string.match(long[2], ' meleepos side$') ~= nil, 'names too long for one row: two rows')

-- and a Position no row could be made of is kept for the check, until the player edits his rows
local oldPlan = plans.clean({ lineup = { { 'oriel', 'mira' }, {}, {} }, defaultCalls = { 'follow' },
    slots = { { { name = 'oriel', job = 'PLD', s = { PLD = { pos = 6 }, THF = { pos = 2 } } }, { name = 'mira', s = { WHM = { pos = 1 } } }, { job = 'WAR', s = { WAR = { pos = 1 } } } }, {}, {} } }, true)
check(oldPlan.joinWas.lost == 'oriel THF,mira WHM,slot13 WAR' and oldPlan.joinWas.attack == true, 'Positions without a row are named: ' .. tostring(oldPlan.joinWas.lost))
check(plans.clean(oldPlan, true).joinWas.lost == oldPlan.joinWas.lost and plans.clean(oldPlan, true).joinWas.attack == true, 'also when it is read again')
check(string.find(assert(plans.fileText(plans.toShare(oldPlan))), 'oriel', 1, true) == nil, 'and they do not leave with a share')
do
    start(true)
    local inUse = plans.working(you)
    local before, attackNow, jobs = inUse.joinWas, A.attackNow, { Mira = 'off', Wabu = 'off', Koten = 'ranged', Oriel = 'melee' }
    m.Koten.job = 17
    A.attackNow = function(e) return { mode = jobs[e.name] or 'melee', chosen = e.name == 'Lina', rules = true, value = 0 } end
    inUse.joinWas = { lost = 'oriel THF,slot13 WAR', attack = true }
    local said = table.concat(plans.check(you), '\n')
    check(string.find(said, 'is no row now: Oriel (THF), party 1 place 3 (WAR)', 1, true) ~= nil, 'Check names them: ' .. said)
    check(string.find(said, '"by job" is new: Mira no longer hits (', 1, true) ~= nil and string.find(said, '"by job" is new: Koten shoots and no longer hits.', 1, true) ~= nil,
        'Check says who hits or shoots otherwise now; a Black Mage did not hit before')
    inUse.joinWas, A.attackNow, m.Koten.job = before, attackNow, JOB.NIN
end
check(plans.clean(mine, true).joinWas == nil or plans.clean(mine, true).joinWas.attack == nil, 'a plan of now says nothing about Attack')
xi.bots.partyWords = before

print = realPrint
print(string.format('test_alliance_row_order: %d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
