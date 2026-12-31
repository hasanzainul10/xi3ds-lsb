-- XITrove "chan" (2026-12-16, XITrove 0.5.9): the trove command says whether the addon may send its requests as the
-- add-on channel packet (0x1F0, src/map/packets/c2s/0x1f0_addon_channel.h). chan|1 only when the engine set
-- xi.addonChannel version 1, chan|0 otherwise; nothing else of the command changes. No server, no database.
--   luajit test_core_xitrove_channel.lua <server>/modules/custom/lua      (tools/core_files/run_checks.py runs it too)
local LUA = arg and arg[1]
assert(LUA, 'usage: test_core_xitrove_channel.lua <server>/modules/custom/lua')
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

local registered = {}
xi = { module = { registerCommand = function(name, cmd) registered[name] = cmd end }, settings = { main = {} } }
local X = dofile(FILE)
local player = { getID = function() return 1 end, getName = function() return 'Tester' end }

local function ask(line)
    local out = {}
    X.handle(player, line, function(l) out[#out + 1] = l end)
    return table.concat(out, '\n')
end

section('the command is registered as before')
check(registered.trove ~= nil and registered.trove.cmdprops.permission == 0, 'trove, permission 0')

section('a build with the packet: chan|1')
xi.addonChannel = { packet = 0x1F0, version = 1 }
check(ask('2 abcd1 chan') == 'XT1|abcd1|1|chan|1\nXT1|abcd1|end|1', 'chan|1: ' .. ask('2 abcd1 chan'))

section('another version of the packet: chan|0 (the addon knows version 1 only)')
xi.addonChannel = { packet = 0x1F0, version = 2 }
check(ask('2 abcd1 chan') == 'XT1|abcd1|1|chan|0\nXT1|abcd1|end|1', 'version 2: ' .. ask('2 abcd1 chan'))
xi.addonChannel = 'yes'
check(ask('2 abcd1 chan') == 'XT1|abcd1|1|chan|0\nXT1|abcd1|end|1', 'not a table: chan|0')

section('a build without the packet: chan|0')
xi.addonChannel = nil
check(ask('2 abcd1 chan') == 'XT1|abcd1|1|chan|0\nXT1|abcd1|end|1', 'no xi.addonChannel: ' .. ask('2 abcd1 chan'))

section('malformed requests are refused as before')
xi.addonChannel = { packet = 0x1F0, version = 1 }
check(ask('2 abcd1 chan 1') == 'XT1|abcd1|1|err|badreq|-\nXT1|abcd1|end|1', 'a word too many: ' .. ask('2 abcd1 chan 1'))
check(ask('1 abcd1 chan') == 'XT1|abcd1|1|err|version|2\nXT1|abcd1|end|1', 'protocol 1: ' .. ask('1 abcd1 chan'))
check(ask('2 abcd1 nosuch') == 'XT1|abcd1|1|err|badreq|-\nXT1|abcd1|end|1', 'an unknown request still badreq')
check(string.find(ask('chan'), 'use the Trove addon', 1, true) ~= nil, 'typed by hand: the plain line')

io.write(string.format('\ncore_xitrove_channel: %d passed, %d failed\n', passed, failed))
if rawget(_G, 'CORE_TEST_HARNESS') then return failed end
os.exit(failed == 0 and 0 or 1)
