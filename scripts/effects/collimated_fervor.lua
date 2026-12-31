-----------------------------------
-- xi.effect.COLLIMATED_FERVOR
-----------------------------------
---@type TEffect
local effectObject = {}

-- XI: Forever Offline (2026-12-26, optional jobs) Primeval Zeal: the sub power is the faster casting of elemental
-- magic, in percent (geomancer.lua collimatedFervor)
effectObject.onEffectGain = function(target, effect)
    if effect:getSubPower() > 0 then
        target:addMod(xi.mod.ELEMENTAL_CELERITY, effect:getSubPower())
    end
end

effectObject.onEffectTick = function(target, effect)
end

effectObject.onEffectLose = function(target, effect)
    if effect:getSubPower() > 0 then
        target:delMod(xi.mod.ELEMENTAL_CELERITY, effect:getSubPower())
    end
end

return effectObject
