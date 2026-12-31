-----------------------------------
-- Arrapago_Reef, Astral Candescence approach
-----------------------------------
require('scripts/globals/candescence')
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrigger = function(player, npc)
    xi.candescence.gateTrigger(player, npc, player:getZPos() < npc:getZPos())
end

entity.onEventFinish = function(player, csid, option, npc)
    xi.candescence.gateFinish(player, csid, option)
end

return entity
