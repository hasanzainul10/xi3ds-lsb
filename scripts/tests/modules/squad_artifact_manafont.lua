-----------------------------------
-- BLM AF3, The Root of the Problem
-----------------------------------
describe('Squad Manafont at the second Toraimarai Canal marker', function()
    local player
    local mate
    local realHeldBy

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.TORAIMARAI_CANAL, job = xi.job.MNK, level = 75 })
        mate = xi.test.world:spawnPlayer({ zone = xi.zone.TORAIMARAI_CANAL, job = xi.job.BLM, level = 75 })
        player.actions:inviteToParty(mate)
        mate.actions:acceptPartyInvite()
        xi.test.world:tick()
        player:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.THE_ROOT_OF_THE_PROBLEM)
        player:setCharVar('rootProblem', 2)
        player:setCharVar('rootProblemQ2', 1)
        realHeldBy = xi.v2.member.heldBy
        xi.v2.member.heldBy = function(member)
            if member:getID() == mate:getID() then
                return player:getID()
            end

            return realHeldBy(member)
        end
    end)

    after_each(function()
        if realHeldBy then
            xi.v2.member.heldBy = realHeldBy
            realHeldBy = nil
        end
    end)

    it('uses the active Manafont without transferring the effect to the Monk', function()
        mate:addStatusEffect(xi.effect.MANAFONT, { power = 1, duration = 60, origin = mate })
        player.entities:gotoAndTrigger('qm10', { eventId = 47 })
        assert(player:getCharVar('rootProblemQ2') == 2)
        assert(not player:hasStatusEffect(xi.effect.MANAFONT))
        assert(mate:getCharVar('rootProblemQ2') == 0)
        player.entities:gotoAndTrigger('qm10', { eventId = 42 })
    end)

    it('requires Manafont even with a Black Mage present and Hundred Fists active', function()
        player:addStatusEffect(xi.effect.HUNDRED_FISTS, { power = 1, duration = 60, origin = player })
        player.entities:gotoAndTrigger('qm10', { eventId = 46 })
        assert(player:getCharVar('rootProblemQ2') == 1)
    end)

    it('does not accept Manafont from an ordinary party member', function()
        xi.v2.member.heldBy = realHeldBy
        mate:addStatusEffect(xi.effect.MANAFONT, { power = 1, duration = 60, origin = mate })
        player.entities:gotoAndTrigger('qm10', { eventId = 46 })
        assert(player:getCharVar('rootProblemQ2') == 1)
    end)
end)
