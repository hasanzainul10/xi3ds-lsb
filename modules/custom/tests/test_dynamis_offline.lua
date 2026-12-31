-- (2026-12-03, Bukk) late/dynamis_offline.lua: the reservation is held for an accepted hourglass, Dynamis monsters
-- carry the engine's "no gil" mark, and a death nobody owns still counts for the run.
-- The real module with stand-ins for the engine.   luajit test_dynamis_offline.lua <server root>
local SERVER = assert(arg[1], 'usage: test_dynamis_offline.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local NOW = 1000000
function GetSystemTime() return NOW end

local function newZone(id)
    local vars = {}
    return {
        vars = vars,
        getID = function() return id end,
        getLocalVar = function(_, k) return vars[k] or 0 end,
        setLocalVar = function(_, k, v) vars[k] = v end,
        getPlayers = function() return {} end,
    }
end
local zones = { [186] = newZone(186), [188] = newZone(188) }
function GetZone(id) return zones[id] end

local printed = {}
print = function(text) printed[#printed + 1] = text end

xi = {
    item   = { PERPETUAL_HOURGLASS = 4237, TIMELESS_HOURGLASS = 4236 },
    mobMod = { GIL_MAX = 2, GIL_BONUS = 4 },
    dynamis = {
        entryInfoEra = {
            [234] = { enabled = true, dynaZone = 186, csDyna = 201, csRegisterGlass = 200 },   -- Bastok Mines
            [243] = { enabled = true, dynaZone = 188, csDyna = 10012, csRegisterGlass = 10011 }, -- Ru'Lude Gardens
            [230] = { enabled = false, dynaZone = 185, csDyna = 685 },
        },
        hourglassTradeResult = { NEW = 1, REGISTERED = 2, INVALID = 3 },
        deathVarByMob = { [186] = { [17539156] = '[DYNA]KoDhoKilled', [17539295] = '[DYNA]GiPhaKilled', [17539074] = '[DYNA]ZeVhoKilled',
                                    [17539449] = '[DYNA]MegaBossKilled' } },
        spawnCheck = { [186] = {
            { requiredVars = { '[DYNA]KoDhoKilled', '[DYNA]GiPhaKilled', '[DYNA]ZeVhoKilled' }, spawn = { 17539449 }, spawnedVar = '[DYNA]MegaBossSpawned' },
            { requiredVars = { '[DYNA]MegaBossKilled' }, spawn = { 1, 2 }, spawnedVar = '[DYNA]Wave2Spawned' },
        } },
    },
}

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new() return { addOverride = function(_, target, fn) overrides[target] = fn end } end
    return true
end

-- the functions the module wraps: what Phoenix's own do, as far as the module can tell
local glassResult = xi.dynamis.hourglassTradeResult.REGISTERED
xi.dynamis.verifyTradeHourglass = function() return glassResult end
local base = { calls = {} }
local function record(name) return function(...) base.calls[#base.calls + 1] = { name, ... } end end
base['xi.dynamis.entryNpcOnTrade']          = record('trade')
base['xi.dynamis.entryNpcOnEventFinishEra'] = record('finish')
base['xi.dynamis.onSharedInitialize']       = function(mob) mob:setMobMod(xi.mobMod.GIL_BONUS, -100) end
base['xi.dynamis.cleanupDynamis']           = record('cleanup')
-- the three death handlers stop unless isKiller, like the real ones
for _, n in ipairs({ 'onMobDeath', 'onStatueDeath', 'onBossDeath' }) do
    base['xi.dynamis.' .. n] = function(mob, player, optParams)
        if not optParams.isKiller then return end
        base.calls[#base.calls + 1] = { n, mob, player, optParams }
        if n == 'onMobDeath' then xi.dynamis.onNMDeath(mob, player, optParams) end
    end
end
-- Phoenix's onNMDeath, cut down to what matters: the var, then the spawn checks
base['xi.dynamis.onNMDeath'] = function(mob, player, optParams)
    if not optParams.isKiller then return end
    local zone, var = mob:getZone(), xi.dynamis.deathVarByMob[mob:getZoneID()][mob:getID()]
    if not var then return end
    zone:setLocalVar(var, 1)
    for _, c in ipairs(xi.dynamis.spawnCheck[mob:getZoneID()]) do
        if zone:getLocalVar(c.spawnedVar) ~= 1 then
            local all = true
            for _, need in ipairs(c.requiredVars) do if zone:getLocalVar(need) ~= 1 then all = false end end
            if all then zone:setLocalVar(c.spawnedVar, 1) end
        end
    end
end

dofile(SERVER .. '/modules/custom/late/dynamis_offline.lua')

-- wire each override over its base, and xi.dynamis.<name> to the override (as the module system does)
for target, fn in pairs(overrides) do
    setfenv(fn, setmetatable({ super = base[target] }, { __index = _G }))
    xi.dynamis[target:match('([^.]+)$')] = fn
end
for _, t in ipairs({ 'entryNpcOnTrade', 'entryNpcOnEventFinishEra', 'onSharedInitialize', 'onMobDeath', 'onStatueDeath', 'onBossDeath',
                     'onNMDeath', 'cleanupDynamis' }) do
    check(overrides['xi.dynamis.' .. t] ~= nil, 'overrides xi.dynamis.' .. t)
end

local function player(zoneId) return { getZoneID = function() return zoneId end, getName = function() return 'Bukka' end } end
local function npc(zoneId) return { getZoneID = function() return zoneId end } end
local function trade(itemId, slots)
    return { getSlotCount = function() return slots or 1 end, getItemQty = function(_, id) return id == itemId and 1 or 0 end,
             getItem = function() return {} end }
end
local RES = '[DYNA]ReservationExpires_188'

-- 1. Bukk's Jeuno: registered at T, back at T+152 with 28 s left, the scene takes 34 s
zones[188].vars[RES] = NOW + 28
xi.dynamis.entryNpcOnTrade(player(243), npc(243), trade(xi.item.PERPETUAL_HOURGLASS))
check(base.calls[#base.calls][1] == 'trade', 'trade: Phoenix handler still runs')
check(zones[188].vars[RES] == NOW + 180, 'trade: accepted hourglass holds the reservation 180 s')
check(#printed == 1 and printed[1]:find('%[dynamis%] Bukka: hourglass accepted'), 'trade: one log line')
NOW = NOW + 34
xi.dynamis.entryNpcOnEventFinishEra(player(243), 10012, 0)
check(zones[188].vars[RES] == NOW - 34 + 180, 'ready: a longer hold is not made shorter')
check(base.calls[#base.calls][1] == 'finish', 'ready: Phoenix handler still runs')

zones[188].vars[RES] = NOW + 5
xi.dynamis.entryNpcOnEventFinishEra(player(243), 10012, 0)
check(zones[188].vars[RES] == NOW + 120, 'ready: 120 s for the zone to load')
zones[188].vars[RES] = NOW + 5
xi.dynamis.entryNpcOnEventFinishEra(player(243), 10012, 1)
check(zones[188].vars[RES] == NOW + 5, 'cancelled scene: nothing held')
xi.dynamis.entryNpcOnEventFinishEra(player(243), 10011, 0)
check(zones[188].vars[RES] == NOW + 5, 'another scene: nothing held')

-- not a reservation any more (somebody is inside: Phoenix sets it to 0) -> never touched
zones[188].vars[RES] = 0
xi.dynamis.entryNpcOnTrade(player(243), npc(243), trade(xi.item.PERPETUAL_HOURGLASS))
xi.dynamis.entryNpcOnEventFinishEra(player(243), 10012, 0)
check(zones[188].vars[RES] == 0, 'a run with players inside has no reservation to hold')

-- an hourglass of another run, a Timeless Hourglass, two items, a zone that is off
zones[188].vars[RES] = NOW + 5
glassResult = xi.dynamis.hourglassTradeResult.INVALID
xi.dynamis.entryNpcOnTrade(player(243), npc(243), trade(xi.item.PERPETUAL_HOURGLASS))
check(zones[188].vars[RES] == NOW + 5, 'an hourglass that is not this run\'s holds nothing')
glassResult = xi.dynamis.hourglassTradeResult.NEW
xi.dynamis.entryNpcOnTrade(player(243), npc(243), trade(xi.item.TIMELESS_HOURGLASS))
check(zones[188].vars[RES] == NOW + 5, 'a Timeless Hourglass holds nothing')
xi.dynamis.entryNpcOnTrade(player(243), npc(243), trade(xi.item.PERPETUAL_HOURGLASS, 2))
check(zones[188].vars[RES] == NOW + 5, 'two items in the trade hold nothing')
xi.dynamis.entryNpcOnTrade(player(230), npc(230), trade(xi.item.PERPETUAL_HOURGLASS))
check(true, 'a zone that is switched off does not error')
xi.dynamis.entryNpcOnTrade(player(243), npc(243), trade(xi.item.PERPETUAL_HOURGLASS))
check(zones[188].vars[RES] == NOW + 180, 'a new member\'s first entry (NEW) holds it too')

-- 2. gil
local mods = {}
xi.dynamis.onSharedInitialize({ setMobMod = function(_, k, v) mods[k] = v end })
check(mods[xi.mobMod.GIL_BONUS] == -100 and mods[xi.mobMod.GIL_MAX] == -1, 'Dynamis monsters get GIL_MAX -1 on top of Phoenix\'s GIL_BONUS -100')

-- 3 and 4. deaths
local function mob(id, name)
    local vars = {}
    return { getID = function() return id end, getZoneID = function() return 186 end, getZone = function() return zones[186] end,
             getName = function() return name end, getZoneName = function() return 'Dynamis-Bastok' end,
             getLocalVar = function(_, k) return vars[k] or 0 end, setLocalVar = function(_, k, v) vars[k] = v end }
end
local z = zones[186]
printed = {}
local owned     = { isKiller = true, noKiller = false }
local bystander = { isKiller = false, noKiller = false }
local nobody    = { isKiller = false, noKiller = true, isWeaponSkillKill = false }

xi.dynamis.onMobDeath(mob(17539156, 'KoDho_Cannonball'), {}, owned)
check(z.vars['[DYNA]KoDhoKilled'] == 1, 'an owned NM death counts, as before')
check(#printed == 1 and printed[1]:find('KoDho_Cannonball %(17539156%) died, %[DYNA%]KoDhoKilled = 1', 1)
      and printed[1]:find('MegaBossSpawned: waits for %[DYNA%]GiPhaKilled, %[DYNA%]ZeVhoKilled'), 'log: what the Mega Boss still waits for')

xi.dynamis.onMobDeath(mob(17539295, 'GiPha_Manameister'), {}, bystander)
check(z.vars['[DYNA]GiPhaKilled'] == nil, 'another party member\'s call (not the killer) still counts for nothing: the killer\'s call does')
check(#printed == 1, 'log: nothing for a bystander call')

xi.dynamis.onMobDeath(mob(17539295, 'GiPha_Manameister'), nil, nobody)
check(z.vars['[DYNA]GiPhaKilled'] == 1, 'a death nobody owns counts for the run')
check(nobody.isKiller == false and nobody.countedWithoutOwner == nil, 'the engine\'s own table is not changed')
check(printed[2] and printed[2]:find('died with no owner %(counted anyway%)'), 'log: says it had no owner')

xi.dynamis.onStatueDeath(mob(17539073, 'Adamantking_Effigy'), nil, nobody)
check(base.calls[#base.calls][1] == 'onStatueDeath' and base.calls[#base.calls][4].isKiller == true, 'an ownerless statue death reaches Phoenix\'s handler as a kill')
xi.dynamis.onBossDeath(mob(17539449, 'GuDha_Effigy'), nil, nobody)
check(base.calls[#base.calls][1] == 'onBossDeath' and base.calls[#base.calls][4].countedWithoutOwner == true, 'an ownerless boss death too')

-- (2026-12-18, Discord Birkin07) a boss-type NM that is not the area's Mega Boss does not leave the win ???: its death
-- goes the ordinary way (Phoenix's onBossDeath is what places the ???), once, and only on the killer's call
do
    local before = #base.calls
    local attest = mob(17326586, 'Dagourmarche')
    xi.dynamis.onBossDeath(attest, {}, bystander)
    check(#base.calls == before, 'an attestation NM: a bystander\'s call does nothing')
    xi.dynamis.onBossDeath(attest, {}, owned)
    check(#base.calls == before + 1 and base.calls[#base.calls][1] == 'onMobDeath',
        'an attestation NM\'s death is an ordinary NM death: the win ??? is not placed')
    xi.dynamis.onBossDeath(attest, {}, owned)
    check(#base.calls == before + 1, 'and it counts once')
    xi.dynamis.onBossDeath(mob(17326608, 'Angra_Mainyu'), {}, owned)
    check(base.calls[#base.calls][1] == 'onBossDeath', 'the Mega Boss still leaves the win ???')
    local sword = mob(17330500, 'Animated_Longsword')
    xi.dynamis.onBossDeath(sword, nil, nobody)
    check(base.calls[#base.calls][1] == 'onMobDeath' and base.calls[#base.calls][4].countedWithoutOwner == true,
        'an Animated weapon nobody owns still counts for the run, without the ???')
end

xi.dynamis.onMobDeath(mob(17539074, 'ZeVho_Fallsplitter'), {}, owned)
check(z.vars['[DYNA]MegaBossSpawned'] == 1, 'third NM: the Mega Boss spawn fires')
check(printed[#printed]:find('MegaBossSpawned: spawned now') and printed[#printed]:find('Wave2Spawned: waits for %[DYNA%]MegaBossKilled'), 'log: the spawn and what comes next')

local n = #printed
xi.dynamis.onMobDeath(mob(17539999, 'Vanguard_Mason'), {}, owned)
check(#printed == n, 'log: an ordinary monster prints nothing')

xi.dynamis.cleanupDynamis(z)
check(base.calls[#base.calls][1] == 'cleanup' and printed[#printed]:find('zone 186: the run is cleaned up'), 'cleanup: one line, Phoenix cleanup still runs')

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
