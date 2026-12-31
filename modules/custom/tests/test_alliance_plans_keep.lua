-- Alliance plans, the plan in use keeps itself (alliance_plans.lua, plan format 2, 2026-12-16): it is a named plan of the
-- store (General at the first use), written a few seconds after it changes (once for a burst of changes), and the entry
-- '#working' is only a pointer to it, so it is back at the log in after a restart. A player the store keeps nothing for
-- gets no record at the log in, the pointer's name is no name a player can use, a damaged line loses only itself, a write
-- that fails is said in the server log. The real alliance_plans.lua with stand-ins (alliance_plans_prelude.lua); files
-- are kept in memory.
--   luajit test_alliance_plans_keep.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_keep.lua <server root>')
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, check, A = T.plans, T.check, T.A

local function run(player, line)
    player.lines = {}
    local words = {}
    for word in line:gmatch('%S+') do
        words[#words + 1] = word
    end

    plans.command(player, words)
end

-- how often the data file was written
local writes = 0
local replace = T.fs.replace
T.fs.replace = function(from, to)
    writes = writes + (to == plans.PATH and 1 or 0)
    return replace(from, to)
end

-- the server stops and starts: nothing is left in memory, the files stay
local function restart()
    A.records = {}
    T.timers = {}
    for _, key in ipairs({ 'unwritten', 'written', 'pointed', 'looked', 'restored', 'incoming', 'unread' }) do
        plans[key] = {}
    end
end

local function login(player, zoning)
    return T.overrides['xi.player.onGameIn'](player, false, zoning == true)
end

-- the seconds pass and the timers that are due run
local function wait(seconds)
    T.now = T.now + seconds
    return T.runTimers()
end

-- the pointer entry, and a named plan's entry
local function pointer(id)
    local store = plans.readStore()
    return plans.saved(store, id, plans.WORKING), store
end

local function named(id, name)
    return plans.saved(plans.readStore(), id, name)
end

-- what the other streams' setup commands do: write into the plan in use and touch it
local function setUp(player)
    plans.ensure(player)
    local plan = A.plan(player)
    plan.lineup = { { 'oriel' }, { 'koten', 'mira' }, { 'paku', 'wabu' } }
    plan.roles.tanks = { 'koten', 'oriel' }
    plan.roles.stunners = { 'wabu', 'paku' }
    plan.zones[7] = { marks = { wall = { x = 1.5, y = -2, z = 300.25, r = 4 } }, routes = { loop = { 'wall' } }, layouts = { air = { [1] = 'wall' } } }
    A.touch(player)
    return plans.working(player)
end

-- ================================================================ the name of the pointer is no name of a plan
check(plans.word(plans.WORKING) == nil and plans.who(plans.WORKING) == nil, 'the pointer entry has a name the naming rules never give')
check(type(T.overrides['xi.player.onGameIn']) == 'function', 'the file asks for the log in (xi.player.onGameIn)')
check(plans.clean({ name = plans.WORKING }, true).name == nil and plans.clean({ name = 'Two Words' }, true).name == nil,
    'and a plan is never called by it: a name that is no plan name is dropped, also from your own file')

-- ================================================================ General at the first use, then a burst of changes is one write
local player, c = T.world({})
check(c.plan == nil and plans.ensure(player) ~= nil and writes == 1, 'the first use makes General and keeps it at once')
check(A.plan(player).name == plans.GENERAL and A.plan(player).general == true and named(4, 'general') ~= nil and
    pointer(4).plan.inUse == 'general', 'General is in use, an entry of its own, and the pointer names it')
writes, T.timers = 0, {} -- (the stand-in A.usePlan fires "plan": alliance.lua's does not)
local plan = setUp(player)
plan.partyNames[2] = 'north'
A.touch(player)
plan.careful = { wabu = 80 } -- (2026-12-14: a field of the removed careful setting, left in memory: not written)
A.touch(player)
plan.watchlists.stun = { 'horrid roar' }
A.touch(player)
plan.tactics.air = 'ranged and magic only'
A.touch(player)
check(writes == 0 and #T.timers == 1, 'five changes in a row: nothing is written yet, and one timer waits')
check(wait(plans.KEEP_AFTER - 1) == 0 and writes == 0, 'not before its time')
check(wait(1) == 1 and writes == 1, 'then the plan in use is written, once')
local entry = named(4, 'general')
check(entry ~= nil and entry.plan.name == 'general' and entry.plan.partyNames[2] == 'north' and entry.plan.careful == nil and
    entry.plan.watchlists.stun[1] == 'horrid roar' and entry.plan.tactics.air.about == 'ranged and magic only', 'into the plan itself, with all five changes')
check(pointer(4).plan.inUse == 'general' and pointer(4).plan.lineup == nil, 'the pointer stays a pointer')
check(T.disk[plans.PATH]:find('name="#working"', 1, true) ~= nil and loadstring(T.disk[plans.PATH]) ~= nil, 'as lines of the data file, which is still valid Lua')
A.touch(player)
check(wait(plans.KEEP_AFTER) == 1 and writes == 1, 'a touch that changed nothing is not written again')
plan.roles.sleepers = { 'paku' }
A.touch(player)
check(wait(plans.KEEP_AFTER) == 1 and writes == 2 and named(4, 'general').plan.roles.sleepers[1] == 'paku', 'the next change is the next write')

-- ================================================================ the pointer is not one of the plans
run(player, 'list')
check(T.said(player, '^Your plans: General$') ~= nil and T.said(player, 'working') == nil, '!squad plan list shows General, not the pointer')
run(player, 'ui plans')
check(T.said(player, '^squadpanel:alpend|1$') ~= nil and T.said(player, '^squadpanel:alp|general|0|1|2|2|%d+|1|1$') ~= nil, 'nor does the menu')
for _, line in ipairs({ 'save #working', 'load #working', 'delete #working', 'export #working', 'save WORKING#', 'load #WORKING members', 'new #working' }) do
    writes = 0
    run(player, line)
    check(writes == 0 and pointer(4).plan.inUse == 'general' and A.plan(player).name == 'general' and A.plan(player).roles.sleepers ~= nil,
        string.format('"%s" is refused: the pointer and the plan in use are as they were', line))
end

run(player, 'delete working')
check(T.said(player, 'Not deleted: there is no plan called working') ~= nil and pointer(4) ~= nil, 'the word without the sign is a plan name like any other: there is no such plan')

-- a share file that calls itself by the pointer's name, and an import that asks for it
local share = plans.toShare(plans.working(player))
share.name = plans.WORKING
T.disk[plans.SHARE_DIR .. '/evil.plan.txt'] = string.format('{format="%s",version=%d,plan=%s}', plans.FORMAT, plans.VERSION, (plans.text(share)))
run(player, 'import evil')
check(T.said(player, 'Not imported: the plan has no name') ~= nil, 'a shared plan with that name has no name')
run(player, 'import evil as #working')
check(T.said(player, 'Not imported: the plan has no name') ~= nil and #plans.saved(plans.readStore(), 4) == 1, 'and cannot be imported as it')
run(player, 'code begin')
run(player, string.format('code part 1 %s', (plans.encode(share))))
run(player, 'code end #working')
check(T.said(player, '^squadpanel:alimp|%-$') ~= nil and pointer(4).plan.inUse == 'general', 'nor from the menu, as a share code')

-- twenty plans and General: General takes no place of the twenty, and is written with the twenty there
for i = 1, plans.MAX_PLANS do
    plans.keep(4, string.format('p%d', i), plans.empty(), false)
end

plan.roles.pullers = { 'oriel' }
A.touch(player)
wait(plans.KEEP_AFTER)
check(named(4, 'general').plan.roles.pullers ~= nil and plans.count(plans.readStore(), 4) == plans.MAX_PLANS, 'with twenty plans General is still written')
check(select(2, plans.keep(4, 'onemore', plans.empty(), false)):find('delete one first') ~= nil, 'and a twenty-first plan is still refused')
run(player, 'new onemore')
check(T.said(player, 'the most there can be') ~= nil and A.plan(player).name == 'general', 'so is new: General stays in use')
for i = 1, plans.MAX_PLANS do
    plans.keep(4, string.format('p%d', i), nil)
end

-- ================================================================ the restart: line-up, roles, marks and the rest are back
local before = plans.text(plans.clean(A.plan(player), true))
c.formed, c.calls, c.tacticsOn = true, { [21000001] = { to = 'wall' } }, { { 'air' } }
restart()
check(A.record(player) == nil, 'after the restart there is no record')
local applied = {}
xi.alliance.calls = { applyDefaults = function(who, ids, why) applied[#applied + 1] = { who = who, ids = ids, why = why } end }
writes = 0
check(login(player) == 'super', 'the log in goes on as before')
c = A.record(player)
plan = c and c.plan or {}
check(c ~= nil and plans.text(plans.clean(plan, true)) == before, 'the plan in use is back as it was, without the player doing anything')
check(plan.lineup[2][2] == 'mira' and plan.roles.tanks[1] == 'koten' and plan.roles.stunners[2] == 'paku' and plan.zones[7].marks.wall.z == 300.25 and
    plan.zones[7].marks.wall.r == 4 and plan.zones[7].routes.loop[1] == 'wall' and plan.zones[7].layouts.air[1] == 'wall',
    'line-up, roles in their order, marks with what a mark keeps, routes and layouts')
check(plan.partyNames[2] == 'north' and plan.careful == nil and plan.watchlists.stun[1] == 'horrid roar' and plan.tactics.air ~= nil,
    'party names, watchlists and tactic names (no careful)')
check(c.formed ~= true and next(c.calls or {}) == nil and c.tacticsOn == nil, 'nothing of the session with it: not formed, no call, no tactic on')
check(#applied == 1 and applied[1].who == player and applied[1].ids == nil and applied[1].why == 'log in',
    'and its Defaults are applied, for everyone (who comes out later too)')
check(writes == 0, 'what came back is not written again')
run(player, '')
check(T.said(player, '^Plan in use: General %(changes autosave%)$') ~= nil and T.said(player, '^It is as you left it in your last session%.$') ~= nil,
    '!squad plan says which plan, and that it is the one of the last session')
login(player, true)
check(A.record(player) == c and #applied == 1 and writes == 0, 'coming into the next area does nothing more')
xi.alliance.calls = nil

-- another plan in use: the pointer follows, every change goes into that plan, General keeps what it had
run(player, 'new tiamat copy')
check(A.plan(player).name == 'tiamat' and pointer(4).plan.inUse == 'tiamat' and named(4, 'tiamat').plan.roles.tanks[1] == 'koten',
    'new <name> copy: the copy is kept and in use at once, the pointer names it')
A.plan(player).zones[7].marks.ledge = { x = 9, y = 9, z = 9 }
A.touch(player)
wait(plans.KEEP_AFTER)
check(named(4, 'tiamat').plan.zones[7].marks.ledge ~= nil and named(4, 'general').plan.zones[7].marks.ledge == nil, 'a change is kept in the plan in use only')
restart()
login(player)
check(A.plan(player).name == 'tiamat' and A.plan(player).zones[7].marks.ledge ~= nil, 'after a restart: that plan, with the change, nothing is unsaved')
run(player, '')
-- (glue: the list's usage names "save <name> (Save as)", the chat word for a copy)
check(T.said(player, 'changed since') == nil and T.said(player, 'not saved') == nil and T.said(player, 'unsaved') == nil and
    T.said(player, 'save to keep') == nil, 'and nothing says it is not saved')
run(player, 'load general')
check(T.said(player, '^Using the plan General') ~= nil and A.plan(player).zones[7].marks.ledge == nil and pointer(4).plan.inUse == 'general',
    'load asks nothing: the plan left is kept as it was')
check(named(4, 'tiamat').plan.zones[7].marks.ledge ~= nil, 'and tiamat still has its mark')

-- the plan the pointer names was deleted elsewhere (the launcher's plans window): General
run(player, 'load tiamat')
local store = plans.readStore()
local _, at = plans.saved(store, 4, 'tiamat')
table.remove(store.entries, at)
plans.writeStore(store)
restart()
check(login(player) == 'super' and A.record(player) == nil, 'the log in: the plan in use is gone, nothing is made then')
run(player, '')
check(A.plan(player).name == 'general' and pointer(4).plan.inUse == 'general', 'the first use: General is in use again')

-- ================================================================ no record for a player the store keeps nothing for
restart()
local other = T.entity({ id = 6, name = 'Other' })
local nobody = T.entity({ id = 5, name = 'Nobody' })
plans.keep(6, 'saved', plans.empty(), false)
login(other)
check(A.record(other) == nil, 'a player with saved plans but no plan in use gets no record at the log in')
login(nobody)
check(A.record(nobody) == nil, 'nor does a player with nothing at all')
local reads = 0
local read = T.fs.read
T.fs.read = function(path)
    reads = reads + (path == plans.PATH and 1 or 0)
    return read(path)
end

login(other, true)
login(other, true)
check(reads == 0, 'the store is asked once a server run for a character, not at every area')
local bot = T.entity({ id = 21000050, name = 'Botty' })
plans.keep(21000050, plans.WORKING, { inUse = 'saved' }, false)
plans.keep(21000050, 'saved', plans.empty(), false)
reads = 0
login(bot)
check(reads == 0 and A.record(bot) == nil, 'a bot that logs in is not looked up at all')
T.fs.read = read
plans.panel(other)
check(A.plan(other).name == 'general' and T.said(other, '^squadpanel:alsum|0|general|0|') ~= nil and named(6, 'saved') ~= nil,
    'the panel answer is a first use: General is made beside the saved plans, and alsum names it')

-- a player who is in the game with a record keeps what is in memory
restart()
A.plan(player).roles.tanks = { 'newer' }
A.plan(player).name = 'general'
login(player)
check(A.plan(player).roles.tanks[1] == 'newer', 'a record that is there already is not replaced by the store\'s')

-- ================================================================ a damaged line loses only itself
restart()
player, c = T.world({})
T.disk = {}
setUp(player)
run(player, 'new tiamat copy')
wait(plans.KEEP_AFTER)
setUp(other)
A.plan(other).roles.tanks = { 'mine' }
wait(plans.KEEP_AFTER)
local lines, mine = {}, nil
for line in T.disk[plans.PATH]:gmatch('[^\n]+') do
    lines[#lines + 1] = line
    if line:find('owner=4', 1, true) and line:find('name="tiamat"', 1, true) then
        mine = #lines
    end
end

check(mine ~= nil and #lines == 9, 'the file: three header lines, General and tiamat, General of the other, two pointers, the last line')
lines[mine] = lines[mine]:sub(1, #lines[mine] - 25)
T.disk[plans.PATH] = table.concat(lines, '\n')
store = plans.readStore()
check(plans.saved(store, 4, 'tiamat') == nil and #store.bad == 1, 'a damaged line of a plan is left out')
check(plans.saved(store, 4, 'general') ~= nil and plans.saved(store, 6, 'general').plan.roles.tanks[1] == 'mine',
    'the other plan and the other character\'s plan stay')
restart()
login(player)
login(other)
check(A.record(player) == nil and A.record(other) ~= nil and A.plan(other).roles.tanks[1] == 'mine',
    'at the log in: nothing for the damaged one, the other one is back')
run(player, '')
check(A.plan(player).name == 'general' and A.plan(player).roles.stunners[1] == 'wabu', 'the first use: General, which the player had')
A.touch(player)
A.plan(player).roles.raisers = { 'mira' }
wait(plans.KEEP_AFTER)
store = plans.readStore()
check(plans.saved(store, 4, 'general').plan.roles.raisers ~= nil and #store.bad == 1 and T.disk[plans.PATH]:find('-- unreadable: {', 1, true) ~= nil,
    'the next write keeps the damaged line as a comment')

-- a pointer that reads but points at no plan name: no plan in use, General at the first use
T.disk[plans.PATH] = string.format('%s\n{owner=4,name="#working",saved=1,plan={inUse="Two Words"}},\n}\n', plans.HEADER)
restart()
login(player)
check(A.record(player) == nil, 'a pointer with no plan name in it brings nothing back')

-- ================================================================ a launcher that does not know the pointer
-- (it keeps every line it cannot place as an "unreadable" comment when it writes the file)
restart()
player, c = T.world({})
T.disk = {}
setUp(player)
wait(plans.KEEP_AFTER)
local demoted = T.disk[plans.PATH]:gsub('\n({name="#working",owner=4.-}),\n', '\n-- unreadable: %1\n')
check(demoted ~= T.disk[plans.PATH], 'the pointer as such a launcher leaves it: a comment')
T.disk[plans.PATH] = demoted
restart()
login(player)
check(A.record(player) ~= nil and A.plan(player).roles.tanks[1] == 'koten', 'the plan in use is found from the comment all the same')
A.plan(player).roles.pullers = { 'oriel' }
A.touch(player)
wait(plans.KEEP_AFTER)
check(T.disk[plans.PATH]:find('unreadable', 1, true) == T.disk[plans.PATH]:find('unreadable: and', 1, true) and pointer(4) ~= nil,
    'and it is a line again at the next write, with no comment left behind')

-- ================================================================ the timer goes with the character
restart()
player, c = T.world({})
T.disk = {}
plans.ensure(player)
writes = 0
setUp(player)
T.timers = {}
T.now = T.now + 1
login(player, true)
check(writes == 1 and named(4, 'general').plan.roles.tanks ~= nil, 'the character left the area before the timer came: the plan is written when it comes into the next')
A.plan(player).roles.pullers = { 'oriel' }
A.touch(player)
T.timers = {}
T.now = T.now + plans.KEEP_AFTER + 1
check(writes == 1, 'a timer that was lost writes nothing')
A.plan(player).roles.raisers = { 'mira' }
A.touch(player)
check(writes == 2 and named(4, 'general').plan.roles.pullers ~= nil and named(4, 'general').plan.roles.raisers ~= nil,
    'the next change after its time writes at once, with both changes')

-- ================================================================ a write that fails
T.failWrite = '.tmp'
local printed = {}
local realPrint = print
print = function(text)
    printed[#printed + 1] = text
end

A.plan(player).roles.kiters = { 'koten' }
A.touch(player)
player.lines = {}
wait(plans.KEEP_AFTER)
print = realPrint
-- (2026-12-16, review) and the player is told once, plainly (it was a line in the server log only)
check(writes == 2 and #printed == 1 and printed[1]:find('was not kept') ~= nil and #player.lines == 1 and
    player.lines[1]:find('is not kept just now', 1, true) ~= nil, 'a write that fails: the server log, the player told once, the file as it was')
T.failWrite = nil
A.touch(player)
wait(plans.KEEP_AFTER)
check(writes == 3 and named(4, 'general').plan.roles.kiters ~= nil, 'and the next change writes it')

-- ================================================================ (2026-12-15, review P7 and P8) nothing is lost unsaid
-- a plan in use that cannot be written as text: a line in the server log
printed = {}
print = function(text)
    printed[#printed + 1] = text
end

local realText = plans.text
plans.text = function(v, top)
    if type(v) == 'table' and v.lineup ~= nil and v.roles ~= nil and v.roles.pullers ~= nil then
        return nil, 'a number that is not finite cannot be saved'
    end

    return realText(v, top)
end

A.touch(player)
writes = 0
wait(plans.KEEP_AFTER)
print = realPrint
plans.text = realText
check(writes == 0 and #printed == 1 and printed[1]:find('was not kept', 1, true) ~= nil,
    'a plan in use that cannot be written as text is said in the server log (P7): ' .. tostring(printed[1]))

-- the store cannot be read at the log in: the last session's plan is not written over, it is asked for again
A.plan(player).roles.healers = { 'mira' }
A.touch(player)
wait(plans.KEEP_AFTER)
check(named(4, 'general').plan.roles.healers[1] == 'mira', '(the last session\'s plan in use is in the store)')
restart()
local failRead = true
T.fs.read = function(path)
    if failRead and path == plans.PATH then
        return nil, 'the file is in use'
    end

    return read(path)
end

printed = {}
print = function(text)
    printed[#printed + 1] = text
end

login(player)
run(player, '')
print = realPrint
check(A.record(player) == nil and table.concat(printed, ' | '):find('from the last session could not be read', 1, true) ~= nil,
    'a store that cannot be read at the log in: nothing comes back, no General is made over it, and it is said in the server log (P8)')
failRead = false
login(player, true)
check(A.plan(player).name == 'general' and A.plan(player).roles.healers[1] == 'mira', 'read at the next area: the last session\'s plan comes back')
T.fs.read = read

-- (2026-12-16, review) the log in runs each step on its own: the plan comes back and positions end (A.endPlaces); a step that
-- throws is written to the server log with where it was (a traceback), counted (plans.errors, which T.done fails on), and the
-- steps after it still run
restart()
A.ended = {}
login(player)
check(A.plan(player).name == 'general' and #A.ended == 1 and plans.errors == 0, 'a log in: the plan in use is back and positions ended, no step failed')
restart()
A.ended = {}
local realRestore = plans.restore
plans.restore = function()
    local broken = nil
    return broken.plan
end

printed = {}
print = function(text)
    printed[#printed + 1] = text
end

login(player)
print = realPrint
plans.restore = realRestore
local said = table.concat(printed, ' | ')
check(plans.errors == 1 and said:find('the plan in use at the log in failed: ', 1, true) ~= nil and said:find('stack traceback', 1, true) ~= nil and
    #A.ended == 1, 'a restore that throws: said with its traceback, counted, and the next step (positions) still runs: ' .. said:sub(1, 120))
plans.errors = 0

T.done()
