-----------------------------------
-- Conflict: a match without Gate Breach, and points no petra earned. Brenner is played this way.
-----------------------------------

describe('Conflict without Gate Breach', function()
    ---@type CClientEntityPair
    local p1
    ---@type CClientEntityPair
    local p2

    local function startMatch(usesGateBreach)
        local zone = p1:getZone()
        assert(zone, 'setup: the player should be in a zone')

        assert(zone:initializeConflict({
            team1          = xi.allegiance.WYVERNS,
            team2          = xi.allegiance.GRIFFONS,
            length         = xi.conflict.vanaTime.MINUTES_PER_DAY,
            paysRewards    = false,
            usesGateBreach = usesGateBreach,
        }), 'setup: the match should start')

        local conflict = zone:getConflict()
        conflict:addPlayer(p1, 0)
        conflict:addPlayer(p2, 1)
        conflict:setState(xi.conflictState.ACTIVE)
        conflict:setCombatEnabled(true)

        return conflict
    end

    before_each(function()
        p1 = xi.test.world:spawnPlayer({ zone = xi.zone.DIORAMA_ABDHALJS_GHELSBA, job = xi.job.WAR, level = 75 })
        p2 = xi.test.world:spawnPlayer({ zone = xi.zone.DIORAMA_ABDHALJS_GHELSBA, job = xi.job.WAR, level = 75 })
    end)

    after_each(function()
        -- Test characters reuse ids, and a later spawn would rejoin this case's match on zone-in.
        GetZone(xi.zone.DIORAMA_ABDHALJS_GHELSBA):initializeConflict({ length = xi.conflict.vanaTime.MINUTES_PER_DAY })
    end)

    local function knockOut()
        p2:takeDamage(p2:getMaxHP() + 1, p1, xi.attackType.PHYSICAL, xi.damageType.SLASHING)
        for _ = 1, 3 do
            xi.test.world:tick(xi.tick.ZONE)
        end

        assert(p2:isDead(), 'setup: the other player should be down')
    end

    it('gives Gate Breach for a kill by default', function()
        startMatch(nil)
        knockOut()

        assert(p1:getConflictEntry():hasGateBreach(), 'a kill should give Gate Breach')
    end)

    it('gives points but no Gate Breach when the match has none', function()
        startMatch(false)
        knockOut()

        assert(not p1:getConflictEntry():hasGateBreach(), 'there should be no Gate Breach')
        assert(p1:getConflictEntry():getPoints() == 2, 'the kill should still earn its points')
    end)

    it('scores a team without petras', function()
        local conflict = startMatch(false)

        assert(conflict:addTeamScore(1, 2), 'team 1 should score')
        assert(conflict:addTeamScore(1, 1), 'team 1 should score again')
        assert(not conflict:addTeamScore(2, 1), 'an out of range team index should be rejected')

        local score1, score2 = conflict:getTeamScores()
        assert(score1 == 0 and score2 == 3, string.format('expected 0-3, got %d-%d', score1, score2))
    end)
end)
