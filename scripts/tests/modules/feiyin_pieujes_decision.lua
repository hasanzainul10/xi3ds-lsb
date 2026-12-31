-----------------------------------
-- The era bell trade point and Altedour must move together.
-----------------------------------
describe("Pieuje's Decision in Fei'Yin", function()
    it('lands inside the entrance after the arrival scene, once', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.BEAUCEDINE_GLACIER, job = xi.job.WHM, level = 60 })
        player:addQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.PIEUJES_DECISION)
        local entry = { x = -180.003, y = -25.671, z = -196.945 }
        player:gotoZone(xi.zone.FEIYIN, entry)
        player.events:expect({ eventId = 19, finishOption = 0 })
        assert(player:getCharVar('pieujesDecisionCS') == 1)
        assert(math.abs(player:getZPos() + 187) < 0.1, 'Expected the normal interior start')

        player:gotoZone(xi.zone.BEAUCEDINE_GLACIER)
        player:gotoZone(xi.zone.FEIYIN, entry)
        player.events:expectNotInEvent()
        assert(math.abs(player:getZPos() - entry.z) < 0.1, 'Ordinary re-entry moved the player')
    end)

    it('spawns Altedour next to the Tavnazia Bell trade point', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.FEIYIN, job = xi.job.WHM, level = 60 })
        local qm     = player.entities:get('qm1')
        local mob    = player.entities:get(zones[xi.zone.FEIYIN].mob.ALTEDOUR_I_TAVNAZIA)
        local spawn  = mob:getSpawnPos()
        local dx     = spawn.x - qm:getXPos()
        local dy     = spawn.y - qm:getYPos()
        local dz     = spawn.z - qm:getZPos()

        assert(dx * dx + dy * dy + dz * dz < 4, 'Altedour and the trade point use different FeiYin layouts')
        player:addQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.PIEUJES_DECISION)
        player:addItem(xi.item.TAVNAZIA_BELL)
        player.actions:tradeNpc('qm1', { xi.item.TAVNAZIA_BELL })
        mob.assert:isSpawned()
        assert(not player:hasItem(xi.item.TAVNAZIA_BELL), 'the accepted bell must be consumed')
        mob:despawn()
    end)
end)
