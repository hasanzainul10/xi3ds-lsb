-----------------------------------
-- (2026-12-27) Besieged: the world rule, the 75 era's strength, and whose knock-out counts. No server needed:
--   luajit modules/custom/tests/test_besieged_rule.lua .
-----------------------------------
local ROOT = arg and arg[1] or '.'
local count, failed = 0, 0
local function check(ok, what)
    count = count + 1
    if not ok then
        failed = failed + 1
        print('FAIL: ' .. what)
    end
end

-- Anything not set below: a table that answers every name with itself, so the data tables of the scripts can be built
local any
any = setmetatable({}, { __index = function() return any end, __call = function() return any end })
local vars = {}
xi = setmetatable({}, { __index = function(t, k)
    if k == 'siege' or k == 'candescence' then return nil end
    local v = setmetatable({}, { __index = function(_, name) return name end })
    rawset(t, k, v)
    return v
end })
xi.besieged = { stronghold = { AL_ZAHBI = 0, MAMOOK = 1, HALVUNG = 2, ARRAPAGO = 3 } }
xi.settings = { main = { ENABLE_TOAU = 1, BESIEGED = 1, MAX_LEVEL = 75 } }
xi.zone     = setmetatable({ AL_ZAHBI = 48 }, { __index = function(_, name) return name end })
bit = require('bit')
utils = { clamp = function(v, a, b) return math.max(a, math.min(b, v)) end, contains = function() return false end }
g_mixins, npcUtil = any, any
GetSystemTime = os.time
GetZone = function() return any end
GetServerVariable = function(name) return vars[name] or 0 end
SetServerVariable = function(name, value) vars[name] = value end

-- the real isOn, taken out of scripts/globals/besieged.lua
local source = assert(io.open(ROOT .. '/scripts/globals/besieged.lua')):read('*a')
assert(loadstring(assert(source:match('xi%.besieged%.isOn = function%(%).-\nend\n'), 'no isOn')))()

local released, holder = {}, 0
xi.candescence = { getHolder = function() return holder end, setHolder = function(to) holder = to end }
xi.siege = {
    get = function(name) return vars[name] or 0 end,
    set = function(name, value) vars[name] = value end,
    prisoners = {
        list = { {}, {}, {} }, places = {},
        isAway = function(index) return index == 2 and not released[2] end,
        release = function(index, atOnce) released[index] = atOnce end,
        ofGeneral = function(n) return 11 + n end,
    },
}
local realRequire = require
require = function() return any end
assert(loadfile(ROOT .. '/scripts/globals/siege.lua'))()
require = realRequire

local main, set = xi.settings.main, xi.siege.set
-- 1. the strength
local function march(wins, hard)
    set('Wins', wins)
    set('Hard', hard or 0)
    return xi.siege.march()
end

for _, case in ipairs({ { 0, 1, 66 }, { 3, 1, 67 }, { 12, 4, 70 }, { 15, 5, 71 }, { 24, 8, 74 }, { 30, 8, 75 }, { 45, 8, 75 }, { 9999, 8, 75 } }) do
    local m = march(case[1])
    check(m.level == case[2] and m.enemy == case[3], string.format('cap 75, %d wins: level %d, enemies %d', case[1], m.level, m.enemy))
end

check(march(0, 13).level == 8 and march(0, 13).enemy == 74, 'cap 75: a "level 13" chosen before is level 8')
xi.siege.setHard(13)
check(vars.Hard == 8, 'cap 75: nothing above 8 can be chosen')
main.MAX_LEVEL = 60
check(march(0).enemy == 51 and march(500).enemy == 60, 'cap 60: up to 60')
main.MAX_LEVEL = 99
check(march(0).enemy == 68 and march(33).enemy == 99 and march(45).level == 13 and march(0, 9).level == 9, 'cap 99: as Ranyxia made it')
main.MAX_LEVEL = nil
check(march(500).enemy == 75, 'no cap in the settings: 75')
main.MAX_LEVEL = 75

-- 2. the switch
for _, case in ipairs({ { 1, 1, true }, { 1, 0, false }, { 0, 1, false }, { 1, nil, false } }) do
    main.ENABLE_TOAU, main.BESIEGED = case[1], case[2]
    check(xi.besieged.isOn() == case[3], 'the switch: ' .. tostring(case[1]) .. ' ' .. tostring(case[2]))
end

main.ENABLE_TOAU, main.BESIEGED, holder = 1, 0, 2
set('Marching', 2)
xi.siege.clock()
check(holder == 0 and released[2] == true and released[1] == nil and vars.Marching == 0, 'off: everybody and the Candescence are home')
check(not xi.siege.start(1) and not xi.siege.setOut(1) and xi.siege.map() == nil, 'off: no army, nothing on the map')
holder = 3
xi.siege.clock()
check(holder == 3, 'off: done once, not at every tick')

-- 3. whose knock-out counts
local function player(id, zone)
    return { getID = function() return id end, getZoneID = function() return zone end }
end

check(not xi.siege.isDefending(player(1, 48)), 'no battle')
xi.siege.battle = { players = { [1] = {} } }
check(xi.siege.isDefending(player(1, 48)), 'a defender in Al Zahbi')
check(not xi.siege.isDefending(player(2, 48)) and not xi.siege.isDefending(player(1, 50)), 'no part in it, or somewhere else')
local hardcore = assert(io.open(ROOT .. '/modules/custom/late/hardcore.lua')):read('*a')
local death = assert(hardcore:match("addOverride%('xi%.player%.onPlayerDeath'.-\nend%)"))
local asks, counts = death:find('xi.siege.isDefending(player)', 1, true), death:find('VAR_DEATHS', 1, true)
check(asks and counts and asks < counts, 'Hardcore asks before it counts the knock-out')

print(string.format('test_besieged_rule: %d passed, %d failed', count - failed, failed))
os.exit(failed == 0 and 0 or 1)
