-----------------------------------
-- Area: Halvung
--  NPC: Cast Bronze Hatch
-- A cell for the prisoners of Besieged
-----------------------------------
require('scripts/globals/siege')
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrade = function(player, npc, trade)
    xi.siege.prisoners.onDoorTrade(player, npc, trade)
end

entity.onTrigger = function(player, npc)
    xi.siege.prisoners.onDoorTrigger(player, npc)
end

return entity
