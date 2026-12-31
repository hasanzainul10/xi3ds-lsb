-- Realistic travel: the bot travel layer (bot_travel.lua) on the generated data. A trip from La Theine Plateau to the Selbina
-- line of Valkurm Dunes: the route cache and the searches a second, re-routing from where the body stands, a refused route
-- as a blocked trip, the walk in with Sneak and Invisible that do not fade and the chocobo of a riding route, the hold, a walk
-- that is stuck (no progress, no path) waiting where it is with words for where, its end when the goal comes near, and a
-- cancel. A fixed clock, stand-ins for the game; no server. (The way there: test_real_travel.lua)
--   luajit test_bot_travel.lua <server root>
local root = assert(arg[1], 'usage: test_bot_travel.lua <server root>')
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

local moves = {} -- [id] = { { x, y, z }, ... } asked with BotTravelTo
local moving = {}
local pathless = {}
function BotTravelTo(id, x, y, z)
    moves[id] = moves[id] or {}
    table.insert(moves[id], { x = x, y = y, z = z })
    moving[id] = not pathless[id]
    return pathless[id] and 'none' or 'moving', 100, ''
end

-- (Al'Taieu: no route here begins with the warp scroll)
function BotHome(id)
    return 33, 569, 0, 410, 1
end

-- (bots.cpp nationHome)
local nationHomes = { [0] = { 232, -66.077, -4, -104.948 }, [1] = { 234, 39, 0, -43 }, [2] = { 241, 9, -2, 0 } }
function BotNationHome(nation)
    return unpack(nationHomes[nation])
end

function BotIsMoving(id)
    return moving[id] == true
end

function VanadielTime()
    return clock - 1009810800
end

function BotHeal()
    return true
end

function BotStop(id)
    moving[id] = false
end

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

    function e:isEngaged()
        return false
    end

    function e:getHPP()
        return 100
    end

    function e:getPos()
        return { x = self.pos.x, y = self.pos.y, z = self.pos.z, rot = self.pos.rot }
    end

    function e:setPos(px, py, pz, rot, zoneId)
        self.pos = { x = px, y = py, z = pz, rot = rot or 0 }
        self.zone = zoneId or self.zone
        table.insert(self.placed, { x = px, y = py, z = pz, zone = self.zone })
    end

    function e:checkDistance(other)
        local o = other:getPos()
        local dx, dy, dz = o.x - self.pos.x, o.y - self.pos.y, o.z - self.pos.z
        return math.sqrt(dx * dx + dy * dy + dz * dz)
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
check(xi.botTravel == travel, 'bot_travel.lua is xi.botTravel')

local laTheine, valkurm, selbinaLine = 102, 103, { zone = 103, x = 61, y = -3.2, z = -151 }
local start = { zone = laTheine, x = 774, y = 28, z = -19 }
local ctx = { level = 30, key = 'test' }

-- ---------------------------------------------------------------- planning
local res = travel.plan(start, selbinaLine, ctx, clock)
check(res.ok and res.arrival.zone == valkurm and res.arrivalStretch == 2, 'a route: La Theine, the zone line, the walk in')
check(res.from.zone == laTheine, '... it knows where it starts')
check(travel.plan(start, selbinaLine, ctx, clock) == res, 'the same trip again: the kept route')
check(travel.plan({ zone = laTheine, x = 773, y = 28, z = -18 }, selbinaLine, ctx, clock) == res,
    '... a start a yalm away: the same kept route')
check(travel.plan(start, selbinaLine, ctx, clock + travel.CACHE_S) ~= res, '... after CACHE_S: planned again')
check(travel.plan(start, selbinaLine, { level = 30 }, clock) ~= travel.plan(start, selbinaLine, { level = 30 }, clock),
    'a ctx without a key: never kept')
local walker = body(1, laTheine, start.x, start.y, start.z)
check(travel.plan(walker, selbinaLine, ctx, clock).from.zone == laTheine, 'a body as the start: read where it stands')
travel.forget()
res = travel.plan(start, selbinaLine, ctx, clock)

-- ---------------------------------------------------------------- a trip
local events = {}
local function onEvent(trip, event, info)
    table.insert(events, { event = event, info = info, trip = trip })
end

local trip = travel.start(1, res, { to = selbinaLine, ctx = ctx, now = clock, onEvent = onEvent, data = { who = 'test' } })
check(travel.travelling(1) and travel.get(1) == trip and trip.phase == 'away', 'a trip starts away')
check(not travel.travelling(2), 'another body has none')
check(travel.arrivalAt(trip) == clock + math.ceil(res.seconds), 'it comes into Valkurm after the route\'s time')

-- the searches of one second
clock = clock + 1
check(travel.ready(clock), 'a new second: a bot may look for its way')
for k = 1, travel.SEARCHES_PER_S do
    travel.plan({ zone = laTheine, x = 774 - k * 20, y = 28, z = -19 }, selbinaLine, ctx, clock)
end

check(not travel.ready(clock) and travel.ready(clock + 1), string.format('... after %d searches: not before the next one', travel.SEARCHES_PER_S))
travel.plan({ zone = laTheine, x = 754, y = 28, z = -19 }, selbinaLine, ctx, clock + 1)
check(travel.ready(clock + 1), '... a kept route is no search')

-- ---------------------------------------------------------------- re-route
events = {}
local before = travel.arrivalAt(trip)
walker.pos.x = 600
clock = clock + 100
local newGoal = { zone = laTheine, x = 160, y = 32, z = -764 }
ctx.now = 5
local res2 = travel.reroute(walker, newGoal, nil, clock)
check(res2.ok and trip.to == newGoal and trip.phase == 'landing' and trip.startedAt == clock, 'the goal moved to its own area: a new route, walked in at once')
check(ctx.now == VanadielTime(), '... with the time of the ships now')
check(events[1].event == 'rerouted' and events[1].info.before == before and events[1].info.after == travel.arrivalAt(trip),
    '... event rerouted with the old and the new arrival')
check(res2.from.zone == laTheine and res2.from.x == 600, '... from where the body stands')
events = {}
local refused = travel.reroute(walker, { zone = route.zoneId('balgas_dais') }, nil, clock)
check(not refused.ok and refused.reason == 'battlefield' and trip.phase == 'blocked' and trip.res == nil,
    'to a battlefield: refused, a blocked trip')
check(events[1].event == 'blocked' and events[1].info.res == refused and travel.arrivalAt(trip) == nil,
    '... event blocked with the answer, no arrival')
check(not travel.waiting(trip), '... it has no way, so it does not wait on it')
local res3 = travel.reroute(walker, selbinaLine, ctx, clock)
check(res3.ok and trip.phase == 'away' and trip.res == res3, 'the goal reachable again: on its way from where it waited')
check(travel.reroute(body(4, laTheine, 0, 0, 0), selbinaLine, ctx, clock) == nil, 'a body with no trip: nothing')
local refusedStart = travel.start(3, refused, { now = clock })
check(refusedStart.phase == 'blocked' and travel.travelling(3), 'a refused route starts a blocked trip')
travel.cancel(3, 'test')

-- ---------------------------------------------------------------- landing and the walk in
travel.forget()
res = travel.plan(start, selbinaLine, ctx, clock)
events = {}
trip = travel.start(1, res, { to = selbinaLine, ctx = ctx, now = clock, onEvent = onEvent })
-- its way there is over: it stands at the arrival
local function arriveAt(t, who)
    who:setPos(t.res.arrival.x, t.res.arrival.y, t.res.arrival.z, 0, t.res.arrival.zone)
    t.index, t.phase, t.landAt = t.res.arrivalStretch + 1, 'landing', clock
end

walker = body(1, laTheine, start.x, start.y, start.z)
local player = body(100, valkurm, selbinaLine.x, selbinaLine.y, selbinaLine.z)
check(travel.walk(walker, player, nil, clock) == nil, 'on its way there: no walk in yet')
arriveAt(trip, walker)
check(travel.walk(walker, player, nil, clock) == 'walking', 'first turn: walking')
local lasts = math.ceil(res.walkIn * 2) + travel.CLOAK_SLACK_S
check(walker.effects[xi.effect.SNEAK].duration == lasts and walker.effects[xi.effect.INVISIBLE].duration == lasts,
    string.format('... under Sneak and Invisible lasting twice the walk in and more (%d s): they do not fade', lasts))
check(walker.effects[xi.effect.MOUNTED] == nil, '... on foot (the route walks)')
check(#moves[1] == 1 and moves[1][1].x == player.pos.x, '... one move, all the way to the player')
clock = clock + 1
check(travel.walk(walker, player, nil, clock) == 'walking' and #moves[1] == 1, 'still moving: nothing asked again')
check(travel.walk(walker, player, true, clock) == 'hold' and not moving[1], 'held (a fight): it stops')
walker.effects[xi.effect.INVISIBLE] = nil -- (the fight took it off)
clock = clock + 100
check(travel.walk(walker, player, nil, clock) == 'walking', '... a long hold is not "stuck": walking again')
check(walker.effects[xi.effect.INVISIBLE] ~= nil, '... Invisible put on again after the hold')
local far = walker:checkDistance(player)
local asked = #moves[1]
player.pos = { x = player.pos.x + far * travel.REISSUE_PART * 0.5, y = player.pos.y, z = player.pos.z, rot = 0 }
clock = clock + travel.REISSUE_S
travel.walk(walker, player, nil, clock)
check(#moves[1] == asked, 'the player moved a little, far off: nothing asked again yet')
player.pos = { x = player.pos.x + far * travel.REISSUE_PART * 2, y = player.pos.y, z = player.pos.z, rot = 0 }
travel.walk(walker, player, nil, clock)
check(moves[1][#moves[1]].x == player.pos.x, 'the player moved on: to the player')
walker.pos = { x = player.pos.x - 10, y = player.pos.y, z = player.pos.z, rot = 0 }
player.pos = { x = player.pos.x + 5, y = player.pos.y, z = player.pos.z, rot = 0 }
local n = #moves[1]
travel.walk(walker, player, nil, clock)
check(#moves[1] == n, 'near by it is asked again at most every REISSUE_S')
clock = clock + travel.REISSUE_S
travel.walk(walker, player, nil, clock)
check(#moves[1] == n + 1 and moves[1][#moves[1]].x == player.pos.x, 'the player moved again: the walk is asked again')
walker.pos = { x = player.pos.x + 2, y = player.pos.y, z = player.pos.z, rot = 0 }
check(travel.walk(walker, player, nil, clock) == 'arrived', 'within 3 yalms: arrived')
check(not travel.travelling(1) and events[#events].event == 'arrived', '... event arrived, no trip left')
check(walker.effects[xi.effect.SNEAK] == nil and walker.effects[xi.effect.INVISIBLE] == nil, '... Sneak and Invisible off')

-- a riding route: the chocobo for the walk in, off on arrival; Sneak the body had of its own stays
local rideCtx = { level = 30, mounts = true, key = 'ride' }
local rideRes = travel.plan(start, selbinaLine, rideCtx, clock)
check(rideRes.ok and rideRes.mounted, 'with mounts on the route rides the walk in')
walker = body(1, laTheine, start.x, start.y, start.z)
walker.effects[xi.effect.SNEAK] = { own = true }
trip = travel.start(1, rideRes, { to = selbinaLine, now = clock, onEvent = onEvent })
arriveAt(trip, walker)
travel.walk(walker, player, nil, clock)
check(walker.effects[xi.effect.MOUNTED].power == xi.mount.CHOCOBO, 'it rides in on a chocobo')
check(walker.effects[xi.effect.SNEAK].own, '... its own Sneak is kept as it is')
travel.cancel(1, 'dismissed')
check(walker.effects[xi.effect.MOUNTED] == nil and walker.effects[xi.effect.INVISIBLE] == nil, 'cancelled: off the chocobo')
check(walker.effects[xi.effect.SNEAK] ~= nil, '... its own Sneak stays')
check(events[#events].event == 'cancelled' and events[#events].info.why == 'dismissed', '... event cancelled, with why')

-- ---------------------------------------------------------------- stuck
walker = body(1, laTheine, start.x, start.y, start.z)
events = {}
trip = travel.start(1, res, { to = selbinaLine, now = clock, onEvent = onEvent })
arriveAt(trip, walker)
travel.walk(walker, player, nil, clock)
local t0 = clock
clock = clock + travel.STUCK_S - 1
check(travel.walk(walker, player, nil, clock) == 'walking', 'no progress for less than STUCK_S: walking')
clock = t0 + travel.STUCK_S
check(travel.walk(walker, player, nil, clock) == 'hold' and travel.waiting(trip), 'no progress for STUCK_S: it waits')
local stuckEvent = events[#events]
check(stuckEvent.event == 'blocked' and stuckEvent.info.why == 'no progress', '... event blocked: no progress')
check(stuckEvent.info.words == 'in Valkurm Dunes near the way to La Theine Plateau', '... words for where it waits')
check(stuckEvent.info.away ~= nil and stuckEvent.info.away > 100, '... how far from you')
check(walker.placed[#walker.placed].zone == valkurm and #walker.placed == 1, '... never put beside you')
clock = clock + travel.RETRY_S - 1
check(travel.walk(walker, player, nil, clock) == 'hold', 'it keeps waiting')
clock = clock + 1
check(travel.walk(walker, player, nil, clock) == 'walking' and not travel.waiting(trip), 'after RETRY_S: it tries again')
local told = #events
clock = clock + travel.STUCK_S
check(travel.walk(walker, player, nil, clock) == 'hold' and events[told + 1].event == 'stuck' and events[told + 2] == nil, '... stuck again: waits, you are not told twice')
walker.pos = { x = player.pos.x + 8, y = player.pos.y, z = player.pos.z, rot = 0 }
check(travel.walk(walker, player, nil, clock) == 'arrived', 'you came within NEAR_YALMS: its trip ends')
check(walker.effects[xi.effect.SNEAK] == nil, '... Sneak off')

walker = body(1, laTheine, start.x, start.y, start.z)
events = {}
trip = travel.start(1, res, { to = selbinaLine, now = clock, onEvent = onEvent })
arriveAt(trip, walker)
pathless[1] = true
local result = nil
for _ = 1, travel.MOVE_FAILS do
    clock = clock + travel.REISSUE_S
    result = travel.walk(walker, player, nil, clock)
end

check(result == 'hold' and travel.waiting(trip) and events[#events].info.why == 'no path',
    'no way there MOVE_FAILS times: it waits (no path)')
pathless[1] = nil
travel.cancel(1)

-- a goal walking away is followed, not "stuck"
walker = body(1, laTheine, start.x, start.y, start.z)
events = {}
trip = travel.start(1, res, { to = selbinaLine, now = clock, onEvent = onEvent })
arriveAt(trip, walker)
travel.walk(walker, player, nil, clock)
trip.walkState.i = #trip.walkState.points + 1
local result2 = nil
for _ = 1, 3 * travel.STUCK_S do
    clock = clock + 1
    player.pos = { x = player.pos.x + 4, y = player.pos.y, z = player.pos.z, rot = 0 }
    walker.pos = { x = walker.pos.x + 4, y = walker.pos.y, z = walker.pos.z, rot = 0 }
    result2 = travel.walk(walker, player, nil, clock)
end

check(result2 == 'walking' and #events == 1 and events[1].event == 'landing', 'the player walks away as fast as it follows: walking, never "stuck"')
travel.cancel(1)

-- a landing that never arrives: planned again
walker = body(1, laTheine, start.x, start.y, start.z)
trip = travel.start(1, res, { to = selbinaLine, now = clock })
arriveAt(trip, walker)
walker.zone = laTheine
check(travel.walk(walker, player, nil, clock + travel.LAND_S - 1) == 'walking', 'a landing under way: walking')
check(travel.walk(walker, player, nil, clock + travel.LAND_S) == nil and trip.phase == 'away',
    'a landing that never got there in LAND_S: away again, to be planned from where it stands')
travel.cancel(1)

-- a Home Point in a Spire: the server moves it to the nation's city at the next log in
local homeWas = BotHome
BotHome = function()
    return 17, 0, 0, 0, 2
end

check(travel.homeOf(1).zone == 241 and travel.homeOf(1).x == 9, 'a Home Point in a Spire counts as the crystal of its nation')

-- a new character's Home Point is the spot where it first stood: the scroll goes to a crystal
local saved, homeSet = {}, nil
BotHome = function()
    return unpack(saved)
end

function BotSetHome(id, zone, x, y, z)
    homeSet = { id = id, zone = zone, x = x, z = z }
    saved = { zone, x, y, z, saved[5] }
end

local function homeIs(where, zone, x, what)
    saved = where
    local home = travel.homeOf(1)
    check(home.zone == zone and home.x == x, string.format('%s (%d, %.1f)', what, home.zone, home.x))
end

homeIs({ 33, 583.9, -0.1, 386.9, 1 }, 234, 39, 'first stood in Al\'Taieu, 27 yalms from a crystal: its nation\'s')
homeIs({ 103, 0, 0, 0, 0 }, 232, -66.077, 'in a field: its nation\'s')
homeIs({ 235, -317.9, -12, -67.7, 1 }, 235, -328, 'in its own city: the nearest crystal of that area')
homeIs({ 235, -317.9, -12, -67.7, 2 }, 241, 9, 'in another nation\'s city: its own nation\'s')
homeIs({ 248, 34, -11, 38, 1 }, 248, 34, 'set at a crystal, wherever it is: left as it is')
travel.settleHome(1)
check(homeSet == nil, 'set at a crystal: nothing to move')
saved = { 234, -45, 0, 25, 1 }
travel.settleHome(1)
check(homeSet == nil, '... looked at once')
travel.settleHome(2)
check(homeSet ~= nil and homeSet.id == 2 and homeSet.zone == 234 and homeSet.x == 39, 'where a new adventurer starts: moved to the crystal')
homeSet = nil
travel.settleHome(2)
check(homeSet == nil and travel.homeOf(2).x == 39, '... and it stays there')
BotSetHome = nil
BotHome = homeWas
check(travel.homeOf(1).zone == 33 and travel.homeOf(1).x == 569, '... any other as it is')

-- the spot words
check(travel.spotWords(valkurm, { x = 140, y = -7, z = 96 }) == 'in Valkurm Dunes near the Survival Guide',
    'spot words: the Survival Guide')
check(travel.spotWords(valkurm, { x = 61, y = -3, z = -150 }) == 'in Valkurm Dunes near the way to Selbina',
    'spot words: a zone line')

realPrint(string.format('test_bot_travel: %d passed, %d failed', passed, failed))
