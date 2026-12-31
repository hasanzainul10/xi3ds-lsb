-----------------------------------
-- (2026-12-17, the "plain meaning" audit) Stack up, Bring the enemy and the marks of the plan's Defaults do what they say. Run on the
-- real alliance.lua, alliance_marks.lua, alliance_calls.lua and alliance_plans.lua (alliance_marks_fixture.lua). Each check is a
-- player's sentence.
--   luajit test_alliance_plain_marks.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_plain_marks.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M
for name, id in pairs({ BST = 9, SAM = 12, SMN = 15, BLU = 16, COR = 17, PUP = 18, DNC = 19, SCH = 20, GEO = 21, RUN = 22, DRG = 14 }) do
    xi.job[name] = id
end

xi.element = { FIRE = 1, ICE = 2, WIND = 3, EARTH = 4, THUNDER = 5, WATER = 6, LIGHT = 7, DARK = 8 }
xi.mobSkill = {}
xi.module = { registerCommand = function() end }
xi.v2 = { party = { alliancesOn = function() return true end }, requests = { mob = function(_, id) return F.mobs[id] end } }
xi.squad.plansOn = function() return true end
GetSquad = function() return {} end
SquadSpellKind = function() return 'party' end
BotAbilityNeedsEnemy = function() return false end
GetSpell = function() return { getLevel = function() return 0 end } end
xi.v2.words = assert(loadfile(root .. '/modules/custom/v2/words.lua'))()
xi.bots.partyWords = function() end
xi.bots.GETUP_WORDS = { safe = 'when safe', call = 'on my call', now = 'at once' }
local C = dofile(root .. '/modules/custom/lua/alliance_calls.lua')
local plans = dofile(root .. '/modules/custom/lua/alliance_plans.lua') or xi.alliance.plans
plans = type(plans) == 'table' and plans.cleanDefaults ~= nil and plans or xi.alliance.plans

-- you; pt1 Oriel (PLD), Mira (WHM); pt2 Koten (WAR), Paku (BLM)
local me = F.character(1, 'Player', 1, false)
local states = {}
local function member(name, job, back)
    local e = F.character(21000001 + #states, name, job, true)
    e.back = back
    states[#states + 1] = e
    states[e:getID()] = { mode = 'follow' }
    return e
end

local oriel, mira, koten, paku = member('Oriel', 7), member('Mira', 3, true), member('Koten', 1), member('Paku', 4, true)
xi.bots.state = function(id) return states[id] end
local p1, p2 = F.party(me, oriel, mira), F.party(koten, paku)
F.ally(p1, p2)
A.register(me, oriel, 1)
A.register(me, mira, 1)
A.register(me, koten, 2)
A.register(me, paku, 2)
A.setFormed(me)

local BASE = { 'follow', 'join defend', 'engagedist 20', 'tankpos front', 'meleepos behind', 'rangedpos any', 'spacing 3', 'raisewait 3', 'getup now', 'weakness rest', 'rest 100', 'restfight off' }
local function defaults(own)
    local list = {}
    for _, row in ipairs(BASE) do
        list[#list + 1] = row
    end

    for _, row in ipairs(own) do
        list[#list + 1] = row
    end

    A.plan(me).defaultCalls = list
    C.applyDefaults(me, nil, 'plan load', true)
end

local function enter(zone)
    F.zone.id = zone
    for _, e in ipairs({ me, oriel, mira, koten, paku }) do
        e.zone = zone
    end

    for _, e in ipairs({ oriel, mira, koten, paku }) do
        M.begin(e, states[e:getID()], me)
    end
end

local function at(e)
    return A.call(e, 'to')
end

-----------------------------------
-- Stack up
-----------------------------------
F.put(oriel, 10, 0)
F.put(koten, 40, 0)
F.put(paku, 45, 0)
check(C.line(me, 'pt2 stack', true) and A.call(koten, 'stack') == true, '(pt2 stack)')
local crab = F.monster(0x1000000 + 100 * 4096 + 7, 'Crab')
F.put(crab, 12, 0)
F.clock = F.clock + 1
F.follows = {}
check(M.turn(paku, states[paku:getID()], me, crab, true) == true and F.follows[paku:getID()].target == oriel,
    'pt2 stacks on the main tank, which is in pt1 (it stacked on one of its own)')
F.follows = {}
check(M.turn(koten, states[koten:getID()], me, nil) == true and F.follows[koten:getID()].target == oriel, '... between fights too')
check(M.turn(oriel, states[oriel:getID()], me, crab, false) == false, '... and the tank stands as it always does')
oriel.alive = false
F.clock = F.clock + 1
F.follows = {}
check(M.turn(paku, states[paku:getID()], me, nil) == true and F.follows[paku:getID()].target == koten, 'the tank is down: on the first of them that fights up close')
oriel.alive = true
C.line(me, 'pt2 stack off', true)

-----------------------------------
-- marks in the Defaults
-----------------------------------
enter(100)
for _, zone in ipairs({ 100, 101, 102 }) do
    A.plan(me).zones[zone] = { marks = {}, routes = {}, layouts = {} }
end

A.plan(me).zones[100].marks.wall = { x = 40, y = 0, z = 0 }
A.plan(me).zones[102].marks.wall = { x = -20, y = 0, z = 5 }
defaults({ 'pt2 to wall' })
check(at(koten) == 'wall' and at(paku) == 'wall' and at(oriel) == nil, 'my Defaults: pt2 goes to wall')
enter(101)
check(at(koten) == nil and at(oriel) == nil, 'an area with no mark wall: pt2 follows me')
enter(102)
check(at(koten) == 'wall' and at(paku) == 'wall' and at(oriel) == nil, 'the next area has a mark wall: pt2 goes to it (it never did again)')
M.begin(koten, states[koten:getID()], me)
check(states[koten:getID()].markCamp ~= nil and states[koten:getID()].markCamp.x == -20, '... to the one of this area')
enter(100)
check(at(koten) == 'wall', 'and back in the first area')

-- what I ordered
check(C.line(me, 'pt2 follow', true) and at(koten) == nil, '(I tell pt2 to follow)')
enter(102)
check(at(koten) == nil and A.record(me).orders['pt2|place'] ~= nil, 'another area: my order to follow stands, the Defaults do not send them off')
C.cancelOrder(me, 'pt2', 'place')
check(at(koten) == 'wall', 'taken out of In force: to the wall of this area')
check(C.line(me, 'pt1 to wall', true) and at(oriel) == 'wall' and A.record(me).orders['pt1|place'] ~= nil, '(I send pt1 to the mark)')
enter(101)
check(at(oriel) == nil and A.record(me).orders['pt1|place'] == nil, 'another area: that order is over, and no longer in force')
enter(100)
check(at(oriel) == nil and at(koten) == 'wall', '... it was about the place I gave it in; the row of the Defaults is for every area')

-- a tactic that is on
defaults({})
A.plan(me).tactics.hold = nil
A.plan(me).tactics.door = { about = '', on = { 'pt2 to wall' } }
C.line(me, 'tactic door', true)
enter(102)
check(at(koten) == 'wall', 'a tactic that is on sends pt2 to the wall of the next area too')
C.line(me, 'tactic door off', true)
check(at(koten) == nil, 'and off: they follow')
enter(100)

-----------------------------------
-- Bring the enemy
-----------------------------------
local why = plans.defaultProblem(me, 'bring to wall', #BASE + 1)
check(type(why) == 'string' and why:find('done once, for one fight', 1, true) ~= nil, '"bring to wall" as a new row of the Defaults is refused, with why: ' .. tostring(why))
defaults({ 'bring to wall', 'pt2 hold magic' })
check(A.call(oriel, 'bring') == nil and (A.call(koten, 'hold') or {}).magic == true, 'a row from before does nothing; the rows around it hold')
A.plan(me).defaultCalls = plans.cleanDefaults(A.plan(me).defaultCalls)
local row = plans.readRows(A.plan(me).defaultCalls)[1]
check(row.call == 'bring to wall' and row.why == C.BRING_ONCE, '... it is still shown, with the reason')
me.told = {}
plans.sayDefaults(me, A.plan(me))
check(me.told[1] ~= nil and me.told[1]:find('^squadpanel:aldf|1|0|bring to wall|.*|1$') ~= nil and me.told[2]:find('|1$') == nil, '... in the menu\'s line too: ' .. tostring(me.told[1]))
check(C.line(me, 'bring to wall', true) and A.call(oriel, 'bring') == 'wall', 'as an order the main tank brings it')
C.line(me, 'bring off', true)
A.plan(me).tactics.drag = { about = '', on = { 'bring to wall' } }
C.line(me, 'tactic drag', true)
check(A.call(oriel, 'bring') == 'wall', 'and as a call of a tactic')
for _, entry in ipairs(C.catalogue()) do
    check(entry.id ~= 'bring' or entry.row == false, 'the menu\'s list for the Defaults does not offer it')
end

F.finish('test_alliance_plain_marks')
