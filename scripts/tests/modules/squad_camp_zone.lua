-----------------------------------
-- The menu can ask for a camp before any squadmate ticks in the new area.
-----------------------------------
describe('Squad camp after zoning', function()
    it('lifts an old camp without a puller and keeps it off on return', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 10 })
        xi.squad.command(player, 'camp')
        xi.squad.command(player, 'panel')
        assert(xi.squad.campInfo(player) ~= nil, 'a same-area panel must keep the camp')

        player:gotoZone(xi.zone.EAST_RONFAURE)
        xi.squad.command(player, 'panel')
        assert(SQUAD_CAMPX.state(player) == 'off', 'the camp bar still reports the old camp')

        player:gotoZone(xi.zone.WEST_RONFAURE)
        assert(xi.squad.campInfo(player) == nil, 'the old active camp came back')
    end)
end)
