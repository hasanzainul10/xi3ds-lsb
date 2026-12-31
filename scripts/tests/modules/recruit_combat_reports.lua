-----------------------------------
-- Creates a temporary squad body. Run only on an isolated, disposable database.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('Recruit combat reports', function()
    local id, leader, slot, card
    after_each(function()
        if id then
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
    end)

    local function recruit(job, level, where)
        local zone = where or xi.zone.WEST_RONFAURE
        leader = xi.test.world:spawnPlayer({ zone = zone, job = xi.job.WAR, level = level })
        local owner = leader:getID()
        assert(owner >= 20000000 and owner < 21000000, 'expected a test character')
        local cards = GetSquad(owner)
        slot = (#cards > 0 and cards[#cards].slot or 0) + 1
        local name = 'Nexttest' .. string.char(97 + owner % 26, 97 + slot % 26)
        card = SaveSquadMate(owner, slot, { name = name, race = xi.race.HUME_M, mjob = job })
        assert(card and card > 0)
        SetSquadJob(card, job, level, 0)
        local e = { owner = owner, mate = card, name = name, mn = name, on = leader:getName(),
            at = os.time(), seen = os.time(), out = 1, mj = job, ml = level }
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

        bot:setLevel(level)
        bot:updateHealth()
        assert(BotJoinParty(id, owner), 'recruit did not join its owner')
        xi.test.world:skipTime(5)
        assert(bot:getMainJob() == job and bot:getMainLvl() == level, 'incorrect level')
        if bot:getGambitsEnabled() then
            bot:removeAllGambits()
        end

        bot:setUnkillable(true)
        leader:setUnkillable(true)
        return bot
    end

    local function advance(n)
        for _ = 1, n do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    local rabbit = 0
    local enemies = { 17186824, 17186825, 17186826, 17186827, 17186828, 17186829, 17186830, 17186831, 17186863, 17186865 }
    local function engage(bot)
        rabbit = rabbit + 1
        local mob = leader.entities:moveTo(enemies[rabbit])
        mob:respawn()
        advance(5)
        mob:setUnkillable(true)
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setAutoAttackEnabled(false)
        advance(4)
        mob:setMaxHP(8000)
        mob:setHP(8000)
        leader:setPos(mob:getXPos() + 2, mob:getYPos(), mob:getZPos())
        bot:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        leader:lookAt(mob:getPos())
        bot:lookAt(mob:getPos())
        mob:updateClaim(leader)
        mob:updateEnmity(leader)
        leader:engage(mob:getTargID())
        bot:engage(mob:getTargID())
        advance(2)
        assert(leader:isEngaged() and bot:isEngaged(), 'engage failed')
        return mob
    end


    it('lets the healer rest with 10 MP before a camp Cure', function()
        local mage = recruit(xi.job.WHM, 44)
        mage:addSpell(xi.magic.spell.CURE)
        mage:addSpell(xi.magic.spell.CURE_II)
        mage:addSpell(xi.magic.spell.CURE_III)
        leader:setCharVar('SQUAD_PULL_HEALER_MP', 60)
        leader:setCharVar('SQUAD_CAMP_READY_HP', 61)
        mage:setMP(10)
        leader:setHP(math.floor(leader:getMaxHP() / 3))
        assert(BotHeal(id, true))
        local hp = leader:getHP()
        local check = SQUAD_CAMPX.topUpHealer(leader)
        assert(check and not check(mage), 'resting healer considered ready')
        assert(not SQUAD_CAMPX.topUp(leader, {}, leader), 'camp woke healer below MP requirement')
        advance(4)
        assert(mage:hasStatusEffect(xi.effect.HEALING) and leader:getHP() == hp, 'healer woke early')
        mage:setMP(mage:getMaxMP())
        assert(check(mage))
        assert(SQUAD_CAMPX.topUp(leader, {}, leader), 'ready caster did not accept Cure')
        advance(10)
        assert(leader:getHP() > hp, 'camp Cure did not reach the injured owner')
        assert(SQUAD_REQ.campTopUp == nil)
    end)

    local blades = { 'HOBAKU', 'GOTEN', 'KAGERO', 'JINPU', 'KOKI', 'YUKIKAZE', 'GEKKO', 'KAITEN' }
    for _, name in ipairs(blades) do
        it('fires Tachi ' .. name .. ' instead of the default Enpi', function()
            local relic = name == 'KAITEN'
            local bot = recruit(xi.job.SAM, relic and 75 or 73)
            local skill = assert(xi.weaponskill['TACHI_' .. name])
            local blade = relic and xi.item.AMANOMURAKUMO_75 or xi.item.UCHIGATANA
            bot:setSkillLevel(xi.skill.GREAT_KATANA, 2500)
            bot:addItem(blade)
            bot:equipItem(blade, nil, xi.slot.MAIN)
            assert(bot:getEquipID(xi.slot.MAIN) == blade, 'sword missing')
            local mob = engage(bot)
            bot:setGambitsEnabled(true)
            bot:removeAllGambits()
            assert(SquadPreferWeaponSkills(bot, { xi.weaponskill.TACHI_ENPI }) == 1)
            local fired
            bot:addListener('WEAPONSKILL_USE', 'SAVED_TACHI', function(_, _, action)
                fired = fired or action:getID()
            end)
            bot:addGambit(ai.t.SELF, { ai.c.TP_GTE, 1000 }, { ai.r.WS, ai.s.SPECIFIC, skill })
            bot:setTP(3000)
            advance(10)
            local info = bot:getGambitReports()[1] or {}
            assert(fired == skill, string.format('skill %d, used %s, reason %s detail %s TP %d engaged %s distance %.1f',
                skill, tostring(fired), tostring(info.reason), tostring(info.detail), bot:getTP(), tostring(bot:isEngaged()), bot:checkDistance(mob)))
            bot:removeListener('SAVED_TACHI')
        end)
    end

    it('activates and deploys on Valkeng and holds the same target after the frame change', function()
        local zone = xi.zone.TALACCA_COVE
        local bot = recruit(xi.job.PUP, 75, zone)
        local mob = leader.entities:moveTo(zones[zone].mob.VALKENG)
        mob:respawn()
        advance(5)
        assert(mob:isAlive() and mob:getModelId() == 1977, 'missing Harlequin')
        mob:setUnkillable(true)
        mob:setAutoAttackEnabled(false)
        mob:setMagicCastingEnabled(false)
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        leader:setPos(mob:getXPos() + 2, mob:getYPos(), mob:getZPos())
        bot:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
        local pets = require('modules/custom/lua/bots_pets')
        local cmd = require('modules/custom/lua/squad_pet_rule').COMMANDS
        assert(pets.command(bot, cmd.CALL), 'Activate rejected')
        advance(6)
        local pet = assert(bot:getPet(), 'no automaton')
        mob:setLocalVar('nextManeuverTime', GetSystemTime() + 120)
        leader:lookAt(mob:getPos())
        bot:lookAt(mob:getPos())
        mob:updateClaim(leader)
        mob:updateEnmity(leader)
        leader:engage(mob:getTargID())
        bot:engage(mob:getTargID())
        advance(3)
        if not pet:getTarget() then
            assert(pets.command(bot, cmd.FIGHT), 'Deploy rejected')
        end

        advance(5)
        assert(pet:getTarget() and pet:getTarget():getID() == mob:getID(), 'pet did not engage Valkeng')
        mob:setLocalVar('nextManeuverTime', 0)
        xi.zones.Talacca_Cove.mobs.Valkeng.onMobFight(mob, leader)
        advance(9)
        assert(mob:getModelId() ~= 1977, 'no model change')
        for _, actor in ipairs({ leader, bot, pet }) do
            assert(actor:getTarget() and actor:getTarget():getID() == mob:getID(), 'lost target on frame change')
        end

        mob:despawn()
    end)

    for _, name in ipairs({ 'SLOW', 'PARALYZE' }) do
        it('keeps ' .. name .. ' off a protected target beyond the 15 second retry', function()
            local bot = recruit(xi.job.WHM, 44)
            local spell = xi.magic.spell[name]
            local status = name == 'SLOW' and xi.effect.SLOW or xi.effect.PARALYSIS
            local mob = engage(bot)
            bot:addSpell(spell)
            bot:setMP(bot:getMaxMP())
            assert(mob:addStatusEffect(status, { power = 20, duration = 120, origin = leader }))
            local casts = 0
            bot:addListener('MAGIC_USE', 'CHECK_WHM_RETRY', function(_, target, action)
                if target:getID() == mob:getID() and action:getID() == spell then
                    casts = casts + 1
                end
            end)

            bot:setGambitsEnabled(true)
            bot:removeAllGambits()
            bot:addGambit(ai.t.TARGET, { { ai.c.NOT_STATUS, status }, { ai.c.NOT_IMMUNE_TO, xi.immunity[name] } },
                { ai.r.MA, ai.s.SPECIFIC, spell }, 15)
            advance(36)
            assert(bot:isEngaged() and mob:hasStatusEffect(status), 'lost opponent or active status')
            assert(casts == 0, 'repeated an active effect before it expired')
            mob:delStatusEffect(status)
            advance(10)
            assert(casts == 1, 'expected one cast after removal, got ' .. casts)
            bot:removeListener('CHECK_WHM_RETRY')
        end)
    end

    it('keeps a called recruit unseen while between zones, then clears it on dismissal', function()
        local bot = recruit(xi.job.THF, 25, xi.zone.QUFIM_ISLAND)
        local R = xi.recruits
        local env = getfenv(R.tick)
        local find, original, list = env.GetPlayerByID, rawget(env, 'GetPlayerByID'), R.passIds
        local clock = os.time()
        local missing, checked, states = false, false, nil
        -- Only hide the body lookup for one pass. BotList still reports it online.
        local ok, err = pcall(function()
            assert(R.perkOn(bot, 'unseen'), 'test requires squad comforts')
            assert(BotList()[id].online and R.loadState()[id].out == 1, 'expected a called recruit')
            R.passIds = function(entries, current)
                states = current
                return list(entries, current)
            end
            rawset(env, 'GetPlayerByID', function(key)
                if key == id and missing then
                    checked = true
                    return nil
                end

                return find(key)
            end)

            local function poll()
                clock = clock + R.TICK_EVERY + 1
                R.tick(clock)
            end

            poll()
            assert(states and states[id] and states[id].unseen, 'no active flag after the first pass')
            missing = true
            poll()
            assert(checked, 'missed the transit lookup')
            assert(BotList()[id].online, 'unexpected offline recruit')
            assert(states[id].unseen, 'unseen cleared in transit')
            missing = false
            poll()
            assert(states[id].unseen, 'unseen lost on return')
            R.dismiss(leader, tostring(id), true, 'player')
            poll()
            assert(not states[id] or not states[id].unseen, 'dismissal failed to clear unseen')
        end)
        rawset(env, 'GetPlayerByID', original)
        R.passIds = list
        V2BodyUnseen(id, false)
        assert(ok, tostring(err))
    end)
end)
