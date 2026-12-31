-----------------------------------
-- ID: 4176, 4177, 4178
-- Item: New Year's Gift
-- Retail: the "Happy New Year!" gift gives Fishing Support when used (the other languages' gifts were not recorded).
-- XI: Forever Offline (New Year phase 6, new_year_extras.lua): every gift gives a small fishing image support for an
-- hour. The strength and length are our guess.
-----------------------------------
---@type TItem
local itemObject = {}

itemObject.onItemCheck = function(target, item, caster)
    if target:hasStatusEffect(xi.effect.FISHING_IMAGERY) then
        return xi.msg.basic.ITEM_UNABLE_TO_USE
    end

    return 0
end

itemObject.onItemUse = function(target, user)
    target:addStatusEffect(xi.effect.FISHING_IMAGERY, { power = 1, duration = 60 * 60, origin = user })
end

return itemObject
