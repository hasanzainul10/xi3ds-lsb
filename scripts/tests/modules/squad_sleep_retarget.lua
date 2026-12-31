-----------------------------------
-- The fast switch after a kill should leave a slept add alone while the party fights another foe.
-----------------------------------
describe('Squad sleep protection after a kill', function()
    local add

    after_each(function()
        if add ~= nil then
            add:setLocalVar('ALLY_SLEPT', 0)
            add:delStatusEffect(xi.effect.LULLABY)
        end
    end)

    it('leaves a lulled add alone while the leader fights an awake foe', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 10 })
        add = player.entities:get('Wild_Rabbit')
        add:respawn()
        local awake = player.entities:moveTo('Carrion_Worm')
        awake:respawn()
        xi.test.world:skipTime(5)
        player:setPos(awake:getXPos() + 6, awake:getYPos(), awake:getZPos())
        awake:updateEnmity(player)
        player:engage(awake:getTargID())
        xi.test.world:tick()
        assert(player:isEngaged() and player:getTarget():getID() == awake:getID())

        assert(add:addStatusEffect(xi.effect.LULLABY, { power = 1, duration = 60, origin = player }))
        add:setLocalVar('ALLY_SLEPT', player:getID())
        stub('xi.bots.fightOnTarget', function()
            return add
        end)

        local sent
        stub('xi.bots.attackTurn', function(_, _, foe)
            sent = foe:getID()
        end)

        -- The bot is still engaged, but the game has cleared its dead target.
        local bot = {}
        function bot:getID()
            return 0
        end

        function bot:isEngaged()
            return true
        end

        function bot:getTarget()
            return nil
        end

        function bot:getGambitsEnabled()
            return true
        end

        local state = { attacking = awake:getID() }
        assert(not xi.bots.switchFoe(bot, state, player, nil, nil, false, true))
        assert(sent == nil, 'a quick switch should not wake the lulled add')

        add:delStatusEffect(xi.effect.LULLABY)
        assert(xi.bots.switchFoe(bot, state, player, nil, nil, false, true))
        assert(sent == add:getID(), 'the mark alone should not prevent a switch')
    end)
end)
