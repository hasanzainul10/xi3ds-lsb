-----------------------------------
-- ID: 6702
-- Item: Peiste Concoction
-- Retail: turns whoever uses it into a peiste (retail New Year 2025's Year of the Snake tokens; also from Goblin Boxes).
-- XI: Forever Offline (New Year phase 6, new_year_extras.lua): a costume for an hour, like the other costume items.
-- The model (2015, from the server's own a peiste mobs) and the length are our guess.
-----------------------------------
---@type TItem
local itemObject = {}

itemObject.onItemCheck = function(target, item, caster)
    if not target:canUseMisc(xi.zoneMisc.COSTUME) then
        return xi.msg.basic.CANT_BE_USED_IN_AREA
    end

    return 0
end

itemObject.onItemUse = function(target, user)
    target:addStatusEffect(xi.effect.COSTUME, { power = 2015, duration = 3600, origin = user })
end

return itemObject
