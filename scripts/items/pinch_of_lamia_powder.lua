-----------------------------------
-- ID: 6701
-- Item: Pinch of Lamia Powder
-- Retail: turns whoever uses it into a lamia (retail New Year 2025's Year of the Snake tokens; also from Goblin Boxes).
-- XI: Forever Offline (New Year phase 6, new_year_extras.lua): a costume for an hour, like the other costume items.
-- The model (1655, from the server's own a lamia mobs) and the length are our guess.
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
    target:addStatusEffect(xi.effect.COSTUME, { power = 1655, duration = 3600, origin = user })
end

return itemObject
