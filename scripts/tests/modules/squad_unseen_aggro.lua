-----------------------------------
-- Isolate the V2 character flag from calls, parties and existing hate.
-----------------------------------
describe('V2 unseen and sound detection', function()
    local player
    after_each(function()
        if player then
            V2BodyUnseen(player:getID(), false)
            player = nil
        end
    end)

    it('blocks a Qufim Banshee from noticing a low HP character until unseen clears', function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.QUFIM_ISLAND, job = xi.job.THF, level = 25 })
        local mob = player.entities:get('Banshee')
        mob:respawn()
        mob:setMobMod(xi.mobMod.ROAM_COOL, 3600)
        mob:clearPath()
        for _ = 1, 10 do
            xi.test.world:skipTime(5)
            xi.test.world:tickEntity(mob)
        end

        local x, y, z = mob:getXPos(), mob:getYPos(), mob:getZPos()
        player:setHP(5)
        assert(V2BodyUnseen(player:getID(), true))
        player.actions:move(x + 30, y, z)
        player.actions:move(x + 1, y, z)
        assert(not mob:isEngaged(), 'detected a character with unseen')
        player.actions:move(x + 30, y, z)
        assert(V2BodyUnseen(player:getID(), false))
        player.actions:move(x + 1, y, z)
        assert(mob:isEngaged(), 'no detection in the visible control')
    end)

    it('does not clear existing hearing aggro on Hide with unseen enabled', function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.QUFIM_ISLAND, job = xi.job.THF, level = 60 })
        local mob = player.entities:moveTo('Clipper')
        mob:respawn()
        mob:setMobMod(xi.mobMod.DETECTION, xi.detects.HEARING)
        mob:setAutoAttackEnabled(false)
        xi.test.world:skipTime(5)
        assert(V2BodyUnseen(player:getID(), true))
        player.actions:move(mob:getXPos() + 2, mob:getYPos(), mob:getZPos())
        mob:updateClaim(player)
        mob:addEnmity(player, 1000, 1000)
        xi.test.world:skipTime(3)
        assert(mob:isEngaged(), 'control never engaged')
        player.actions:useAbility(player, xi.jobAbility.HIDE)
        for _ = 1, 4 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(player:hasStatusEffect(xi.effect.HIDE), 'Hide did not apply')
        assert(mob:isEngaged() and mob:getTarget():getID() == player:getID(), 'Hide dropped hearing aggro')
    end)
end)
