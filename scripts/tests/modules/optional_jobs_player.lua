-----------------------------------
-- XI: Forever Offline (2026-12-28) optional jobs: what a PLAYER on the job still lacked.
--   Maat's trial at level 70: each of the four jobs takes the trial of an era job (LB05_1_Shattering_Stars.lua
--   xi.maatTrial), only while its switch is on.
--   A Geomancer without a handbell gets a Matre Bell again (optional_jobs_unlock.lua xi.optionalUnlock.bellAgain).
-- Run: xi_test --file optional_jobs_player   (and with with XI_MAIN_ENABLE_SCH_DNC=0 and XI_MAIN_ENABLE_GEO_RUN=0 in the environment)
-----------------------------------
local function on(key)
    local v = xi.settings.main[key]
    return v == true or (type(v) == 'number' and v ~= 0)
end

local TRIALS =
{
    { job = xi.job.DNC, as = xi.job.THF, setting = 'ENABLE_SCH_DNC', name = 'Dancer' },
    { job = xi.job.SCH, as = xi.job.BLM, setting = 'ENABLE_SCH_DNC', name = 'Scholar' },
    { job = xi.job.GEO, as = xi.job.RDM, setting = 'ENABLE_GEO_RUN', name = 'Geomancer' },
    { job = xi.job.RUN, as = xi.job.PLD, setting = 'ENABLE_GEO_RUN', name = 'Rune Fencer' },
}

describe('Optional jobs: the player at level 70 and a Geomancer\'s bell', function()
    it('the era jobs take their own trial, as before', function()
        assert(type(xi.maatTrial) == 'table', 'xi.maatTrial is not there: the quest file did not load')
        for job = 1, 15 do
            assert(xi.maatTrial.jobFor(job) == job, 'job ' .. job .. ' takes the trial of ' .. tostring(xi.maatTrial.jobFor(job)))
        end

        for job = 16, 18 do
            assert(xi.maatTrial.jobFor(job) == nil, 'Blue Mage, Corsair and Puppetmaster have quests of their own: job ' .. job)
        end
    end)

    for _, t in ipairs(TRIALS) do
        it(t.name .. ': Maat\'s trial follows the job\'s switch', function()
            local player = xi.test.world:spawnPlayer({ zone = xi.zone.RULUDE_GARDENS, job = t.job, level = 70 })
            local era    = xi.test.world:spawnPlayer({ zone = xi.zone.RULUDE_GARDENS, job = t.as, level = 70 })
            xi.test.world:tick()
            if on(t.setting) then
                assert(xi.maatTrial.jobFor(t.job) == t.as, 'the trial is ' .. tostring(xi.maatTrial.jobFor(t.job)))
                assert(xi.maatTrial.fits(player, t.as), 'the player does not fit its trial')
                assert(not xi.maatTrial.fits(player, xi.job.WAR), 'the player fits another job\'s trial')
            else
                assert(xi.maatTrial.jobFor(t.job) == nil, 'a trial with the switch off')
                assert(not xi.maatTrial.fits(player, t.as), 'the player fits a trial with the switch off')
            end

            assert(xi.maatTrial.fits(era, t.as), 'the era job no longer fits its own trial')
        end)
    end

    it('a Geomancer without a handbell gets a Matre Bell, once', function()
        local geo = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.GEO, level = 40 })
        xi.test.world:tick()
        if not on('ENABLE_GEO_RUN') then
            assert(not geo:hasItem(xi.item.MATRE_BELL), 'a bell with the switch off')
            assert(xi.optionalUnlock.bellAgain(geo) == false, 'a bell is given with the switch off')
            return
        end

        -- (the log in asks the same function; a test character may have passed it already)
        local first = xi.optionalUnlock.bellAgain(geo)
        assert(geo:hasItem(xi.item.MATRE_BELL), 'no Matre Bell (given now: ' .. tostring(first) .. ')')
        assert(xi.optionalUnlock.bellAgain(geo) == false, 'a second bell')
        local war = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.WAR, level = 40 })
        xi.test.world:tick()
        assert(not war:hasItem(xi.item.MATRE_BELL) and xi.optionalUnlock.bellAgain(war) == false, 'a Warrior got a bell')
    end)
end)
