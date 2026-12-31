-----------------------------------
-- Use a fresh disposable test database. BotCreate persists the test bot.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('Solo White Mage field test', function()
    local id
    local rabbit
    local member = require('modules/custom/lua/gambits_member')

    after_each(function()
        if id and id > 0 then
            BotAttackOff(id)
            BotLogout(id)
            xi.test.world:tick()
            xi.test.world:skipTime(11)
        end

        if rabbit then
            rabbit:respawn()
        end
    end)

    it('starts dealing melee damage with default Stock rules on a new WHM', function()
        xi.test.world:setSetting('main.NEW_CHARACTER_CUTSCENE', 0)
        local zone = xi.zone.WEST_RONFAURE
        local observer = xi.test.world:spawnPlayer({ zone = zone, job = xi.job.WAR, level = 1 })
        rabbit = observer.entities:moveTo('Wild_Rabbit')
        rabbit:respawn()
        rabbit:setMobMod(xi.mobMod.NO_MOVE, 1)
        rabbit:setAutoAttackEnabled(false)
        rabbit:setUnkillable(true)
        xi.test.world:skipTime(5)
        local x, y, z = rabbit:getXPos(), rabbit:getYPos(), rabbit:getZPos()
        local reason
        id, reason = BotCreate('Soloalice', xi.race.HUME_M, 0, xi.job.WHM, xi.nation.SANDORIA, zone, x + 1, y, z)
        assert(id and id > 0, tostring(reason))
        local ok, err = BotLogin(id)
        assert(ok, tostring(err))
        local state = assert(xi.bots.state(id))
        state.token, state.thoughtAt = nil, nil
        local bot = assert(GetPlayerByID(id))
        bot:setUnkillable(true)
        bot:setPos(x + 1, y, z)
        bot:lookAt(rabbit:getPos())
        assert(bot:getMainLvl() == 1 and bot:getMainJob() == xi.job.WHM)
        if bot:getItemCount(xi.item.ASH_CLUB) == 0 then
            bot:addItem(xi.item.ASH_CLUB)
        end

        bot:equipItem(xi.item.ASH_CLUB, nil, xi.slot.MAIN)
        assert(bot:getEquipID(xi.slot.MAIN) == xi.item.ASH_CLUB, 'club missing')
        rabbit:setMobMod(xi.mobMod.NO_MOVE, 1)
        rabbit:setAutoAttackEnabled(false)
        rabbit:setUnkillable(true)
        rabbit:updateEnmity(bot)
        assert(member.attackValue(bot, bot) == 0, 'expected default attack with Alliances enabled')
        assert(BotAutoAttack(id, false))
        local hp = rabbit:getHP()
        assert(BotAttack(id, rabbit), 'could not engage')
        for _ = 1, 8 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(rabbit:getHP() == hp, 'the disabled control attacked')
        member.autoAttack(bot, bot, false)
        for _ = 1, 45 do
            local pos = rabbit:getPos()
            bot:setPos(pos.x + 1, pos.y, pos.z)
            bot:lookAt(pos)
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if rabbit:getHP() < hp then
                break
            end
        end

        assert(rabbit:getHP() < hp, string.format('no damage, engaged %s, distance %.2f', tostring(bot:isEngaged()), bot:checkDistance(rabbit)))
    end)
end)
