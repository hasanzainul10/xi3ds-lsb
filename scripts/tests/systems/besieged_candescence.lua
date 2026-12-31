-- The three battles for the Astral Candescence
local common = require('scripts/tests/helpers/siege')

describe('Candescence', function()
    local player

    local function seconds(n)
        for _ = 1, n do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            if player then player:tick() end
        end
    end

    local battles =
    {
        { 'MAMOOK', 534, 457, { 17043872, 17043873, 17043874 }, 492, 493, 2811, 'Mamool_Ja_Spearman' },
        { 'HALVUNG', 544, 438, { 17031565, 17031566, 17031567 }, 523, 524, 2812, 'Troll_Combatant' },
        { 'ARRAPAGO_REEF', 591, 493, { 16998835, 16998836, 16998837 }, 571, 571, 2813, 'Lamia_Graverobber' },
    }

    local function id(zone, n) return 0x1000000 + zone * 0x1000 + n end

    local function ground(x, y, z)
        for _, up in ipairs({ 0, 1, -1, 2, -2 }) do
            if player:getZone():isNavigablePoint({ x = x, y = y + up, z = z }) then return true end
        end
    end

    local function come(b, holder)
        player = xi.test.world:spawnPlayer({ level = 99, zone = xi.zone[b[1]] })
        common.closeEvents(player)
        player:addMod(xi.mod.HP, 9000)
        player:setHP(9999)
        player:setUnkillable(true)
        local place = xi.candescence.places[player:getZoneID()]
        xi.candescence.setHolder(holder or place.holder)
        return player:getZoneID(), place
    end

    local function enter(b, place)
        for _, ki in ipairs(place.keyItems) do player:addKeyItem(ki) end
        local door = GetNPCByID(id(player:getZoneID(), b[2]))
        assert(not door:getUntargetable(), 'the door cannot be targeted')
        player:setPos(door:getXPos(), door:getYPos(), door:getZPos())
        player.bcnm:enter(door:getID(), b[7])
        seconds(3)
        assert(player:getBattlefield(), 'not in')
        for _, ki in ipairs(place.keyItems) do assert(not player:hasKeyItem(ki), 'key item kept') end
    end

    before_each(function()
        xi.test.world:setSetting('main.BESIEGED', 1)
    end)

    after_each(function()
        local battlefield = player and player:getBattlefield()
        if battlefield then
            battlefield:cleanup(true)
        end

        -- Drain the battlefield handler's delayed exit before reusing the same arena.
        seconds(15)
        xi.candescence.setHolder(0)
    end)

    -- By clicking, as a player does. Next to each other: the door, which can't be targeted, and the point in front of it
    for i, b in ipairs(battles) do
        it(b[1] .. ' door', function()
            local _, place = come(b)
            assert(GetNPCByID(id(player:getZoneID(), ({ 499, 525, 572 })[i])):getUntargetable(), 'the door itself')
            local door = GetNPCByID(id(player:getZoneID(), b[2]))
            player:setPos(door:getXPos(), door:getYPos(), door:getZPos())
            xi.test.world:tick()
            player.actions:trigger(door)
            assert(not player:isInEvent(), 'something happens without the key items')
            for _, ki in ipairs(place.keyItems) do player:addKeyItem(ki) end
            player.actions:trigger(door)
            assert(player:isInEvent(), 'no battle menu')
            common.closeEvents(player)
            player.bcnm:enter(door:getID(), b[7])
            seconds(3)
            assert(player:getBattlefield(), 'not in')
            player:setPos(door:getXPos(), door:getYPos(), door:getZPos())
            xi.test.world:tick()
            player.actions:trigger(door)
            assert(player:isInEvent(), 'no way out from inside')
            common.closeEvents(player)
        end)
    end

    it('MAMOOK three doors with one key', function()
        come(battles[1])
        player:addItem(xi.item.MAMOOK_TANSCALE_KEY)
        local function open(n, x, z)
            local door = GetNPCByID(id(65, n))
            door:setPos(x, door:getYPos(), z) -- the test tool puts the player exactly on the door, which has to be the locked side
            xi.test.world:tick()
            player.actions:tradeNpc(door, { xi.item.MAMOOK_TANSCALE_KEY })
            assert(door:getAnimation() == xi.animation.OPEN_DOOR, 'shut ' .. n)
            seconds(20)
        end
        open(494, 403, 420) open(496, 340, 323) open(497, 300, 203)
        assert(player:getItemCount(xi.item.MAMOOK_TANSCALE_KEY) == 1, 'key broken')
        local last = GetNPCByID(id(65, 498))
        player:setPos(243, 47.5, 140) xi.test.world:tick() player.actions:trigger(last) xi.test.world:tick()
        assert(last:getAnimation() == xi.animation.OPEN_DOOR, 'the last door stays shut')
        -- Down on the first map it breaks as ever
        open(488, -277, -260)
        assert(player:getItemCount(xi.item.MAMOOK_TANSCALE_KEY) == 0, 'key whole')
    end)

    it('ARRAPAGO_REEF belly dance', function()
        local b = battles[3]
        local _, place = come(b)
        enter(b, place)
        local mob = GetMobByID(b[4][1])
        for _, m in ipairs({ b[4][2], b[4][3] }) do
            local one = GetMobByID(m)
            assert(one:getXPos() > -92 and one:getYPos() > -8.5, 'still at the pillar')
        end

        local dance = require('scripts/actions/mobskills/belly_dance')
        local shown
        local skill = { setMsg = function(_, msg) shown = msg end }
        player:setUnkillable(true)
        player:setPos(mob:getXPos() + 4, mob:getYPos(), mob:getZPos(), 0)
        player:setTP(1500)
        dance.onMobWeaponSkill(mob, player, skill)
        assert(player:getTP() == 1500 and shown == xi.msg.basic.SKILL_MISS, 'turned away')
        player:lookAt(mob:getPos())
        dance.onMobWeaponSkill(mob, player, skill)
        assert(player:getTP() == 0 and shown == xi.msg.basic.TP_REDUCED, 'TP ' .. player:getTP())
        assert(not player:hasStatusEffect(xi.effect.CHARM_I), 'charmed alone')

        -- Two players: as on retail
        local two = { getID = function() return b[7] end, getPlayerCount = function() return 2 end }
        local pretend = setmetatable({ getBattlefield = function() return two end }, { __index = function(_, k) return function(_, ...) return mob[k](mob, ...) end end })
        local move = xi.mobskills.mobStatusEffectMove
        local charm
        xi.mobskills.mobStatusEffectMove = function(_, _, effect) charm = effect return xi.msg.basic.SKILL_MISS end
        dance.onMobWeaponSkill(pretend, setmetatable({}, { __index = function(_, k) return function(_, ...) return k == 'isFacing' or player[k](player, ...) end end }), skill)
        xi.mobskills.mobStatusEffectMove = move
        assert(charm == xi.effect.CHARM_I, 'no charm for two')

        -- and the real move, through the server
        player:setTP(1500)
        mob:updateEnmity(player)
        seconds(3)
        player:lookAt(mob:getPos())
        mob:useMobAbility(xi.mobSkill.BELLY_DANCE)
        seconds(6)
        assert(not player:hasStatusEffect(xi.effect.CHARM_I), 'charmed')
    end)

    for _, b in ipairs(battles) do
        it(b[1] .. ' win', function()
            local z, place = come(b)
            assert(xi.besieged.getAstralCandescence() == 0, 'candescence')
            enter(b, place)
            do
                local plinth = GetNPCByID(id(z, b[3]))
                assert(plinth:getXPos() ~= 0, 'plinth')
                for i, m in ipairs(b[4]) do
                    local mob = GetMobByID(m)
                    assert(mob:isSpawned() and mob:getMaxHP() >= 9500, m .. ' ' .. mob:getMaxHP())
                    assert(ground(mob:getXPos(), mob:getYPos(), mob:getZPos()), m .. ' in the air')
                    assert(mob:checkDistance(plinth) < 25, 'far from the plinth')
                end
                xi.candescence.plinthTrigger(player, plinth)
                assert(xi.candescence.getHolder() == place.holder, 'taken too early')
                for i, m in ipairs(b[4]) do
                    local mob = GetMobByID(m)
                    player:setPos(mob:getXPos(), mob:getYPos(), mob:getZPos())
                    mob:updateEnmity(player)
                    seconds(8)
                    mob:setTP(3000)
                    mob:setHP(mob:getMaxHP() * 0.3)
                    seconds(60)
                    player:claimAndKillMob(mob)
                    seconds(2)
                end
                assert(player:getBattlefield(), 'over without the plinth')
                for index = 1, 3 do
                    assert(player:getBattlefield():getLocalVar(string.format('defeated%d', index)) == 1, string.format('Missing defeat %d', index))
                end

                assert(xi.candescence.activeBattle == b[7], 'Arena was cleared by an unrelated exit')
                player:setPos(plinth:getXPos(), plinth:getYPos(), plinth:getZPos())
                player.actions:trigger(plinth)
                assert(xi.candescence.getHolder() == 0, 'The plinth interaction did not recover the Candescence')
                xi.candescence.plinthTrigger(player, plinth)
                seconds(8)
            end
            assert(xi.candescence.getHolder() == 0 and xi.besieged.getAstralCandescence() == 1, 'not back')
            assert(player:getCurrency('imperial_standing') == 1000, 'standing ' .. player:getCurrency('imperial_standing'))
            common.closeEvents(player)
        end)

        it(b[1] .. ' again', function()
            local z, place = come(b)
            enter(b, place)
            GetMobByID(b[4][1]):setHP(GetMobByID(b[4][1]):getMaxHP() * 0.7)
            player:claimAndKillMob(GetMobByID(b[4][2]))
            seconds(4)
            player:getBattlefield():cleanup(true)
            seconds(20)
            common.closeEvents(player)
            local v = GetServerVariable(string.format('[Besieged]HP%d_2', z))
            assert(v == 40, 'saved ' .. v)
            enter(b, place)
            local one, two = GetMobByID(b[4][1]):getHPP(), GetMobByID(b[4][2]):getHPP()
            assert(math.abs(one - 70) <= 2 and math.abs(two - 40) <= 1 and GetMobByID(b[4][3]):getHPP() == 100, 'HP ' .. one .. ' ' .. two)
        end)

        it(b[1] .. ' drops a key item and clears it on zone change', function()
            local z, place = come(b)
            local mobId = ({ [65] = 17043505, [62] = 17031367, [54] = 16998421 })[z]
            local mob = GetMobByID(mobId)
            if not mob:isSpawned() then
                SpawnMob(mobId)
                seconds(2)
            end

            assert(mob:isAlive() and mob:getName() == b[8])
            player:setPos(mob:getXPos(), mob:getYPos(), mob:getZPos())
            -- Seed the shared party roll, then use the normal death and zone hooks.
            mob:setLocalVar('[Candescence]Roll', 3)
            player:claimAndKillMob(mob)
            seconds(3)
            assert(player:hasKeyItem(place.keyItems[2]), 'Missing death hook')
            player:gotoZone(xi.zone.WEST_RONFAURE)
            assert(not player:hasKeyItem(place.keyItems[2]), 'Key kept after zoning')
        end)

        it(b[1] .. ' ways', function()
            local z, place = come(b, 0)
            local gate = GetNPCByID(id(z, b[5]))
            local name = (z == 65 and 'Mamook' or z == 62 and 'Halvung' or 'Arrapago_Reef')
            local lib = require('scripts/zones/' .. name .. '/npcs/' .. gate:getName())
            local north = z == 54 and 8 or 0
            player:setPos(gate:getXPos(), gate:getYPos(), gate:getZPos() + north)
            player:addKeyItem(place.keyItems[1])
            lib.onTrigger(player, gate)
            assert(not player:isInEvent(), 'open in peace')
            xi.candescence.setHolder(place.holder)
            lib.onTrigger(player, gate)
            assert(player:isInEvent(), 'closed')
            player.events:finish(nil, 0)
            xi.candescence.setHolder(0)
            lib.onEventFinish(player, 206, 1, gate)
            assert(player:checkDistance(gate) < 12, 'stale gate confirmation')
            xi.candescence.setHolder(place.holder)
            lib.onEventFinish(player, 206, 1, gate)
            assert(ground(player:getXPos(), player:getYPos(), player:getZPos()), 'inside in the air')
            local back = GetNPCByID(id(z, b[6]))
            assert(player:checkDistance(back) < 12, 'wrong place')
            local libBack = require('scripts/zones/' .. name .. '/npcs/' .. back:getName())
            libBack.onTrigger(player, back)
            assert(player:isInEvent(), 'no way back')
            player.events:finish(nil, 0)
            libBack.onEventFinish(player, 207, 1, back)
            assert(ground(player:getXPos(), player:getYPos(), player:getZPos()) and player:checkDistance(gate) < 12, 'outside in the air')
            -- key items: from beastmen, gone with the next zone
            for _, ki in ipairs(place.keyItems) do player:delKeyItem(ki) end
            local kills = 0
            local function beastman(n) return setmetatable({}, { __index = function(_, k)
                if k == 'getName' then return function() return n end end
                if k == 'getBattlefield' then return function() end end
                if k == 'getZoneID' then return function() return z end end
                if k == 'getLocalVar' then return function() return 0 end end
                return function() end end }) end
            for i = 1, 600 do
                kills = i
                xi.candescence.onBeastmanDeath(beastman(i % 2 == 0 and b[8] or (z == 54 and 'Merrow_Icedancer' or b[8])), player, true, false)
                if player:hasKeyItem(place.keyItems[1]) and player:hasKeyItem(place.keyItems[2]) then break end
            end
            assert(player:hasKeyItem(place.keyItems[1]) and player:hasKeyItem(place.keyItems[2]), 'no key items after ' .. kills)
            xi.candescence.removeKeyItems(player)
            assert(not player:hasKeyItem(place.keyItems[1]), 'key item kept')
        end)
    end
end)
