-----------------------------------
-- A character upgraded from a Classic save cannot opt out of V2 through an old addon.
-----------------------------------
describe('Module: V2 squad upgrades', function()
    it('ignores a Classic preference without rewriting the old character variables', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        player:setCharVar('SQUAD_BODYMODE', 1)
        player:setCharVar('SQUAD_RS_7_5', 4)

        assert(xi.recruits.worldBodies() == 'new', 'the world should always use V2')
        assert(xi.recruits.newBodies(player), 'a saved Classic choice must not restore Trusts')
        assert(not xi.recruits.setBodyMode(player, 'classic'), 'an old menu cannot select Classic')
        assert(xi.recruits.bodyMode(player) == 'new', 'the mode should remain V2')
        assert(player:getCharVar('SQUAD_BODYMODE') == 1, 'keep the legacy choice for recovery')
        assert(player:getCharVar('SQUAD_RS_7_5') == 4, 'leave existing rule sets in place')
    end)

    it('keeps the card and never falls back to a Trust when a call is refused', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75 })
        local id = SaveSquadMate(player:getID(), 1, { name = 'Mira', race = xi.race.HUME_F, face = 0, nation = 0, mjob = xi.job.WAR, sjob = 0, template = 0 })
        assert(id and id > 0, 'the test needs a squad card')

        local original = xi.recruits.callMate
        local seen = nil
        xi.recruits.callMate = function(_, mate)
            seen = mate.id
            return false
        end

        local ok, reason = pcall(xi.squad.command, player, 'call', '1')
        xi.recruits.callMate = original
        assert(ok, reason)
        assert(seen == id, 'the command should reach V2 with the original card')
        xi.test.world:tickEntity(player)
        for _, member in ipairs(player:getPartyWithTrusts()) do
            assert(not member:isTrust(), 'a failed V2 call must not create a Trust')
        end

        local found = false
        for _, card in pairs(GetSquad(player:getID())) do
            if card.id == id then
                found = true
            end
        end

        assert(found, 'the original card should remain available')
        assert(player:getCharVar('SQUAD_CALLED_' .. id) == 0, 'a declined call must not start a timer')
    end)
end)
