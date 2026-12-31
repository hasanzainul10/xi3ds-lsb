-----------------------------------
-- Native item data, user-selected unlock pools and the V2 outfit picker.
-----------------------------------
describe('Equipment report reproductions', function()
    local owner
    local pool
    local locks
    local oldNew
    local inv = xi.slot

    before_each(function()
        oldNew = xi.recruits.comesNew
        xi.recruits.comesNew = function()
            return true
        end

        locks = 0
        pool = {}
        stub('GetSquadUnlocks', function()
            return pool
        end)
        stub('squadGearLocks', function()
            return locks
        end)
        stub('SetSquadEquip', true)
        stub('squadAllGear', false)
    end)

    after_each(function()
        xi.recruits.comesNew = oldNew
    end)

    local function outfit(job, level, items, eq)
        owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = level })
        eq = eq or {}
        for _, id in ipairs(items) do
            pool[id] = true
        end

        local card = { id = 0, mjob = job, sjob = 0, race = xi.race.HUME_M, jobs = { [job] = { level = level } }, equip = { [job] = eq } }
        squadAutoEquip(owner, card)
        assert(squadAutoEquip(owner, card) == 0, 'second pick changed the outfit')
        return eq
    end

    it('picks and wears Barons Chapeau over an equipped Silver Hairpin at BLM20', function()
        local eq = outfit(xi.job.BLM, 20, { 15208, xi.item.SILVER_HAIRPIN }, { [inv.HEAD] = xi.item.SILVER_HAIRPIN })
        assert(eq[inv.HEAD] == 15208, 'Chapeau not selected')
        owner:addItem(15208)
        xi.recruits.kit.wear(owner, eq, true)
        assert(owner:getEquipID(inv.HEAD) == 15208)
    end)

    it('keeps a locked Bibiki Seashell instead of choosing Kaman +1', function()
        locks = bit.lshift(1, inv.AMMO)
        local eq = outfit(xi.job.WAR, 75, { 17182, xi.item.BIBIKI_SEASHELL }, { [inv.AMMO] = xi.item.BIBIKI_SEASHELL, [inv.RANGED] = 17182 })
        assert(not eq[inv.RANGED] and eq[inv.AMMO] == xi.item.BIBIKI_SEASHELL)
    end)

    it('picks the same Kaman when the lock is absent', function()
        local eq = outfit(xi.job.WAR, 75, { 17182, xi.item.BIBIKI_SEASHELL })
        assert(eq[inv.RANGED] == 17182)
    end)

    it('wears two Woodsman Rings and two Stamina Earrings on a Paladin', function()
        local ring, ear = xi.item.WOODSMAN_RING, 13378
        local eq = outfit(xi.job.PLD, 75, { ring, ear })
        for _, id in ipairs({ ring, ring, ear, ear }) do
            owner:addItem(id)
        end

        xi.recruits.kit.wear(owner, eq, true)
        assert(owner:getEquipID(inv.RING1) == ring and owner:getEquipID(inv.RING2) == ring, 'failed to equip both rings')
        assert(owner:getEquipID(inv.EAR1) == ear and owner:getEquipID(inv.EAR2) == ear, 'failed to equip both earrings')
    end)

    it('keeps both negative Bone Earrings out of automatic PLD gear but wears a manual pair', function()
        local ear = xi.item.BONE_EARRING
        local eq = outfit(xi.job.PLD, 75, { ear })
        assert(SQUAD_GEAR_SCORE.rate(GetSquadItemInfo(ear), xi.job.PLD, 75) < 0)
        assert(not eq[inv.EAR1] and not eq[inv.EAR2])
        owner:addItem(ear)
        owner:addItem(ear)
        xi.recruits.kit.wear(owner, { [inv.EAR1] = ear, [inv.EAR2] = ear }, true)
        assert(owner:getEquipID(inv.EAR1) == ear and owner:getEquipID(inv.EAR2) == ear)
    end)

    it('keeps both Woodsman Rings on a damage dealer through two selections', function()
        local ring = xi.item.WOODSMAN_RING
        local eq = outfit(xi.job.WAR, 75, { ring })
        assert(eq[inv.RING1] == ring and eq[inv.RING2] == ring)
        owner:addItem(ring)
        owner:addItem(ring)
        xi.recruits.kit.wear(owner, eq, true)
        assert(owner:getEquipID(inv.RING1) == ring and owner:getEquipID(inv.RING2) == ring)
    end)

    it('keeps the cloak and clears the old head slot on a second selection at WHM59', function()
        local cloak = xi.item.VERMILLION_CLOAK
        local pin = xi.item.SILVER_HAIRPIN
        local eq = outfit(xi.job.WHM, 59, { cloak, pin }, { [inv.HEAD] = pin })
        assert(not eq[inv.HEAD] and eq[inv.BODY] == cloak)
        owner:addItem(pin)
        owner:equipItem(pin, nil, inv.HEAD)
        owner:addItem(cloak)
        xi.recruits.kit.wear(owner, eq, true)
        assert(owner:getEquipID(inv.BODY) == cloak and owner:getEquipID(inv.HEAD) == 0)
    end)

    it('keeps Acid Bolts on THF64 when a Rusty Bolt is also unlocked', function()
        local eq = outfit(xi.job.THF, 64, { xi.item.ACID_BOLT, xi.item.RUSTY_BOLT, xi.item.CROSSBOW })
        assert(eq[inv.RANGED] == xi.item.CROSSBOW and eq[inv.AMMO] == xi.item.ACID_BOLT)
    end)

    it('uses the same avatar bonus from both item paths without changing other jobs', function()
        local id = xi.item.EVOKERS_SPATS
        local single = GetSquadItemInfo(id)
        local bulk = GetSquadGearPool(xi.job.SMN, 75)[id]
        assert(single.avatarAccuracy == 10 and bulk.avatarAccuracy == 10)
        local rate = SQUAD_GEAR_SCORE.rate
        assert(rate(single, xi.job.SMN, 75) == rate(bulk, xi.job.SMN, 75))
        local previous = {}
        for k, v in pairs(single) do
            if k ~= 'avatarAccuracy' then
                previous[k] = v
            end
        end

        assert(rate(single, xi.job.WHM, 75) == rate(previous, xi.job.WHM, 75))
        assert(math.abs(rate(bulk, xi.job.SMN, 75) - rate(previous, xi.job.SMN, 75) - 8) < 0.001)
    end)

    it('keeps the manually locked Slops', function()
        locks = bit.lshift(1, inv.LEGS)
        local eq = outfit(xi.job.SMN, 75, { xi.item.EVOKERS_SPATS, 15618 }, { [inv.LEGS] = 15618 })
        assert(eq[inv.LEGS] == 15618)
    end)

    for _, level in ipairs({ 70, 71, 75 }) do
        it('selects Evokers Spats for avatar accuracy at SMN' .. level, function()
            local eq = outfit(xi.job.SMN, level, { xi.item.EVOKERS_SPATS, 15618 })
            local msg = 'picked ' .. tostring(eq[inv.LEGS])
            for _, id in ipairs({ xi.item.EVOKERS_SPATS, 15618 }) do
                local item = SQUAD_ITEM_INFO[id] or GetSquadItemInfo(id)
                msg = msg .. ' ' .. table.concat(SQUAD_GEAR_SCORE.explain(item, xi.job.SMN, level), ' ')
            end

            assert(eq[inv.LEGS] == xi.item.EVOKERS_SPATS, msg)
        end)
    end
end)
