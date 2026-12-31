-----------------------------------
-- Test the active slot groups, without assuming which random candidate wins.
-----------------------------------
describe('Phoenix field spawn groups', function()
    it('keeps both dedicated Snipper pairs and shares the adjoining crab slots', function()
        xi.test.world:spawnPlayer({ zone = xi.zone.VALKURM_DUNES })
        xi.test.world:setVanaTime(22, 0)
        xi.test.world:skipTime(30)
        xi.test.world:tick(xi.tick.SPAWN)
        for _, id in ipairs({ 17199315, 17199316, 17199402, 17199403 }) do
            assert(GetMobByID(id):isSpawned(), 'dedicated Snipper absent ' .. id)
        end

        for _, pair in ipairs({
            { 17199313, 17199317 }, { 17199314, 17199318 },
            { 17199399, 17199404 }, { 17199400, 17199405 }, { 17199401, 17199406 },
            { 17199136, 17199138 }, { 17199137, 17199139 }, { 17199152, 17199159 }, { 17199153, 17199160 },
        }) do
            assert(GetMobByID(pair[1]):isSpawned() ~= GetMobByID(pair[2]):isSpawned(), 'expected one occupant at ' .. pair[1])
        end
    end)

    it('spreads the twenty Crawler nest spawns across their two regions', function()
        local p = xi.test.world:spawnPlayer({ zone = xi.zone.CRAWLERS_NEST })
        xi.test.world:skipTime(30)
        xi.test.world:tick(xi.tick.SPAWN)
        local regions =
        {
            { 17584199, 17584200, 17584201, 17584218, 17584219, 17584220, 17584221, 17584250, 17584253, 17584254 },
            { 17584229, 17584230, 17584231, 17584232, 17584233, 17584234, 17584238, 17584300, 17584303, 17584304 },
        }

        for cycle = 1, 3 do
            if cycle > 1 then
                for _, group in ipairs(regions) do
                    for _, id in ipairs(group) do
                        p.entities:get(id):respawn()
                    end
                end

                xi.test.world:skipTime(10)
                xi.test.world:tick(xi.tick.SPAWN)
            end

            for _, group in ipairs(regions) do
                local positions, distinct = {}, 0
                for _, id in ipairs(group) do
                    local mob = assert(GetMobByID(id))
                    if mob:isSpawned() then
                        local pos = mob:getSpawnPos()
                        local key = string.format('%.1f/%.1f/%.1f', pos.x, pos.y, pos.z)
                        if not positions[key] then
                            distinct = distinct + 1
                            positions[key] = true
                        end
                    end
                end

                assert(distinct >= 5, string.format('group starting %d had just %d distinct spawn points', group[1], distinct))
            end
        end
    end)
end)
