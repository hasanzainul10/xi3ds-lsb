-----------------------------------
-- House of the Hero, Windurst Walls
-----------------------------------
local log = xi.questLog.WINDURST
local quests = xi.quest.id.windurst

local function newSummoner()
    local player = xi.test.world:spawnPlayer()
    player:changeJob(xi.job.SMN)
    player:setLevel(75)
    player:completeQuest(log, quests.THE_PUPPET_MASTER)
    return player
end

describe('House of the Hero', function()
    it('starts Class Reunion on the first click', function()
        local player = newSummoner()
        player:gotoZone(xi.zone.WINDURST_WALLS)
        player.entities:gotoAndTrigger('_6n2', { eventId = 413 })
        player.assert:hasQuest(log, quests.CLASS_REUNION):hasKI(xi.keyItem.CARBUNCLES_TEAR)
        assert(player:getCharVar('ClassReunionProgress') == 1)
    end)

    it('starts Carbuncle Debacle on the first click', function()
        local player = newSummoner()
        player:completeQuest(log, quests.CLASS_REUNION)
        player:gotoZone(xi.zone.WINDURST_WALLS)
        player.entities:gotoAndTrigger('_6n2', { eventId = 415 })
        player.assert:hasQuest(log, quests.CARBUNCLE_DEBACLE)
        assert(player:getCharVar('CarbuncleDebacleProgress') == 1)
    end)
end)
