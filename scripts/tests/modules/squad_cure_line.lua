-----------------------------------
-- Use a real White Mage and Paladin with a deterministic flat movement surface.
-----------------------------------
describe('Squad automatic Cure reach', function()
    local ground
    before_each(function()
        ground = rawget(_G, 'GetFurthestValidPosition')
    end)

    after_each(function()
        rawset(_G, 'GetFurthestValidPosition', ground)
    end)

    it('picks a destination in reach of the Paladin across the monster', function()
        local zone = xi.zone.WEST_RONFAURE
        local mage = xi.test.world:spawnPlayer({ zone = zone, job = xi.job.WHM, level = 60 })
        local tank = xi.test.world:spawnPlayer({ zone = zone, job = xi.job.PLD, level = 60 })
        mage.actions:inviteToParty(tank)
        tank.actions:acceptPartyInvite()
        xi.test.world:tick()
        local mob = mage.entities:moveTo('Forest_Hare')
        mob:respawn()
        xi.test.world:skipTime(5)
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        local x, y, z = mob:getXPos(), mob:getYPos(), mob:getZPos()
        mage.actions:move(x - 12, y, z)
        tank.actions:move(x + 16, y, z)
        mob:updateClaim(tank)
        mob:addEnmity(tank, 500, 1000)
        xi.test.world:skipTime(3)
        assert(mob:getTarget() and mob:getTarget():getID() == tank:getID())
        local goal
        rawset(_G, 'GetFurthestValidPosition', function(from, r, theta)
            local a = -theta - from:getPos().rot * 2 * math.pi / 256
            return { x = x + r * math.cos(a), y = y, z = z + r * math.sin(a) }
        end)
        stub('BotCombatMoveTo', function(_, px, _, pz)
            goal = { x = px, z = pz }
            return true
        end)
        local state = {}
        xi.bots.casterTurn(mage, state, mob, nil)
        assert(goal and (goal.x - tank:getXPos()) ^ 2 + (goal.z - tank:getZPos()) ^ 2 <= 17 ^ 2, string.format(
            'Cure out of reach, range %.1f, desired %s, goal %s', mage:checkDistance(tank), tostring(state.space and state.space.want), tostring(goal and goal.x)))
        assert((goal.x - x) ^ 2 + (goal.z - z) ^ 2 >= 8 ^ 2, 'inside melee')
        -- Repeat with an explicit Far setting on the same surface.
        mage.actions:move(x - 20, y, z)
        goal, state = nil, {}
        xi.bots.casterTurn(mage, state, mob, 20, false)
        assert(goal and (goal.x - tank:getXPos()) ^ 2 + (goal.z - tank:getZPos()) ^ 2 <= 17 ^ 2, 'Far missed Cure reach')
        assert(math.abs(math.sqrt((goal.x - x) ^ 2 + (goal.z - z) ^ 2) - 20) < 0.2, 'Far lost the selected radius')
        mob:respawn()
    end)
end)
