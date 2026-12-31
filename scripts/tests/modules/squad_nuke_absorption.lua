-----------------------------------
-- A Prime avatar can have a weakness rank for a spell that will heal it.
-----------------------------------
describe('Squad nuke absorption', function()
    local slot = 0
    local mob
    local mate
    local casts

    before_each(function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 30 })
        player:setUnkillable(true)
        -- A worm can be underground when the cast window starts. Use a surface target.
        mob = player.entities:moveTo('Fungus_Beetle')
        mob:respawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        mob:setMagicCastingEnabled(false)
        mob:setMobAbilityEnabled(false)
        xi.test.world:skipTime(5)
        mob:setMod(xi.mod.ICE_RES_RANK, -3)
        mob:setMod(xi.mod.ICE_ABSORB, 100)
        player.actions:move(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())

        -- xi_test reuses character IDs. Earlier suites can still own the low card slots.
        local cards = GetSquad(player:getID())
        slot = math.max(slot, cards[#cards] and cards[#cards].slot or 0) + 1
        local id = SaveSquadMate(player:getID(), slot, { name = string.format('Nuke%d', slot), race = xi.race.HUME_M, face = 0, nation = 0, mjob = xi.job.BLM, sjob = 0, template = 0 })
        assert(id and id > 0, 'missing caster record')
        mate = SpawnSquadMate(player, { id = id, mjob = xi.job.BLM, sjob = 0, mlevel = 30, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = {} })
        assert(mate, 'failed to call the test caster')
        mate:setPos(mob:getXPos() - 1, mob:getYPos(), mob:getZPos())
        mate:removeAllGambits()
        local log = {}
        local targetId = mob:getID()
        casts = log
        mate:addListener('MAGIC_USE', 'TEST_NUKE_ELEMENT', function(_, target, spell)
            if target:getID() == targetId then
                table.insert(log, spell:getElement())
            end
        end)

        player:setCharVar('TrustEngageType', 1)
        mob:updateClaim(player)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        mate:engage(mob:getTargID())
        xi.test.world:tick()
    end)

    after_each(function()
        if mate then
            mate:removeListener('TEST_NUKE_ELEMENT')
            mate:removeAllGambits()
        end

        mob:delStatusEffect(xi.effect.SKILLCHAIN)
        mob:respawn()
    end)

    local function trace()
        local report = mate:getGambitReports()[1] or {}
        return string.format(' saw [%s], engaged %s, MP %d, reason %s, detail %s, distance %.2f', table.concat(casts, ','),
            tostring(mate:isEngaged()), mate:getMP(), tostring(report.reason), tostring(report.detail), mate:checkDistance(mob))
    end

    local function runRules()
        for _ = 1, 12 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    it('takes Water over absorbed Ice on Distortion', function()
        mob:addStatusEffect(xi.effect.SKILLCHAIN, { power = xi.skillchainType.DISTORTION, tier = 2, duration = 60, origin = mate })
        mate:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.MB_ELEMENT, 0 })
        runRules()
        assert(casts[1] == xi.element.WATER, 'Distortion should use Water' .. trace())
    end)

    it('still follows a specific Blizzard command', function()
        mate:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.BLIZZARD })
        runRules()
        assert(casts[1] == xi.element.ICE, 'explicit Blizzard was blocked' .. trace())
    end)

    it('waits if the target absorbs every nuke and resumes once Ice is safe', function()
        for _, mod in ipairs({ xi.mod.FIRE_ABSORB, xi.mod.WIND_ABSORB, xi.mod.EARTH_ABSORB, xi.mod.LTNG_ABSORB, xi.mod.WATER_ABSORB, xi.mod.LIGHT_ABSORB, xi.mod.DARK_ABSORB }) do
            mob:setMod(mod, 100)
        end

        mate:addGambit(ai.t.TARGET, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.BEST_AGAINST_TARGET, 0 })
        runRules()
        assert(#casts == 0, 'a fallback nuke still healed the target')
        mob:setMod(xi.mod.ICE_ABSORB, 0)
        runRules()
        assert(casts[1] == xi.element.ICE, 'the mate did not resume casting' .. trace())
    end)
end)
