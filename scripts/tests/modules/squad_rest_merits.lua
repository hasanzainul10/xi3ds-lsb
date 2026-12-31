-----------------------------------
-- Creates a temporary squad body. Run only on an isolated, disposable database.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('V2 resting and Max MP', function()
    local id, leader, slot, card
    after_each(function()
        if id then
            V2BodyMerits(id, 0)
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

    for _, row in ipairs({ { xi.job.MNK, 'Mnkpool' }, { xi.job.THF, 'Thfpool' } }) do
        it('shares one owner Max MP merit twice on job ' .. row[1], function()
            local bot = body(row[1], row[2])
            V2BodyMerits(id, 0)
            local base = bot:getMaxMP()
            assert(base == 0, 'expected no base MP, got ' .. base)
            leader:setMerits(20)
            assert(leader:raiseMerit(xi.merit.MAX_MP) == 1, 'could not add one MP merit')
            for _ = 1, 2 do
                V2BodyMerits(id, leader:getID())
                xi.test.world:tick()
                assert(bot:getMaxMP() > base, 'shared Max MP did not apply')
                assert(bot:getMP() == bot:getMaxMP(), 'MP pool stayed empty')
                V2BodyMerits(id, 0)
                xi.test.world:tick()
                assert(bot:getMaxMP() == base, 'removing the overlay must restore the original pool')
            end
        end)
    end

    it('recovers while resting away from the owner', function()
        local bot = body(xi.job.RNG, 'Restfar')
        local p = leader:getPos()
        bot:setPos(p.x + 13, p.y, p.z)
        bot:setHP(100)
        assert(BotHeal(id, true))
        for _ = 1, 5 do
            xi.test.world:skipTime(6)
        end

        assert(bot:checkDistance(leader) > 12, 'moved back to the owner')
        assert(bot:hasStatusEffect(xi.effect.HEALING), 'the healing effect was lost')
        assert(bot:getHP() > 100, 'no HP recovered in 30 seconds')
    end)

    it('allows a raised Ranger to heal from low HP', function()
        local bot = body(xi.job.RNG, 'Restlow')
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
        assert(BotHeal(id, true), 'healing request refused')
        for _ = 1, 5 do
            xi.test.world:skipTime(6)
        end

        assert(bot:hasStatusEffect(xi.effect.HEALING), 'not resting after Raise')
        assert(bot:getHP() > low, 'the raised Ranger never recovered')
    end)
end)
