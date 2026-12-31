-----------------------------------
-- XI: Forever Offline (2026-12-27) optional jobs: "Rune to fit" in a fight. A Squadmates V2 Rune Fencer fills its
-- three runes with the rule "No max runes -> Rune to fit", then the monster casts Fire III and Stone III on it: the rule
-- "No rune fits what the enemy last cast -> Rune to fit" must answer with Unda (against fire) and Flabra (against earth).
-- Played on DEV first: the action carried no ability, so the engine skipped it and the rule never fired.
--
-- Run: xi_test --file optional_jobs_runes
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F
local needs = require('modules/custom/tests/lib_optional_switch').needs

local ALGOL  = { 18385, xi.slot.MAIN } -- great sword, level 75
local GEARED = M.AF1.RUN

local SETS =
{
    {
        num = 1, id = 'test.runes.run', name = 'Rune to fit', job = 'RUN',
        rules =
        {
            { on = true, target = 'SELF', cond = { 'NO_MAX_RUNE' }, action = { 'rune' } },
            { on = true, target = 'SELF', cond = { 'NO_RUNE_FOR_CAST' }, action = { 'rune' }, retry = 5 },
        },
    },
}

describe('Optional jobs fights: Rune to fit', function()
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

    needs(it, 'RUN')('fills its runes, then answers Fire III with Unda and Stone III with Flabra', function()
        local mob = M.monster(player, { level = M.LEVEL })
        local okMate, m = M.callMate(player, { job = xi.job.RUN, sub = xi.job.WAR, level = M.LEVEL, gear = M.wearing(GEARED, ALGOL), set = sets[1] })
        assert(okMate, tostring(m) .. F.story())
        F.advance(4)
        assert(m.body() ~= nil, 'the Rune Fencer is not there after its call' .. F.story())
        m.body():setHP(m.body():getMaxHP())
        assert(M.engage(player, m, mob, 40), 'the mate never joined the fight' .. F.story())

        local function runes()
            local n = 0
            for _, id in ipairs({ 'IGNIS', 'GELUS', 'FLABRA', 'TELLUS', 'SULPOR', 'UNDA', 'LUX', 'TENEBRAE' }) do
                n = n + (m.used[xi.jobAbility[id]] or 0)
            end

            return n
        end

        local filled, afterFire
        local casts = { { 30, xi.magic.spell.FIRE_III }, { 60, xi.magic.spell.STONE_III } }
        M.run(mob, 90, function(gone)
            local body = m.body()
            if body == nil or not body:isAlive() then
                return
            end

            body:setHP(body:getMaxHP())
            if gone >= 28 and filled == nil then
                filled = runes()
            end

            if gone >= 58 and afterFire == nil then
                afterFire = m.used[xi.jobAbility.UNDA] or 0
            end

            local nextCast = casts[1]
            if nextCast ~= nil and gone >= nextCast[1] then
                table.remove(casts, 1)
                mob:castSpell(nextCast[2], body)
            end
        end)

        local uses = {}
        for id, n in pairs(m.used) do
            uses[#uses + 1] = string.format('%d x%d', id, n)
        end

        M.line('Rune to fit: runes used before the first spell %s, Unda after Fire III %s, Flabra after Stone III %s (abilities %s)',
            tostring(filled), tostring(afterFire), tostring(m.used[xi.jobAbility.FLABRA] or 0), table.concat(uses, ', '))
        assert((filled or 0) >= 3, 'the three runes were not filled before the first spell: ' .. tostring(filled) .. F.story())
        assert((m.used[xi.jobAbility.UNDA] or 0) >= 1, 'no Unda after Fire III' .. F.story())
        assert((m.used[xi.jobAbility.FLABRA] or 0) >= 1, 'no Flabra after Stone III' .. F.story())
    end)
end)