-----------------------------------
-- XI: Forever Offline: the condition "Timer: every n seconds" counts from the last time the rule acted, for each party member
-- the rule looks at. A spell that is interrupted did not act.
-- What a mate does is counted as it happens: Boost itself is gone again with the mate's next swing.
-----------------------------------
describe('Squad rule timer', function()
    local player
    local mob
    local squadSlot = 0
    local used      = {} -- what the mates did: abilities under 'ability', finished spells under the name of whom they went on

    local function spawnMate(job, level)
        squadSlot = squadSlot + 1
        local id = SaveSquadMate(player:getID(), squadSlot, { name = string.format('Timer%d', squadSlot), race = xi.race.HUME_M, face = 0, nation = 0, mjob = job, sjob = 0, template = 0 })
        assert(id ~= nil and id > 0, 'no squad record')

        local mate = SpawnSquadMate(player, { id = id, mjob = job, sjob = 0, mlevel = level, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = {} })
        assert(mate ~= nil, 'the squad mate was not spawned')
        mate:setPos(mob:getXPos() - 1, mob:getYPos(), mob:getZPos())
        mate:removeAllGambits()
        mate:addListener('ABILITY_USE', 'TEST_ABILITY', function()
            used.ability = (used.ability or 0) + 1
        end)

        mate:addListener('MAGIC_USE', 'TEST_MAGIC', function(_, target)
            used[target:getID()] = (used[target:getID()] or 0) + 1
        end)

        return mate
    end

    local function fight(mate, seconds, each)
        player:setCharVar('TrustEngageType', 1)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        mate:engage(mob:getTargID())
        for _ = 1, seconds do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if each then
                each()
            end
        end

        assert(mate:isEngaged(), 'precondition: the mate engaged')
    end

    before_each(function()
        used   = {}
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 10 })
        player:setUnkillable(true)
        mob = player.entities:moveTo('Carrion_Worm')
        mob:spawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false) -- (a hit may interrupt a spell)
        mob:setMagicCastingEnabled(false)
        mob:setMobAbilityEnabled(false)
        xi.test.world:skipTime(1)
        xi.test.world:tick()
        mob:updateClaim(player)
        player:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
    end)

    it('is not used up while another condition keeps the rule from acting', function()
        local mate = spawnMate(xi.job.MNK, 5)
        mate:addGambit(ai.t.SELF, { { ai.c.TIMER, 600 }, { ai.c.TP_GTE, 500 } }, { ai.r.JA, ai.s.SPECIFIC, xi.jobAbility.BOOST })
        mate:setTP(0)
        fight(mate, 4)
        assert(used.ability == nil, 'precondition: not enough TP yet')

        mate:setTP(900)
        fight(mate, 6)
        assert(used.ability == 1, 'the first use does not wait for the timer')
        fight(mate, 30)
        assert(used.ability == 1, 'the second one does (Boost itself is ready after 15 s)')
    end)

    it('counts for each party member', function()
        local mate = spawnMate(xi.job.WHM, 10)
        mate:addGambit(ai.t.PARTY, { ai.c.TIMER, 600 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.PROTECT })
        fight(mate, 60)
        assert(used[player:getID()] == 1, 'once on the first member')
        assert(used[mate:getID()] == 1, 'once on the second member')
    end)

    it('does not count a spell that was interrupted', function()
        local mate = spawnMate(xi.job.WHM, 10)
        mate:addGambit(ai.t.SELF, { ai.c.TIMER, 600 }, { ai.r.MA, ai.s.SPECIFIC, xi.magic.spell.PROTECT })
        local stunned = false
        fight(mate, 40, function()
            if not stunned and mate:getCurrentAction() == xi.action.category.MAGIC_CASTING then
                stunned = true
                mate:addStatusEffect(xi.effect.STUN, { power = 1, duration = 5, origin = mob })
            end
        end)

        assert(stunned, 'precondition: it was stunned while casting')
        assert(used[mate:getID()] == 1, 'it casts again, without waiting for the timer')
    end)
end)
