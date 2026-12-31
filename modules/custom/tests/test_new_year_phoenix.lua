-- Stand-in test for modules/custom/late/new_year_phoenix.lua (the launcher's switches for Phoenix's New Year 2007)
-- (run from the server dir: luajit modules/custom/tests/test_new_year_phoenix.lua .)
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

local now = 1000000
os.time = function() return now end
local jst = { month = 1, day = 5, hour = 12 }
JstMonth = function() return jst.month end
JstDayOfTheMonth = function() return jst.day end
JstHour = function() return jst.hour end

xi = {
    msg = { channel = { SYSTEM_3 = 29 } },
    module = {},
    settings = { main = { NEW_YEAR_YEAR = 0, NEW_YEAR_YEAR_ROUND = 0 } },
    server = {},
}
local cfg = { mode = 'date' }
local reads = 0
xi.eventsMode = {
    get = function() reads = reads + 1; return cfg.mode end,
    allowed = function(name) return cfg[name] ~= false end,
}
local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, target, fn) overrides[target] = fn end } end
    return true
end
local commands = {}
xi.module.registerCommand = function(name, t) commands[name] = t end

local superCalls, settingsAtSuper = 0, nil
local function call(target, ...)
    local fn = overrides[target]
    -- the overrides call a global super (module_utils sets it the same way)
    super = function()
        superCalls = superCalls + 1
        settingsAtSuper = { xi.settings.main.NEW_YEAR_YEAR, xi.settings.main.NEW_YEAR_YEAR_ROUND }
    end
    return fn(...)
end

dofile(server .. '/modules/custom/late/new_year_phoenix.lua')
local N = xi.newYearPhoenix

local player = { said = {} }
function player:printToPlayer(t) table.insert(self.said, t) end
local function last() return player.said[#player.said] or '' end

-- dates mode: Phoenix's year, its own dates; set before Phoenix's check runs
call('xi.server.onServerStart')
ok(settingsAtSuper[1] == 2007 and settingsAtSuper[2] == 0, 'dates: 2007, not all year, set before Phoenix runs')
ok(N.running(), 'Jan 5 is inside the dates')
jst.month, jst.day = 12, 31
ok(not N.running(), 'Dec 31 is outside Phoenix dates')
jst.month, jst.day, jst.hour = 1, 15, 17
ok(not N.running(), 'Jan 15 17:00 JST is over')
jst.hour = 16
ok(N.running(), 'Jan 15 16:00 JST still on')

-- the launcher's file is not read on every tick
local r0 = reads
for _ = 1, 10 do call('xi.server.onTimeServerTick') end
ok(reads == r0, 'no reads within a minute')
now = now + 61
call('xi.server.onTimeServerTick')
ok(reads == r0 + 1, 'read again after a minute')

-- switch off, mode off, always on
cfg.new_year = false; now = now + 61; call('xi.server.onTimeServerTick')
ok(xi.settings.main.NEW_YEAR_YEAR == 0, 'New Year switch off: not running')
cfg.new_year = nil; cfg.mode = 'off'; now = now + 61; call('xi.server.onTimeServerTick')
ok(xi.settings.main.NEW_YEAR_YEAR == 0, 'Seasonal events Off: not running')
cfg.mode = 'on'; now = now + 61; call('xi.server.onTimeServerTick')
ok(xi.settings.main.NEW_YEAR_YEAR == 2007 and xi.settings.main.NEW_YEAR_YEAR_ROUND == 1, 'Always on: all year')
cfg.mode = 'date'; now = now + 61; call('xi.server.onTimeServerTick')

-- !newyear
jst.month, jst.day = 6, 1
commands.newyear.onTrigger(player)
ok(last():find('is off', 1, true) and last():find('Japan time', 1, true), '!newyear status off in June: ' .. last())
commands.newyear.onTrigger(player, 'on')
ok(xi.settings.main.NEW_YEAR_YEAR == 2007 and xi.settings.main.NEW_YEAR_YEAR_ROUND == 1 and last():find('now on', 1, true), '!newyear on: ' .. last())
now = now + 61; call('xi.server.onTimeServerTick')
ok(xi.settings.main.NEW_YEAR_YEAR_ROUND == 1, 'force stays after a re-read')
commands.newyear.onTrigger(player, 'off')
ok(xi.settings.main.NEW_YEAR_YEAR == 0 and last():find('now off', 1, true), '!newyear off')
commands.newyear.onTrigger(player, 'auto')
ok(xi.settings.main.NEW_YEAR_YEAR == 2007 and xi.settings.main.NEW_YEAR_YEAR_ROUND == 0, '!newyear auto: back to the dates')
commands.newyear.onTrigger(player, 'what')
ok(last():find('Usage', 1, true), 'unknown word gives usage')

print(string.format('%d passed, %d failed', checks - failed, failed))
os.exit(failed == 0 and 0 or 1)
