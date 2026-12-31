-----------------------------------
-- Ranyxia's Besieged. Keep the other world, player and kill hooks in the chain.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/siege')

local m = Module:new('besieged')

m:addOverride('xi.server.onTimeServerTick', function()
    super()
    xi.siege.clock()
end)

m:addOverride('xi.mob.onMobDeathEx', function(mob, player, isKiller, isWeaponSkillKill)
    super(mob, player, isKiller, isWeaponSkillKill)
    xi.siege.onMobDeathEx(mob)
    xi.candescence.onBeastmanDeath(mob, player)
end)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    xi.candescence.removeKeyItems(player)
    super(player, firstLogin, zoning)
end)

m:addOverride('xi.besieged.getAstralCandescence', function()
    return xi.candescence.getHolder() == xi.besieged.stronghold.AL_ZAHBI and 1 or 0
end)

return m
