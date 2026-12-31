-----------------------------------
-- Verify the server decisions for reported player and V2 gambits on real PC bodies.
-----------------------------------
describe('Gambits report checks on PC bodies', function()
    local smart = require('modules/custom/lua/squad_smart')
    local player
    local mob
    local casts

    local function expectCast(expected)
        local report = player:getGambitReports()[1] or {}
        assert(casts[1] == expected, string.format('expected spell %d, saw [%s], enabled %s, reason %s, detail %s, MP %d, engaged %s, action %d',
            expected, table.concat(casts, ','), tostring(player:getGambitsEnabled()), tostring(report.reason),
            tostring(report.detail), player:getMP(), tostring(player:isEngaged()), player:getCurrentAction()))
    end

    local function advance(seconds)
        for _ = 1, seconds do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    local function setup(job, spells, level, opponent)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = level or 35 })
        player:setUnkillable(true)
        for _, id in ipairs(spells) do
            player:addSpell(id)
        end

        local targets =
        {
            [xi.job.BLM] = 'Wild_Rabbit',
            [xi.job.RDM] = 'Forest_Hare',
            [xi.job.WHM] = 'Wild_Sheep',
        }
        -- Only use above-ground rabbits for offensive checks. The neighboring
        -- Tunnel Worms can burrow during a cast.
        local target = opponent or targets[job]
        -- Consecutive Cure controls must not reuse the previous character's claim.
        if level == 44 then
            target = 'Carrion_Worm'
        end

        mob = player.entities:moveTo(target)
        mob:respawn()
        advance(7)
        -- Configure the combatant after its spawn reset. Keep the caster
        -- outside melee range so the rule is independent of weapon swings.
        mob:setMaxHP(6000)
        mob:setHP(6000)
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        mob:setMagicCastingEnabled(false)
        mob:setMobAbilityEnabled(false)
        advance(7)
        player.actions:move(mob:getXPos() + 6, mob:getYPos(), mob:getZPos())
        player:lookAt(mob:getPos())
        -- Settle the move before the spell state samples movement.
        local pos = player:getPos()
        player.actions:move(pos.x, pos.y, pos.z, pos.rot)
        xi.test.world:tick()
        local log = {}
        casts = log
        player:addListener('MAGIC_USE', 'TEST_GAMBIT_REPORT_CAST', function(_, target, spell)
            table.insert(log, spell:getID())
        end)

        mob:updateClaim(player)
        mob:updateEnmity(player)
        player:setMP(player:getMaxMP())
        player:setGambitsEnabled(true)
        player:removeAllGambits()
        for _ = 1, 8 do
            player:engage(mob:getTargID())
            xi.test.world:tick()
            if player:isEngaged() then
                break
            end
            advance(1)
        end
        assert(player:isEngaged(), string.format('no fight, action %d, distance %.2f', player:getCurrentAction(), player:checkDistance(mob)))
    end

    after_each(function()
        if player then
            player:removeListener('TEST_GAMBIT_REPORT_CAST')
            player:removeAllGambits()
            player:setGambitsEnabled(false)
        end

        if mob then
            mob:delStatusEffect(xi.effect.PARALYSIS)
            mob:delStatusEffect(xi.effect.SLOW)
            mob:setMod(xi.mod.FIRE_RES_RANK, 0)
            mob:setMod(xi.mod.ICE_RES_RANK, 0)
            mob:setMod(xi.mod.ICE_ABSORB, 0)
        end
    end)

    for _, job in ipairs({ xi.job.BLM, xi.job.RDM }) do
        it(string.format('job %d skips the least resistant element if absorbed', job), function()
            setup(job, { xi.magic.spell.BLIZZARD, xi.magic.spell.FIRE }, nil, job == xi.job.BLM and 17186825 or 17186826)
            mob:setMod(xi.mod.ICE_RES_RANK, -3)
            mob:setMod(xi.mod.ICE_ABSORB, 100)
            player:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.BEST_AGAINST_TARGET, 0 })
            advance(12)
            expectCast(xi.magic.spell.FIRE)
            for _, id in ipairs(casts) do
                assert(id ~= xi.magic.spell.BLIZZARD, 'cast absorbed Blizzard')
            end
        end)
    end

    for _, job in ipairs({ xi.job.BLM, xi.job.RDM }) do
        it(string.format('job %d rejects absorbed Ice on a tie with Fire', job), function()
            setup(job, { xi.magic.spell.BLIZZARD, xi.magic.spell.FIRE }, nil, job == xi.job.BLM and 17186827 or 17186828)
            mob:setMod(xi.mod.ICE_RES_RANK, -3)
            mob:setMod(xi.mod.FIRE_RES_RANK, -3)
            mob:setMod(xi.mod.ICE_ABSORB, 100)
            player:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.BEST_AGAINST_TARGET, 0 })
            advance(12)
            expectCast(xi.magic.spell.FIRE)
            for _, id in ipairs(casts) do
                assert(id ~= xi.magic.spell.BLIZZARD)
            end
        end)
    end

    it('uses Cure III at WHM44 when IV and V are missing and VI is known', function()
        setup(xi.job.WHM, { xi.magic.spell.CURE, xi.magic.spell.CURE_II, xi.magic.spell.CURE_III, xi.magic.spell.CURE_VI }, 44)
        player:addMod(xi.mod.HP, 5000)
        player:updateHealth()
        player:setHP(50)
        local arg = smart.arg(smart.KIND.CUREFIT)
        player:addGambit(ai.t.SELF, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SQUAD_PICK, arg })
        advance(12)
        expectCast(xi.magic.spell.CURE_III)
    end)

    it('requires support conditions for self Cure outside combat', function()
        mob = nil
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WHM, level = 35 })
        player:addSpell(xi.magic.spell.CURE)
        player:setMP(player:getMaxMP())
        player:setHP(50)
        casts = {}
        player:addListener('MAGIC_USE', 'TEST_GAMBIT_REPORT_CAST', function(_, _, spell)
            table.insert(casts, spell:getID())
        end)
        player:removeAllGambits()
        player:setGambitsEnabled(true)
        player:addGambit(ai.t.SELF, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.CURE })
        advance(12)
        assert(not player:isEngaged())
        assert(#casts == 0, 'unconditional Cure fired outside combat')
        player:removeAllGambits()
        player:setLocalVar('SQUAD_REST_RULES', 0)
        player:addGambit(ai.t.SELF, { ai.c.HPP_LT, 75 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.CURE })
        advance(8)
        assert(#casts == 0, 'low HP fired outside combat without plans')
        player:setLocalVar('SQUAD_REST_RULES', 1)
        advance(12)
        player:setLocalVar('SQUAD_REST_RULES', 0)
        assert(not player:isEngaged())
        expectCast(xi.magic.spell.CURE)
    end)

    it('uses the highest legal Cure despite knowing Cure VI under a level cap', function()
        setup(xi.job.WHM, { xi.magic.spell.CURE, xi.magic.spell.CURE_II, xi.magic.spell.CURE_III, xi.magic.spell.CURE_VI })
        player:addMod(xi.mod.HP, 5000)
        player:updateHealth()
        player:setHP(50)
        local arg = smart.arg(smart.KIND.CUREFIT)
        assert(smart.cureFit(player, player)[1] == xi.magic.spell.CURE_VI,
            string.format('Cure VI must fit the wound %d/%d', player:getHP(), player:getMaxHP()))
        local selected = smart.spell(player, player, arg, 1)
        assert(selected == xi.magic.spell.CURE_III, 'picked ' .. tostring(selected))
        player:addGambit(ai.t.SELF, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SQUAD_PICK, arg })
        advance(12)
        expectCast(xi.magic.spell.CURE_III)
    end)

    for _, pair in ipairs({ { xi.magic.spell.PARALYZE, xi.effect.PARALYSIS }, { xi.magic.spell.SLOW, xi.effect.SLOW } }) do
        it(string.format('spell %d with NOT_STATUS waits for its effect to wear off', pair[1]), function()
            setup(xi.job.WHM, { pair[1] }, nil, pair[1] == xi.magic.spell.SLOW and 17186829 or 17186830)
            mob:addStatusEffect(pair[2], { power = 30, duration = 60, origin = player })
            assert(mob:hasStatusEffect(pair[2]), 'missing effect')
            player:addGambit(ai.t.TARGET, { ai.c.NOT_STATUS, pair[2] }, { ai.r.MA, ai.s.SPECIFIC, pair[1] })
            advance(12)
            assert(#casts == 0, 'premature cast')
            mob:delStatusEffect(pair[2])
            assert(not mob:hasStatusEffect(pair[2]))
            for _ = 1, 16 do
                advance(1)
                if #casts > 0 then
                    break
                end
            end
            expectCast(pair[1])
        end)
    end
end)
