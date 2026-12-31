-- (2026-11-30, Tetsu) squad_mount.lua: mates wait while you ride and come back when you get off.
-- The real module with stand-ins for the engine.   luajit test_squad_mount.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_mount.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { addOverride = function(self, target, fn) overrides[target] = fn end } end
    return true
end
xi = { effect = { MOUNTED = 252 } }

local function call(target, ...)
    setfenv(overrides[target], setmetatable({ super = function() end }, { __index = _G }))
    return overrides[target](...)
end

-- the squad: mates 11, 12, 13; 11 and 13 are out. "Call all" order: 13 first.
local squadList = { { id = 11, name = 'Aa' }, { id = 12, name = 'Bb' }, { id = 13, name = 'Cc' } }
GetSquad = function() return squadList end
local dismissed, called, said = {}, {}, {}
local outNow = { 11, 13 }
SquadDismissMate = function(trust) dismissed[#dismissed + 1] = trust.id; return true end
squadInTown = function(p) return p.town end
local zoneOut = { [1] = { [11] = 1, [13] = 1, [12] = 1 } }
local realistic = false
xi.squad = {
    alwaysAlong = function() return realistic end,
    squadTrusts = function()
        local list = {}
        for _, id in ipairs(outNow) do
            list[#list + 1] = { id = id, getLocalVar = function() return id end }
        end
        return list
    end,
    orderedSquad = function(_, l) return { l[3], l[1], l[2] } end,
    callMate = function(_, mate) called[#called + 1] = mate.id end,
    isSummoned = function() return false end,
    zoneOut = zoneOut,
    CALL_GAP_MS = 1500,
    say = function(_, text) said[#said + 1] = text end,
}

local function player(opts)
    opts = opts or {}
    local p = { town = opts.town, mh = opts.mh, vars = { SQUAD_MOUNT_WAIT = opts.wait == nil and 1 or opts.wait, SQUAD_TOWN_FOLLOW = 0 } }
    function p:isPC() return true end
    function p:getID() return 1 end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:inMogHouse() return self.mh end
    function p:hasStatusEffect() return false end
    function p:timer(_, fn) fn(self) end -- run at once
    return p
end

dofile(SERVER .. '/modules/custom/lua/squad_mount.lua')

local me = player()
call('xi.effects.mounted.onEffectGain', me, {})
check(#dismissed == 2, 'both mates out were sent off: ' .. #dismissed)
check(zoneOut[1][11] == nil and zoneOut[1][13] == nil and zoneOut[1][12] == 1, 'not "seen out" any more')
check(said[1] and said[1]:find('waits while you ride') ~= nil, 'told the player')

call('xi.effects.mounted.onEffectLose', me, {})
check(#called == 2 and called[1] == 13 and called[2] == 11, 'came back in the call-all order: ' .. table.concat(called, ','))

-- getting off again calls nobody
called = {}
call('xi.effects.mounted.onEffectLose', me, {})
check(#called == 0, 'nobody to bring back the second time')

-- off in a town (waiting outside towns): they wait, no call
dismissed, called = {}, {}
call('xi.effects.mounted.onEffectGain', me, {})
me.town = true
call('xi.effects.mounted.onEffectLose', me, {})
check(#called == 0 and zoneOut[1].mh == true and zoneOut[1][13] ~= nil, 'in town they wait with the others')

-- (2026-12-03) the default now: they ride along, nothing happens here (mounts.lua puts them on chocobos)
dismissed, called = {}, {}
local runner = player({ wait = 0 })
call('xi.effects.mounted.onEffectGain', runner, {})
check(#dismissed == 0, 'default (ride): nobody is sent off')

-- realistic travel: "wait", saved for the other ways of travel, sends nobody off
realistic = true
call('xi.effects.mounted.onEffectGain', player(), {})
check(#dismissed == 0, 'realistic travel: nobody is sent off')
call('xi.effects.mounted.onEffectLose', me, {})
check(#called == 0, '... nor called back')

io.write(('squad_mount: %d passed, %d failed\n'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
