-----------------------------------
-- The December client has the normal Survival Guide event in Ru'Lude Gardens.
-----------------------------------
describe('RuLude Survival Guide', function()
    it('opens the standard travel window for a registered guide', function()
        xi.test.world:setSetting('main.ENABLE_SURVIVAL_GUIDE', 1)

        local player   = xi.test.world:spawnPlayer({ zone = xi.zone.RULUDE_GARDENS })
        local survival = require('scripts/globals/teleports/survival_guide_map')
        local guide    = survival.survivalGuides[survival.zoneIdToGuideIdMap[xi.zone.RULUDE_GARDENS]]
        local gil      = player:getGil()

        player:addTeleport(xi.teleport.type.SURVIVAL, guide.groupIndex - 1, guide.group - 1)
        player.entities:gotoAndTrigger('Survival_Guide', { eventId = 8500, finishOption = 0 })

        assert(player:getGil() == gil)
        assert(player:getZoneID() == xi.zone.RULUDE_GARDENS)
    end)
end)
