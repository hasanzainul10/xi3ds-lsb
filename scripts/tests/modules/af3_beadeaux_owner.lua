-----------------------------------
-- Enter from Pashhow as the owner while the recruit is on either side of the line.
-----------------------------------
describe('Blade of Evil at Beadeaux', function()
    local previousOwner
    local log = xi.questLog.BASTOK
    local quests = xi.quest.id.bastok

    after_each(function()
        if previousOwner then
            xi.recruits.ownerOf = previousOwner
            previousOwner = nil
        end
    end)

    local function cross(player)
        player:gotoZone(xi.zone.BEADEAUX)
        for _ = 1, 6 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    local function party(owned)
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.PASHHOW_MARSHLANDS, job = xi.job.WAR, level = 75 })
        local mate = xi.test.world:spawnPlayer({ zone = xi.zone.PASHHOW_MARSHLANDS, job = xi.job.DRK, level = 75 })
        player.actions:inviteToParty(mate)
        mate.actions:acceptPartyInvite()
        xi.test.world:tick()
        assert(player:getPartySize() == 2)
        local ownerId = player:getID()
        local mateId = mate:getID()
        if owned then
            previousOwner = xi.recruits.ownerOf
            xi.recruits.ownerOf = function(id)
                if id == mateId then
                    return ownerId
                end

                return previousOwner(id)
            end

            assert(xi.v2.member.heldBy(mate) == ownerId)
        end

        player:completeQuest(log, quests.DARK_LEGACY)
        player:completeQuest(log, quests.DARK_PUPPET)
        assert(player:hasCompletedQuest(log, quests.DARK_PUPPET))
        return player, mate
    end

    it('starts for a WAR owner entering ahead of the owned DRK', function()
        local player, mate = party(true)
        cross(player)
        player.events:expect({ eventId = 122, finishOption = 0 })
        player.assert:hasQuest(log, quests.BLADE_OF_EVIL)
        mate.assert.no:hasQuest(log, quests.BLADE_OF_EVIL)
        player:gotoZone(xi.zone.PASHHOW_MARSHLANDS)
        cross(player)
        player.events:expectNotInEvent()
    end)

    it('starts for the same owner when the owned DRK enters first', function()
        local player, mate = party(true)
        mate:gotoZone(xi.zone.BEADEAUX)
        cross(player)
        player.events:expect({ eventId = 122, finishOption = 0 })
        player.assert:hasQuest(log, quests.BLADE_OF_EVIL)
    end)

    it('does not borrow the job from an ordinary party member', function()
        local player = party(false)
        cross(player)
        player.events:expectNotInEvent()
        player.assert.no:hasQuest(log, quests.BLADE_OF_EVIL)
    end)

    it('does not grant the quest if the DRK is no longer owned at recheck', function()
        local player = party(true)
        player:gotoZone(xi.zone.BEADEAUX)
        xi.recruits.ownerOf = previousOwner
        xi.test.world:skipTime(6)
        xi.test.world:tick()
        player.events:expectNotInEvent()
        player.assert.no:hasQuest(log, quests.BLADE_OF_EVIL)
    end)

    it('starts for a solo DRK from Pashhow', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.PASHHOW_MARSHLANDS, job = xi.job.DRK, level = 75 })
        player:completeQuest(log, quests.DARK_PUPPET)
        cross(player)
        player.events:expect({ eventId = 122, finishOption = 0 })
        player.assert:hasQuest(log, quests.BLADE_OF_EVIL)
    end)
end)
