-----------------------------------
-- Onki's single-use Garuda must not hit either party member twice after a target change.
-----------------------------------
describe('A Thief in Norg - Garuda target handoff', function()
    local party
    local randomEntry
    local avatar

    after_each(function()
        if randomEntry then
            utils.randomEntry = randomEntry
        end

        if avatar then
            avatar:removeListener('GARUDA_TEST_ENGAGE')
            avatar:removeListener('GARUDA_TEST_SPAWN')
        end

        for _, player in ipairs(party) do
            player:removeListener('GARUDA_TEST_DAMAGE')
            if player:getBattlefield() then
                player:leaveBattlefield(xi.battlefield.leaveCode.EXIT)
            end
        end

        xi.test.world:tick()
        xi.test.world:skipTime(11)
        xi.test.world:tick()
    end)

    it('applies Aerial Blast once per player when Garuda changes targets', function()
        local zone = xi.zone.WAUGHROON_SHRINE
        party = {}
        for i = 1, 2 do
            local player = xi.test.world:spawnPlayer({ zone = zone, job = xi.job.SAM, level = 60 })
            party[i] = player
            player:setUnkillable(true)
            player:setPos(-345, 104, -260, 0)
            player:addQuest(xi.questLog.OUTLANDS, xi.quest.id.outlands.A_THIEF_IN_NORG)
            player:setCharVar('Quest[5][142]Prog', 6)
        end

        local leader, member = party[1], party[2]
        leader.actions:inviteToParty(member)
        member.actions:acceptPartyInvite()
        leader:addItem(xi.item.BANISHING_CHARM)
        leader.bcnm:enter('BC_Entrance', xi.battlefield.id.THIEF_IN_NORG, { xi.item.BANISHING_CHARM })
        member.bcnm:enter('BC_Entrance', xi.battlefield.id.THIEF_IN_NORG)
        local field = assert(leader:getBattlefield())
        assert(field:getPlayerCount() == 2)
        local first = zones[zone].mob.GAKI + (field:getArea() - 1) * 5
        local onki  = assert(GetMobByID(first + 2))
        avatar = assert(GetMobByID(first + 4))
        assert(onki:getName() == 'Onki' and avatar:getName() == 'Ayakashi')
        for i = 0, 3 do
            local mob = GetMobByID(first + i)
            mob:setAutoAttackEnabled(false)
            mob:setMagicCastingEnabled(false)
        end

        local damage = { 0, 0 }
        for i, player in ipairs(party) do
            player:setPos(onki:getXPos() + i, onki:getYPos(), onki:getZPos(), 0)
            player:addListener('TAKE_DAMAGE', 'GARUDA_TEST_DAMAGE', function(_, _, attacker)
                if attacker and attacker:getID() == avatar:getID() then
                    damage[i] = damage[i] + 1
                end
            end)
        end

        -- Fix only the random choice of avatar. Use the actual spawn, timers and damage.
        randomEntry = utils.randomEntry
        utils.randomEntry = function(pool, ...)
            if #pool == 8 and pool[1] == xi.petId.CARBUNCLE and pool[6] == xi.petId.GARUDA and pool[8] == xi.petId.RAMUH then
                return xi.petId.GARUDA
            end

            return randomEntry(pool, ...)
        end

        local spawns, switched = 0, false
        local targets = {}
        avatar:addListener('SPAWN', 'GARUDA_TEST_SPAWN', function()
            spawns = spawns + 1
        end)
        avatar:addListener('ENGAGE', 'GARUDA_TEST_ENGAGE', function(_, target)
            table.insert(targets, target:getID())
        end)
        onki:updateEnmity(leader)
        xi.test.world:skipTime(3)
        assert(onki:getTarget():getID() == leader:getID())
        onki:useMobAbility(xi.mobSkill.ASTRAL_FLOW_1)
        for _ = 1, 220 do
            xi.test.world:tick()
            if not switched and #targets == 1 and avatar:isAlive() then
                switched = true
                assert(avatar:getModelId() == 796, 'expected Garuda')
                avatar:resetEnmity(leader)
                avatar:disengage()
                xi.test.world:tick()
                avatar:updateEnmity(member)
            end
        end

        assert(spawns == 1 and switched, 'expected a single spawn and forced re-engagement')
        assert(targets[1] == leader:getID() and targets[2] == member:getID(), 'the second target did not take hate')
        assert(damage[1] == 1 and damage[2] == 1, string.format('damage events by player %d and %d', damage[1], damage[2]))
        assert(not avatar:isAlive(), 'single-use avatar did not clean up')
    end)
end)
