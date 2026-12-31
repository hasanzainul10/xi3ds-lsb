-----------------------------------
-- Creates a temporary squad body. Run only on an isolated, disposable database.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('V2 idle decisions', function()
    local id, leader, slot, card
    after_each(function()
        if id then
            xi.bots.state(id).token = nil
            xi.recruits.dismiss(leader, tostring(id), true, 'player')
            BotLogout(id)
            xi.test.world:tick()
            xi.test.world:skipTime(11)
        end

        if card and leader then
            for _, row in ipairs(GetSquad(leader:getID())) do
                if row.id == card and row.slot == slot then
                    DeleteSquadMate(leader:getID(), slot)
                    break
                end
            end
        end

        xi.recruits.forgetState()
        id, leader, slot, card = nil, nil, nil, nil
    end)

    local function body(job, prefix)
        local zone = xi.zone.WEST_RONFAURE
        leader = xi.test.world:spawnPlayer({ zone = zone, job = job, level = 75 })
        local owner = leader:getID()
        assert(owner >= 20000000 and owner < 21000000, 'expected a test character')
        local cards = GetSquad(owner)
        slot = (#cards > 0 and cards[#cards].slot or 0) + 1
        local name = prefix .. string.char(97 + owner % 26, 97 + slot % 26)
        card = SaveSquadMate(owner, slot, { name = name, race = xi.race.HUME_M, mjob = job })
        assert(card and card > 0)
        SetSquadJob(card, job, 75, 0)
        local e = { owner = owner, mate = card, name = name, mn = name, on = leader:getName(),
            at = os.time(), seen = os.time(), out = 1, mj = job, ml = 75 }
        local p = leader:getPos()
        id = BotCreateSquad(name, xi.race.HUME_M, 0, job, xi.nation.SANDORIA, zone, p.x + 1, p.y, p.z, e)
        assert(id and id > 0)
        xi.recruits.forgetState()
        assert(BotLogin(id))
        local bot = assert(GetPlayerByID(id))
        local state = assert(xi.bots.state(id))
        state.token, state.thoughtAt = nil, nil
        bot:unlockJob(job)
        if bot:getMainJob() ~= job then
            bot:changeJob(job)
        end

        bot:setLevel(75)
        bot:updateHealth()
        assert(BotJoinParty(id, owner), 'recruit did not join its owner')
        xi.test.world:skipTime(5)
        assert(bot:getMainJob() == job and bot:getMainLvl() == 75, 'expected a level 75 recruit')
        -- Isolate the one action from follow-up Gambit spells.
        if bot:getGambitsEnabled() then
            bot:removeAllGambits()
        end

        return bot
    end

    it('rests a low Ranger automatically after Raise while a pull waits', function()
        local bot = body(xi.job.RNG, 'Restauto')
        bot:setHP(0)
        xi.test.world:tick()
        xi.test.world:skipTime(5)
        assert(bot:isDead(), 'expected a fallen Ranger')
        bot:sendRaise(1)
        assert(BotAcceptRaise(id), 'could not accept Raise')
        for _ = 1, 10 do
            xi.test.world:skipTime(1)
            if bot:getHP() > 0 then
                break
            end
        end

        assert(bot:getHP() > 0, 'Raise did not complete')
        xi.test.world:skipTime(5)
        bot:setHP(math.max(1, math.floor(bot:getMaxHP() * 0.1)))
        local low = bot:getHP()
        xi.squad.command(leader, 'camp')
        local camp = assert(xi.squad.campInfo(leader), 'camp not found')
        camp.paused = false
        assert(not SQUAD_CAMPX.ready(leader, camp, bot, {}, os.time()), 'low Ranger failed to block pull')
        assert(camp.waitIds and camp.waitIds[id], 'Ranger missing from wait list')

        local state = xi.bots.state(id)
        local p = bot:getPos()
        state.campSpot = { x = p.x, y = p.y, z = p.z, cx = camp.x, cz = camp.z, zone = camp.zone }
        state.thoughtAt, state.wokenAt = os.time() - 20, nil
        xi.bots.wakeStopped()
        assert(state.token, 'could not restart idle decisions')
        for _ = 1, 35 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if bot:hasStatusEffect(xi.effect.HEALING) and bot:getHP() > low then
                break
            end
        end

        assert(bot:hasStatusEffect(xi.effect.HEALING), 'did not sit automatically, resting=' .. tostring(state.resting))
        assert(bot:getHP() > low, 'no HP recovered automatically after Raise')
    end)

    it('executes a plain Steal on the only active attacker', function()
        local bot = body(xi.job.THF, 'Stealauto')
        local mob = leader.entities:moveTo('Forest_Hare')
        mob:respawn()
        xi.test.world:skipTime(5)
        leader.actions:move(mob:getXPos() + 2, mob:getYPos(), mob:getZPos())
        bot:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        mob:updateClaim(leader)
        mob:addEnmity(leader, 500, 1000)
        xi.test.world:skipTime(3)
        assert(not leader:isEngaged() and not bot:isEngaged(), 'unexpected engagement')
        assert(xi.v2.words.stealAttacker(leader), 'no unique active attacker')
        local exits = 0
        bot:addListener('ABILITY_STATE_EXIT', 'V2_STEAL_EXIT', function(_, ability)
            if ability:getID() == xi.jobAbility.STEAL then
                exits = exits + 1
            end
        end)

        xi.bots.partyOrder(leader, 'steal')
        for _ = 1, 12 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end

        bot:removeListener('V2_STEAL_EXIT')
        mob:respawn()
        assert(exits == 1, 'expected exactly one Steal, got ' .. exits)
    end)
end)
