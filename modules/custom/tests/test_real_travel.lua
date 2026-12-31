-- Realistic travel: the bot travel layer makes a trip for real (bot_travel.lua travel.step). On a hand-made route: a foot
-- stretch walked to its end, a zone line waited and crossed by placement, a ride stretch on the chocobo, a Home Point warp (off
-- the chocobo), a ship waited out at the dock and placed at the arriving dock (a missed departure plans again), the landing and
-- the walk in. Stuck: it waits, the player is told once, it tries again. A fight holds it. Sneak and Invisible held all the way
-- and taken off at the end. A monster in the only way, another way round, nudges, rests, and a bot's own errands. Then on the
-- generated data: La Theine to Valkurm Dunes, and a re-plan from where the body stands. A fixed clock, stand-ins for the game;
-- no server.
--   luajit test_real_travel.lua <server root>
local root = assert(arg[1], 'usage: test_real_travel.lua <server root>')
package.path = string.format('%s/?.lua;%s', root, package.path)
local passed, failed = 0, 0
local realPrint = print

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint(string.format('FAIL: %s', label))
    end
end

print = function()
end

-- ---------------------------------------------------------------- the world
local clock = 1000000
function GetSystemTime()
    return clock
end

xi =
{
    effect = { SNEAK = 71, INVISIBLE = 69, MOUNTED = 252 },
    mount  = { CHOCOBO = 0 },
}
dofile(string.format('%s/scripts/enum/zone.codegen.lua', root))

local people = {}
function GetPlayerByID(id)
    return people[id]
end

function BotIsBot(id)
    return id >= 16000000
end

-- the server's travel planner. walks: 'on' (it gets there), 'refuse' (accepts, then stops at once: the server's step check
-- refused it). monster[id]: the one in the only way; calm[id]: it is still on its way to the calm place before it
-- steep[id]: what no player climbs is in its way, and it stands at the foot of it
local moves, moving, pathless, monster, calm, steep = {}, {}, {}, {}, {}, {}
local walks = 'on'
function BotTravelTo(id, x, y, z)
    moves[id] = moves[id] or {}
    table.insert(moves[id], { x = x, y = y, z = z })
    if pathless[id] then
        moving[id] = false
        return 'none', 0, ''
    elseif monster[id] then
        moving[id] = calm[id] == true
        return 'blocked', 0, monster[id]
    elseif steep[id] then
        moving[id] = false
        return 'steep', 0, ''
    end

    moving[id] = walks ~= 'refuse'
    return 'moving', 100, ''
end

local homes = {} -- [id] = { zone, x, y, z, nation }; else Al'Taieu, where no route here begins with the warp scroll
function BotHome(id)
    return unpack(homes[id] or { 33, 569, 0, 410, 1 })
end

-- (bots.cpp nationHome)
local nationHomes = { [0] = { 232, -66.077, -4, -104.948 }, [1] = { 234, 39, 0, -43 }, [2] = { 241, 9, -2, 0 } }
function BotNationHome(nation)
    return unpack(nationHomes[nation])
end

function BotIsMoving(id)
    return moving[id] == true
end

function BotSavedPlace()
    return 0, 0, 0, 0
end

local stops = {} -- [id] = how often its body was stopped
function BotStop(id)
    moving[id] = false
    stops[id] = (stops[id] or 0) + 1
end

local navGround = nil -- (a test's stand-in for the walking map's nearest ground point)
local function body(id, zone, x, y, z)
    local e = { id = id, zone = zone, pos = { x = x, y = y, z = z, rot = 0 }, effects = {}, placed = {} }
    function e:getID()
        return self.id
    end

    function e:getName()
        return 'Ayame'
    end

    function e:getZoneID()
        return self.zone
    end

    function e:getZone()
        return {
            findClosestNavPoint = navGround and function(_, p)
                return navGround(p)
            end or nil,
        }
    end

    function e:getPos()
        return { x = self.pos.x, y = self.pos.y, z = self.pos.z, rot = self.pos.rot }
    end

    function e:setPos(px, py, pz, rot, zoneId)
        self.pos = { x = px, y = py, z = pz, rot = rot or 0 }
        self.zone = zoneId or self.zone
        table.insert(self.placed, { x = px, y = py, z = pz, zone = self.zone, other = zoneId ~= nil })
    end

    function e:checkDistance(other)
        local o = other:getPos()
        local dx, dy, dz = o.x - self.pos.x, o.y - self.pos.y, o.z - self.pos.z
        return math.sqrt(dx * dx + dy * dy + dz * dz)
    end

    function e:isAlive()
        return true
    end

    function e:getHPP()
        return self.hpp or 100
    end

    function e:isEngaged()
        return false
    end

    function e:getAlliance()
        return {}
    end

    function e:hasStatusEffect(effect)
        return self.effects[effect] ~= nil
    end

    function e:addStatusEffect(effect, params)
        self.effects[effect] = params
        return true
    end

    function e:delStatusEffect(effect)
        self.effects[effect] = nil
    end

    people[id] = e
    return e
end

local travel = require('modules/custom/lua/bot_travel')
local route = require('modules/custom/lua/travel_route')

local events = {}
local function onEvent(trip, event, info)
    table.insert(events, { event = event, info = info })
end

local function seen(name)
    local list = {}
    for _, e in ipairs(events) do
        if e.event == name then
            list[#list + 1] = e
        end
    end

    return list
end

local function at(e, p)
    e.pos = { x = p.x, y = p.y, z = p.z, rot = 0 }
    moving[e.id] = false
end

local walker = nil
-- the turns of its brain, one a second, up to (not including) `to`; then the clock is at `to`
local function tick(to)
    while clock + 1 < to do
        clock = clock + 1
        travel.step(walker, nil, clock)
    end

    clock = to
end

-- ---------------------------------------------------------------- a hand-made route through every kind of stretch
-- 102 on foot, the zone line into 103, a ride in 103, a Home Point warp into 104, a drop in 104, a ship to 105 (the
-- arrival: its dock), the walk in.
local A, B, C, D = 102, 103, 104, 105
local function handRoute()
    local s =
    {
        { mode = 'foot', how = 'move', area = A, toArea = A, from = { x = 0, y = 0, z = 0 }, to = { x = 100, y = 0, z = 0 }, t0 = 0, t1 = 25 },
        { mode = 'line', how = 'line', area = A, toArea = B, from = { x = 100, y = 0, z = 0 }, to = { x = 500, y = 0, z = 500 }, t0 = 25, t1 = 30 },
        { mode = 'ride', how = 'move', area = B, toArea = B, from = { x = 500, y = 0, z = 500 }, to = { x = 500, y = 0, z = 800 }, t0 = 30, t1 = 70 },
        { mode = 'warp', how = 'hp', area = B, toArea = C, from = { x = 500, y = 0, z = 800 }, to = { x = 0, y = 0, z = 0 }, t0 = 70, t1 = 80 },
        { mode = 'foot', how = 'move', area = C, toArea = C, from = { x = 0, y = 0, z = 0 }, to = { x = 0, y = -5, z = 50 }, t0 = 80, t1 = 95 },
        { mode = 'ship', how = 'ship', area = C, toArea = D, from = { x = 0, y = -5, z = 50 }, to = { x = 900, y = 0, z = 900 }, t0 = 95, t1 = 400, wait = 100 },
        { mode = 'foot', how = 'move', area = D, toArea = D, from = { x = 900, y = 0, z = 900 }, to = { x = 950, y = 0, z = 950 }, t0 = 400, t1 = 415 },
    }
    return {
        ok = true, stretches = s, arrivalStretch = 6, seconds = 400, walkIn = 15, total = 415, mounted = false,
        arrival = { zone = D, x = 900, y = 0, z = 900, by = 'dock' }, from = { zone = A, x = 0, y = 0, z = 0 }, summary = 'by hand',
    }
end

local goal = { zone = D, x = 950, y = 0, z = 950 }
walker = body(16000001, A, 0, 0, 0)
local id = walker.id
local res = handRoute()
local trip = travel.start(id, res, { to = goal, now = clock, onEvent = onEvent })
check(trip.phase == 'away' and trip.index == 1, 'a trip: away, at its first stretch')

-- foot
check(travel.step(walker, nil, clock) == 'walking', 'foot: walking')
check(moves[id][1].x == 100, '... one move to the stretch\'s end')
check(walker.effects[xi.effect.SNEAK] ~= nil and walker.effects[xi.effect.INVISIBLE] ~= nil, '... under Sneak and Invisible')
check(#seen('leg') == 1 and seen('leg')[1].info.mode == 'foot' and seen('leg')[1].info.est == 25, '... event leg')
clock = clock + 1
travel.step(walker, nil, clock)
check(#moves[id] == 1, '... still moving: nothing asked again')
moving[id] = false
travel.step(walker, nil, clock)
check(#moves[id] == 1, '... stopped short: not asked again within REISSUE_S')
clock = clock + travel.REISSUE_S
travel.step(walker, nil, clock)
check(#moves[id] == 2, '... then asked again from where it is (a partial path)')
walker.effects[xi.effect.INVISIBLE] = nil
at(walker, { x = 99, y = 0, z = 0 })
clock = clock + 20
check(travel.step(walker, nil, clock) == 'walking' and trip.index == 2, 'the end reached: on to the zone line')
check(walker.effects[xi.effect.INVISIBLE] ~= nil, '... Invisible put on again (held all the way)')
check(seen('legdone')[1].info.secs == 1 + travel.REISSUE_S + 20, '... event legdone with its real time')

-- the zone line: waits its time, then placed across
check(travel.step(walker, nil, clock) == 'walking' and walker.zone == A, 'zone line: waits its time at the line')
clock = clock + 5
check(travel.step(walker, nil, clock) == 'zoning' and walker.zone == B and walker.pos.x == 500, '... then placed across (zoning)')
check(seen('area')[1].info.zone == B and trip.area == B, '... event area')

-- ride (it rested when the trip began: a rest that ends once it rides would take its mount's speed away)
local up = false
function BotHeal(_, on)
    return not on and up
end

check(travel.step(walker, nil, clock) == 'walking' and walker.effects[xi.effect.MOUNTED] == nil, 'ride: not mounted before its rest is over')
up = true
check(travel.step(walker, nil, clock) == 'walking', '... walking')
check(walker.effects[xi.effect.MOUNTED] ~= nil and walker.effects[xi.effect.MOUNTED].power == xi.mount.CHOCOBO, '... on a chocobo')
check(travel.step(walker, true, clock) == 'hold' and walker.effects[xi.effect.MOUNTED] == nil,
    '... attacked: it stops and gets off to fight')
check(travel.step(walker, nil, clock) == 'walking' and walker.effects[xi.effect.MOUNTED] ~= nil, '... after it: on again')
at(walker, { x = 500, y = 0, z = 799 })
clock = clock + 30
travel.step(walker, nil, clock)
check(trip.index == 4, '... the end reached: on to the warp')

-- warp
check(travel.step(walker, nil, clock) == 'walking' and walker.effects[xi.effect.MOUNTED] == nil, 'Home Point warp: off the chocobo')
clock = clock + 10
check(travel.step(walker, nil, clock) == 'zoning' and walker.zone == C, '... after its time, placed at the far Home Point')

-- the drop: walked as any other stretch, the server's planner takes it down
check(travel.step(walker, nil, clock) == 'walking', 'drop: walking')
local m = moves[id][#moves[id]]
check(m.z == 50, '... one move to the stretch\'s end')
at(walker, { x = 0, y = -5, z = 49 })
clock = clock + 8
travel.step(walker, nil, clock)
check(trip.index == 6, '... down: on to the ship')

-- the ship: waits at the dock until the voyage is over, placed at the arriving dock
local placedBefore = #walker.placed
check(travel.step(walker, nil, clock) == 'walking' and walker.zone == C, 'ship: waits at the dock')
check(not travel.aboard(trip, trip.startedAt + 95 + 100 - 1), '... before the departure: not aboard (a new plan may change it)')
clock = trip.startedAt + 399
check(travel.aboard(trip, clock), '... after it: aboard (a new plan waits for the landing)')
check(travel.step(walker, nil, clock) == 'walking' and #walker.placed == placedBefore, '... the whole voyage, never put at sea')
clock = trip.startedAt + 400
check(travel.step(walker, nil, clock) == 'zoning' and walker.zone == D and walker.pos.x == 900, '... then at the arriving dock')
check(trip.phase == 'landing', '... its arrival: the walk in takes over')
check(travel.step(walker, nil, clock) == nil, '... travel.step has nothing more to do')

-- the walk in, then off with Sneak and Invisible
local you = body(1, D, 950, 0, 950)
check(travel.walk(walker, you, nil, clock) == 'walking', 'the walk in: walking')
check(#seen('landing') == 1 and seen('landing')[1].info.zone == D, '... event landing, once it is there (the "has arrived" line)')
do
    local rested = 0
    local heal, hpp = BotHeal, walker.hpp
    BotHeal = function(_, on)
        rested = rested + (on and 1 or 0)
    end

    walker.hpp = 50
    at(walker, { x = 920, y = 0, z = 950 })
    travel.walk(walker, you, nil, clock)
    check(rested == 0, '... hurt but nearly there: it comes to you first')
    at(walker, { x = 850, y = 0, z = 950 })
    travel.walk(walker, you, nil, clock)
    check(rested == 1, '... hurt and far: it rests')
    trip.rest = nil
    BotHeal, walker.hpp = heal, hpp
end

at(walker, { x = 949, y = 0, z = 949 })
check(travel.walk(walker, you, nil, clock) == 'arrived' and not travel.travelling(id), '... arrived')
check(walker.effects[xi.effect.SNEAK] == nil and walker.effects[xi.effect.INVISIBLE] == nil, '... Sneak and Invisible off')

-- ---------------------------------------------------------------- a missed ship: planned again from the dock
walker = body(16000001, C, 0, -5, 50)
events = {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
trip.index = 6
clock = trip.startedAt + 95 + 100 + travel.REISSUE_S + 1
check(travel.step(walker, nil, clock) == 'lost', 'at the dock after the departure: lost (plan again from the dock)')

-- ---------------------------------------------------------------- stuck: it waits
walker = body(16000001, A, 0, 0, 0)
events, moves[id] = {}, {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
local t0 = clock
travel.step(walker, nil, clock)
tick(t0 + travel.STUCK_S - 1)
check(travel.step(walker, nil, clock) == 'walking' and #seen('stuck') == 0, 'no progress for less than STUCK_S: walking')
tick(t0 + travel.STUCK_S)
check(travel.step(walker, nil, clock) == 'hold' and walker.pos.x == 0 and trip.index == 1 and #walker.placed == 0,
    'no progress: it waits where it is, never placed further on')
check(#seen('stuck') == 1 and #seen('blocked') == 1, '... events stuck and blocked')

walker = body(16000001, A, 0, 0, 0)
events, moves[id] = {}, {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
t0 = clock
travel.step(walker, nil, clock)
tick(t0 + travel.STUCK_S)
check(travel.step(walker, nil, clock) == 'hold' and walker.pos.x == 0 and not moving[id], 'the same: it waits where it is')
local blocked = seen('blocked')
check(#blocked == 1 and blocked[1].info.why == 'no progress' and blocked[1].info.words ~= nil,
    string.format('... event blocked once, with words (%s)', tostring(blocked[1] and blocked[1].info.words)))
clock = clock + travel.RETRY_S - 1
check(travel.step(walker, nil, clock) == 'hold', '... waits RETRY_S')
local asked = #moves[id]
clock = clock + 1
check(travel.step(walker, nil, clock) == 'walking' and #moves[id] == asked + 1, '... then tries again')
tick(clock + travel.STUCK_S)
travel.step(walker, nil, clock)
check(#seen('blocked') == 1, '... stuck again: the player is not told twice')

-- a fight holds it; the time with no progress counts again after it
walker = body(16000001, A, 0, 0, 0)
events, moves[id] = {}, {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
travel.step(walker, nil, clock)
walker.effects[xi.effect.INVISIBLE] = nil
check(travel.step(walker, true, clock) == 'hold' and not moving[id], 'a fight: it stops, hold')
check(walker.effects[xi.effect.INVISIBLE] == nil, '... no Invisible put on in a fight')
clock = clock + 100
check(travel.step(walker, nil, clock) == 'walking' and #seen('stuck') == 0, '... a long fight is not "stuck": on its way again')
check(walker.effects[xi.effect.INVISIBLE] ~= nil, '... Invisible again after it')
-- its brain paused (no turns) longer than STUCK_S: not stuck at the next turn, the move asked again
local askedBefore = #moves[id]
clock = clock + travel.STUCK_S + 5
check(travel.step(walker, nil, clock) == 'walking' and #seen('stuck') == 0 and #moves[id] == askedBefore + 1,
    'no turns for a while (its brain paused): not stuck, the move asked again')

-- in another area than its stretch (a zone change that went wrong): lost
walker.zone = C
check(travel.step(walker, nil, clock) == 'lost', 'not in its stretch\'s area: lost (plan again from where it is)')
walker.zone = A

-- the cloak: its own Sneak stays, only what the trip put on comes off
travel.cancel(id, 'test')
walker = body(16000001, A, 0, 0, 0)
walker.effects[xi.effect.SNEAK] = { own = true }
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
travel.step(walker, nil, clock)
check(walker.effects[xi.effect.SNEAK].own and walker.effects[xi.effect.INVISIBLE] ~= nil, 'its own Sneak kept, Invisible put on')
travel.cancel(id, 'dismissed')
check(walker.effects[xi.effect.SNEAK] ~= nil and walker.effects[xi.effect.INVISIBLE] == nil, 'cancelled: Invisible off, its own Sneak stays')

-- ---------------------------------------------------------------- a monster in the only way
-- the walk in: it waits for the monster to move on, then tells its player which one, and waits on; never put past it
local turn = nil
local function monsterWalk(opts)
    walker = body(16000001, D, 900, 0, 900)
    events, moves[id], stops[id] = {}, {}, 0
    opts = opts or {}
    opts.to, opts.now, opts.onEvent = goal, clock, onEvent
    trip = travel.start(id, handRoute(), opts)
    trip.index, trip.phase, trip.landAt = 7, 'landing', clock
    return travel.walk(walker, you, nil, clock)
end

monster[id], calm[id] = 'Mamool_Ja_Lurker', true
check(monsterWalk() == 'walking' and moving[id], 'a monster in the only way: it walks to the calm place before it')
clock = clock + travel.MOB_PATIENCE_S + travel.STUCK_S
check(travel.walk(walker, you, nil, clock) == 'walking' and #seen('blocked') == 0, '... on its way there nobody is told, however long')
moving[id], calm[id] = false, nil
clock = clock + 1
turn = travel.walk(walker, you, nil, clock)
check(turn == 'hold' and travel.waiting(trip) and #seen('blocked') == 1, '... there, after MOB_PATIENCE_S: it waits, its player is told')
check(seen('blocked')[1].info.why == 'monster' and seen('blocked')[1].info.mob == 'Mamool Ja Lurker', '... which monster, in plain words')
check(#walker.placed == 0 and #seen('nudge') == 0, '... never put past it, never nudged')
for _ = 1, 20 do
    clock = clock + travel.MOB_ASK_S
    travel.walk(walker, you, nil, clock)
end

check(#seen('blocked') == 1 and travel.waiting(trip) and #walker.placed == 0, '... it waits on: told once')
check(stops[id] == 0, '... its body is never told to stop: it looks round by itself while it waits')
moving[id] = true
check(travel.walk(walker, you, nil, clock) == 'walking' and travel.waiting(trip) and moving[id], '... one comes near: it steps back, and is let')
check(travel.walk(walker, you, true, clock) == 'hold', '... attacked: it stands and fights')
moving[id] = false
monster[id] = nil
clock = clock + travel.MOB_ASK_S
check(travel.walk(walker, you, nil, clock) == 'walking' and #seen('clear') == 1 and moving[id], '... the way is clear: it comes on, event clear')
monster[id] = 'Mamool_Ja_Lurker'
moving[id] = false
for _ = 1, 20 do
    clock = clock + travel.MOB_ASK_S
    travel.walk(walker, you, nil, clock)
end

check(#seen('blocked') == 2, '... another monster further on: told again')
local wasAt = you.pos
you.pos = { x = 908, y = 0, z = 900, rot = 0 }
check(travel.walk(walker, you, nil, clock) == 'arrived' and not travel.travelling(id), '... its player came to it: the trip is over')
you.pos = wasAt

-- one that moves on in time: nobody is told
monster[id] = 'Mamool_Ja_Lurker'
monsterWalk()
clock = clock + travel.MOB_ASK_S
travel.walk(walker, you, nil, clock)
check(#moves[id] == 2, 'asked again every MOB_ASK_S')
monster[id] = nil
clock = clock + travel.MOB_ASK_S
check(travel.walk(walker, you, nil, clock) == 'walking' and moving[id] and #seen('blocked') == 0 and #seen('clear') == 0,
    '... it moved on in time: nobody is told')
travel.cancel(id, 'test')

-- on a stretch before the arrival: the same, never placed past the monster
monster[id] = 'Mamool_Ja_Lurker'
walker = body(16000001, A, 0, 0, 0)
events, moves[id] = {}, {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
check(travel.step(walker, nil, clock) == 'walking', 'a monster on a stretch of the way:')
tick(clock + travel.MOB_PATIENCE_S)
check(travel.step(walker, nil, clock) == 'hold' and seen('blocked')[1] ~= nil and seen('blocked')[1].info.mob == 'Mamool Ja Lurker',
    '... after MOB_PATIENCE_S its player is told')
moving[id] = true
check(travel.step(walker, nil, clock) == 'walking' and moving[id], '... one comes near: it steps back, and is let')
moving[id] = false
tick(clock + 300)
check(#seen('blocked') == 1 and #seen('skip') == 0 and #walker.placed == 0 and trip.index == 1, '... it waits: never placed past it')
monster[id] = nil
clock = clock + travel.MOB_ASK_S
check(travel.step(walker, nil, clock) == 'walking' and moving[id] and #seen('clear') == 1, '... the way is clear: on its way')
travel.cancel(id, 'test')

-- ---------------------------------------------------------------- no way, a floor above, a place as the goal
walker = body(16000001, D, 900, 0, 900)
events, moves[id] = {}, {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
trip.index, trip.phase, trip.landAt = 7, 'landing', clock
pathless[id] = true
for _ = 1, travel.MOVE_FAILS do
    clock = clock + travel.REISSUE_S
    turn = travel.walk(walker, you, nil, clock)
end

check(turn == 'hold' and seen('blocked')[1].info.why == 'no path' and #walker.placed == 0, 'no way to you: it waits, never put beside you')
pathless[id] = nil
travel.cancel(id, 'test')

walker = body(16000001, A, 100, 20, 0)
events, moves[id] = {}, {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
check(travel.step(walker, nil, clock) == 'walking' and trip.index == 1, 'right under the stretch\'s end, a floor below: not there yet')
travel.cancel(id, 'test')

walker = body(16000001, D, 900, 0, 900)
events, moves[id] = {}, {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
trip.index, trip.phase, trip.landAt = 7, 'landing', clock
local place = { x = 950, y = 0, z = 950 }
check(travel.walk(walker, place, nil, clock) == 'walking' and moves[id][1].x == 950, 'a place as the goal, no player: it walks there')
at(walker, { x = 949, y = 0, z = 949 })
check(travel.walk(walker, place, nil, clock) == 'arrived' and not travel.travelling(id), '... and arrives')

-- ---------------------------------------------------------------- another way round, then none
local realPlan = travel.plan
local planned = {}
local other = nil -- the route the finder gives with the barred walk closed
travel.plan = function(from, to, ctx)
    table.insert(planned, { from = from, to = to, ctx = ctx })
    return other or { ok = false, reason = 'noway', from = from }
end

local function round(seconds)
    return
    {
        ok = true, from = { zone = A }, arrivalStretch = 1, seconds = seconds, walkIn = 10, total = seconds + 10, mounted = false,
        arrival = { zone = D, x = 900, y = 0, z = 900, by = 'gate' },
        stretches =
        {
            { mode = 'foot', how = 'move', area = A, toArea = A, from = { x = 0, y = 0, z = 0 }, to = { x = 0, y = 0, z = 400 }, t0 = 0, t1 = seconds },
        },
    }
end

walker = body(16000001, A, 0, 0, 0)
events, moves[id], monster[id] = {}, {}, 'Mamool_Ja_Lurker'
trip = travel.start(id, handRoute(), { to = goal, ctx = { key = 'k', level = 75 }, now = clock, onEvent = onEvent })
travel.step(walker, nil, clock)
other = round(300)
tick(clock + travel.MOB_PATIENCE_S)
travel.step(walker, nil, clock)
local closed = planned[#planned].ctx.closed
check(#seen('detour') == 1 and seen('detour')[1].info.mob == 'Mamool Ja Lurker' and #seen('blocked') == 0,
    'a monster in the way, another route: it takes that one, nobody is asked for help')
check(#closed == 1 and closed[1].zone == A and closed[1].to.x == 100 and planned[#planned].ctx.key == nil and planned[#planned].ctx.level == 75,
    '... planned without the barred walk')
monster[id] = nil
travel.step(walker, nil, clock)
check(trip.res == other and trip.phase == 'away' and moves[id][#moves[id]].z == 400, '... and walks it')
check(walker.effects[xi.effect.SNEAK] ~= nil and #walker.placed == 0, '... Sneak stays on')
monster[id], moving[id] = 'Mamool_Ja_Lurker', false
other = round(90000)
travel.step(walker, nil, clock)
tick(clock + travel.MOB_PATIENCE_S + 5)
travel.step(walker, nil, clock)
check(#seen('detour') == 1 and #seen('blocked') == 1, '... barred again, only a far longer way left: it waits and asks for help')
local asks = #planned
tick(clock + travel.DETOUR_AGAIN_S - 60)
check(#planned == asks, '... and does not look for another way each time')
travel.cancel(id, 'test')
monster[id] = nil

-- ---------------------------------------------------------------- an errand of its own: travel.go, travel.turn
local shop = { zone = D, x = 950, y = 0, z = 950 }
other = round(60)
walker = body(16000001, A, 0, 0, 0)
events, moves[id] = {}, {}
local errand = travel.go(walker, shop, { ctx = { level = 75 }, onEvent = onEvent, giveUp = 120 }, clock)
check(errand.state == 'going' and travel.turn(walker, clock) == 'going' and moves[id][1].z == 400, 'go: on its way, no player needed')
walker.pos = { x = 0, y = 0, z = 400, rot = 0 }
clock = clock + 1
travel.turn(walker, clock)
walker.zone = D
clock = clock + 1
travel.turn(walker, clock)
check(moves[id][#moves[id]].x == 950 and errand.state == 'going', '... in the area of its place it walks there')
walker.pos = { x = 949, y = 0, z = 950, rot = 0 }
clock = clock + 1
check(travel.turn(walker, clock) == nil and errand.state == 'done' and errand.reason == nil and not travel.travelling(id),
    '... there: state done')

-- to a safe place of its area: the nearest by the way there, not as the crow flies
do
    local plan, kept = travel.plan, package.loaded['modules/custom/lua/travel_safe']
    package.loaded['modules/custom/lua/travel_safe'] = { spots = { [D] = { 940, 0, 900, 30, 900, 0, 960, 30, 0, 0, 0, 30 } } }
    local ways = { [940] = 500, [900] = 80, [0] = 900 }
    travel.plan = function(_, to)
        local zone, secs = to.zone, ways[to.x]
        return {
            ok = secs ~= nil, reason = 'none', from = { zone = zone }, arrivalStretch = 0, seconds = 0, walkIn = secs, total = secs, mounted = false,
            arrival = { zone = zone, x = 0, y = 0, z = 0, by = 'start' }, stretches = {},
        }
    end

    walker = body(16000001, D, 900, 0, 900)
    local e = travel.goSafe(walker, { ctx = { level = 75 } }, clock)
    check(e ~= nil and e.state == 'going' and e.to.x == 900 and e.to.z == 960, 'goSafe: to the one with the shortest way')
    travel.cancel(id, 'test')
    -- the shortest way leads through another area: not that one
    local plain = travel.plan
    travel.plan = function(b, to)
        local res = plain(b, to)
        res.stretches = to.x == 900 and { { mode = 'line', toArea = A }, { mode = 'line', toArea = D } } or {}
        return res
    end

    walker = body(16000001, D, 900, 0, 900)
    e = travel.goSafe(walker, { ctx = { level = 75 } }, clock)
    check(e ~= nil and e.to.x == 940, '... never through another area')
    travel.cancel(id, 'test')
    travel.plan = plain
    walker = body(16000001, D, 905, 0, 958)
    check(travel.goSafe(walker, { ctx = {} }, clock) == nil and not travel.travelling(id), '... it stands in one: nothing to do')
    walker = body(16000001, A, 900, 0, 900)
    check(travel.goSafe(walker, { ctx = {} }, clock) == nil, '... an area with no monsters: nothing to do')
    walker, ways = body(16000001, D, 900, 0, 900), {}
    check(travel.goSafe(walker, { ctx = {} }, clock) == nil and not travel.travelling(id), '... no way to any: it stays')
    travel.plan, package.loaded['modules/custom/lua/travel_safe'] = plan, kept
end

local function newErrand(opts)
    walker = body(16000001, D, 900, 0, 900)
    events, moves[id], moving[id] = {}, {}, false
    other =
    {
        ok = true, from = { zone = D }, arrivalStretch = 0, seconds = 0, walkIn = 20, total = 20, mounted = false,
        arrival = { zone = D, x = 900, y = 0, z = 900, by = 'start' }, stretches = {},
    }
    opts = opts or {}
    opts.ctx = { level = 75 }
    local e = travel.go(walker, shop, opts, clock)
    other = opts.other
    return e
end

local function turns(e, seconds)
    local last = nil
    for _ = 1, seconds do
        clock = clock + 1
        last = travel.turn(walker, clock)
        if e.state ~= 'going' then
            return last
        end
    end

    return last
end

errand = newErrand({ giveUp = 120 })
monster[id] = 'Awzdei'
check(turns(errand, 100) == 'waiting' and errand.state == 'going', 'a monster in the only way: waiting')
turns(errand, 200)
check(errand.state == 'failed' and errand.reason == 'monster' and errand.mob == 'Awzdei', '... given up after giveUp: failed, monster, which one')
monster[id] = nil
errand = newErrand({ giveUp = 120 })
pathless[id] = true
turns(errand, 400)
check(errand.state == 'failed' and errand.reason == 'stuck', 'no way there: failed, stuck')
pathless[id] = nil
errand = newErrand()
turns(errand, 2)
check(moving[id], 'an errand is given up on its way:')
travel.cancel(id, 'party')
check(errand.reason == 'party' and not moving[id], '... its body stops')
errand = newErrand()
local first = errand
errand = newErrand()
check(first.state == 'failed' and first.reason == 'replaced' and errand.state == 'going', 'a new errand ends the old one: replaced')
clock = clock + travel.GONE_S + 1
travel.turn(walker, clock)
check(errand.reason == 'gone' and not travel.travelling(id), 'no turn for a long time (it was offline): gone')
errand = newErrand()
travel.sweep(clock + travel.GONE_S)
check(errand.state == 'going' and travel.onErrand(id), 'the sweep leaves an errand with a turn not long ago alone')
travel.sweep(clock + travel.GONE_S + 1)
check(errand.reason == 'gone' and not travel.onErrand(id), 'its bot never gets a turn again: the sweep ends it')
errand = newErrand()
walker.isAlive = function()
    return false
end

walker.getHP = function()
    return 500
end

check(travel.turn(walker, clock) == 'going' and errand.state == 'going' and travel.onErrand(id), 'between two areas (the game calls it dead): it goes on')
walker.getHP = function()
    return 0
end

travel.turn(walker, clock)
check(errand.reason == 'died' and not travel.onErrand(id), 'fallen: died')
errand = newErrand()
moving[id] = true
clock = errand.lateAt - 1
errand.turnAt = clock
travel.turn(walker, clock)
check(errand.state == 'going', 'slow, but in time')
clock = clock + 2
travel.turn(walker, clock)
check(errand.reason == 'late', 'far longer than its route: late')
other = nil
errand = travel.go(walker, shop, { ctx = {} }, clock)
check(errand.state == 'failed' and errand.reason == 'unreachable' and errand.why == 'noway' and not travel.travelling(id), 'no route: failed at once, and why')
errand = newErrand({ other = round(60) })
walker.zone = A
clock = clock + travel.LAND_S
check(travel.turn(walker, clock) == nil and errand.reason == 'taken' and not travel.travelling(id), 'something else took it to another area: its errand ends')
errand = newErrand({ other = round(60) })
walker.zone, errand.area = A, A
for i = 1, travel.LOST_MAX + 1 do
    errand.phase = 'away'
    errand.res.arrivalStretch = -1
    clock = clock + 1
    travel.turn(walker, clock)
end

check(errand.state == 'failed' and errand.reason == 'lost', 'off its route again and again: lost')

-- others are planned first
local plan = BotTravelTo
BotTravelTo = function()
    return 'busy', 0, ''
end

errand = newErrand()
for _ = 1, travel.STUCK_S * 2 do
    clock = clock + 1
    travel.turn(walker, clock)
end

check(errand.state == 'going' and #walker.placed == 0, 'it waits for its turn to be planned: not stuck, not nudged')
BotTravelTo = plan
turns(errand, 2)
check(moving[id], '... and sets off')
travel.cancel(id)
other = nil
travel.plan = realPlan

-- ---------------------------------------------------------------- the generated data: La Theine to Valkurm Dunes
local laTheine, valkurm = 102, 103
local start = { zone = laTheine, x = 774, y = 28, z = -19 }
local selbinaLine = { zone = valkurm, x = 61, y = -3.2, z = -151 }
local ctx = { level = 30, key = 'real' }
walker = body(16000001, laTheine, start.x, start.y, start.z)
events, moves[id] = {}, {}
res = travel.plan(walker, selbinaLine, ctx, clock)
trip = travel.start(id, res, { to = selbinaLine, ctx = ctx, now = clock, onEvent = onEvent })
-- (every move gets there at once)
local function arrive()
    local list = moves[id] or {}
    local last = list[#list]
    if last ~= nil and moving[id] then
        at(walker, last)
    end
end

local turns, zonings = 0, 0
while trip.phase == 'away' and turns < 200 do
    turns = turns + 1
    clock = clock + 1
    local turn = travel.step(walker, nil, clock)
    zonings = zonings + (turn == 'zoning' and 1 or 0)
    arrive()
end

check(trip.phase == 'landing' and walker.zone == valkurm and zonings == 1,
    string.format('the generated route walked to the end: in Valkurm Dunes after %d turns, one zone change', turns))
local legs = seen('leg')
check(#legs == res.arrivalStretch, string.format('... one leg per stretch before the arrival (%d)', #legs))
check(#seen('skip') == 0 and #seen('stuck') == 0, '... no stuck, no skip')

-- the walk in (Valkurm: the arrival to the Selbina line): one move, all the way
you = body(1, valkurm, selbinaLine.x, selbinaLine.y, selbinaLine.z)
moves[id] = {}
check(travel.walk(walker, you, nil, clock) == 'walking' and #moves[id] == 1 and moves[id][1].x == selbinaLine.x, '... the walk in: one move to you')

-- ---------------------------------------------------------------- re-plan from where the body really is
walker = body(16000001, laTheine, start.x, start.y, start.z)
events, moves[id] = {}, {}
travel.forget()
res = travel.plan(walker, selbinaLine, ctx, clock)
trip = travel.start(id, res, { to = selbinaLine, ctx = ctx, now = clock, onEvent = onEvent })
travel.step(walker, nil, clock)
walker.pos = { x = 600, y = 20, z = -100, rot = 0 }
clock = clock + 40
local westRonfaure = 100
local res2 = travel.reroute(walker, { zone = westRonfaure, x = -437, y = -20, z = -219 }, ctx, clock)
check(res2 ~= nil and res2.ok and res2.from.zone == laTheine and res2.from.x == 600 and res2.from.z == -100,
    're-planned from where the body really is (not where its clock says)')
check(trip.startedAt == clock and trip.index == 1 and trip.leg == nil and not moving[id], '... from now, the first stretch, stopped')
check(seen('rerouted')[1] ~= nil, '... event rerouted')
travel.cancel(id, 'test')

-- a body that stopped short with no progress (the server's step check refused a corner): nudged
-- NUDGE_YALMS on toward its next point, at most NUDGE_MAX times; then stuck as before
local OWN_Y = 7 -- (its own height, away from its points' 0: a point on a ledge)
walker = body(16000001, A, 0, OWN_Y, 0)
events, moves[id] = {}, {}
walks = 'refuse'
res = handRoute()
trip = travel.start(id, res, { to = goal, now = clock, onEvent = onEvent })
travel.step(walker, nil, clock)
local legAt2 = clock
tick(legAt2 + travel.NUDGE_S)
travel.step(walker, nil, clock)
check(#seen('nudge') == 1 and math.abs(walker.pos.x - travel.NUDGE_YALMS) < 0.01 and trip.index == 1,
    'stopped short, no progress for NUDGE_S: nudged NUDGE_YALMS on toward its point')
check(math.abs(walker.pos.y - OWN_Y) < 0.01, '... at its own height, not its point\'s (a point on a ledge put it in the air)')
for _ = 2, travel.NUDGE_MAX + 2 do
    moving[id] = false
    tick(clock + travel.NUDGE_S + 1)
    travel.step(walker, nil, clock)
end

check(#seen('nudge') == travel.NUDGE_MAX, string.format('... at most NUDGE_MAX times (%d)', #seen('nudge')))
tick(clock + travel.STUCK_S + 1)
travel.step(walker, nil, clock)
check(#seen('stuck') == 1, '... then stuck as before')
travel.cancel(id, 'test')

-- at the foot of what no player climbs: never put on past it
steep[id] = true
walker = body(16000001, A, 0, OWN_Y, 0)
events, moves[id] = {}, {}
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
for _ = 1, travel.STUCK_S * 2 do
    tick(clock + 1)
    travel.step(walker, nil, clock)
end

check(#walker.placed == 0 and #seen('nudge') == 0, 'at the foot of a cliff: not nudged up it')
check(#seen('stuck') > 0, '... but stuck, so another way is looked for')
steep[id] = nil
travel.cancel(id, 'test')

-- nudged off the edge of the walking map, where no plan starts: set on its ground point
for _, case in ipairs({ { off = 1.5, back = true }, { off = 0.5, back = false } }) do
    walker = body(16000001, A, 0, OWN_Y, 0)
    events, moves[id], moving[id] = {}, {}, false
    navGround = function(p)
        return { x = p.x - case.off, y = p.y, z = p.z }
    end

    trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
    travel.step(walker, nil, clock)
    tick(clock + travel.NUDGE_S)
    travel.step(walker, nil, clock)
    local want = travel.NUDGE_YALMS - (case.back and case.off or 0)
    check(#seen('nudge') == 1 and math.abs(walker.pos.x - want) < 0.01 and walker.pos.y == OWN_Y,
        string.format('nudged %.1f yalms off the walking map: %s (x %.2f)', case.off, case.back and 'back on its ground' or 'left there', walker.pos.x))
    travel.cancel(id, 'test')
end

navGround = nil
walks = 'on'

-- hurt on its way: it sits down where it is, gets up well, or at once when attacked; not again at once
walker = body(16000001, A, 0, OWN_Y, 0)
local sits = {}
function BotHeal(_, on)
    sits[#sits + 1] = on
end

events, moves[id], moving[id] = {}, {}, false
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
travel.step(walker, nil, clock)
walker.hpp = travel.REST_BELOW - 1
clock = clock + 1
check(travel.step(walker, nil, clock) == 'walking' and sits[1] == true and not moving[id], 'hurt on its way: it stops and rests')
clock = clock + 30
local asked = #moves[id]
travel.step(walker, nil, clock)
check(#sits == 2 and sits[2] == true and #moves[id] == asked and #seen('stuck') == 0, '... still resting: not walking, not stuck')
walker.hpp = travel.REST_UNTIL
clock = clock + 1
travel.step(walker, nil, clock)
check(sits[3] == false and moving[id], '... well: up and on')
walker.hpp = 50
clock = clock + 1
travel.step(walker, nil, clock)
check(#sits == 3, '... not down again at once')
clock = clock + travel.REST_AGAIN_S
travel.step(walker, nil, clock)
check(sits[4] == true, '... later it is')
travel.step(walker, true, clock + 1)
check(sits[5] == false, '... attacked: up at once')
travel.cancel(id, 'test')

-- hurt where nothing would notice it (a town, or riding): it goes on, and is in plain sight there
sits = {}
walker = body(id, 243, 0, OWN_Y, 0)
walker.hpp = 50
local town = handRoute()
town.stretches[1].area = 243
trip = travel.start(id, town, { to = goal, now = clock })
check(travel.step(walker, nil, clock) == 'walking' and #sits == 0, 'hurt in a town: no rest')
check(next(walker.effects) == nil, '... no Sneak or Invisible in a town')
walker = body(id, A, 0, OWN_Y, 0)
walker.hpp = 50
town.stretches[1].area, town.stretches[1].mode = A, 'ride'
trip = travel.start(id, town, { to = goal, now = clock })
travel.step(walker, nil, clock)
check(sits[1] ~= true and walker.effects[xi.effect.MOUNTED] ~= nil, 'hurt on a riding stretch: it rides on')
check(walker.effects[xi.effect.INVISIBLE] == nil, '... in plain sight')
trip.res.stretches[1].mode = 'line'
travel.step(walker, nil, clock)
check(sits[1] ~= true and walker.effects[xi.effect.MOUNTED] ~= nil, '... and over the zone line')
trip.res.stretches[1].mode = 'foot'
walker.hpp = 100
travel.step(walker, nil, clock) -- (gets off)
travel.step(walker, nil, clock)
check(walker.effects[xi.effect.INVISIBLE] ~= nil, 'on foot where monsters are: under Invisible')
walker.zone, trip.res.stretches[1].area = 243, 243
travel.step(walker, nil, clock)
check(walker.effects[xi.effect.INVISIBLE] == nil and walker.effects[xi.effect.SNEAK] == nil, '... into a town: off')
travel.cancel(id, 'test')

-- an errand never takes over a trip to its player
trip = travel.start(id, handRoute(), { to = goal, now = clock, onEvent = onEvent })
local refused = travel.go(walker, goal, { ctx = {} }, clock)
check(refused.state == 'failed' and refused.reason == 'busy' and travel.get(id) == trip, 'travel.go: its trip to its player goes on')
travel.cancel(id, 'test')

-- the warp scroll: from Pashhow to a player in Bastok Mines; it stops, uses it, and is placed at its Home Point
travel.plan = realPlan
local pashhow, markets, mines = 109, 235, 234
homes[id] = { markets, -330, -15, -77, 1 }
walker = body(id, pashhow, -112, 24.5, -170)
moving[id] = true
local way = travel.plan(walker, { zone = mines }, { level = 30 }, clock)
trip = travel.start(id, way, { to = { zone = mines }, now = clock })
check(way.ok and way.stretches[1].how == 'scroll', 'to Bastok Mines from Pashhow: the warp scroll first')
check(travel.step(walker, nil, clock) == 'walking' and not moving[id], '... it stands still to use it')
travel.step(walker, true, clock + 14)
travel.step(walker, true, clock + 16)
check(walker:getZoneID() == pashhow, '... attacked: not away in a fight')
check(travel.step(walker, nil, clock + 17) == 'walking' and walker:getZoneID() == pashhow, '... after it: the scroll again from the start')
check(travel.step(walker, nil, clock + 31) == 'zoning' and walker:getZoneID() == markets, '... and it is at its Home Point')
travel.cancel(id, 'test')
homes[id] = { 0, 0, 0, 0, 2 }
check(travel.homeOf(id).zone == 241, 'no Home Point set: the crystal of its nation')

realPrint(string.format('test_real_travel: %d passed, %d failed', passed, failed))
