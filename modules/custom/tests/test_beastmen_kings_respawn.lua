-- texluajit modules/custom/tests/test_beastmen_kings_respawn.lua   (from the server folder)
-- When the king is picked, the first monster's waiting respawn is taken away; when it goes again itself, nothing is touched.
local overrides = {}
Module = { new = function() return { addOverride = function(_, name, fn) overrides[name] = fn end } end }
package.loaded['modules/module_utils'] = true
xi = { zone = { CASTLE_OZTROJA = 151, MONASTIC_CAVERN = 150, QULUN_DOME = 148 } }
zones = { [151] = { mob = { YAGUDO_AVATAR = 500 } }, [150] = { mob = { ORCISH_OVERLORD = 600 } }, [148] = { mob = { DIAMOND_QUADAV = 700 } } }
local vars = {}
GetServerVariable = function(name) return vars[name] or 0 end
local pickKing = false
local supers = 0
super = function(mob)
    supers = supers + 1
    if not pickKing then vars['[PH]Za_Dha_Adamantking'] = (vars['[PH]Za_Dha_Adamantking'] or 0) + 1 end
end
dofile('modules/custom/late/beastmen_kings_respawn.lua')
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 print('FAIL: ' .. what) end end
local function mobOf(id) local m = { set = nil } m.getID = function() return id end m.setRespawnTime = function(_, s) m.set = s end return m end
local fn = overrides['xi.zones.Qulun_Dome.mobs.Diamond_Quadav.onMobDespawn']
check(fn ~= nil and overrides['xi.zones.Castle_Oztroja.mobs.Yagudo_Avatar.onMobDespawn'] ~= nil and
    overrides['xi.zones.Monastic_Cavern.mobs.Orcish_Overlord.onMobDespawn'] ~= nil, 'three overrides')
setfenv(fn, setmetatable({ super = super }, { __index = _G }))
local a = mobOf(700); pickKing = false; fn(a)
check(supers == 1 and a.set == nil, 'it goes again itself: its respawn is left alone')
local b = mobOf(700); pickKing = true; fn(b)
check(b.set == 0, 'the king was picked: its waiting respawn is taken away')
local c = mobOf(702); pickKing = true; fn(c)
check(c.set == nil, 'the quest copy (another id) is never touched')
zones[148] = nil
local d = mobOf(700); pickKing = true; fn(d)
check(d.set == nil, 'a missing id table does not raise an error')
print(string.format('%d passed, %d failed', pass, fail))
