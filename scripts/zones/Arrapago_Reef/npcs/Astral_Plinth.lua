-----------------------------------
-- Area: Arrapago Reef
--  NPC: Astral Plinth
-----------------------------------
require('scripts/globals/candescence')
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrigger = function(player, npc)
    xi.candescence.plinthTrigger(player, npc)
end

return entity
