-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: a party of six, one place changed at a time.
--
-- The player and five Squadmates V2 mates (tank, healer, support, two damage dealers), each in its own artifact +1 and
-- with an ordinary weapon, fight a level 75 monster that hits back for five minutes. The party of the era is Paladin,
-- White Mage, Bard, Warrior, Thief, all by their Stock Rule Sets. Then one place is given to a new job: Rune Fencer for
-- the Paladin, Scholar for the White Mage, Geomancer for the Bard, Dancer for the Thief; and last all four at once.
--
-- Written down: what the party did to the monster, what the tank took, how the healer's MP held, who fell. This is the
-- question the single-role fights cannot answer: what does the job do for a party?
-- Run: xi_test --file optional_jobs_party6
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F
local needs = require('modules/custom/tests/lib_optional_switch').needs
local GEAR = require('modules/custom/tests/job_gear_sets_data')
local OWN = require('modules/custom/tests/optional_jobs_sets')

local SECONDS = 300
local RUNS    = 2

-- { job, role, support job }
local ERA = { { 'PLD', 'tank', 'WAR' }, { 'WHM', 'healer' }, { 'BRD', 'support' }, { 'WAR', 'damage' }, { 'THF', 'damage' } }
local PARTIES =
{
    { 'era party: PLD WHM BRD WAR THF', {} },
    { 'RUN for PLD', { PLD = { 'RUN', 'tank', 'WAR' } } },
    { 'SCH for WHM', { WHM = { 'SCH', 'healer' } } },
    { 'GEO for BRD', { BRD = { 'GEO', 'support' } } },
    { 'DNC for THF', { THF = { 'DNC', 'damage' } } },
    { 'all four: RUN SCH GEO WAR DNC', { PLD = { 'RUN', 'tank', 'WAR' }, WHM = { 'SCH', 'healer' }, BRD = { 'GEO', 'support' }, THF = { 'DNC', 'damage' } } },
}

describe('Optional jobs: a party of six #exhaustive', function()
    local player, sets

    before_each(function()
        F.startClock()
        local list = {}
        for i, name in ipairs({ 'DNC', 'SCH', 'GEO', 'RUN' }) do
            list[i] = { num = i, id = 'party6.' .. name, name = 'Party ' .. name, job = name, rules = OWN[name] }
        end

        sets = F.useRuleSets(list)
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

    local function gearOf(name)
        local row = GEAR[name]
        local pieces = { { row.weapon.id, xi.slot.MAIN } }
        if name == 'PLD' then
            pieces[#pieces + 1] = { xi.item.KITE_SHIELD, xi.slot.SUB }
        elseif name == 'GEO' then
            pieces[#pieces + 1] = { xi.item.MATRE_BELL, xi.slot.RANGED }
        end

        return M.wearing(row.af1, unpack(pieces))
    end

    for _, party in ipairs(PARTIES) do
        local jobs = {}
        for _, who in pairs(party[2]) do
            jobs[#jobs + 1] = who[1]
        end

        needs(it, unpack(jobs))(party[1], function()
            local dps, tankTaken, healerLeft, falls, tankLow, onTank = {}, {}, {}, 0, 100, {}
            local share = {}
            for run = 1, RUNS do
                assert(M.clear(player), party[1] .. ': the party is not empty before the fight' .. F.story())
                local mob = M.monster(player, { level = 75 })
                local tally = M.tally(mob)
                local members = {}
                for i, slot in ipairs(ERA) do
                    local who = party[2][slot[1]] or slot
                    local opts = { job = xi.job[who[1]], level = 75, gear = gearOf(who[1]), set = own(who[1]) }
                    if who[3] then
                        opts.sub = xi.job[who[3]]
                    end

                    local ok, m
                    if i == 1 then
                        ok, m = M.callMate(player, opts)
                    else
                        ok, m = pcall(M.mate, player, opts)
                    end

                    assert(ok, party[1] .. ': ' .. who[1] .. ' did not come: ' .. tostring(m) .. F.story())
                    m.name, m.role = who[1], who[2]
                    if who[2] == 'healer' or who[2] == 'support' then
                        M.near(player, m) -- (10 yalms from the fight: see lib_optional_fight.lua M.near)
                    end

                    members[i] = m
                end

                local tank, healer = members[1], members[2]
                tank.body():setHP(tank.body():getMaxHP())
                healer.body():setMP(healer.body():getMaxMP())
                assert(M.engage(player, tank, mob, 60), party[1] .. ': the tank never joined the fight' .. F.story())

                local taken = M.takenByKind(tank.body())
                local start, ticks, held, down = tally.total - (tally.by[player:getID()] or 0), 0, 0, {}
                M.run(mob, SECONDS, function()
                    ticks = ticks + 1
                    local target = mob:getTarget()
                    if target ~= nil and target:getID() == tank.id then
                        held = held + 1
                    end

                    for _, m in ipairs(members) do
                        local body = m.body()
                        if (body == nil or not body:isAlive()) and not down[m.name] then
                            down[m.name] = true
                            falls = falls + 1
                            F.note('%s fell', m.name)
                        end
                    end
                end)

                dps[run] = (tally.total - (tally.by[player:getID()] or 0) - start) / SECONDS
                tankTaken[run] = (taken.physical + taken.magical) * 60 / SECONDS
                tankLow = math.min(tankLow, taken.low)
                onTank[run] = ticks > 0 and 100 * held / ticks or 0
                local hb = healer.body()
                healerLeft[run] = hb and hb:getMaxMP() > 0 and 100 * hb:getMP() / hb:getMaxMP() or 0
                for _, m in ipairs(members) do
                    share[m.name] = (share[m.name] or 0) + (tally.by[m.id] or 0) / SECONDS / RUNS
                end

                if run == 1 then
                    M.keepStory(party[1])
                end

                if run < RUNS then
                    F.cleanUp(player)
                    M.clear(player)
                end
            end

            local parts = {}
            for _, slot in ipairs(ERA) do
                local who = party[2][slot[1]] or slot
                parts[#parts + 1] = string.format('%s %.1f', who[1], share[who[1]] or 0)
            end

            local mean, low, high = M.mean(dps)
            M.line('PARTY %-32s damage %5.1f per second (runs %4.1f - %4.1f) [%s]   the tank took %4.0f per minute, lowest HP %3d %%, held the monster %3.0f %%   healer MP left %3.0f %%   fell %d',
                party[1], mean, low, high, table.concat(parts, ', '), (M.mean(tankTaken)), tankLow, (M.mean(onTank)), (M.mean(healerLeft)), falls)
            assert(mean > 0, 'the party did no damage' .. F.story())
        end)
    end
end)
