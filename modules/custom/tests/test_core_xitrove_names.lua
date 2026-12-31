-- XITrove "names" (2026-12-21, Jaymz on Discord: "Trove - blank custom items"): the trove command names items the
-- addon's game files do not name (XI: Forever Offline's own items): nm|itemId|category|name, from the item
-- templates (GetItemByID). No server, no database: the templates are stand-ins with the methods the engine gives Lua.
--   luajit test_core_xitrove_names.lua <server>/modules/custom/lua      (tools/core_files/run_checks.py runs it too)
local LUA = arg and arg[1]
assert(LUA, 'usage: test_core_xitrove_names.lua <server>/modules/custom/lua')
local FILE = LUA .. '/xitrove.lua'

local passed, failed = 0, 0
local function check(c, label)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function section(n)
    io.write('\n== ', n, '\n')
end

-- item templates as the engine hands them to Lua: isType(bits), getFlag(), getName()
local function template(name, types, flags, level)
    return {
        isType    = function(_, kind) return math.floor(types / kind) % 2 == 1 end,
        getFlag   = function() return flags end,
        getName   = function() return name end,
    }
end

local USABLE, ARMOR, WEAPON, FURNISHING, FLOWERPOT, GENERAL = 0x02, 0x08, 0x10, 0x40, 0x100, 0x01
local items = {
    [23031] = template('carbuncles_crescent', WEAPON + ARMOR, 30784, 1),  -- (weapons are equipment too)
    [23032] = template('ferrywake', WEAPON + ARMOR, 30784, 1),
    [23875] = template('forever_whistle', USABLE + ARMOR, 64576, 1),     -- usable armor: armor, as the game files say
    [4096]  = template('fire_crystal', GENERAL, 0, 0),
    [4238]  = template('inferno_crystal', GENERAL, 0, 0),
    [4151]  = template('echo_drops', USABLE, 0, 0),
    [4609]  = template('scroll_of_cure', USABLE, 0x80, 0),
    [510]   = template('goblin_armor', GENERAL, 4100, 0),
    [1]     = template('chocobo_bedding', FURNISHING, 0, 0),
    [216]   = template('brass_flowerpot', FLOWERPOT, 0, 0),
    [600]   = template('a|b\ncd', GENERAL, 0, 0),
    [601]   = template(string.rep('x', 80), GENERAL, 0, 0),
    [602]   = template('broken', GENERAL, nil, 0),
}
items[602].getFlag = function() error('no flag') end
GetItemByID = function(id) return items[id] end

local registered = {}
xi = { module = { registerCommand = function(name, cmd) registered[name] = cmd end }, settings = { main = {} } }
local X = dofile(FILE)
local player = { getID = function() return 1 end, getName = function() return 'Tester' end }

local function ask(line)
    local out = {}
    X.handle(player, line, function(l) out[#out + 1] = l end)
    return table.concat(out, '\n')
end

section('XI: Forever Offline\'s own items: names and categories')
check(ask('2 abcd1 names 23032') == 'XT1|abcd1|1|nm|23032|weapon|Ferrywake\nXT1|abcd1|end|1', 'Ferrywake: ' .. ask('2 abcd1 names 23032'))
check(ask('2 abcd1 names 23031 23875') == 'XT1|abcd1|1|nm|23031|weapon|Carbuncles Crescent\nXT1|abcd1|2|nm|23875|armor|Forever Whistle\nXT1|abcd1|end|2',
    'two at once, in the order asked: ' .. ask('2 abcd1 names 23031 23875'))

section('every category the addon filters by')
local function categoryOf(id)
    return string.match(ask('2 abcd1 names ' .. id), '|nm|%d+|([a-z]+)|')
end
check(categoryOf(4096) == 'crystal', 'a crystal')
check(categoryOf(4238) == 'crystal', 'an HQ crystal')
check(categoryOf(4151) == 'usable', 'a medicine')
check(categoryOf(4609) == 'scroll', 'a scroll')
check(categoryOf(510) == 'material', 'Goblin Armor (a general item)')
check(categoryOf(1) == 'furnishing', 'a furnishing')
check(categoryOf(216) == 'furnishing', 'a flowerpot')
check(string.find(ask('2 abcd1 names 4151'), '|usable|Echo Drops', 1, true) ~= nil, 'a medicine is named')

section('what the server does not know, or cannot read')
check(ask('2 abcd1 names 999') == 'XT1|abcd1|1|nm|999|other|-\nXT1|abcd1|end|1', 'an unknown id: other, no name')
check(string.find(ask('2 abcd1 names 602'), '|nm|602|material|Broken', 1, true) ~= nil, 'a flag that cannot be read: still named')
check(string.find(ask('2 abcd1 names 600'), '|nm|600|material|A B Cd\n', 1, true) ~= nil, 'no | or control character in a name: ' .. ask('2 abcd1 names 600'))
local long = ask('2 abcd1 names 601')
check(string.find(long, '|' .. 'X' .. string.rep('x', X.NAME_MAX - 1) .. '\n', 1, true) ~= nil, 'a long name is cut to NAME_MAX')
local saved = GetItemByID
GetItemByID = nil
check(ask('2 abcd1 names 23032') == 'XT1|abcd1|1|nm|23032|other|-\nXT1|abcd1|end|1', 'no GetItemByID at all: other, no name')
GetItemByID = function() error('broken') end
check(ask('2 abcd1 names 23032') == 'XT1|abcd1|1|nm|23032|other|-\nXT1|abcd1|end|1', 'GetItemByID fails: other, no name')
GetItemByID = saved

section('malformed requests are refused')
local bad = 'XT1|abcd1|1|err|badreq|-\nXT1|abcd1|end|1'
check(ask('2 abcd1 names') == bad, 'no id')
check(ask('2 abcd1 names 0') == bad, 'id 0')
check(ask('2 abcd1 names 65535') == bad, 'id 65535')
check(ask('2 abcd1 names 12a') == bad, 'not a number')
check(ask('2 abcd1 names 23032 -1') == bad, 'one bad id spoils the request')
local ids = {}
for i = 1, X.MAX_NAMES do ids[i] = tostring(10000 + i) end
check(string.find(ask('2 abcd1 names ' .. table.concat(ids, ' ')), 'end|' .. X.MAX_NAMES, 1, true) ~= nil, 'MAX_NAMES ids: answered')
check(#('2 abcd1234 names ' .. string.rep('65534 ', X.MAX_NAMES)) <= X.MAX_LINE, 'MAX_NAMES five-digit ids fit in one request line')
ids[#ids + 1] = '20000'
check(ask('2 abcd1 names ' .. table.concat(ids, ' ')) == bad, 'one id too many')
check(ask('1 abcd1 names 23032') == 'XT1|abcd1|1|err|version|2\nXT1|abcd1|end|1', 'protocol 1')

section('nothing else changed')
check(registered.trove ~= nil and registered.trove.cmdprops.permission == 0, 'trove, permission 0')
check(ask('2 abcd1 chan') == 'XT1|abcd1|1|chan|0\nXT1|abcd1|end|1', 'chan answers as before')

io.write(string.format('\ncore_xitrove_names: %d passed, %d failed\n', passed, failed))
if rawget(_G, 'CORE_TEST_HARNESS') then return failed end
os.exit(failed == 0 and 0 or 1)
