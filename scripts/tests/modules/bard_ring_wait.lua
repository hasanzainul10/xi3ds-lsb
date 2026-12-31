-----------------------------------
-- The Circle of Time. Test the installed era handler and the late wait override together.
-----------------------------------
local moduleTest = require('scripts.tests.helpers.modules')

describe('Bard star ring purification', function()
    local config = 'modules/custom/lua/quest_waits_config'
    local savedLoader, savedConfig
    local player, quest, snow
    local now, midnight, short
    local boundary = 1767193200 -- 2026-01-01 00:00 JST

    before_each(function()
        savedLoader, savedConfig = package.preload[config], package.loaded[config]
        short = true
        package.preload[config] = function()
            return { short = short }
        end

        player = xi.test.world:spawnPlayer({ zone = xi.zone.XARCABARD, job = xi.job.BRD, level = 60 })
        player:addQuest(xi.questLog.JEUNO, xi.quest.id.jeuno.THE_CIRCLE_OF_TIME)
        quest = moduleTest.container('scripts/quests/jeuno/The_Circle_of_Time')
        quest:setVar(player, 'Prog', 3)
        snow = quest.sections[2][xi.zone.XARCABARD]
        now, midnight = boundary - 30, boundary
        stub('GetSystemTime', function()
            return now
        end)
        stub('QW_REAL_JST_MIDNIGHT', function()
            return midnight
        end)
    end)

    after_each(function()
        package.preload[config], package.loaded[config] = savedLoader, savedConfig
    end)

    local function checkWait(expected)
        local trigger = snow['Perennial_Snow'].onTrigger
        assert(trigger(player, nil).id == 3)
        snow.onEventFinish[3](player, 3, -1, nil)
        assert(quest:getVar(player, 'Buried') == 0)
        snow.onEventFinish[3](player, 3, 0, nil)
        local deadline = quest:getVar(player, 'Buried')
        assert(deadline == expected, string.format('expected %d, got %d', expected, deadline))
        short = not short -- existing burials retain their original deadline
        now = expected - 1
        assert(trigger(player, nil).id ~= 2, 'ring became available too soon')
        now = expected
        assert(trigger(player, nil).id == 2, 'ring still unavailable at the deadline')
        snow.onEventFinish[2](player, 2, 0, nil)
        assert(quest:getVar(player, 'Prog') == 4)
    end

    it('waits only until midnight for a short burial just before midnight', function()
        checkWait(boundary)
    end)

    it('waits an hour for a short burial just after midnight', function()
        now, midnight = boundary + 30, boundary + 86400
        checkWait(now + 3600)
    end)

    it('keeps the midnight deadline with short waits disabled', function()
        now, midnight, short = boundary + 30, boundary + 86400, false
        checkWait(midnight)
    end)
end)
