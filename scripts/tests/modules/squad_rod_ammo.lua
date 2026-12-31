-----------------------------------
-- Use native item definitions and the real picker with a private unlock list.
-----------------------------------
describe('Squad fishing and stat ammunition', function()
    local tathlum = 18140 -- Phantom Tathlum
    local morion = 18136 -- Morion Tathlum
    local rod = xi.item.LU_SHANGS_FISHING_ROD
    local owner
    local job = xi.job.WHM
    local card
    local pool
    local locks
    local outfit

    before_each(function()
        owner = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = 75 })
        outfit = {}
        card = { id = 0, mjob = job, sjob = 0, race = xi.race.HUME_M, jobs = { [job] = { level = 75 } }, equip = { [job] = outfit } }
        pool = { [tathlum] = true }
        locks = 0
        stub('GetSquadUnlocks', function()
            return pool
        end)
        stub('squadAllGear', false)
        stub('squadGearLocks', function()
            return locks
        end)
        stub('SetSquadEquip', true)
    end)

    it('puts on a given Phantom Tathlum when Ranged is empty', function()
        squadAutoEquip(owner, card)
        assert(outfit[xi.slot.AMMO] == tathlum, 'missing stat ammunition')
    end)

    it('does not let a given fishing rod displace stat ammunition', function()
        pool[rod] = true
        squadAutoEquip(owner, card)
        assert(not outfit[xi.slot.RANGED], 'auto-selected the fishing rod')
        assert(outfit[xi.slot.AMMO] == tathlum, 'fishing gear displaced the Tathlum')
    end)

    it('preserves a manually locked fishing rod', function()
        pool[rod] = true
        locks = bit.lshift(1, xi.slot.RANGED)
        outfit[xi.slot.RANGED] = rod
        squadAutoEquip(owner, card)
        assert(outfit[xi.slot.RANGED] == rod and not outfit[xi.slot.AMMO])
    end)

    it('keeps a Morion Tathlum available when the rod is unlocked', function()
        pool = { [morion] = true, [rod] = true }
        squadAutoEquip(owner, card)
        assert(not outfit[xi.slot.RANGED] and outfit[xi.slot.AMMO] == morion)
    end)

    it('allows a real two-handed grip into the gear pool', function()
        local grip = GetSquadItemInfo(xi.item.POLE_GRIP)
        assert(squadAutoIsGrip(grip))
        assert(squadAutoPoolFits(grip, xi.race.HUME_M, xi.job.WAR))
    end)

    it('chooses a grip with Great Axe and Grip preferences from the all-gear pool', function()
        pool = {}
        card.mjob = xi.job.WAR
        card.jobs = { [xi.job.WAR] = { level = 75 } }
        card.equip = { [xi.job.WAR] = outfit }
        stub('squadAllGear', true)
        stub('squadWeaponType', function()
            return xi.skill.GREAT_AXE, 2
        end)
        squadAutoEquip(owner, card)
        local main = GetSquadItemInfo(outfit[xi.slot.MAIN] or 0)
        local sub = GetSquadItemInfo(outfit[xi.slot.SUB] or 0)
        assert(main.skill == xi.skill.GREAT_AXE and squadAutoIsGrip(sub), 'expected Great Axe and Grip')
    end)
end)
