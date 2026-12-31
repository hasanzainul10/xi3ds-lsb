-----------------------------------
-- func: candescence
-- desc: Shows who has the Astral Candescence, or hands it over. To try the battles without losing a Besieged.
-----------------------------------
require('scripts/globals/candescence')
-----------------------------------
---@type TCommand
local commandObj = {}

commandObj.cmdprops =
{
    permission = 1,
    parameters = 's'
}

local names =
{
    alzahbi  = xi.besieged.stronghold.AL_ZAHBI,
    mamook   = xi.besieged.stronghold.MAMOOK,
    halvung  = xi.besieged.stronghold.HALVUNG,
    arrapago = xi.besieged.stronghold.ARRAPAGO,
}

commandObj.onTrigger = function(player, name)
    local holder = name and names[string.lower(name)]
    if holder then
        if not xi.besieged.isOn() then
            player:printToPlayer('Besieged is switched off in this world (launcher: RULES > Content & quests > Besieged).')
            return
        end

        if xi.coop and xi.coop.isGuest and xi.coop.isGuest(player) then
            player:printToPlayer('Only the host may move the Astral Candescence.')
            return
        end

        if (xi.siege and xi.siege.battle) or xi.candescence.activeBattle then
            player:printToPlayer('Wait for the battle to end before moving the Astral Candescence.')
            return
        end

        xi.candescence.setHolder(holder)
    elseif name then
        player:printToPlayer('!candescence (mamook / halvung / arrapago / alzahbi)')
        return
    end

    for shown, value in pairs(names) do
        if value == xi.candescence.getHolder() then
            player:printToPlayer(string.format('The Astral Candescence is in %s.', shown))
        end
    end

    -- In Al Zahbi the army's scene plays
    if
        holder and
        holder ~= xi.besieged.stronghold.AL_ZAHBI and
        player:getZoneID() == xi.zone.AL_ZAHBI
    then
        xi.besieged.startSiegeEvent(player, { stronghold = holder, outcome = xi.besieged.outcome.LOSS })
    end
end

return commandObj
