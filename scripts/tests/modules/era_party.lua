-----------------------------------
-- Resolving a bot search invite must leave real-player party rules intact.
-----------------------------------
describe('Module: Era party invitations', function()
    local leader
    local target
    local invitePacket = 0x0DC

    local function receivedInvite(player)
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == invitePacket then
                return true
            end
        end

        return false
    end

    before_each(function()
        leader = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        target = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
        target:setPos(leader:getXPos(), leader:getYPos(), leader:getZPos())
        leader:setCharVar('[HC]Mode', 6)
        leader:setCharVar('[HC]Plus', 1)
        leader.packets:clear()
        target.packets:clear()
    end)

    it('allows Era+ and Era to form a party', function()
        target:setCharVar('[HC]Mode', 6)
        leader.actions:inviteToParty(target)
        assert(receivedInvite(target), 'Era player did not receive the invite')
        target.actions:acceptPartyInvite()
        assert(leader:getPartySize() == 2, 'Era player could not join Era+')
    end)

    it('keeps ordinary and Randomized players out in both directions', function()
        for _, mode in ipairs({ 0, 4 }) do
            target:setCharVar('[HC]Mode', mode)
            leader.actions:inviteToParty(target)
            assert(not receivedInvite(target), 'Era+ invited a different mode')
            target.actions:inviteToParty(leader)
            assert(not receivedInvite(leader), 'another mode invited Era+')
        end
    end)
end)
