-----------------------------------
-- Disposable xi_test only. The sync case adds two squad unlocks.
-----------------------------------
describe('Deep squad gear selection', function()
    it('keeps the crossbow and picks bolts even when bullets score higher', function()
        assert(os.getenv('XI_TEST_DISPOSABLE_SPIRE') == '1', 'requires a disposable DB')
        local owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.RNG, level = 40 })
        local rng = xi.job.RNG
        local mate = { id = 0, mjob = rng, sjob = 0, race = xi.race.HUME_M, jobs = { [rng] = { level = 75 } }, equip = {} }
        local crossbow, bolt, bullet = xi.item.CROSSBOW, xi.item.ACID_BOLT, xi.item.BULLET
        UnlockSquadItem(owner:getID(), bolt)
        UnlockSquadItem(owner:getID(), bullet)
        assert(GetSquadItemInfo(xi.item.SILVER_BULLET).level > 40)
        assert(SQUAD_GEAR_SCORE.rate(GetSquadItemInfo(bullet), rng, 40) > SQUAD_GEAR_SCORE.rate(GetSquadItemInfo(bolt), rng, 40))
        local sync = { level = 40, equip = { [xi.slot.RANGED] = crossbow, [xi.slot.AMMO] = xi.item.SILVER_BULLET } }
        local outfit = assert(squadAutoEquip(owner, mate, sync))
        local ammo = GetSquadItemInfo(outfit[xi.slot.AMMO])
        assert(outfit[xi.slot.RANGED] == crossbow and ammo.skill == 26 and ammo.subskill == 0,
            string.format('incompatible replacement %s beside Crossbow', tostring(outfit[xi.slot.AMMO])))
        local _, missing = xi.recruits.kit.outfit(owner, mate, true, nil, outfit)
        assert(missing == 0 and owner:getEquipID(xi.slot.RANGED) == crossbow and owner:getEquipID(xi.slot.AMMO) == outfit[xi.slot.AMMO])
    end)

    it('recognises Matre Bell as Adoulin gear and equips an owned bell on GEO75', function()
        local geo = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.GEO, level = 75 })
        local id = xi.item.MATRE_BELL
        assert(GetSquadGearPool(xi.job.GEO, 75)[id], 'Matre Bell missing from native pool')
        assert(squadGearEraTable()[id] == 'soa' and squadGearEraFits(id) == squadContentOn('soa'), 'unexpected era rule')
        geo:addItem(id)
        local _, missing = xi.recruits.kit.wear(geo, { [xi.slot.RANGED] = id }, true)
        assert(missing == 0 and geo:getEquipID(xi.slot.RANGED) == id, 'owned Matre Bell not equipped')
    end)

    it('rates Barons Chapeau above Silver Hairpin on BLM20 and checks the WHM enmity weight', function()
        local g = SQUAD_GEAR_SCORE
        local hat = g.rate(GetSquadItemInfo(15208), xi.job.BLM, 20)
        local pin = g.rate(GetSquadItemInfo(12495), xi.job.BLM, 20)
        assert(hat > pin, string.format('Chapeau %.3f versus Hairpin %.3f', hat, pin))
        local w = g.weights(xi.job.WHM)
        assert(w.ENMITY == -0.8 and -w.ENMITY < w.MND and w.CURE_POTENCY > w.MND)
    end)
end)
