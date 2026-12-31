-- Stand-in test for modules/custom/lua/new_year.lua (phase 0: dates, switches, the year's animal, !newyear)
-- (run from a scratch copy of the server dir: luajit test_new_year.lua <server dir>)
local server = arg[1] or '.'
package.path = server .. '/?.lua;' .. package.path
local checks, failed = 0, 0
local function ok(cond, what)
    checks = checks + 1
    if not cond then
        failed = failed + 1
        print('FAIL: ' .. what)
    end
end

-- clock: local time, moved with setDay
local realDate, realTime = os.date, os.time
local now
local function setDay(year, month, day) now = realTime({ year = year, month = month, day = day, hour = 12 }) end
setDay(2027, 1, 5)
os.time = function(t) if t then return realTime(t) end return now end
os.date = function(f, t) return realDate(f, t or now) end

xi = {
    msg = { channel = { SYSTEM_3 = 29 } },
    module = {},
    server = { onServerStart = function() end, onJSTMidnight = function() end, onTimeServerTick = function() end },
    player = { onGameIn = function() end },
}

local eventsCfg = { mode = 'date' }
xi.eventsMode = {
    get = function() return eventsCfg.mode end,
    allowed = function(name) return eventsCfg[name] ~= false end,
}

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, target, fn) overrides[target] = fn end } end
    return true
end
local commands = {}
xi.module.registerCommand = function(name, t) commands[name] = t end
local function call(target, ...)
    local fn = overrides[target]
    local env = setmetatable({ super = function() end }, { __index = _G })
    setfenv(fn, env)
    return fn(...)
end

local printed = {}
local realPrint = print
print = function(s) table.insert(printed, tostring(s)) end

local function newPlayer(id)
    local p = { id = id, vars = {}, said = {} }
    function p:getID() return self.id end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:printToPlayer(text) table.insert(self.said, text) end
    return p
end

local function lastSaid(p) return p.said[#p.said] or '' end
local function saidAny(p, needle)
    for _, s in ipairs(p.said) do
        if string.find(s, needle, 1, true) then return true end
    end
    return false
end

local m = dofile(server .. '/modules/custom/lua/new_year.lua')
local N = xi.newYear
ok(m ~= nil and m.name == 'new_year', 'the module loads')
ok(commands.newyear ~= nil and commands.newyear.cmdprops.permission == 0, '!newyear is registered for your own character')
for _, t in ipairs({ 'xi.server.onServerStart', 'xi.server.onJSTMidnight', 'xi.server.onTimeServerTick', 'xi.player.onGameIn' }) do
    ok(type(overrides[t]) == 'function', 'hooks ' .. t)
end

-- dates: Dec 31 to Jan 16 over the turn of the year
local function at(y, mo, d) return realTime({ year = y, month = mo, day = d, hour = 12 }) end
ok(N.inDates(at(2026, 12, 31)), 'Dec 31 is in')
ok(N.inDates(at(2027, 1, 1)), 'Jan 1 is in')
ok(N.inDates(at(2027, 1, 15)), 'Jan 15 is in')
ok(N.inDates(at(2027, 1, 16)), 'Jan 16 is in')
ok(not N.inDates(at(2027, 1, 17)), 'Jan 17 is out')
ok(not N.inDates(at(2026, 12, 30)), 'Dec 30 is out')
ok(not N.inDates(at(2027, 6, 1)), 'June is out')
N.EXTRA = { { start = 20270601, finish = 20270602 } }
ok(N.inDates(at(2027, 6, 2)), 'an EXTRA day is in')
N.EXTRA = {}

-- the event's year and animal
ok(N.eventYear(at(2026, 12, 31)) == 2027, 'Dec 31, 2026 belongs to New Year 2027')
ok(N.eventYear(at(2027, 1, 10)) == 2027, 'Jan 10, 2027 is New Year 2027')
ok(N.zodiac(2027).key == 'sheep', '2027 is the Sheep')
ok(N.zodiac(2026).key == 'horse', '2026 was the Horse (retail: Ixion and Alicorn)')
ok(N.zodiac(2003).key == 'sheep', '2003 was the Sheep (retail: the first event)')
ok(N.zodiac(2004).key == 'monkey', '2004 was the Monkey')
ok(N.zodiac(2008).key == 'rat', '2008 was the Rat')
ok(N.zodiac(2011).key == 'rabbit', '2011 was the Rabbit')
ok(N.zodiac(2012).key == 'dragon', '2012 was the Dragon')
ok(N.zodiac(2013).key == 'snake', '2013 was the Snake')
ok(N.zodiac(2018).key == 'dog', '2018 was the Dog')
ok(N.zodiac(2028).key == 'monkey', '2028 is the Monkey')
ok(#N.ANIMALS == 12, 'twelve families')
for _, a in ipairs(N.ANIMALS) do
    ok(#a.family >= 1 and #a.years >= 1, a.name .. ' has a family and retail years')
end
ok(N.animal(at(2026, 12, 31)).key == 'sheep', 'on Dec 31, 2026 the Sheep is already out')

-- the launcher's settings
setDay(2027, 1, 5)
ok(N.isActive(), 'on in the dates')
eventsCfg.new_year = false
ok(not N.isActive(), 'the New Year switch off: off')
eventsCfg.new_year = nil
eventsCfg.mode = 'off'
ok(not N.isActive(), 'Seasonal events Off: off')
eventsCfg.mode = 'on'
setDay(2027, 6, 1)
ok(N.isActive(), 'Always on: on in June')
eventsCfg.new_year = false
ok(not N.isActive(), 'Always on, but the New Year switch off: off')
eventsCfg.new_year = nil
eventsCfg.mode = 'date'
ok(not N.isActive(), 'By date: off in June')

-- server start, listeners and the PC's midnight
local heard = {}
N.onChange(function(on) table.insert(heard, on) end)
setDay(2026, 12, 30)
call('xi.server.onServerStart')
ok(N.state.active == false and heard[#heard] == false, 'server start on Dec 30: off, listeners told')
local n = #heard
call('xi.server.onTimeServerTick')
ok(#heard == n, 'no change, nothing said')
setDay(2026, 12, 31)
call('xi.server.onTimeServerTick')
ok(N.state.active == true and heard[#heard] == true, 'the PC passes midnight into Dec 31: on')
ok(string.find(printed[#printed], 'on (2027, the Year of the Sheep)', 1, true) ~= nil, 'the server log says so')
setDay(2027, 1, 17)
call('xi.server.onJSTMidnight')
ok(N.state.active == false, 'Jan 17: off again')

-- login notice: once a day, only while on, never for bots
local p = newPlayer(1)
call('xi.player.onGameIn', p, false, false)
ok(#p.said == 0, 'no notice while off')
setDay(2027, 1, 2)
call('xi.server.onTimeServerTick')
call('xi.player.onGameIn', p, false, false)
ok(saidAny(p, 'Year of the Sheep'), 'the notice names the year')
local before = #p.said
call('xi.player.onGameIn', p, false, true)
ok(#p.said == before, 'once a day')
setDay(2027, 1, 3)
call('xi.server.onTimeServerTick')
call('xi.player.onGameIn', p, false, false)
ok(#p.said == before + 1, 'again the next day')
BotIsBot = function(id) return id == 99 end
local bot = newPlayer(99)
call('xi.player.onGameIn', bot, false, false)
ok(#bot.said == 0, 'bot players get no notice')

-- !newyear
local cmd = commands.newyear.onTrigger
cmd(p)
ok(saidAny(p, 'The New Year celebration is on'), '!newyear says it is on')
ok(string.find(lastSaid(p), 'Fortune Ram', 1, true) ~= nil and string.find(lastSaid(p), '2003 and 2015', 1, true) ~= nil, '!newyear names the family and its retail years')
setDay(2027, 6, 1)
call('xi.server.onTimeServerTick')
cmd(p, 'on')
ok(N.state.active == true and string.find(lastSaid(p), 'now on (forced on', 1, true) ~= nil, '!newyear on forces it on')
cmd(p, 'off')
ok(N.state.active == false, '!newyear off')
cmd(p, 'auto')
ok(N.state.active == false and string.find(lastSaid(p), 'December 31 to January 16', 1, true) ~= nil, '!newyear auto: back to the dates')
cmd(p, 'animal', 'Dragon')
ok(N.animal().key == 'dragon' and string.find(lastSaid(p), 'Dragatama', 1, true) ~= nil, '!newyear animal dragon')
cmd(p, 'animal', 'unicorn')
ok(N.animal().key == 'dragon' and string.find(lastSaid(p), 'Usage', 1, true) ~= nil, 'an unknown animal: usage, nothing changed')
cmd(p, 'animal', 'auto')
ok(N.animal().key == 'sheep', '!newyear animal auto: back to the zodiac')
cmd(p, 'nonsense')
ok(string.find(lastSaid(p), 'Usage', 1, true) ~= nil, 'unknown words: usage')

-- a listener that errors does not stop the others
local reached = false
N.onChange(function() error('boom') end)
N.onChange(function() reached = true end)
N.refresh(true)
ok(reached, 'a failing listener does not stop the next one')

print = realPrint
print(string.format('%d checks, %d failed', checks, failed))
os.exit(failed == 0 and 0 or 1)
