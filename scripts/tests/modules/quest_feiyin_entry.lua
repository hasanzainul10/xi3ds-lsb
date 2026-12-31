-----------------------------------
-- Check both sides of the position guard on the Pieuje's Decision arrival scene.
-----------------------------------
describe("Pieuje's Decision arrival positions", function()
    local function arrive(x, y, z)
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.BEAUCEDINE_GLACIER, job = xi.job.WHM, level = 60 })
        player:addQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.PIEUJES_DECISION)
        player:gotoZone(xi.zone.FEIYIN, { x = x, y = y, z = z })
        player.events:expect({ eventId = 19, finishOption = 0 })
        assert(player:getCharVar('pieujesDecisionCS') == 1)

        return player
    end

    it('recovers an arrival behind the return line', function()
        local player = arrive(-180, -27, -201)
        assert(math.abs(player:getXPos() + 180) < 0.1)
        assert(math.abs(player:getYPos() + 24) < 0.1)
        assert(math.abs(player:getZPos() + 187) < 0.1)
        player:gotoZone(xi.zone.BEAUCEDINE_GLACIER)
        assert(player:getZoneID() == xi.zone.BEAUCEDINE_GLACIER)
    end)

    it('leaves a player already inside the zone in place', function()
        local player = arrive(-180, -24, -182)
        assert(math.abs(player:getZPos() + 182) < 0.1)
    end)
end)
