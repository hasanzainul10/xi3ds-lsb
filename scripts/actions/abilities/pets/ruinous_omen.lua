-----------------------------------
-- Ruinous Omen
-- Family: Avatar (Diabolos)
-- Description: Takes a random share of the HP of the enemies within area of effect. It can never defeat them.
-- Note: Diabolos's Astral Flow. Takes all the summoner's MP.
-- https://wiki.ffo.jp/html/4043.html (some tenths of their HP, over 1000 HP is possible, cannot defeat an enemy, very little on HNMs)
-- https://www.bg-wiki.com/ffxi/Ruinous_Omen (random share, much less on notorious monsters, magic attack and resists count)
-- TODO: No source gives the exact shares. The ranges below are an estimate from those descriptions. The low share for notorious
-- monsters follows the note in mobskills/ruinous_omen.lua (about 2 % for a player's Diabolos).
-----------------------------------
---@type TAbilityPet
local abilityObject = {}

local shareNormal    = { 10, 50 } -- % of the enemy's HP now
local shareNotorious = { 1, 2 }

abilityObject.onAbilityCheck = function(player, target, ability)
    return xi.job_utils.summoner.canUseBloodPact(player, player:getPet(), target, ability)
end

abilityObject.onPetAbility = function(target, pet, petskill, summoner, action)
    xi.job_utils.summoner.onUseBloodPact(target, pet, petskill, summoner, action)

    local params = {}

    params.baseDamage     = pet:getMainLvl() + 2
    params.fTP            = { 9.0, 9.0, 9.0 }
    params.element        = xi.element.DARK
    params.attackType     = xi.attackType.MAGICAL
    params.damageType     = xi.damageType.DARK
    params.shadowBehavior = xi.mobskills.shadowBehavior.WIPE_SHADOWS
    params.skipStoneskin  = true -- Comes off the share below, not off this hit.
    params.canMagicBurst  = true
    params.primaryMessage = xi.msg.basic.USES_JA_TAKE_DAMAGE

    -- The magic hit decides whether it lands at all (nullified and absorbed hits keep their result), the share how much it takes.
    local info = xi.mobskills.mobMagicalMove(pet, target, petskill, action, params)

    if info.hitsLanded > 0 and info.damage > 0 then
        local range  = target:isNM() and shareNotorious or shareNormal
        local resist = xi.combat.magicHitRate.calculateResistRate(pet, target, { magicalElement = xi.element.DARK, actorStat = xi.mod.INT })
        local attack = xi.spells.damage.calculateMagicBonusDiff(pet, target, 0, 0, xi.element.DARK, 0)
        local share  = math.min(math.randomInt(range[1], range[2]) * resist * attack, range[2])
        local taken  = math.floor(target:getHP() * share / 100)

        taken       = utils.handleStoneskin(target, taken, info.attackType)
        info.damage = utils.clamp(taken, 0, math.max(0, target:getHP() - 1))
    end

    if xi.mobskills.processDamage(pet, target, petskill, action, info) then
        target:takeDamage(info.damage, pet, info.attackType, info.damageType)
    end

    summoner:setMP(0)

    return info.damage
end

return abilityObject
