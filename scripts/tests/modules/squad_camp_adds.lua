-----------------------------------
-- A camp pull can be slept as a link. Other add rules still leave it alone during a target switch.
-----------------------------------
describe('Squad add rules on a camp pull', function()
    local player
    local main
    local link
    local mate
    local casts
    local slot = 0

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 30 })
        player:setUnkillable(true)
        link = player.entities:get('Wild_Rabbit')
        main = player.entities:moveTo('Carrion_Worm')
        for _, mob in ipairs({ main, link }) do
            mob:respawn()
            mob:setMobMod(xi.mobMod.NO_MOVE, 1)
            mob:setUnkillable(true)
            mob:setAutoAttackEnabled(false)
            mob:setMagicCastingEnabled(false)
            mob:setMobAbilityEnabled(false)
        end

        xi.test.world:skipTime(5)
        link:setPos(main:getXPos() + 4, main:getYPos(), main:getZPos())
        -- Refresh the player's spawn list after placing the rabbit. PartyFoes reads that list.
        player.actions:move(main:getXPos() + 1, main:getYPos(), main:getZPos())
        slot = slot + 1
        local id = SaveSquadMate(player:getID(), slot, { name = string.format('Focus%d', slot), race = xi.race.HUME_M, face = 0, nation = 0, mjob = xi.job.BLM, sjob = 0, template = 0 })
        assert(id and id > 0, 'missing test squad record')
        mate = SpawnSquadMate(player, { id = id, mjob = xi.job.BLM, sjob = 0, mlevel = 30, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = {} })
        assert(mate, 'failed to call the test caster')
        mate:setPos(main:getXPos() - 1, main:getYPos(), main:getZPos())
        mate:removeAllGambits()
        casts = 0
        mate:addListener('MAGIC_USE', 'TEST_CAMP_ADD', function(_, target)
            if target:getID() == link:getID() then
                casts = casts + 1
            end
        end)

        player:setCharVar('TrustEngageType', 1)
        main:updateClaim(player)
        main:updateEnmity(player)
        link:updateEnmity(player)
        player:engage(main:getTargID())
        mate:engage(main:getTargID())
        xi.test.world:tick()
        player:setLocalVar('SQUAD_CAMP_FOCUS', link:getTargID())
    end)

    after_each(function()
        player:setLocalVar('SQUAD_CAMP_FOCUS', 0)
        link:delStatusEffect(xi.effect.SLEEP_I)
        link:setLocalVar('SQUAD_ADD_BY', 0)
        link:setLocalVar('SQUAD_ADD_UNTIL', 0)
    end)

    local function runRules()
        local _, _, nearest = SquadPartyFoes(player, link:getXPos(), link:getYPos(), link:getZPos(), 1)
        assert(nearest == link:getTargID(), 'the rabbit must be visible and fighting the party')

        for _ = 1, 12 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        assert(player:isEngaged() and player:getTarget():getID() == main:getID(), 'the main target changed')
    end

    it('keeps a damage rule off the pull until the focus is cleared', function()
        mate:addGambit(ai.t.ENEMY_ADD, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.STONE })
        runRules()
        assert(casts == 0, 'Stone targeted the pull during a switch')
        player:setLocalVar('SQUAD_CAMP_FOCUS', 0)
        runRules()
        local report = mate:getGambitReports()[1] or {}
        assert(casts > 0, string.format('the same foe should now be an ordinary add (reason %s, detail %s)', tostring(report.reason), tostring(report.detail)))
    end)

    it('allows a sleep rule on the unengaged link while the party fights the main target', function()
        mate:addGambit(ai.t.ENEMY_ADD, { ai.c.ALWAYS, 0 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.SLEEP })
        runRules()
        assert(casts > 0, 'the focus should remain eligible for sleep')
    end)
end)
