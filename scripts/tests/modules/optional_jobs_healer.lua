-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: measured fights, healing. The player (a level 75 Warrior that cannot
-- die) is hit by a level 75 monster; a Squadmates V2 healer keeps it up by its Rule Set: a White Mage, or a Scholar
-- under Light Arts and Addendum: White. Written down: the player's HP over the fight, what the healer spent and cast.
--
-- Measurements for the balance work (see optional_jobs_fights.lua). Run:
-- xi_test --file optional_jobs_healer
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F
local needs = require('modules/custom/tests/lib_optional_switch').needs

local SECONDS = 240
local RUNS    = 3

local SETS =
{
    {
        num = 1, id = 'test.heal.whm', name = 'White Mage healer', job = 'WHM',
        rules =
        {
            { on = true, target = 'PARTY', cond = { 'HPP_LT', 75 }, action = { 'curefit' } }, -- (the Cure tier that fits what is missing)
            { on = true, target = 'PARTY', conds = { { 'HPP_LT', 90 }, { 'NOT_STATUS', 'REGEN' } }, action = { 'spell', 'REGEN_III' } },
        },
    },
    {
        num = 2, id = 'test.heal.sch', name = 'Scholar healer', job = 'SCH',
        rules =
        {
            { on = true, target = 'SELF', conds = { { 'NOT_STATUS', 'LIGHT_ARTS' }, { 'NOT_STATUS', 'ADDENDUM_WHITE' } }, action = { 'ja', 'LIGHT_ARTS' } },
            { on = true, target = 'SELF', cond = { 'STATUS', 'LIGHT_ARTS' }, action = { 'ja', 'ADDENDUM_WHITE' } },
            { on = true, target = 'PARTY', cond = { 'HPP_LT', 75 }, action = { 'curefit' } }, -- (the Cure tier that fits what is missing)
            { on = true, target = 'PARTY', conds = { { 'HPP_LT', 90 }, { 'NOT_STATUS', 'REGEN' } }, action = { 'spell', 'REGEN_III' } },
        },
    },
}

describe('Optional jobs fights: healing a player under attack #exhaustive', function()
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

    local function measure(label, job, set, damage, armour)
        local average, lows, spent, takenRate = {}, {}, {}, {}
        local cures, healerHits, onPlayer, allTicks = 0, 0, 0, 0
        local healed = {}
        local last
        for run = 1, RUNS do
            local mob = M.monster(player, { level = M.LEVEL, damage = damage })
            local okMate, m = M.callMate(player, { job = job, level = M.LEVEL, set = set, gear = M.wearing(armour) })
            assert(okMate, label .. ': ' .. tostring(m) .. F.story())
            F.advance(4)
            if m.body() == nil then
                F.cleanUp(player)
                okMate, m = M.callMate(player, { job = job, level = M.LEVEL, set = set, gear = M.wearing(armour) })
                assert(okMate and m.body() ~= nil, label .. ': the healer did not come twice' .. F.story())
            end
            M.near(player, m) -- (both healers 10 yalms from the fight: see lib_optional_fight.lua M.near)
            -- a healer need not swing: the player fights, the mate is given time to take its place
            pcall(M.engage, player, m, mob, 15)
            assert(player:isEngaged(), label .. ': the player is not fighting' .. F.story())

            local taken = M.takenByKind(player)
            local healerTaken = M.takenByKind(m.body())
            local sum, ticks, low, mpSpent = 0, 0, 100, 0
            local hpBefore, hpHealed = player:getHP(), 0
            m.body():setMP(m.body():getMaxMP()) -- (both healers start full: a mate comes with what it had)
            local mp = m.body():getMP()
            local mpStart = mp
            M.run(mob, SECONDS, function()
                local body = m.body()
                if body == nil then
                    return
                end

                -- the monster stays on the player: a healer that is hit heals nobody, and that is a tank's matter
                mob:addEnmity(player, 300, 300)
                local target = mob:getTarget()
                allTicks = allTicks + 1
                if target ~= nil and target:getID() == player:getID() then
                    onPlayer = onPlayer + 1
                end

                -- what was given back: every rise of the player's HP (a cure, a Regen tick)
                local hpNow = player:getHP()
                if hpNow > hpBefore then
                    hpHealed = hpHealed + (hpNow - hpBefore)
                end

                hpBefore = hpNow
                ticks = ticks + 1
                local hpp = player:getHPP()
                sum = sum + hpp
                low = math.min(low, hpp)
                local now = body:getMP()
                if now < mp then
                    mpSpent = mpSpent + (mp - now)
                end

                mp = now
            end)

            F.note('healer MP at the start %d', mpStart)
            average[run], lows[run], spent[run] = ticks > 0 and sum / ticks or 0, low, mpSpent
            healed[run] = hpHealed
            if run == 1 then
                M.keepStory(label)
            end
            takenRate[run] = (taken.physical + taken.magical) * 60 / SECONDS
            healerHits = healerHits + healerTaken.hits
            for _, n in pairs(m.cast) do
                cures = cures + n
            end
            last = m
            if run < RUNS then
                F.cleanUp(player)
            end
        end

        local casts = {}
        for id, n in pairs(last.cast) do
            casts[#casts + 1] = string.format('%d x%d', id, n)
        end

        local uses = {}
        for id, n in pairs(last.used) do
            uses[#uses + 1] = string.format('%d x%d', id, n)
        end

        local _, lowest = M.mean(lows)
        M.line('%-30s the player took %4.0f per minute   its HP: average %3.0f %%, lowest %3.0f %%   healed %5.0f HP per fight, %.2f HP per MP   healer MP spent %4.0f of %d, left %d   spells per run %.1f, the healer was hit %d times, the monster on the player %.0f %%   (last run: spells %s; abilities %s)',
            label, (M.mean(takenRate)), (M.mean(average)), lowest, (M.mean(healed)), (M.mean(healed)) / math.max(1, (M.mean(spent))), (M.mean(spent)), last.body():getMaxMP(), last.body():getMP(), cures / RUNS, healerHits, allTicks > 0 and 100 * onPlayer / allTicks or 0,
            table.concat(casts, ', '), table.concat(uses, ', '))
        return { average = (M.mean(average)), m = last }
    end

    for _, damage in ipairs({ 15, 30 }) do
        it('White Mage, monster damage ' .. damage, function()
            local r = measure('WHM Healer\'s +1 (damage ' .. damage .. ')', xi.job.WHM, sets[1], damage, M.AF1.WHM)
            assert(next(r.m.cast) ~= nil, 'the White Mage cast nothing' .. F.story())
        end)

        needs(it, 'SCH')('Scholar, monster damage ' .. damage, function()
            local r = measure('SCH Scholar\'s +1 (damage ' .. damage .. ')', xi.job.SCH, sets[2], damage, M.AF1.SCH)
            assert(next(r.m.cast) ~= nil, 'the Scholar cast nothing' .. F.story())
        end)
    end
end)
