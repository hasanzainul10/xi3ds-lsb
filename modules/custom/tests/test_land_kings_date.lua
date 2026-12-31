-- land_kings.lua: the kings' date is saved shortened by Timed NM wait, so a server start does not restart the wait (Torvo). Run: texluajit modules/custom/tests/test_land_kings_date.lua
package.loaded['modules/module_utils'] = true
local overrides = {}
Module = { new = function(_, name, on) return { addOverride = function(self, path, fn) overrides[#overrides+1] = { path = path, fn = fn } end } end }
xi = { settings = { main = { LAND_KINGS_TIMED = 1, NM_TIMED_RESPAWN = 0.05 } }, zone = {}, status = {} }
zones = {}
local vars, now = {}, 1000000
function GetServerVariable(k) return vars[k] or 0 end
function SetServerVariable(k, v) vars[k] = v end
function GetSystemTime() return now end
local m = dofile(arg[1] or 'modules/custom/late/land_kings.lua')
local function find(path) for _, o in ipairs(overrides) do if o.path == path then return o.fn end end end
local fails = 0
local function eq(a, b, what) if a ~= b then fails = fails + 1 print('FAIL', what, a, b) else print('ok', what) end end
-- 1. kill: era saves now + 22h; ours shortens to now + 22h*0.05 = 3960 s
local despawn = find('xi.zones.Dragons_Aery.mobs.Fafnir.onMobDespawn')
super = function() vars['[HNM]Fafnir'] = now + 79200 end
setfenv(despawn, setmetatable({ super = super }, { __index = _G }))
despawn({})
eq(vars['[HNM]Fafnir'], now + 3960, 'kill: short date saved')
eq(vars['[HNM]Fafnir_R'], 50, 'kill: rate saved')
-- 2. restart 30 min later: era must be handed 2760/0.05 = 55200 s so the server ends at 2760
now = now + 1800
local init = find('xi.zones.Dragons_Aery.Zone.onInitialize')
local handed
setfenv(init, setmetatable({ super = function() handed = vars['[HNM]Fafnir'] - now end }, { __index = _G }))
init({})
eq(handed, 43200, 'restart: era gets 43200 s, which the server shortens to the 2160 s left')
eq(vars['[HNM]Fafnir'], 1000000 + 3960, 'restart: short date kept')
-- 3. restart after it was due: era sees a past date (it spawns the king)
now = now + 5000
init({})
eq(handed <= 0, true, 'due while off: era spawns at the start')
-- 4. an old long date from before the fix (no _R): left 20 h becomes 1 h
vars['[HNM]Behemoth'] = now + 72000; vars['[HNM]Behemoth_R'] = nil
local initB = find('xi.zones.Behemoths_Dominion.Zone.onInitialize')
setfenv(initB, setmetatable({ super = function() handed = vars['[HNM]Behemoth'] - now end }, { __index = _G }))
initB({})
eq(vars['[HNM]Behemoth'], now + 3600, 'old long date shortened once')
eq(handed, 72000, 'era handed the long wait (server makes it 3600)')
initB({})
eq(vars['[HNM]Behemoth'], now + 3600, 'second start: not shortened again')
-- 5. setting changed 0.05 -> 1: left 1 h becomes 20 h
xi.settings.main.NM_TIMED_RESPAWN = 1
initB({})
eq(vars['[HNM]Behemoth'], now + 72000, 'setting back to 1 rescales')
print(fails == 0 and 'ALL OK' or (fails .. ' FAILED'))
