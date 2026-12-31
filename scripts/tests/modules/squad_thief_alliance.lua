-----------------------------------
-- BotCreateSquad persists synthetic characters. Use a fresh, disposable DB only.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('V2 Trick Attack in an alliance', function()
    local owner
    local ids, cards
    local zone = xi.zone.WEST_RONFAURE

    before_each(function()
        owner = xi.test.world:spawnPlayer({ zone = zone, level = 30, job = xi.job.WAR })
        assert(owner:getID() >= 20000000 and owner:getID() < 21000000)
        ids, cards = {}, {}
        owner.entities:moveTo(17186823)
        owner:setUnkillable(true)
    end)

    after_each(function()
        if owner:getAllianceSize() > owner:getPartySize() then
            BotAllianceBreakup(owner:getID())
        end
        for i = #ids, 1, -1 do
            BotLeaveParty(ids[i])
            xi.recruits.dismiss(owner, tostring(ids[i]), true, 'player')
            BotLogout(ids[i])
        end

        xi.test.world:tick()
        xi.test.world:skipTime(11)
        for _, card in ipairs(GetSquad(owner:getID())) do
            if cards[card.slot] and cards[card.slot] == card.id then
                owner:setCharVar('SQUAD_LOOK_' .. card.id, 0)
                DeleteSquadMate(owner:getID(), card.slot)
            end
        end

        xi.recruits.forgetState()
    end)

    local function create(slot, job)
        local name = 'Tatank' .. string.char(97 + slot, 97 + owner:getID() % 26)
        local rows = GetSquad(owner:getID())
        local empty = (#rows > 0 and rows[#rows].slot or 0) + 1
        local mate = SaveSquadMate(owner:getID(), empty, { name = name, race = xi.race.HUME_M, face = 0, mjob = job })
        assert(mate and mate > 0, 'missing card at ' .. slot)
        cards[empty] = mate
        SetSquadJob(mate, job, 30, 0)
        local row =
        {
            owner = owner:getID(), mate = mate, name = name, mn = name, on = owner:getName(),
            at = os.time(), seen = os.time(), out = 1, mj = job, ml = 30, built = 1,
        }
        local id, reason = BotCreateSquad(name, xi.race.HUME_M, 0, job, xi.nation.SANDORIA, zone,
            owner:getXPos() + slot % 5, owner:getYPos(), owner:getZPos() + math.ceil(slot / 5), row)
        assert(id and id > 0, tostring(reason))
        ids[slot] = id
        xi.recruits.forgetState()
        local ok, err = BotLogin(id)
        assert(ok, tostring(err))
        local state = assert(xi.bots.state(id))
        state.token, state.thoughtAt = nil, nil
        local bot = assert(GetPlayerByID(id))
        bot:unlockJob(job)
        if bot:getMainJob() ~= job then
            bot:changeJob(job)
        end

        bot:setLevel(30)
        bot:setUnkillable(true)
        return bot
    end

    it('measures same-party hate with both tanks in the second party', function()
        local thief = create(1, xi.job.THF)
        local tank = create(2, xi.job.PLD)
        local other = create(3, xi.job.PLD)
        assert(BotJoinParty(ids[1], owner:getID()))
        assert(BotJoinParty(ids[3], ids[2]))
        local ok, reason = BotAllianceJoin(ids[2], owner:getID())
        assert(ok, tostring(reason))
        assert(owner:getPartySize() == 2 and owner:getAllianceSize() == 4)
        local mob = owner.entities:moveTo('Forest_Hare')
        mob:respawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setAutoAttackEnabled(false)
        mob:setUnkillable(true)
        xi.test.world:skipTime(5)
        local x, y, z = mob:getXPos(), mob:getYPos(), mob:getZPos()
        owner.actions:move(x + 2, y, z)
        owner:setLocalVar('SQUAD_ROLE', 18)
        for _, bot in ipairs({ thief, tank, other }) do
            bot:setPos(x - 1, y, z)
            bot:setLocalVar('SQUAD_ROLE', bot == thief and 18 or 17)
            bot:setGambitsEnabled(true)
            bot:removeAllGambits()
        end

        thief:setSkillLevel(xi.skill.DAGGER, 850)
        thief:addItem(xi.item.BRONZE_DAGGER)
        thief:equipItem(xi.item.BRONZE_DAGGER, nil, xi.slot.MAIN)
        thief:lookAt(mob:getPos())
        assert(thief:playsBySquadRules() and xi.settings.main.SQUAD_POSITION_FREE_ABILITIES == 1)
        mob:updateClaim(owner)
        mob:addEnmity(owner, 100, 100)
        mob:addEnmity(tank, 2000, 1000)
        xi.test.world:skipTime(3)
        assert(mob:getTarget() and mob:getTarget():getID() == tank:getID(), 'tank is not holding hate')
        local ta = xi.jobAbility.TRICK_ATTACK
        local cover = GetAbility(xi.jobAbility.COVER):getRecastID()
        thief:addRecast(xi.recast.ABILITY, cover, 120)
        thief:setLocalVar('SQUAD_SATA_MANAGED', 1)
        thief:setLocalVar('SQUAD_SATA_WSHOLD', 1)
        thief:setLocalVar('SQUAD_SATA_REQ', ta)
        thief:setLocalVar('SQUAD_SATA_REQ_AT', os.time())
        thief:setTP(1000)
        xi.bots.thiefTurn(thief, mob, owner)
        assert(thief:getLocalVar('SQUAD_SATA_READY') == ta, 'bot refused TA while Cover on cooldown')
        assert(BotAbility(ids[1], ta, thief))
        xi.test.world:tickEntity(thief)
        xi.test.world:skipTime(4)
        xi.test.world:tick()
        assert(thief:hasStatusEffect(xi.effect.TRICK_ATTACK), 'Trick Attack did not apply')
        assert(thief:hasRecast(xi.recast.ABILITY, cover), 'Cover cooldown expired during TA')
        local receiver = assert(thief:getTrickAttackChar(mob), 'no receiver')
        assert(receiver:getID() == owner:getID(), 'unexpected recipient')
        -- At 30, Trick Attack alone can miss. Only after checking the recipient,
        -- add Sneak Attack for a guaranteed hit in position-free mode.
        assert(thief:addStatusEffect(xi.effect.SNEAK_ATTACK, { power = 1, duration = 30, origin = thief }))
        local before = mob:getHP()
        local ce, ve, tankCE = mob:getCE(owner), mob:getVE(owner), mob:getCE(tank)
        thief:engage(mob:getTargID())
        for _ = 1, 10 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if not thief:hasStatusEffect(xi.effect.TRICK_ATTACK) then
                break
            end
        end

        assert(not thief:hasStatusEffect(xi.effect.TRICK_ATTACK), 'Trick Attack not consumed')
        assert(mob:getHP() < before, 'no damage from the controlled hit')
        assert(mob:getCE(owner) > ce and mob:getVE(owner) > ve, 'Warrior did not receive hate')
        assert(mob:getCE(tank) == tankCE, 'second-party tank received hate')
        mob:respawn()
    end)
end)
