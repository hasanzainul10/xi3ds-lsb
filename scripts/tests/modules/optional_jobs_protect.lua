-----------------------------------
-- XI: Forever Offline (2026-12-27) a lasting buff waits for its highest tier. A Squadmates V2 White Mage with the rule
-- "Party: no Protect -> best of Protect" and the same for Shell buffs the player and itself in a fight. Played on DEV
-- first: Protect IV on one member, then Protect III on the next while IV was on recast. Now the second member gets
-- the same tier a few seconds later (mob_spell_container.cpp GetBestAvailable).
--
-- Run: xi_test --file optional_jobs_protect
-----------------------------------
local M = require('modules/custom/tests/lib_optional_fight')
local F = M.F

local SETS =
{
    {
        num = 1, id = 'test.protect.whm', name = 'Protect and Shell', job = 'WHM',
        rules =
        {
            { on = true, target = 'PARTY', cond = { 'NOT_STATUS', 'PROTECT' }, action = { 'family', 'PROTECT' } },
            { on = true, target = 'PARTY', cond = { 'NOT_STATUS', 'SHELL' }, action = { 'family', 'SHELL' } },
        },
    },
}

local PROTECTS = { xi.magic.spell.PROTECT, xi.magic.spell.PROTECT_II, xi.magic.spell.PROTECT_III, xi.magic.spell.PROTECT_IV, xi.magic.spell.PROTECT_V }
local SHELLS   = { xi.magic.spell.SHELL, xi.magic.spell.SHELL_II, xi.magic.spell.SHELL_III, xi.magic.spell.SHELL_IV, xi.magic.spell.SHELL_V }

describe('Optional jobs fights: a lasting buff waits for its highest tier', function()
    local player, sets

    before_each(function()
        F.startClock()
        sets = F.useRuleSets(SETS)
        player = F.player()
        M.hearRecruits()
    end)

    after_each(function()
        F.cleanUp(player)
        F.stopClock()
    end)

    it('gives the player and itself the same tier of Protect and of Shell', function()
        local mob = M.monster(player, { level = M.LEVEL })
        local okMate, m = M.callMate(player, { job = xi.job.WHM, level = M.LEVEL, set = sets[1] })
        assert(okMate, tostring(m) .. F.story())
        F.advance(4)
        assert(m.body() ~= nil, 'the White Mage is not there after its call' .. F.story())
        M.near(player, m)
        for _, who in ipairs({ player, m.body() }) do
            who:delStatusEffect(xi.effect.PROTECT)
            who:delStatusEffect(xi.effect.SHELL)
        end

        m.body():setMP(m.body():getMaxMP())
        pcall(M.engage, player, m, mob, 15)
        M.run(mob, 90, function()
            local body = m.body()
            if body ~= nil then
                body:setHP(body:getMaxHP())
            end

            player:setHP(player:getMaxHP())
        end)

        local function tiers(list)
            local text, kinds, top, casts = {}, 0, 0, 0
            for tier, id in ipairs(list) do
                local n = m.cast[id] or 0
                if n > 0 then
                    kinds, top, casts = kinds + 1, tier, casts + n
                    text[#text + 1] = string.format('tier %d x%d', tier, n)
                end
            end

            return kinds, top, casts, table.concat(text, ', ')
        end

        local pk, pt, pc, ptext = tiers(PROTECTS)
        local sk, st, sc, stext = tiers(SHELLS)
        M.line('Lasting buffs: Protect %s; Shell %s; the player has Protect %s, Shell %s; the mate has Protect %s, Shell %s', ptext, stext,
            tostring(player:hasStatusEffect(xi.effect.PROTECT)), tostring(player:hasStatusEffect(xi.effect.SHELL)),
            tostring(m.body() ~= nil and m.body():hasStatusEffect(xi.effect.PROTECT)), tostring(m.body() ~= nil and m.body():hasStatusEffect(xi.effect.SHELL)))
        assert(pc >= 2 and pk == 1 and pt >= 3, 'Protect: two casts of one high tier were expected, got ' .. ptext .. F.story())
        assert(sc >= 2 and sk == 1 and st >= 3, 'Shell: two casts of one high tier were expected, got ' .. stext .. F.story())
    end)
end)