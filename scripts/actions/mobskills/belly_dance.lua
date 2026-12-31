-----------------------------------
-- Belly Dance
--
-- Description: Charms all targets in an area of effect, that are facing the Lamia.
-- Type: Enfeebling
-- Utsusemi/Blink absorb: Ignores shadows
-- Range: 12' radial
-- Notes: Used only by Lamia NM's, particularly in Besieged.
-----------------------------------
---@type TMobSkill
local mobskillObject = {}

mobskillObject.onMobSkillCheck = function(target, mob, skill)
    return 0
end

mobskillObject.onMobWeaponSkill = function(mob, target, skill, action)
    local power = 0

    if not target:isPC() or not target:isFacing(mob) then
        skill:setMsg(xi.msg.basic.SKILL_MISS)
        return xi.effect.CHARM_I
    end

    -- In a solo Lamia Reprisal, charm sends every alter ego away, and nobody is left to go on fighting.
    -- Alone in a battlefield it only takes the TP, which charm does as well. Turning away helps as ever.
    local battlefield = mob:getBattlefield()
    if battlefield and battlefield:getPlayerCount() == 1 and battlefield:getID() == 2813 then
        skill:setMsg(target:getTP() > 0 and xi.msg.basic.TP_REDUCED or xi.msg.basic.SKILL_NO_EFFECT)
        target:setTP(0)

        return 0
    end

    local msg = xi.mobskills.mobStatusEffectMove(mob, target, xi.effect.CHARM_I, power, 3, 45)
    if msg == xi.msg.basic.SKILL_ENFEEB_IS then
        mob:charm(target)
    end

    skill:setMsg(msg)

    return xi.effect.CHARM_I
end

return mobskillObject
