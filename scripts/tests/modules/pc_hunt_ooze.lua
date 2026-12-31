-----------------------------------
-- BotCreate persists test characters. A fresh disposable database is required.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') ~= '1' then
    return
end

local hunt = require('modules/custom/lua/bots_hunt')
local reader = require('scripts.tests.helpers.packet_reader')

describe('Bot-only hunt on a Beadeaux Ooze', function()
    local bots = {}
    local ooze

    after_each(function()
        if ooze then
            ooze:removeListener('HUNT_DAMAGE')
        end

        for i = #bots, 1, -1 do
            local id = bots[i].id
            BotAttackOff(id)
            BotLeaveParty(id)
            BotLogout(id)
        end

        xi.test.world:tick()
        xi.test.world:skipTime(11)
        if ooze then
            ooze:respawn()
        end
    end)

    it('engages both followers and sends a bot claim to the spectator', function()
        xi.test.world:setSetting('main.NEW_CHARACTER_CUTSCENE', 0)
        local area = xi.zone.BEADEAUX
        local observer = xi.test.world:spawnPlayer({ zone = area, job = xi.job.WAR, level = 75 })
        observer:setUnkillable(true)
        ooze = observer.entities:moveTo(17379352)
        ooze:respawn()
        xi.test.world:skipTime(5)
        ooze:setMobMod(xi.mobMod.NO_MOVE, 1)
        ooze:setAutoAttackEnabled(false)
        ooze:setUnkillable(true)
        ooze:setMobAbilityEnabled(false)
        ooze:setMaxHP(30000)
        ooze:setHP(30000)
        local camp = ooze:getPos()
        local party, hits, attempts = {}, {}, {}
        ooze:addListener('TAKE_DAMAGE', 'HUNT_DAMAGE', function(_, amount, attacker)
            if attacker then
                attempts[attacker:getID()] = (attempts[attacker:getID()] or 0) + 1
            end

            if amount > 0 and attacker then
                hits[attacker:getID()] = true
            end
        end)

        for i, name in ipairs({ 'Oozebryn', 'Oozedara', 'Oozejory' }) do
            local id, reason = BotCreate(name, xi.race.HUME_M, 0, xi.job.WAR, xi.nation.BASTOK, area, camp.x + 1, camp.y, camp.z)
            assert(id and id > 0, tostring(reason))
            party[id] = true
            bots[i] = { id = id }
            assert(BotLogin(id))
            local st = assert(xi.bots.state(id))
            -- Drive real hunt turns at one-second intervals instead of waiting for the scheduler.
            st.token, st.thoughtAt = nil, nil
            st.hunt = { zone = area, camp = camp, phase = 'member', untilT = os.time() + 120 }
            local bot = assert(GetPlayerByID(id))
            bot:setLevel(42)
            bot:capAllSkills()
            bot:setUnkillable(true)
            -- Test assistance and claim ownership independently of starter gear.
            bot:setMod(xi.mod.ACC, 1000)
            bot:setMod(xi.mod.ATT, 500)
            bot:setMod(xi.mod.STR, 100)
            bot:setPos(camp.x + 1.5, camp.y, camp.z + (i - 2) * 0.7 + 0.2)
            bot:lookAt(camp)
            bots[i].entity, bots[i].state = bot, st
            if i > 1 then
                assert(BotJoinParty(id, bots[1].id), 'bot failed to join')
            end
        end

        local head = bots[1]
        assert(head.entity:getPartySize() == 3)
        local lead = head.state.hunt
        lead.leaderOf, lead.phase, lead.target = true, 'fight', ooze:getID()
        observer.packets:clear()
        -- Leave the first action and its claim to the hunt.
        assert(not ooze:isEngaged() and not head.entity:hasClaim(ooze), 'hunt started in combat')
        local visible = false
        for _ = 1, 75 do
            hunt.fight(head.entity, lead, ooze)
            for i = 2, 3 do
                hunt.think(bots[i].entity, bots[i].state)
            end

            xi.test.world:skipTime(1)
            xi.test.world:tick()
            for _, packet in ipairs(observer.packets:getIncoming()) do
                if packet.type == 0x00E and packet.size >= 48 and reader.readU32(packet.data, 4) == ooze:getID() then
                    if party[reader.readU32(packet.data, 44)] then
                        visible = true
                    end
                end
            end

            observer.packets:clear()
            if visible and hits[head.id] and hits[bots[2].id] and hits[bots[3].id] then
                break
            end
        end

        for i, info in ipairs(bots) do
            local target = info.entity:getTarget()
            local position = info.entity:getPos()
            assert(hits[info.id], string.format(
                'bot %d did no damage, engaged %s, on Ooze %s, damage events %d, offset (%.2f, %.2f)',
                i, tostring(info.entity:isEngaged()), tostring(target ~= nil and target:getID() == ooze:getID()),
                attempts[info.id] or 0, position.x - camp.x, position.z - camp.z))
        end

        assert(head.entity:hasClaim(ooze), 'the bot party did not hold the Ooze')
        assert(not observer:hasClaim(ooze), 'spectator received the claim')
        assert(visible, 'no claim in spectator packets')
    end)
end)
