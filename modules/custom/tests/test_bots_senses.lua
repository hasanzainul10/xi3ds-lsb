-- (2026-12-05: "they know when to pull while looking at the monster if it will chain or aggro") bots_senses.lua:
-- links and aggro by the server's own rules, with stand-in monsters.
--   luajit test_bots_senses.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_senses.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

xi = { allegiance = { MOB = 0 }, mobMod = { SIGHT_RANGE = 4, SOUND_RANGE = 5, SUBLINK = 10, LINK_RADIUS = 11, DETECTION = 16,
       SUPERLINK = 26, NO_LINK = 69, MAGIC_RANGE = 72, NO_AGGRO = 67, ALWAYS_AGGRO = 37 } }
-- pools: 1 aggressive goblin, 2 passive crab, 3 aggressive true-sight skeleton
package.preload['modules/custom/lua/bots_senses_data'] = function() return { [1] = 1, [3] = 3 } end
local S = dofile(ROOT .. '/modules/custom/lua/bots_senses.lua')

local SIGHT, HEARING = 0x01, 0x02
local nextId = 100
local function mob(t)
    nextId = nextId + 1
    local m = { id = nextId, x = t.x or 0, z = t.z or 0, pool = t.pool or 2, family = t.family or 1, link = t.link or 0,
                lvl = t.lvl or 20, mods = t.mods or {}, engaged = t.engaged, sees = t.sees ~= false, alive = true }
    m.mods[16] = m.mods[16] or t.detects or SIGHT
    function m:getID() return self.id end
    function m:getPos() return { x = self.x, y = 0, z = self.z } end
    function m:getSpawnPos() return { x = self.sx or self.x, y = 0, z = self.sz or self.z } end
    function m:getAllegiance() return 0 end
    function m:isAlive() return self.alive end
    function m:isEngaged() return self.engaged == true end
    function m:getTarget() return nil end
    function m:getMobMod(id) return self.mods[id] or 0 end
    function m:getPool() return self.pool end
    function m:getLink() return self.link end
    function m:getFamily() return self.family end
    function m:getBehavior() return 0 end
    function m:getMainLvl() return self.lvl end
    function m:canSee() return self.sees end
    return m
end

local function player(lvl)
    local p = { lvl = lvl }
    function p:checkDifficulty(m) return (m.lvl <= self.lvl - 5) and 0 or 3 end -- too weak 5 levels down
    function p:isAlive() return true end
    function p:getMainLvl() return self.lvl end
    return p
end

local function ids(list) local t = {} for _, m in ipairs(list) do t[m.id] = true end return t end

-- 1. a linking family: kin within link radius (10) link, kin farther do not
local target = mob({ x = 0, link = 1, family = 7 })
local kinNear = mob({ x = 8, link = 1, family = 7 })
local kinFar = mob({ x = 30, link = 1, family = 7 })
local otherFamily = mob({ x = 5, link = 1, family = 8 })
local mobs = { target, kinNear, kinFar, otherFamily }
S.forget()
local l = ids(S.linkers(target, mobs))
check(l[kinNear.id] and not l[kinFar.id] and not l[otherFamily.id], 'kin within the link radius links, farther kin and other families do not')

-- 2. a family that does not link (crabs): nobody joins
local crab = mob({ x = 0, link = 0, family = 9 })
local crab2 = mob({ x = 4, link = 0, family = 9 })
S.forget()
check(#S.linkers(crab, { crab, crab2 }) == 0, 'a non-linking family: no links')

-- 3. sublink across families (a goblin and its ghoul pet group)
local gob = mob({ x = 0, family = 20, mods = { [10] = 5 } })
local ghoul = mob({ x = 6, family = 21, mods = { [10] = 5 } })
S.forget()
check(ids(S.linkers(gob, { gob, ghoul }))[ghoul.id], 'same sublink links across families')

-- 4. no line of sight, a fighting monster, NO_LINK: no link
local t4 = mob({ x = 0, link = 1, family = 7 })
local behindWall = mob({ x = 5, link = 1, family = 7, sees = false })
local busy = mob({ x = 5, link = 1, family = 7, engaged = true })
local nolink = mob({ x = 5, link = 1, family = 7, mods = { [69] = 1 } })
S.forget()
check(#S.linkers(t4, { t4, behindWall, busy, nolink }) == 0, 'behind a wall, already fighting or NO_LINK: no link')

-- 5. a custom link radius
local t5 = mob({ x = 0, link = 1, family = 7 })
local wide = mob({ x = 18, link = 1, family = 7, mods = { [11] = 20 } })
S.forget()
check(#S.linkers(t5, { t5, wide }) == 1, 'a monster with a 20-yalm link radius links from 18')

-- 6. watchers: an aggressive goblin sees 15 (+3), a passive crab never, a goblin "too weak" for the probe never
local p20 = player(20)
local gob6 = mob({ x = 16, pool = 1, lvl = 20 })
local crab6 = mob({ x = 2, pool = 2, lvl = 20 })
local weakGob = mob({ x = 2, pool = 1, lvl = 12 })
S.forget()
local w = ids(S.watchers({ x = 0, y = 0, z = 0 }, { gob6, crab6, weakGob }, p20))
check(w[gob6.id] and not w[crab6.id] and not w[weakGob.id], 'aggressive in sight range adds; passive and too-weak monsters do not')

-- 7. hearing only: 8 yalms (+3), not 15
local ear = mob({ x = 12, pool = 1, detects = HEARING })
S.forget()
check(#S.watchers({ x = 0, y = 0, z = 0 }, { ear }, p20) == 0, 'a monster that only hears does not notice at 12 yalms')
ear.x = 9
S.forget()
check(#S.watchers({ x = 0, y = 0, z = 0 }, { ear }, p20) == 1, '... but does at 9')

-- 8. a pull: the target is clean but the way back to camp passes a goblin
local prey = mob({ x = 40, pool = 2, family = 9 })
local onTheWay = mob({ x = 20, z = 10, pool = 1 })
S.forget()
local links, adds = S.pullRisk(prey, { prey, onTheWay }, { x = 0, y = 0, z = 0 }, p20)
check(#links == 0 and #adds == 1 and adds[1] == onTheWay, 'a goblin beside the pull path is an add')

-- 9. a clean pull
local farGob = mob({ x = 20, z = 60, pool = 1 })
S.forget()
links, adds = S.pullRisk(prey, { prey, farGob }, { x = 0, y = 0, z = 0 }, p20)
check(#links == 0 and #adds == 0, 'nothing near the way: a clean pull')

-- 10. kin along the way back link (the target follows the puller past them)
local wolf = mob({ x = 40, link = 1, family = 30 })
local wolfMid = mob({ x = 20, z = 8, link = 1, family = 30 })
S.forget()
links = S.pullRisk(wolf, { wolf, wolfMid }, { x = 0, y = 0, z = 0 }, p20)
check(#links == 1 and links[1] == wolfMid, 'kin beside the way back link as the target is pulled past')

-- 11. camp risk: an aggressive monster that spawns near the camp counts even when it roamed away
local roamer = mob({ x = 80, pool = 1 })
roamer.sx, roamer.sz = 5, 5
S.forget()
check(#S.campRisk({ x = 0, y = 0, z = 0 }, { roamer }, p20) == 1, 'an aggressive monster spawning by the camp makes it risky')
check(#S.campRisk({ x = 0, y = 0, z = 0 }, { roamer }, 40) == 0, 'not for a level-40 party (it checks too weak)')

-- 12. a monster that cannot be read is left out (no crash)
local broken = { getID = function() return 999 end, getPos = function() return { x = 1, y = 0, z = 1 } end,
                 getAllegiance = function() return 0 end, isAlive = function() return true end, isEngaged = function() return false end,
                 getTarget = function() return nil end }
S.forget()
check(#S.watchers({ x = 0, y = 0, z = 0 }, { broken }, p20) == 0 and #S.linkers(target, { target, broken }) == 0,
    'an unreadable monster neither links nor adds')

-- 13. the probe is the weakest standing member
local a, b = player(30), player(24)
check(S.probe({ a, b }) == b, 'the probe is the lowest level member')

-- 14. (stage 2) a way around: clear line = straight; a goblin in the way = a detour outside its 18 yalms
local function outside(route, m, r)
    for _, p in ipairs(route) do
        if (p.x - m.x) ^ 2 + (p.z - m.z) ^ 2 < r * r then return false end
    end
    return true
end
local function segClear(a, route, m, r)
    local prev = a
    for _, p in ipairs(route) do
        for k = 0, 20 do
            local f = k / 20
            local x, z = prev.x + (p.x - prev.x) * f, prev.z + (p.z - prev.z) * f
            if (x - m.x) ^ 2 + (z - m.z) ^ 2 < (r - 0.01) ^ 2 then return false end
        end
        prev = p
    end
    return true
end
local A, B = { x = 0, y = 0, z = 0 }, { x = 60, y = 0, z = 0 }
local gobWay = mob({ x = 30, z = 2, pool = 1 })
S.forget()
local r0 = S.route(A, B, { farGob }, p20)
check(r0 and #r0 == 1 and r0[1] == B, 'nothing in the way: straight there')
local r1 = S.route(A, B, { gobWay }, p20)
check(r1 and #r1 >= 2 and r1[#r1] == B and segClear(A, r1, gobWay, 18), 'a goblin in the way: a detour that stays out of its 18 yalms', r1 and #r1)

-- 15. one side not walkable: the other side
local r2 = S.route(A, B, { gobWay }, p20, nil, function(p) return p.z < 0 end)
check(r2 and #r2 >= 2 and r2[1].z < 0 and segClear(A, r2, gobWay, 18), 'one side not walkable: around the other side')
check(S.route(A, B, { gobWay }, p20, nil, function() return false end) == nil, 'neither side walkable: no way')

-- 16. the goal itself in a goblin's range: no way; a skipped monster (the target) does not count
local gobAtB = mob({ x = 62, z = 0, pool = 1 })
check(S.route(A, B, { gobAtB }, p20) == nil, 'a goblin by the goal: no way')
check(S.route(A, B, { gobAtB }, p20, { [gobAtB.id] = true }) ~= nil, '... unless it is the one skipped')

-- 17. two goblins on the way: around both
local g1, g2 = mob({ x = 20, z = 0, pool = 1 }), mob({ x = 38, z = -3, pool = 1 }) -- (the second 22 yalms from the goal)
local r3 = S.route(A, B, { g1, g2 }, p20)
check(r3 and segClear(A, r3, g1, 18) and segClear(A, r3, g2, 18), 'two goblins on the way: around both')

-- 18. pullRisk with a walkable map: no add, and the way out goes around
local prey2 = mob({ x = 60, pool = 2, family = 9 })
S.forget()
local l2, a2, way2 = S.pullRisk(prey2, { prey2, gobWay }, A, p20, function() return true end)
check(#l2 == 0 and #a2 == 0 and way2 and #way2 >= 2, 'pullRisk: a way around the goblin, no add')
local l3, a3, way3 = S.pullRisk(prey2, { prey2, gobWay }, A, p20)
check(#a3 == 1 and way3 == nil, 'pullRisk without a walking map: the goblin is an add (as in stage 1)')

-- 19. A bystander disappears after the zone scan. The route must still avoid live threats.
local gone = mob({ x = 12, pool = 1, family = 30, link = 1 })
function gone:getPos() return nil end
function gone:getSpawnPos() return nil end
local function walkable() return true end
local _, _, direct = S.pullRisk(prey2, { prey2, gone }, A, p20, walkable)
check(direct and #direct == 1 and direct[1].x == 60, 'a missing position cannot abort the pull')
local _, _, detour = S.pullRisk(prey2, { prey2, gone, gobWay }, A, p20, walkable)
check(detour and #detour >= 2 and segClear(A, detour, gobWay, 18), 'still avoids a live goblin after a missing position')
local _, extra = S.pullRisk(prey2, { prey2, gone, gobWay }, A, p20)
check(#extra == 1 and extra[1] == gobWay, 'no navigation: count only the live add')
local _, _, back = S.pullRisk(wolf, { wolf, gone }, A, p20, walkable)
check(back and #back == 1, 'a missing relative has no link circle')
check(#S.campRisk(A, { gone, gob6 }, p20) == 1, 'camp risk still sees a live goblin')
function gone:getSpawnPos() return A end
check(#S.campRisk(A, { gone }, p20) == 1, 'preserve known spawn danger when current coordinates are missing')
function gone:getPos() return { x = 5 } end
check(S.route(A, B, { gone, gobAtB }, p20) == nil, 'a partial position cannot hide a blocked end point')

io.write(string.format('%d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
