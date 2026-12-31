-----------------------------------
-- Exercise the actual ENEMY_ADD count and area safety using three surface mobs.
-- Use an isolated test database with SQUAD_ALLIANCES enabled.
-----------------------------------
describe('Squad area sleep around an immune fight', function()
    local mobs
    -- Different West Ronfaure spawn IDs keep earlier claims out of later cases.
    local index = -1
    local first = { 17186822, 17186842, 17186862 }
    local mage
    local spells = xi.magic.spell
    local ranks = { xi.mod.DARK_SLEEP_RES_RANK, xi.mod.LIGHT_SLEEP_RES_RANK, xi.mod.SLEEP_IMMUNOBREAK }

    after_each(function()
        if mage then
            mage:removeListener('MIXED_SLEEP')
            mage:setGambitsEnabled(false)
            mage:removeAllGambits()
            mage:setLocalVar('ALLY_SLEEP', 0)
            mage:setLocalVar('ALLY_KILL', 0)
            mage = nil
        end

        for _, mob in ipairs(mobs) do
            mob:setLocalVar('SQUAD_ADD_BY', 0)
            mob:setLocalVar('SQUAD_ADD_UNTIL', 0)
            mob:setLocalVar('ALLY_SLEPT', 0)
            mob:delStatusEffect(xi.effect.SLEEP_I)
            mob:delStatusEffect(xi.effect.SLEEP_II)
            mob:delStatusEffect(xi.effect.LULLABY)
            mob:respawn()
        end
    end)

    local function check(job, spell, rank, scenario, expected)
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = 60 })
        player:setUnkillable(true)
        player:addSpell(spell)
        index = index + 1
        local main = player.entities:moveTo(first[1] + index)
        local link = player.entities:get(first[2] + index)
        local side = player.entities:get(first[3] + index + (index >= 7 and 7 or 0))
        mobs = { main, link, side }
        for _, mob in ipairs(mobs) do
            mob:respawn()
            mob:setMobMod(xi.mobMod.NO_MOVE, 1)
            mob:setUnkillable(true)
            mob:setAutoAttackEnabled(false)
            mob:setMagicCastingEnabled(false)
            mob:setMobAbilityEnabled(false)
        end

        xi.test.world:skipTime(5)
        for _, mob in ipairs(mobs) do
            for _, mod in ipairs(ranks) do
                mob:setMod(mod, 0)
            end
        end

        local x, y, z = main:getXPos(), main:getYPos(), main:getZPos()
        for _, mob in ipairs(mobs) do
            mob:setMobMod(xi.mobMod.NO_MOVE, 1)
            mob:setAutoAttackEnabled(false)
            mob:setUnkillable(true)
        end
        link:setPos(x + 2, y, z)
        side:setPos(x + 3, y, z)
        player.actions:move(x + 1, y, z)
        player:lookAt(main:getPos())
        mage = player
        mage:setMP(mage:getMaxMP())
        mage:setGambitsEnabled(true)
        mage:removeAllGambits()
        local casts = 0
        mage:addListener('MAGIC_USE', 'MIXED_SLEEP', function(_, target, cast)
            if cast:getID() == spell then
                assert(target:getID() ~= main:getID(), 'the main fight became an add')
                casts = casts + 1
            end
        end)

        main:updateClaim(player)
        for _, mob in ipairs(mobs) do
            mob:addEnmity(player, 500, 1000)
        end

        for _ = 1, 5 do
            player:engage(main:getTargID())
            xi.test.world:tick()
            if player:isEngaged() then
                break
            end

            xi.test.world:skipTime(1)
        end

        assert(player:isEngaged(), 'could not engage test target')
        link:setPos(x + 2, y, z)
        side:setPos(x + 3, y, z)
        player.actions:move(x + 1.5, y, z)
        for _, mob in ipairs(mobs) do
            mob:addEnmity(player, 500, 1000)
        end

        local foes = SquadPartyFoes(player, x, y, z, 10)
        assert(foes == 3, string.format('need three visible combatants, got %d, distances %.1f %.1f', foes, main:checkDistance(link), main:checkDistance(side)))
        if scenario == 'count' then
            side:setMod(rank, 11)
            main:setMod(rank, 11)
            mage:setLocalVar('ALLY_SLEEP', 0)
            mage:setLocalVar('ALLY_KILL', 0)
        else
            mage:setLocalVar('ALLY_SLEEP', 1)
            mage:setLocalVar('ALLY_KILL', main:getID())
            if scenario == 'opposite' then
                local other = rank == xi.mod.DARK_SLEEP_RES_RANK and xi.mod.LIGHT_SLEEP_RES_RANK or xi.mod.DARK_SLEEP_RES_RANK
                main:setMod(other, 11)
            elseif scenario ~= 'vulnerable' then
                main:setMod(rank, 11)
                if scenario == 'break' then
                    main:setMod(xi.mod.SLEEP_IMMUNOBREAK, 1)
                end
            end
        end

        local rules = require('modules/custom/lua/squad_rulesets')
        local count = rules.enemyCountArg({ count = 2, cmp = 'AT_LEAST', hp_above = 0, radius = 10 })
        mage:addGambit(ai.t.ENEMY_ADD, { ai.c.ENEMY_COUNT, count }, { ai.r.MA, ai.s.SPECIFIC, spell })
        for _ = 1, 15 do
            if scenario ~= 'count' then
                mage:setLocalVar('ALLY_SLEEP', 1)
                mage:setLocalVar('ALLY_KILL', main:getID())
            end

            xi.test.world:skipTime(1)
            xi.test.world:tick()
            local current = mage:getGambitReports()[1] or {}
            if current.reason == 1 or casts > 0 then
                break
            end
        end

        local report = mage:getGambitReports()[1] or {}
        assert(player:isEngaged() and player:getTarget():getID() == main:getID(), string.format('fight changed, alive %s, hp %d, casts %d, reason %s', tostring(main:isAlive()), main:getHP(), casts, tostring(report.reason)))
        local reason = expected and 1 or (scenario == 'count' and 7 or 16)
        assert(report.reason == reason, string.format('saw %d casts, reason %s, detail %s, safety %d, rank %d, separation %.2f', casts, tostring(report.reason), tostring(report.detail), mage:getLocalVar('ALLY_SLEEP'), main:getMod(rank), main:checkDistance(link)))
    end

    for _, kind in ipairs({
        { name = 'Sleepga', job = xi.job.BLM, spell = spells.SLEEPGA, rank = xi.mod.DARK_SLEEP_RES_RANK },
        { name = 'Horde Lullaby', job = xi.job.BRD, spell = spells.HORDE_LULLABY, rank = xi.mod.LIGHT_SLEEP_RES_RANK },
    }) do
        for _, case in ipairs({
            { 'immune', true, 'allows two awake adds beside an immune fight' },
            { 'vulnerable', false, 'still protects a vulnerable fight' },
            { 'opposite', false, 'protects the fight if only the other type is immune' },
            { 'break', false, 'protects the fight after an immunobreak' },
            { 'count', false, 'does not count an immune bystander as a second add' },
        }) do
            it(string.format('%s %s', kind.name, case[3]), function()
                check(kind.job, kind.spell, kind.rank, case[1], case[2])
            end)
        end
    end
end)
