-----------------------------------
-- Named relic WS versus a one-entry preference on a level 75 character.
-----------------------------------
describe('Bravura and the preferred list', function()
    it('uses named Metatron Torment with just Raging Rush preferred on WAR75/SAM37', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75 })
        player:changesJob(xi.job.SAM)
        player:setsLevel(37)
        player:setUnkillable(true)
        player:setSkillLevel(xi.skill.GREAT_AXE, 2760)
        player:addItem(xi.item.BRAVURA_75)
        player:equipItem(xi.item.BRAVURA_75, nil, xi.slot.MAIN)
        assert(player:getEquipID(xi.slot.MAIN) == xi.item.BRAVURA_75, 'Bravura missing')
        assert(player:getMainLvl() == 75 and player:getSubJob() == xi.job.SAM and player:getSubLvl() == 37)
        local mob = player.entities:moveTo('Orcish_Grappler')
        mob:respawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        xi.test.world:skipTime(5)
        xi.test.world:tick()
        player:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        player:lookAt(mob:getPos())
        player:setGambitsEnabled(true)
        player:removeAllGambits()
        local ids = {}
        player:addListener('WEAPONSKILL_USE', 'TEST_NAMED_BRAVURA', function(_, _, skill)
            table.insert(ids, skill:getID())
        end)

        assert(SquadPreferWeaponSkills(player, { xi.weaponskill.RAGING_RUSH }) == 1, 'Raging Rush unavailable')
        player:addGambit(ai.t.SELF, { ai.c.TP_GTE, 1000 }, { ai.r.WS, ai.s.SPECIFIC, xi.weaponskill.METATRON_TORMENT })
        player:setTP(3000)
        mob:updateClaim(player)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        for _ = 1, 10 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        local report = player:getGambitReports()[1] or {}
        player:removeListener('TEST_NAMED_BRAVURA')
        player:setGambitsEnabled(false)
        assert(ids[1] == xi.weaponskill.METATRON_TORMENT, string.format('saw [%s], reason %s, detail %s, TP %s, engaged %s',
            table.concat(ids, ','), tostring(report.reason), tostring(report.detail), tostring(player:getTP()), tostring(player:isEngaged())))
    end)
end)
