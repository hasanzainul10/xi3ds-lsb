-----------------------------------
-- A walkable point down Holla's approach can be too far from the battlefield.
-----------------------------------
describe('Squad casters and Wreaker', function()
    local caster
    local target
    local center
    local goal
    local missing
    local busy
    local realFurthest

    after_each(function()
        rawset(_G, 'GetFurthestValidPosition', realFurthest)
        realFurthest = nil
    end)

    before_each(function()
        center  = { x = 0, y = 0, z = 0 }
        goal    = nil
        missing = false
        busy    = false
        target  = { pool = xi.mobPool.WREAKER, terror = 1, z = -20 }
        caster  = { z = -21 }

        function target:getID()
            return 1
        end

        function target:isAlive()
            return true
        end

        function target:getHitboxSize()
            return 1
        end

        function target:getPool()
            return self.pool
        end

        function target:getLocalVar(key)
            assert(key == 'EmptyTerror')
            return self.terror
        end

        function target:getData()
            return { terroanima = { center = center } }
        end

        function target:getPos()
            return { x = center.x, y = center.y, z = self.z, rot = 0 }
        end

        function caster:getID()
            return 2
        end

        function caster:getMainJob()
            return xi.job.BLM
        end

        function caster:getPos()
            return { x = center.x, y = center.y, z = self.z }
        end

        stub('BotFoesOn', 0)
        stub('BotIsMoving', false)
        stub('xi.bots.isCasting', function()
            return busy
        end)
        -- bots.lua only queries a GetFurthestValidPosition that is a function, and a stub() is a userdata here.
        -- Use a plain function and put the engine's back after each test.
        realFurthest = rawget(_G, 'GetFurthestValidPosition')
        rawset(_G, 'GetFurthestValidPosition', function(mob, range, theta)
            if missing then
                return nil
            end

            local p = mob:getPos()
            if mob.blocked then
                return p
            end

            return { x = p.x + range * math.cos(theta), y = p.y, z = p.z - range * math.sin(theta) }
        end)
        stub('BotCombatMoveTo', function(_, x, y, z)
            goal = { x = x, y = y, z = z }
            return true
        end)
    end)

    it('selects a safe destination in each Holla room with room for combat spacing', function()
        for room = -1, 1 do
            center.x = room * 240
            center.y = room * 60
            goal = nil
            xi.bots.casterTurn(caster, {}, target, 20)
            assert(goal and goal.y == center.y)
            assert(math.sqrt((goal.x - center.x) ^ 2 + (goal.z - center.z) ^ 2) + 1.15 < 20)
        end
    end)

    it('returns when outside even at the desired distance from Wreaker', function()
        caster.z = -35
        xi.bots.casterTurn(caster, {}, target, 15)
        assert(goal and goal.x ^ 2 + goal.z ^ 2 < 400)

        -- A Plan placing a Long caster has to see the same arena boundary.
        local checked = false
        caster.z = -38
        goal = nil
        xi.bots.casterTurn(caster, {}, target, 18, true, function(range, origin)
            checked = range == 18 and origin == center
            return false
        end)
        assert(checked and goal and goal.x ^ 2 + goal.z ^ 2 <= 18.8 ^ 2)
    end)

    it('does not send a caster down the approach when surface queries fail', function()
        missing = true
        xi.bots.casterTurn(caster, {}, target, 15)
        assert(not goal)
    end)

    it('rejects a blocked ray that would put a mage at the boss', function()
        target.z = -17
        target.blocked = true
        xi.bots.casterTurn(caster, {}, target, 15)
        assert(not goal)
    end)

    it('walks around a pillar even at the requested range', function()
        target.pool = 0
        caster.z = -35
        local zone = {}

        function zone:lineOfSight(from, to)
            return math.abs(from.x - to.x) > 1
        end

        function caster:getZone()
            return zone
        end

        function caster:playsBySquadRules()
            return true
        end

        local state = {}
        busy = true
        xi.bots.casterTurn(caster, state, target, 15)
        assert(not goal)
        busy = false
        xi.bots.casterTurn(caster, state, target, 15)
        assert(goal and zone:lineOfSight(goal, target:getPos()))
        assert(math.abs(goal.x ^ 2 + (goal.z - target.z) ^ 2 - 225) < 0.01)
        goal = nil
        xi.bots.casterTurn(caster, state, target, 15)
        assert(not goal)

        function zone:lineOfSight()
            return false
        end

        xi.bots.casterTurn(caster, {}, target, 15)
        assert(not goal)
    end)

    it('does not interrupt a spell', function()
        busy = true
        xi.bots.casterTurn(caster, {}, target, 15)
        assert(not goal)
    end)

    it('keeps normal placement after terror or against a different enemy', function()
        target.terror = 0
        xi.bots.casterTurn(caster, {}, target, 15)
        assert(goal and math.abs(goal.z + 35) < 0.01)
        goal = nil
        target.pool = 0
        target.terror = 1
        xi.bots.casterTurn(caster, {}, target, 15)
        assert(goal and math.abs(goal.z + 35) < 0.01)
    end)
end)
