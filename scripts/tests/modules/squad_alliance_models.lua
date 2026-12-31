-----------------------------------
-- BotCreateSquad persists synthetic characters. Use a fresh, disposable DB only.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local reader = require('scripts.tests.helpers.packet_reader')
local party = require('modules/custom/lua/bots_party')

describe('Squad models across parties', function()
    local owner
    local ids, cards, rolls, saved
    local zone = xi.zone.WEST_RONFAURE

    before_each(function()
        owner = xi.test.world:spawnPlayer({ zone = zone, level = 30, job = xi.job.WAR })
        assert(owner:getID() >= 20000000 and owner:getID() < 21000000)
        ids, cards, rolls = {}, {}, {}
        saved = xi.hardcore.randomSquadLook
        owner.entities:moveTo(17186823)
        owner:setUnkillable(true)
    end)

    after_each(function()
        xi.hardcore.randomSquadLook = saved
        if owner:getAllianceSize() > 6 then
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

    local function create(slot)
        local name = 'Sample' .. string.char(97 + slot, 97 + owner:getID() % 26)
        local job = xi.job.WAR
        local mate = SaveSquadMate(owner:getID(), slot, { name = name, race = xi.race.HUME_M, face = 0, mjob = job })
        assert(mate and mate > 0, 'missing card at ' .. slot)
        cards[slot] = mate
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
        bot:setLevel(30)
        bot:setUnkillable(true)
    end

    local function checkPackets(expectedModels)
        assert(owner:getPartySize() == 6 and owner:getAllianceSize() == 18, 'all three parties must still be present')
        local seen = {}
        for _, packet in ipairs(owner.packets:getIncoming()) do
            -- 0x00D GP_SERV_CHAR_PC. GrapIDTbl[0] holds face and race.
            if packet.type == 0x00D and packet.size >= 0x4A and bit.band(packet.data[10], 0x10) ~= 0 then
                seen[reader.readU32(packet.data, 4)] = reader.readU16(packet.data, 0x48)
            end
        end

        for i, id in ipairs(ids) do
            local expected = expectedModels[cards[i]]
            assert(seen[id] == expected, string.format('slot %d expected %d, packet had %s', i, expected, tostring(seen[id])))
        end
    end

    local function refresh(expected)
        owner.packets:clear()
        for i, id in ipairs(ids) do
            local bot = assert(GetPlayerByID(id))
            xi.recruits.rebuild(bot)
            assert(bot:getLocalVar('SQUAD_CARD_MODEL') == expected[cards[i]], 'wrong model at ' .. i)
            party.setLook(bot, {})
        end

        for _ = 1, 4 do
            xi.test.world:tick()
        end

        checkPackets(expected)
    end

    it('sends the owner both manual and rolled models beyond the first five', function()
        assert(#GetSquad(owner:getID()) == 0, 'use a fresh test world')
        for i = 1, 17 do
            create(i)
        end

        for i = 1, 5 do
            assert(BotJoinParty(ids[i], owner:getID()), 'first party slot ' .. i)
        end

        for _, head in ipairs({ 6, 12 }) do
            for i = head + 1, head + 5 do
                assert(BotJoinParty(ids[i], ids[head]), 'alliance slot ' .. i)
            end

            local ok, reason = BotAllianceJoin(ids[head], owner:getID())
            assert(ok, tostring(reason))
        end

        assert(owner:getPartySize() == 6 and owner:getAllianceSize() == 18)
        xi.test.world:skipTime(2)
        local manual = {}
        for _, card in ipairs(GetSquad(owner:getID())) do
            assert(cards[card.slot] == card.id)
            card.race, card.face = 6, (card.slot + 2) % 16
            assert(SaveSquadMate(owner:getID(), card.slot, card) == card.id)
            owner:setCharVar('SQUAD_LOOK_' .. card.id, 1)
            manual[card.id] = card.race * 256 + card.face
        end

        refresh(manual)

        -- The new roll has no manual confirmation. Only the Fate result is supplied.
        xi.hardcore.randomSquadLook = function(player, mate)
            local model = player:getID() == owner:getID() and rolls[mate.id]
            if model then
                return math.floor(model / 256), model % 256
            end
        end

        for i, card in ipairs(cards) do
            owner:setCharVar('SQUAD_LOOK_' .. card, 0)
            rolls[card] = (i % 7 + 2) * 256 + i % 16
        end

        refresh(rolls)
    end)
end)
