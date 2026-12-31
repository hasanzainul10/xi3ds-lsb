-----------------------------------
-- Phoenix Dynamis-Bastok, wave one. Each bridge group should return to its own floor.
-----------------------------------
describe('Dynamis-Bastok bridge groups', function()
    local zone = xi.zone.DYNAMIS_BASTOK
    local moved =
    {
        [17539177] = true,
        [17539184] = true,
        [17539189] = true,
        [17539190] = true,
    }
    local groups =
    {
        { statue = 17539188, children = { 17539189, 17539190 } },
        { statue = 17539175, children = { 17539176, 17539177, 17539178 } },
        { statue = 17539183, children = { 17539184, 17539186, 17539187 } },
    }

    for _, row in ipairs(groups) do
        it(string.format('keeps the group from effigy %d under the bridge', row.statue), function()
            xi.test.world:spawnPlayer({ zone = zone })
            local statue = GetMobByID(row.statue)
            assert(statue and statue:getName() == 'Adamantking_Effigy', 'requires the Phoenix layout')
            if not statue:isSpawned() then
                statue:spawn()
            end

            local pos = statue:getSpawnPos()
            statue:setPos(pos.x, pos.y, pos.z, pos.rot)
            local count = xi.dynamis.spawnTable[zone][row.statue][1]
            assert(count == #row.children)
            local original = {}
            for _, id in ipairs(row.children) do
                original[id] = GetMobByID(id):getSpawnPos()
            end

            xi.dynamis.spawnNextMobsOnce(statue, count, nil)
            local errors = {}
            for _, id in ipairs(row.children) do
                local mob = GetMobByID(id)
                assert(mob and mob:isSpawned(), string.format('%d did not spawn', id))
                local home = mob:getSpawnPos()
                local dx, dz = home.x - pos.x, home.z - pos.z
                local range = math.sqrt(dx * dx + dz * dz)
                if range > 25 or math.abs(pos.y - home.y) > 1 then
                    table.insert(errors, string.format('%d is %.1f yalms away at y=%.1f', id, range, home.y))
                elseif moved[id] then
                    assert(math.abs(range - 2) < 0.1 and math.abs(home.y - pos.y) < 0.1)
                    assert(mob:checkDistance(statue) < 2.2, 'actual spawn must also be near the effigy')
                else
                    assert(home.x == original[id].x and home.y == original[id].y and home.z == original[id].z)
                end
            end

            assert(#errors == 0, table.concat(errors, ', '))
        end)
    end
end)
