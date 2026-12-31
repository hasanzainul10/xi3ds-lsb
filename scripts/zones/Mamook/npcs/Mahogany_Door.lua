-----------------------------------
-- Area: Mamook
--  NPC: Mahogany Door
-- Two of them: the way to the Jade Sepulcher (-300, -360), and the battle for the Candescence (200, 140)
-----------------------------------
require('scripts/globals/candescence')
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrigger = function(player, npc)
    if npc:getXPos() > 0 then
        xi.candescence.doorTrigger(player, npc)
    else
        player:startEvent(220)
    end
end

entity.onEventFinish = function(player, csid, option, npc)
    if
        csid == 220 and
        option == 1
    then
        player:setPos(260.033, 8.512, -236.031, 192, xi.zone.JADE_SEPULCHER)
    end
end

return entity
