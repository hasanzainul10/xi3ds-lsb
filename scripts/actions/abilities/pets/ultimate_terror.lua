-----------------------------------
-- Ultimate Terror
-- Family: Avatar (Diabolos)
-- Description: Absorbs attributes of the enemies within area of effect: 0 to 7 of them at random for each enemy, 21 points
-- each, added to Diabolos. They fade over about a minute (1 point per 3 seconds).
-- https://www.bg-wiki.com/ffxi/Ultimate_Terror (0-7 per enemy, 21 points, decays, added to Diabolos)
-- https://horizonffxi.wiki/Ultimate_Terror (all or nothing when resisted; what several enemies lose is added up)
-- https://wiki.ffo.jp/html/4110.html (45 to 90 seconds)
-----------------------------------
---@type TAbilityPet
local abilityObject = {}

local power    = 21
local duration = 90 -- at a half resist 45

-- { what the enemy loses, what Diabolos gains }
local attributes =
{
    { xi.effect.STR_DOWN, xi.effect.STR_BOOST },
    { xi.effect.DEX_DOWN, xi.effect.DEX_BOOST },
    { xi.effect.VIT_DOWN, xi.effect.VIT_BOOST },
    { xi.effect.AGI_DOWN, xi.effect.AGI_BOOST },
    { xi.effect.INT_DOWN, xi.effect.INT_BOOST },
    { xi.effect.MND_DOWN, xi.effect.MND_BOOST },
    { xi.effect.CHR_DOWN, xi.effect.CHR_BOOST },
}

abilityObject.onAbilityCheck = function(player, target, ability)
    return xi.job_utils.summoner.canUseBloodPact(player, player:getPet(), target, ability)
end

abilityObject.onPetAbility = function(target, pet, petskill, summoner, action)
    xi.job_utils.summoner.onUseBloodPact(target, pet, petskill, summoner, action)

    -- One resist check for the whole pact.
    local params =
    {
        magicalElement = xi.element.DARK,
        actorStat      = xi.mod.INT,
        bonusMacc      = xi.summon.getSummoningSkillOverCap(pet),
    }

    local resistRate = xi.combat.magicHitRate.calculateResistRate(pet, target, params)
    if resistRate < 0.5 then
        petskill:setMsg(xi.msg.basic.JA_MISS_2) -- resist message

        return 0
    end

    local lasts    = math.floor(duration * resistRate)
    local wanted   = math.randomInt(0, #attributes)
    local shuffled = utils.shuffle(attributes)
    local drained  = 0

    for i = 1, wanted do
        local down  = shuffled[i][1]
        local boost = shuffled[i][2]

        if
            target:canGainStatusEffect(down, power) and
            not xi.data.statusEffect.isTargetImmune(target, down, xi.element.DARK) and
            not xi.data.statusEffect.isTargetResistant(pet, target, down) and
            not xi.data.statusEffect.isEffectNullified(target, down, 0) and
            target:addStatusEffect(down, { power = power, duration = lasts, origin = pet, tick = 3 })
        then
            drained = drained + 1

            -- What several enemies lose is added up.
            local own   = pet:getStatusEffect(boost)
            local total = power + (own and own:getPower() or 0)
            pet:delStatusEffectSilent(boost)
            pet:addStatusEffect(boost, { power = total, duration = lasts, origin = pet, tick = 3 })
        end
    end

    if drained > 0 then
        petskill:setMsg(xi.msg.basic.ACTOR_USES_ABILITY_NUMBER_TARGET_ATTRIBUTES_DRAINED)
    else
        petskill:setMsg(xi.msg.basic.JA_NO_EFFECT_2)
    end

    return drained
end

return abilityObject
