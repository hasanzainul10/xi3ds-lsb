-- Alliance plans, the saved plans (alliance_plans.lua): a value as text and back, a text that is never run, a plan made
-- safe, the data file's round trip, and a damaged data file that loses only the entries that cannot be read.
-- The real alliance_plans.lua with stand-ins (alliance_plans_prelude.lua); files are kept in memory.
--   luajit test_alliance_plans_store.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_store.lua <server root>')
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, check = T.plans, T.check

-- ================================================================ a value as text, and back
local value =
{
    name = 'tiamat', list = { 'a', 'b', 'c' }, ['2hr'] = { 'x' }, ['end'] = 1, [7] = { x = -12.5, y = 0, z = 300.129 },
    text = 'He said "no"\\ and\nleft\t.', flag = true, off = false, deep = { { { 1 } } },
}
local text = plans.text(value)
check(type(text) == 'string' and not text:find('\n'), 'a value is written on one line')
check(plans.text(value) == text, 'the same value gives the same text')
local back = plans.read(text)
check(type(back) == 'table' and back.name == 'tiamat' and back.list[3] == 'c' and back['2hr'][1] == 'x' and back['end'] == 1,
    'names, lists and keys that are Lua words come back')
check(back.text == value.text and back.flag == true and back.off == false and back.deep[1][1][1] == 1, 'texts with quotes and line ends, switches and nesting come back')
check(back[7].x == -12.5 and back[7].y == 0 and back[7].z == 300.13, 'numbers come back, with two decimals at most')
check(loadstring('return ' .. text)().text == value.text, 'the text is also valid Lua')
check(plans.read(plans.text(value, true)).list[2] == 'b', 'the form with a field on each line reads back too')
check(plans.read('-- a comment\nreturn { 1, 2, -- two\n 3 }')[3] == 3, 'comments and a leading return are allowed')
check(plans.text({ f = print }) == nil and plans.text({ [{}] = 1 }) == nil, 'a function or a table key cannot be written')
local loop = {}
loop.loop = loop
check(plans.text(loop) == nil, 'a table that holds itself cannot be written')

-- ================================================================ a text is data: nothing in it runs
RAN = nil
for label, hostile in pairs({
    ['a call'] = '{ os.exit(1) }',
    ['a call as a value'] = '{ a = rawset(_G, "RAN", true) }',
    ['a function'] = '{ f = function() RAN = true end }',
    ['a function that is called'] = '(function() RAN = true end)()',
    ['a statement'] = 'RAN = true',
    ['a loop'] = 'while true do end',
    ['a return with a call'] = 'return setmetatable({}, { __index = function() RAN = true end })',
    ['joining texts'] = '{ "a" .. "b" }',
    ['a long text in brackets'] = '{ [[text]] }',
    ['a name as a value'] = '{ a = RAN }',
    ['a text with no end'] = '{ "abc }',
    ['a table with no end'] = '{ 1, 2',
    ['text after the value'] = '{ 1 } { 2 }',
    ['an unknown escape'] = '{ "\\x41" }',
    ['a number that is not one'] = '{ 1e999x }',
    ['nil'] = '{ nil }',
}) do
    local v, why = plans.read(hostile)
    check(v == nil and type(why) == 'string', 'refused: ' .. label)
end

check(RAN == nil, 'nothing of a hostile text ran')
check(plans.read(string.rep('{', 40) .. string.rep('}', 40)) == nil, 'refused: nesting deeper than a plan has')
check(plans.read('{' .. string.rep('1,', 7000) .. '}') == nil, 'refused: more values than a plan has')
check(plans.read('{ "' .. string.rep('a', 500) .. '" }') == nil, 'refused: a text longer than any a plan has')
check(plans.read(string.rep(' ', plans.MAX_TEXT + 1)) == nil, 'refused: a text that is too long to look at')
check(plans.read(nil) == nil and plans.read(12) == nil, 'refused: no text at all')

-- ================================================================ a plan made safe
local raw =
{
    name = 'Tiamat', lineup = { { 'Oriel', 'koten', 'Koten', 'bad name', 7 }, { 'Mira' }, { 'x1' } },
    partyNames = { [2] = 'North', [3] = 'two words' },
    roles = { tanks = { 'Oriel', 'KOTEN', '#2.1', '#9.9', 'oriel' }, cooks = { 'oriel' }, stunners = 'mira' },
    zones =
    {
        [7] = { marks = { wall = { x = 1, y = 2, z = 3 }, ['bad mark'] = { x = 1, y = 2, z = 3 }, nox = { y = 1, z = 1 }, far = { x = 1e9, y = 0, z = 0 } },
                routes = { loop = { 'wall', 'ledge' }, empty = {} }, layouts = { air = { [1] = 'wall', [3] = 'ledge' }, none = {} } },
        zone = { marks = { a = { x = 1, y = 1, z = 1 } } },
        [8] = { marks = {} },
    },
    watchlists = { stun = { 'Absolute Terror', 'absolute terror', string.rep('x', 90) }, ['no good'] = { 'a' } },
    tactics = { air = 'Tiamat flies:\nranged and magic only', Ground = true },
    careful = { Wabubabu = 80, oriel = 0, ['#2.1'] = 70, mira = 'much' },
    defaults = { [1] = { follow = 3, engage = 'first', defend = true, other = 1 }, [9] = { follow = 1 } },
    macros = { '/p tank swap', 17, string.rep('m', 300) }, cautions = { 'Wyrm' },
    code = function() end, extra = { kept = 1 },
}
local plan, left = plans.clean(raw, true)
check(plan.name == 'tiamat' and plan.partyNames[2] == 'north' and plan.partyNames[3] == nil, 'names are one lower-case word')
check(#plan.lineup[1] == 2 and plan.lineup[1][2] == 'koten' and plan.lineup[2][1] == 'mira' and #plan.lineup[3] == 0,
    'the line-up holds member names once each')
check(#plan.roles.tanks == 3 and plan.roles.tanks[3] == '#2.1' and plan.roles.cooks == nil and plan.roles.stunners == nil,
    'roles: known roles, names or slots, each once, in their order')
check(plan.zones[7].marks.wall.z == 3 and plan.zones[7].marks.nox == nil and plan.zones[7].marks.far == nil and plan.zones.zone == nil and plan.zones[8] == nil,
    'marks need a name, three coordinates in range and a zone number')
check(#plan.zones[7].routes.loop == 2 and plan.zones[7].routes.empty == nil and plan.zones[7].layouts.air[3] == 'ledge' and plan.zones[7].layouts.none == nil,
    'routes and layouts are kept when they hold something')
check(#plan.watchlists.stun == 2 and plan.watchlists.stun[1] == 'absolute terror' and #plan.watchlists.stun[2] == 40, 'watchlist entries: lower case, once, cut to size')
check(plan.tactics.air.about == 'Tiamat flies: ranged and magic only' and plan.tactics.ground.about == '' and #plan.tactics.air.on == 0 and plan.tactics.air.off == nil, 'a tactic has a name and one line about it')
check(plan.careful == nil, '(2026-12-14) an old careful field is read without error and dropped')
for _, line in ipairs(left) do
    check(not string.find(line, 'careful', 1, true), 'and it is not reported as left out: ' .. line)
end

check(next(plan.defaults) == nil and table.concat(plan.defaultCalls, ';', #plans.BASE + 1) == 'pt1 join defend',
    '(2026-12-16) party defaults of plan format 1: rows of the Defaults for that party (follow 3 is no value): ' .. table.concat(plan.defaultCalls, ';'))
check(#plan.macros == 2 and #plan.macros[2] == 120 and plan.cautions[1] == 'wyrm', 'macro lines and cautions are lines of text, cut to size')
check(plan.code == nil and plan.extra.kept == 1, 'your own saved plan keeps plain fields a newer version added, never a function')
check(plans.clean(raw, false).extra == nil, 'an import keeps only what a plan holds')
check(#left >= 4, 'what was left out is listed')
check(next(plans.clean('nonsense').roles) == nil and next(plans.clean(nil).zones) == nil, 'anything that is not a table gives an empty plan')

-- ================================================================ the data file: round trip
local path = 'data.lua'
check(#plans.readStore(path, T.fs).entries == 0, 'no file: no saved plans')
check(plans.keep(4, 'tiamat', plan, false, path, T.fs) == true, 'a plan is saved')
local second = plans.clean({ name = 'kirin', roles = { stunners = { 'mira' } }, macros = { '/p say "hi" \\ {' } })
check(plans.keep(4, 'kirin', second, false, path, T.fs) == true, 'a second plan is saved')
check(plans.keep(9, 'tiamat', plans.empty(), true, path, T.fs) == true, 'another character saves a plan of the same name')
local store = plans.readStore(path, T.fs)
check(#store.entries == 3 and #store.bad == 0, 'three plans are in the file')
local mine = plans.saved(store, 4)
check(#mine == 2 and mine[1].name == 'kirin' and mine[2].name == 'tiamat', 'a character sees its own plans, by name')
local again = plans.saved(store, 4, 'tiamat')
check(again.saved == T.now and again.shared == nil and plans.saved(store, 9, 'tiamat').shared == true, 'the time it was saved and whether it is a shared plan are kept')
check(plans.text(again.plan) == plans.text(plan), 'the plan that comes back is the plan that was saved')
check(plans.saved(store, 4, 'kirin').plan.macros[1] == '/p say "hi" \\ {', 'a line with quotes, a backslash and a brace comes back')
check(T.disk[path .. '.bak'] ~= nil and T.disk[path .. '.tmp'] == nil, 'the previous file is kept as .bak and no .tmp is left')
local asLua = loadstring(T.disk[path])()
check(type(asLua) == 'table' and #asLua == 3 and asLua[1].name == 'tiamat', 'the data file is valid Lua with one plan on each line')
check(select(2, T.disk[path]:gsub('\n{', '')) == 3, 'each plan has a line of its own')

plan.roles.tanks = { 'koten' }
check(plans.keep(4, 'tiamat', plan, false, path, T.fs) == true, 'saving under the same name')
store = plans.readStore(path, T.fs)
check(#store.entries == 3 and plans.saved(store, 4, 'tiamat').plan.roles.tanks[1] == 'koten', 'replaces that plan and no other')
check(plans.keep(4, 'kirin', nil, false, path, T.fs) == true and #plans.readStore(path, T.fs).entries == 2, 'a plan is deleted')
local ok, why = plans.keep(4, 'kirin', nil, false, path, T.fs)
check(ok == false and why:find('no plan called kirin'), 'deleting a plan that is not there says so')

for i = 1, plans.MAX_PLANS do
    plans.keep(5, 'plan' .. i, plans.empty(), false, path, T.fs)
end

ok, why = plans.keep(5, 'onemore', plans.empty(), false, path, T.fs)
check(ok == false and why:find('the most there can be'), 'a character has a limit of saved plans')
check(plans.keep(5, 'plan3', plans.empty(), false, path, T.fs) == true, 'at the limit an existing plan can still be saved over')

-- a write that fails changes nothing
local before = T.disk[path]
T.failWrite = '.tmp'
ok, why = plans.keep(4, 'new', plans.empty(), false, path, T.fs)
T.failWrite = nil
check(ok == false and T.disk[path] == before, 'a write that fails leaves the file as it was')

-- ================================================================ a damaged file loses entries only
T.disk = {}
plans.keep(4, 'alpha', plans.clean({ roles = { tanks = { 'oriel' } } }), false, path, T.fs)
plans.keep(4, 'beta', plans.clean({ roles = { tanks = { 'koten' } } }), false, path, T.fs)
plans.keep(4, 'gamma', plans.clean({ roles = { tanks = { 'mira' } } }), false, path, T.fs)
local lines = {}
for line in T.disk[path]:gmatch('[^\n]+') do
    lines[#lines + 1] = line
end

local betaAt = nil
for i, line in ipairs(lines) do
    betaAt = line:find('name="beta"', 1, true) and i or betaAt
end

lines[betaAt] = lines[betaAt]:sub(1, 40)   -- cut in the middle, as a crash or a bad edit leaves it
T.disk[path] = table.concat(lines, '\n') .. '\n'
store = plans.readStore(path, T.fs)
check(#store.entries == 2 and #store.bad == 1, 'a cut line: that plan is gone, the two others are read')
check(plans.saved(store, 4, 'alpha').plan.roles.tanks[1] == 'oriel' and plans.saved(store, 4, 'gamma').plan.roles.tanks[1] == 'mira', 'the others are whole')
check(plans.keep(4, 'delta', plans.empty(), false, path, T.fs) == true, 'saving still works with a damaged line in the file')
check(T.disk[path]:find('-- unreadable: ' .. lines[betaAt], 1, true) ~= nil, 'the line that could not be read is kept as a comment')
store = plans.readStore(path, T.fs)
check(#store.entries == 3 and #store.bad == 1, 'and it stays there, save after save')
check(type(loadstring(T.disk[path])()) == 'table', 'the file is still valid Lua')

T.disk[path] = 'return {\n{owner=4,name="ok",plan={}},\n{owner="x",name="noowner",plan={}},\n{owner=4,name="bad name",plan={}},\n'
    .. '{owner=4,name="noplan"},\n{os.exit(1)},\ngarbage here\n{owner=4,name="ok2",plan={roles={tanks={"a"}}}},\n}\n'
store = plans.readStore(path, T.fs)
check(#store.entries == 2 and store.entries[2].name == 'ok2' and #store.bad == 4, 'entries without an owner, a name or a plan, and code, are left out; the rest is read')
-- ================================================================ the map server runs the data file when it changes
-- (it is a .lua file under modules/): whatever a plan or a damaged line holds, running the file builds a table and
-- reaches for nothing
RAN = nil
local nasty = { '"]] os.exit(1) --[[', 'a\nb\rc', '\\"\\', ']==] RAN = true --', string.char(0, 13, 10, 200, 255), '--[==[', '\' .. os.exit(1) .. \'' }
local entry = { owner = 4, name = 'nasty', saved = 1, plan = { macros = nasty, ['"] = RAN'] = nasty[1], ['end'] = 1, ['a\nb'] = { [nasty[4]] = true } } }
local fileText = plans.storeText({ entries = { entry }, bad = { '{ os.exit(1) }', '{ --[[', '{ ]] RAN = true --[==[' } })
local strict = setmetatable({}, {
    __index = function(_, key) error(string.format('the data file reached for %s', tostring(key))) end,
    __newindex = function(_, key) error(string.format('the data file set %s', tostring(key))) end,
})
local chunk = assert(loadstring(fileText))
setfenv(chunk, strict)
local okRun, data = pcall(chunk)
check(okRun and type(data) == 'table' and #data == 1 and RAN == nil, string.format('run as the map server runs it, the data file only builds its table (%s)', tostring(data)))
check(okRun and data[1].plan.macros[1] == nasty[1] and data[1].plan.macros[5] == nasty[5] and data[1].plan.macros[7] == nasty[7] and
    data[1].plan['"] = RAN'] == nasty[1] and data[1].plan['a\nb'][nasty[4]] == true, 'and every text is in it unchanged, as a text')
local fileLines = select(2, fileText:gsub('\n', '\n'))
check(fileLines == select(2, plans.HEADER:gsub('\n', '\n')) + 6 and not fileText:find('[%z\128-\255]'),
    'a text never adds a line to the file, and the file is plain ASCII')
check(plans.text({ n = 0 / 0 }) == nil and plans.text({ n = math.huge }) == nil and plans.text({ [math.huge] = 1 }) == nil, 'a number that is not finite is never written')

T.disk[path] = string.rep('\0\255', 500)
store = plans.readStore(path, T.fs)
check(store ~= nil and #store.entries == 0, 'a file of noise reads as no plans')
T.disk[path] = nil
T.fs.read = function() return nil, 'access denied' end
check(plans.readStore(path, { exists = function() return true end, read = T.fs.read }) == nil, 'a file that cannot be opened is an error, not an empty store')

T.done()
