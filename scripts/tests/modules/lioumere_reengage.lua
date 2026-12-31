-----------------------------------
-- A popped antlion only uses Pit Ambush on the first engagement.
-----------------------------------
describe('Lioumere return to Loose Sand', function()
    it('moves after returning home without starting a second Pit Ambush', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.ATTOHWA_CHASM, level = 75 })
        local mob = SpawnMob(zones[xi.zone.ATTOHWA_CHASM].mob.LIOUMERE)
        local script = xi.zones.Attohwa_Chasm.mobs.Lioumere
        p:setUnkillable(true)
        p:setPos(474, 20, 41, 0)
        mob:updateEnmity(p)
        for _ = 1, 120 do
            xi.test.world:tick()
        end

        assert(mob:getLocalVar('[Ambush]Done') == 1, 'initial ambush did not finish')
        assert(mob:getMobMod(xi.mobMod.NO_MOVE) == 0)
        assert(mob:getLocalVar('pathingHome') == 0)
        mob:setPos(469, 20, 42, 0)
        mob:setHP(mob:getMaxHP() - 50)
        script.onMobWeaponSkill(mob, p, { getID = function() return xi.mobSkill.PIT_AMBUSH_1 end })
        assert(mob:getLocalVar('pathingHome') == 0)
        script.onMobWeaponSkill(mob, p, { getID = function() return xi.mobSkill.MANDIBULAR_BITE_1 end })
        assert(mob:getLocalVar('pathingHome') == 1)
        assert(mob:getHP() < mob:getMaxHP())
        mob:setPos(478.8, 20, 41.7, 0)
        script.onMobRoam(mob)
        assert(mob:getHP() == mob:getMaxHP() and mob:getLocalVar('pathingHome') == 0)
        assert(mob:getMobMod(xi.mobMod.NO_MOVE) == 1)
        mob:updateEnmity(p)
        for _ = 1, 10 do
            xi.test.world:tick()
        end

        assert(mob:isEngaged(), 'second pull did not engage')
        assert(mob:getLocalVar('[Ambush]Done') == 1)
        assert(mob:getMobMod(xi.mobMod.NO_MOVE) == 0, 'Lioumere is still rooted at home')
    end)
end)
