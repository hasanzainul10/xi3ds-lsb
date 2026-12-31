-----------------------------------
-- The camp's pull pick looks for links along the real way home, round the bends, and not through walls (SQUAD_CAMPX.pathLinks).
-- On the real walking map and walls of Crawlers' Nest, with the monsters that stand there (2026-12-26, Discord Dragus).
-----------------------------------
describe('Squad camp: the way home of a pull', function()
    it('follows the tunnels of Crawlers\' Nest', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.CRAWLERS_NEST, job = xi.job.WAR, level = 60 })
        local zone = player:getZone()
        assert(type(SquadPathPoints) == 'function', 'no SquadPathPoints in the server')
        assert(type(SQUAD_CAMPX) == 'table' and type(SQUAD_CAMPX.pathLinks) == 'function', 'squad.lua is not loaded')

        local pool = squadLinkPool(zone)
        local mobs = {}
        for _, m in ipairs(zone:getMobs() or {}) do
            if m:isAlive() and string.find(m:getName(), 'Crawler', 1, true) then
                mobs[#mobs + 1] = m
            end
        end

        assert(#mobs > 10, 'too few crawlers: ' .. #mobs)
        local n = { pulls = 0, way = 0, none = 0, longer = 0, straight = 0, real = 0, onlyReal = 0, onlyStraight = 0, wall = 0 }
        local ends, gaps = 0, 0
        local t0 = os.clock()
        for i = 1, #mobs, 3 do
            local at = mobs[i]:getPos()
            local camp = { x = at.x, y = at.y, z = at.z }
            for _, m in ipairs(mobs) do
                local pos = m:getPos()
                local d = math.sqrt((pos.x - at.x) ^ 2 + (pos.z - at.z) ^ 2)
                if d > 15 and d < 50 and math.abs(pos.y - at.y) < 10 then
                    n.pulls = n.pulls + 1
                    local points = SQUAD_CAMPX.wayHome(player, camp, m, pos)
                    local straight = SQUAD_CAMPX.pathLinks(pool, m, pos, camp)
                    if points == nil then
                        n.none = n.none + 1
                    else
                        n.way = n.way + 1
                        local long = 0
                        for k = 2, #points do
                            local a, b = points[k - 1], points[k]
                            local leg = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2)
                            long = long + leg
                            gaps = math.max(gaps, leg)
                        end

                        local a, b = points[1], points[#points]
                        ends = math.max(ends, math.abs(a.x - pos.x) + math.abs(a.z - pos.z), math.abs(b.x - camp.x) + math.abs(b.z - camp.z))
                        n.longer = n.longer + (long > d * 1.3 and 1 or 0)
                        local get = function() return points end
                        local real = SQUAD_CAMPX.pathLinks(pool, m, pos, camp, get, zone)
                        local blind = SQUAD_CAMPX.pathLinks(pool, m, pos, camp, get, nil)
                        n.straight = n.straight + (straight > 0 and 1 or 0)
                        n.real = n.real + (real > 0 and 1 or 0)
                        n.onlyReal = n.onlyReal + ((real > 0 and straight == 0) and 1 or 0)
                        n.onlyStraight = n.onlyStraight + ((real == 0 and straight > 0) and 1 or 0)
                        n.wall = n.wall + (blind > real and 1 or 0)
                        assert(blind >= real, 'a wall added a link')
                    end
                end
            end
        end

        local ms = (os.clock() - t0) * 1000
        print(string.format('WAYHOME crawlers %d, pulls %d, with a way %d, without %d, way > 1.3x straight %d', #mobs, n.pulls, n.way, n.none, n.longer))
        print(string.format('WAYHOME link risk: straight line %d, real way %d; only the real way sees %d, only the straight line says %d; a wall took some away in %d',
            n.straight, n.real, n.onlyReal, n.onlyStraight, n.wall))
        print(string.format('WAYHOME longest step %.1f, ends off by %.1f at most, %.2f ms per pull', gaps, ends, ms / math.max(1, n.pulls)))
        assert(n.way > 0, 'no way was found at all')
        assert(gaps <= 3.5, 'points too far apart: ' .. gaps)
        assert(ends <= 3, 'the way does not run from the monster to the camp: ' .. ends)
    end)
end)
