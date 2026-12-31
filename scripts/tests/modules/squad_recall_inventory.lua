-----------------------------------
-- Creates a temporary squad body. Run only on an isolated, disposable database.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

describe('V2 shared kit with a full inventory', function()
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

    it('issues the saved manual outfit through one freed staging slot', function()
        local zone, job = xi.zone.WEST_RONFAURE, xi.job.WAR
        leader = xi.test.world:spawnPlayer({ zone = zone, job = job, level = 30 })
        local owner = leader:getID()
        assert(owner >= 20000000 and owner < 21000000, 'expected a test character')
        leader:setCharVar('SQUAD_AUTOEQUIP', 0)
        local cards = GetSquad(owner)
        slot = (#cards > 0 and cards[#cards].slot or 0) + 1
        local name = 'Kitfull' .. string.char(97 + owner % 26, 97 + slot % 26)
        card = SaveSquadMate(owner, slot, { name = name, race = xi.race.HUME_M, mjob = job })
        assert(card and card > 0)
        SetSquadJob(card, job, 30, 0)
        local e = { owner = owner, mate = card, name = name, mn = name, on = leader:getName(),
            at = os.time(), seen = os.time(), out = 1, mj = job, ml = 30 }
        local p = leader:getPos()
        id = BotCreateSquad(name, xi.race.HUME_M, 0, job, xi.nation.SANDORIA, zone, p.x + 1, p.y, p.z, e)
        assert(id and id > 0)
        xi.recruits.forgetState()
        assert(BotLogin(id))
        local bot = assert(GetPlayerByID(id))
        local state = assert(xi.bots.state(id))
        state.token, state.thoughtAt = nil, nil
        bot:setLevel(30)
        local kit = xi.recruits.kit
        assert(kit.kitBag(bot) and kit.sharedGear(bot), 'expected a shared outfit without personal bags')
        assert(kit.wardrobeRoom(bot) > 3, 'test needs wardrobe space')
        local spare = xi.item.COPPER_HAIRPIN
        for _ = 1, bot:getFreeSlotsCount() do
            bot:addItem(spare)
        end

        assert(bot:getFreeSlotsCount() == 0, 'setup did not fill inventory')
        local count = bot:getItemCount(spare)
        local hat, body = xi.item.BRONZE_CAP, xi.item.BRONZE_HARNESS
        local mate = { id = card, mjob = job, equip = { [job] = { [4] = hat, [5] = body } } }
        kit.dress(bot, leader, e, mate, 'apply')
        assert(bot:getEquipID(4) == hat and bot:getEquipID(5) == body, 'manual gear missing on first pass')
        kit.dress(bot, leader, e, mate, 'sync')
        assert(bot:getItemCount(spare) == count, 'the spare pieces must all remain on the recruit')
        assert(bot:getItemCount(hat) == 1 and bot:getItemCount(body) == 1, 'duplicate issue')
    end)
end)
