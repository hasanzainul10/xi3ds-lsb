-----------------------------------
-- Area: Halvung
--  NPC: Cast Bronze Hatch, and the Decorative Bronze Gate at 300, -400
-- A cell for the prisoners of Besieged, and the battle for the Candescence
-----------------------------------
require('scripts/globals/candescence')
require('scripts/globals/siege')
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrade = function(player, npc, trade)
    if npc:getXPos() < 0 then
        xi.siege.prisoners.onDoorTrade(player, npc, trade)
    end
end

entity.onTrigger = function(player, npc)
    if npc:getXPos() > 0 then
        xi.candescence.doorTrigger(player, npc)
        return
    end

    xi.siege.prisoners.onDoorTrigger(player, npc)
end

return entity
