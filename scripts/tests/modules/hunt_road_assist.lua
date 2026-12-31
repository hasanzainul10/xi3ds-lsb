-----------------------------------
-- The real hunt fight turn, with only the attack and movement requests captured.
-----------------------------------
describe('Bot hunt while traveling to camp', function()
    local function follows(botX, leaderX, mobX, pulling, other)
        local function entity(id, x)
            local e = {}
            function e:getID() return id end
            function e:getPos() return { x = x, y = 0, z = 0 } end
            function e:getZoneID() return 147 end
            function e:isAlive() return true end
            return e
        end

        local bot = entity(2, botX)
        local leader = entity(1, leaderX)
        local enemy = entity(3, mobX)
        function bot:getPartySize() return 3 end
        function bot:getPartyLeader() return leader end
        function bot:getTP() return 0 end
        function bot:getGambitsEnabled() return true end
        function enemy:getTarget() return other and entity(4, leaderX) or leader end
        local camp = { x = 0, y = 0, z = 0 }
        local head = { phase = 'fight', camp = camp, target = enemy:getID(), leaderOf = true, pullPhase = pulling }
        local shared = { onSetup = {}, HEALERS = {}, NUKERS = {}, MELEE_STOP = 1.5, PULL_IN = 12 }
        function shared.d2(a, b) return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 end
        function shared.jobOf() return 'WAR' end
        function shared.now() return 100 end
        local followed, attacked = false, false
        local env = { xi = { bots = {} } }
        setmetatable(env, { __index = _G })
        function env.require() return {} end
        function env.xi.bots.attackTurn() attacked = true end
        function env.BotIsMoving() return false end
        function env.BotFollow(id, target) followed = id == bot:getID() and target == enemy end
        setfenv(assert(loadfile('modules/custom/lua/bots_hunt_fight.lua')), env)({}, shared)
        shared.onSetup[1]({ [leader:getID()] = { hunt = head } })
        shared.fightTurn(bot, { phase = 'member', camp = camp }, enemy)
        assert(attacked)
        return followed
    end

    it('closes the last eight yalms to assist a leader attacked on the road', function()
        assert(follows(52, 61, 60))
    end)

    it('keeps the camp leash for a distant leader, an active pull or another party', function()
        assert(not follows(1, 61, 60))
        assert(not follows(52, 61, 60, 'back'))
        assert(not follows(52, 61, 60, nil, true))
        assert(not follows(32, 61, 60))
    end)

    it('still assists the ordinary fight at camp', function()
        assert(follows(1, 7, 8))
    end)
end)
