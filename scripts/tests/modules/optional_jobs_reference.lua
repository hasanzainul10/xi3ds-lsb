-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: the reference. Every job as a Squadmates V2 mate in its own artifact
-- armour, artifact +1 and relic armour, with one ordinary level 70-75 weapon of its best skill, against a level 75
-- monster that does not hit back. The 18 jobs of the era fight by their Stock Rule Set (what a mate does when the player
-- chose nothing); Dancer, Scholar, Geomancer and Rune Fencer have no Stock set yet and use the ones below.
--
-- Written down: the damage per second of the mate and its pet. It says where the four new jobs stand among the old ones
-- as damage dealers, and what each tier of gear is worth. It does not say how well a job heals, tanks or supports.
-- Gear and weapons: modules/custom/tests/job_gear_sets_data.lua (modules/custom/tools/gen_job_sets.py).
-- Run: xi_test --file optional_jobs_reference   (about an hour)
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F
local needs = require('modules/custom/tests/lib_optional_switch').needs
local SETS_OF = require('modules/custom/tests/job_gear_sets_data')

local SECONDS = 300
local RUNS    = 2

local ORDER = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP',
                'DNC', 'SCH', 'GEO', 'RUN' }
local KINDS = { { 'af', 'AF' }, { 'af1', 'AF+1' }, { 'relic', 'relic' } }

local function ws()
    return { on = true, target = 'SELF', cond = { 'TP_GTE', 1000 }, action = { 'ws', 'BEST' } }
end

-- the four jobs without a Stock set
local OWN =
{
    {
        num = 1, id = 'ref.dnc', name = 'Dancer', job = 'DNC',
        rules =
        {
            { on = true, target = 'PARTY', conds = { { 'HPP_LT', 60 }, { 'TP_GTE', 500, of = 'SELF' } }, action = { 'ja', 'CURING_WALTZ_III' } },
            { on = true, target = 'SELF', conds = { { 'NO_SAMBA' }, { 'TP_GTE', 350 } }, action = { 'ja', 'HASTE_SAMBA' } },
            ws(),
            { on = true, target = 'TARGET', conds = { { 'TP_GTE', 300, of = 'SELF' } }, action = { 'ja', 'BOX_STEP' }, retry = 30 },
        },
    },
    {
        num = 2, id = 'ref.sch', name = 'Scholar', job = 'SCH',
        rules =
        {
            { on = true, target = 'SELF', conds = { { 'NOT_STATUS', 'DARK_ARTS' }, { 'NOT_STATUS', 'ADDENDUM_BLACK' } }, action = { 'ja', 'DARK_ARTS' } },
            { on = true, target = 'SELF', cond = { 'STATUS', 'DARK_ARTS' }, action = { 'ja', 'ADDENDUM_BLACK' } },
            { on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'nuke' }, retry = 12 },
        },
    },
    {
        num = 3, id = 'ref.geo', name = 'Geomancer', job = 'GEO',
        rules =
        {
            { on = true, target = 'TARGET', conds = { { 'NOT_HAS_PET', of = 'SELF' } }, action = { 'spell', 'GEO_MALAISE' } },
            { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'COLURE_ACTIVE' }, action = { 'spell', 'INDI_ACUMEN' } },
            { on = true, target = 'TARGET', cond = { 'ALWAYS' }, action = { 'nuke' }, retry = 12 },
        },
    },
    {
        num = 4, id = 'ref.run', name = 'Rune Fencer', job = 'RUN',
        rules =
        {
            { on = true, target = 'SELF', cond = { 'NO_MAX_RUNE' }, action = { 'ja', 'IGNIS' } },
            { on = true, target = 'TARGET', conds = { { 'HAS_RUNES', of = 'SELF' } }, action = { 'ja', 'LUNGE' } },
            { on = true, target = 'TARGET', conds = { { 'HAS_RUNES', of = 'SELF' } }, action = { 'ja', 'SWIPE' } },
            ws(),
        },
    },
}

describe('Optional jobs reference: every job in its own gear #exhaustive', function()
    local player, sets

    before_each(function()
        F.startClock()
        sets = F.useRuleSets(OWN)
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

    local function own(name)
        for _, set in ipairs(sets) do
            if set.job == name then
                return set
            end
        end
    end

    -- FOUR_JOBS_STOCK=1: the four new jobs fight by their Stock Rule Sets too (squad_default_sets.lua), not the sets above
    local stock = os.getenv('FOUR_JOBS_STOCK') == '1'

    -- FOUR_JOBS_ONLY=WAR,PLD,RUN runs only those jobs
    local only = os.getenv('FOUR_JOBS_ONLY')
    local function wanted(name)
        return only == nil or only == '' or (',' .. only .. ','):find(',' .. name .. ',', 1, true) ~= nil
    end

    for _, name in ipairs(ORDER) do
        local row = wanted(name) and SETS_OF[name] or nil
        for _, kind in ipairs(KINDS) do
            local armour = row and row[kind[1]]
            if armour and row.weapon then
                needs(it, name)(string.format('%s in %s', name, kind[2]), function()
                    local weapon = { row.weapon.id, xi.slot.MAIN }
                    local extra = name == 'GEO' and { xi.item.MATRE_BELL, xi.slot.RANGED } or nil
                    local rates, swings, skills, abilities, spells, worn = {}, 0, 0, 0, 0, 5
                    local mp = ''
                    for run = 1, RUNS do
                        local mob = M.monster(player, { level = M.LEVEL, passive = true })
                        local tally = M.tally(mob)
                        local ok, m = M.callMate(player, { job = xi.job[name], level = M.LEVEL, gear = M.wearing(armour, weapon, extra), set = (not stock) and own(name) or nil })
                        assert(ok, name .. ': ' .. tostring(m) .. F.story())
                        worn = math.min(worn, M.worn(m, armour))
                        -- (a mage need not swing: the fight starts when the player has drawn, the mate is given half a minute)
                        pcall(M.engage, player, m, mob, 30)
                        assert(player:isEngaged(), name .. ': the player is not fighting' .. F.story())
                        local mine = tally.total - (tally.by[player:getID()] or 0)
                        M.run(mob, SECONDS)
                        rates[run] = (tally.total - (tally.by[player:getID()] or 0) - mine) / SECONDS
                        swings, skills = swings + m.swings, skills + m.skills
                        local body = m.body()
                        if body ~= nil and body:getMaxMP() > 0 then
                            mp = string.format('   MP left %d of %d, weapon %d', body:getMP(), body:getMaxMP(), body:getEquipID(xi.slot.MAIN))
                        elseif body ~= nil then
                            mp = string.format('   weapon %d', body:getEquipID(xi.slot.MAIN))
                        end
                        for _, n in pairs(m.used) do
                            abilities = abilities + n
                        end

                        for _, n in pairs(m.cast) do
                            spells = spells + n
                        end

                        -- FOUR_JOBS_STORY=1 keeps every run's story (what the mate did, line by line)
                        if rates[run] < 1 or os.getenv('FOUR_JOBS_STORY') == '1' then
                            M.keepStory(string.format('%s %s run %d', name, kind[2], run))
                        end

                        if run < RUNS then
                            F.cleanUp(player)
                        end
                    end

                    local mean, low, high = M.mean(rates)
                    M.line('REF %-3s %-5s %5.1f per second (runs %4.1f - %4.1f)   per run: swings %3d, weapon skills %4.1f, abilities %4.1f, spells %4.1f   %s (%s, D%d/%d)%s',
                        name, kind[2], mean, low, high, swings / RUNS, skills / RUNS, abilities / RUNS, spells / RUNS, row.weapon.name,
                        row.weapon.skill, row.weapon.dmg, row.weapon.delay, (worn < 5 and string.format('   WEARS ONLY %d OF 5', worn) or '') .. mp)
                end)
            end
        end
    end
end)
