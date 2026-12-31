-----------------------------------
-- A New squadmate responds under the same name as party chat, even without Classic Trusts.
-----------------------------------
describe('Module: squad linkshell voice', function()
    local originalMatesOut
    local originalShellToAI

    -- These two callbacks must be functions. Test doubles installed by stub() are userdata.
    before_each(function()
        originalMatesOut = xi.recruits.matesOut
        originalShellToAI = xi.squad.shellToAI
    end)

    after_each(function()
        xi.recruits.matesOut = originalMatesOut
        xi.squad.shellToAI = originalShellToAI
    end)

    it('sends a New squadmate to squad chat and preserves the worn channel', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local shell  = xi.squad.shell
        stub('xi.squad.shell.members', function()
            return { { id = 7, name = 'Mira' } }
        end)
        stub('xi.squad.shell.channel', xi.msg.channel.LINKSHELL2)
        xi.recruits.matesOut = function()
            return { 'Mira' }, { Miraa = true }
        end

        local request
        xi.squad.shellToAI = function(_, text)
            request = text
            return true
        end
        shell.onPlayerChat(player, 'Mira, where next?')
        assert(request == 'Mira, where next?', 'the active card should reach squad chat')
        assert(shell.channelForReply(player, 'Mira') == xi.msg.channel.LINKSHELL2, 'the reply should stay on LS2')
    end)
end)
