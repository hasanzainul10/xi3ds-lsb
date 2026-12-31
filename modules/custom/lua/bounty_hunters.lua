-----------------------------------
-- Goblin Bounty Hunters on or off (XI: Forever Offline)
--
-- The Goblin Bounty Hunters run fixed routes along the coasts of Valkurm Dunes, Buburimu Peninsula, Qufim Island,
-- Batallia Downs, Sauromugue Champaign and through Korroloka Tunnel (scripts/globals/goblin_bounty_hunter.lua). Some
-- players like them, others find they spoil the classic feel of those zones. This lets each world choose.
--
-- !bountyhunters off   every hunter in the six zones goes at once and none respawns; a hunter in a fight finishes it
--                      first and goes when it patrols again (despawning it mid-fight would cancel the fight)
-- !bountyhunters on    they come back to their routes
-- !bountyhunters       says which it is
--
-- The choice is saved (server variable XIFO_BOUNTY_HUNTERS_OFF), so it holds over restarts and updates. It is one
-- choice for the whole world: a monster is shared, so it cannot be hidden from one player only. Default: on (no change).
-- The launcher has the same switch (Rules > Notorious monsters; settings main.BOUNTY_HUNTERS, 1 = on). The last change
-- wins: a server start follows the launcher's switch only when it differs from the start before (server variable
-- XIFO_BOUNTY_HUNTERS_SWITCH remembers it), so a choice made with the command is not undone by the next start.
-- Nothing depends on the hunters: their drops (Goblin Helm, Goblin Mail) come from many other goblins, and Windurst
-- mission 2-2 counts any of about 20 Buburimu monsters.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/goblin_bounty_hunter')
-----------------------------------
local m = Module:new('bounty_hunters')

local offVar       = 'XIFO_BOUNTY_HUNTERS_OFF'
local switchVar    = 'XIFO_BOUNTY_HUNTERS_SWITCH' -- the launcher's switch at the last start: 0 = never seen, 1 = off, 2 = on
local hunterName   = 'Goblin_Bounty_Hunter'
local huntersZones =
{
    [xi.zone.VALKURM_DUNES]        = 'Valkurm_Dunes',
    [xi.zone.BUBURIMU_PENINSULA]   = 'Buburimu_Peninsula',
    [xi.zone.QUFIM_ISLAND]         = 'Qufim_Island',
    [xi.zone.BATALLIA_DOWNS]       = 'Batallia_Downs',
    [xi.zone.SAUROMUGUE_CHAMPAIGN] = 'Sauromugue_Champaign',
    [xi.zone.KORROLOKA_TUNNEL]     = 'Korroloka_Tunnel',
}

xi = xi or {}
xi.bountyHunters = xi.bountyHunters or {}
local bounty = xi.bountyHunters

-- (read once from the database, then kept here; the command writes both)
local off = nil

-- the launcher's switch, when it was moved since the last start: it becomes the saved choice. The first time it is seen
-- only "off" counts: "on" is just its default then, and must not undo a !bountyhunters off from before the switch existed.
local function followLauncher()
    local setting = xi.settings and xi.settings.main and xi.settings.main.BOUNTY_HUNTERS
    if setting == nil then
        return
    end

    local seen = setting == 0 and 1 or 2
    local last = GetServerVariable(switchVar)
    if seen == last then
        return
    end

    if last ~= 0 or seen == 1 then
        SetServerVariable(offVar, seen == 1 and 1 or 0)
    end

    SetServerVariable(switchVar, seen)
end

function bounty.isOff()
    if off == nil then
        followLauncher()
        off = GetServerVariable(offVar) == 1
    end

    return off
end

-- one hunter by the current choice: off = no respawn, and gone unless it is fighting (it goes when it patrols again);
-- on = respawns again, and back now if it is not out. Returns 1 when it went or came, else 0.
function bounty.applyMob(mob)
    if bounty.isOff() then
        DisallowRespawn(mob:getID(), true)
        if mob:isSpawned() and not mob:isEngaged() then
            DespawnMob(mob:getID())
            return 1
        end

        return 0
    end

    DisallowRespawn(mob:getID(), false)
    if not mob:isSpawned() then
        SpawnMob(mob:getID())
        return 1
    end

    return 0
end

-- every hunter of one zone by the current choice; returns how many went or came, and how many stay for a fight (off)
function bounty.applyZone(zoneId)
    local zone = GetZone(zoneId)
    if zone == nil then
        return 0, 0
    end

    local changed, fighting = 0, 0
    for _, mob in pairs(zone:getMobs()) do
        if mob:getName() == hunterName then
            changed = changed + bounty.applyMob(mob)
            if bounty.isOff() and mob:isSpawned() and mob:isEngaged() then
                fighting = fighting + 1
            end
        end
    end

    return changed, fighting
end

function bounty.set(isOff)
    off = isOff
    SetServerVariable(offVar, isOff and 1 or 0)
    local changed, fighting = 0, 0
    for zoneId in pairs(huntersZones) do
        local zoneChanged, zoneFighting = bounty.applyZone(zoneId)
        changed  = changed + zoneChanged
        fighting = fighting + zoneFighting
    end

    return changed, fighting
end

xi.module.registerCommand('bountyhunters', {
    cmdprops  = { permission = 0, parameters = 's' },
    onTrigger = function(player, word)
        local channel = xi.msg.channel.SYSTEM_3
        word = string.lower(word or '')
        if word == 'off' then
            local gone, fighting = bounty.set(true)
            if fighting > 0 then
                player:printToPlayer(string.format('Goblin Bounty Hunters: off (%d removed; %d in a fight, gone when the fight ends). Saved.', gone, fighting), channel)
            else
                player:printToPlayer(string.format('Goblin Bounty Hunters: off (%d removed). Saved.', gone), channel)
            end
        elseif word == 'on' then
            local back = bounty.set(false)
            player:printToPlayer(string.format('Goblin Bounty Hunters: on (%d back on their routes). Saved.', back), channel)
        else
            player:printToPlayer(string.format('Goblin Bounty Hunters are %s. Usage: !bountyhunters on | off', bounty.isOff() and 'off' or 'on'), channel)
        end
    end,
})

-- the zones start with their hunters already out: with the choice off they go before anyone is there to see them
for zoneId, zoneName in pairs(huntersZones) do
    m:addOverride(string.format('xi.zones.%s.Zone.onInitialize', zoneName), function(zone)
        super(zone)
        if bounty.isOff() then
            bounty.applyZone(zoneId)
        end
    end)
end

-- every hunter of the six zones patrols through here (its roam, and after a fight): with the choice off it goes instead
m:addOverride('xi.goblinBountyHunter.patrol', function(mob, route, spin)
    if bounty.isOff() then
        bounty.applyMob(mob)
        return
    end

    super(mob, route, spin)
end)

-- (a hunter that spawns anyway, from a respawn timer set before the choice: no respawn after it; it goes when it patrols)
m:addOverride('xi.goblinBountyHunter.onMobSpawn', function(mob)
    super(mob)
    if bounty.isOff() then
        DisallowRespawn(mob:getID(), true)
    end
end)

return m
