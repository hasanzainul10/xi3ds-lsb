-----------------------------------
-- Exercise a whole follower turn in the hunt module with a private party.
-----------------------------------
describe('Autonomous hunt followers', function()
    local function fight(turn)
        local hunt = {}
        local leader = {}
        local bot = {}
        local zone = {}
        local targets = {}
        for _, name in ipairs({ 'old', 'landed', 'attacker', 'self' }) do
            local mob = { name = name }
            function mob:isAlive()
                return self.name ~= 'old' or turn.oldAlive
            end

            function mob:getTarget()
                return leader
            end

            targets[name] = mob
        end

        function leader:getID()
            return 1
        end

        function leader:isDead()
            return false
        end

        function leader:getZoneID()
            return xi.zone.VALKURM_DUNES
        end

        function leader:isEngaged()
            return not turn.casting
        end

        function leader:getTarget()
            return targets.old
        end

        function bot:getID()
            return 2
        end

        function bot:getZone()
            return zone
        end

        function bot:getPartyLeader()
            return leader
        end

        bot.isDead = leader.isDead
        bot.getZoneID = leader.getZoneID

        local chosen
        local env = setmetatable({}, { __index = _G })
        function env.GetMobByID(id)
            return targets[id]
        end

        function env.BotHeal(id, resting)
            assert(id == bot:getID() and not resting)
        end

        local shared = { onSetup = {} }
        function shared.now()
            return 100
        end

        function shared.isBot(entity)
            return entity == leader
        end

        function shared.onGround()
            return true
        end

        function shared.foeOn()
            return turn.defend and targets.self or nil
        end

        function shared.heldAdd()
            return false
        end

        function shared.passBy()
            return false
        end

        function shared.healTurn()
            return true
        end

        function shared.fightTurn(member, _, target)
            assert(member == bot)
            chosen = target.name
        end

        setfenv(assert(loadfile('modules/custom/lua/bots_hunt_think.lua')), env)(hunt, shared)
        local leaderHunt =
        {
            phase    = 'fight',
            target   = turn.landed and 'landed' or nil,
            threatId = turn.attacker and 'attacker' or nil,
        }
        shared.onSetup[1]({ [leader:getID()] = { hunt = leaderHunt } })
        hunt.think(bot, { hunt = { zone = bot:getZoneID() } })
        return chosen
    end

    it('joins a landed pull despite the leader still targeting its last kill', function()
        assert(fight({ landed = true, attacker = true }) == 'landed')
    end)

    it('defends the party when only the attacker remains alive', function()
        assert(fight({ attacker = true }) == 'attacker')
        assert(fight({}) == nil)
    end)

    it('keeps self defense and live engagement ahead of shared targets', function()
        assert(fight({ defend = true, oldAlive = true, landed = true }) == 'self')
        assert(fight({ oldAlive = true, landed = true }) == 'old')
        assert(fight({ casting = true, landed = true }) == 'landed')
    end)
end)
