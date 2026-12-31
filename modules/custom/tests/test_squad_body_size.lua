-- (2026-12-24, Discord Shadow73: "Squads body size always at small. ... When I changed the body size of my other male Hume
-- squad members in the in game squad menu to large or medium, they stay smaller than me.") The size picked in the squad
-- menu (!squad size: SQUAD_SIZE_<mate id> on its player, 1-3) was only ever given to a Classic mate (a Trust). A New
-- squadmate is a character, drawn at the size of its own look (char_look.size 0-2), and every bot character is made small.
-- squad_recruits.lua R.bodySize puts the picked size on the character (bots.cpp BotSetSize) just before it logs in.
-- Run on the real code: R.bodySize is cut out of squad_recruits.lua; the call before the log in and BotSetSize are read as text.
--   luajit test_squad_body_size.lua <server root>
local root = assert(arg[1], 'usage: test_squad_body_size.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from, 1, true), name .. ': start not found')
    local b = assert(text:find(to, a + 1, true), name .. ': end not found')
    return text:sub(a, b - 1)
end

local src = readAll(root .. '/modules/custom/lua/squad_recruits.lua')
local cpp = readAll(root .. '/modules/custom/cpp/bots.cpp')

-- ---------------------------------------------------------------- 1. R.bodySize, on stand-ins
local body = cut(src, 'R.bodySize = function(id, e, owner)', '\nR.handOver = function(', 'R.bodySize')
local R = {}
local printed = {}
local env = setmetatable({ R = R, print = function(line) printed[#printed + 1] = tostring(line) end }, { __index = _G })
local chunk = assert((loadstring or load)(body, '=R.bodySize'))
setfenv(chunk, env)
chunk()

local calls = {}
local function owner(vars)
    return { getCharVar = function(_, name) return vars[name] or 0 end }
end

local function withSetter(fn)
    env.BotSetSize = fn
end

withSetter(function(id, size)
    calls[#calls + 1] = { id, size }
    return true
end)

local e = { mate = 7, name = 'Aldo' }
check(R.bodySize(9001, e, owner({ SQUAD_SIZE_7 = 1 })) == true and #calls == 1 and calls[1][1] == 9001 and calls[1][2] == 0,
    'picked small (1): its character gets size 0')
check(R.bodySize(9001, e, owner({ SQUAD_SIZE_7 = 2 })) == true and calls[2][2] == 1, 'picked medium (2): size 1')
check(R.bodySize(9001, e, owner({ SQUAD_SIZE_7 = 3 })) == true and calls[3][2] == 2, 'picked large (3): size 2')

local before = #calls
check(R.bodySize(9001, e, owner({})) == false and #calls == before, 'not picked (0): nothing is written, it keeps the size it has')
check(R.bodySize(9001, e, owner({ SQUAD_SIZE_7 = 4 })) == false and #calls == before, 'a value outside 1-3 is not written')
check(R.bodySize(9001, e, owner({ SQUAD_SIZE_8 = 3 })) == false and #calls == before, "another mate's size is not this one's")
check(R.bodySize(9001, { mate = 0, name = 'Bot' }, owner({ SQUAD_SIZE_0 = 3 })) == false and #calls == before,
    'a character with no squad card (mate 0) is left alone')
check(R.bodySize(9001, e, nil) == false and #calls == before, 'no owner in the game: nothing happens')
check(R.bodySize(9001, nil, owner({ SQUAD_SIZE_7 = 3 })) == false and #calls == before, 'no entry: nothing happens')

withSetter(function()
    return false
end)
check(R.bodySize(9001, e, owner({ SQUAD_SIZE_7 = 3 })) == false, 'the map server refused (not a bot character, a failed write): false')

withSetter(function()
    error('boom')
end)
local okCall, result = pcall(R.bodySize, 9001, e, owner({ SQUAD_SIZE_7 = 3 }))
check(okCall and result == false and #printed == 1 and printed[1]:find('Aldo', 1, true) ~= nil and printed[1]:find('boom', 1, true) ~= nil,
    'an error in the map server call is caught and written to the log with the name')

env.BotSetSize = nil
check(R.bodySize(9001, e, owner({ SQUAD_SIZE_7 = 3 })) == false, 'an older map server (no BotSetSize): nothing happens, no error')

-- ---------------------------------------------------------------- 2. it is asked for before the log in of a called mate
local login = cut(src, 'pcall(R.followRename, id, e, list)', 'if r.calledAt then', 'the log in of a called mate')
local at = login:find('pcall(R.bodySize, id, e, owner)', 1, true)
local logs = login:find('BotLogin(id)', 1, true)
check(at ~= nil and logs ~= nil and at < logs, 'the size is put on the character before BotLogin')

-- ---------------------------------------------------------------- 3. bots.cpp: BotSetSize
local setter = cut(cpp, '::lua.set_function("BotSetSize"', '::lua.set_function("BotIsBot"', 'BotSetSize')
check(setter:find('botOf(charId)', 1, true) ~= nil and setter:find('size > 2', 1, true) ~= nil,
    'BotSetSize: only a bot character, only size 0-2')
check(setter:find('"UPDATE char_look SET size = ? WHERE charid = ?", size, charId', 1, true) ~= nil,
    'BotSetSize: written to char_look, which a log in reads')
check(setter:find('PChar->look.size = size', 1, true) ~= nil, 'BotSetSize: and to the character when it is in the game')

io.write(string.format('test_squad_body_size: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
