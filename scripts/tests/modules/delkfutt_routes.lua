-----------------------------------
-- The Cermet Door shortcut is a zone transfer. The elevator itself uses client event 6.
-----------------------------------
describe('Delkfutt shortcut and elevator routes', function()
    local function landed(player, zone, x, z)
        for _ = 1, 8 do
            if player:getZoneID() == zone and not player:isPendingZone() then
                break
            end

            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(player:getZoneID() == zone, 'unexpected destination zone')
        assert(math.abs(player:getXPos() - x) < 0.1, 'unexpected destination X')
        assert(math.abs(player:getYPos() - 16) < 0.1, 'unexpected destination floor')
        assert(math.abs(player:getZPos() - z) < 0.1, 'unexpected destination Z')
    end

    it('uses the paired shortcut doors only on confirmation', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.LOWER_DELKFUTTS_TOWER })
        player:addMission(xi.mission.log_id.COP, xi.mission.id.cop.THE_RITES_OF_LIFE)
        player.entities:gotoAndTrigger('Cermet_Door', { eventId = 20, finishOption = 0 })
        assert(not player:isPendingZone() and player:getZoneID() == xi.zone.LOWER_DELKFUTTS_TOWER)
        player.entities:gotoAndTrigger('Cermet_Door', { eventId = 20, finishOption = 1 })
        landed(player, xi.zone.UPPER_DELKFUTTS_TOWER, 314.053, 19.944)
        player.entities:gotoAndTrigger('_4e1', { eventId = 2, finishOption = 0 })
        assert(not player:isPendingZone() and player:getZoneID() == xi.zone.UPPER_DELKFUTTS_TOWER)
        player.entities:gotoAndTrigger('_4e1', { eventId = 2, finishOption = 1 })
        landed(player, xi.zone.LOWER_DELKFUTTS_TOWER, 524, 20)
    end)

    it('requires a key and lets the player use the elevator again after the trade', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_DELKFUTTS_TOWER })
        player.entities:gotoAndTrigger('_4e2')
        player.events:expectNotInEvent()
        assert(not player:hasKeyItem(xi.keyItem.DELKFUTT_KEY))
        player:addItem(xi.item.DELKFUTT_KEY)
        player.actions:tradeNpc('_4e2', { xi.item.DELKFUTT_KEY }, { eventId = 6, finishOption = 0 })
        assert(player:hasKeyItem(xi.keyItem.DELKFUTT_KEY))
        assert(not player:isPendingZone() and player:getZoneID() == xi.zone.UPPER_DELKFUTTS_TOWER)
        player.entities:gotoAndTrigger('_4e2', { eventId = 6, finishOption = 0 })
        player.events:expectNotInEvent()
        assert(player:hasKeyItem(xi.keyItem.DELKFUTT_KEY))
    end)
end)
