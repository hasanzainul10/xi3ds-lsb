-----------------------------------
-- Area: Arrapago Reef
--  NPC: Tidal Gate
-- The battle for the Candescence
-----------------------------------
require('scripts/globals/candescence')
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrigger = function(player, npc)
    xi.candescence.doorTrigger(player, npc)
end

return entity
