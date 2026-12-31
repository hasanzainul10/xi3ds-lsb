-----------------------------------
-- ID: 25645
-- Kupo Masque
-- Gluttony doubles the time left on the current meal once.
-- https://ff14.ffo.jp/html/35177.html
-----------------------------------
---@type TItem
local itemObject = {}

itemObject.onItemCheck = function(target, item, caster)
    return 0
end

itemObject.onItemUse = function(target)
    local food      = target:getStatusEffect(xi.effect.FOOD)
    local remaining = food and food:getTimeRemaining() or 0

    if not food or remaining == 0 or food:getSubPower() ~= 0 then
        target:messageBasic(xi.msg.basic.NO_EFFECT)
        return
    end

    -- Keep the original start time and save the marker on this meal across zone changes.
    food:setDuration(food:getDuration() + remaining)
    food:setSubPower(1)
    target:messageBasic(xi.msg.basic.STATUS_EFFECT_DURATION_HAS_BEEN_EXTENDED, xi.effect.FOOD)
end

return itemObject
