-----------------------------------
-- A real Talacca Cove mob, its action queue, timer and damage listener.
-----------------------------------
describe('Puppetmaster Blues Valkeng damage and frame', function()
    it('schedules the first frame without damage and reacts to real melee damage', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.TALACCA_COVE, job = xi.job.PUP, level = 75 })
        player:setUnkillable(true)
        local id = zones[xi.zone.TALACCA_COVE].mob.VALKENG
        local mob = player.entities:moveTo(id)
        mob:respawn()
        xi.test.world:skipTime(5)
        player.actions:move(mob:getXPos() + 2, mob:getYPos(), mob:getZPos())
        assert(mob:isAlive() and mob:getModelId() == 1977, 'Valkeng must start in Harlequin')
        mob:setAutoAttackEnabled(false)
        mob:setMagicCastingEnabled(false)
        local fight = xi.zones.Talacca_Cove.mobs.Valkeng.onMobFight
        mob:setLocalVar('nextManeuverTime', 0)
        fight(mob, player)
        assert(mob:getLocalVar('nextManeuverTime') > GetSystemTime(), 'zero-damage check did not schedule a frame')
        assert(mob:getMod(xi.mod.UDMGPHYS) == 0 and mob:getMod(xi.mod.UDMGRANGE) == 0 and
            mob:getMod(xi.mod.UDMGMAGIC) == 0, 'unexpected mitigation before first damage')
        xi.test.world:skipTime(6)
        assert(mob:getModelId() == 1983, 'frame timer did not switch to Valoredge')
        -- The model timer fires while the frame ability can still be queued.
        -- Wait for a legal maneuver turn before injecting the first hit.
        for _ = 1, 20 do
            if not xi.combat.behavior.isEntityBusy(mob) then
                break
            end

            xi.test.world:skipTime(1)
        end

        assert(not xi.combat.behavior.isEntityBusy(mob), 'frame action has not finished')
        mob:takeDamage(1, player, xi.attackType.PHYSICAL, xi.damageType.SLASHING)
        assert(mob:getLocalVar('meleeDamage') > 0, 'damage listener did not count the melee hit')
        for _ = 1, 10 do
            if not xi.combat.behavior.isEntityBusy(mob) then
                break
            end

            xi.test.world:skipTime(1)
        end

        mob:setLocalVar('nextManeuverTime', 0)
        fight(mob, player)
        assert(mob:getMod(xi.mod.UDMGPHYS) == -9000, string.format('melee mitigation %d, melee %d, magic %d, ranged %d, maneuvers %d',
            mob:getMod(xi.mod.UDMGPHYS), mob:getLocalVar('meleeDamage'), mob:getLocalVar('magicDamage'),
            mob:getLocalVar('rangedDamage'), mob:getLocalVar('maneuvers')))
        assert(mob:getLocalVar('maneuvers') == 1, 'expected one Valoredge maneuver')
        mob:despawn()
    end)
end)
