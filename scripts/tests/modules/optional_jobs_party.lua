-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: measured fights, party support. A Squadmates V2 Thief does the damage
-- against a level 75 monster that does not hit back; beside it stands no one, a Bard (Minuet and March), or a
-- Geomancer (Indi-Fury, Geo-Frailty on the monster). Written down: the Thief's damage, and how much of the time it
-- had the support's effect.
--
-- Measurements for the balance work (see optional_jobs_fights.lua). Run:
-- xi_test --file optional_jobs_party
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F
local needs = require('modules/custom/tests/lib_optional_switch').needs

local SECONDS = 300
local RUNS    = 2

local KARTIKA = { 19334, xi.slot.MAIN }
local BELL    = { xi.item.MATRE_BELL, xi.slot.RANGED }

local SETS =
{
    { num = 1, id = 'test.party.thf', name = 'Thief: weapon skills', job = 'THF',
        rules = { { on = true, target = 'SELF', cond = { 'TP_GTE', 1000 }, action = { 'ws', 'BEST' } } } },
    {
        num = 2, id = 'test.party.brd', name = 'Bard: Minuet and March', job = 'BRD',
        rules =
        {
            { on = true, target = 'MELEE', cond = { 'NOT_STATUS', 'MINUET' }, action = { 'family', 'VALOR_MINUET' } },
            { on = true, target = 'MELEE', cond = { 'NOT_STATUS', 'MARCH' }, action = { 'family', 'MARCH' } },
        },
    },
    {
        num = 3, id = 'test.party.geo', name = 'Geomancer: Indi-Fury, Geo-Frailty', job = 'GEO',
        rules =
        {
            { on = true, target = 'TARGET', conds = { { 'NOT_HAS_PET', of = 'SELF' } }, action = { 'spell', 'GEO_FRAILTY' } },
            { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'COLURE_ACTIVE' }, action = { 'spell', 'INDI_FURY' } },
        },
    },
    {
        num = 4, id = 'test.party.geo2', name = 'Geomancer: Geo-Fury on the Thief, Indi-Frailty', job = 'GEO',
        rules =
        {
            { on = true, target = 'MELEE', conds = { { 'NOT_HAS_PET', of = 'SELF' } }, action = { 'spell', 'GEO_FURY' } },
            { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'COLURE_ACTIVE' }, action = { 'spell', 'INDI_FRAILTY' } },
        },
    },
}

describe('Optional jobs fights: party support for a Thief #exhaustive', function()
    local player, sets

    before_each(function()
        F.startClock()
        sets = F.useRuleSets(SETS)
        player = F.player()
        for _, job in ipairs({ xi.job.DNC, xi.job.SCH, xi.job.GEO, xi.job.RUN }) do
            player:unlockJob(job)
        end

        M.hearRecruits()
    end)

    after_each(function()
        F.cleanUp(player)
        F.stopClock()
    end)

    -- effects: what the Thief or the monster should carry while the support works
    local function measure(label, support, onThief, onMonster)
        local rates, thiefShare, mobShare = {}, {}, {}
        local lastSupport
        for run = 1, RUNS do
            local mob = M.monster(player, { level = M.LEVEL, passive = true })
            local tally = M.tally(mob)
            local okMate, thf = M.callMate(player, { job = xi.job.THF, level = M.LEVEL, gear = M.wearing(M.AF1.THF, KARTIKA), set = sets[1] })
            assert(okMate, label .. ': ' .. tostring(thf) .. F.story())
            local helper
            if support then
                local okHelper, got = pcall(M.mate, player, support)
                assert(okHelper, label .. ': ' .. tostring(got) .. F.story())
                helper = got
                M.near(player, helper) -- (every support 10 yalms from the fight)
            end

            assert(M.engage(player, thf, mob, 40), label .. ': the Thief never joined the fight' .. F.story())
            local start = tally.by[thf.id] or 0
            local ticks, withThief, withMob = 0, 0, 0
            M.run(mob, SECONDS, function()
                local body = thf.body()
                if body == nil then
                    return
                end

                ticks = ticks + 1
                if onThief and body:hasStatusEffect(onThief) then
                    withThief = withThief + 1
                end

                if onMonster and mob:hasStatusEffect(onMonster) then
                    withMob = withMob + 1
                end
            end)

            rates[run] = ((tally.by[thf.id] or 0) - start) / SECONDS
            if run == 1 then
                M.keepStory(label)
            end
            thiefShare[run], mobShare[run] = ticks > 0 and 100 * withThief / ticks or 0, ticks > 0 and 100 * withMob / ticks or 0
            lastSupport = helper
            if run < RUNS then
                F.cleanUp(player)
            end
        end

        local casts, spent = {}, ''
        if lastSupport then
            for id, n in pairs(lastSupport.cast) do
                casts[#casts + 1] = string.format('%d x%d', id, n)
            end

            local body = lastSupport.body()
            spent = body and string.format('; its MP left %d of %d, %.0f yalms from the player', body:getMP(), body:getMaxMP(),
                body:checkDistance(player)) or ''
        end

        local mean, low, high = M.mean(rates)
        M.line('%-42s the Thief did %5.1f per second (runs %4.1f - %4.1f)   had the effect %3.0f %% of the time, the monster %3.0f %%   (last run: spells %s%s)',
            label, mean, low, high, (M.mean(thiefShare)), (M.mean(mobShare)), table.concat(casts, ', '), spent)
        return { dps = mean, helper = lastSupport }
    end

    it('the Thief alone', function()
        assert(measure('THF alone', nil).dps > 0, 'no damage' .. F.story())
    end)

    it('with a Bard', function()
        local r = measure('THF + BRD (Minuet, March)', { job = xi.job.BRD, level = M.LEVEL, gear = M.wearing(M.AF1.BRD), set = sets[2] }, xi.effect.MINUET)
        assert(r.dps > 0 and next(r.helper.cast) ~= nil, 'the Bard sang nothing' .. F.story())
    end)

    needs(it, 'GEO')('with a Geomancer: Indi-Fury around itself, Geo-Frailty on the monster', function()
        local r = measure('THF + GEO AF+1 (Indi-Fury, Geo-Frailty)', { job = xi.job.GEO, level = M.LEVEL, gear = M.wearing(M.AF1.GEO, BELL), set = sets[3] },
            xi.effect.GEO_ATTACK_BOOST, xi.effect.GEO_DEFENSE_DOWN)
        assert(r.dps > 0 and next(r.helper.cast) ~= nil, 'the Geomancer cast nothing' .. F.story())
    end)

    needs(it, 'GEO')('with a Geomancer in relic: Geo-Fury on the Thief, Indi-Frailty', function()
        local r = measure('THF + GEO relic (Geo-Fury, Indi-Frailty)', { job = xi.job.GEO, level = M.LEVEL, gear = M.wearing(M.RELIC.GEO, BELL), set = sets[4] },
            xi.effect.GEO_ATTACK_BOOST, xi.effect.GEO_DEFENSE_DOWN)
        assert(r.dps > 0 and next(r.helper.cast) ~= nil, 'the Geomancer cast nothing' .. F.story())
    end)

    needs(it, 'GEO')('with a Geomancer: Geo-Fury on the Thief, Indi-Frailty', function()
        local r = measure('THF + GEO AF+1 (Geo-Fury, Indi-Frailty)', { job = xi.job.GEO, level = M.LEVEL, gear = M.wearing(M.AF1.GEO, BELL), set = sets[4] },
            xi.effect.GEO_ATTACK_BOOST, xi.effect.GEO_DEFENSE_DOWN)
        assert(r.dps > 0 and next(r.helper.cast) ~= nil, 'the Geomancer cast nothing' .. F.story())
    end)
end)
