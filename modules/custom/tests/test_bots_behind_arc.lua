-----------------------------------
-- (2026-12-19, Discord idontwannaknow) Position "behind" for New mates: an arc behind the monster with a place for each, as Classic
-- mates have it (squad_position.h). xi.bots.behindTurn, thiefTurn and backTurn, cut out of bots.lua.
--   luajit test_bots_behind_arc.lua <server root>
-----------------------------------
local ROOT = assert(arg[1], 'usage: test_bots_behind_arc.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local file = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
local src = file:read('*a'):gsub('\r\n', '\n')
file:close()
local function part(from, to)
    local a = assert(src:find(from, 1, true), 'not found: ' .. from)
    return src:sub(a, assert(src:find(to, a, true), 'not found: ' .. to) - 1)
end

local clock, foesOn, back, blocked, walking = 1000, {}, {}, nil, {}
os.time = function() return clock end
xi = { bots = { isCasting = function(b) return b.casting == true end, planned = function() return false end,
                steppingIn = function() return false end, staysBack = function(b) return back[b.id] == true end },
    job = { THF = 6 }, effect = { SNEAK_ATTACK = 65, TRICK_ATTACK = 87 }, recast = { ABILITY = 1 }, jobAbility = {}, settings = { main = {} } }
package.loaded['modules/custom/lua/squad_jobs'] = { thiefManaged = function() return 0 end }

local everyone, byId, orders = {}, {}, 0
-- bots.cpp: the very point with this room to the others' places, or nothing; a wall: blocked(x, z)
BotCombatMoveTo = function(id, x, _, z, _, gap)
    if blocked and blocked(x, z) then
        return false
    end

    for _, e in ipairs(everyone) do
        local p = e.goal or e
        if gap ~= nil and e.id ~= id and (p.x - x) ^ 2 + (p.z - z) ^ 2 < gap * gap then
            return false
        end
    end

    orders = orders + 1
    byId[id].goal, walking[id] = { x = x, z = z }, true
    return true
end
BotMoveTo, BotAbility = BotCombatMoveTo, function() end
BotIsMoving = function(id) return walking[id] == true end
BotStop, BotFollow = function() end, function() end
BotFoesOn = function(id) return foesOn[id] or 0 end

local function run(code) return assert((loadstring or load)(code, '=bots.lua'))() end
run(part('local thiefSpots = {}', 'local FLANK_ANGLES'))
run(part('xi.bots.CASTER = {', '-- (2026-11-30, Discord SprinklesAK) a bot that died with you'))

local shared = {}
shared.__index = shared
function shared:getID() return self.id end
function shared:getPos() return { x = self.x, y = 0, z = self.z, rot = self.rot or 0 } end
function shared:getTarget() return self.target end
function shared:getZoneID() return 1 end
function shared:isAlive() return true end
function shared:getHitboxSize() return self.size or 0 end
function shared:checkDistance(o) return math.sqrt((self.x - o.x) ^ 2 + (self.z - o.z) ^ 2) end
function shared:getLocalVar(k) return self.vars[k] or 0 end
function shared:setLocalVar(k, v) self.vars[k] = v end
function shared:getMainJob() return self.job end
function shared:getSubJob() return 0 end
function shared:getMainLvl() return 75 end
function shared:getSubLvl() return 0 end
function shared:getGambitsEnabled() return true end
function shared:playsBySquadRules() return true end
function shared:hasRecast() return true end
function shared:hasStatusEffect() return false end
function shared:getMeleeRange(o) return 3 + o:getHitboxSize() end
function shared:lookAt() end
function shared:isBehind() return false end

local crab = setmetatable({ id = 100, x = 0, z = 0, rot = 0, size = 0 }, shared)
local function entity(id, job, x, z)
    local e = setmetatable({ id = id, job = job, x = x, z = z, vars = { SQUAD_POSITION = 1 }, target = crab }, shared)
    everyone[#everyone + 1], byId[id] = e, e
    return e
end

-- the monster at 0,0 looks along +x at the tank (2); I am 1; 3 to 8 fight up close, "behind"
local me = entity(1, 1, 3, 1)
local tank = entity(2, 7, 2, 0)
local mates = {}
for i = 3, 8 do
    mates[#mates + 1] = entity(i, 13, 4, i - 5)
end
me.vars, tank.vars, crab.target = {}, {}, tank
function me:getParty() return everyone end

local function arrive()
    for _, e in ipairs(everyone) do
        if e.goal then
            e.x, e.z = e.goal.x, e.goal.z
        end
        walking[e.id] = nil
    end
end
-- one turn of each, three seconds later; then all have walked
local function round(list, radius)
    clock = clock + 3
    local all = true
    for _, m in ipairs(list) do
        local turn
        if radius then
            turn = xi.bots.behindTurn(m, crab, me, radius)
        else
            turn = xi.bots.thiefTurn(m, crab, me)
        end
        all = turn == true and all
    end
    arrive()
    return all
end
-- degrees from straight behind the monster
local function off(m)
    local rear = -crab.rot / 256 * 360 - 180
    return (math.deg(math.atan2(m.z, m.x)) - rear + 180) % 360 - 180
end
local function distance(m) return math.sqrt(m.x ^ 2 + m.z ^ 2) end
local function closest(list)
    local least = 99
    for i, m in ipairs(list) do
        for j = 1, i - 1 do
            least = math.min(least, m:checkDistance(list[j]))
        end
    end
    return least
end

-----------------------------------
-- six of them up close
-----------------------------------
check(round(mates), 'all six get a place')
local near, rear = true, true
for _, m in ipairs(mates) do
    near = near and math.abs(distance(m) - 2) < 0.01
    rear = rear and math.abs(off(m)) <= 75.1
end
check(near and rear, 'all 2 yalms from the monster, in its back half')
check(closest(mates) >= 0.5, 'nobody in another one: ' .. closest(mates))
check(math.abs(off(mates[1])) < 0.1 and math.abs(math.abs(off(mates[2])) - 30) < 0.1, 'the first straight behind, the next 30 degrees to the side')
orders = 0
check(round(mates) and round(mates) and orders == 0, 'they stand there: no new orders')
me.x, me.z = mates[1].x + 0.2, mates[1].z
check(round(mates) and orders == 0, 'I step up to one of them: it does not move')
me.x, me.z = 3, 1

-- A small target can leave a member inside the slot tolerance but outside melee range.
do
    local m = mates[1]
    function m:getMeleeRange() return 2.8 end
    m.x, m.z, m.goal = -2.9, 0, nil
    orders = 0
    check(round({ m }) and orders == 1 and distance(m) < m:getMeleeRange(crab), 'close to the slot but beyond reach: walk in')
    m.x, m.z, m.goal = -2.7, 0, nil
    orders = 0
    check(round({ m }) and orders == 0, 'inside melee range and slot tolerance: stay put')
    m.getMeleeRange = nil
end

-- the monster turns
crab.rot = 64
tank.x, tank.z = 0, -2
round(mates)
round(mates)
rear = true
for _, m in ipairs(mates) do
    rear = rear and math.abs(off(m)) <= 75.1 and math.abs(distance(m) - 2) < 0.01
end
check(rear and closest(mates) >= 0.5, 'the monster turns: all go to its new back')
crab.rot, tank.x, tank.z = 0, 2, 0
round(mates)
round(mates)

-- the monster is on one of them
crab.target = mates[2]
check(xi.bots.thiefTurn(mates[2], crab, me) == false, 'the monster is on it: no behind, its usual place')
crab.target = tank

-- a wall straight behind the monster
blocked = function(x, z) return x < -1.9 and math.abs(z) < 0.5 end
for i, m in ipairs(mates) do
    m.x, m.z, m.goal = 6, i * 2, nil
end
clock = clock + 100
check(round(mates), 'a wall straight behind: still a place for each')
for _, m in ipairs(mates) do
    check(distance(m) < 2.1 and math.abs(off(m)) > 20, m.id .. ' stands in the fight, beside the wall')
end

-- nowhere behind it: the usual place round the monster, never left outside
blocked = function() return true end
mates[1].x, mates[1].z, mates[1].goal = 6, 0, nil
clock = clock + 3
check(xi.bots.thiefTurn(mates[1], crab, me) == false, 'no place behind it at all: its usual place (the caller walks it in)')
blocked = nil
clock = clock + 1
check(xi.bots.thiefTurn(mates[1], crab, me) == false, '(for a few seconds)')
clock = clock + 6
check(xi.bots.thiefTurn(mates[1], crab, me) == true, 'then behind again')
arrive()

-- it is ordered there and does not get there (a ledge): the next place
do
    local m = mates[1]
    m.x, m.z, m.goal = 6, 0, nil
    local goals, n = {}, 0
    for _ = 1, 6 do
        clock = clock + 3
        xi.bots.thiefTurn(m, crab, me)
        walking[m.id] = nil
        local key = string.format('%.1f', off(m.goal))
        n = n + (goals[key] and 0 or 1)
        goals[key] = true
    end
    check(n >= 2, 'it never gets to its place: another one is tried')
    arrive()
end

-- a large monster: outside its body, inside the swing
crab.size = 3
check(round({ mates[1] }) and math.abs(distance(mates[1]) - 3.8) < 0.01, 'a large monster: at its edge, not inside it')
crab.size = 0

-----------------------------------
-- those that stay back: an arc of their own at their distance
-----------------------------------
local bards = { entity(9, 10, 10, 1), entity(10, 10, 10, 2), entity(11, 10, 10, 3) }
for _, b in ipairs(bards) do
    back[b.id] = true
end
check(round(bards, 14), 'three that stay back, "behind"')
check(math.abs(off(bards[1])) < 0.1 and math.abs(math.abs(off(bards[2])) - 30) < 0.1 and math.abs(distance(bards[3]) - 14) < 0.1,
    'in an arc of their own at 14 yalms: those up close do not count')
foesOn[9] = 1
check(xi.bots.behindTurn(bards[1], crab, me, 14) == false, 'a monster on one of them: it stands still (its usual rule)')
foesOn[9] = nil
clock = clock + 3
check(xi.bots.behindTurn(bards[1], crab, me, 17) == true and bards[1].goal.x > -16.5, 'straight behind would be over 18 yalms from the tank: a place at the side')
arrive()
check(bards[1]:checkDistance(tank) <= 18, '(near enough to cure it)')
bards[1].casting = true
clock = clock + 10
orders = 0
check(xi.bots.behindTurn(bards[1], crab, me, 14) == true and orders == 0, 'casting: it stands')
bards[1].casting = nil

-- through backTurn: the job's distance on Range auto
bards[1].x, bards[1].z, bards[1].goal = 10, 1, nil
clock = clock + 100
xi.bots.backTurn(bards[1], {}, me, crab, nil, { standOff = function() return nil end })
check(bards[1].goal and math.abs(distance(bards[1].goal) - 14) < 0.1 and math.abs(off(bards[1].goal)) <= 75.1,
    'backTurn: a Bard on Range auto goes behind it, 14 yalms out')
bards[1].vars.SQUAD_POSITION = 0
check(xi.bots.behindTurn(bards[1], crab, me, 14) == false, 'Position normal: not placed here')

-----------------------------------
-- my Trick Attack partner keeps its line to me
-----------------------------------
me.x, me.z = -5, 0
mates[6].vars.SQUAD_POSITION = 2
mates[6].goal = { x = -1.2, z = 0 }
arrive()
clock = clock + 10
for _ = 1, 3 do
    round({ mates[1], mates[2], mates[3] })
end
check(math.abs(off(mates[1])) >= 25 and math.abs(off(mates[2])) >= 25 and math.abs(off(mates[3])) >= 25,
    'a partner stands between the monster and me: the others keep off that line')

io.write(string.format('test_bots_behind_arc: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    error('test_bots_behind_arc failed')
end
