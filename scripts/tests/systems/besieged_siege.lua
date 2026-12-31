-- Besieged for one player
local common = require('scripts/tests/helpers/siege')

describe('Siege', function()
    local player
    local now

    before_each(function()
        xi.test.world:setSetting('main.BESIEGED', 1)
        xi.test.world:setSetting('main.MAX_LEVEL', 99) -- every march. The worlds of 75 have their own cases below
        now = GetSystemTime()
        stub('GetSystemTime', function()
            return now
        end)
    end)

    local function mob(n) return GetMobByID(0x1000000 + 48 * 0x1000 + n) end
    local function npc(zone, n) return GetNPCByID(0x1000000 + zone * 0x1000 + n) end

    local function seconds(n, each)
        for i = 1, n do
            now = now + 1
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            xi.test.world:tick(xi.tick.TIME)
            if player then player:tick() end
            if each and each(i) then return i end
        end
    end

    local function reset()
        xi.siege.battle = nil
        for i = 1, 397 do local m = mob(i) if m and m:isSpawned() then DespawnMob(m:getID()) end end
        for i = 1, 3 do xi.siege.set('Ready' .. i, 0) end
        for i = 1, 15 do xi.siege.prisoners.release(i, true) end
        for _, v in ipairs({ 'Marching', 'Arrives', 'Waiting', 'Hard', 'Swarm', 'Wins', 'Victories', 'Defeats' }) do xi.siege.set(v, 0) end
        xi.siege.ready, xi.siege.look = nil, 0
        xi.candescence.setHolder(0)
        xi.siege.set('DefenceSet', 0)
        SetServerVariable('[Besieged]ImperialDefense', 0)
    end

    local function come(zone, level)
        reset()
        player = xi.test.world:spawnPlayer({ level = level or 99, zone = zone or xi.zone.AL_ZAHBI })
        common.closeEvents(player)
        player:addKeyItem(xi.keyItem.PSC_WILDCAT_BADGE)
        player:addMod(xi.mod.HP, 9000)
        player:setHP(9999)
        player:setUnkillable(true)
        assert(xi.besieged.getMercenaryRank(player) > 0, 'no mercenary')
    end

    after_each(function()
        if player then common.closeEvents(player) end
        reset()
        seconds(8) -- drain outstanding despawns before the next encounter
    end)

    -- Every bar that is up stands in its brackets: LSB lets monsters stroll and turn
    local function barsInPlace(wanted)
        local up = 0
        for _, g in ipairs(xi.siege.gates) do
            local m = mob(g.id)
            if m:isSpawned() and m:isAlive() then
                up = up + 1
                local p = m:getSpawnPos()
                assert(math.abs(m:getXPos() - p.x) + math.abs(m:getYPos() - p.y) + math.abs(m:getZPos() - p.z) < 0.02 and m:getRotPos() == g.facing,
                    string.format('bar %d at %.2f %.2f %.2f turned %d', g.id, m:getXPos(), m:getYPos(), m:getZPos(), m:getRotPos()))
            end
        end

        assert(not wanted or up == wanted, up .. ' bars')
    end

    it('nobody there', function()
        reset()
        player = xi.test.world:spawnPlayer({ level = 75, zone = xi.zone.WEST_RONFAURE })
        seconds(15)
        xi.siege.set('Ready1', GetSystemTime() - 1)
        seconds(20)
        assert(xi.siege.get('Marching') == 0, 'marching with nobody there')
    end)

    it('protects world settings from guests and preserves unrelated temporary items', function()
        come(nil, 75)
        local siege = require('scripts/commands/besieged')
        local astral = require('scripts/commands/candescence')
        local item = xi.item.CAGE_OF_AZOUPH_FIREFLIES
        assert(player:addTempItem(item, 1))
        player:setCharVar('COOP_GUEST', 1)
        siege.onTrigger(player, 'swarm', '3')
        astral.onTrigger(player, 'mamook')
        assert(xi.siege.get('Swarm') == 0 and xi.candescence.getHolder() == 0)
        player:setCharVar('COOP_GUEST', 0)
        siege.onTrigger(player, 'mamook', 'now')
        assert(xi.siege.battle and xi.siege.battle.army == 1)
        common.closeEvents(player)
        astral.onTrigger(player, 'halvung')
        assert(xi.candescence.getHolder() == 0)
        local items = xi.siege.battle.players[player:getID()].items
        assert(next(items) and player:getMod(xi.mod.EXPERIENCE_RETAINED) >= 100)
        siege.onTrigger(player, 'end')
        common.closeEvents(player)
        assert(not xi.siege.battle and player:getCurrency('imperial_standing') == 0)
        assert(player:hasItem(item, xi.inv.TEMP_ITEMS))
        for given in pairs(items) do
            assert(not player:hasItem(given, xi.inv.TEMP_ITEMS))
        end
    end)

    it('removes protection when the player leaves Al Zahbi mid-battle', function()
        come(nil, 75)
        local initial = player:getMod(xi.mod.EXPERIENCE_RETAINED)
        assert(xi.siege.start(2))
        common.closeEvents(player)
        assert(xi.siege.battle.players[player:getID()])
        player:gotoZone(xi.zone.WAJAOM_WOODLANDS)
        assert(player:getZoneID() == xi.zone.WAJAOM_WOODLANDS)
        assert(not xi.siege.battle.players[player:getID()])
        assert(player:getMod(xi.mod.EXPERIENCE_RETAINED) == initial)
        xi.siege.finish(true)
    end)

    it('waits for a mercenary after an interrupted march', function()
        come(xi.zone.WEST_RONFAURE, 75)
        xi.siege.set('Marching', 1)
        xi.siege.set('Arrives', GetSystemTime() - 1000)
        xi.siege.set('Waiting', GetSystemTime() - 1)
        seconds(15)
        assert(xi.siege.get('Waiting') == 0 and xi.siege.get('Marching') == 1)
        assert(xi.siege.get('Defeats') == 0 and xi.siege.get('Victories') == 0)
        player:gotoZone(xi.zone.AL_ZAHBI)
        seconds(15)
        assert(xi.siege.battle and xi.siege.battle.army == 1)
        common.closeEvents(player)
        xi.siege.finish(true)
        common.closeEvents(player)
    end)


    it('march', function()
        come()
        seconds(3)
        player:setPos(0, 0, 0, 0, xi.zone.WAJAOM_WOODLANDS)
        for _ = 1, 3 do xi.test.world:tick() player:tick() end
        assert(player:getZoneID() == xi.zone.WAJAOM_WOODLANDS, 'zone')
        xi.siege.ready = nil
        do
            seconds(15)
            assert(xi.siege.get('Ready1') > GetSystemTime(), 'no date')
            assert(xi.siege.get('Marching') == 0)
            xi.siege.set('Ready1', GetSystemTime() - 1)
            seconds(15)
            assert(xi.siege.get('Marching') == 1, 'not marching')
            local arrives = xi.siege.get('Arrives') - GetSystemTime()
            assert(arrives > 19 * 60 - 30 and arrives <= 30 * 60, 'arrives ' .. arrives)
            xi.siege.set('Arrives', GetSystemTime())
            seconds(15)
            assert(xi.siege.get('Waiting') > 0 and not xi.siege.battle, 'not waiting')
            xi.siege.set('Waiting', GetSystemTime())
            seconds(15)
            assert(xi.siege.get('Marching') == 0 and xi.siege.get('Victories') + xi.siege.get('Defeats') == 1, 'not settled')
        end
    end)

    it('trusts', function()
        come()
        assert(player:canUseMisc(xi.zoneMisc.TRUST), 'no trusts')
        assert(player:canUseMisc(xi.zoneMisc.MAZURKA), 'no mazurka')
    end)

    for armyId = 1, 3 do
        for _, wins in ipairs({ 0, 15, 30, 45 }) do
            it('win ' .. armyId .. ' ' .. wins, function()
                come()
                player:setPos(60, -0.5, 40)
                xi.siege.set('Wins', wins)
                do
                    assert(xi.siege.start(armyId), 'not started')
                    assert(player:isInEvent(), 'no scene')
                    common.closeEvents(player)
                    local army = xi.siege.armies[armyId]
                    local size = xi.siege.battle.total
                    for _, g in ipairs(xi.siege.generals) do
                        assert(mob(g.id):isAlive() and mob(g.id):getAllegiance() == xi.allegiance.PLAYER, g.name)
                        assert(npc(48, 501 + g.bit):getStatus() == xi.status.DISAPPEAR, 'npc stays')
                    end
                    local most = 0
                    local at = seconds(1500, function(i)
                        if not xi.siege.battle then return true end
                        local alive = 0
                        for n in pairs(xi.siege.battle.units) do alive = alive + 1 end
                        most = math.max(most, alive)
                        common.closeEvents(player)
                        if i % 12 == 0 then
                            for n in pairs(xi.siege.battle.units) do
                                local m = mob(n)
                                if m:isAlive() then
                                    assert(m:getMainLvl() < 125 and m:getMainLvl() > 60, m:getName() .. ' level ' .. m:getMainLvl())
                                    player:setPos(m:getXPos(), m:getYPos(), m:getZPos())
                                    m:updateEnmity(player)
                                    m:setHP(m:getMaxHP() / 2)
                                    seconds(2)
                                    if m:isAlive() then player:claimAndKillMob(m) end
                                    break
                                end
                            end
                        end
                    end)
                    assert(at, 'never over')
                end
                assert(xi.candescence.getHolder() == 0, 'lost')
                assert(xi.siege.get('Wins') == wins + 1, 'wins')
                assert(player:getCurrency('imperial_standing') > 1000, 'standing')
                assert(wins < 45 or player:getCurrency('is_accolades') > 0, 'accolades')
                common.closeEvents(player)
                seconds(4) -- allow the engine's three-second despawn to finish
                for n = 1, 397 do
                    local m = mob(n)
                    assert(not m:isSpawned(), string.format('still present after victory: %d %s', n, m:getName()))
                end
                assert(not player:hasStatusEffect(xi.effect.SERPENTS_GUILE), 'guile')
                assert(player:getMod(xi.mod.EXPERIENCE_RETAINED) == 0, 'retained')
            end)
        end

        for _, wins in ipairs({ 0, 15, 30, 45 }) do
            it('by themselves ' .. armyId .. ' ' .. wins, function()
                come()
                player:setPos(100, -0.5, 60)
                xi.siege.set('Wins', wins)
                do
                    assert(xi.siege.start(armyId), 'not started')
                    common.closeEvents(player)
                    local battle = xi.siege.battle
                    local at = seconds(1800, function(i)
                        if not xi.siege.battle then return true end
                    end)
                    assert(battle.wave > 0, 'no waves reached the city')
                    if at then
                        assert(xi.siege.get('Victories') + xi.siege.get('Defeats') == 1)
                    end
                end
            end)
        end
    end

    it('lost', function()
        come()
        player:setPos(100, -0.5, 60)
        do
            assert(xi.siege.start(2))
            common.closeEvents(player)
            seconds(30)
            for _, g in ipairs(xi.siege.generals) do mob(g.id):setHP(0) end
            local at = seconds(900, function() return not xi.siege.battle end)
            assert(at, 'nobody reaches the hall')
        end
        assert(xi.candescence.getHolder() == 2 and xi.besieged.getAstralCandescence() == 0, 'not taken')
        assert(xi.siege.get('Wins') == 0 and xi.siege.get('Defeats') == 1)
    end)

    it('prisoner', function()
        for army, zone in ipairs({ xi.zone.MAMOOK, xi.zone.HALVUNG, xi.zone.ARRAPAGO_REEF }) do
            come()
            do
                seconds(12)
                player:setPos(0, 0, 0, 0, zone)
                for _ = 1, 3 do xi.test.world:tick() player:tick() end
                local P     = xi.siege.prisoners
                local place = P.places[army]
                assert(P.capture(12, army) and P.capture(2, army), 'not captured') -- Gadalar, Allard
                assert(not P.capture(2, army), 'twice')
                assert(npc(48, 502):getStatus() == xi.status.DISAPPEAR and npc(48, 483):getStatus() == xi.status.DISAPPEAR, 'still in town')
                assert(GetVolatileServerVariable('[Besieged]GeneralsCaptured') == 2, 'mask')
                assert(P.count(army) == 2)
                local held = npc(zone, place.first + 11)
                assert(held:getName() == 'Gadalar' and held:getStatus() == xi.status.NORMAL, 'not in the cell')
                local door = npc(zone, xi.siege.get('Cell12'))
                assert(held:checkDistance(door) < 3, 'far from the door')
                player:setPos(door:getXPos(), door:getYPos(), door:getZPos())
                player.entities:gotoAndTrigger(door)
                xi.test.world:tick()

                player:addItem(place.key, 1)
                local other = npc(zone, xi.siege.get('Cell12') == place.from and place.from + 1 or place.from)
                if other:getID() ~= npc(zone, xi.siege.get('Cell2')):getID() then
                    player.actions:tradeNpc(other, { place.key })
                    xi.test.world:tick()
                    assert(player:hasItem(place.key), 'key gone at an empty cell')
                end

                player:setPos(door:getXPos(), door:getYPos(), door:getZPos())
                player.actions:tradeNpc(door, { place.key })
                xi.test.world:tick()
                assert(not player:hasItem(place.key), 'key kept ' .. player:checkDistance(door) .. ' ' .. door:getName() .. ' ev ' .. tostring(player:isInEvent()) .. ' free ' .. tostring(P.isCaptive(12)))
                assert(not P.isCaptive(12) and P.isAway(12), 'not freed')
                assert(player:getCurrency('imperial_standing') == 3000, 'standing ' .. player:getCurrency('imperial_standing'))
                seconds(12)
                assert(held:getStatus() == xi.status.DISAPPEAR, 'still in the cell')
                assert(npc(48, 502):getStatus() == xi.status.DISAPPEAR, 'home too early')
                xi.siege.set('Back12', GetSystemTime())
                seconds(12)
                assert(npc(48, 502):getStatus() == xi.status.NORMAL, 'not home')

                -- a thief's tools
                door = npc(zone, xi.siege.get('Cell2'))
                player:setPos(door:getXPos(), door:getYPos(), door:getZPos())
                player:addItem(xi.item.SKELETON_KEY, 1)
                player.actions:tradeNpc(door, { xi.item.SKELETON_KEY })
                xi.test.world:tick()
                assert(player:hasItem(xi.item.SKELETON_KEY), 'a warrior used it')
                player:changeJob(xi.job.THF)
                for _ = 1, 40 do
                    if not P.isCaptive(2) then break end
                    player:delStatusEffect(xi.effect.WEAKNESS)
                    if not player:hasItem(xi.item.SKELETON_KEY) then player:addItem(xi.item.SKELETON_KEY, 1) end
                    player.actions:tradeNpc(door, { xi.item.SKELETON_KEY })
                    xi.test.world:tick()
                end
                assert(not P.isCaptive(2), 'the tools never work')
                assert(player:getCurrency('imperial_standing') == 4500, 'standing')

                P.onTownTrigger(player, npc(48, 502))
                assert(player:hasItem(xi.item.UNAPPRAISED_BOX) and player:getItemCount(xi.item.UNAPPRAISED_BOX) == 1, 'no box')
                P.onTownTrigger(player, npc(48, 502))
                assert(player:getItemCount(xi.item.UNAPPRAISED_BOX) == 1, 'two boxes')
                xi.siege.report(player)
            end
        end
    end)

    it('box', function()
        come()
        do
            player:setCharVar('[Siege]Thanks1', 1)
            xi.siege.prisoners.onTownTrigger(player, npc(48, 480))
            player:addGil(1000)
            local chocho = npc(48, 500)
            player:setPos(chocho:getXPos(), chocho:getYPos(), chocho:getZPos())
            player.actions:tradeNpc(chocho, { xi.item.UNAPPRAISED_BOX })
            xi.test.world:tick()
            common.closeEvents(player)
            assert(not player:hasItem(xi.item.UNAPPRAISED_BOX), 'not appraised')
        end
    end)

    for _, strength in ipairs({ 20, 100, 200 }) do
        it('defence ' .. strength, function()
            come()
            player:setPos(100, -0.5, 60)
            xi.siege.set('DefenceSet', 1)
            SetServerVariable('[Besieged]ImperialDefense', strength)
            xi.siege.set('Wins', 18)
            do
                assert(xi.siege.start(3), 'not started')
                common.closeEvents(player)
                local battle = xi.siege.battle
                local g, k = 0, {}
                for id in pairs(battle.gates) do g = g + 1 assert(mob(id):isAlive() and mob(id):getMaxHP() <= 100, 'gate hp ' .. mob(id):getMaxHP()) end
                for id, a in pairs(battle.allies) do k[a.kind] = (k[a.kind] or 0) + 1 assert(mob(id):isAlive()) end
                assert(npc(48, 479):getStatus() == xi.status.DISAPPEAR and npc(48, 494):getStatus() == xi.status.DISAPPEAR, 'shops open')
                battle.traitor = strength == 200
                local at = seconds(1500, function(i)
                    if i == 40 and strength == 200 then mob(393):setHP(mob(393):getMaxHP() / 2) end
                    if i == 44 and strength == 200 then local turned = 0 for n = 393, 397 do if mob(n):getAllegiance() == xi.allegiance.MOB then turned = turned + 1 end end assert(turned == 1 and not battle.traitor, 'traitors ' .. turned) end
                    if i == 40 and strength == 20 then mob(389):setHP(mob(389):getMaxHP() / 3) end
                    if i == 43 and strength == 20 then assert(mob(391):isSpawned(), 'no mine') end
                    if i == 60 and strength == 20 then assert(not mob(391):isSpawned(), 'mine stays') end
                    return not xi.siege.battle
                end)
                assert(at, 'defence did not finish')
            end
            assert(npc(48, 482):getStatus() == xi.status.NORMAL)
        end)
    end

    it('streets', function()
        come()
        player:setPos(70, -0.5, 45)
        seconds(3)
        xi.siege.start(1)
        seconds(2)
        common.closeEvents(player)
        for n = 478, 583 do
            local who = npc(48, n)
            if who and who:getStatus() == xi.status.NORMAL and not who:getName():find('Home') and not who:getName():find('Moogle') and n ~= 580 then error('stays ' .. n .. who:getName()) end
        end
        xi.siege.finish(true)
        common.closeEvents(player)
        assert(npc(48, 482):getStatus() == xi.status.NORMAL and npc(48, 479):getStatus() == xi.status.NORMAL and npc(48, 543):getStatus() ~= xi.status.NORMAL, 'not back')
    end)

    it('doors', function()
        come()
        seconds(12)
        local function closed(list)
            local c = 0
            for _, n in ipairs(list) do if npc(48, n):getAnimation() == xi.animation.CLOSE_DOOR then c = c + 1 end end
            return c
        end
        local doors = {}
        for _, g in ipairs(xi.siege.gates) do
            table.insert(doors, g.door)
            local d, m = npc(48, g.door), mob(g.id)
            assert(math.abs(d:getXPos() - m:getSpawnPos().x) + math.abs(d:getZPos() - m:getSpawnPos().z) < 1, 'wrong door ' .. g.door)
        end
        assert(closed(doors) == 0 and closed(xi.siege.seals) == 0 and closed(xi.siege.hallDoors) == 2, 'peace')
        xi.siege.start(1)
        common.closeEvents(player)
        assert(closed(doors) == 5 and closed(xi.siege.seals) == 5 and closed(xi.siege.hallDoors) == 2, 'battle ' .. closed(doors) .. closed(xi.siege.seals))
        for _, g in ipairs(xi.siege.gates) do
            local m = mob(g.id)
            if m:isSpawned() then
                assert(m:getRotPos() == g.facing, 'rotation ' .. g.id .. ' ' .. m:getRotPos())
                assert(math.abs(m:getXPos() - m:getSpawnPos().x) + math.abs(m:getZPos() - m:getSpawnPos().z) < 0.1, string.format('place %d (%.2f %.2f %.2f) spawn (%.2f %.2f %.2f)', g.id, m:getXPos(), m:getYPos(), m:getZPos(), m:getSpawnPos().x, m:getSpawnPos().y, m:getSpawnPos().z))
            end
        end
        mob(1):setSpawn(-42, -0.5, 62, 0)
        SpawnMob(mob(1):getID())
        mob(1):updateEnmity(mob(328))
        seconds(20)
        assert(mob(328):getHP() < 100, 'not hit')
        assert(not mob(328):isEngaged(), 'the gate fought back')
        assert(math.abs(mob(328):getXPos() + 40) < 0.1 and math.abs(mob(328):getZPos() - 60.75) < 0.1, 'moved')
        assert(mob(328):getRotPos() == 192, 'turned to ' .. mob(328):getRotPos())
        DespawnMob(mob(1):getID())
        player:setPos(100, -0.5, 60)
        mob(327):setHP(0)
        mob(336):setHP(0)
        seconds(4)
        assert(npc(48, 427):getAnimation() == xi.animation.OPEN_DOOR and closed(doors) == 4 and closed(xi.siege.seals) == 4, 'after')
        assert(bit.band(mob(328):getBehavior(), xi.behavior.NO_TURN) ~= 0, 'turns')
        for _, g in ipairs(xi.siege.generals) do mob(g.id):setHP(0) end
        seconds(4)
        assert(closed(xi.siege.seals) == 0 and closed(xi.siege.hallDoors) == 0, 'hall closed')
        xi.siege.finish(true)
        common.closeEvents(player)
        assert(closed(doors) == 0 and closed(xi.siege.seals) == 0 and closed(xi.siege.hallDoors) == 2, 'afterwards')
    end)

    for _, case in ipairs({ { 1, 0, 2 }, { 2, 0, 2 }, { 3, 0, 2 }, { 1, 0, 3 }, { 2, 45, 3 }, { 3, 45, 3 } }) do
        it('swarm ' .. table.concat(case, ' '), function()
            local command  = require('scripts/commands/besieged')
            come()
            player:setPos(100, -0.5, 60)
            xi.siege.set('Wins', case[2])
            command.onTrigger(player, 'swarm', tostring(case[3]))
            do
                assert(xi.siege.start(case[1]))
                common.closeEvents(player)
                local battle = xi.siege.battle
                local want   = (case[2] == 45 and 64 or 30) * case[3]
                assert(battle.total == want, 'attackers ' .. battle.total .. ' of ' .. want)
                local most, seen, was, at = 0, 0, {}, nil
                at = seconds(3600, function(i)
                    if not xi.siege.battle then return true end
                    local here = 0
                    for n, own in pairs(battle.units) do
                        if not own.extra then here = here + 1 end
                        if was[n] ~= own and not own.extra then seen = seen + 1 was[n] = own end
                    end
                    most = math.max(most, here)
                    if i % 3 == 0 then -- the player helps
                        for n, own in pairs(battle.units) do
                            if mob(n):isAlive() then mob(n):takeDamage(math.ceil(mob(n):getMaxHP() / 3), player) break end
                        end
                    end
                end)
                assert(not xi.siege.battle, 'not over')
                assert(#battle.queue > 0 or seen == battle.total, 'came ' .. seen)
                assert(battle.waves <= 10, 'waves ' .. battle.waves)
                common.closeEvents(player)
            end
            command.onTrigger(player, 'swarm')
            assert(xi.siege.get('Swarm') == 1, 'off')
        end)
    end

    it('officer', function()
        come()
        seconds(3)
        local id  = assert(xi.siege.officer, 'nobody')
        local npc = GetNPCByID(id)
        assert(npc:getStatus() == xi.status.NORMAL, 'hidden')
        assert(GetZone(xi.zone.AL_ZAHBI):isNavigablePoint({ x = npc:getXPos(), y = npc:getYPos(), z = npc:getZPos() }), 'stands wrong')
        -- What the game is told of his looks: the same uniform as the Imperial Gate Guard Falzuuk's
        local function looks(wanted)
            player.entities:moveTo(wanted)
            player.packets:clear()
            player:sendEntityUpdateToPlayer(GetNPCByID(wanted), xi.entityUpdate.ENTITY_SPAWN, xi.updateType.UPDATE_ALL_CHAR)
            local read = require('scripts.tests.helpers.packet_reader')
            local found
            for _, packet in ipairs(player.packets:getIncoming()) do
                local d = packet.data
                if packet.type == 0x00E and read.readU32(d, 4) == wanted and bit.band(d[0x0A], 0x30) == 0x10 then
                    if wanted == id then
                        assert(read.readString(d, 0x44, 16) == 'Siege Officer')
                    end

                    found = {}
                    for byte = 0x30, 0x43 do
                        table.insert(found, string.format('%02X', d[byte]))
                    end
                end
            end

            return assert(found, 'not seen ' .. wanted)
        end

        local his, guards = looks(id), looks(16974384)
        assert(his[3] == '08' and his[4] == guards[4], 'race ' .. table.concat(his, ' '))
        assert(table.concat(his, ' ', 5) == table.concat(guards, ' ', 5), table.concat(his, ' ') .. ' / ' .. table.concat(guards, ' '))

        local function pick(...)
            player.entities:gotoAndTrigger('DE_Siege_Officer')
            for _, choice in ipairs({ ... }) do common.answer(player, choice) end
        end

        pick('Number of enemies', 'Triple')
        assert(xi.siege.get('Swarm') == 3 and xi.siege.get('Hard') == 0, 'triple ' .. xi.siege.get('Swarm'))
        pick('Strength of the army', 'Level 9 or more')
        assert(xi.siege.get('Hard') == 9 and xi.siege.march().level == 9, 'level')
        pick('How things stand')
        pick('Nothing')
        pick('Number of enemies', 'Double')
        pick('Strength of the army', 'As usual')
        assert(xi.siege.get('Swarm') == 2 and xi.siege.get('Hard') == 0, 'back')
        xi.siege.start(1)
        common.closeEvents(player)
        assert(xi.siege.battle.total == 60, 'not double')
        seconds(2)
        assert(npc:getStatus() == xi.status.DISAPPEAR, 'stays in the battle')
        xi.siege.finish(true)
        common.closeEvents(player)
        seconds(3)
        assert(npc:getStatus() == xi.status.NORMAL and xi.siege.officer == id, 'does not come back')
        pick('Number of enemies', 'Normal')
        assert(xi.siege.get('Swarm') == 1, 'normal')
    end)

    it('hard', function()
        local command = require('scripts/commands/besieged')
        come()
        xi.siege.set('Wins', 0)
        local normal = xi.siege.march().level
        command.onTrigger(player, 'hard')
        assert(normal == 1 and xi.siege.march().level == 5 and xi.siege.get('Wins') == 0, 'on')
        for armyId = 1, 3 do
            for _ = 1, 3 do
                assert(xi.siege.start(armyId))
                common.closeEvents(player)
                assert(xi.siege.battle.leader and xi.siege.battle.total >= 42, 'no leader')
                xi.siege.finish(true)
                common.closeEvents(player)
            end
        end

        assert(xi.siege.get('Wins') == 9, 'streak')
        for level = 1, 13 do
            command.onTrigger(player, 'hard', tostring(level))
            assert(xi.siege.march().level == math.max(3, level), 'level ' .. level)
        end

        command.onTrigger(player, 'hard', '14')
        assert(xi.siege.get('Hard') == 13, 'too high')
        xi.siege.set('Wins', 45)
        command.onTrigger(player, 'hard', '5')
        assert(xi.siege.march().level == 13, 'weaker')
        command.onTrigger(player, 'hard')
        xi.siege.set('Wins', 0)
        assert(xi.siege.get('Hard') == 0 and xi.siege.march().level == 1, 'off')
        command.onTrigger(player, 'hard', 'on')
        command.onTrigger(player, 'hard', 'off')
        assert(xi.siege.march().level == 1, 'off by name')
        xi.siege.report(player)
    end)

    it('stays at the 75 era below a cap of 99', function()
        come(nil, 75)
        xi.test.world:setSetting('main.MAX_LEVEL', 75)
        for wins, want in pairs({ [0] = { 1, 66 }, [15] = { 5, 71 }, [24] = { 8, 74 }, [30] = { 8, 75 }, [45] = { 8, 75 }, [500] = { 8, 75 } }) do
            xi.siege.set('Wins', wins)
            local march = xi.siege.march()
            assert(march.level == want[1] and march.enemy == want[2], string.format('%d wins: level %d, enemies %d', wins, march.level, march.enemy))
        end

        xi.siege.set('Wins', 0)
        xi.siege.set('Hard', 13) -- chosen while the cap was 99
        assert(xi.siege.march().level == 8)
        assert(xi.siege.start(1))
        common.closeEvents(player)
        seconds(40, function()
            for n in pairs(xi.siege.battle.units) do
                assert(mob(n):getMainLvl() <= 78, 'level ' .. mob(n):getMainLvl())
            end
        end)
        assert(xi.siege.isDefending(player), 'has no part in it')
        xi.siege.finish(true)
        assert(not xi.siege.isDefending(player))
    end)

    it('does nothing while it is switched off', function()
        come(nil, 75)
        xi.siege.prisoners.capture(3, 2)
        xi.candescence.setHolder(2)
        xi.test.world:setSetting('main.BESIEGED', 0)
        xi.siege.stoodDown = nil
        for i = 1, 3 do xi.siege.set('Ready' .. i, 1) end
        seconds(15)
        assert(not xi.siege.start(1) and not xi.siege.setOut(1) and xi.siege.map() == nil)
        assert(xi.siege.get('Marching') == 0 and not xi.siege.battle)
        assert(xi.candescence.getHolder() == 0 and not xi.siege.prisoners.isAway(3), 'somebody is still away')
    end)

    it('gates to look at', function()
        come()
        for index, g in ipairs(xi.siege.gates) do
            assert(xi.siege.showGates(player, index))
            seconds(4)
            local d = player:checkDistance(mob(g.id))
            assert(d > 4 and d < 6, 'distance ' .. d)
            assert(GetZone(xi.zone.AL_ZAHBI):isNavigablePoint({ x = player:getXPos(), y = player:getYPos(), z = player:getZPos() }), 'stands wrong at ' .. index)
        end

        seconds(30)
        barsInPlace(8)
        local _, shown = xi.siege.showGates(player)
        seconds(4)
        assert(not shown and not mob(329):isSpawned() and npc(48, 462):getAnimation() == xi.animation.OPEN_DOOR, 'open again')
        xi.siege.showGates(player)
        xi.siege.start(1)
        common.closeEvents(player)
        seconds(3)
        assert(not mob(331):isSpawned() or xi.siege.defence() >= 171, 'left over')
        xi.siege.finish(true)
        common.closeEvents(player)
        seconds(4) -- the engine sends a fade before removing the gate
        assert(not mob(329):isSpawned(), 'after')
    end)

    for army = 1, 3 do
        it('walks where one can ' .. army, function()
            come()
            player:setPos(100, -0.5, 60)
            xi.siege.set('DefenceSet', 1)
            SetServerVariable('[Besieged]ImperialDefense', 185)
            xi.siege.start(army)
            common.closeEvents(player)
            local zone = GetZone(xi.zone.AL_ZAHBI)
            local steps, off, posed, seen = 0, 0, 0, 0
            for n = 335, 397 do
                local m = mob(n)
                if m:isSpawned() then
                    seen = seen + 1
                    assert(zone:isNavigablePoint({ x = m:getXPos(), y = m:getYPos(), z = m:getZPos() }), n .. ' stands where one can\'t walk')
                end
            end

            assert(seen >= 25, seen .. ' defenders')
            seconds(600, function()
                if not xi.siege.battle then
                    return true
                end

                barsInPlace()
                for n = 1, 397 do
                    local m = mob(n)
                    if m:isSpawned() and m:isAlive() then
                        if n >= 327 and n <= 334 then
                            posed = posed + (m:getAnimation() == xi.animation.ATTACK and 1 or 0)
                        else
                            steps = steps + 1
                            off   = off + (zone:isNavigablePoint({ x = m:getXPos(), y = m:getYPos(), z = m:getZPos() }) and 0 or 1)
                        end
                    end
                end
            end)
            assert(posed == 0, 'a bar moved')
            assert(off <= steps / 1000, off .. ' steps where one can\'t walk')
        end)
    end

    it('copies', function()
        come()
        do
            xi.siege.set('Wins', 18)
            assert(xi.siege.start(1))
            common.closeEvents(player)
            xi.siege.battle.queue = { { id = 87, rank = 'captain', goal = 1 }, { id = 5, goal = 1 }, { id = 7, goal = 2 }, { id = 9, goal = 2 } }
            xi.siege.battle.total = 4
            xi.siege.battle.waves = 1
            seconds(28)
            assert(xi.siege.battle, 'over already')
            assert(mob(87):isSpawned() and mob(6):isSpawned() and mob(8):isSpawned(), 'no companions ' .. tostring(mob(87):isSpawned()) .. tostring(mob(5):isSpawned()) .. tostring(mob(6):isSpawned()) .. tostring(mob(7):isSpawned()) .. tostring(mob(8):isSpawned()) .. ' queue ' .. #xi.siege.battle.queue)
            assert(xi.siege.battle.units[6].extra and not xi.siege.battle.units[5].extra)
            for _ = 1, 6 do -- a hit can interrupt him
                if mob(87):isAlive() and not mob(88):isSpawned() then
                    mob(87):castSpell(xi.magic.spell.UTSUSEMI_ICHI, mob(87))
                    seconds(8)
                end
            end

            assert(mob(88):isSpawned() and mob(90):isSpawned(), 'no copies')
        end
    end)

    it('map', function()
        come()
        do
            seconds(12)
            local m = xi.siege.map()
            assert(#m == 17 and m[1] == 0 and m[2] == 2 and m[3] == 0 and m[4] >= 50 and m[4] < 100, table.concat(m, ' '))
            xi.siege.setOut(2)
            m = xi.siege.map()
            assert(m[2] == 1 and m[8] == 1 and m[9] == 100 and m[10] == 1, table.concat(m, ' '))
            xi.siege.prisoners.capture(3, 2)
            xi.candescence.setHolder(2)
            m = xi.siege.map()
            assert(m[1] == 2 and m[8] == 4 and m[12] == 1, table.concat(m, ' '))
            local ffi = require('ffi')
            local request = ffi.new('uint8_t[4]')
            player.packets:clear()
            player.packets:send(0x05A, request, ffi.sizeof(request))
            local seen
            for _, p in pairs(player.packets:getIncoming()) do
                if p.type == 0x05E then
                    local o = 4 + 0x9C
                    local function u32(at) return p.data[at] + p.data[at + 1] * 0x100 + p.data[at + 2] * 0x10000 + p.data[at + 3] * 0x1000000 end
                    seen = { u32(o), u32(o + 4), u32(o + 8), u32(o + 12), p.size }
                end
            end
            assert(seen, 'no map')
            assert(bit.band(seen[1], 3) == 2, 'holder ' .. bit.band(seen[1], 3))
            assert(bit.band(seen[3], 7) == 4 and bit.band(bit.rshift(seen[3], 3), 255) == m[9] and bit.band(bit.rshift(seen[3], 20), 15) == 1, 'halvung')
        end
    end)
end)
