-----------------------------------
-- Mamook, the Mahogany Door before the battlefield entrance
-----------------------------------
---@type TNpcEntity
local entity = {}

entity.onTrigger = function(player, npc)
    if npc:getAnimation() == xi.animation.CLOSE_DOOR then
        npc:openDoor(15)
    end
end

return entity
