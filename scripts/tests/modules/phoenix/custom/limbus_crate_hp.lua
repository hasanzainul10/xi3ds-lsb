describe('Temenos armoury crates', function()
    it('keeps the Eastern and Western Tower crates alive at half monster HP', function()
        xi.test.world:setSetting('map.MOB_HP_MULTIPLIER', 0.5)
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.TEMENOS })
        local ID     = zones[xi.zone.TEMENOS]

        for _, tower in ipairs({ ID.TEMENOS_EASTERN_TOWER, ID.TEMENOS_WESTERN_TOWER }) do
            local crate = player.entities:get(tower.npc.CRATE_OFFSETS[1])
            crate:respawn()
            assert(crate:getMaxHP() == 1, string.format('crate %d scaled to %d HP', crate:getID(), crate:getMaxHP()))
            xi.test.world:tickEntity(crate)
            assert(crate:isAlive(), string.format('crate %d died on its first tick', crate:getID()))
        end
    end)
end)
