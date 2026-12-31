-----------------------------------
-- Realistic travel: the members of a player's party on their way to that player (main.SQUAD_TRAVEL 2)
--
-- A squadmate, a recruited bot player or a bot player you invited makes its trip for real: by the fastest route the player's
-- own access allows (travel_route.lua, travel_ctx.lua; co-op: only what both players may use), on foot, by chocobo, boat,
-- airship and warp, in the bot travel layer (bot_travel.lua). Loaded by call_timer.lua (T.realistic) in this mode only; the
-- other two modes never come here. What differs from the timed trip:
--   * A call from another area into a battlefield, an instance, a cloister or Dynamis, past Promyvion's first floor, or where no
--     route reaches is not accepted, and you are told why (P.refusal). One that fell there, or was on its way when you went in,
--     goes on to where you went in (Promyvion: where you left the first floor): it joins you from there when that is still
--     possible, else it waits and rests there until you are out (goalOf). An area the travel data does not know: the timed trip.
--   * [Bot]BackAt is the route's estimate of when it is with you, kept ahead while it is on its way; it arrives when it really
--     gets there. The "on the way" lines name the route in short.
--   * It makes its way in towns as anywhere. A player in a Mog House is met at the door it went in by.
--   * You change area while it travels: it plans again from where it stands. You leave it behind (a warp, another way out): it
--     makes its own way. One close behind you runs after you over the zone line, as in the other modes; so does one whose
--     only way out is its warp scroll (you board a ship).
--   * Where the game moves you, your members come along as in the other modes: into and out of an arena, an instance and
--     Dynamis, by a portal inside an area, by a scene to a place no way of travel leads to. Inside an arena, an instance and
--     Dynamis they keep up with you as in the other modes.
--   * A fallen member sets off from its Home Point.
--   * One far off in your own area walks in the same way. So does one that follows you and is cut off (you dropped off a
--     ledge); one that only runs behind you keeps running.
--   * No route while it is on its way: it waits where it is and looks again now and then.
--   * Sent home, a bot player walks to a town of its nation, and a squadmate to the nearest safe spot to log out.
--   * It arrives when it gets there, also while you fight. A battlefield that has begun still lets nobody in (v2/arena.lua).
-- What never changes: no arrival before the Hardcore floor (T.floor), a call never restarts a trip that runs, a dismiss ends it.
-----------------------------------
local T = require('modules/custom/lua/call_timer')
local travel = require('modules/custom/lua/bot_travel')
local access = require('modules/custom/lua/travel_ctx')
local route = require('modules/custom/lua/travel_route')

local P = {}

P.WALK_FAR       = 60 -- yalms: a member in your area further than this walks in by the travel layer
P.ASK_AGAIN_S    = 60 -- seconds after which one with no route looks for one again
P.LOST_MAX       = 3  -- new plans in a row that find the body off its route before it gets the timed trip ...
P.LOST_S         = 45 -- ... within this many seconds of each other (longer than travel.LAND_S and ZONE_WAIT_S)
P.FOLLOW_QUICK_S = 20 -- a member this many seconds from where you went runs after you
P.SAME_YALMS     = 5  -- cut off again within P.ASK_AGAIN_S this close to where it set off: the walk did not help
P.DOOR_YALMS     = 10 -- it waits this close to the Mog House door
P.LEFT_TOLD_S    = 30 -- seconds in which the members left behind together are told of once
P.FALLS_MAX      = 2  -- one that falls this often on its way to you stays at its Home Point until you call it again
P.GROUP_S        = 15 -- seconds in which lines of several members about the same thing are told as one ...
P.GROUP_NAMES    = 6  -- ... with this many names
P.JUMP_YALMS     = 30 -- further than this between two turns: the game moved you (a portal, a scene), nobody runs that
P.JUMP_S         = 2  -- seconds between those two turns at most
P.JUMP_KEEP_S    = 30 -- seconds after which it no longer counts
P.STREAM_S       = 180 -- seconds a memory stream stays open (scripts/globals/promyvion.lua): who was with you runs up after you
P.SCENE_S        = 3  -- seconds after a scene in which a change of area is still its doing
P.HERE           = '[Travel]Here' -- the player's local variable: a member has seen it since it came into this area
P.LANDED_YALMS   = 30 -- you came out of a scene this close to a zone line, a Home Point, a dock ...: you travelled
P.LEFT_S         = 5  -- seconds its player is in the world without it before it counts as sent home ...
P.WALK_OFF_S     = 180 -- seconds a squadmate sent home walks at most to a safe place to log out
P.LOG_OUT_S      = 30 -- seconds it sits there first, as a player who logs out
P.GONE_S         = 45 -- ... and seconds that player is nowhere (it may only be loading an area: bots.lua waits as long)
-- the lines of the second Mog House door in gates_data.lua, where a town has two (zone.yaml zmrc and zms4, as the game numbers
-- them): Bastok Markets, Bastok Markets (S)
P.SECOND_DOORS   = { [1668443514] = true, [879979898] = true }

local asked = {}     -- [body id] = { zone, at }: when one with no trip last looked for a way, and to which area
local leftTold = {}  -- [player id] = when it was told that they make their own way
-- [player id] = where that player was last in the open: the way into the arena, instance or Dynamis it is in, or up from
-- Promyvion's first floor (past = true)
local outside = {}
local seen = {}      -- [player id] = { zone, x, y, z, at, jumpAt }: where a member last saw its player, and when that one jumped
local caughtUp = {}  -- [body id] = { at, x, y, z }: when and where it last set off after the player it follows (P.catchUp)
local walksIn = {}   -- [body id] = true: called in its player's area while offline, or told to follow again: it walks in
local stays = {}     -- [body id] = { zone = its player's area, from, at = where it fell }: fell for the last time on its way (P.FALLS_MAX)
local grouped = {}   -- [player id][what] = { at, names, low, high, head }: lines told as one (tellGrouped)
local timed = {}     -- [body id] = the [Bot]BackAt of the timed trip it makes instead (P.timedInstead)

-- where one goes to be with this player: where it stands, or the door of the Mog House it is in (door = true)
P.spotOf = function(player)
    local zone, pos = player:getZoneID(), player:getPos()
    if player:inMogHouse() then
        local doors = {}
        for _, line in ipairs(require('modules/custom/lua/gates_data').gates[zone] or {}) do
            if line.to == zone then
                doors[#doors + 1] = { zone = zone, x = line.px, y = line.py, z = line.pz, door = true }
            end
        end

        if #doors > 0 then
            return doors[#doors > 1 and P.SECOND_DOORS[player:getPreviousZoneLineID()] and 2 or 1]
        end
    end

    return { zone = zone, x = pos.x, y = pos.y, z = pos.z }
end

-- how far this member of the player's area is from there
local function awayFrom(bot, spot)
    local pos = bot:getPos()
    return math.sqrt((pos.x - spot.x) ^ 2 + (pos.y - spot.y) ^ 2 + (pos.z - spot.z) ^ 2)
end

-- the player's access for a member of this level, and in co-op (its keeper is another player) only what both may use
local function ctxOf(player, level, keeper)
    local now = os.time()
    local ctx = access.forPlayer(player, level, nil, now)
    if keeper ~= nil and keeper:getID() ~= player:getID() then
        ctx = access.stricter(ctx, access.forPlayer(keeper, level, nil, now))
    end

    return ctx
end

-- inside a battlefield or an instance
local function shut(who)
    return who:getBattlefield() ~= nil or who:getInstance() ~= nil
end

-- above Promyvion's first floor, or in the Spire over it
local function upstairs(spot)
    return route.spire(spot.zone) or route.pastFirstFloor(spot)
end

-- -> where this player is, and, while no route leads there (an arena, an instance, Dynamis, above Promyvion's first floor),
-- where it went in: a place to wait at, as the door of a Mog House
local function placeOf(player)
    local here, spot = P.spotOf(player), outside[player:getID()]
    if route.atSea(here.zone) then
        return here, nil
    end

    local above = upstairs(here)
    if not above and not shut(player) and not route.closedArea(here.zone) then
        -- (a player that leaves an area stands at its place in the next one a moment before it counts as there)
        if (spot == nil or not here.door) and player:getStatus() ~= xi.status.DISAPPEAR then
            outside[player:getID()] = { zone = here.zone, x = here.x, y = here.y, z = here.z, door = true, outside = true }
        end

        return here, nil
    end

    if spot ~= nil and above then
        spot.upAt = spot.upAt or os.time()
    end

    return here, spot
end

-- -> { res, to, ctx }: the route of this member to the player now; nil: an area the travel data does not know (the timed trip).
-- botZone: its area when it is offline. onFoot: without its warp scroll. goal: not to the player but there (goalOf).
-- unmounted: without a mount
P.wayTo = function(player, id, botZone, onFoot, goal, unmounted)
    local bot = GetPlayerByID(id)
    local to, from, ctx = goal or P.spotOf(player), bot, nil
    if bot ~= nil then
        ctx = ctxOf(player, bot:getMainLvl(), T.keeperOf(bot, player))
    else
        -- (offline: the level its squad record keeps, else the player's)
        local recruits = rawget(xi, 'recruits')
        local kept = type(recruits) == 'table' and recruits.loadState()[id] or nil
        local level = kept ~= nil and tonumber(kept.ml) or 0
        from = travel.placeOf(id, tonumber(botZone))
        ctx = ctxOf(player, level > 0 and level or player:getMainLvl())
    end

    if onFoot then
        local pos = bot:getPos()
        from = { zone = bot:getZoneID(), x = pos.x, y = pos.y, z = pos.z }
    end

    if to.outside then
        access.inTheOpen(ctx)
    end

    if unmounted then
        access.unmounted(ctx)
    end

    placeOf(player) -- (the way in is known from the call on, whoever has seen it there or not)
    local res = travel.plan(from, to, ctx, os.time())
    if not res.ok and bot == nil and from.x ~= nil then
        res = travel.plan({ zone = from.zone, home = from.home }, to, ctx, os.time()) -- (its place is off the known ways: from its area)
    end

    if not res.ok and res.reason == 'unknown' then
        return nil
    end

    return { res = res, to = to, ctx = ctx }
end

-- why a call is not accepted, in words that follow its name
-- onWay: of one that is on its way already, and waits
P.refusalText = function(res, onWay)
    local waits = 'It waits where it is and comes when you are somewhere it can reach.'
    if res.reason == 'battlefield' or res.reason == 'unrealistic' then
        return string.format("can't join you in %s. %s%s", res.name, res.why, onWay and string.format(' %s', waits) or '')
    end

    local ending = onWay and waits or 'Call again from somewhere it can reach.'
    return string.format("can't reach you in %s (%s). %s", res.name, res.why, ending)
end

-- is it on its way already, so that a new call changes nothing? A time still ahead with no trip behind it does not count: that
-- trip was dropped when its player sent it home
P.underWay = function(id)
    local back, trip = T.botVar(id, T.BOT_BACK), travel.get(id)
    return back > os.time() and
        ((trip ~= nil and not trip.own) or T.botVar(id, T.BOT_TRIP) == back or timed[id] == back)
end

-- fell too often on its way: it stays at its Home Point until its player calls it (P.called)
P.waitsForCall = function(id)
    return stays[id] ~= nil
end

P.called = function(id)
    stays[id] = nil
end

-- the words why a call of this member is not accepted, or nil
P.refusal = function(player, id, botZone)
    if tonumber(botZone) == player:getZoneID() or P.underWay(id) then
        return nil
    end

    local way = P.wayTo(player, id, botZone)
    return way ~= nil and not way.res.ok and P.refusalText(way.res) or nil
end

-- Where a member of this player goes now: to it, or to where it went in. coming: it was called, fell, or makes a trip
local function goalOf(player, bot, coming, st)
    local here, spot = placeOf(player)
    if spot == nil then
        return here
    end

    local zone = bot:getZoneID()
    if spot.upAt ~= nil then
        -- nobody goes up alone: only one that is up there already, or that was with you when you went up, while the stream is open
        if st.upAt ~= spot.upAt then
            st.upAt, st.wentUp = spot.upAt, not coming and zone == here.zone
        end

        local pos = bot:getPos()
        local up = route.spire(zone) or
            (zone == here.zone or zone == spot.zone) and upstairs({ zone = zone, x = pos.x, y = pos.y, z = pos.z })
        return (up or (st.wentUp and zone == here.zone and os.time() - spot.upAt <= P.STREAM_S)) and here or spot
    elseif zone == here.zone then
        -- (an arena in the open field: to the place you went in from. In its hall, or inside with you: with you)
        return coming and shut(player) and not shut(bot) and not route.closedArea(zone) and spot or here
    end

    return (coming or xi.v2.arena.closed(player, bot:getID())) and spot or here
end

-- the seconds a fallen member needs from its Home Point to this player; nil: no way is known now
P.fromHome = function(player, bot)
    local here, spot = placeOf(player)
    local to, home = spot or here, travel.homeOf(bot:getID())
    local ctx = ctxOf(player, bot:getMainLvl(), T.keeperOf(bot, player))
    if to.outside then
        access.inTheOpen(ctx)
    end

    local res = travel.plan(home, to, ctx, os.time())
    return res.ok and math.ceil(res.total) or nil
end

-- Several members make one way together: the first line is told at once, those of the others within P.GROUP_S seconds as one.
-- what: the lines that go together. head: how the one line begins. left: seconds each still needs, or nil
local function tellGrouped(player, what, line, head, name, left)
    local id = player:getID()
    grouped[id] = grouped[id] or {}
    local group = grouped[id][what]
    if group == nil then
        grouped[id][what] = { at = os.time(), names = {}, had = { [name] = true }, head = head }
        player:printToPlayer(line, xi.msg.channel.SYSTEM_3)
        return
    elseif group.had[name] then
        return
    end

    group.had[name] = true
    table.insert(group.names, name)
    if left ~= nil then
        group.low, group.high = math.min(group.low or left, left), math.max(group.high or left, left)
    end
end

-- the groups whose time is over are told
local function endGroups(now)
    for id, groups in pairs(grouped) do
        local player = GetPlayerByID(id)
        for what, group in pairs(groups) do
            if player == nil or now - group.at > P.GROUP_S then
                groups[what] = nil
            end

            if player ~= nil and now - group.at > P.GROUP_S and #group.names > 0 then
                local more = #group.names - P.GROUP_NAMES
                local names = table.concat(group.names, ', ', 1, math.min(#group.names, P.GROUP_NAMES))
                local text = more > 0 and string.format('%s: %s and %d more', group.head, names, more) or string.format('%s: %s', group.head, names)
                player:printToPlayer(group.high ~= nil and string.format('%s (%s at most).', text, T.about(group.high)) or string.format('%s.', text),
                    xi.msg.channel.SYSTEM_3)
            end
        end

        if next(groups) == nil then
            grouped[id] = nil
        end
    end
end

-- what the travel layer tells, in words for the player, and in the member's own party when it is with the player
local function onTripEvent(trip, event, info)
    if trip.data.after then
        trip.data.failed = trip.data.failed or event == 'stuck'
        return
    end

    local player = GetPlayerByID(trip.data.player)
    if player == nil then
        return
    end

    local bot = GetPlayerByID(trip.id)
    trip.data.name = bot ~= nil and bot:getName() or trip.data.name
    local name = trip.data.name or 'Your party member'
    local left = info.after ~= nil and math.max(0, info.after - os.time()) + math.ceil(trip.res.walkIn) or 0
    local line, says = nil, nil
    if event == 'landing' and not trip.data.quiet and trip.data.landTold ~= info.zone then
        trip.data.landTold = info.zone
        local where = route.name(info.zone)
        tellGrouped(player, string.format('landing %s', where), string.format('%s has arrived in %s.', name, where),
            string.format('Also in %s now', where), name)
    elseif event == 'rerouted' and info.before == nil then
        tellGrouped(player, 'again', string.format('%s is on the way again: %s.', name, T.about(left)), 'Also on the way again', name, left)
        says = T.sayText(left, nil, 'On my way again')
    elseif event == 'rerouted' and not trip.data.quiet and math.abs(info.after - info.before) >= 60 then
        tellGrouped(player, 'course', string.format('%s changes course: %s.', name, T.about(left)), 'Also changing course', name, left)
        says = T.sayText(left, nil, 'Changing course')
    elseif event == 'detour' then
        local why = info.mob ~= nil and string.format("can't get past %s", info.mob) or 'finds no way there'
        tellGrouped(player, why, string.format('%s %s and takes another way: %s.', name, why, T.about(left)), 'Also going round', name, left)
        says = T.sayText(left, nil, 'I have to go round')
    elseif event == 'clear' then
        says = 'I can get through now, on my way again.'
    elseif event == 'blocked' and info.res ~= nil then
        -- (asked again every P.ASK_AGAIN_S: said once)
        if info.res.reason ~= 'unknown' and trip.data.refused ~= info.res.why then
            trip.data.refused = info.res.why
            tellGrouped(player, string.format('refused %s', info.res.why), string.format('%s %s', name, P.refusalText(info.res, true)),
                'It is the same for', name)
        end
    elseif event == 'blocked' and info.mob ~= nil then
        line = string.format("%s can't get past %s and waits %s. Come closer to help, or dismiss it.", name, info.mob, info.words)
        says = string.format("I can't reach you because of %s. Could you come and help me?", info.mob)
    elseif event == 'blocked' then
        line = string.format("%s can't find its way %s. %s", name, info.words, trip.phase == 'away' and 'It will take a while longer.' or
            string.format('It waits there%s.', info.away ~= nil and string.format(', about %d yalms from you', info.away) or ''))
    end

    if line ~= nil then
        player:printToPlayer(line, xi.msg.channel.SYSTEM_3)
    end

    if says ~= nil and bot ~= nil and T.withPlayer(player, trip.id) then
        BotChat(trip.id, T.CHAT_PARTY, says)
    end
end

-- [Bot]BackAt follows its trip: the route's estimate from now, never before its keeper's Hardcore floor
local function keepBack(player, id, seconds)
    T.setBotVar(id, T.BOT_BACK, math.max(os.time() + math.ceil(seconds), T.floor(player, id)))
end

-- the timed trip from here, as in the other modes: its trip failed again and again, or no route is known. One that runs, or is
-- over, stays as it is: asked again every turn it would never arrive. -> true when it begins now
P.timedInstead = function(bot, leader, why)
    local id = bot:getID()
    travel.cancel(id, why)
    if timed[id] ~= nil and timed[id] == T.botVar(id, T.BOT_BACK) then
        return false
    elseif leader ~= nil then
        keepBack(leader, id, T.seconds(leader))
        timed[id] = T.botVar(id, T.BOT_BACK)
    end

    return true
end

-- it sets off to this player (way: P.wayTo; a way with no route: it waits where it is). -> its trip
P.setOff = function(player, id, way)
    local now = os.time()
    walksIn[id], stays[id] = nil, nil
    local trip = travel.start(id, way.res,
    {
        to      = way.to,
        ctx     = way.ctx,
        now     = now,
        onEvent = onTripEvent,
        data    = { player = player:getID(), askedAt = now, unseen = GetPlayerByID(id) == nil },
    })
    if way.res.ok then
        keepBack(player, id, way.res.total)
    else
        onTripEvent(trip, 'blocked', { res = way.res })
    end

    return trip
end

-- the player's own call to a member in the same area: far off, it walks in (offline: once it is there, follows)
P.walkOver = function(player, id)
    local bot = GetPlayerByID(id)
    walksIn[id] = bot == nil or nil
    if bot == nil or travel.travelling(id) or awayFrom(bot, P.spotOf(player)) <= P.WALK_FAR then
        return
    end

    local way = P.wayTo(player, id)
    if way ~= nil and way.res.ok then
        P.setOff(player, id, way)
    end
end

-- Where this player is now, noted at every turn of a member in its area: did it jump there (P.comesAlong)? Either between two
-- looks, or through a loading screen that ends in the same area (P.HERE is gone then, as all local variables are). A warp to a
-- Home Point there is no such jump
local function look(player, now)
    local id, zone, pos = player:getID(), player:getZoneID(), player:getPos()
    local last = seen[id]
    if last ~= nil and last.zone ~= zone then
        last = nil
    elseif last ~= nil and last.at == now then
        return
    end

    local loaded = player:getLocalVar(P.HERE) == 0
    if loaded then
        player:setLocalVar(P.HERE, 1)
    end

    local jumped = last ~= nil and (loaded or now - last.at <= P.JUMP_S) and
        (pos.x - last.x) ^ 2 + (pos.z - last.z) ^ 2 > P.JUMP_YALMS ^ 2 and
        not route.nearPoint(zone, pos, P.LANDED_YALMS, 'hp')
    seen[id] = { zone = zone, x = pos.x, y = pos.y, z = pos.z, at = now, jumpAt = jumped and now or last ~= nil and last.jumpAt or nil }
end

-- Do the members with this player keep up with it as in the other modes (pace.lua)? In an arena, an instance and Dynamis, and
-- where the game moved it inside its area a moment ago (a portal, a scene)
P.comesAlong = function(player)
    if shut(player) or route.closedArea(player:getZoneID()) then
        return true
    end

    local last = seen[player:getID()]
    return last ~= nil and last.jumpAt ~= nil and os.time() - last.jumpAt <= P.JUMP_KEEP_S
end

-- Did the game move this player out of the member's area: out of an arena, an instance or Dynamis, or by a scene to where no way
-- of travel puts anybody? Its members come along then, as in the other modes. st.saw: follows()
local function movedByGame(bot, player, st)
    local saw = st.saw ~= nil and st.saw.player == player:getID() and st.saw or nil
    if route.closedArea(bot:getZoneID()) or (saw ~= nil and saw.shut) then
        return true
    end

    return saw ~= nil and saw.scene and st.landedAt ~= nil and not route.nearPoint(player:getZoneID(), st.landedAt, P.LANDED_YALMS)
end

-- One that follows this player and is cut off from it (you dropped off a ledge) goes after it by the travel layer, which takes
-- a ledge down as a player does. It still counts as with the player: no time of arrival, no word, no way by its scroll, no rest,
-- and a fight or the first thing in its way ends the trip (follows). It rides only when you do: it is a few yalms. -> false: it
-- tried from here a moment ago, or no route leads there
P.catchUp = function(player, bot)
    local id, now, pos = bot:getID(), os.time(), bot:getPos()
    local last = caughtUp[id]
    if travel.travelling(id) or not travel.ready(now) then
        return true
    elseif last ~= nil and now - last.at < P.ASK_AGAIN_S and awayFrom(bot, last) <= P.SAME_YALMS then
        return false
    elseif last ~= nil and last.failed and awayFrom(player, last.you) <= P.SAME_YALMS then
        return false -- (you have not moved: no way there from anywhere else either)
    end

    caughtUp[id] = { at = now, x = pos.x, y = pos.y, z = pos.z, you = player:getPos() }
    local way = P.wayTo(player, id, nil, nil, nil, not player:hasStatusEffect(xi.effect.MOUNTED))
    if way == nil or not way.res.ok or way.res.arrivalStretch > 0 then
        return false -- (nor by way of another area: it is only a few yalms)
    end

    local data = { player = player:getID(), askedAt = now, after = true }
    local trip = travel.start(id, way.res, { to = way.to, now = now, onEvent = onTripEvent, data = data })
    trip.rest = { on = false, at = math.huge }
    return true
end

-- is one that went after its player (P.catchUp) away from where it was cut off, with a straight way to that player? It follows then
local function pastTheGap(bot, player)
    local guard, from = xi.navguard, caughtUp[bot:getID()]
    if guard == nil or from == nil or awayFrom(bot, from) <= P.SAME_YALMS then
        return false
    end

    local me, you = bot:getPos(), player:getPos()
    return guard.segClear(bot, me, you) == true and guard.walkClear(bot, me, you) == true
end

-- where a member on its way is held up, or nil
P.heldUp = function(id)
    local trip = travel.get(id)
    if stays[id] ~= nil then
        return 'fell twice on its way, waits for your call'
    elseif trip == nil or trip.own then
        return nil
    elseif trip.phase == 'blocked' then
        return 'held up, no way to you yet'
    end

    return travel.waiting(trip) and 'held up on its way to you' or nil
end

-- how long it takes, with its route in short: "<name> is on the way: about 3 min (...)"
P.wayAbout = function(id, left)
    local trip = travel.get(id)
    if trip == nil or trip.res == nil then
        return T.about(left)
    end

    return string.format('%s (%s)', T.about(left), trip.res.summary)
end

-- sent home by its player, a bot player goes as it came: an errand of its own (travel.go) to a town of its nation, with the
-- access that player shared with it
local function walkHome(bot, player)
    local life = require('modules/custom/lua/bots_life')
    local place = not T.inTown(bot) and life.homePlace(bot) or nil
    if place ~= nil and not travel.travelling(bot:getID()) then
        local ctx = player ~= nil and ctxOf(player, bot:getMainLvl()) or nil
        travel.go(bot, place, { ctx = ctx, rot = place.rot })
    end
end

-- sent home, a squadmate logs out in a safe place (P.logsOff): where it stands when no monster lives there,
-- else the nearest such place of the area, on foot. -> 'busy' (others look for their way: ask again), true: on its way there,
-- false: it logs out here
P.walkSafe = function(bot, player)
    if not bot:isAlive() or shut(bot) then
        return false
    elseif not travel.ready() then
        return 'busy'
    end

    return travel.goSafe(bot, { ctx = player ~= nil and ctxOf(player, bot:getMainLvl()) or nil }) ~= nil
end

-- its way out is over: it logs out, or it is called again. r: its run time record (squad_recruits.lua)
P.staysOn = function(id, r)
    if r.walkOff ~= nil and travel.onErrand(id) then
        travel.cancel(id, 'over')
    end

    if r.sitsTill ~= nil then
        BotHeal(id, false)
    end

    r.walkOff, r.sitsTill = nil, nil
end

-- in its safe place it sits for P.LOG_OUT_S, then it logs out. At once in a Mog House, a battlefield or an instance, where it
-- cannot sit (dead, poisoned), and when something stands it up. -> true: it sits
local function sitsOut(id, bot, r, now)
    if r.sitsTill == nil then
        if bot:inMogHouse() or bot:getBattlefield() ~= nil or bot:getInstance() ~= nil then
            return false
        end

        -- (an avatar or a spirit out would stand it up)
        if bot:getMainJob() == xi.job.SMN and bot:getPet() ~= nil then
            bot:despawnPet()
        end

        if not BotHeal(id, true) then
            return false
        end

        r.sitsTill = now + P.LOG_OUT_S
    end

    return now < r.sitsTill and bot:hasStatusEffect(xi.effect.HEALING)
end

-- (squad_recruits.lua, a squadmate out of the party) sent home (r.sent), it logs out in a safe place (P.walkSafe), where it is
-- held up, or after P.WALK_OFF_S on its way. -> true: no log out yet
P.logsOff = function(id, bot, player, r, now)
    local sent = r.sent and bot ~= nil
    r.sent = nil
    if sent then
        local walks = P.walkSafe(bot, player)
        if walks == 'busy' then
            r.sent = true
            return true
        end

        r.walkOff = now + (walks and P.WALK_OFF_S or 0)
    end

    if r.walkOff ~= nil and bot ~= nil then
        local walks = travel.onErrand(id)
        if walks and now < r.walkOff then
            return true
        elseif walks then
            travel.cancel(id, 'over')
        end

        if sitsOut(id, bot, r, now) then
            return true
        end
    end

    P.staysOn(id, r)
    return false
end

-- A member with no trip, its player in another area or far off in this one: does it set off? -> its trip, or nil: it comes as in
-- the other modes. back: its [Bot]BackAt (above 0: it was called, or its trip was dropped on the way). goal: goalOf
local function setsOff(bot, leader, goal, same, back, now, st)
    local id = bot:getID()
    if not same and back <= 0 and not goal.outside and movedByGame(bot, leader, st) then
        return nil
    end

    local way = P.wayTo(leader, id, nil, nil, goal)
    if way == nil or not way.res.ok then
        print(string.format('[bots-travel] %s has no way to %s in area %d (%s)', bot:getName(), leader:getName(),
            leader:getZoneID(), way ~= nil and way.res.reason or 'unknown'))
        -- (called: it waits where it is and looks again. Left behind: it comes along)
        return way ~= nil and back > 0 and P.setOff(leader, id, way) or nil
    end

    if same or back > 0 or goal.outside then
        return P.setOff(leader, id, way)
    end

    -- left behind where only its scroll leads out (you took an arena's exit, which no route has): it comes along
    if way.res.stretches[1] ~= nil and way.res.stretches[1].how == 'scroll' then
        local walk = P.wayTo(leader, id, nil, true)
        if walk == nil or not walk.res.ok then
            return nil
        end
    end

    -- left behind: one close by runs after its player
    local close = way.res.total <= P.FOLLOW_QUICK_S
    for _, st in ipairs(way.res.stretches) do
        close = close and st.mode ~= 'warp'
    end

    if close then
        return nil
    end

    -- (one line for all of them: its own lines on the way stay unsaid, except that it is held up)
    local trip = P.setOff(leader, id, way)
    trip.data.quiet = true
    if now - (leftTold[leader:getID()] or 0) >= P.LEFT_TOLD_S then
        leftTold[leader:getID()] = now
        leader:printToPlayer(string.format('%s makes its own way to you: %s. So do any others you left behind.', bot:getName(),
            P.wayAbout(id, way.res.total)), xi.msg.channel.SYSTEM_3)
    end

    return trip
end

-- its way again from where it stands, to where its player is now (goal: goalOf)
local function planAgain(bot, leader, trip, goal)
    local id = bot:getID()
    trip.data.player, trip.data.askedAt = leader:getID(), os.time()
    local ctx = ctxOf(leader, bot:getMainLvl(), T.keeperOf(bot, leader))
    if goal.outside then
        access.inTheOpen(ctx)
    end

    local res = travel.reroute(bot, goal, ctx)
    if res.ok then
        trip.data.refused = nil
        keepBack(leader, id, res.total)
    elseif res.reason == 'unknown' then
        P.timedInstead(bot, leader, 'unknown')
    end
end

-- It fell on its way: its player is told, once a fall. It goes on when it is raised, or starts again from its Home Point, but not
-- for ever: the last time it stays there until it is called again or its player is in another area
local function falls(bot, leader, trip)
    local id, data = bot:getID(), trip.data
    if data.down or data.after or bot:getHP() > 0 then -- (a body between two areas counts as dead)
        return
    end

    data.down, data.falls = true, (data.falls or 0) + 1
    local name, where = bot:getName(), route.name(bot:getZoneID())
    if data.falls >= P.FALLS_MAX then
        travel.cancel(id, 'fell')
        stays[id] = { zone = leader:getZoneID(), from = bot:getZoneID(), at = bot:getPos() }
        local line = '%s fell again on its way to you, in %s. Unless raised, it stays at its Home Point: call it when you want it to try again.'
        leader:printToPlayer(string.format(line, name, where), xi.msg.channel.SYSTEM_3)
    elseif bot:getZoneID() ~= leader:getZoneID() then
        leader:printToPlayer(string.format('%s fell in %s on its way to you. Unless raised, it starts again from its Home Point.', name, where),
            xi.msg.channel.SYSTEM_3)
    end
end

-- One turn of a living member that follows this player: see P.turn
local function follows(bot, leader, st)
    local id, zone, now = bot:getID(), leader:getZoneID(), os.time()
    travel.settleHome(id)
    local trip = travel.get(id)
    local stay = stays[id]
    local raised = stay ~= nil and stay.from == bot:getZoneID() and bot:checkDistance(stay.at) <= P.DOOR_YALMS
    if stay ~= nil and stay.zone == zone and bot:getZoneID() ~= zone and not raised then
        if T.botVar(id, T.BOT_BACK) ~= 0 then
            T.setBotVar(id, T.BOT_BACK, 0) -- (its fall gave it a time to be back)
        end

        return 'holds'
    end

    stays[id] = nil
    if trip ~= nil then
        trip.data.player, trip.data.down = leader:getID(), nil
    end

    local coming = T.botVar(id, T.BOT_BACK) > 0 or (trip ~= nil and not trip.data.after)
    if bot:getZoneID() == zone then
        look(leader, now)
        local inside = shut(leader)
        if leader:isInEvent() then
            st.sceneAt = now
        end

        -- (the scene is over a moment before its player is gone)
        st.saw, st.landedAt = { player = leader:getID(), shut = inside, scene = now - (st.sceneAt or 0) <= P.SCENE_S }, nil
        -- one is in a battlefield or an instance and the other is not: who goes in and comes out is v2/arena.lua's matter (one
        -- on its way to an arena in the open field gets there first)
        if shut(bot) ~= inside then
            if not inside or not coming or route.closedArea(zone) then
                travel.cancel(id, 'arena')
                -- (told that it stays outside, among the monsters of an open field: it rests and fights back)
                if inside and st.arenaTold and not route.closedArea(zone) and xi.v2.arena.closed(leader, id) then
                    st.waitsAt = now
                    return 'holds'
                end

                return nil
            end
        elseif inside and T.botVar(id, T.BOT_BACK) > 0 then
            travel.cancel(id, 'arena')
            trip = nil
            T.arrived(leader, bot) -- (it was on its way when it came in with you)
        elseif trip ~= nil and route.closedArea(zone) then
            travel.cancel(id, 'arena')
            T.arrived(leader, bot)
            return nil
        end
    elseif st.landedAt == nil or st.landedAt.zone ~= zone then
        local pos = leader:getPos()
        st.landedAt = { zone = zone, x = pos.x, y = pos.y, z = pos.z }
    end

    -- (a loading screen between two areas is no jump inside one)
    if seen[leader:getID()] ~= nil and seen[leader:getID()].zone ~= zone then
        seen[leader:getID()] = nil
    end

    -- from here on, all is about where it goes: its player, or the way in (goalOf)
    local spot = goalOf(leader, bot, coming, st)
    zone = spot.zone
    local same = bot:getZoneID() == zone
    local away = same and awayFrom(bot, spot) or math.huge
    if spot.outside and not spot.told and (spot.upAt ~= nil or (trip ~= nil and xi.v2.arena.closed(leader, id))) then
        spot.told = true -- (one line for all of them)
        leader:printToPlayer(string.format('%s goes on to where you went in and waits there. So do any others on their way.',
            bot:getName()), xi.msg.channel.SYSTEM_3)
    end

    -- it has no trip: with its player, or left behind
    if trip == nil then
        local near = same and away <= (spot.door and P.DOOR_YALMS or P.WALK_FAR)
        if near then
            asked[id], walksIn[id] = nil, nil
            if spot.outside then
                st.waitsAt = now
                T.arrived(leader, bot) -- (at the way in: it goes in from here when it still can)
            end
        end

        local back = not near and T.botVar(id, T.BOT_BACK) or 0
        local last = asked[id]
        if back > 0 and (T.botVar(id, T.BOT_TRIP) == back or timed[id] == back) then
            -- (its job-change trip, bot_job_request.lua, or the timed one: as in the other modes, but never up a stream alone)
            return (spot.upAt ~= nil or (spot.door and same)) and 'holds' or nil
        elseif
            near or
            (same and not spot.door and back <= 0 and not walksIn[id]) or
            (not same and back <= 0 and route.closedArea(zone)) or
            (last ~= nil and last.zone == zone and now - last.at < P.ASK_AGAIN_S)
        then
            return spot.door and (same or spot.outside) and 'holds' or nil
        elseif not travel.ready(now) then
            st.awaySince = not same and (st.awaySince or now) or nil -- (bots.lua: the seconds before it runs after you count)
            return 'holds'
        end

        asked[id] = { zone = zone, at = now }
        trip = setsOff(bot, leader, spot, same, back, now, st)
        if trip == nil then
            -- (called, and no trip: an area the travel data does not know, the timed one)
            return spot.door and (same or (spot.outside and (back <= 0 or spot.upAt ~= nil))) and 'holds' or nil
        end
    end

    -- it was only cut off from you: a fight comes first, and what stops it or takes you further is no matter for this trip
    if
        trip.data.after and
        (trip.data.failed or not same or P.comesAlong(leader) or travel.fighting(bot) or T.fighting(leader) or pastTheGap(bot, leader))
    then
        if trip.data.failed and caughtUp[id] ~= nil then
            caughtUp[id].failed = true
        end

        travel.cancel(id, 'after')
        return nil
    end

    -- it met you on the way
    if trip.phase ~= 'walk' and trip.phase ~= 'landing' and away <= travel.NEAR_YALMS then
        travel.cancel(id, 'met')
        T.arrived(leader, bot)
        return nil
    end

    -- its player changed area, no way was found a while ago, or it was offline when it set off (only its area was known then):
    -- planned again (not aboard a ship that has left: once it lands)
    if trip.to.zone ~= zone or trip.data.unseen or (trip.phase == 'blocked' and now - trip.data.askedAt >= P.ASK_AGAIN_S) then
        if not travel.aboard(trip, now) then
            if not travel.ready(now) then
                return 'holds'
            end

            trip.data.unseen = nil
            planAgain(bot, leader, trip, spot)
        end
    end

    local turn = nil
    if not same and (trip.phase == 'landing' or trip.phase == 'walk') then
        if trip.phase == 'landing' and now - trip.landAt < travel.LAND_S then
            return 'moves' -- (changing area)
        end

        turn = 'lost' -- (it did not get into that area)
    elseif trip.phase == 'blocked' or not travel.travelling(id) then
        -- (in sight of you it follows as any other)
        if travel.travelling(id) and away > P.WALK_FAR then
            travel.waits(bot, trip, travel.fighting(bot), now)
            return 'holds'
        end

        travel.cancel(id, 'here')
        return nil
    elseif trip.phase == 'away' then
        turn = travel.step(bot, travel.fighting(bot), now)
    else
        turn = travel.walk(bot, spot.door and spot or leader, travel.fighting(bot) or T.walkInWait(bot, leader), now)
    end

    if turn == 'arrived' then
        T.arrived(leader, bot)
        return spot.door and 'holds' or nil
    elseif turn == 'lost' and not travel.ready(now) then
        return 'holds'
    elseif turn == 'lost' then
        -- (lost again and again right after a new plan: the timed trip from here)
        local lost = trip.data.lost
        local n = lost ~= nil and now - lost.at <= P.LOST_S and lost.n + 1 or 1
        trip.data.lost = { n = n, at = now }
        if n > P.LOST_MAX then
            print(string.format('[bots-travel] %s is off its route again and again in area %d: the timed trip instead', bot:getName(),
                bot:getZoneID()))
            P.timedInstead(bot, leader, 'lost')
            return nil
        end

        planAgain(bot, leader, trip, spot)
        return 'moves'
    elseif turn == 'zoning' then
        return 'ends'
    end

    -- no way on from here though the route has one, a fault of the walking map: the timed trip, not a wait without end
    if trip.phase == 'away' and trip.leg ~= nil and trip.leg.told then
        P.timedInstead(bot, leader, 'no way')
        return nil
    end

    -- (it arrives when it really gets there: the estimate is kept ahead of it)
    if trip.phase == 'away' and T.botVar(id, T.BOT_BACK) < now + 10 then
        keepBack(leader, id, travel.remaining(trip, now) + trip.res.walkIn + 30)
    end

    return turn == 'hold' and 'holds' or 'moves'
end

-- it waits where you went in: hurt or low on MP it sits down there
local function rests(bot, st, waits)
    local mp = bot:getMaxMP() > 0 and bot:getMPP() or 100
    local tired = waits and not travel.fighting(bot) and math.min(bot:getHPP(), mp) < travel.REST_UNTIL
    if tired or st.sits then
        BotHeal(bot:getID(), tired) -- (every turn: a change of level stands it up)
        st.sits = tired
    end
end

-- One turn of a bot (bots.lua think), before anything else of its own. leader: the player it follows, st: its state there.
-- -> 'moves' (moved by its trip: nothing else this turn), 'holds' (the same, and it stands and only fights back), 'ends' (it
-- changes area or logs out: no next turn of this brain) or nil: no trip, its turn goes on as in the other modes
P.turn = function(bot, leader, st)
    local id, now = bot:getID(), os.time()
    local trip = travel.get(id)
    endGroups(now)
    -- no player to follow: is it gone? Its player may be in the world without it (sent home), or nowhere (loading an area)
    local gone = false
    if leader ~= nil then
        st.aloneAt, st.withPlayer = nil, leader:getID()
    else
        local player = GetPlayerByID(st.withPlayer or trip ~= nil and trip.data.player or 0)
        local nowhere = player == nil
        if st.aloneAt == nil or st.nowhere ~= nowhere then
            st.aloneAt, st.nowhere = now, nowhere
        end

        -- (an alliance that plays on without that player waits for it far longer: alliance.lua A.waitFor)
        local wait = nowhere and P.GONE_S or P.LEFT_S
        if nowhere and xi.alliance ~= nil and xi.alliance.waitFor ~= nil then
            wait = math.max(wait, xi.alliance.waitFor(bot))
        end

        gone = now - st.aloneAt >= wait
    end

    if trip ~= nil and trip.own and leader == nil and bot:getPartySize() <= 1 then
        local errand = travel.turn(bot, now)
        if errand == 'zoning' then
            return 'ends'
        end

        if errand == nil then
            return xi.v2.member.heldBy(bot) ~= nil and 'holds' or nil -- (at its safe place: it logs out)
        end

        return errand == 'fight' and 'holds' or 'moves'
    elseif trip ~= nil and (trip.own or gone or st.mode ~= 'follow') then
        -- (an errand of its own ends when it is in a party; a trip to its player when that one is gone or it is told to stay)
        travel.cancel(id, trip.own and 'party' or 'left')
        trip = nil
    end

    if leader == nil then
        if trip ~= nil and now - st.aloneAt > P.GONE_S then
            travel.waits(bot, trip, travel.fighting(bot), now)
            return 'holds'
        elseif trip ~= nil then
            return travel.fighting(bot) and 'holds' or 'moves' -- (its player loads another area)
        elseif xi.v2.member.heldBy(bot) ~= nil and st.hunt == nil and st.bf == nil then
            -- (a squadmate has no plans of its own: it joins, or logs out, P.logsOff. In a bot's party it
            -- does what that party does)
            return bot:isAlive() and 'holds' or nil
        elseif gone and st.withPlayer ~= nil and bot:getPartySize() <= 1 and bot:isAlive() and not bot:isEngaged() then
            -- its player sent it home, or left
            local player = GetPlayerByID(st.withPlayer)
            st.withPlayer = nil
            walkHome(bot, player)
            return travel.travelling(id) and 'moves' or nil
        end

        return nil
    elseif st.mode ~= 'follow' then
        walksIn[id] = true -- (told to follow again from far off, it walks in)
        rests(bot, st, false)
        return nil
    elseif not bot:isAlive() then
        if trip ~= nil then
            falls(bot, leader, trip)
        end

        return nil
    end

    local answer = follows(bot, leader, st)
    rests(bot, st, answer == 'holds' and st.waitsAt == now)
    return answer
end

-- The route data loads here, with the first tick, and not at the first call. A route point the walking table does not know (a
-- zone line moved since it was made): run the generators again (modules/custom/tools/TRAVEL_DATA.md)
local unknown = 0
for _, point in ipairs(route.routePoints()) do
    unknown = unknown + (point.point == nil and 1 or 0)
end

route.regionOf(xi.zone.SOUTHERN_SAN_DORIA, 0, 0, 0)
print(string.format('[bots-travel] realistic travel is on (%d route points without walking distances)', unknown))

return P
