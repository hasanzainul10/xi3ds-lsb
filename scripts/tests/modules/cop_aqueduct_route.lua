-----------------------------------
-- Distant Beliefs via the actual NPCs, without forcing events 35 and 36.
-----------------------------------
describe('Distant Beliefs route', function()
    local log = xi.mission.log_id.COP
    local mission = xi.mission.id.cop.DISTANT_BELIEFS
    local aqueducts = xi.zone.PHOMIUNA_AQUEDUCTS

    local function prepare(zone)
        local p = xi.test.world:spawnPlayer({ zone = zone, level = 75 })
        p:addMission(log, xi.mission.id.cop.THE_LOST_CITY)
        p:completeMission(log, xi.mission.id.cop.THE_LOST_CITY)
        p:addMission(log, mission)
        return p
    end

    it('offers the sewer after The Lost City', function()
        local p = prepare(xi.zone.TAVNAZIAN_SAFEHOLD)
        p.entities:gotoAndTrigger('_0q1', { eventId = 502, finishOption = 1 })
        xi.test.world:tick()
        assert(p:getZoneID() == aqueducts)
    end)

    it('uses the western mission ladder then the Ornate Gate', function()
        local p = prepare(aqueducts)
        xi.test.world:skipTime(900)
        xi.test.world:tick()
        p:claimAndKillMob('Minotaur')
        assert(xi.mission.getVar(p, log, mission, 'Status') == 1)
        p.entities:gotoAndTrigger(16888101, { eventId = 35 })
        assert(xi.mission.getVar(p, log, mission, 'Status') == 2)
        p.entities:gotoAndTrigger('_0r5', { eventId = 36 })
        assert(xi.mission.getVar(p, log, mission, 'Status') == 3)
        p:gotoZone(xi.zone.TAVNAZIAN_SAFEHOLD)
        p.entities:gotoAndTrigger('Justinius', { eventId = 113 })
        p.assert:hasMission(log, xi.mission.id.cop.AN_ETERNAL_MELODY)
    end)

    for event = 21, 31 do
        it('reaches the ladder for event ' .. event .. ' at its own position', function()
            local p = prepare(aqueducts)
            p.entities:gotoAndTrigger(16888094 + event - 21, { eventId = event })
            assert(xi.mission.getVar(p, log, mission, 'Status') == 0)
        end)
    end
end)
