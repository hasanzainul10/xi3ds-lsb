-----------------------------------
-- Realistic travel: the bot travel layer
--
-- One body's journey, made for real, on top of the route finder (travel_route.lua). It knows nothing of parties: a caller
-- plans a route, starts a trip, gives it its turns and decides what the events mean. travel_party.lua (members on their way
-- to a player) is the first caller; a bot's own errands (travel.go, below) the second.
--   travel.plan(from, to, ctx, now)  -> the route finder's result (cached): from a body or { zone, x, y, z }, to
--                                     { zone, x, y, z }, ctx as travel_route.lua's header (travel_ctx.lua for a player)
--   travel.ready(now)                may a bot's own turn plan now: a search costs some milliseconds, and a whole alliance
--                                     asks at once. A player's own call does not ask
--   travel.start(id, res, opts)      -> the trip of body `id`. opts: { to, ctx, now, onEvent = function(trip, event,
--                                     info), data (the caller's) }. A refused res (ok false) starts a blocked trip.
--   travel.get(id), travel.travelling(id)   the trip, and whether body `id` has one (cheap, for the pulls to the leader)
--   travel.arrivalAt(trip)           the route's estimate of when it comes into the destination's area (os seconds), nil when
--                                     blocked; travel.remaining(trip, now): the seconds left to it
--   travel.aboard(trip, now)         is it on a ship that has left (a new plan waits for its landing)
--   travel.reroute(bot, to, ctx, now)  plans again from where it stands: event 'rerouted' { before, after } or 'blocked' { res }
--   travel.step(bot, hold, now)      one turn of the way to the destination's area -> 'walking' (on its way), 'zoning' (placed
--                                     into another area now: its brain starts again there), 'hold' (hold: a fight, it stops; or
--                                     it waits, stuck), 'landing' (the walk in takes over), 'lost' (it is not where its route
--                                     goes: plan again, travel.reroute) or nil (not on its way)
--   travel.walk(bot, goal, hold, now)  one turn of the walk in, to an entity (followed) or a place: -> 'walking', 'hold' or
--                                     'arrived' (event 'arrived'); nil when it has no walk in
--   travel.waiting(trip)             is it stuck and waits where it is
--   travel.cancel(id, why)           ends the trip (event 'cancelled')
-- trip.phase: 'away' (travel.step), 'landing' and 'walk' (travel.walk), 'blocked' (no route).
--
-- The way
--   * A foot or ride stretch is one BotTravelTo to its end, asked again only when the body has stopped short. The server's
--     travel planner (travel_plan.h) finds the way inside an area, down ledges as a player drops, over what the walking map has
--     wrong (travel_links.lua), and says so when there is none.
--   * Zone lines, scenes, warps, rentals, mechanisms and doors: it waits their time at the spot, then is placed across. A warp
--     puts it down off its chocobo. A ship: it waits at the dock until the voyage's end and is then placed at the arriving
--     dock; one that got to the dock after the planned departure plans again from there ('lost').
--   * On foot in an area with monsters it is under Sneak and Invisible, on a riding stretch it has a chocobo: put on again when
--     missing, and off where they are not needed (a town: players see it) and with the trip. Only what the trip put on.
--   * Stuck (no progress, or no way): another route; none: it waits where it is (event 'blocked' once, with words for where)
--     and tries again after a while. It is never placed further on, nor beside its goal. A waiting one's trip ends once the
--     goal comes within travel.NEAR_YALMS.
-- Monsters: the server's planner leads it round every monster that would notice it through Sneak and Invisible, and looks ahead
-- for those that move. Where one stands in the only way, the body goes to a calm place before it and waits. It asks again every
-- travel.MOB_ASK_S, looks for another route (event 'detour', at most travel.DETOURS a trip, none more than
-- travel.DETOUR_LONGER_S longer), and after travel.MOB_PATIENCE_S tells its player which monster it is (event 'blocked', why
-- 'monster', mob = its name). It comes on by itself when the way is clear (event 'clear').
-- Events for the record only: 'leg' and 'legdone' (a stretch), 'area', 'stuck', 'nudge', 'landing' (it comes into the
-- destination's area).
--
-- A bot's own errands, any bot to any place, with no player waiting:
--   trip = travel.go(bot, place, opts)  sets off. place: { zone, x, y, z }. opts: ctx (access; nil: the bot's own keys,
--                                       missions and warps), rot (facing there), giveUp (seconds it may wait in one
--                                       place, default GIVE_UP_S), onEvent, data
--   travel.turn(bot, now)               one turn of it, from the bot's brain: -> 'going', 'zoning' (it changes area: the
--                                       turn ends), 'waiting', 'fight' (attacked: the caller fights, the trip waits), or nil
--                                       (no trip of its own, or it just ended)
--   trip.state                          'going', 'done' or 'failed', kept on the table when it is over, and trip.reason:
--                                       'unreachable' (trip.why: the route finder's answer), 'monster' (trip.mob), 'stuck',
--                                       'lost', 'died', 'late' (far longer than its route), 'gone' (no turn for GONE_S:
--                                       it was offline), 'busy', 'replaced', 'cancelled'
--   Every trip ends: a caller that looks at trip.state never waits for good.
--   travel.goSafe(bot, opts, now)       to the nearest place of its area where no monster lives near (travel_safe.lua), as
--                                       travel.go: -> its trip, or nil: it stands in one, or there is no way to any
-----------------------------------
local route = require('modules/custom/lua/travel_route')

local travel = {}

travel.ARRIVE_YALMS = 3    -- the walk ends this close to the goal (it gets off beside you)
travel.POINT_YALMS  = 3    -- a waypoint is reached this close
travel.STUCK_S      = 12   -- seconds with no progress before it is stuck
travel.NEAR_YALMS   = 10   -- a stuck member's trip ends once its goal comes this close (you went and got it)
travel.MOVE_FAILS   = 3    -- BotMoveTo finding no path this many times in a row: stuck
travel.REISSUE      = 3    -- yalms the goal may move before the walk to it is planned again ...
travel.REISSUE_PART = 0.15 -- ... or this part of the yalms left
travel.CACHE_S      = 60   -- seconds a planned route is kept
travel.CACHE_MAX    = 256  -- routes kept at most
travel.SEARCHES_PER_S = 2   -- routes bots' own turns look for in one second (travel.ready)
travel.KEEP_S       = 4 * 3600 -- a trip older than this is dropped at the next start
travel.CLOAK        = { 'SNEAK', 'INVISIBLE' } -- (xi.effect names) on foot where monsters are
travel.CLOAK_SLACK_S = 300 -- seconds Sneak, Invisible and the chocobo last beyond twice the estimate of what is left
travel.RETRY_S      = 30   -- seconds a stuck one waits before it tries again (once told, the player is not told again)
travel.LAND_S       = 30   -- seconds a landing may take to reach the destination's area before it is planned again
travel.REISSUE_S    = 2    -- seconds between two moves asked for one point (a path that stopped short)
travel.ZONE_WAIT_S  = 20   -- seconds a placement into another area may take before it is planned again from where it is
travel.GAP_S        = 3    -- seconds without a turn after which the time with no progress starts again
travel.MOB_ASK_S    = 5    -- seconds between two looks at a way a monster blocks
travel.MOB_PATIENCE_S = 30 -- seconds it waits for the monster to move on before it tells its player
travel.DETOURS      = 3    -- other routes tried on one trip
travel.DETOUR_LONGER_S = 1200 -- another route may take this much longer
travel.DETOUR_AGAIN_S = 300 -- seconds after which one is looked for again when there was none
travel.SHUT_S       = 600  -- seconds a barred walk stays out of its routes
-- hurt: below this part of its HP some monsters notice it whatever it wears, and it would never get better
-- on the way. With nothing after it, it sits down first
travel.REST_BELOW   = 75
travel.REST_UNTIL   = 95
travel.REST_MAX_S   = 180
travel.REST_AGAIN_S = 60   -- seconds on its way before it may sit down again
travel.REST_FAR     = 60   -- yalms: nearer to its player (not to a place to wait at) it goes on, and rests beside it
-- (a bot's own errands)
travel.GIVE_UP_S    = 600
travel.SAFE_HERE    = 10   -- yalms from a safe place that are as safe as it
travel.SAFE_TRIES   = 4    -- safe places, nearest first, a way is looked for to
travel.LATE_TIMES   = 3    -- a trip that takes this many times its route's estimate, and LATE_S more, is given up
travel.LATE_S       = 1800
travel.GONE_S       = 600
travel.LOST_MAX     = 3    -- planned again this many times within LOST_S for being off its route: given up
travel.LOST_S       = 120
travel.HOME_YALMS   = 10   -- a Home Point this close to a crystal was set at it
travel.LEVEL_YALMS  = 6    -- a point is reached on its own floor: at most this far above or below (Castle Oztroja: right under the goal)
travel.LOOPS_MAX    = 5    -- moves asked from a standstill with the way no shorter: no progress
-- a body that has stopped (not moving) with no progress for NUDGE_S is placed NUDGE_YALMS on
-- toward its point (on the walking map), at most NUDGE_MAX times a stretch or walk in, before it counts as stuck
travel.NUDGE_S      = 5
travel.NUDGE_YALMS  = 2
travel.PLAN_OFF     = 0.75 -- how far off the walking map's ground a plan may start (the planner's own limit)
travel.NUDGE_MAX    = 10

local trips = {}
local cache = { n = 0, items = {} }
local searched = { at = 0, n = 0 } -- the routes looked for this second (travel.ready)
local spots = nil -- [zone] = { route points }, for the words of where a body waits

local function clock(now)
    if now ~= nil then
        return now
    end

    return GetSystemTime()
end

local function posOf(entity)
    local ok, pos = pcall(entity.getPos, entity)
    return ok and pos or nil
end

local function flat(a, b)
    local dx, dz = a.x - b.x, a.z - b.z
    return math.sqrt(dx * dx + dz * dz)
end

-- the event to the caller; its errors never stop the trip
local function emit(trip, event, info)
    if type(trip.onEvent) ~= 'function' then
        return
    end

    local ok, err = pcall(trip.onEvent, trip, event, info or {})
    if not ok then
        print(string.format('[bot_travel] %s event: %s', event, tostring(err)))
    end
end

-- the first and the last area of a nation's city (xi.nation)
travel.NATION_CITIES =
{
    [0] = { first = xi.zone.SOUTHERN_SAN_DORIA, last = xi.zone.CHATEAU_DORAGUILLE },
    [1] = { first = xi.zone.BASTOK_MINES, last = xi.zone.METALWORKS },
    [2] = { first = xi.zone.WINDURST_WATERS, last = xi.zone.HEAVENS_TOWER },
}

-- the crystal that is the Home Point of a bot of this nation that set none (bots.cpp nationHome)
function travel.nationHome(nation)
    local zone, x, y, z = BotNationHome(nation)
    return { zone = zone, x = x, y = y, z = z }
end

-- where a bot's warp scroll takes it, logged in or not: the crystal its Home Point was set at. The server gives a new character the
-- spot where it first stood, which is seldom one: then the nearest crystal of that area in its nation's city, else its nation's
function travel.homeOf(id)
    local zone, x, y, z, nation = BotHome(id)
    local home = { zone = zone, x = x, y = y, z = z }
    if route.nearPoint(zone, home, travel.HOME_YALMS, 'hp') then
        return home
    end

    local city = travel.NATION_CITIES[nation] or travel.NATION_CITIES[0]
    return zone >= city.first and zone <= city.last and route.nearestCrystal(zone, home) or travel.nationHome(nation)
end

local settled = {} -- [bot id] = true: looked at since the server started

-- a member's Home Point moved to the crystal its scroll takes it to (homeOf), so that a fall brings it there too
function travel.settleHome(id)
    if settled[id] then
        return
    end

    settled[id] = true
    local home, zone, x, _, z = travel.homeOf(id), BotHome(id)
    if home.zone ~= zone or home.x ~= x or home.z ~= z then
        BotSetHome(id, home.zone, home.x, home.y, home.z)
    end
end

-- where a bot that is not logged in will come back: its saved place, or its area alone when that is another one now; its Home
-- Point when that area sleeps, its expansion switched off, or is none (0), or its nation's start when that sleeps too (bots.cpp leaveSleepingArea)
function travel.placeOf(id, zone)
    if zone == 0 or (zone ~= nil and GetZone(zone) == nil) then
        local home = travel.homeOf(id)
        local spot = home
        if GetZone(home.zone) == nil then
            spot = travel.nationHome(select(5, BotHome(id)))
        end

        return { zone = spot.zone, x = spot.x, y = spot.y, z = spot.z, home = home }
    end

    local at, x, y, z = BotSavedPlace(id)
    if at ~= zone then
        return { zone = zone, home = travel.homeOf(id) }
    end

    return { zone = zone, x = x, y = y, z = z, home = travel.homeOf(id) }
end

-- The route from `from` to `to` under ctx (see the header); a body for `from` is read where it stands, with its warp scroll.
-- Kept for travel.CACHE_S seconds by start spot (to 5 yalms), its home, goal spot and ctx.key; without ctx.key nothing is kept.
function travel.plan(from, to, ctx, now)
    now = clock(now)
    if type(from) ~= 'table' or from.getPos ~= nil then
        local pos = posOf(from)
        from =
        {
            zone = from:getZoneID(), x = pos and pos.x, y = pos and pos.y, z = pos and pos.z, home = travel.homeOf(from:getID()),
        }
    end

    local key = nil
    if ctx ~= nil and ctx.key ~= nil then
        local home = from.home or {}
        key = string.format('%d:%d:%d:%d/%d:%d:%d>%d:%d:%d:%d|%s', from.zone, math.floor((from.x or 0) / 5),
            math.floor((from.y or 0) / 5), math.floor((from.z or 0) / 5), home.zone or 0, math.floor((home.x or 0) / 5),
            math.floor((home.z or 0) / 5), to.zone, math.floor((to.x or 0) / 5),
            math.floor((to.y or 0) / 5), math.floor((to.z or 0) / 5), ctx.key)
        local kept = cache.items[key]
        if kept ~= nil and now >= kept.at and now - kept.at < travel.CACHE_S then
            return kept.res
        end
    end

    if searched.at ~= now then
        searched.at, searched.n = now, 0
    end

    searched.n = searched.n + 1
    local res = route.find(from, to, ctx or {})
    res.from = from
    -- a route with a ship is not kept: its wait for the departure holds for this moment only
    local ship = false
    for _, st in ipairs(res.stretches or {}) do
        ship = ship or st.mode == 'ship'
    end

    if key ~= nil and not ship then
        if cache.n >= travel.CACHE_MAX then
            cache.items, cache.n = {}, 0
        end

        cache.items[key] = { at = now, res = res }
        cache.n = cache.n + 1
    end

    return res
end

-- may a bot's own turn look for a route now (a refusal costs the most, and a whole alliance asks at once)
function travel.ready(now)
    return searched.at ~= clock(now) or searched.n < travel.SEARCHES_PER_S
end

-- (tests) forget every planned route
function travel.forget()
    cache.items, cache.n = {}, 0
end

-- Sneak, Invisible and the chocobo come off the body (only what the trip put on)
local function unwear(trip)
    local bot = type(GetPlayerByID) == 'function' and GetPlayerByID(trip.id) or nil
    if bot == nil then
        return
    end

    for name in pairs(trip.worn or {}) do
        local effect = xi.effect[name]
        if effect ~= nil and bot:hasStatusEffect(effect) then
            bot:delStatusEffect(effect)
        end
    end

    trip.worn = {}
end

local function finish(trip, event, info)
    -- (its body stops with it, unless a new trip takes it over)
    if event ~= 'arrived' and trip.phase ~= 'blocked' and not (info ~= nil and info.why == 'replaced') then
        BotStop(trip.id)
    end

    unwear(trip)
    trips[trip.id] = nil
    trip.state = event == 'arrived' and 'done' or 'failed'
    trip.reason = trip.state == 'failed' and info ~= nil and info.why or nil
    emit(trip, event, info)
end

-- the trip takes this route, from where its body stands now. One that begins in the destination's area is walked in at once
local function take(trip, res, now)
    trip.res, trip.blocked = res, nil
    trip.phase = res.arrivalStretch == 0 and 'landing' or 'away'
    trip.startedAt, trip.index, trip.area, trip.landAt = now, 1, res.from.zone, now
    trip.leg, trip.walkState, trip.zoning = nil, nil, nil
end

function travel.start(id, res, opts)
    opts = opts or {}
    local now = clock(opts.now)
    local expired = {}
    for other, t in pairs(trips) do
        if other == id or now - t.startedAt > travel.KEEP_S then
            expired[#expired + 1] = t
        end
    end

    for _, t in ipairs(expired) do
        finish(t, 'cancelled', { why = t.id == id and 'replaced' or 'late' })
    end

    local trip =
    {
        id        = id,
        blocked   = res,
        phase     = 'blocked',
        startedAt = now,
        to        = opts.to,
        ctx       = opts.ctx,
        onEvent   = opts.onEvent,
        data      = opts.data or {},
        state     = 'going',
        own       = opts.own == true or nil, -- (travel.go: the bot's own errand)
        worn      = {},
    }
    if res.ok then
        take(trip, res, now)
    end

    trips[id] = trip
    return trip
end

function travel.get(id)
    return trips[id]
end

function travel.travelling(id)
    return trips[id] ~= nil
end

-- on an errand of its own (travel.go): nobody's helper meanwhile. Whatever picks idle bots (hunting, quest and mission parties,
-- orb trips, teleport services, logging out) leaves it alone (bots.lua xi.bots.deliveringPearl)
function travel.onErrand(id)
    return trips[id] ~= nil and trips[id].own == true
end

function travel.waiting(trip)
    local state = trip.leg or trip.walkState
    return state ~= nil and state.waitUntil ~= nil
end

function travel.arrivalAt(trip)
    if trip.res == nil then
        return nil
    end

    return trip.startedAt + math.ceil(trip.res.seconds)
end

-- the walks it found barred a short while ago, for a new plan (sameGoal: also the last one, to a goal that has not moved)
local function stillClosed(trip, sameGoal, now)
    local list = {}
    for _, c in ipairs(trip.closed or {}) do
        if c.till > now and (sameGoal or not c.goal) then
            list[#list + 1] = c
        end
    end

    return list
end

-- a plan's access without those walks (never kept: travel.plan). Without a reason: nobody is told of its refusal
local function without(ctx, closed)
    local out = {}
    for k, v in pairs(ctx) do
        out[k] = v
    end

    out.closed, out.key, out.noReason = closed, nil, true
    return out
end

function travel.reroute(bot, to, ctx, now)
    now = clock(now)
    local id = bot:getID()
    local trip = trips[id]
    if trip == nil then
        return nil
    end

    local before = travel.arrivalAt(trip)
    if to.zone ~= trip.to.zone then
        trip.detours = nil
    end

    trip.to, trip.ctx = to, ctx or trip.ctx
    if trip.ctx ~= nil and trip.ctx.now ~= nil then
        trip.ctx.now = VanadielTime() -- (the ships' clock)
    end

    if BotIsMoving(id) then
        BotStop(id)
    end

    -- (round what barred it a short while ago, when there is such a way)
    trip.closed = stillClosed(trip, false, now)
    local res = #trip.closed > 0 and trip.ctx ~= nil and travel.plan(bot, to, without(trip.ctx, trip.closed), now) or nil
    if res == nil or not res.ok then
        res = travel.plan(bot, to, trip.ctx, now)
    end

    if not res.ok then
        trip.res, trip.blocked, trip.phase = nil, res, 'blocked'
        trip.leg, trip.walkState, trip.zoning = nil, nil, nil
        emit(trip, 'blocked', { res = res })
        return res
    end

    take(trip, res, now)
    emit(trip, 'rerouted', { before = before, after = travel.arrivalAt(trip) })
    return res
end

-- another route from where it stands, without the walk that is barred (from, to; goal: the last one, to its goal). what:
-- the event's words. -> false when there is none worth it: it stays with the one it has
local function detour(bot, trip, from, to, goal, what, now)
    if
        trip.ctx == nil or
        trip.to == nil or
        (trip.detours or 0) >= travel.DETOURS or
        now < (trip.detourAt or 0)
    then
        return false
    end

    local closed = stillClosed(trip, true, now)
    table.insert(closed, 1, { zone = bot:getZoneID(), from = from, to = to, goal = goal, till = now + travel.SHUT_S })
    local ctx = without(trip.ctx, closed)
    if ctx.now ~= nil then
        ctx.now = VanadielTime()
    end

    local res = travel.plan(bot, trip.to, ctx, now)
    local left = trip.res.total - (trip.res.stretches[trip.index] or { t0 = trip.res.total }).t0
    if not res.ok or res.total > left + travel.DETOUR_LONGER_S then
        trip.detourAt = now + travel.DETOUR_AGAIN_S
        return false
    end

    if BotIsMoving(trip.id) then
        BotStop(trip.id)
    end

    local before = travel.arrivalAt(trip)
    trip.closed, trip.detours = closed, (trip.detours or 0) + 1
    take(trip, res, now)
    emit(trip, 'detour', { before = before, after = travel.arrivalAt(trip), why = what.why, mob = what.mob })
    return true
end

-- the walk in: the end of each stretch after the arrival, and the mechanisms or doors it is placed across
local function walkPoints(trip)
    local res, list = trip.res, {}
    for i = res.arrivalStretch + 1, #res.stretches do
        local st = res.stretches[i]
        if st.mode == 'mechanism' or st.mode == 'door' then
            list[#list + 1] = { x = st.from.x, y = st.from.y, z = st.from.z, place = st.to }
        else
            -- (the last stretch ends at the goal, which may have moved: travel.walk goes on to it)
            if i < #res.stretches then
                list[#list + 1] = { x = st.to.x, y = st.to.y, z = st.to.z }
            end
        end
    end

    return list
end

-- the route's estimate of the seconds left until it comes into the destination's area
function travel.remaining(trip, now)
    local res = trip.res
    if res == nil or trip.index > res.arrivalStretch then
        return 0
    end

    local st = res.stretches[trip.index]
    local spent = trip.leg ~= nil and trip.leg.i == trip.index and clock(now) - trip.leg.at or 0
    return res.stretches[res.arrivalStretch].t1 - st.t1 + math.max(0, (st.t1 - st.t0) - spent)
end

-- no monsters live in its area
local function safeArea(bot)
    return require('modules/custom/lua/travel_safe').spots[bot:getZoneID()] == nil
end

-- What it wears on its way: on a riding stretch the chocobo, else Sneak and Invisible where monsters are, put on when missing
-- (a hit, a dispel, a level cap took one off) and off where nothing would notice it. They last well beyond what is left of
-- the way, so none fades on it, and never stay for good on a body whose trip ended some other way
local function wear(bot, trip, riding, now)
    local walkIn = trip.res ~= nil and trip.res.walkIn or 0
    local duration = math.ceil((travel.remaining(trip, now) + walkIn) * 2) + travel.CLOAK_SLACK_S
    -- (it stands up first: a rest that ends once it rides takes the chocobo's pose, and its speed, away)
    if riding and not bot:hasStatusEffect(xi.effect.MOUNTED) and BotHeal(trip.id, false) ~= false then
        bot:addStatusEffect(xi.effect.MOUNTED, { power = xi.mount.CHOCOBO, duration = duration, origin = bot, silent = true })
        trip.worn.MOUNTED = true
    end

    local seen = bot:hasStatusEffect(xi.effect.MOUNTED) or safeArea(bot)
    for _, name in ipairs(travel.CLOAK) do
        local effect = xi.effect[name]
        if seen and trip.worn[name] then
            bot:delStatusEffect(effect)
            trip.worn[name] = nil
        elseif not seen and not bot:hasStatusEffect(effect) then
            bot:addStatusEffect(effect, { power = 1, duration = duration, origin = bot, silent = true })
            trip.worn[name] = true
        end
    end
end

-- off its chocobo (only the one the trip put on)
local function dismount(bot, trip)
    if trip.worn.MOUNTED then
        bot:delStatusEffect(xi.effect.MOUNTED)
        trip.worn.MOUNTED = nil
    end
end

-- where a waiting body stands, in words: the route point of its area nearest to it
function travel.spotWords(zone, pos)
    if spots == nil then
        spots = {}
        for _, p in ipairs(route.routePoints()) do
            spots[p.zone] = spots[p.zone] or {}
            table.insert(spots[p.zone], p)
        end
    end

    local best, bestD = nil, math.huge
    for _, p in ipairs(spots[zone] or {}) do
        local d = flat(p, pos)
        if d < bestD then
            best, bestD = p, d
        end
    end

    local words =
    {
        hp      = 'the Home Point',
        guide   = 'the Survival Guide',
        outpost = 'the outpost',
        tele    = 'the outpost teleporter',
        renter  = 'the chocobo stables',
        dock    = 'the dock',
        land    = 'the dock',
    }
    if best == nil or bestD > 150 then
        return string.format('in %s', route.name(zone))
    end

    local near = words[best.kind]
    if near == nil and (best.to or best.from) then
        near = string.format('the way to %s', route.name(best.to or best.from))
    end

    return string.format('in %s near %s', route.name(zone), near or 'a crossing')
end

-- the body put at p: in its own area (zone nil or its own), or into another one (a zone change: -> true).
-- On the walking map first (nav_guard.lua), as every placement; anchor: a spot it must be reachable from
local function placeBody(bot, p, zone, anchor)
    local rot = (posOf(bot) or {}).rot or 0
    local other = zone ~= nil and zone ~= bot:getZoneID() and zone or nil
    local guard = rawget(xi, 'navguard')
    if guard ~= nil then
        guard.setPos(bot, p.x, p.y, p.z, rot, other, anchor)
    elseif other ~= nil then
        bot:setPos(p.x, p.y, p.z, rot, other)
    else
        bot:setPos(p.x, p.y, p.z, rot)
    end

    return other ~= nil
end

-- one move to p, the whole way there -> 'moving', 'there', 'short' (no way: on its way to the nearest place it can walk
-- to, or to the foot of what no player climbs: state.steep), 'blocked' (a monster in the only way: on its way to a calm place before it) or 'none' (it cannot set off). state
-- remembers the length of the way (progressed) and the monster
local function moveTo(trip, p, state, now)
    local id = trip.id
    local how, length, mob = BotTravelTo(id, p.x, p.y, p.z)
    if how == 'busy' then
        state.bestAt = now -- (its turn to be planned has not come)
        return how
    elseif how == 'blocked' then
        state.mob = string.gsub(mob, '_', ' ')
        state.mobSince = state.mobSince or now
        return how
    end

    state.mob, state.mobSince = nil, nil
    if state.mobTold and how ~= 'none' then
        state.mobTold = nil
        emit(trip, 'clear')
    end

    state.steep = how == 'steep'
    if (how == 'short' or how == 'steep') and not BotIsMoving(id) then
        return 'none'
    end

    if how == 'moving' then
        state.loops = state.len ~= nil and length > state.len - 1 and (state.loops or 0) + 1 or 0
        state.len = length
    end

    return how
end

-- is the body at p: close by, and on its floor
local function reached(me, p, yalms)
    return flat(me, p) <= yalms and math.abs(me.y - p.y) <= travel.LEVEL_YALMS
end

-- progress is movement (the way may lead away from the point for a while), unless each new move finds the way no shorter
local function progressed(me, state, now)
    if state.mark == nil or flat(me, state.mark) > 1 or math.abs(me.y - state.mark.y) > 1 then
        state.mark = { x = me.x, y = me.y, z = me.z }
        if (state.loops or 0) < travel.LOOPS_MAX then
            state.bestAt = now
        end
    end
end

-- a monster in the only way -> nil (none), 'walking' (on its way to the calm place), 'wait' (it stands there), 'tell' (it has
-- waited long enough) or 'ask' (time to look at the way again)
local function barred(trip, state, now)
    if state.mob == nil then
        return nil
    end

    state.bestAt = now -- (waiting is not being stuck)
    if BotIsMoving(trip.id) then
        return 'walking'
    elseif not state.mobTold and now - state.mobSince >= travel.MOB_PATIENCE_S then
        return 'tell'
    end

    return now - state.askedAt >= travel.MOB_ASK_S and 'ask' or 'wait'
end

-- on to the next point: what was counted for the last one is over
local function restart(state, now)
    state.mark, state.bestAt, state.issued, state.fails, state.len, state.loops = nil, now, nil, 0, nil, nil
end

-- a body just nudged at the edge of the walking map: nav_guard takes a spot a yalm or two off it, the planner does not
-- (travel.PLAN_OFF yalms), and it would never plan again. -> its ground point when it stands further off than that, nil when it
-- may stay
local function planGround(bot)
    local okZ, zone = pcall(bot.getZone, bot)
    local me = posOf(bot)
    if not okZ or zone == nil or me == nil or type(zone.findClosestNavPoint) ~= 'function' then
        return nil
    end

    local okG, g = pcall(zone.findClosestNavPoint, zone, { x = me.x, y = me.y, z = me.z })
    if okG and g ~= nil and g.x ~= nil and flat(me, g) > travel.PLAN_OFF and math.abs(me.y - g.y) <= 2 then
        return g
    end

    return nil
end

-- a body that stopped short with no progress: placed travel.NUDGE_YALMS on toward t, on the walking map beside
-- where it stood; never up what no player climbs. -> true when nudged (state.nudges counts them, at most travel.NUDGE_MAX)
local function nudge(bot, trip, state, t, now)
    if (state.nudges or 0) >= travel.NUDGE_MAX or state.steep or BotIsMoving(trip.id) then
        return false
    end

    local me = posOf(bot)
    local d = me ~= nil and flat(me, t) or 0
    if d < 0.5 then
        return false
    end

    local k = math.min(travel.NUDGE_YALMS, d) / d
    state.nudges = (state.nudges or 0) + 1
    emit(trip, 'nudge', { zone = bot:getZoneID(), n = state.nudges, pos = me })
    -- at its own height, never the point's: a point far above or below (the goal on a ledge) would put the body in the air,
    -- where it never plans again; nav_guard sets it on the walking map from there
    placeBody(bot, { x = me.x + (t.x - me.x) * k, y = me.y, z = me.z + (t.z - me.z) * k }, nil, me)
    local ground = planGround(bot)
    if ground ~= nil then
        bot:setPos(ground.x, ground.y, ground.z, me.rot or 0)
    end

    return true
end

-- where the body goes: an entity (a player that moves is followed), or a place { x, y, z }
local function goalPos(goal)
    if type(goal) == 'table' and goal.getPos == nil then
        return goal
    end

    return goal:getPos()
end

-- hurt on its way: it rests where it is until it is well, REST_MAX_S have passed or it is attacked (hold) -> true while it
-- sits. Not where nothing would notice it: riding, or in an area with no monsters
local function rests(bot, trip, riding, hold, now)
    riding = riding or bot:hasStatusEffect(xi.effect.MOUNTED) -- (over a zone line it keeps its chocobo)
    local hp = bot:getHPP()
    local rest = trip.rest
    if rest ~= nil and rest.on then
        if not hold and hp < travel.REST_UNTIL and now - rest.at < travel.REST_MAX_S then
            BotHeal(trip.id, true) -- (a change of level stands it up)
            return true
        end

        rest.on, rest.at = false, now
        BotHeal(trip.id, false)
        return false
    end

    if
        hold or
        riding or
        hp >= travel.REST_BELOW or
        hp <= 0 or
        (rest ~= nil and now - rest.at < travel.REST_AGAIN_S) or
        safeArea(bot)
    then
        return false
    end

    BotStop(trip.id)
    dismount(bot, trip)
    BotHeal(trip.id, true)
    trip.rest = { on = true, at = now }
    if trip.lateAt ~= nil then
        trip.lateAt = trip.lateAt + travel.REST_MAX_S
    end

    return true
end

-- Stuck on its way from `from` to p: another route, else it waits where it is (its caller is told once, with words for where)
-- and tries again after a while. last: p is the goal itself. -> false when it goes another way
local function stuck(bot, trip, state, from, p, last, why, now)
    local mob = why == 'monster' and state.mob or nil
    if mob == nil then
        BotStop(trip.id) -- (before a monster it stands already, and looks round)
    end

    local zone, pos = bot:getZoneID(), bot:getPos()
    emit(trip, 'stuck', { why = why, zone = zone, pos = pos, mob = mob })
    if not (last and why == 'no progress') and detour(bot, trip, from, p, last, { why = why, mob = mob }, now) then
        return false
    end

    state.waitUntil = now + (mob ~= nil and travel.MOB_ASK_S or travel.RETRY_S)
    trip.mob = mob
    local told = mob ~= nil and 'mobTold' or 'told'
    if not state[told] then
        state[told] = true
        emit(trip, 'blocked', {
            why   = why,
            zone  = zone,
            pos   = pos,
            words = travel.spotWords(zone, pos),
            away  = last and math.floor(flat(pos, p) + 0.5) or nil,
            mob   = mob,
        })
    end

    return true
end

-- One turn toward p, on a stretch or the walk in (state: what is remembered of it): one move, asked again only when it has
-- stopped short, at most every REISSUE_S. -> 'moves', 'waits' (before a monster), or 'stuck' and why
local function advance(bot, trip, state, p, now)
    local id = trip.id
    local bar = barred(trip, state, now)
    if bar == 'tell' then
        return 'stuck', 'monster'
    elseif bar ~= nil and bar ~= 'ask' then
        return bar == 'walking' and 'moves' or 'waits'
    end

    progressed(bot:getPos(), state, now)
    if now - state.bestAt >= travel.NUDGE_S and nudge(bot, trip, state, p, now) then
        restart(state, now)
        return 'moves'
    elseif now - state.bestAt >= travel.STUCK_S then
        return 'stuck', 'no progress'
    elseif state.issued ~= nil and (BotIsMoving(id) or now - state.askedAt < travel.REISSUE_S) then
        return 'moves'
    end

    state.issued, state.askedAt = { x = p.x, z = p.z }, now
    local how = moveTo(trip, p, state, now)
    if how == 'busy' then
        state.issued = nil
    elseif how == 'blocked' and state.mobTold and not BotIsMoving(id) then
        return 'stuck', 'monster'
    elseif how == 'none' then
        state.fails = state.fails + 1
        if state.fails >= travel.MOVE_FAILS then
            return 'stuck', 'no path'
        end
    else
        state.fails = 0
    end

    return 'moves'
end

-- its way stops where it is; in a fight the steps up to its foe are left alone (bots.lua holdAndFightBack)
local function standFor(bot, trip)
    if BotIsMoving(trip.id) and not (trip.fights and bot:isEngaged()) then
        BotStop(trip.id)
    end

    trip.fights = bot:isEngaged()
end

-- What keeps it from going on this turn: held (a fight: it stops, off its chocobo), it rests, or it waits, stuck -> 'hold',
-- 'walking' (it rests, or steps back from a monster that came near) or nil: on it goes, dressed for the way
local function pauses(bot, trip, state, riding, hold, now)
    if hold then
        rests(bot, trip, riding, true, now)
        standFor(bot, trip)

        dismount(bot, trip)
        restart(state, now)
        return 'hold'
    elseif rests(bot, trip, riding or state.near, false, now) then
        restart(state, now)
        return 'walking'
    end

    wear(bot, trip, riding, now)
    if state.waitUntil == nil then
        return nil
    elseif now < state.waitUntil then
        return state.mob ~= nil and BotIsMoving(trip.id) and 'walking' or 'hold'
    end

    state.waitUntil = nil
    restart(state, now)
    return nil
end

-- One turn of a trip that cannot go on (no route now, its player is offline): it stays where it is, still hidden from the
-- monsters there, and rests when hurt. hold: it is attacked
function travel.waits(bot, trip, hold, now)
    now = clock(now)
    standFor(bot, trip)
    if not rests(bot, trip, false, hold, now) and not hold then
        wear(bot, trip, false, now)
    end
end

function travel.walk(bot, goal, hold, now)
    now = clock(now)
    local id = bot:getID()
    local trip = trips[id]
    if trip == nil or (trip.phase ~= 'landing' and trip.phase ~= 'walk') then
        return nil
    end

    if trip.phase == 'landing' then
        -- (still changing area; one that never got there is planned again from where it stands)
        local elsewhere = bot:getZoneID() ~= trip.res.arrival.zone
        if elsewhere and now - trip.landAt < travel.LAND_S then
            return 'walking'
        elseif elsewhere then
            trip.phase = 'away'
            return nil
        end

        if trip.res.arrivalStretch > 0 then
            emit(trip, 'landing', { zone = trip.res.arrival.zone })
        end

        trip.phase = 'walk'
        trip.walkState = { points = walkPoints(trip), i = 1, bestAt = now, fails = 0 }
    end

    local w = trip.walkState
    local me, gp = bot:getPos(), goalPos(goal)
    local d = math.sqrt(flat(me, gp) ^ 2 + (me.y - gp.y) ^ 2)
    -- (a player who comes to fetch the one that waits has met it; an errand is over at its place)
    if d <= travel.ARRIVE_YALMS or (w.waitUntil ~= nil and not trip.own and d <= travel.NEAR_YALMS) then
        if BotIsMoving(id) then
            BotStop(id)
        end

        finish(trip, 'arrived')
        return 'arrived'
    end

    w.near = not trip.own and not (type(goal) == 'table' and goal.outside) and d <= travel.REST_FAR
    local paused = pauses(bot, trip, w, trip.res.mounted, hold, now)
    if paused ~= nil then
        return paused
    end

    local target = w.points[w.i]
    while target ~= nil and reached(me, target, travel.POINT_YALMS) do
        if target.place ~= nil then
            bot:setPos(target.place.x, target.place.y, target.place.z, me.rot or 0)
            me = target.place
        end

        restart(w, now)
        w.i = w.i + 1
        target = w.points[w.i]
    end

    -- (a goal that moves on is asked for again, far off only when it moved a good part of what is left, and progress counts
    -- from then: a player walking away is not "stuck". Behind a monster the way is asked at most every MOB_ASK_S)
    local last = target == nil
    target = target or gp
    if
        last and
        w.issued ~= nil and
        w.mob == nil and
        now - w.askedAt >= travel.REISSUE_S and
        flat(w.issued, gp) > math.max(travel.REISSUE, d * travel.REISSUE_PART)
    then
        restart(w, now)
    end

    local how, why = advance(bot, trip, w, target, now)
    if how == 'stuck' then
        local st = trip.res.stretches[trip.res.arrivalStretch + w.i]
        return stuck(bot, trip, w, st ~= nil and st.from or me, target, last, why, now) and 'hold' or 'walking'
    end

    return how == 'waits' and 'hold' or 'walking'
end

-----------------------------------
-- The way to the destination's area (travel.step)
-----------------------------------
local walkModes = { foot = true, ride = true, mount = true }
local rideModes = { ride = true, mount = true }

-- is it on a ship that has left (it waits at the dock for the voyage's end): a new plan waits for its landing
function travel.aboard(trip, now)
    local st = trip.res ~= nil and trip.res.stretches[trip.index] or nil
    return st ~= nil and st.mode == 'ship' and trip.leg ~= nil and trip.leg.i == trip.index and
        clock(now) >= trip.startedAt + st.t0 + (st.wait or 0)
end

-- a stretch begins
local function beginLeg(trip, st, now)
    local leg = { i = trip.index, at = now, bestAt = now, fails = 0 }
    trip.leg = leg
    emit(trip, 'leg', {
        i      = trip.index,
        mode   = st.mode,
        how    = st.how,
        zone   = st.area,
        toZone = st.toArea,
        est    = math.ceil(st.t1 - st.t0),
    })
    return leg
end

-- the stretch is over: placed across it when it is a crossing (place), on to the next one. Into the destination's area:
-- the walk in takes over (phase 'landing'; off the chocobo unless the route rides the walk in)
local function endLeg(bot, trip, st, now, place)
    local zoning = place and placeBody(bot, st.to, st.toArea) or false
    emit(trip, 'legdone', { i = trip.index, mode = st.mode, secs = now - trip.leg.at, est = math.ceil(st.t1 - st.t0) })
    trip.index, trip.leg = trip.index + 1, nil
    if zoning then
        trip.zoning = { zone = st.toArea, at = now }
    end

    if st.toArea ~= trip.area then
        trip.area = st.toArea
        emit(trip, 'area', { zone = st.toArea })
    end

    if trip.index > trip.res.arrivalStretch then
        trip.phase, trip.landAt = 'landing', now
        if not trip.res.mounted then
            dismount(bot, trip)
        end

        return zoning and 'zoning' or 'landing'
    end

    return zoning and 'zoning' or 'walking'
end

-- a crossing (zone line, scene, warp, rental, mechanism, door) or a ship: it waits its time where it is, then is placed at its
-- end
local function timedLeg(bot, trip, st, leg, now)
    local due = leg.at + (st.t1 - st.t0)
    if st.mode == 'ship' then
        -- (at the dock after the planned departure: the next one, planned again from here)
        if leg.at > trip.startedAt + st.t0 + (st.wait or 0) + travel.REISSUE_S then
            return 'lost'
        end

        due = trip.startedAt + st.t1
    end

    if st.mode == 'warp' or st.mode == 'ship' then
        dismount(bot, trip)
    end

    if st.how == 'scroll' and BotIsMoving(trip.id) then
        BotStop(trip.id)
    end

    if now < due then
        return 'walking'
    end

    return endLeg(bot, trip, st, now, true)
end

function travel.step(bot, hold, now)
    now = clock(now)
    local id = bot:getID()
    local trip = trips[id]
    if trip == nil or trip.phase ~= 'away' then
        return nil
    end

    -- (a placement into another area under way: about a second; one that never got there is planned again)
    local z = trip.zoning
    if z ~= nil and bot:getZoneID() ~= z.zone and now - z.at < travel.ZONE_WAIT_S then
        return 'walking'
    end

    trip.zoning = nil
    local res = trip.res
    if trip.index > res.arrivalStretch then
        if bot:getZoneID() ~= res.arrival.zone then
            return 'lost'
        end

        trip.phase, trip.landAt = 'landing', now
        return 'landing'
    end

    local st = res.stretches[trip.index]
    if bot:getZoneID() ~= st.area then
        return 'lost'
    end

    local leg = trip.leg
    if leg == nil or leg.i ~= trip.index then
        leg = beginLeg(trip, st, now)
    end

    -- its brain did not run for a while (waiting for its party to link up, asleep, a trade): the time with no
    -- progress counts from now, and the move is asked again
    if leg.seenAt ~= nil and now - leg.seenAt > travel.GAP_S then
        restart(leg, now)
    end

    leg.seenAt = now
    local paused = pauses(bot, trip, leg, rideModes[st.mode], hold, now)
    if paused ~= nil then
        -- (an attack, or sitting down, spoils the scroll: used again from the start)
        if st.how == 'scroll' then
            leg.at = now
        end

        return paused
    elseif not walkModes[st.mode] then
        return timedLeg(bot, trip, st, leg, now) -- (a chocobo stays under it over a zone line)
    end

    if not rideModes[st.mode] then
        dismount(bot, trip)
    end

    if reached(bot:getPos(), st.to, travel.POINT_YALMS) then
        return endLeg(bot, trip, st, now, false)
    end

    local how, why = advance(bot, trip, leg, st.to, now)
    if how == 'stuck' then
        return stuck(bot, trip, leg, st.from, st.to, false, why, now) and 'hold' or 'walking'
    end

    return how == 'waits' and 'hold' or 'walking'
end

-----------------------------------
-- A bot's own errands (see the header)
-----------------------------------
-- the monster close by that a member on its way fights: those on one way stand up for each other
function travel.friendsFoe(bot)
    for _, member in pairs(bot:getAlliance() or {}) do
        if
            trips[member:getID()] ~= nil and
            member:getID() ~= bot:getID() and
            member:getZoneID() == bot:getZoneID() and
            member:isEngaged()
        then
            local foe = member:getTarget()
            if foe ~= nil and foe:isAlive() and bot:checkDistance(foe) <= xi.bots.ATTACKER_RANGE then
                return foe
            end
        end
    end

    return nil
end

-- attacked, or fighting, or one travelling beside it is
function travel.fighting(bot)
    if bot:isEngaged() or travel.friendsFoe(bot) ~= nil then
        return true
    end

    local bots = rawget(xi, 'bots')
    if type(bots) ~= 'table' or type(bots.attackerOf) ~= 'function' then
        return false
    end

    local ok, foe = pcall(bots.attackerOf, bot)
    return ok and foe ~= nil
end

function travel.go(bot, place, opts, now)
    now, opts = clock(now), opts or {}
    -- (a trip to its player is no errand's to take)
    local running = trips[bot:getID()]
    if running ~= nil and not running.own then
        return { id = running.id, state = 'failed', reason = 'busy' }
    end

    local ctx = opts.ctx
    if ctx == nil then
        ctx = require('modules/custom/lua/travel_ctx').forPlayer(bot, bot:getMainLvl(), nil, now)
    end

    local res = travel.plan(bot, place, ctx, now)
    local trip = travel.start(bot:getID(), res,
    {
        to      = place,
        ctx     = ctx,
        now     = now,
        onEvent = opts.onEvent,
        data    = opts.data,
        own     = true,
    })
    trip.rot, trip.giveUp = opts.rot, opts.giveUp or travel.GIVE_UP_S
    trip.turnAt = now
    if not res.ok then
        trip.why = res.reason
        finish(trip, 'failed', { why = 'unreachable', res = res })
        return trip
    end

    trip.lateAt = now + res.total * travel.LATE_TIMES + travel.LATE_S
    return trip
end

function travel.goSafe(bot, opts, now)
    local spots = require('modules/custom/lua/travel_safe').spots[bot:getZoneID()]
    if spots == nil then
        return nil -- (a town, an area with no monsters)
    end

    local zone, p, near = bot:getZoneID(), bot:getPos(), {}
    for i = 1, #spots, 4 do
        local x, y, z = spots[i], spots[i + 1], spots[i + 2]
        local away = math.sqrt((p.x - x) ^ 2 + (p.z - z) ^ 2)
        if away <= travel.SAFE_HERE and math.abs(p.y - y) <= travel.LEVEL_YALMS then
            return nil
        end

        near[#near + 1] = { zone = zone, x = x, y = y, z = z, away = away }
    end

    table.sort(near, function(a, b)
        return a.away < b.away
    end)

    -- (the nearest as the crow flies can be a long walk: on another floor, behind a wall)
    now, opts = clock(now), opts or {}
    local ctx = opts.ctx or require('modules/custom/lua/travel_ctx').forPlayer(bot, bot:getMainLvl(), nil, now)
    local best, least = nil, math.huge
    for i = 1, math.min(#near, travel.SAFE_TRIES) do
        local res = travel.plan(bot, near[i], ctx, now)
        local stays = res.ok -- on foot in this area: never a warp or a way round through the next one
        for _, st in ipairs(res.stretches or {}) do
            stays = stays and st.mode ~= 'warp' and st.toArea == zone
        end

        if stays and res.total < least then
            best, least = near[i], res.total
        end
    end

    if best == nil then
        return nil
    end

    opts.ctx = ctx
    local trip = travel.go(bot, best, opts, now)
    return trip.state == 'going' and trip or nil
end

-- its own errand planned again from where it stands -> false: given up (off its route again and again, or no route)
local function again(bot, trip, now)
    local lost = trip.lost
    local n = lost ~= nil and now - lost.at <= travel.LOST_S and lost.n + 1 or 1
    trip.lost = { n = n, at = now }
    if n > travel.LOST_MAX then
        finish(trip, 'failed', { why = 'lost' })
        return false
    end

    local res = travel.reroute(bot, trip.to, nil, now)
    if not res.ok then
        trip.why = res.reason
        finish(trip, 'failed', { why = 'unreachable', res = res })
        return false
    end

    return true
end

-- it is in an area its way does not lead through: something else took it there (a match, a visit)
local function takenAway(bot, trip)
    local zone, before = bot:getZoneID(), trip.res.stretches[trip.index - 1]
    return zone ~= trip.area and (before == nil or zone ~= before.area)
end

function travel.turn(bot, now)
    now = clock(now)
    local trip = trips[bot:getID()]
    if trip == nil or not trip.own then
        return nil
    end

    local gone = now - trip.turnAt > travel.GONE_S
    trip.turnAt = now
    local fallen = not bot:isAlive()
    if fallen and bot:getHP() > 0 and not gone and now <= trip.lateAt then
        return 'going' -- (between two areas: not to be seen for a moment, and the game calls that dead)
    elseif gone or fallen or now > trip.lateAt then
        finish(trip, 'failed', { why = gone and 'gone' or fallen and 'died' or 'late' })
        return nil
    end

    local hold = travel.fighting(bot)
    local turn = nil
    if trip.phase == 'away' then
        turn = travel.step(bot, hold, now)
    elseif trip.phase == 'landing' or bot:getZoneID() == trip.to.zone then
        turn = travel.walk(bot, trip.to, hold, now)
    end

    if trips[trip.id] ~= trip then
        if trip.state == 'done' and trip.rot ~= nil and type(bot.setRotation) == 'function' then
            bot:setRotation(trip.rot)
        end

        return nil
    elseif turn == 'zoning' then
        return turn
    elseif (turn == nil or turn == 'lost') and takenAway(bot, trip) then
        finish(trip, 'failed', { why = 'taken' })
        return nil
    elseif turn == nil or turn == 'lost' then
        return again(bot, trip, now) and 'going' or nil
    elseif hold then
        return 'fight'
    end

    -- waiting: for a monster to move on, or stuck
    local pos = bot:getPos()
    if trip.waitAt ~= nil and flat(pos, trip.waitAt) > travel.NEAR_YALMS then
        trip.waitAt, trip.waitSince = nil, nil -- (it got on)
    end

    if not travel.waiting(trip) then
        return 'going'
    end

    if trip.waitAt == nil then
        trip.waitAt, trip.waitSince = { x = pos.x, y = pos.y, z = pos.z }, now
    end

    if now - trip.waitSince > trip.giveUp then
        finish(trip, 'failed', { why = trip.mob ~= nil and 'monster' or 'stuck', mob = trip.mob })
        return nil
    end

    return 'waiting'
end

-- (bots.lua, every tick) Errands whose bot gets no turn any more (logged out, its brain stopped) end here: every one ends.
function travel.sweep(now)
    now = clock(now)
    local over = {}
    for _, trip in pairs(trips) do
        if trip.own and now - trip.turnAt > travel.GONE_S then
            over[#over + 1] = trip
        end
    end

    for _, trip in ipairs(over) do
        if trips[trip.id] == trip then -- (not ended or replaced by what another one's end set off)
            finish(trip, 'failed', { why = 'gone' })
        end
    end
end

function travel.cancel(id, why)
    local trip = trips[id]
    if trip == nil then
        return
    end

    finish(trip, 'cancelled', { why = why or 'cancelled' })
end

xi = xi or {}
xi.botTravel = travel
return travel
