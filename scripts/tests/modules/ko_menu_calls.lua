-----------------------------------
-- Replay the squad panel chat packet up to the V2 handler. Use a private card.
-----------------------------------
local ffi = require('ffi')

describe('Squad panel Call while knocked out', function()
    local roster, call
    before_each(function()
        roster, call = rawget(_G, 'GetSquad'), xi.recruits.callMate
    end)

    after_each(function()
        rawset(_G, 'GetSquad', roster)
        xi.recruits.callMate = call
    end)

    local function submit(arg, dead)
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 30 })
        local id = player:getID()
        local card =
        {
            id = 987654, name = 'Menuwhm', slot = 1, mjob = xi.job.WHM, race = 1, nation = 0,
            jobs = { [xi.job.WHM] = { level = 30 } },
        }
        local called = 0
        local looked = 0
        rawset(_G, 'GetSquad', function(owner)
            if owner == id then
                looked = looked + 1
                return { card }
            end

            return roster(owner)
        end)

        xi.recruits.callMate = function(owner, mate, timed)
            if owner:getID() == id and mate.id == card.id and timed and owner:isDead() == dead then
                called = called + 1
            end

            return true
        end

        if dead then
            player:setHP(0)
            xi.test.world:tick(xi.tick.ZONE)
            assert(player:isDead())
        end

        local packet = ffi.new('uint8_t[134]')
        ffi.copy(packet + 6, '!squad call ' .. arg)
        player.packets:send(0x0B5, packet, assert(ffi.sizeof(packet)))
        xi.test.world:tick()
        assert(looked > 0, 'the test roster was not consulted')
        assert(called == 1, 'expected one timed V2 call, got ' .. called)
    end

    it('passes a slot call from a standing player', function()
        submit('1', false)
    end)

    it('passes a slot call from a fallen player', function()
        submit('1', true)
    end)

    it('passes Call all from a fallen player', function()
        submit('all', true)
    end)
end)
