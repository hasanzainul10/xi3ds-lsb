if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('Issue 14 - deleted Horro slime in a hunting cache', function()
    it('rejects a previously live Slime Mold after the zone has released it', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.EAST_RONFAURE, job = xi.job.WAR, level = 75 })
        local zone = player:getZone()
        local mob = assert(zone:insertDynamicEntity({
            objtype              = xi.objType.MOB,
            name                 = 'HorroSlimeReview',
            packetName           = 'Slime',
            x                    = player:getXPos(),
            y                    = player:getYPos(),
            z                    = player:getZPos(),
            rotation             = 0,
            look                 = 2881,
            template             = 'Slime_Mold',
            templateZone         = xi.zone.ZHAYOLM_REMNANTS,
            minLevel             = 1,
            maxLevel             = 1,
            releaseIdOnDisappear = true,
        }))
        local id = mob:getID()
        mob:setSpawn(player:getXPos(), player:getYPos(), player:getZPos(), 0)
        mob:spawn()
        DisallowRespawn(id, true)
        xi.test.world:tick()
        local hunt = { onSetup = {}, onSetCraft = {} }
        local loadUtil = assert(loadfile('modules/custom/lua/bots_hunt_util.lua'))
        setfenv(loadUtil, setmetatable({ os = { time = function() return 500 end } }, { __index = _G }))
        loadUtil({}, hunt)
        local index, cached
        for i, candidate in ipairs(hunt.mobsOf(zone)) do
            if candidate:getID() == id then
                index = i
                cached = candidate
            end
        end

        assert(cached and cached:isAlive(), 'expected a live slime in the bot cache')
        player:claimAndKillMob(id)
        DespawnMob(id)
        xi.test.world:skipTime(5)
        xi.test.world:tick()
        assert(GetMobByID(id) == nil, 'the zone did not release the slime')
        local stale = hunt.mobsOf(zone)[index]
        assert(rawequal(stale, cached), 'the cache expired')
        assert(hunt.freeMob(stale, player, {}, {}) == false, 'bot accepted a deleted target')
        assert(stale:isAlive() == false, 'unexpected stale result')
        assert(player:isAlive(), 'live entity stopped responding')
    end)
end)
