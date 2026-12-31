-----------------------------------
-- The call/death timer: travel time (2026-12-19, the owner's decisions; the fixed delay of the travel-time design)
--
-- The timer is the time a member takes to reach you: after you call or invite it, or after it fell. It is a delay before
-- it arrives, never a wait before you may call. It holds for every member that comes to you as a character: a
-- squadmate, a recruited bot player and a bot player you invited.
--   * How they come to you (main.SQUAD_TRAVEL; the launcher's RULES > Squad > When you call): 0 no wait, 1 timed (the
--     default), 2 realistic. Timed: the launcher's "Call/death timer" (squad_config.lua call_cooldown_min, 0-30 minutes,
--     default 5) is the trip. Realistic: they make the trip for real, towns included (travel_party.lua, T.realistic).
--   * A call or an invite in the field is accepted at once (T.arrive). A member in another area (or offline: it logs in
--     where it was) joins your party where it is and arrives when its trip is over: bots.lua's zone follow brings it
--     (xi.bots.backReady). One in your area walks over, no trip. A trip that runs is never restarted or made longer; a
--     dismiss ends it (T.dismissed), and the next call is a full trip again.
--   * A fallen member's trip starts when it heads home to its Home Point (T.homeTrip): after its wait for a Raise, or at
--     once when you call it (T.releaseOnCall) or release it. A Raise brings it back where it fell, at once.
--   * No member arrives while you, your party or your alliance fight, called or fallen, at timer 0 too: it arrives once
--     the fight is over. A trip due more than T.FIGHT_HOLD_S ago no longer waits for a fight. Realistic: no fight holds it,
--     it arrives when it gets there (T.fightHolds).
--   * Iron, Steel and Silver ([HC]Mode 1-3, and permadeath Randomized) travel T.HC_FALL_S at the least after a fall, in
--     towns too (T.floor).
--   * Towns (zones of type city): no trip, and entering one ends every trip (late/call_timer_town.lua T.clearAll, and
--     backReady for the bots of your party), apart from the Hardcore floor and a bot's job-change trip.
--
-- Where the times are kept (all os.time(), 0 = none):
--   the trip: on the member's own character, [Bot]BackAt (read and written while it is offline too: GetCharVar / SetCharVar
--   by id). It is the one arrival time of a member.
--   its call and its fall (the moment its trip home started): for a squad row on its owner,
--   SQUAD_CALLED_<mate id> and SQUAD_FELL_<mate id> (clock_guard.lua reads them too); for any other member on itself, [Bot]CalledAt and [Bot]FellAt. The fall gives the Hardcore floor.
--
-- A library: loaded with require('modules/custom/lua/call_timer') by the files that use it (one copy), not through
-- init.txt. Reads squad_config.lua at most every T.CONFIG_EVERY seconds, main.SQUAD_TRAVEL once (a change needs a map
-- server restart).
-----------------------------------
xi = xi or {}
xi.callTimer = xi.callTimer or {}
local T = xi.callTimer

T.HC_FALL_S    = 120 -- Iron, Steel, Silver: the trip after a fall, at the least (the old SQUAD_FALLEN_WAIT_MIN default)
T.MAX_MIN      = 30
T.DEFAULT_MIN  = 5
T.CONFIG       = 'modules/custom/lua/squad_config'
T.CONFIG_EVERY = 10
T.BOT_CALLED   = '[Bot]CalledAt'
T.BOT_FELL     = '[Bot]FellAt'
T.BOT_BACK     = '[Bot]BackAt'
T.BOT_TRIP     = '[Bot]JobTrip'  -- (bot_job_request.lua) the [Bot]BackAt of a job-change trip: a town does not end it
T.DEAD_IN      = 'CT_DEAD_IN'     -- local var: 1 on a member that logged in dead (late/call_timer_town.lua)
T.HOME_TRIP    = '[Bot]HomeTrip' -- 1 while a fallen member is on its way to its Home Point (Dynamis: late/dynamis_squad_mates.lua)
T.FIGHT_HOLD_S = 1800
T.REAL_MAX_S   = 3 * 3600 -- (realistic) the longest trip ahead a clock check keeps

local cache = { at = nil, sec = nil }
local mode, party = nil, nil -- (T.realistic) main.SQUAD_TRAVEL as first read, and travel_party.lua

-- realistic travel: travel_party.lua, nil in the other two modes (its files load in this one only)
T.realistic = function()
    if mode == nil then
        local main = xi.settings and xi.settings.main or {}
        mode, party = tonumber(main.SQUAD_TRAVEL) or 1, nil
        if mode == 2 then
            local ok, file = pcall(require, 'modules/custom/lua/travel_party')
            if ok then
                party = file
            else
                mode = 1
                print(string.format('[call_timer] realistic travel is off, timed instead: %s', tostring(file)))
            end
        end
    end

    return party
end

-- the launcher's call/death timer, in seconds, without the town rule (a bot's job trip is travel even from a town)
T.baseSeconds = function()
    local now = os.time()
    if cache.sec ~= nil and cache.at ~= nil and now >= cache.at and now - cache.at < T.CONFIG_EVERY then
        return cache.sec
    end

    local ok, c = pcall(function()
        package.loaded[T.CONFIG] = nil
        return require(T.CONFIG)
    end)
    local minutes = ok and type(c) == 'table' and tonumber(c.call_cooldown_min) or T.DEFAULT_MIN
    -- (the launcher shows the timer in the timed mode only)
    if T.realistic() ~= nil then
        minutes = T.DEFAULT_MIN
    elseif mode == 0 then
        minutes = 0
    end

    cache.at, cache.sec = now, math.max(0, math.min(T.MAX_MIN, minutes)) * 60
    return cache.sec
end

-- (tests, or the launcher wrote a new value) read squad_config.lua and the mode again at the next look
T.forget = function()
    cache.at, cache.sec, mode, party = nil, nil, nil, nil
end

-- the longest trip ahead that is real (a clock check clears one further ahead)
T.maxTrip = function()
    return T.realistic() ~= nil and T.REAL_MAX_S or T.MAX_MIN * 60
end

-- is the player in a town (a zone of type city: the capitals, Jeuno, Selbina, Mhaura, Norg, Kazham, Rabao ...)?
T.inTown = function(player)
    local ok, mask = pcall(function()
        return player:getZone():getTypeMask()
    end)

    if not ok or type(mask) ~= 'number' then
        return false
    end

    local city = type(xi.zoneType) == 'table' and tonumber(xi.zoneType.CITY) or 1
    return bit.band(mask, city) ~= 0
end

-- does a member come to this player at once, with no trip: in a town (realistic: it makes its way there as anywhere)
T.atOnce = function(player)
    return T.realistic() == nil and T.inTown(player)
end

-- the trip for this player: 0 in a town
T.seconds = function(player)
    if player ~= nil and T.atOnce(player) then
        return 0
    end

    return T.baseSeconds()
end

-- Iron, Steel or Silver ([HC]Mode 1-3, modules/custom/late/hardcore.lua), or a Randomized character made with permadeath
-- ([HC]Mode 4 with [HC]Perma 1: it "falls like Silver"; the owner, 2026-12-19)
T.hardcore = function(player)
    local ok, mode = pcall(player.getCharVar, player, '[HC]Mode')
    mode = ok and tonumber(mode) or 0
    if mode == 4 then
        local okP, perma = pcall(player.getCharVar, player, '[HC]Perma')
        return okP and tonumber(perma) == 1
    end

    return mode >= 1 and mode <= 3
end

local function engaged(entity)
    local ok, busy = pcall(function()
        return entity:isEngaged()
    end)

    return ok and busy == true
end

-- the player fights, or anyone with the player in this area does: a squadmate's body, a bot player, a Trust, a member of
-- another party of the alliance
T.fighting = function(player)
    if player == nil then
        return false
    end

    if engaged(player) then
        return true
    end

    local okE, hate = pcall(function()
        return player:hasEnmity()
    end)

    if okE and hate == true then
        return true
    end

    local zone = player:getZoneID()
    for _, list in ipairs({ 'getAlliance', 'getPartyWithTrusts' }) do
        local ok, members = pcall(function()
            return player[list](player)
        end)

        for _, member in pairs(ok and type(members) == 'table' and members or {}) do
            local okZ, here = pcall(function()
                return member:getZoneID() == zone
            end)

            if okZ and here and engaged(member) then
                return true
            end
        end
    end

    return false
end

-- does a fight of this player hold back a member whose trip was over at `due`? Realistic: never
T.fightHolds = function(player, due)
    if T.realistic() ~= nil then
        return false
    end

    return os.time() - due < T.FIGHT_HOLD_S and T.fighting(player)
end

-- an id of a character, from a character or an id
local function idOf(member)
    if type(member) == 'number' then
        return member
    end

    local ok, id = pcall(function()
        return member:getID()
    end)

    return ok and tonumber(id) or nil
end

-- where this member's call and fall are kept, for this player: { mate = squad row id } or { bot = character id, entity =
-- the character when it was given, read and written directly }.
-- member: { mate = id } / { bot = id } as they are, a character or a character id (a squadmate's body of this player is
-- its squad row: xi.v2.member.cardOf)
T.who = function(player, member)
    if type(member) == 'table' and (member.mate ~= nil or member.bot ~= nil) then
        return member
    end

    local id = idOf(member)
    if id == nil then
        return nil
    end

    local v2 = rawget(xi, 'v2')
    local members = type(v2) == 'table' and v2.member or nil
    if type(members) == 'table' and type(members.cardOf) == 'function' then
        local ok, mateId, ownerId = pcall(members.cardOf, id)
        if ok and mateId ~= nil and player ~= nil and ownerId == player:getID() then
            return { mate = mateId }
        end
    end

    return { bot = id, entity = type(member) ~= 'number' and member or nil }
end

-- a bot's own var, online or not
local function botVar(id, name)
    local bot = type(GetPlayerByID) == 'function' and GetPlayerByID(id) or nil
    if bot ~= nil then
        return tonumber(bot:getCharVar(name)) or 0
    end

    if type(GetCharVar) == 'function' then
        local ok, v = pcall(GetCharVar, id, name)
        return ok and tonumber(v) or 0
    end

    return 0
end

local function setBotVar(id, name, value)
    local bot = type(GetPlayerByID) == 'function' and GetPlayerByID(id) or nil
    if bot ~= nil then
        bot:setCharVar(name, value)
    elseif type(SetCharVar) == 'function' then
        pcall(SetCharVar, id, name, value)
    end
end

T.botVar, T.setBotVar = botVar, setBotVar

local function varNames(key)
    if key.mate ~= nil then
        return string.format('SQUAD_CALLED_%d', key.mate), string.format('SQUAD_FELL_%d', key.mate)
    end

    return T.BOT_CALLED, T.BOT_FELL
end

local function read(player, key, which)
    local called, fell = varNames(key)
    local name = which == 'call' and called or fell
    if key.mate ~= nil then
        return tonumber(player:getCharVar(name)) or 0
    end

    if key.entity ~= nil then
        return tonumber(key.entity:getCharVar(name)) or 0
    end

    return botVar(key.bot, name)
end

local function write(player, key, which, value)
    local called, fell = varNames(key)
    local name = which == 'call' and called or fell
    if key.mate ~= nil then
        player:setCharVar(name, value)
    elseif key.entity ~= nil then
        key.entity:setCharVar(name, value)
    else
        setBotVar(key.bot, name, value)
    end
end

-- the character that travels for this member: a character or its id as it is, { bot = id }, or a squad row's body
-- ({ mate = id }: the recruit of this player linked to that row, squad_recruits.lua R.bodyOf). nil when it has none
T.bodyOf = function(player, member)
    if type(member) == 'table' and member.mate ~= nil then
        local recruits = rawget(xi, 'recruits')
        if player == nil or type(recruits) ~= 'table' or type(recruits.bodyOf) ~= 'function' then
            return nil
        end

        local ok, id = pcall(recruits.bodyOf, player:getID(), member.mate)
        return ok and tonumber(id) or nil
    end

    if type(member) == 'table' and member.bot ~= nil then
        return member.bot
    end

    return idOf(member)
end

-- Iron, Steel, Silver and permadeath: the end of the T.HC_FALL_S after this member's last fall (the start of its trip
-- home), when that lies ahead; else 0
T.floor = function(player, member)
    local key = player ~= nil and T.who(player, member) or nil
    if key == nil or not T.hardcore(player) then
        return 0
    end

    local fell = read(player, key, 'fall')
    local floor = fell > 0 and fell + T.HC_FALL_S or 0
    return floor > os.time() and floor or 0
end

-- -> seconds before this member arrives (its trip, [Bot]BackAt), and why: 'travel' (on its way), 'fight' (its time has
-- come, and you, your party or your alliance fight: seconds is at least 1), nil (no trip). Reads only
T.left = function(player, member)
    local id = T.bodyOf(player, member)
    if id == nil then
        return 0, nil
    end

    local at = botVar(id, T.BOT_BACK)
    if at <= 0 then
        return 0, nil
    end

    local now = os.time()
    if at > now then
        return at - now, 'travel'
    end

    if T.fightHolds(player, at) then
        return 1, 'fight'
    end

    return 0, nil
end

-- a trip's length in plain words, for "<name> is on the way: about 2 min"
T.about = function(seconds)
    if seconds < 60 then
        return 'under a minute'
    end

    return string.format('about %d min', math.floor((seconds + 30) / 60))
end

-- when this member fell (the start of its trip home, os.time()), 0 when it is not on its way back after a fall
T.fell = function(player, member)
    local key = player ~= nil and T.who(player, member) or nil
    return key ~= nil and read(player, key, 'fall') or 0
end

-- the player called this member
T.noteCall = function(player, member, at)
    local key = player ~= nil and T.who(player, member) or nil
    if key ~= nil then
        write(player, key, 'call', at or os.time())
    end
end

-- (2026-12-19, review) it is back with its player, whatever the way (a call, a Raise, its way back, the player came into
-- its area): its fall is over, and so is its trip (not a bot's job-change trip). (review) Not while that player's Hardcore
-- floor after its fall runs: the floor and the trip stay (T.walkInWait holds it)
T.arrived = function(player, member)
    local key = player ~= nil and T.who(player, member) or nil
    if key ~= nil and T.floor(player, member) > 0 then
        return
    end

    if key ~= nil and read(player, key, 'fall') ~= 0 then
        write(player, key, 'fall', 0)
    end

    local id = T.bodyOf(player, member)
    if id == nil then
        return
    end

    local back = botVar(id, T.BOT_BACK)
    if back ~= 0 and botVar(id, T.BOT_TRIP) ~= back then
        setBotVar(id, T.BOT_BACK, 0)
    end
end

-- a Raise (or its own Reraise) brought it up where it fell: no trip home
T.raised = function(player, member)
    local key = player ~= nil and T.who(player, member) or nil
    if key ~= nil then
        write(player, key, 'fall', 0)
    end
end

-- the player sent it home (dismissed it): its trip ends, the next call is a full trip (not a bot's job-change trip)
T.dismissed = function(id)
    local real = T.realistic()
    if real ~= nil then
        xi.botTravel.cancel(id, 'dismissed')
        real.called(id)
    end

    local back = botVar(id, T.BOT_BACK)
    if back ~= 0 and botVar(id, T.BOT_TRIP) ~= back then
        setBotVar(id, T.BOT_BACK, 0)
    end
end

-- the real player this bot plays for: a squadmate's owner, else the first real player of its party or alliance
T.playerOf = function(bot)
    local v2 = rawget(xi, 'v2')
    local members = type(v2) == 'table' and v2.member or nil
    if type(members) == 'table' and type(members.heldBy) == 'function' then
        local ok, ownerId = pcall(members.heldBy, bot)
        local owner = ok and ownerId ~= nil and type(GetPlayerByID) == 'function' and GetPlayerByID(ownerId) or nil
        if owner ~= nil then
            return owner
        end
    end

    for _, list in ipairs({ 'getParty', 'getAlliance' }) do
        local ok, people = pcall(function()
            return bot[list](bot)
        end)

        for _, member in pairs(ok and type(people) == 'table' and people or {}) do
            local okP, real = pcall(function()
                return member:getObjType() == xi.objType.PC and not BotIsBot(member:getID())
            end)

            if okP and real then
                return member
            end
        end
    end

    -- (2026-12-19, soak) the moment a bot arrives in a new area its party is not linked again yet: the player it last
    -- played with, as its brain keeps it (bots.lua state, st.withName)
    local bots = rawget(xi, 'bots')
    if type(bots) == 'table' and type(bots.state) == 'function' and type(GetPlayerByName) == 'function' then
        local okS, st = pcall(function()
            return bots.state(bot:getID())
        end)

        local name = okS and type(st) == 'table' and st.withName or nil
        local player = name ~= nil and GetPlayerByName(name) or nil
        if player ~= nil then
            return player
        end
    end

    return nil
end

-- -> keeper, follows. follows: the player its zone follow goes after (`leader`; without one, T.playerOf). keeper: whose
-- rules its fall follows (its Hardcore floor, where its fall is kept): a squadmate's or a recruit's owner when online,
-- else the player it follows. In co-op an Iron player's member that follows another player keeps Iron's floor
T.keeperOf = function(bot, leader)
    local follows = leader
    if follows == nil then
        local ok, first = pcall(T.playerOf, bot)
        follows = ok and first or nil
    end

    local keeper = follows
    local v2 = rawget(xi, 'v2')
    if type(v2) == 'table' and type(v2.member) == 'table' and type(v2.member.heldBy) == 'function' then
        local ok, ownerId = pcall(v2.member.heldBy, bot)
        local owner = ok and ownerId and type(GetPlayerByID) == 'function' and GetPlayerByID(ownerId) or nil
        if owner ~= nil then
            keeper = owner
        end
    end

    return keeper, follows
end

-- A fallen member heads home to its Home Point now (bots.lua's dead branch, squad_recruits.lua R.riseOnCall): its trip back
-- starts. It arrives after the timer (for the player it follows: none in a town), at least T.HC_FALL_S when its keeper is
-- Iron, Steel, Silver or permadeath. Its fall is noted (the Hardcore floor) and the trip flagged for the Dynamis rule.
-- Without any player (its player relogging as it heads home) the launcher's timer. (review) A trip that already runs (it was
-- called or invited while it lay dead elsewhere, or logged in dead after a call) goes on as it is, never longer, and a
-- Hardcore floor that runs is never moved later. (review 2, the owner's rule) Except that the Hardcore floor wins: an Iron,
-- Steel or Silver keeper's member that falls during a running trip has its fall noted and arrives no sooner than the end of
-- its floor. -> the moment it arrives
T.homeTrip = function(bot, leader)
    local now = os.time()
    local keeper, follows = T.keeperOf(bot, leader)
    local back = tonumber(bot:getCharVar(T.BOT_BACK)) or 0
    local running = back > now and back - now <= T.maxTrip() + T.HC_FALL_S
    local secs = follows ~= nil and T.seconds(follows) or T.baseSeconds()
    local real = T.realistic()
    if real ~= nil and follows ~= nil and not running then
        secs = real.fromHome(follows, bot) or secs
    end

    local hard = keeper ~= nil and T.hardcore(keeper)
    if hard then
        secs = math.max(secs, T.HC_FALL_S)
    end

    local key = keeper ~= nil and T.who(keeper, bot) or nil
    local floor = key ~= nil and T.floor(keeper, bot) or 0
    if key ~= nil and floor == 0 and (hard or not running) then
        write(keeper, key, 'fall', now)
        floor = hard and now + T.HC_FALL_S or 0
    end

    bot:setCharVar(T.HOME_TRIP, 1)
    if running then
        if floor > back then
            bot:setCharVar(T.BOT_BACK, floor)
            return floor
        end

        return back
    end

    bot:setCharVar(T.BOT_BACK, now + secs)
    return now + secs
end

-- is this member shut in with its player: both in a battlefield or an instance, in the same area (it could not come back in)
T.shutIn = function(bot, player)
    if player == nil then
        return false
    end

    local ok, inside = pcall(function()
        local function shut(e)
            return e:getBattlefield() ~= nil or e:getInstance() ~= nil
        end

        return player:getZoneID() == bot:getZoneID() and shut(bot) and shut(player)
    end)

    return ok and inside == true
end

-- (2026-12-20, the owner: the perk "Call back after a fall" retired, its effect for every member) Calling a fallen member
-- releases it now: it heads to its Home Point and its trip back starts (T.homeTrip), a New squadmate the player calls
-- (squad_recruits.lua R.riseOnCall) and a bot player in the player's party or alliance (bots.lua xi.bots.callFallen: !bots
-- come, bots_friends.lua F.invite) alike. A member that is not called keeps its wait for a Raise (bots.lua, the dead
-- branch). Not released:
--   * 'held': it holds a Raise or its own Reraise for "get up" (the player's Getting up choice, bots.lua
--     xi.bots.reraiseHold): "/p <name> get up" brings it up where it lies.
--   * 'rising': a Raise is offered and it takes it in a moment (the dead branch): it gets up where it lies.
--   * 'stays': it lies inside a battlefield or an instance its player is in (T.shutIn): a Raise brings it.
-- -> 'sent', 'held', 'rising', 'stays', or nil (it is not lying fallen, or the server does not send it home)
T.releaseOnCall = function(bot, player)
    local okD, down = pcall(function()
        return bot:isDead() and bot:getHP() == 0 -- (at 0 HP only: isDead() is also true while it changes areas)
    end)

    if not okD or not down or type(BotHomepoint) ~= 'function' then
        return nil
    end

    local bots = rawget(xi, 'bots')
    local okS, st = false, nil
    if type(bots) == 'table' and type(bots.state) == 'function' then
        okS, st = pcall(bots.state, bot:getID())
    end

    st = okS and type(st) == 'table' and st or nil
    if st ~= nil and st.getUpWait ~= nil then
        return 'held'
    end

    local okR, offered = pcall(function()
        return bot:hasRaiseTractorMenu()
    end)

    if okR and offered == true then
        return 'rising'
    end

    if T.shutIn(bot, player) then
        return 'stays'
    end

    -- (the server only notes the request here: the body still lies where it fell for what follows; refused, its wait stays)
    if BotHomepoint(bot:getID()) == false then
        return nil
    end

    -- (as the dead branch does when it heads home: its wait is over)
    if st ~= nil then
        st.deadAt, st.deadWait, st.releaseNow, st.releaseBack, st.fellWithPlayer, st.raiseSeen = nil, nil, nil, nil, nil, nil
    end

    local real = T.realistic()
    if real ~= nil then
        real.called(bot:getID())
    end

    pcall(T.homeTrip, bot, player)
    return 'sent'
end

-- what the player is told about a call to a fallen member, by T.releaseOnCall's answer; nil: nothing to say
T.releaseWords = function(player, id, name, how)
    if how == 'sent' then
        local left, why = T.left(player, id)
        local about = (why == 'fight' and 'once the fight is over') or (left > 0 and T.about(left)) or nil
        return about ~= nil and string.format('%s is on the way: %s.', name, about) or string.format('%s is on the way.', name)
    elseif how == 'held' then
        return string.format('%s is down and holds its Raise: "/p %s get up" brings it up.', name, name)
    elseif how == 'rising' then
        return string.format('%s takes the Raise it was given and gets up where it lies.', name)
    elseif how == 'stays' then
        return string.format('%s is down and stays here until a Raise.', name)
    end

    return nil
end

-- (review) A member that is in the player's area already walks over, but not yet while its keeper's Hardcore floor after
-- a fall runs (its trip is cut to that floor), nor while the player, the party or the alliance fight and it has a trip
-- (called or fallen; bounded as backReady). -> true while it waits where it is (bots.lua, the same-area follow)
T.walkInWait = function(bot, leader)
    local back = tonumber(bot:getCharVar(T.BOT_BACK)) or 0
    if back <= 0 or bot:getCharVar(T.BOT_TRIP) == back then
        return false
    end

    local now = os.time()
    local keeper, follows = T.keeperOf(bot, leader)
    local floor = keeper ~= nil and T.floor(keeper, bot) or 0
    if floor > now then
        if back ~= floor then
            bot:setCharVar(T.BOT_BACK, floor)
        end

        return true
    end

    for _, asked in pairs({ keeper = keeper, follows = follows }) do
        if T.fightHolds(asked, back) then
            return true
        end
    end

    return false
end

-- is this character in the player's party or alliance (in any area)?
T.withPlayer = function(player, id)
    for _, list in ipairs({ 'getAlliance', 'getParty' }) do
        local ok, people = pcall(function()
            return player[list](player)
        end)

        for _, member in pairs(ok and type(people) == 'table' and people or {}) do
            local okI, same = pcall(function()
                return member:getID() == id
            end)

            if okI and same then
                return true
            end
        end
    end

    return false
end

-- A member the player called or invited comes: -> 'town' (it comes at once), 'walk' (it is in the player's area: it
-- walks over, no trip) or 'travel' (its trip, [Bot]BackAt: bots.lua's zone follow brings it when it is over).
-- A trip that runs, or that is due and waits out a fight, goes on as it is: never restarted, never longer. botZone: its
-- area (an offline bot: where it logged out, BotList's zone). Its call is noted.
-- Realistic: 'refused' and why, in words that follow its name, when no route reaches the player: nothing is noted. joins: it is
-- in the player's party all the same, so it counts as called: it waits where it is and looks for a way again
T.arrive = function(player, id, botZone, joins)
    local now = os.time()
    local real, way = T.realistic(), nil
    if real ~= nil and not real.underWay(id) and tonumber(botZone) ~= player:getZoneID() then
        way = real.wayTo(player, id, botZone)
        if way ~= nil and not way.res.ok then
            if joins then
                setBotVar(id, T.BOT_BACK, now)
            end

            return 'refused', real.refusalText(way.res)
        end
    end

    if real ~= nil then
        real.called(id)
    end

    T.noteCall(player, { bot = id }, now)
    local back = botVar(id, T.BOT_BACK)
    local job = back ~= 0 and botVar(id, T.BOT_TRIP) == back
    local floor = T.floor(player, id)
    if T.atOnce(player) then
        -- (review) at once, but Iron, Steel, Silver and permadeath keep their floor after a fall in towns too
        if back ~= floor and not job then
            setBotVar(id, T.BOT_BACK, floor)
        end

        return 'town'
    end

    -- in the player's area it walks over (review: not before its Hardcore floor, nor into a fight: then it waits where it
    -- is, T.walkInWait). (review 2) One already in the player's party or alliance there, with no trip, is never held (an
    -- alliance moving it to another party mid-fight). A call repeated during the fight keeps the first hold and its bound
    if botZone ~= nil and tonumber(botZone) == player:getZoneID() then
        if job then
            return 'walk'
        end

        local hold = 0
        if floor > 0 then
            hold = floor
        elseif T.fightHolds(player, now) and not (back <= 0 and T.withPlayer(player, id)) then
            -- (review 3) a trip that ended long ago (past the fight hold's bound) is not kept: the hold counts from now
            hold = (back > 0 and now - back < T.FIGHT_HOLD_S) and back or now
        end

        if back ~= hold then
            setBotVar(id, T.BOT_BACK, hold)
        end

        if real ~= nil then
            real.walkOver(player, id)
        end

        return 'walk'
    end

    -- (review) a trip due already goes on only while the member is still with the player (in the party or the alliance,
    -- waiting out a fight or the next zone follow): one kicked or left long ago makes a full trip
    -- (way: realistic, and it has no trip: a time still ahead is one that was dropped)
    if (back > now and way == nil) or (back > 0 and back <= now and now - back < T.FIGHT_HOLD_S and T.withPlayer(player, id)) then
        return 'travel'
    end

    if way ~= nil then
        real.setOff(player, id, way)
        return 'travel'
    end

    setBotVar(id, T.BOT_BACK, math.max(now + T.seconds(player), floor))
    return 'travel'
end

-- (realistic) why a call of this member would not be accepted, in words that follow its name; nil: it would be
T.refusal = function(player, id, botZone)
    local real = T.realistic()
    return real ~= nil and real.refusal(player, id, botZone) or nil
end

-- (realistic, bots.lua think, before anything else of its own) one turn of a bot's way: travel_party.lua P.turn
T.turn = function(bot, leader, st)
    local real = T.realistic()
    if real == nil then
        return nil
    end

    local ok, turn = pcall(real.turn, bot, leader, st)
    if ok then
        return turn
    end

    -- (a fault in its trip ends it: the timed trip, never stuck on its way)
    if real.timedInstead(bot, leader, 'error') then
        print(string.format('[bots-travel] %s', tostring(turn)))
    end

    return nil
end

-- the bots with this player now (its party and alliance) and its recruits (squadmates' bodies and recruited bot players)
local function botsOf(player)
    local ids = {}
    for _, list in ipairs({ 'getParty', 'getAlliance' }) do
        local ok, people = pcall(function()
            return player[list](player)
        end)

        for _, member in pairs(ok and type(people) == 'table' and people or {}) do
            local okB, id = pcall(function()
                return member:getObjType() == xi.objType.PC and type(BotIsBot) == 'function' and BotIsBot(member:getID()) and member:getID() or nil
            end)

            if okB and id ~= nil then
                ids[id] = true
            end
        end
    end

    local recruits = rawget(xi, 'recruits')
    if type(recruits) == 'table' and type(recruits.loadState) == 'function' then
        local ok, state = pcall(recruits.loadState)
        for id, e in pairs(ok and type(state) == 'table' and state or {}) do
            if type(e) == 'table' and e.owner == player:getID() then
                ids[id] = true
            end
        end
    end

    return ids
end

-- (entering a town) every trip of this player ends: the squad rows' call and fall times, and the call, fall and trip of
-- the bots with it and of its recruits. Iron, Steel and Silver keep their floor after a fall. -> how many ended
T.clearAll = function(player)
    local n = 0
    local hc = T.hardcore(player)
    local now = os.time()
    local okS, squad = false, nil
    if type(GetSquad) == 'function' then
        okS, squad = pcall(GetSquad, player:getID())
    end

    -- (only rows that come as characters)
    local recruits = rawget(xi, 'recruits')
    local function comesNew(mate)
        local okN, yes = pcall(recruits.comesNew, player, mate)
        return okN and yes == true
    end

    for _, mate in ipairs(okS and type(squad) == 'table' and type(recruits) == 'table' and type(recruits.comesNew) == 'function' and squad or {}) do
        if type(mate) == 'table' and mate.id ~= nil and comesNew(mate) then
            local key = { mate = mate.id }
            if read(player, key, 'call') ~= 0 then
                write(player, key, 'call', 0)
                n = n + 1
            end

            local fell = read(player, key, 'fall')
            if fell ~= 0 and not (hc and fell + T.HC_FALL_S > now) then
                write(player, key, 'fall', 0)
                n = n + 1
            end
        end
    end

    for id in pairs(botsOf(player)) do
        -- (a squadmate's body keeps its fall on its owner's squad row: its floor is read there)
        local fell = math.max(botVar(id, T.BOT_FELL), T.fell(player, id))
        local keepFall = hc and fell > 0 and fell + T.HC_FALL_S > now
        if botVar(id, T.BOT_CALLED) ~= 0 then
            setBotVar(id, T.BOT_CALLED, 0)
            n = n + 1
        end

        if botVar(id, T.BOT_FELL) ~= 0 and not keepFall then
            setBotVar(id, T.BOT_FELL, 0)
            n = n + 1
        end

        -- (its trip: at once, or for Iron, Steel and Silver at the end of the floor. The owner, 2026-12-19: not the trip
        -- of a job change, bot_job_request.lua T.BOT_TRIP)
        local back = botVar(id, T.BOT_BACK)
        local target = keepFall and math.min(back, fell + T.HC_FALL_S) or 0
        if back > now and target ~= back and botVar(id, T.BOT_TRIP) ~= back then
            setBotVar(id, T.BOT_BACK, target)
            n = n + 1
        end
    end

    return n
end

-----------------------------------
-- On the way: what the player is told and what the member says (2026-12-20, the owner's live test: a bot added from the
-- plans menu travelled for two minutes without a word)
--
-- Every way a member is asked to come (a call, !recruit call, a party invite, the Friends tab's Invite, the plans menu's
-- add, an alliance's form and fill; !bots come for one on its way) tells the player once, when the call is taken, how
-- long it travels: "<name> is on the way: about 2 min" (or "once the fight is over"), T.tellOnWay. The member says it in
-- its party, as a player would, once per trip: "On my way, about 2 minutes." (T.sayOnWay, said through BotChat once it
-- is in the player's party or alliance: "No squad or bot chatter" keeps it quiet, and then its own answer by tell or its
-- greeting is said as before). Two paths of one call (an invite that logs a resting friend in, then joins it) print one
-- line: the second within T.TOLD_S seconds for the same trip is left out. A form, a fill or a call of all
-- (T.batchBegin, T.batchEnd) makes one line for all of them; of the members of one party only the first says its line
-- (in a batch, and within T.PARTY_QUIET_S seconds: "!squad call all" calls them a moment apart).
-----------------------------------
T.TOLD_S        = 30  -- seconds the same trip is not told twice (two paths of one call; a form's log in tried again)
T.SAY_S         = 120 -- seconds a member has to join the player's party or alliance to say it is on its way
T.PARTY_QUIET_S = 15  -- seconds after one member of a party said it is on its way in which the others of it stay quiet
T.BATCH_NEST_S  = 2   -- a batch begun within this many seconds of another is inside it (one call); else that one leaked
T.BATCH_STALE_S = 5   -- seconds after which a batch that was never ended no longer holds lines back
T.CHAT_PARTY    = 4   -- BotChat's kind for the party (bots.cpp)

local told = {}      -- [body id] = { at, back }: the player's last line about its trip
local saidFor = {}   -- [body id] = { at, back }: its last party line
local sayQueue = {}  -- [body id] = { player, at, parties }: a party line it says once it is with its player
local partySaid = {} -- [party leader's id] = when a member of that party last said it is on its way
local batches = {}   -- [player id] = { depth, at, list, parties }
local toldSeq = 0    -- T.toldMark: one more for every line told

-- (tests) forget every line told and said
T.forgetTold = function()
    told, saidFor, sayQueue, partySaid, batches = {}, {}, {}, {}, {}
end

-- how a member asked to come is on its way, in a few words: 'about 2 min' (realistic: with its route in short),
-- 'once the fight is over', or nil when it comes now. short: without the route
T.onWayAbout = function(player, id, short)
    local left, why = T.left(player, id)
    local real = T.realistic()
    local held = real ~= nil and real.heldUp(id) or nil
    if why == 'fight' then
        return 'once the fight is over'
    elseif held ~= nil then
        return held
    elseif left <= 0 then
        return nil
    elseif short or real == nil then
        return T.about(left)
    end

    return real.wayAbout(id, left)
end

-- a line for the player, now (with the session record's copy)
local function show(player, prefix, text)
    local line = string.format('%s%s', prefix or '', text)
    local record = rawget(xi, 'record')
    if record ~= nil and type(record.sessions) == 'table' and next(record.sessions) ~= nil and type(record.answer) == 'function' then
        pcall(record.answer, player, line)
    end

    player:printToPlayer(line, (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 29)
end

-- one member's line (an entry of tellOnWay: name, text, short, prefix, notice). notice (squad_recruits.lua R.call):
-- members the game brings back together (off a mount, a town's edge), one call apart, make one line, as before
-- (alliance.lua A.notice, one line per time)
local function tellOne(player, e)
    local alliance = rawget(xi, 'alliance')
    if not e.notice or type(alliance) ~= 'table' or type(alliance.notice) ~= 'function' then
        show(player, e.prefix, e.text)
        return
    end

    local prefix = string.gsub(e.prefix or '', '%%', '%%%%')
    local one = string.format('%s%%s %s', prefix, (string.gsub(string.sub(e.text, #e.name + 2), '%%', '%%%%')))
    local many = string.format('%sOn the way: %%s.', prefix)
    if e.short ~= nil then
        many = string.format('%sOn the way (%s): %%s.', prefix, (string.gsub(e.short, '%%', '%%%%')))
    end

    alliance.notice(player, e.short ~= nil and string.format('onway %s', e.short) or 'onway', one, e.name, { many = many })
end

-- the line of a batch: none, one member's own line, or one for many ("On the way: Koten, Mira (about 2 min); Oriel
-- (about 3 min).")
local function batchLines(b)
    if #b.list == 0 then
        return {}
    elseif #b.list == 1 then
        return { b.list[1].text }
    end

    local groups, order = {}, {}
    for _, e in ipairs(b.list) do
        local key = e.short or ''
        if groups[key] == nil then
            groups[key] = {}
            order[#order + 1] = key
        end

        table.insert(groups[key], e.name)
    end

    local parts = {}
    for _, key in ipairs(order) do
        local names = table.concat(groups[key], ', ')
        parts[#parts + 1] = key ~= '' and string.format('%s (%s)', names, key) or names
    end

    return { string.format('On the way: %s.', table.concat(parts, '; ')) }
end

-- a batch that ends is said: one member as its own line (tellOne), many in one line
local function sayBatch(player, b)
    if #b.list == 1 then
        tellOne(player, b.list[1])
        return
    end

    for _, line in ipairs(batchLines(b)) do
        show(player, b.list[1].prefix, line)
    end
end

-- the batch this player's lines go into now, or nil. One never ended (an error between its begin and its end) is said
-- and dropped after T.BATCH_STALE_S
local function batchOf(player)
    local b = batches[player:getID()]
    if b ~= nil and os.time() - b.at > T.BATCH_STALE_S then
        batches[player:getID()] = nil
        sayBatch(player, b)
        return nil
    end

    return b
end

-- what the member says in its party for this much time left: "On my way, about 2 minutes." lead: its first words
-- ('Changing course' when its route changes)
T.sayText = function(left, why, lead)
    lead = lead or 'On my way'
    if why == 'fight' then
        return string.format('%s, I\'ll come once the fight is over.', lead)
    elseif left < 60 then
        return string.format('%s, be there in under a minute.', lead)
    end

    local minutes = math.floor((left + 30) / 60)
    if minutes == 1 then
        return string.format('%s, about a minute.', lead)
    end

    return string.format('%s, about %d minutes.', lead, minutes)
end

-- it says its line now when it is with its player (in the party or the alliance; offline or not joined yet: at a later
-- turn, bots.lua's brain). Of one party only the first says it (in a batch, or within T.PARTY_QUIET_S)
T.sayDue = function(bot)
    if bot == nil or next(sayQueue) == nil then
        return
    end

    local id = bot:getID()
    local q = sayQueue[id]
    if q == nil then
        return
    end

    local now = os.time()
    local player = type(GetPlayerByID) == 'function' and GetPlayerByID(q.player) or nil
    if player == nil or now - q.at > T.SAY_S then
        sayQueue[id] = nil
        return
    end

    if not T.withPlayer(player, id) then
        return
    end

    sayQueue[id] = nil
    local left, why = T.left(player, id)
    if left <= 0 then
        return
    end

    local okL, lead = pcall(function()
        local leader = bot:getPartyLeader()
        return leader ~= nil and leader:getID() or nil
    end)

    local party = okL and lead or id
    local back = botVar(id, T.BOT_BACK)
    if (q.parties ~= nil and q.parties[party]) or (partySaid[party] ~= nil and now - partySaid[party] < T.PARTY_QUIET_S) then
        saidFor[id] = { at = now, back = back }
        return
    end

    -- ("No squad or bot chatter": BotChat says nothing and answers false; then nothing counts as said)
    local text = T.sayText(left, why)
    local okC, said = false, false
    if type(BotChat) == 'function' then
        okC, said = pcall(BotChat, id, T.CHAT_PARTY, text)
    end

    if not okC or not said then
        return
    end

    saidFor[id], partySaid[party] = { at = now, back = back }, now
    if q.parties ~= nil then
        q.parties[party] = true
    end

    local record = rawget(xi, 'record')
    if record ~= nil and type(record.sessions) == 'table' and next(record.sessions) ~= nil and type(record.said) == 'function' then
        pcall(record.said, id, text)
    end
end

-- the member says it is on its way, once per trip (in a batch, one member of each party). -> true when a line is due
T.sayOnWay = function(player, id)
    local left = T.left(player, id)
    local bot = type(GetPlayerByID) == 'function' and GetPlayerByID(id) or nil
    local now = os.time()
    local queued = sayQueue[id]
    if left <= 0 then
        return false
    elseif queued ~= nil and now - queued.at <= T.SAY_S then
        T.sayDue(bot) -- (a second path of the call: it may have joined by now)
        return false
    end

    local back = botVar(id, T.BOT_BACK)
    local last = saidFor[id]
    if last ~= nil and last.back == back and now - last.at < T.FIGHT_HOLD_S then
        return false
    end

    local b = batchOf(player)
    sayQueue[id] = { player = player:getID(), at = now, parties = b ~= nil and b.parties or nil }
    T.sayDue(bot)
    return true
end

-- the member is about to say it is on its way, or said it a moment ago: its own greeting or answer is left out (one
-- line per call)
T.saysOnWay = function(id)
    local now = os.time()
    local queued, last = sayQueue[id], saidFor[id]
    return (queued ~= nil and now - queued.at <= T.SAY_S) or (last ~= nil and now - last.at < T.TOLD_S)
end

-- a number that changes with every line T.tellOnWay tells or keeps for a batch: a caller compares it before and after
-- a call to know whether that call told the player (one that does not know the member's id: a squadmate called by slot).
-- With an id: the mark of that member's last line (0: none), which changes only when a line about it is told
T.toldMark = function(id)
    if id ~= nil then
        return told[id] ~= nil and told[id].seq or 0
    end

    return toldSeq
end

-- The player is told how long this member travels, once per call, and the member says it in its party. opts (all
-- optional): prefix (the caller's '[Bots] '), verb ('is on the way'; 'accepts and is on the way'), plain (with no time
-- left: "<name> is on the way."), noTime (the game brings it back, no call: "<name> is on the way." and nothing said in
-- the party), again (the player's own call to one on its way already: told again, not left out as a second path of one
-- call), notice (alliance.lua A.notice makes one line of those told the same at the same moment). -> true when a line
-- was printed or kept for the batch's line
T.tellOnWay = function(player, id, name, opts)
    opts = opts or {}
    local about = not opts.noTime and T.onWayAbout(player, id) or nil
    if about == nil and not opts.plain then
        return false
    end

    if about ~= nil then
        T.sayOnWay(player, id)
    end

    local now = os.time()
    local back = botVar(id, T.BOT_BACK)
    local last = told[id]
    if not opts.again and last ~= nil and last.back == back and now >= last.at and now - last.at < T.TOLD_S then
        return false
    end

    toldSeq = toldSeq + 1
    told[id] = { at = now, back = back, seq = toldSeq }
    local verb = opts.verb or 'is on the way'
    local text = about ~= nil and string.format('%s %s: %s.', name, verb, about) or string.format('%s %s.', name, verb)
    local short = about ~= nil and T.onWayAbout(player, id, true) or nil
    local entry = { name = name, short = short, text = text, prefix = opts.prefix, notice = opts.notice }
    local b = batchOf(player)
    if b ~= nil then
        b.list[#b.list + 1] = entry
        return true
    end

    tellOne(player, entry)
    return true
end

-- a form, a fill or a call of many: their lines wait for T.batchEnd (batches nest: the outermost one ends them)
T.batchBegin = function(player)
    local b = batchOf(player)
    if b ~= nil and os.time() - b.at < T.BATCH_NEST_S then
        b.depth = b.depth + 1
        return
    end

    -- (one begun seconds ago was never ended: an error between its begin and its end. Its lines are said now)
    if b ~= nil then
        batches[player:getID()] = nil
        sayBatch(player, b)
    end

    batches[player:getID()] = { depth = 1, at = os.time(), list = {}, parties = {} }
end

-- -> the lines of the batch (batchLines). Printed here unless keep (the caller prints them with its own lines)
T.batchEnd = function(player, keep)
    local b = batches[player:getID()]
    if b == nil then
        return {}
    end

    b.depth = b.depth - 1
    if b.depth > 0 then
        return {}
    end

    batches[player:getID()] = nil
    if not keep then
        sayBatch(player, b)
    end

    return batchLines(b)
end

return T
