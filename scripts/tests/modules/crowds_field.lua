-----------------------------------
-- Green field parties use the real player's claim, including before the mob starts attacking.
-----------------------------------
describe('Field party player priority', function()
    local field = require('modules/custom/lua/crowds_field')

    it('leaves a spectator alone and yields when that player fights', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 10 })
        local mob = player.entities:moveTo('Carrion_Worm')
        mob:respawn()
        mob:setUnkillable(true)
        player:setUnkillable(true)
        xi.test.world:skipTime(1)
        xi.test.world:tick()

        player:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        local camp = player:getPos()
        local humans = { player }
        assert(not field.hasPlayerClaim(mob, humans), 'fresh mob already claimed')
        assert(not field.campTaken(camp, humans), 'watching forced the field party away')

        mob:updateClaim(player)
        assert(field.hasPlayerClaim(mob, humans), 'missed a player claim before the next tick')
        player:engage(mob:getTargID())
        xi.test.world:skipTime(1)
        xi.test.world:tick()

        assert(player:isEngaged(), 'the player did not engage the worm')
        assert(field.campTaken(camp, humans), 'field party ignored player combat')
        local distant = { x = camp.x + 60, y = camp.y, z = camp.z }
        assert(not field.campTaken(distant, humans), 'combat forced a distant camp to move')
    end)
end)
