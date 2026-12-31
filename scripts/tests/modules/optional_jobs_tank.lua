-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: measured fights, tanking. A Squadmates V2 tank (Paladin or Rune
-- Fencer, support job Warrior) keeps a level 75 monster on itself while the player pulls hate away with Provoke every
-- 30 seconds. Two kinds of fight: the monster only hits, or it also casts Fire III on whoever it is fighting every
-- 15 seconds. Written down: how much of the time the monster was on the tank, what the tank took, its lowest HP.
--
-- Measurements for the balance work (see optional_jobs_fights.lua). Run:
-- xi_test --file optional_jobs_tank
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F
local needs = require('modules/custom/tests/lib_optional_switch').needs

local SECONDS = 240
local RUNS    = 3

local SWORD  = { 17753, xi.slot.MAIN }             -- Organics, sword, level 75, Paladin and Rune Fencer
local SHIELD = { xi.item.KITE_SHIELD, xi.slot.SUB }
local ALGOL  = { 18385, xi.slot.MAIN }             -- great sword, level 75

-- What level 75 tank gear gives, in round numbers, laid on both tanks alike: without it they fall, and a tank on the
-- floor says nothing about the job.
local GEARED = { { xi.mod.DEF, 150 }, { xi.mod.VIT, 25 }, { xi.mod.HP, 300 }, { xi.mod.ATT, 40 }, { xi.mod.ACC, 30 } }

local function ws()
    return { on = true, target = 'SELF', cond = { 'TP_GTE', 1000 }, action = { 'ws', 'BEST' } }
end

local SETS =
{
    {
        num = 1, id = 'test.tank.pld', name = 'Paladin tank', job = 'PLD',
        rules =
        {
            { on = true, target = 'TARGET', cond = { 'NOT_HAS_TOP_ENMITY' }, action = { 'ja', 'PROVOKE' } },
            { on = true, target = 'TARGET', cond = { 'NOT_STATUS', 'FLASH' }, action = { 'spell', 'FLASH' } },
            { on = true, target = 'SELF', cond = { 'HPP_LT', 40 }, cond2 = { 'NOT_STATUS', 'SENTINEL' }, action = { 'ja', 'SENTINEL' } },
            { on = true, target = 'SELF', cond = { 'HPP_LT', 60 }, action = { 'family', 'CURE' } },
            { on = true, target = 'TARGET', cond = { 'CASTING_MA' }, action = { 'ja', 'SHIELD_BASH' } },
            ws(),
        },
    },
    {
        num = 2, id = 'test.tank.run', name = 'Rune Fencer tank', job = 'RUN',
        rules =
        {
            { on = true, target = 'SELF', cond = { 'NO_MAX_RUNE' }, action = { 'ja', 'UNDA' } }, -- (water runes: against fire)
            { on = true, target = 'TARGET', cond = { 'NOT_HAS_TOP_ENMITY' }, action = { 'ja', 'PROVOKE' } },
            { on = true, target = 'TARGET', cond = { 'NOT_STATUS', 'FLASH' }, action = { 'spell', 'FLASH' } },
            { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'FOIL' }, action = { 'spell', 'FOIL' } },
            { on = true, target = 'SELF', conds = { { 'HAS_RUNES' }, { 'NOT_STATUS', 'VALLATION' } }, action = { 'ja', 'VALLATION' } },
            { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'SWORDPLAY' }, action = { 'ja', 'SWORDPLAY' } },
            { on = true, target = 'SELF', cond = { 'HPP_LT', 60 }, action = { 'ja', 'VIVACIOUS_PULSE' } },
            ws(),
        },
    },
}

describe('Optional jobs fights: tanking a level 75 monster #exhaustive', function()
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

    local function measure(label, job, set, gear, magic, armour)
        local held, physical, magical, low, fell = {}, {}, {}, 100, 0
        local started, finished, stopped = 0, 0, 0
        local last
        for run = 1, RUNS do
            local mob = M.monster(player, { level = M.LEVEL })
            local okMate, m = M.callMate(player, { job = job, sub = xi.job.WAR, level = M.LEVEL, gear = gear, set = set })
            assert(okMate, label .. ': ' .. tostring(m) .. F.story())
            F.advance(4)
            if m.body() == nil then
                F.note('the tank is not there after its call: called again')
                F.cleanUp(player)
                okMate, m = M.callMate(player, { job = job, sub = xi.job.WAR, level = M.LEVEL, gear = gear, set = set })
                assert(okMate and m.body() ~= nil, label .. ': the tank did not come twice' .. F.story())
            end

            assert(M.worn(m, armour) == 5, label .. ': the tank wears ' .. M.worn(m, armour) .. ' of 5 pieces' .. F.story())
            m.body():setHP(m.body():getMaxHP())
            assert(M.engage(player, m, mob, 40), label .. ': the mate never joined the fight' .. F.story())
            local taken = M.takenByKind(m.body())
            local onTank, ticks, nextProvoke, nextSpell = 0, 0, 20, 10
            M.run(mob, SECONDS, function(gone)
                local body = m.body()
                if body == nil or not body:isAlive() then
                    return
                end

                ticks = ticks + 1
                local target = mob:getTarget()
                if target ~= nil and target:getID() == m.id then
                    onTank = onTank + 1
                end

                if gone >= nextProvoke then
                    nextProvoke = nextProvoke + 30
                    player:resetRecasts()
                    player.actions:useAbility(mob, xi.jobAbility.PROVOKE)
                end

                if magic and gone >= nextSpell and target ~= nil then
                    nextSpell = nextSpell + 15
                    started = started + 1
                    mob:castSpell(xi.magic.spell.FIRE_III, target)
                end
            end)

            finished, stopped = finished + mob:getLocalVar('TEST_CAST'), stopped + mob:getLocalVar('TEST_STOPPED')
            held[run] = ticks > 0 and 100 * onTank / ticks or 0
            physical[run], magical[run] = taken.physical * 60 / SECONDS, taken.magical * 60 / SECONDS
            low = math.min(low, taken.low)
            local body = m.body()
            if body == nil or not body:isAlive() then
                fell = fell + 1
            end

            last = m
            if run < RUNS then
                F.cleanUp(player)
            end
        end

        local uses = {}
        for id, n in pairs(last.used) do
            uses[#uses + 1] = string.format('%d x%d', id, n)
        end

        local casts = {}
        for id, n in pairs(last.cast) do
            casts[#casts + 1] = string.format('%d x%d', id, n)
        end

        M.line('%-32s monster on the tank %3.0f %% of the time   taken per minute: physical %4.0f, magical %4.0f   lowest HP %3d %%   fell %d of %d   Fire III asked %d, finished %d, stopped %d   (last run: abilities %s; spells %s)',
            label, (M.mean(held)), (M.mean(physical)), (M.mean(magical)), low, fell, RUNS, started, finished, stopped, table.concat(uses, ', '), table.concat(casts, ', '))
        return { held = (M.mean(held)), m = last }
    end

    -- label, job, Rule Set, weapon pieces, armour
    local CASES =
    {
        { 'PLD/WAR Gallant +1', xi.job.PLD, 1, { SWORD, SHIELD }, M.AF1.PLD },
        { 'RUN/WAR Runeist\'s +1', xi.job.RUN, 2, { ALGOL }, M.AF1.RUN },
        { 'RUN/WAR Sigil (relic)', xi.job.RUN, 2, { ALGOL }, M.RELIC.RUN },
    }

    for _, magic in ipairs({ false, true }) do
        for _, case in ipairs(CASES) do
            needs(it, case[2] == xi.job.RUN and 'RUN' or 'PLD')(case[1] .. (magic and ', hits and Fire III' or ', hits only'), function()
                local gear = M.wearing(case[5], unpack(case[4]))
                local r = measure(string.format('%-24s %s', case[1], magic and 'magic' or 'hits '), case[2], sets[case[3]], gear, magic, case[5])
                assert(r.held > 0, 'the tank never held the monster' .. F.story())
            end)
        end
    end
end)
