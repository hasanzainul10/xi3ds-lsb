-- Alliance plans on the real shared state: alliance_plans.lua together with the real alliance.lua (the other
-- test_alliance_plans_*.lua files use a small stand-in for it). Save, load through A.usePlan, the "changed" rule with
-- alliance.lua's own flag (every role edit sets it, a tank swap does not), the menu's lines, sharing with the jobs of
-- the members that are out, the walk across a formed alliance, and a server restart: the plan in use comes back, what
-- is of the session (calls, tactics on, the kill order, the formed alliance) does not.
-- The game's stand-ins are those of test_alliance_state.lua: this file runs that file's set-up part and goes on.
--   luajit test_alliance_plans_state.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_state.lua <server root>')
local f = assert(io.open(root .. '/modules/custom/tests/test_alliance_state.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local mark = "dofile(root .. '/modules/custom/lua/alliance.lua')\n"
local cut = assert(base:find(mark, 1, true), 'test_alliance_state.lua: the line that loads alliance.lua was not found')
local prefix = base:sub(1, cut + #mark - 1)

local body = [==[
local A = xi.alliance
local WAR, WHM, BLM, PLD, NIN = 1, 3, 4, 7, 13
xi.job = { THF = 6, RDM = 5, BLM = 4, BRD = 10, NIN = 13 }
xi.immunity = { STUN = 8 }
local overrides, timers = {}, {}
Module = { new = function() return { addOverride = function(_, name, fn) overrides[name] = fn end } end }
super = function() return 'super' end
package.preload['modules/module_utils'] = function() return true end
GetSquad = function() return {} end

-- what a character needs beyond test_alliance_state.lua's: a support job, a level, HP / MP / TP, a speed, a target
local function more(e, sub)
    function e:getSubJob() return sub end
    function e:getMainLvl() return 75 end
    function e:getHPP() return 100 end
    function e:getMPP() return 80 end
    function e:getMaxMP() return 400 end
    function e:getTP() return 0 end
    function e:getSpeed() return 50 end
    function e:getBaseSpeed() return 50 end
    function e:getCursorTarget() return nil end
    function e:timer(ms, fn) timers[#timers + 1] = { who = self, fn = fn } end
    return e
end

local me = more(character(1, 'Sprinkles', WAR, false), NIN)
local oriel = more(character(21000001, 'Oriel', NIN, true), WAR)
local koten = more(character(21000002, 'Koten', PLD, true), WAR)
local mira = more(character(21000003, 'Mira', WHM, true), BLM)
local paku = more(character(21000004, 'Pakukaku', BLM, true), WHM)
local wabu = more(character(21000005, 'Wabubabu', BLM, true), 5)
local p1 = party(me, oriel, koten, mira)
local p2 = party(paku, wabu)

local plansOn = false -- (2026-12-16) squad.lua's answer: plans for this player (the switch on and New squadmates)
xi.squad.plansOn = function() return plansOn end
xi.squad.plansClassic = function() return 'Plans need New squadmates.' end
xi.squad.howNew = function() return 'how' end
dofile(root .. '/modules/custom/lua/alliance_plans.lua')
local plans = assert(xi.alliance.plans, 'alliance_plans.lua loads on the real alliance.lua')
local disk = {}
local fs =
{
    exists = function(path) return disk[path] ~= nil end,
    read = function(path) return disk[path] end,
    write = function(path, text) disk[path] = text return true end,
    rename = function(from, to) disk[to], disk[from] = disk[from], nil return true end,
    remove = function(path) disk[path] = nil return true end,
    replace = function(from, to) disk[to], disk[from] = disk[from], nil return true end,
}
plans.files = function() return fs end

local function run(line)
    me.told = {}
    local words = {}
    for word in line:gmatch('%S+') do
        words[#words + 1] = word
    end

    plans.command(me, words)
end

local function told(pattern)
    for _, line in ipairs(me.told) do
        if line:find(pattern) then
            return line
        end
    end

    return nil
end

-- ================================================================ a player who uses none of it (Classic squadmates: no plans)
plans.panel(me)
check(A.record(me) == nil and #me.told == 0, 'the panel hook says nothing and keeps nothing for a Classic player')
local walk = plans.walk(me)
check(#walk == 4 and A.record(me) == nil, 'the walk without an alliance is the party, and makes no record')
plansOn = true

-- ================================================================ an alliance, roles, a plan
ally(p1, p2)
A.cache = {}
A.register(me, paku, 2)
A.register(me, wabu, 2)
A.setFormed(me)
local lineup = A.plan(me).lineup
lineup[1], lineup[2] = { 'oriel', 'koten', 'mira' }, { 'pakukaku', 'wabubabu' }
A.touch(me)
local plan = plans.working(me)
check(plan.slots[1][2].name == 'koten' and plan.slots[1][2].job == 'PLD' and plan.slots[2][2].name == 'wabubabu' and plan.slots[2][2].sub == 'RDM',
    'the slots follow the line-up when the plan is touched, with the jobs of the members that are out')
check(not plans.changed(me), 'a plan keeps itself: nothing is ever "not saved"')
A.setRole(me, 'tanks', { 'koten', 'oriel' })
A.setRole(me, 'stunners', { 'wabubabu', 'pakukaku' })
run('save tiamat')
check(told('^The plan tiamat %(a copy of the plan you used%) is in use') ~= nil and A.plan(me).name == 'tiamat', 'save <name>: a copy, kept and in use')
check(disk[plans.PATH] ~= nil and disk[plans.PATH]:find('tanks={"koten","oriel"}', 1, true) ~= nil, 'the roles are in the file in their order')

-- a swap turns the tanks: alliance.lua does not flag it, and it is not a change to warn about
local first = A.swap(me)
check(first ~= nil and A.plan(me).roles.tanks[1] == 'oriel' and not plans.changed(me), 'a tank swap is not an unsaved change')
local none, whyNone = A.swap(me, 'nobody')
check(none == nil and type(whyNone) == 'string', '(2026-12-16) a swap that cannot be made still says why: ' .. tostring(whyNone))
-- a role edit is kept in the plan a moment later, the tanks in the order the player gave them (not the swap's)
A.setRole(me, 'stunners', { 'pakukaku' })
timers[#timers].fn(timers[#timers].who)
local keptTiamat = plans.saved(plans.readStore(), 1, 'tiamat').plan
check(#keptTiamat.roles.stunners == 1 and keptTiamat.roles.tanks[1] == 'koten', 'a role edit is kept in the plan; a tank swap is not: ' .. table.concat(keptTiamat.roles.tanks, ' '))
A.setRole(me, 'stunners', { 'wabubabu', 'pakukaku' })
run('load tiamat')
check(told('^Using the plan tiamat') ~= nil, 'so load does not ask')
check(A.plan(me).roles.tanks[1] == 'koten' and names(A.role(me, 'tanks')) == 'Koten Oriel', 'the loaded plan is in force: the saved turn order, through A.usePlan')
check(koten.vars.ALLY_TANK == 1 and oriel.vars.ALLY_TANK == 2, 'and the engine reads it (ALLY_TANK)')
check(A.plan(me) ~= plans.saved(plans.readStore(), 1, 'tiamat').plan, 'the plan in use is its own table')

A.setRole(me, 'sleepers', { 'pakukaku' })
run('load general')
check(A.plan(me).roles.sleepers == nil and names(A.role(me, 'sleepers')) == '', 'another plan loaded: its roles are in the state')
run('load tiamat')
check(A.plan(me).roles.sleepers[1] == 'pakukaku', 'and back: the role set before is in tiamat, nothing was asked')
A.plan(me).roles.sleepers = nil
A.touch(me)

-- ================================================================ check, the menu's lines, sharing
run('check')
check(told('^Plan check') ~= nil and told('tanks: nobody') == nil and told('healers: nobody') == nil and told('is not out') == nil,
    'check: nothing false about a line-up that is out, tanks set and a White Mage by job')
A.setTactic(me, A.members(me, { { party = 2 } }), 'air', true)
A.setCall(me, { koten }, 'hold2hr', true)
run('ui')
check(me.told[1]:find('^squadpanel:al|1|tiamat|0|pt1|pt2|pt3|100|') ~= nil, 'al: formed, the plan by name, nothing unsaved')
check(told('^squadpanel:alm|1|2|Koten|PLD|75|WAR|1|0|0|0|%-|1$') ~= nil and told('^squadpanel:alm|2|1|Pakukaku|BLM|75|WHM|1|') ~= nil, 'alm: the members with their party and place')
check(told('^squadpanel:ald|Koten|tanks 1||') ~= nil and told('hold2hr') ~= nil, 'ald: the role with its turn and a standing call from the record')
check(told('^squadpanel:ald|Wabubabu|stunners 1|air|') ~= nil and told('^squadpanel:alt|air|2||0$') ~= nil, 'a tactic on in party 2 only: on the member and with the party mask')
check(me.told[#me.told] == 'squadpanel:alend|5', 'alend')
for _, line in ipairs(me.told) do
    check(#line <= 150, 'a menu line fits a chat line')
end

me.told = {}
plans.panel(me)
check(#me.told == 1 and me.told[1]:find('^squadpanel:alsum|1|tiamat|0|') ~= nil, 'the panel hook: one summary line once there is a record')

run('export tiamat')
local file = disk[plans.SHARE_DIR .. '/tiamat.plan.txt']
check(file ~= nil and not file:find('koten', 1, true) and file:find('tanks={"#1.2","#1.1"}', 1, true) ~= nil and file:find('{gambits={PLD="auto"},job="PLD",sub="WAR"}', 1, true) ~= nil,
    'export: roles as slots, slots with the jobs of the members that are out, no names')
run('import tiamat as copy1')
run('load copy1')
check(names(A.role(me, 'tanks')) == 'Koten Oriel' and names(A.role(me, 'stunners')) == 'Wabubabu Pakukaku' and told('Lined up by job') ~= nil,
    'the shared plan loaded again: the same members by their jobs, the same turn orders')

-- ================================================================ the walk across the alliance
local all, partyOf = plans.walk(me)
check(#all == 6 and partyOf[paku.id] == 2 and partyOf[oriel.id] == 1, 'the walk in a formed alliance: party 1, then the members in party 2')
local stranger = more(character(21000009, 'Stranger', WAR, true), 0)
p2.members[#p2.members + 1] = stranger
stranger.party = p2
local visitor = more(character(2, 'Visitor', WAR, false), 0)
ally(p1, p2, party(visitor))
A.cache = {}
A.register(visitor, stranger, 2)
all = plans.walk(me)
check(#all == 6, 'a member another player of the alliance controls is not in it: ' .. names(all))

-- ================================================================ a server restart
-- a session: a mark, a role that is not saved, and what is of the moment (a tactic on, a standing call, a kill order)
A.setKill(me, monster(900, 'Tiamat'))
A.plan(me).zones[100] = { marks = { wall = { x = 10.5, y = -2, z = 300.25 } }, routes = {}, layouts = {} }
A.setRole(me, 'sleepers', { 'pakukaku' })
timers = { timers[#timers] }
timers[1].fn(timers[1].who)
local stored = plans.saved(plans.readStore(), 1, 'copy1')
check(stored ~= nil and stored.plan.name == 'copy1' and stored.plan.zones[100].marks.wall.z == 300.25 and stored.plan.roles.sleepers[1] == 'pakukaku',
    'the plan in use is written into itself a moment after it changed')
check(#plans.saved(plans.readStore(), 1) == 3 and plans.saved(plans.readStore(), 1, plans.WORKING).plan.inUse == 'copy1', 'the pointer names it (General, tiamat, copy1)')
local c = A.record(me)
check(c.formed and #c.kill == 1 and next(c.calls) ~= nil and next(c.tactics.member) ~= nil, 'the session has a formed alliance, a kill order, a call and a tactic on')
local lineupBefore = plans.text(A.plan(me).lineup)
local tanksBefore = table.concat(A.plan(me).roles.tanks, ' ')

-- the restart: nothing is left in memory, every character is a new one
A.records, A.index, A.cache = {}, {}, {}
for _, key in ipairs({ 'pointed', 'unwritten', 'written', 'looked', 'restored' }) do
    plans[key] = {}
end

for _, one in ipairs({ me, oriel, koten, mira, paku, wabu }) do
    one.vars = {}
end

timers = {}
check(overrides['xi.player.onGameIn'](oriel, false, false) == 'super' and A.record(oriel) == nil, 'a bot that logs in gets no record')
check(overrides['xi.player.onGameIn'](visitor, false, false) == 'super' and A.record(visitor) == nil,
    'a player the store keeps no plan in use for gets no record at the log in')
check(overrides['xi.player.onGameIn'](me, false, false) == 'super', 'the log in goes on as before')
c = A.record(me)
check(c ~= nil and c.plan.name == 'copy1' and c.plan.zones[100].marks.wall.x == 10.5 and c.plan.roles.sleepers[1] == 'pakukaku',
    'after the restart the plan in use is back at the log in: its name, the mark, the role')
check(plans.text(c.plan.lineup) == lineupBefore and table.concat(c.plan.roles.tanks, ' ') == tanksBefore, 'the line-up and the turn order of the tanks too')
check(c.formed == false and #c.kill == 0 and next(c.calls) == nil and next(c.tactics.default) == nil and next(c.tactics.member) == nil and
    next(c.leaders) == nil and next(c.members) == nil, 'nothing of the session is back: not formed, no kill order, no call, no tactic on')
run('')
check(told('^Plan in use: copy1 %(changes autosave%)') ~= nil and told('last session') ~= nil, 'the plan says it is the one of the last session')
A.tick(clock)
check(names(A.role(me, 'sleepers')) == 'Pakukaku' and koten.vars.ALLY_TANK == 1, 'and the engine reads the roles again once the members are out')
overrides['xi.player.onGameIn'](me, false, true)
check(A.record(me) == c and c.plan.roles.sleepers ~= nil, 'coming into the next area changes nothing')
run('save')
check(told('^Plans keep themselves') ~= nil, 'save: there is nothing to save')

-- ================================================================ an import, with alliance.lua's own name rules
-- each name is checked as what it is: a party called "pt1" or "tanks", a mark called "hold" or as a member, a route
-- called "kite", a layout called "mages" would be misread in a call; a watchlist may be called "stun"
A.plan(me).zones[100].routes.ring = { 'wall', 'wall' }
disk[plans.SHARE_DIR .. '/names.plan.txt'] = '{format="xifo-plan",version=1,plan={name="names",partyNames={[1]="pt1",[2]="tanks",[3]="north"},'
    .. 'tactics={hold="x",air="y",camp="z"},watchlists={stun={"a"},delete={"b"}},zones={[7]={'
    .. 'marks={hold={x=1,y=1,z=1},wall={x=1,y=1,z=1},camp={x=2,y=2,z=2},recovery={x=3,y=3,z=3},koten={x=1,y=1,z=1},ring={x=4,y=4,z=4}},'
    .. 'routes={kite={"wall","camp"},loop={"wall","camp"}},layouts={mages={[1]="wall"},air={[1]="wall"}}}}}}'
run('import names')
local imported = plans.saved(plans.readStore(), me:getID(), 'names')
check(imported ~= nil and told('^Imported the plan names') ~= nil, 'the plan is imported')
local got = imported.plan
check(got.partyNames[1] == nil and got.partyNames[2] == nil and got.partyNames[3] == 'north', 'party names "pt1" and "tanks" are left out, "north" stays')
check(told('the party name pt1 %(pt1 is a word for who is called%)') ~= nil and told('the party name tanks %(tanks is a role%)') ~= nil, 'and the answer says which, and why')
check(got.tactics.hold == nil and got.tactics.camp == nil and got.tactics.air.about == 'y' and told('the tactic hold %(hold is a call%)') ~= nil, 'a tactic called "hold" or "camp" is left out')
check(got.watchlists.stun ~= nil and got.watchlists.delete == nil and told('the watchlist delete %(delete is a command word%)') ~= nil, 'a watchlist may be called "stun"; a command word is left out')
local z = got.zones[7]
check(z.marks.hold == nil and z.marks.koten == nil and z.marks.wall ~= nil and z.marks.camp ~= nil and z.marks.recovery ~= nil, 'marks called "hold" or as one of your members are left out; camp and recovery are the squad\'s own')
check(told('the mark hold %(hold is a call%)') ~= nil and told('the mark koten %(koten is a member%)') ~= nil, 'said too')
check(z.marks.ring ~= nil, 'a route of the plan in use has no say in an imported plan\'s marks')
check(z.routes.kite == nil and z.routes.loop ~= nil and z.layouts.mages == nil and z.layouts.air ~= nil, 'a route called "kite" and a layout called "mages" are left out')
A.plan(me).zones[100].routes.ring = nil

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
]==]

local chunk = assert((loadstring or load)(prefix .. body, '=test_alliance_plans_state'))
chunk()
