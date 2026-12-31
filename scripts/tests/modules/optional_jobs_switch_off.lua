-----------------------------------
-- XI: Forever Offline (2026-12-26) optional jobs: a switch turned OFF again while a character or a squad mate is on the job.
-- The owner: "test it". Run with both switches off: every test here sets up what a world looks like after the switch
-- went off (a player whose main job is one of the four, a mate asked to come as one) and writes down what happens.
-- With a switch on the tests only say so.
-- Run: xi_test --file optional_jobs_switch_off with XI_MAIN_ENABLE_SCH_DNC=0 and XI_MAIN_ENABLE_GEO_RUN=0 in the environment
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F

local function on(key)
    local v = xi.settings.main[key]
    return v == true or (type(v) == 'number' and v ~= 0)
end

local JOBS =
{
    { job = xi.job.DNC, name = 'Dancer',      setting = 'ENABLE_SCH_DNC', ability = xi.jobAbility.DRAIN_SAMBA, spell = nil },
    { job = xi.job.SCH, name = 'Scholar',     setting = 'ENABLE_SCH_DNC', ability = xi.jobAbility.LIGHT_ARTS,  spell = xi.magic.spell.GEOHELIX },
    { job = xi.job.GEO, name = 'Geomancer',   setting = 'ENABLE_GEO_RUN', ability = xi.jobAbility.FULL_CIRCLE, spell = xi.magic.spell.INDI_FURY },
    { job = xi.job.RUN, name = 'Rune Fencer', setting = 'ENABLE_GEO_RUN', ability = xi.jobAbility.IGNIS,       spell = xi.magic.spell.FOIL },
}

describe('Optional jobs: the switch is off and someone is still on the job', function()
    local player

    before_each(function()
        F.startClock()
        F.useRuleSets({})
        player = F.player()
        for job = 7, 22 do
            player:unlockJob(job)
        end

        M.hearRecruits()
    end)

    after_each(function()
        F.cleanUp(player)
        F.stopClock()
    end)

    for _, j in ipairs(JOBS) do
        it(j.name .. ': a player on the job', function()
            if on(j.setting) then
                M.line('OFF %-11s (its switch is on in this run: nothing to see)', j.name)
                return
            end

            local p = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = j.job, level = 75 })
            xi.test.world:tick()
            local okAbility, ability = pcall(GetAbility, j.ability)
            local taught = xi.optionalUnlock.teach(p, true)
            local hp, mp = p:getMaxHP(), p:getMaxMP()
            -- its abilities and spells are gone, the character stands and can leave the job
            assert(p:getMainJob() == j.job, 'the main job changed by itself to ' .. p:getMainJob())
            assert(not (okAbility and ability ~= nil), 'an ability of the job is still loaded')
            assert(taught == 0 and (j.spell == nil or not p:hasSpell(j.spell)), 'a spell of the job was taught')
            assert(hp > 0, 'no HP')
            p:changeJob(xi.job.WAR)
            xi.test.world:tick()
            assert(p:getMainJob() == xi.job.WAR, 'the character cannot leave the job')
            local status = table.concat(xi.optionalAf.lines(p), ' ')
            M.line('OFF %-11s player: stays on the job with %d HP and %d MP, no abilities, no own spells; changes to Warrior: %s; !af then: %s',
                j.name, hp, mp, tostring(p:getMainJob() == xi.job.WAR), status:sub(1, 60))
        end)

        it(j.name .. ': a squad mate asked to come as the job', function()
            if on(j.setting) then
                return
            end

            -- (the test's helper stops with an error when the mate does not come: that is the expected answer here)
            local ran, called, m = pcall(M.callMate, player, { job = j.job, level = 75 })
            local body = (ran and called and type(m) == 'table') and m.body() or nil
            local said = ''
            for _, line in ipairs(M.told) do
                if line:find('switched off', 1, true) then
                    said = line
                end
            end

            M.line('OFF %-11s mate: comes %s; the server said: %s', j.name, tostring(body ~= nil), said ~= '' and said:sub(1, 170) or '(nothing about the switch)')
            assert(body == nil or body:getMainJob() ~= j.job, 'a mate is out as a closed job')
            assert(said ~= '', 'the player is not told why the mate stays home')        end)
    end
end)