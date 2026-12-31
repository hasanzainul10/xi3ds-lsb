-- Alliance plans, sharing (alliance_plans.lua): a plan describes slots, not people. The shared form leaves the line-up
-- out and names roles by slot; a share code and a share file come back as the same plan; loading fills the slots with
-- members whose job fits and the role lists name members again, in their order; hostile text is refused or made safe.
-- The real alliance_plans.lua with stand-ins (alliance_plans_prelude.lua).
--   luajit test_alliance_plans_share.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_share.lua <server root>')
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, check = T.plans, T.check

local jobsOf =
{
    oriel = { job = 'PLD', sub = 'WAR', party = 1 }, koten = { job = 'NIN', sub = 'WAR', party = 2 },
    mira = { job = 'WHM', sub = 'BLM', party = 2 }, paku = { job = 'BLM', sub = 'WHM', party = 3 },
    wabu = { job = 'BLM', sub = 'RDM', party = 3 }, zed = { job = 'DRK', sub = 'SAM', party = 1 },
}
local function infoOf(name)
    return jobsOf[name]
end

local function livePlan()
    return plans.clean({
        name = 'tiamat',
        lineup = { { 'oriel' }, { 'koten', 'mira' }, { 'paku', 'wabu' } },
        partyNames = { [2] = 'north' },
        roles = { tanks = { 'koten', 'oriel' }, healers = { 'mira' }, stunners = { 'wabu', 'paku', 'zed' } },
        zones = { [7] = { marks = { wall = { x = 10.25, y = -3, z = 200.5 }, ledge = { x = -40, y = 12.5, z = 180 } },
                          routes = { loop = { 'ledge', 'wall' } }, layouts = { air = { [1] = 'wall', [2] = 'ledge', [3] = 'ledge' } } } },
        watchlists = { stun = { 'absolute terror', 'horrid roar' } },
        tactics = { air = 'Tiamat flies: ranged and magic only' },
        careful = { wabu = 80 },
        defaults = { [2] = { engage = 'first' } },
        macros = { '/p tank swap', '/p tactic air' },
    })
end

-- ================================================================ slots follow the line-up
local plan = livePlan()
plans.syncSlots(plan, infoOf)
check(plan.slots[1][1].name == 'oriel' and plan.slots[2][1].name == 'koten' and plan.slots[2][2].name == 'mira' and plan.slots[3][2].name == 'wabu',
    'every lined-up member has a slot in its party, in line-up order')
check(plan.slots[2][2].auto == true and plan.slots[2][2].job == 'WHM' and plan.slots[2][2].sub == 'BLM', 'a slot made for a member describes its jobs')
local p, i = plans.slotOf(plan, 'paku')
check(p == 3 and i == 1 and plans.slotOf(plan, 'nobody') == nil, 'slotOf finds a member')
table.remove(plan.lineup[2], 1)   -- koten leaves the line-up
plans.syncSlots(plan, infoOf)
check(plan.slots[2][1] == nil and plan.slots[2][2].name == 'mira', 'a member that leaves the line-up frees its slot; the others keep theirs')
plan.slots[2][1] = { need = 'tank' }
plan.slots[2][3] = { job = 'WHM' }
plan.lineup[2][#plan.lineup[2] + 1] = 'koten'
plans.syncSlots(plan, infoOf)
check(plan.slots[2][1].name == 'koten' and plan.slots[2][3].name == nil, 'a member takes the open slot that fits its job (any tank), not the one for another job')
plan.lineup[2][#plan.lineup[2] + 1] = 'zed'
plans.syncSlots(plan, infoOf)
check(plan.slots[2][4] ~= nil and plan.slots[2][4].name == 'zed' and plan.slots[2][3].name == nil, 'a member no open slot fits gets a new slot while the party has room')
check(plans.fit({ job = 'WHM', sub = 'BLM' }, jobsOf.mira) == 4 and plans.fit({ job = 'WHM' }, jobsOf.mira) == 3
    and plans.fit({ need = 'healer' }, jobsOf.mira) == 2 and plans.fit({ need = 'any' }, jobsOf.mira) == 1
    and plans.fit({ need = 'tank' }, jobsOf.mira) == 0 and plans.fit({ job = 'BLM' }, nil) == 0, 'fit: job and support job, job, kind, anyone, not at all')
check(plans.needText({ job = 'WHM', sub = 'BLM' }) == 'WHM/BLM' and plans.needText({ need = 'healer' }) == 'any healer' and plans.needText({}) == 'anyone',
    'a slot says what it needs in words')

-- ================================================================ the shared form
plan = livePlan()
plan.slots[3][3] = { need = 'healer' }   -- an open slot the player asked for
local share = plans.toShare(plan, infoOf)
check(share.lineup == nil, 'the shared plan has no line-up')
local names = plans.text(share)
for name in pairs(jobsOf) do
    check(not names:find(name, 1, true), 'the shared plan does not name ' .. name)
end

check(share.roles.tanks[1] == '#2.1' and share.roles.tanks[2] == '#1.1', 'roles are lists of slots, in the turn order')
check(share.roles.stunners[1] == '#3.2' and share.roles.stunners[2] == '#3.1' and share.roles.stunners[3] == '#1.2',
    'a member named in a role but not lined up gets a slot of its own, in its party')
check(share.slots[1][2].job == 'DRK' and share.slots[1][2].sub == 'SAM', 'and that slot asks for its jobs')
check(share.slots[2][1].job == 'NIN' and share.slots[2][1].sub == 'WAR' and share.slots[2][1].name == nil and share.slots[2][1].auto == nil,
    'every slot says the job and support job it needs, and nothing else')
check(share.slots[3][3].need == 'healer' and share.slots[3][3].job == nil, 'an open slot keeps what it asks for')
check(share.careful == nil, '(2026-12-14) an old careful field is not shared')
check(share.zones[7].marks.wall.x == 10.25 and share.zones[7].routes.loop[1] == 'ledge' and share.zones[7].layouts.air[3] == 'ledge'
    and share.watchlists.stun[2] == 'horrid roar' and share.tactics.air ~= nil and share.partyNames[2] == 'north'
    and table.concat(share.defaultCalls, ';'):find('pt2 join defend', 1, true) ~= nil and share.macros[2] == '/p tactic air',
    'marks, routes, layouts, watchlists, tactics, party values (2026-12-16: a Defaults row) and macros travel')
check(plan.lineup[2][1] == 'koten' and plan.roles.tanks[1] == 'koten', 'sharing does not change the plan itself')

-- ================================================================ the share code, and the share file
local code = assert(plans.encode(share))
check(code:sub(1, 3) == 'AP1' and code:match('^[1-9A-HJ-NP-Za-km-z]+$') ~= nil, 'a share code is AP1 and letters and digits without 0, O, I and l')
check(plans.encode(share) == code, 'the same plan gives the same code')
local got, left, sharedAs = plans.parse(code)
check(got ~= nil and sharedAs == 'tiamat' and #left == 0, 'the code is read back')
got.name = share.name
local want = plans.clean(share, false)
want.lineup = { {}, {}, {} }
check(plans.text(got) == plans.text(want), 'and gives the plan that was shared: slots, role order, marks and all')
check(plans.parse('  ' .. code:sub(1, 60) .. '\n' .. code:sub(61) .. '  ') ~= nil, 'spaces and line breaks in a pasted code do not matter')
local file = assert(plans.fileText(share))
check(file:sub(1, 2) == '--' and file:find('\n    roles=', 1, true) ~= nil, 'a share file starts with a comment and has a field on each line')
local fromFile = plans.parse(file)
fromFile.name = share.name
check(plans.text(fromFile) == plans.text(want), 'the share file gives the same plan')

local function refused(text, label)
    local v, why = plans.parse(text)
    check(v == nil and type(why) == 'string' and why ~= '', 'refused: ' .. label)
end

refused(code:sub(1, #code - 9), 'a code that was cut')
refused(code:sub(1, 20) .. (code:sub(21, 21) == 'A' and 'B' or 'A') .. code:sub(22), 'a code with a changed character')
refused(code:sub(1, 30) .. '0' .. code:sub(32), 'a code with a character that is in no code')
refused('AP9' .. code:sub(4), 'a code of a newer version')
refused('GS1' .. code:sub(4), 'a Rule Set code')
refused('', 'nothing')
refused(string.rep('A', plans.MAX_CODE + 10), 'a code that is too long')
refused('{ format = "xifo-plan", version = 99, plan = {} }', 'a plan of a newer version')
refused('{ format = "something", version = 1, plan = {} }', 'a text that is not a plan')
refused('{ format = "xifo-plan", version = 1, plan = "x" }', 'a plan that is not a table')

-- ================================================================ hostile text is data
RAN = nil
refused('os.execute("del *")', 'code instead of a plan')
refused('{ format = "xifo-plan", version = 1, plan = { name = (function() RAN = true end)() } }', 'a function call inside a plan')
refused('{ format = "xifo-plan", version = 1, plan = setmetatable({}, {}) }', 'a call that makes the plan')
check(RAN == nil, 'nothing of it ran')
local big = {}
for n = 1, 200 do
    big[#big + 1] = string.format('m%d={x=%d,y=0,z=0}', n, n)
end

local hostile = string.format('{format="xifo-plan",version=1,plan={name="../../evil",lineup={{"admin"}},'
    .. 'roles={tanks={"oriel","#1.1","#3.6","#1.6","#4.1"},["__index"]={"#1.1"}},slots={{{job="WHM",name="oriel",auto=true},{job="XXX"}},{},{[6]={need="tank"},[7]={need="any"},[0]={need="any"}}},'
    .. 'zones={[7]={marks={%s,["rm -rf"]={x=1,y=1,z=1}},routes={r={"a","b"}}},[99999]={marks={a={x=1,y=1,z=1}}}},'
    .. 'tactics={["burn|x"]="t",ok="line one\\010line two|pipe"},careful={oriel=50,["#1.1"]=250,["#3.6"]=60},'
    .. 'macros={"/p ok","%s"},watchlists={stun={"a\\000b"}},defaults={[1]={follow={1,2}}}}}', table.concat(big, ','), string.rep('z', 399))
got, left = plans.parse(hostile)
check(got ~= nil, 'a plan with bad names and sizes is read, not refused')
check(got.name == nil, 'a name that is not one word is dropped')
check(#got.lineup[1] == 0, 'an import never brings a line-up')
check(got.slots[1][1].job == 'WHM' and got.slots[1][1].name == nil and got.slots[1][1].auto == nil, 'nor a name in a slot')
check(got.slots[1][2].job == nil and got.slots[1][2].need == 'any', 'a slot with a job that does not exist takes anyone')
check(got.slots[3][6].need == 'tank' and got.slots[3][7] == nil and got.slots[3][0] == nil, 'slots outside a party are dropped')
check(#got.roles.tanks == 2 and got.roles.tanks[1] == '#1.1' and got.roles.tanks[2] == '#3.6', 'roles keep slots that exist: no names, no slots that are not there')
check(rawget(got.roles, '__index') == nil, 'a role that is not one is dropped')
local count = 0
for name in pairs(got.zones[7].marks) do
    count = count + 1
    check(name:match('^[a-z0-9]+$') ~= nil, 'mark name ' .. name)
end

check(count == plans.MAX_MARKS and got.zones[99999] == nil, 'marks beyond the limit and zones that cannot be are dropped')
check(got.tactics['burn|x'] == nil and got.tactics.ok.about == 'line one line two|pipe', 'a tactic name is one word; its line is one line')
check(got.careful == nil, '(2026-12-14) the careful part of an old code is read and dropped')
check(#got.macros == 2 and #got.macros[2] == 120 and got.watchlists.stun[1] == 'a b', 'lines are cut to size and control characters go')
check(got.defaults[1] == nil and #got.defaultCalls == #plans.BASE, 'a party value that is a table is dropped')
check(#left > 0, 'and what was left out is listed')

-- ================================================================ loading: slots are filled, roles name members again
local fresh = plans.parse(code)
local candidates =
{
    { name = 'hana', job = 'WHM', sub = 'BLM', party = 1 },   -- fits pt2 place 2 exactly
    { name = 'riku', job = 'NIN', sub = 'DNC', party = 2 },   -- the Ninja slot, by job
    { name = 'tomo', job = 'PLD', sub = 'WAR', party = 1 },
    { name = 'saki', job = 'BLM', sub = 'RDM', party = 3 },   -- pt3 place 2 exactly
    { name = 'yuki', job = 'RDM', sub = 'BLM', party = 3 },   -- any healer
    { name = 'gen', job = 'BST', sub = 'WHM', party = 1 },    -- fits no slot
}
local filled, open = plans.fill(fresh, candidates)
check(fresh.slots[2][2].name == 'hana' and fresh.slots[2][1].name == 'riku' and fresh.slots[1][1].name == 'tomo' and fresh.slots[3][2].name == 'saki',
    'slots are filled with members whose job matches')
check(fresh.slots[3][3].name == 'yuki', 'an "any healer" slot takes a healer job')
check(fresh.slots[3][1].name == nil and fresh.slots[1][2].name == nil, 'a slot nobody fits stays open')
check(fresh.roles.tanks[1] == 'riku' and fresh.roles.tanks[2] == 'tomo', 'the tanks are members again, in the plan\'s turn order')
check(fresh.roles.stunners[1] == 'saki' and fresh.roles.stunners[2] == '#3.1' and fresh.roles.stunners[3] == '#1.2', 'an open slot keeps its place in the turn order')
check(fresh.roles.healers[1] == 'hana' and fresh.careful == nil, 'healers name members too (no careful)')
check(fresh.lineup[2][1] == 'riku' and fresh.lineup[2][2] == 'hana' and #fresh.lineup[3] == 2 and #fresh.lineup[1] == 1, 'the line-up holds who was put where')
check(#filled == 5 and #open == 2 and open[1]:find('pt1 place 2 %(DRK/SAM%)') ~= nil, 'what was filled and what is open is reported')
for _, list in pairs(fresh.lineup) do
    for _, name in ipairs(list) do
        check(name ~= 'gen', 'a member that fits no slot is not lined up')
    end
end

-- a member lined up later takes the open slot, and the role list gets its name in the same place
fresh.lineup[3][#fresh.lineup[3] + 1] = 'kuro'
plans.syncSlots(fresh, function(name)
    return name == 'kuro' and { job = 'BLM', sub = 'WHM' } or nil
end)
check(fresh.slots[3][1].name == 'kuro' and fresh.roles.stunners[2] == 'kuro', 'lining a member up fills the open slot and its place in the roles')

-- your own copy: saved with the line-up, shared without, loaded with the same people
T.disk = {}
plan = livePlan()
plans.syncSlots(plan, infoOf)
plans.keep(4, 'tiamat', plans.clean(plan, true), false, 'd.lua', T.fs)
local mine = plans.saved(plans.readStore('d.lua', T.fs), 4, 'tiamat').plan
check(mine.lineup[2][2] == 'mira' and mine.roles.tanks[1] == 'koten' and mine.slots[2][2].name == 'mira', 'your own saved plan keeps the line-up and the names')
filled, open = plans.fill(mine, candidates)
check(#filled == 0 and #open == 0 and mine.roles.tanks[1] == 'koten', 'loading it again changes nobody')

-- a plan that is too large for a code says so
local large = livePlan()
for zone = 1, 30 do
    large.zones[zone] = { marks = {}, routes = {}, layouts = {} }
    for n = 1, 40 do
        large.zones[zone].marks[string.format('mark%dx%d', zone, n)] = { x = 1234.56 + n, y = -99.25, z = 2345.67 }
    end
end

local none, why = plans.encode(plans.toShare(large, infoOf))
check(none == nil and why:find('share it as a file'), 'a plan too large for a share code says to share the file')

T.done()
