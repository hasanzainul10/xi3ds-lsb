-----------------------------------
-- A monster on a different floor need not make a nearby pull less attractive.
-----------------------------------
describe('Squad camp link height', function()
    it('uses the ordinary link radius in three dimensions', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 10 })
        local target = player.entities:moveTo('Wild_Rabbit')
        local other = player.entities:get('Carrion_Worm')
        local pos = target:getPos()
        assert(target:getMobMod(xi.mobMod.SUPERLINK) == 0, 'need an ordinary target')

        local pool = { { id = other:getID(), name = other:getName(), x = pos.x, y = pos.y, z = pos.z } }
        assert(squadLinkCount(pool, target, pos) == 1, 'a neighbour on the same floor should count')
        pool[1].y = pos.y + SQUAD_LINK.near + 1
        assert(squadLinkCount(pool, target, pos) == 0, 'the neighbour is outside the ordinary radius')
        pool[1].name = target:getName()
        assert(squadLinkCount(pool, target, pos) == 1, 'the same kind has a wider radius')
        pool[1].y = pos.y - SQUAD_LINK.radius - 1
        assert(squadLinkCount(pool, target, pos) == 0, 'a higher floor should not displace a safe target')
    end)
end)
