-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: measured fights, damage. A Squadmates V2 mate of each job, called the
-- way it is in play, fights a level 75 monster that does not hit back by a Rule Set of its own, several times; what it
-- did is written down (result.ps1 shows the lines). Nothing here tells a mate what to do: only the player and the
-- monster are steered.
--
-- These are measurements for the balance work, with wide limits: a job that does nothing at all fails, the numbers
-- themselves are read by a person. Helpers: modules/custom/tests/lib_optional_fight.lua.
-- Run: xi_test --file optional_jobs_fights
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F
local needs = require('modules/custom/tests/lib_optional_switch').needs

local SECONDS = 300
local RUNS    = 3

-- the same weapon for the two jobs of a comparison
local KARTIKA = { 19334, xi.slot.MAIN } -- dagger, level 75, Thief and Dancer
local ALGOL   = { 18385, xi.slot.MAIN } -- great sword, level 75, Paladin and Rune Fencer

-- What level 75 gear gives a melee job, in round numbers, laid on every mate of a "geared" fight alike: without it the
-- swings are so weak that anything that does not grow with gear (Lunge, Swipe) looks far too big.
local GEARED = { { xi.mod.ATT, 80 }, { xi.mod.ACC, 40 }, { xi.mod.STR, 25 }, { xi.mod.DEX, 25 }, { xi.mod.HASTE_GEAR, 1200 } }

local function ws(tp)
    return { on = true, target = 'SELF', cond = { 'TP_GTE', tp or 1000 }, action = { 'ws', 'BEST' } }
end

local SETS =
{
    { num = 1, id = 'test.thf.ws', name = 'Thief: weapon skills', job = 'THF', rules = { ws() } },
    {
        num = 2, id = 'test.thf.sa', name = 'Thief: Sneak Attack + weapon skills', job = 'THF',
        rules =
        {
            { on = true, target = 'SELF', cond = { 'TP_GTE', 1000 }, cond2 = { 'NOT_STATUS', 'SNEAK_ATTACK' }, action = { 'ja', 'SNEAK_ATTACK' } },
            ws(),
        },
    },
    { num = 3, id = 'test.dnc.ws', name = 'Dancer: weapon skills', job = 'DNC', rules = { ws() } },
    {
        num = 4, id = 'test.dnc.full', name = 'Dancer: samba, steps, weapon skills', job = 'DNC',
        rules =
        {
            { on = true, target = 'PARTY', conds = { { 'HPP_LT', 60 }, { 'TP_GTE', 500, of = 'SELF' } }, action = { 'ja', 'CURING_WALTZ_III' } },
            { on = true, target = 'SELF', conds = { { 'NO_SAMBA' }, { 'TP_GTE', 350 } }, action = { 'ja', 'HASTE_SAMBA' } },
            ws(1000),
            { on = true, target = 'TARGET', conds = { { 'TP_GTE', 300, of = 'SELF' } }, action = { 'ja', 'BOX_STEP' }, retry = 30 },
        },
    },
    { num = 5, id = 'test.pld.ws', name = 'Paladin: weapon skills', job = 'PLD', rules = { ws() } },
    { num = 8, id = 'test.drk.ws', name = 'Dark Knight: weapon skills', job = 'DRK', rules = { ws() } },
    { num = 9, id = 'test.war.ws', name = 'Warrior: weapon skills', job = 'WAR', rules = { ws() } },
    { num = 6, id = 'test.run.ws', name = 'Rune Fencer: weapon skills', job = 'RUN', rules = { ws() } },
    {
        num = 7, id = 'test.run.full', name = 'Rune Fencer: runes, Lunge, Swipe', job = 'RUN',
        rules =
        {
            { on = true, target = 'SELF', cond = { 'NO_MAX_RUNE' }, action = { 'ja', 'IGNIS' } },
            { on = true, target = 'TARGET', conds = { { 'HAS_RUNES', of = 'SELF' } }, action = { 'ja', 'LUNGE' } },
            { on = true, target = 'TARGET', conds = { { 'HAS_RUNES', of = 'SELF' } }, action = { 'ja', 'SWIPE' } },
            ws(),
        },
    },
}

describe('Optional jobs fights: damage against a level 75 monster #exhaustive', function()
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

    -- one mate against the monster, RUNS times; writes the mean and the spread
    local function measure(label, job, set, weapon, armour)
        local rates, skills, abilities, swings = {}, 0, 0, 0
        local last
        for run = 1, RUNS do
            local mob = M.monster(player, { level = M.LEVEL, passive = true })
            local tally = M.tally(mob)
            local okMate, m = M.callMate(player, { job = job, level = M.LEVEL, gear = M.wearing(armour, weapon), set = set })
            assert(okMate, label .. ': ' .. tostring(m) .. F.story())
            if armour then
                assert(M.worn(m, armour) == 5, label .. ': the mate wears ' .. M.worn(m, armour) .. ' of 5 pieces' .. F.story())
            end

            assert(M.engage(player, m, mob, 40), label .. ': the mate never joined the fight' .. F.story())
            local start = tally.by[m.id] or 0
            M.run(mob, SECONDS)
            rates[run] = ((tally.by[m.id] or 0) - start) / SECONDS
            if rates[run] < 2 then
                local b = m.body()
                F.note('ODD RUN: %.1f per second. The mate: %s, engaged %s, HP %s, TP %s, %s yalms from the monster, the monster alive %s HP %d; the player engaged %s',
                    rates[run], b and 'there' or 'GONE', b and tostring(b:isEngaged()) or '-', b and b:getHP() or '-', b and b:getTP() or '-',
                    b and string.format('%.1f', b:checkDistance(mob)) or '-', tostring(mob:isAlive()), mob:getHP(), tostring(player:isEngaged()))
                M.keepStory(label .. ' run ' .. run)
            end
            skills, swings = skills + m.skills, swings + m.swings
            for _, n in pairs(m.used) do
                abilities = abilities + n
            end

            last = m
            if run < RUNS then
                F.cleanUp(player)
            end
        end

        local mean, low, high = M.mean(rates)
        M.line('%-42s %5.1f damage per second (runs %4.1f - %4.1f; %d x %d s)   per run: swings %d, weapon skills %.1f, abilities %.1f',
            label, mean, low, high, RUNS, SECONDS, swings / RUNS, skills / RUNS, abilities / RUNS)
        return { dps = mean, m = last, skills = skills, abilities = abilities }
    end

    -- label, job, the Rule Set's id, weapon
    local CASES =
    {
        { 'THF  Kartika, WS', xi.job.THF, 'test.thf.ws', KARTIKA },
        { 'DNC  Kartika, WS', xi.job.DNC, 'test.dnc.ws', KARTIKA },
        { 'DNC  Kartika, Haste Samba + Box Step + WS', xi.job.DNC, 'test.dnc.full', KARTIKA, ability = xi.jobAbility.HASTE_SAMBA },
        { 'WAR  Algol, WS', xi.job.WAR, 'test.war.ws', ALGOL },
        { 'DRK  Algol, WS', xi.job.DRK, 'test.drk.ws', ALGOL },
        { 'PLD  Algol, WS', xi.job.PLD, 'test.pld.ws', ALGOL },
        { 'RUN  Algol, WS', xi.job.RUN, 'test.run.ws', ALGOL },
        { 'RUN  Algol, runes + Lunge + Swipe + WS', xi.job.RUN, 'test.run.full', ALGOL, ability = xi.jobAbility.LUNGE },
    }

    local function setOf(id)
        for _, set in ipairs(sets) do
            if set.id == id then
                return set
            end
        end
    end

    local NAMES = { [xi.job.THF] = 'THF', [xi.job.DNC] = 'DNC', [xi.job.WAR] = 'WAR', [xi.job.DRK] = 'DRK', [xi.job.PLD] = 'PLD', [xi.job.RUN] = 'RUN' }
    -- (the weapon-only pass was measured on 2026-12-25; MODES = { 'weapon', 'AF+1', 'relic' } runs it again)
    local MODES = { 'AF+1', 'relic' }
    for _, mode in ipairs(MODES) do
        for _, case in ipairs(CASES) do
            local armour = (mode == 'AF+1' and M.AF1[NAMES[case[2]]]) or (mode == 'relic' and M.RELIC[NAMES[case[2]]]) or nil
            if mode == 'weapon' or armour then
            needs(it, NAMES[case[2]])(mode .. ': ' .. case[1], function()
                local r = measure(string.format('%-7s ', mode) .. case[1], case[2], setOf(case[3]), case[4], armour)
                assert(r.dps > 0, 'no damage' .. F.story())
                if case.ability then
                    assert(F.uses(r.m, case.ability) > 0, 'the mate never used ability ' .. case.ability .. F.story())
                end
            end)
            end
        end
    end
end)
