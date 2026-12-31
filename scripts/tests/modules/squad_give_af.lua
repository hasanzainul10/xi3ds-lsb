-----------------------------------
-- Give AF uses the squad collection without putting Exclusive items into a player trade.
-----------------------------------
describe('Squad artifact gear', function()
    it('copies owned AF once and leaves the original with the player', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME, job = xi.job.WHM, level = 75 })
        local owner  = player:getID()
        local boots  = xi.item.HEALERS_DUCKBILLS
        local feet   = tostring(xi.slot.FEET)
        local item   = tostring(boots)
        local mate   = SaveSquadMate(owner, 1,
        {
            name     = 'Alba',
            race     = xi.race.HUME_F,
            face     = 0,
            nation   = 0,
            mjob     = xi.job.WHM,
            sjob     = 0,
            template = 0,
        })

        assert(mate and mate > 0)
        stub('xi.squad.bags.worldOn', false)
        assert(not GetSquadUnlocks(owner)[boots])
        xi.squad.command(player, 'giveaf', '1', feet, item)
        assert(not GetSquadUnlocks(owner)[boots], 'the player must own the boots')

        player:addItem(boots)
        assert(player:getItemCount(boots) == 1)
        xi.squad.command(player, 'giveaf', '1', feet)
        xi.squad.command(player, 'giveaf', '1', tostring(xi.slot.HANDS), item)
        assert(not GetSquadUnlocks(owner)[boots], 'listing or picking the wrong slot should change nothing')

        xi.squad.command(player, 'giveaf', '1', feet, item)
        xi.squad.command(player, 'giveaf', '1', feet, item)
        assert(GetSquadUnlocks(owner)[boots], 'the squad should have the boots')
        assert(player:getItemCount(boots) == 1, 'the player should still have exactly one pair')
    end)
end)
