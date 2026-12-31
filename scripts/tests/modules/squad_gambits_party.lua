-----------------------------------
-- A real co-op partner and a squad card may have the same numeric ID.
-----------------------------------
describe('Module: Gambits party member lookup', function()
    local loadState

    before_each(function()
        loadState = xi.recruits.loadState
    end)

    after_each(function()
        xi.recruits.loadState = loadState
    end)

    it('keeps a visiting card with the visitor until that player leaves', function()
        local host    = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local visitor = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local mate    = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        visitor:setCharVar('COOP_GUEST', 1)
        host.actions:inviteToParty(visitor)
        visitor.actions:acceptPartyInvite()
        xi.test.world:tick()
        host.actions:inviteToParty(mate)
        mate.actions:acceptPartyInvite()
        xi.test.world:tick()
        assert(mate:getPartySize() == 3)

        local row = { g = 1, on = visitor:getName():gsub('[^%a]', ''), owner = visitor:getID(), mate = 71 }
        xi.recruits.loadState = function()
            return { [mate:getID()] = row }
        end

        stub('BotIsBot', false)
        local claimed, controller = xi.v2.member.visitorController(mate)
        assert(claimed and controller and controller:getID() == visitor:getID(), 'the host took the card')
        visitor.actions:leaveParty()
        xi.test.world:tick()
        assert(mate:getPartySize() == 2)
        claimed, controller = xi.v2.member.visitorController(mate)
        assert(claimed and controller == nil, 'the host took the departing visitor card')
        row.g = 0
        assert(not xi.v2.member.visitorController(mate), 'ordinary parties must keep their original leader')
    end)

    it('keeps an absent card separate from a player with the same ID', function()
        local host    = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        local visitor = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        host.actions:inviteToParty(visitor)
        visitor.actions:acceptPartyInvite()
        xi.test.world:tick()
        assert(visitor:getPartySize() == 2)

        stub('GetSquad', function()
            return { { id = host:getID(), slot = 1, name = 'Mira', mjob = xi.job.SMN } }
        end)
        stub('BotIsBot', false)
        local out
        stub('xi.gambitsEditor.reply', function(_, _, kind, _, _, _, present)
            if kind == 'wp' then
                out = present
            end
        end)

        xi.gambitsEditor.handle(visitor, 'wpg 1 1')
        assert(out == 0, 'the absent squadmate should stay absent')
    end)
end)
