-- The 13:15 session fixes (2026-12-16): bots look ahead while walking and go around aggressive monsters (H.lookAhead),
-- a death on the way closes that place (H.onWayDeath), a party waits for its monsters' respawn (H.campWait), and the
-- death line names the killer (xi.bots.killerOf)
local root = arg and arg[1] or '.'
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

local function read(path)
    local f = assert(io.open(root .. path, 'r'))
    local s = f:read('*a')
    f:close()
    return s
end

local function chunk(text, from, to, name)
    local a = text:find(from, 1, true)
    local b = a and text:find(to, a + #from, true)
    assert(a and b, name .. ' not found')
    return text:sub(a, b - 1)
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)
local clock = 1000
local function now() return clock end
local function d2(p, q) return (p.x - q.x) ^ 2 + (p.z - q.z) ^ 2 end
local printed = {}
local realPrint = print
local function say(s) printed[#printed + 1] = s end

local function mob(name, lv, x, z, opts)
    opts = opts or {}
    return { id = opts.id or math.random(1e6), lv = lv, x = x, z = z, alive = opts.alive ~= false, aggro = opts.aggro ~= false,
             respawn = opts.respawn, target = opts.target, engaged = opts.engaged, sp = { x = x, y = 0, z = z },
             getID = function(self) return self.id end, getName = function() return name end,
             getMainLvl = function(self) return self.lv end, isAlive = function(self) return self.alive end,
             isEngaged = function(self) return self.engaged == true end,
             getTarget = function(self) return self.target end,
             getPos = function(self) return { x = self.x, y = 0, z = self.z } end,
             getSpawnPos = function(self) return self.sp end,
             getRespawnTime = function(self) return self.respawn end }
end

-----------------------------------
-- 2. looking ahead on a walk
-----------------------------------
do
    local H = {}
    local mobs = {}
    local stops = 0
    local senses = {
        watchers = function(p, list, probe)
            local out = {}
            for _, m in ipairs(list) do
                if m.aggro and m.alive and d2(m:getPos(), p) <= 15 * 15 then out[#out + 1] = m end
            end
            return out
        end,
        noticeRange = function() return 15 end, info = function() return {} end,
        route = function(a, b, list)
            if b.blocked then return nil end
            for _, m in ipairs(list) do
                if m.noWay then return nil end
            end
            return { { x = a.x, y = 0, z = a.z + 30 }, b }
        end,
    }
    local env = setmetatable({ H = H, senses = senses, mobsOf = function() return mobs end, d2 = d2, now = now,
        BotStop = function() stops = stops + 1 end, print = say, math = math, pcall = pcall, ipairs = ipairs,
        string = string, type = type }, { __index = _G })
    local code = chunk(hunt, 'H.LOOK_EVERY = 2', '\nwalkSafe = function', 'lookAhead')
    local fn = assert((loadstring or load)(code, '=look'))
    if setfenv then setfenv(fn, env) end
    fn()
    local pos = { x = 0, y = 0, z = 0 }
    local bot = { getID = function() return 1 end, getName = function() return 'Wally' end, getPos = function() return pos end,
                  getZone = function() return { isNavigablePoint = function() return true end } end }
    local dest = { x = 200, y = 0, z = 0 }

    mobs = { mob('Malboro', 27, 30, 0) }
    local h = {}
    check(H.lookAhead(bot, h, dest) == false, 'a monster 30 yalms ahead: it does not stop ...')
    check(h.safeWalk and #h.safeWalk.route == 2 and h.safeWalk.dest.x == 200, '... it walks a way around it')
    check(printed[#printed]:find('walks around Malboro Lv27', 1, true) ~= nil, '... and says so')
    check(h.safeWalk.route[2].x == 45, '... to a point 15 yalms past it (it would be noticed from 15, + its range 15 + 15)')

    h = {}
    mobs = { mob('Malboro', 27, 80, 0) }
    check(H.lookAhead(bot, h, dest) == false and h.safeWalk == nil, 'one 80 yalms ahead: not yet (it looks 40 ahead)')
    clock = clock + 1
    check(H.lookAhead(bot, h, dest) == false and h.lookAt == 1002, 'it looks again only every 2 s')
    clock = clock + 2

    h = {}
    local m = mob('Malboro', 27, 30, 0)
    m.noWay = true
    mobs = { m }
    check(H.lookAhead(bot, h, dest) == true and h.lookWaitUntil == clock + 30, 'no way around: it stops and waits')
    check(printed[#printed]:find('no way around', 1, true) ~= nil, '... said')
    clock = clock + 2
    m.x = 100 -- (it moved on)
    check(H.lookAhead(bot, h, dest) == false and h.lookWaitUntil == nil, 'the monster moved on: it walks again')
    m.x = 30
    clock = clock + 2
    check(H.lookAhead(bot, h, dest) == true, 'back in its way: it waits again')
    clock = clock + 31
    check(H.lookAhead(bot, h, dest) == false and h.lookSkipUntil ~= nil, 'after 30 s of waiting it goes on anyway')

    h = {}
    mobs = { mob('Mandragora', 27, 30, 0, { aggro = false }) }
    clock = clock + 40
    check(H.lookAhead(bot, h, dest) == false and h.safeWalk == nil, 'not aggressive: straight on')
    mobs = { mob('Malboro', 27, 30, 300) }
    clock = clock + 3
    check(H.lookAhead(bot, h, dest) == false and h.safeWalk == nil, 'one far off the way: straight on')
end

-----------------------------------
-- 3. a death on the way closes the place
-----------------------------------
do
    local H = {}
    local blockedSpot
    H.onWayBlockSpot = function(zid, camp, lvl, untilT) blockedSpot = { zid, lvl, untilT } end
    local killer = mob('Malboro', 27, 0, 0)
    xi = { bots = { killerOf = function() return killer end } }
    local env = setmetatable({ H = H, d2 = d2, print = say, xi = xi }, { __index = _G })
    local code = chunk(hunt, 'H.WAY_FAR, H.WAY_OVER', '\nlocal function deathsAtCamp', 'onWayDeath')
    local fn = assert((loadstring or load)(code, '=way'))
    if setfenv then setfenv(fn, env) end
    fn()
    local pos = { x = 0, y = 0, z = 0 }
    local bot = { getPos = function() return pos end, getMainLvl = function() return 14 end, getZoneID = function() return 109 end,
                  getName = function() return 'Dania' end }
    H.onWayDeath(bot, { x = 500, y = 0, z = 0 }, 1000)
    check(#H.wayDangerFor(109, 13, 1000) == 1, 'a Lv14 killed 500 yalms from camp by a Lv27: closed to a Lv13 party')
    check(#H.wayDangerFor(109, 27, 1000) == 1 and #H.wayDangerFor(109, 28, 1000) == 0, '... up to Lv27, not Lv28')
    check(#H.wayDangerFor(110, 13, 1000) == 0, '... in that zone only')
    check(blockedSpot and blockedSpot[2] == 27 and blockedSpot[3] == 4600, '... and the camp table spot it walked to, for an hour')
    check(printed[#printed]:find('Dania fell 500 yalms from its camp to Malboro Lv27', 1, true) ~= nil, '... said')
    check(#H.wayDangerFor(109, 13, 4601) == 0, 'an hour later: open again')
    H.onWayDeath(bot, { x = 30, y = 0, z = 0 }, 5000)
    check(#H.wayDangerFor(109, 13, 5000) == 0, 'fell at its camp: that is the camp death count, not this')
    killer = mob('Goblin_Thug', 15, 0, 0)
    H.onWayDeath(bot, { x = 500, y = 0, z = 0 }, 5000)
    check(#H.wayDangerFor(109, 13, 5000) == 0, 'killed by a monster about its level: nothing closed')
end

-----------------------------------
-- 4. waiting for the respawn
-----------------------------------
do
    local H = {}
    local mobs = {}
    local fits = {}
    H.partyLevels = function() return nil end
    local env = setmetatable({ H = H, d2 = d2, mobsOf = function() return mobs end, isEnemy = function() return true end,
        CAMP_RADIUS = 45, partyFit = function(probe, m) return fits[m] end }, { __index = _G })
    local code = chunk(hunt, 'H.RESPAWN_MARGIN, H.RESPAWN_MIN', '\nlocal ', 'campWait')
    local fn = assert((loadstring or load)(code, '=wait'))
    if setfenv then setfenv(fn, env) end
    fn()
    local party = { { getZone = function() return {} end }, {} }
    local h = { camp = { x = 0, y = 0, z = 0 } }
    local a = mob('Bog_Bunny', 13, 10, 0, { alive = false, respawn = 330 })
    local b = mob('Bog_Bunny', 13, 20, 0, { alive = false, respawn = 960 })
    local c = mob('Bog_Bunny', 13, 300, 0, { alive = false, respawn = 60 })
    local d = mob('Goblin', 30, 15, 0, { alive = false, respawn = 60 })
    mobs = { a, b, c, d }
    fits[a], fits[b], fits[c] = 0, 0, 0
    local w = H.campWait(h, party, nil, 13, 1000)
    check(w == 420, 'two of its monsters down at camp (5.5 and 16 min): it waits 5.5 min + 90 s = 420 s (' .. tostring(w) .. ')')
    check(h.respawnWhy and h.respawnWhy:find('2 of its monsters down here', 1, true), '... and says why: ' .. tostring(h.respawnWhy))
    a.respawn = 120
    check(H.campWait(h, party, nil, 13, 1000) == 300, 'a quick respawn: at least 5 minutes')
    a.respawn, b.respawn = 3000, 3000
    check(H.campWait(h, party, nil, 13, 1000) == 660, 'a slow one: 11 minutes at most')
    a.respawn = 330000
    b.respawn = 330000
    check(H.campWait(h, party, nil, 13, 1000) == 420, 'a respawn time in milliseconds reads as seconds')
    a.alive, b.alive = true, true
    check(H.campWait(h, party, nil, 13, 1000) == 0, 'none of its monsters down here: no reason to wait')
    a.alive, a.respawn = false, nil
    check(H.campWait(h, party, nil, 13, 1000) == 390, 'no respawn time known: 5 min + 90 s')
end

-----------------------------------
-- 5. the killer in the death line
-----------------------------------
do
    local bots = read('/modules/custom/lua/bots.lua')
    local mobs = {}
    local byId = {}
    xi = { bots = {} }
    local env = setmetatable({ xi = xi, GetMobByID = function(id) return byId[id] end }, { __index = _G })
    local fn = assert((loadstring or load)(chunk(bots, 'xi.bots.KILLER_NEAR', '\nxi.bots.deathLine', 'killerOf'), '=killer'))
    if setfenv then setfenv(fn, env) end
    fn()
    local pos = { x = 0, y = 0, z = 0 }
    local bot = { getID = function() return 7 end, getPos = function() return pos end,
                  getZone = function() return { getMobs = function() return mobs end } end }
    local me = { getID = function() return 7 end }
    local other = { getID = function() return 8 end }
    local mugger = mob('Goblin_Mugger', 22, 5, 0, { engaged = true, target = me })
    local tank = mob('Hill_Lizard', 20, 3, 0, { engaged = true, target = other, id = 55 })
    mobs = { tank, mugger }
    check(xi.bots.killerOf(bot, nil) == mugger, 'the monster attacking it, not the one on the tank')
    mugger.target = other
    byId[55] = tank
    check(xi.bots.killerOf(bot, 55) == tank, 'nobody on it any more: its last target nearby')
    check(xi.bots.killerOf(bot, nil) == tank, 'no last target: the nearest monster in a fight')
    local idle = mob('Goblin_Ambusher', 20, 4, 0, { engaged = false })
    mobs = { idle }
    check(xi.bots.killerOf(bot, nil) == idle, 'it let go of its target as the bot fell: the nearest monster within 10 yalms')
    idle.x = 15
    check(xi.bots.killerOf(bot, nil) == nil, '... not one 15 yalms off that is not fighting')
    mobs = {}
    check(xi.bots.killerOf(bot, nil) == nil, 'none around: unknown')
end

-----------------------------------
-- 6. a mage at the back of a bot party engages (the engine runs its fight rules: nukes) and keeps its place
-----------------------------------
do
    local a = hunt:find('    if back then', 1, true)
    local b = a and hunt:find('\n    else\n', a, true)
    local block = a and b and hunt:sub(a, b) or ''
    check(block:find('BotAttack(id, target)', 1, true) ~= nil, 'the back line engages its target (bots_hunt.lua fightTurn)')
    check(block:find('if xi.bots.attackTurn then\n                xi.bots.attackTurn(bot, h, target)', 1, true) ~= nil,
        '... through the shared xi.bots.attackTurn when the server has it')
    check(block:find('bot:getGambitsEnabled()', 1, true) ~= nil, '... only while the gambit engine runs it')
    check(block:find('backLineTurn(bot, h, target)', 1, true) ~= nil and not block:find('BotFollow(id, target, MELEE_STOP)', 1, true),
        '... and keeps its place at the back, no melee follow')
end

print = realPrint
print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
