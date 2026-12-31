-----------------------------------
-- Ability: Addendum: White
-- Allows access to additional White Magic spells while using Light Arts.
-- Obtained: Scholar Level 10
-- Recast Time: Stratagem Charge
-- Duration: 2 hours
--
-- Level   |Charges |Recharge Time per Charge
-- -----   -------- ---------------
-- 10      |1       |4:00 minutes
-- 30      |2       |2:00 minutes
-- 50      |3       |1:20 minutes
-- 70      |4       |1:00 minute
-- 90      |5       |48 seconds
-----------------------------------
---@type TAbility
local abilityObject = {}

abilityObject.onAbilityCheck = function(player, target, ability)
    if player:hasStatusEffect(xi.effect.ADDENDUM_WHITE) then
        return xi.msg.basic.EFFECT_ALREADY_ACTIVE, 0
    end

    return 0, 0
end

abilityObject.onUseAbility = function(player, target, ability)
    player:delStatusEffectSilent(xi.effect.DARK_ARTS)
    player:delStatusEffectSilent(xi.effect.ADDENDUM_BLACK)
    player:delStatusEffectSilent(xi.effect.LIGHT_ARTS)

    local effectbonus = player:getMod(xi.mod.LIGHT_ARTS_EFFECT)
    local regenbonus  = 0

    if player:getMainJob() == xi.job.SCH and player:getMainLvl() >= 20 then
        -- XI: Forever Offline (2026-12-25, optional jobs): 1 per ten levels with main.ENABLE_SCH_DNC, as in light_arts.lua
        local mainSettings = xi.settings.main
        local perTen       = (mainSettings.ENABLE_SCH_DNC == 1 or mainSettings.ENABLE_SCH_DNC == true) and 1 or 3
        regenbonus = perTen * math.floor((player:getMainLvl() - 10) / 10)
    end

    player:addStatusEffect(xi.effect.ADDENDUM_WHITE, { power = effectbonus, duration = 7200, origin = player, subPower = regenbonus, silent = true })

    return xi.effect.ADDENDUM_WHITE
end

return abilityObject
