-- Goblin Bounty Hunters on or off (bounty_hunters.lua): the !bountyhunters command, the saved choice, the zone start
-- sweep, the patrol and spawn hooks. The real module is loaded with stand-ins for the server.
--   luajit test_bounty_hunters.lua <server root>
local server = assert(arg[1], 'usage: test_bounty_hunters.lua <server root>')
package.path = server .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', l, '\n')
    end
end

xi = { module = {}, msg = { channel = { SYSTEM_3 = 29 } }, zone = { VALKURM_DUNES = 103, BUBURIMU_PENINSULA = 118,
    QUFIM_ISLAND = 126, BATALLIA_DOWNS = 105, SAUROMUGUE_CHAMPAIGN = 120, KORROLOKA_TUNNEL = 173, LA_THEINE_PLATEAU = 102 } }

-- the server's state: a saved variable, mobs that can be out or not, the respawn block
local serverVars = {}
GetServerVariable = function(name)
    return serverVars[name] or 0
end

SetServerVariable = function(name, value)
    serverVars[name] = value
end

local mobs = {}
local function mob(id, name, zone, t)
    local e = { id = id, name = name, zone = zone, spawned = t.spawned ~= false, engaged = t.engaged or false, noRespawn = false }
    function e:getID()
        return self.id
    end

    function e:getName()
        return self.name
    end

    function e:isSpawned()
        return self.spawned
    end

    function e:isEngaged()
        return self.engaged
    end

    mobs[id] = e
    return e
end

DisallowRespawn = function(id, value)
    mobs[id].noRespawn = value
end

DespawnMob = function(id)
    mobs[id].spawned = false
end

SpawnMob = function(id)
    mobs[id].spawned = true
end

GetZone = function(zoneId)
    return { getMobs = function()
        local list = {}
        for _, e in pairs(mobs) do
            if e.zone == zoneId then
                list[#list + 1] = e
            end
        end

        return list
    end }
end

-- module_utils stand-in: overrides kept by target; super = the original we give
local overrides, commands = {}, {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name)
        return { name = name, addOverride = function(_, target, fn)
            overrides[target] = fn
        end }
    end

    return true
end

xi.module.registerCommand = function(name, t)
    commands[name] = t
end

local supers = {}
local function call(target, ...)
    local fn = assert(overrides[target], target)
    supers[target] = 0
    setfenv(fn, setmetatable({ super = function()
        supers[target] = supers[target] + 1
    end }, { __index = _G }))

    return fn(...)
end

package.preload['scripts/globals/goblin_bounty_hunter'] = function()
    return true
end

local said = {}
local player = { printToPlayer = function(_, text)
    said[#said + 1] = text
end }

local function lastSaid()
    return said[#said] or ''
end

dofile(server .. '/modules/custom/lua/bounty_hunters.lua')
local bounty = xi.bountyHunters
local cmd = commands.bountyhunters

-- the world: hunters in Valkurm (one fighting, one not out) and Korroloka, a goblin of another kind, one elsewhere
local h1 = mob(1, 'Goblin_Bounty_Hunter', 103, {})
local h2 = mob(2, 'Goblin_Bounty_Hunter', 103, { engaged = true })
local h3 = mob(3, 'Goblin_Bounty_Hunter', 103, { spawned = false })
local h4 = mob(4, 'Goblin_Bounty_Hunter', 173, {})
local other = mob(5, 'Goblin_Butcher', 103, {})
local elsewhere = mob(6, 'Goblin_Bounty_Hunter', 102, {})

-- 1. the hooks are in place: six zone starts, the shared patrol and spawn
check(cmd ~= nil and cmd.cmdprops.parameters == 's', '!bountyhunters is registered')
local zoneHooks = 0
for target in pairs(overrides) do
    if target:match('^xi%.zones%..+%.Zone%.onInitialize$') then
        zoneHooks = zoneHooks + 1
    end
end

check(zoneHooks == 6, string.format('six zone start hooks (%d)', zoneHooks))
check(overrides['xi.goblinBountyHunter.patrol'] ~= nil and overrides['xi.goblinBountyHunter.onMobSpawn'] ~= nil,
    'patrol and spawn hooks')

-- 2. default on: nothing changes
check(not bounty.isOff(), 'default: on')
call('xi.goblinBountyHunter.patrol', h1, {})
check(supers['xi.goblinBountyHunter.patrol'] == 1 and h1.spawned, 'on: a hunter patrols as before')
call('xi.zones.Valkurm_Dunes.Zone.onInitialize', {})
check(supers['xi.zones.Valkurm_Dunes.Zone.onInitialize'] == 1 and h1.spawned and not h1.noRespawn, 'on: zone start changes nothing')
cmd.onTrigger(player, nil)
check(lastSaid():find('are on', 1, true) ~= nil, 'status: on')

-- 3. off
cmd.onTrigger(player, 'OFF')
check(serverVars.XIFO_BOUNTY_HUNTERS_OFF == 1, 'off: saved')
check(not h1.spawned and h1.noRespawn, 'off: an idle hunter goes, no respawn')
check(h2.spawned and h2.noRespawn, 'off: a fighting hunter stays for its fight, no respawn')
check(not h3.spawned and h3.noRespawn, 'off: a hunter not out is not brought, no respawn')
check(not h4.spawned and h4.noRespawn, 'off: Korroloka too')
check(other.spawned and not other.noRespawn, 'off: other goblins untouched')
check(elsewhere.spawned and not elsewhere.noRespawn, 'off: a hunter outside the six zones untouched')
check(lastSaid():find('2 removed; 1 in a fight', 1, true) ~= nil, string.format('off: says how many went and how many fight (%s)', lastSaid()))

-- the fight ends: the hunter patrols again and goes instead
h2.engaged = false
call('xi.goblinBountyHunter.patrol', h2, {})
check(supers['xi.goblinBountyHunter.patrol'] == 0 and not h2.spawned, 'off: after its fight it goes instead of patrolling')

-- a hunter that spawns anyway (a respawn timer from before): no respawn after it
h1.spawned, h1.noRespawn = true, false
call('xi.goblinBountyHunter.onMobSpawn', h1)
check(supers['xi.goblinBountyHunter.onMobSpawn'] == 1 and h1.noRespawn, 'off: a hunter that spawns gets no respawn')
call('xi.goblinBountyHunter.patrol', h1, {})
check(not h1.spawned, 'off: and goes at its first patrol')

-- 4. the saved choice holds at a server start: a new load reads it and the zone start sweeps
h1.spawned, h1.noRespawn, h4.spawned, h4.noRespawn = true, false, true, false
overrides, commands = {}, {}
dofile(server .. '/modules/custom/lua/bounty_hunters.lua')
cmd = commands.bountyhunters
check(xi.bountyHunters.isOff(), 'restart: off read back from the server variable')
call('xi.zones.Valkurm_Dunes.Zone.onInitialize', {})
call('xi.zones.Korroloka_Tunnel.Zone.onInitialize', {})
check(not h1.spawned and h1.noRespawn and not h4.spawned, 'restart: the zones start without their hunters')

-- off again with nobody fighting: no fight mentioned
cmd.onTrigger(player, 'off')
check(lastSaid():find('(0 removed). Saved.', 1, true) ~= nil, string.format('off with no fight: no fight mentioned (%s)', lastSaid()))

-- 5. on again
cmd.onTrigger(player, 'on')
check(serverVars.XIFO_BOUNTY_HUNTERS_OFF == 0, 'on: saved')
check(h1.spawned and not h1.noRespawn and h2.spawned and h3.spawned and h4.spawned, 'on: every hunter back, respawns again')
check(lastSaid():find('back on their routes', 1, true) ~= nil, 'on: said')
cmd.onTrigger(player, 'maybe')
check(lastSaid():find('Usage', 1, true) ~= nil, 'an unknown word: usage')

-- 6. the launcher's switch (settings main.BOUNTY_HUNTERS): the last change wins
local function start(setting)
    xi.settings = { main = { BOUNTY_HUNTERS = setting } }
    overrides, commands = {}, {}
    dofile(server .. '/modules/custom/lua/bounty_hunters.lua')
    cmd = commands.bountyhunters
    return xi.bountyHunters.isOff()
end

serverVars = {}
check(not start(nil) and serverVars.XIFO_BOUNTY_HUNTERS_SWITCH == nil, 'switch: a server without the setting: on, nothing saved')
check(not start(1), 'switch: on at the first start')
check(start(0) and serverVars.XIFO_BOUNTY_HUNTERS_OFF == 1, 'switch: moved to off')
h1.spawned, h1.noRespawn = true, false
call('xi.zones.Valkurm_Dunes.Zone.onInitialize', {})
check(not h1.spawned and h1.noRespawn, 'switch off: the zone starts without its hunters')
check(start(0), 'switch: still off at the next start')
cmd.onTrigger(player, 'on')
check(not start(0), 'the command after the switch wins, over a restart too')
check(not start(1), 'switch: moved back to on')
cmd.onTrigger(player, 'off')
check(start(1), 'the command off holds while the switch stays on')
check(start(0) and not start(1), 'switch: off then on brings them back')
serverVars = { XIFO_BOUNTY_HUNTERS_OFF = 1 }
check(start(1), 'an off saved before the switch existed is kept')
serverVars = {}
check(start(0), 'switch off at the very first start counts')

io.write(string.format('test_bounty_hunters: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
