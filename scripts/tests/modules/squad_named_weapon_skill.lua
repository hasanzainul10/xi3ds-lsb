-----------------------------------
-- XI: Forever Offline: a rule that names a weapon skill uses it whether or not it is on the preferred list; the list narrows
-- "Best" only. Level 15 Warriors with a sword: Fast Blade and Burning Blade are the weapon skills they can use.
-- Run for a squad mate as a Trust (V1) and for a character the gambit engine runs (V2 squadmates, bots, the player).
-----------------------------------
describe('Named weapon skill rules and the preferred list', function()
    local player
    local mob
    local squadSlot = 0

    local function spawnMate(job, level, weapon)
        squadSlot = squadSlot + 1
        local id = SaveSquadMate(player:getID(), squadSlot, { name = string.format('Named%d', squadSlot), race = xi.race.HUME_M, face = 0, nation = 0, mjob = job, sjob = 0, template = 0 })
        assert(id ~= nil and id > 0, 'no squad record')

        local mate = SpawnSquadMate(player, { id = id, mjob = job, sjob = 0, mlevel = level, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = { [xi.slot.MAIN] = weapon } })
        assert(mate ~= nil, 'the squad mate was not spawned')
        mate:setPos(mob:getXPos() - 1, mob:getYPos(), mob:getZPos())
        mate:removeAllGambits()

        return mate
    end

    local function fight(...)
        player:setCharVar('TrustEngageType', 1)
        mob:updateEnmity(player)
        player:engage(mob:getTargID())
        for _, member in ipairs({ ... }) do
            member:engage(mob:getTargID())
        end

        for _ = 1, 8 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
        end
    end

    -- the weapon skills the member used in a few seconds with this one rule, by id
    local function uses(member, select, wsId)
        local used = {}
        member:addListener('WEAPONSKILL_USE', 'TEST_NAMED_WS', function(_, _, skill)
            used[#used + 1] = skill:getID()
        end)

        member:addGambit(ai.t.SELF, { ai.c.TP_GTE, 1000 }, { ai.r.WS, select, wsId })
        member:setTP(3000)
        fight(member)
        assert(member:isEngaged(), 'precondition: the member engaged')

        return used
    end

    local members =
    {
        ['a squad mate (Trust)'] = function()
            return spawnMate(xi.job.WAR, 15, xi.item.BRONZE_SWORD)
        end,

        ['a character the engine runs'] = function()
            player:setSkillLevel(xi.skill.SWORD, 480)
            player:addItem(xi.item.BRONZE_SWORD)
            player:equipItem(xi.item.BRONZE_SWORD, nil, xi.slot.MAIN)
            player:lookAt(mob:getPos())
            player:setGambitsEnabled(true)
            player:removeAllGambits()

            return player
        end,
    }

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 15 })
        player:setUnkillable(true)
        mob = player.entities:moveTo('Wild_Rabbit') -- (not a worm: one that is underground cannot be attacked)
        mob:spawn()
        mob:setMobMod(xi.mobMod.NO_MOVE, 1)
        mob:setUnkillable(true)
        xi.test.world:skipTime(1)
        xi.test.world:tick()
        mob:updateClaim(player)
        player:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos())
    end)

    after_each(function()
        mob:delStatusEffect(xi.effect.SKILLCHAIN)
    end)

    for kind, make in pairs(members) do
        it(kind .. ': a named weapon skill goes without a preferred list', function()
            local used = uses(make(), ai.s.SPECIFIC, xi.weaponskill.FAST_BLADE)
            assert(used[1] == xi.weaponskill.FAST_BLADE, 'Fast Blade was not used')
        end)

        it(kind .. ': a named weapon skill goes when the preferred list does not hold it', function()
            local member = make()
            assert(SquadPreferWeaponSkills(member, { xi.weaponskill.BURNING_BLADE }) == 1, 'precondition: the listed one is usable')
            local used = uses(member, ai.s.SPECIFIC, xi.weaponskill.FAST_BLADE)
            assert(used[1] == xi.weaponskill.FAST_BLADE, 'Fast Blade was not used')
        end)

        it(kind .. ': a named weapon skill goes when it is also the preferred one', function()
            local member = make()
            assert(SquadPreferWeaponSkills(member, { xi.weaponskill.FAST_BLADE }) == 1, 'precondition: the listed one is usable')
            local used = uses(member, ai.s.SPECIFIC, xi.weaponskill.FAST_BLADE)
            assert(used[1] == xi.weaponskill.FAST_BLADE, 'Fast Blade was not used')
        end)

        for _, listed in ipairs({ xi.weaponskill.FAST_BLADE, xi.weaponskill.BURNING_BLADE }) do
            it(string.format('%s: Best still uses only the preferred one (%d)', kind, listed), function()
                local member = make()
                assert(SquadPreferWeaponSkills(member, { listed }) == 1, 'precondition: the listed one is usable')
                local used = uses(member, ai.s.HIGHEST, 0)
                assert(#used > 0, 'no weapon skill was used')
                for _, id in ipairs(used) do
                    assert(id == listed, 'a weapon skill outside the list was used')
                end
            end)
        end

        it(kind .. ': a named weapon skill of another weapon is not used', function()
            local member = make()
            SquadPreferWeaponSkills(member, { xi.weaponskill.BURNING_BLADE })
            assert(#uses(member, ai.s.SPECIFIC, xi.weaponskill.RAGING_AXE) == 0, 'nothing should be used')
        end)
    end

    it('a partner that closes with a named weapon skill outside its list is ready', function()
        local mate    = spawnMate(xi.job.MNK, 5, xi.item.CESTI)
        local partner = spawnMate(xi.job.WAR, 15, xi.item.BRONZE_SWORD)
        assert(SquadPreferWeaponSkills(partner, { xi.weaponskill.FAST_BLADE }) == 1, 'precondition: the listed one is usable')
        partner:addGambit(ai.t.SELF, { ai.c.SC_AVAILABLE + ai.subject.ENEMY * ai.SUBJECT_STEP, 0 }, { ai.r.WS, ai.s.SPECIFIC, xi.weaponskill.BURNING_BLADE })
        partner:setTP(1000)

        local acted = 0
        mate:addListener('ABILITY_USE', 'TEST_ABILITY', function()
            acted = acted + 1
        end)

        mate:addGambit(ai.t.SELF, { ai.c.SC_PARTNER_READY, 0 }, { ai.r.JA, ai.s.SPECIFIC, xi.jobAbility.BOOST })
        fight(mate, partner)
        assert(acted > 0, 'Burning Blade (liquefaction) closes Combo')
    end)
end)
