-----------------------------------
-- Run the private pull turn and the V2 camp service without starting bot brains.
-----------------------------------
describe('V2 camp pull timeout', function()
    local function source(path)
        local file = assert(io.open(path, 'rb'))
        local text = file:read('*a'):gsub('\r\n', '\n')
        file:close()
        return text
    end

    local function timeout(phase, engaged, alive, attacking, expectStop, taker)
        local camp = { state = 'pulling', pullerBot = 2, x = 8, y = 0, z = 12 }
        local leader = {}
        local bot = {}
        local mob = {}
        local now = 1000
        local moved, stopped = false, false

        function leader:getID()
            return 1
        end

        function leader:getPartyWithTrusts()
            return { self, bot }
        end

        function leader:hasClaim()
            return taker == 3
        end

        function mob:getTarget()
            return { getID = function() return taker end }
        end

        function mob:isSpawned()
            return true
        end

        function bot:getID()
            return camp.pullerBot
        end

        function bot:getPos()
            return { x = 30, y = 0, z = 25 }
        end

        function bot:isEngaged()
            return attacking ~= nil
        end

        function bot:getTarget()
            return { getID = function() return attacking end }
        end

        function bot:getName()
            return 'Puller'
        end

        function mob:getID()
            return 99
        end

        function mob:getName()
            return 'Pugil'
        end

        function mob:isAlive()
            return alive
        end

        function mob:isEngaged()
            return engaged
        end

        local env =
        {
            xi    = { squad = {}, bots = { pullAgain = function() end } },
            os    = {},
            camps = { [leader:getID()] = camp },
        }
        setmetatable(env, { __index = _G })

        function env.os.time()
            return now
        end

        function env.GetMobByID(id)
            assert(id == mob:getID())
            return mob
        end

        function env.BotAttackOff(id)
            assert(id == bot:getID())
            stopped = true
        end

        function env.BotMoveTo(id, x, y, z)
            assert(id == bot:getID() and x == camp.x and y == camp.y and z == camp.z)
            moved = true
        end

        function env.chat()
        end

        env.print = env.chat
        env.campSay = env.chat
        setfenv(assert(loadfile('modules/custom/v2/party.lua')), env)()

        -- These helpers are private. Load the same functions as the standalone puller suite.
        local bots = source('modules/custom/lua/bots.lua')
        local squad = source('modules/custom/lua/squad.lua')
        local parts =
        {
            assert(bots:match('local CAMP_PULL_GIVE_UP = %d+')),
            assert(bots:match('local function onPartyOf%(.-\nend\n')),
            assert(bots:match('local function campPullOver%(.-\nend\n')),
            assert(squad:match('local function campDistance%(.-\nend\n')),
            assert(squad:match('xi%.squad%.campPullStop = function%(.-\nend\n')),
            assert(squad:match('xi%.squad%.campPullEnd = function%(.-\nend\n')),
            assert(bots:match('local function campPullTurn%(.-\nend\n')),
            'return campPullTurn, CAMP_PULL_GIVE_UP',
        }
        local pull, limit = setfenv(assert(loadstring(table.concat(parts, '\n'))), env)()
        local state = { pull = { phase = phase, mob = mob:getID(), since = taker and now or now - limit - 1 } }
        assert(not pull(bot, state, leader, camp))
        assert((moved or taker) and state.pull == nil and camp.state == 'idle')
        assert(stopped == (expectStop == true), 'unexpected attack state after timeout')
        return camp.skip and camp.skip[mob:getID()] - now or nil
    end

    it('skips a timed out outbound target for two minutes', function()
        assert(timeout('go', false, true) == 120)
    end)

    it('drops a stale Pugil attack but keeps a separate live fight', function()
        assert(timeout('go', false, true, 99, true) == 120)
        assert(timeout('go', false, true, 100, false) == 120)
        assert(timeout('go', true, true, 99, false) == nil)
    end)

    it('ends only an abandoned attack when another party gets the mob', function()
        assert(timeout('go', true, true, 99, true, 4) == nil)
        assert(timeout('go', true, true, 99, false, 3) == nil)
        assert(timeout('go', true, true, 99, false, 1) == nil)
        assert(timeout('go', true, true, 100, false, 4) == nil)
    end)

    it('does not skip a target on the way home', function()
        assert(timeout('back', false, true) == nil)
    end)

    it('does not skip a monster that is engaged or dead', function()
        assert(timeout('go', true, true) == nil)
        assert(timeout('go', false, false) == nil)
    end)
end)
