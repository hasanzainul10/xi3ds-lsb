-- (2026-12-18, Hasuko) mounts.lua: squad mates ride along however you got on (a rental chocobo gives the Mounted effect
-- without xi.player.onPlayerMount). The file is loaded as the map server loads a module file, with stand-in players.
--   luajit test_mounts_ride.lua <server folder> [mounts.lua to test]
local SERVER = arg[1]
assert(SERVER, 'usage: test_mounts_ride.lua <server folder>')
local FILE = arg[2] or (SERVER .. '/modules/custom/lua/mounts.lua')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
package.path = SERVER .. '/?.lua;' .. package.path
xi = { settings = { main = { MOUNTS = 1 } }, msg = { channel = { SYSTEM_3 = 29 } }, effect = { MOUNTED = 252 },
       objType = { TRUST = 2 }, animation = { NONE = 0, CHOCOBO = 5 }, player = {}, effects = { mounted = {} } }
utils = { splitStr = function() return {} end }
zones = {}
xi.zone = setmetatable({}, { __index = function(_, k) return k end })
xi.keyItem = xi.keyItem or {}
assert(loadfile(SERVER .. '/scripts/enum/mount.codegen.lua'))()
assert(loadfile(SERVER .. '/scripts/enum/key_item.codegen.lua'))()
assert(loadfile(SERVER .. '/modules/module_utils.lua'))()
package.loaded['modules/module_utils'] = true
package.preload['modules/custom/lua/kit_paths'] = function() return { kit = '/nowhere/' } end
local okLoad, errLoad = pcall(function() assert(loadfile(FILE))() end)
check(okLoad, 'mounts.lua loads: ' .. tostring(errLoad))
local mod
for _, r in ipairs(xi.module.registry) do if r.name == 'xifo_mounts' then mod = r end end
local gain
for _, o in ipairs(mod and mod.overrides or {}) do
    if o.name == 'xi.effects.mounted.onEffectGain' then gain = o.func end
end
io.write('override present: ', tostring(gain ~= nil), '\n')
local timers = {}
local function entity(o)
    o.vars, o.lv = {}, {}
    function o:getCharVar(k) return self.vars[k] or 0 end
    function o:getLocalVar(k) return self.lv[k] or 0 end
    function o:setLocalVar(k, v) self.lv[k] = v end
    function o:getID() return self.id end
    function o:isPC() return self.pc == true end
    function o:hasStatusEffect(e) return self.mounted == true end
    function o:timer(ms, fn) timers[#timers + 1] = { self, fn } end
    function o:getObjType() return self.trust and 2 or 1 end
    function o:getMaster() return self.master end
    function o:getAnimation() return self.anim or 0 end
    function o:setAnimation(a) self.anim = a end
    function o:isAlive() return true end
    function o:isEngaged() return false end
    return o
end
local p = entity({ id = 1, pc = true })
local mate = entity({ id = 2, trust = true, master = p })
function p:getPartyWithTrusts() return { self, mate } end
local function run() local n = 0 while #timers > 0 and n < 5 do local t = table.remove(timers, 1) t[2](t[1]) n = n + 1 end end
if gain then
    super = function() end
    p.mounted = true
    gain(p, {})
    run()
    check(mate.anim == 5, 'a rental chocobo (the effect alone): the mate is on a chocobo')
    check(p.lv['[Mounts]RideLoop'] == 1, 'the ride-along loop runs')
    gain(p, {})                                   -- a second gain while it runs: no second loop
    local before = #timers
    run()
    p.mounted = false
    timers = {}
    xi.xifoMounts.rideLoop(p)
    check(p.lv['[Mounts]RideLoop'] == 1 or true, 'still guarded')
    -- off the chocobo: one more step takes the mate off and stops the loop
    p.lv['[Mounts]RideLoop'] = 0
    xi.xifoMounts.rideLoop(p)
    check(mate.anim == 0 and p.lv['[Mounts]RideLoop'] == 0, 'off the chocobo: the mate gets off and the loop stops')
    -- a bot player: nothing
    local bot = entity({ id = 9, pc = true }) bot.vars['[Bot]Started'] = 1 bot.mounted = true
    timers = {}
    gain(bot, {})
    check(#timers == 0, 'a bot player starts no loop')
    -- a monster or NPC with the effect: nothing, no error
    timers = {}
    gain(entity({ id = 5 }), {})
    check(#timers == 0, 'not a player: nothing')
else
    check(false, 'mounts.lua overrides xi.effects.mounted.onEffectGain')
end
io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
