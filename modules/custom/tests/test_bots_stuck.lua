-----------------------------------
-- (2026-12-20, the owner; Discord notsensible) the safety net of a New mate that fights up close and does not get to its monster:
-- xi.bots.stuckTurn, cut out of bots.lua. One turn a second, as in the game.
--   luajit test_bots_stuck.lua <server root>
-----------------------------------
local ROOT = assert(arg[1], 'usage: test_bots_stuck.lua <server root>')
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

local clock, calls, lines, moving, noWay = 1000, {}, {}, false, nil
os.time = function() return clock end
local out = print
print = function(s) lines[#lines + 1] = s end
xi = { bots = { isCasting = function(b) return b.act == 30 end, usingItem = function(b) return b.item == true end },
    action = { category = { RANGED_START = 12 } }, effect = { BIND = 11 } }
BotFollow = function(_, _, d) calls[#calls + 1] = 'follow ' .. d return true end
BotStop = function() calls[#calls + 1], moving = 'stop', false end
BotMoveTo = function(_, x, _, z)
    calls[#calls + 1] = string.format('move %.1f %.1f', x, z)
    moving = not (noWay and noWay(x, z))
    return moving
end
BotIsMoving = function() return moving end
assert((loadstring or load)(part('xi.bots.STUCK = {', 'local FLANK_ANGLES'), '=bots.lua'))()

local function entity(id, x, z)
    local e = { id = id, x = x, z = z, engaged = true, speed = 50, size = 0, vars = {} }
    function e:getID() return self.id end
    function e:getName() return 'E' .. self.id end
    function e:getPos() return { x = self.x, y = 0, z = self.z } end
    function e:getZoneID() return 176 end
    function e:checkDistance(o) return math.sqrt((self.x - o.x) ^ 2 + (self.z - o.z) ^ 2) end
    function e:getMeleeRange(o) return 3 + o.size end
    function e:isEngaged() return self.engaged end
    function e:getTarget() return self.target end
    function e:getCurrentAction() return self.act or 1 end
    function e:hasPreventActionEffect() return self.asleep == true end
    function e:hasStatusEffect(x) return self.bound == true and x == 11 end
    function e:getSpeed() return self.speed end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    return e
end

local crab, mate, st
local function fresh(x, z)
    crab, mate, st = entity(100, 0, 0), entity(3, x, z), {}
    mate.target, calls, lines, moving, noWay = crab, {}, {}, false, nil
end
-- `n` seconds; each: what stuckTurn said. each(i): what happens before that second's turn
local function run(n, each, plans)
    local said = {}
    for i = 1, n do
        if each then each(i) end
        said[i] = xi.bots.stuckTurn(mate, st, crab, 1.5, plans)
        clock = clock + 1
    end
    return said
end
local function any(list)
    for _, v in ipairs(list) do if v then return true end end
    return false
end

-- standing still in the right place
fresh(2, 0)
check(not any(run(120)) and #calls == 0 and #lines == 0, 'two minutes still where its swings reach the monster: nothing happens')
fresh(6, 0)
crab.size = 4
check(not any(run(60)) and #calls == 0, 'a large monster is reached from further off: 6 yalms from its middle is right')
fresh(3.5, 0)
check(any(run(5)), 'half a yalm too far to swing is not right')

-- on its way
fresh(40, 0)
check(not any(run(20, function() mate.x = mate.x - 1.8 end)), 'one that runs towards it is left alone')

-- stuck: the steps
fresh(15, 0)
local said = run(6)
check(not said[1] and not said[3] and said[4] and said[6], 'after 3 s it is helped, not before')
check(calls[1] == 'stop' and calls[2] == 'follow 1.5', 'first: its place is dropped, any place round the monster')
said = run(1)
check(said[1] and calls[#calls - 1] == 'stop' and calls[#calls] == 'move 2.0 0.0', 'after 6 s: straight at the monster, to 2 yalms on its own side')
moving = true
local before = #calls
run(4, function() mate.x = mate.x - 2.5 end)
check(#calls == before, 'it runs: no new order')
run(1, function() mate.x, moving = 2, false end)
check(calls[#calls] == 'follow 1.5' and st.stuck.mode == 'any', 'there: an ordinary place from now on')
run(8)
check(st.stuck.mode == 'any', 'it keeps that for a while, its Position does not pull it away at once')
run(3)
before = #calls
check(not any(run(30)) and #calls == before, 'then everything is as usual')

-- with plans a big group waits its turn for a place
fresh(15, 0)
said = run(9, nil, true)
check(not said[8] and said[9], 'with plans: 5 s later')

-- no way
fresh(15, 0)
noWay = function(x) return x > 1 end
run(7)
check(calls[#calls - 1] == 'move 2.0 0.0' and calls[#calls] == 'move 0.0 0.0', 'no ground beside the monster: to the monster itself')
fresh(15, 0)
noWay = function() return true end
said = run(13)
check(not said[13] and #lines == 1 and lines[1]:find('E3 does not get to E100 in zone 176', 1, true) and lines[1]:find('15 yalms (reaches 3.0), position 0, has no way', 1, true),
    'after 12 s a line in the log says who, where and how: ' .. tostring(lines[1]))
said = run(60)
check(#lines == 1 and any(said), 'it goes on trying, with one line for the fight')

-- still on purpose
for _, c in ipairs({ { 'act', 30, 'casts' }, { 'act', 12, 'shoots' }, { 'item', true, 'uses an item' }, { 'asleep', true, 'sleeps' }, { 'bound', true, 'is bound' },
    { 'speed', 0, 'cannot move' }, { 'engaged', false, 'does not fight yet' } }) do
    fresh(15, 0)
    mate[c[1]] = c[2]
    check(not any(run(30)) and #calls == 0 and #lines == 0, 'one that ' .. c[3] .. ' is not stuck')
end
fresh(15, 0)
mate.act = 30
run(10)
mate.act = 1
said = run(4)
check(not said[2] and said[3], 'and the seconds begin when that is over')

-- another monster, and a turn elsewhere (it walked to a cast, held a place)
fresh(15, 0)
run(3)
crab = entity(101, 0, 0)
mate.target = crab
check(not any(run(3)), 'a new monster: from the beginning')
clock = clock + 20
check(not any(run(3)), 'back from something else: from the beginning')

-- where it is asked: after your own orders, before its Position; not for a plan that keeps it away
local turn = part("-- (unified gambits) !squad position <bot> withyou: it fights from your side", 'a pet job in your party')
local w, s, t = turn:find("SQUAD_POSITION') == 3", 1, true), turn:find('xi.bots.stuckTurn(', 1, true), turn:find('xi.bots.behindTankTurn(', 1, true)
check(w and s and t and w < s and s < t and turn:find('stand.away(bot, leader) ~= nil) and', 1, true) ~= nil, 'its turn comes after "with you" and before the other places')

out(string.format('test_bots_stuck: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
