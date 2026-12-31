-----------------------------------
-- XI: Forever Offline: matches at set times, and matches that wait for players (2026-12-21).
-- On the hub a match comes round every so often (config.schedule in ballista_data.lua), Ballista and Brenner in turn.
-- Everyone online is told before it, and !pvp puts them on its list. At its time those on the list are dealt out to
-- two even sides and sent to the field. Bot players fill up the sides where the server has them; without bots it takes
-- two players. A match asked for on a server with no free bots waits for players in the same way.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('ballista_schedule')

xi = xi or {}
xi.ballista = xi.ballista or {}

local config = xi.ballista.config.schedule

-- The match people can put their name down for now, or nil:
--   game, cap, size, fill, minutes   as xi.ballista.host takes them
--   startAt                          when it starts
--   names                            character id to true
--   slot                             which of the scheduled ones it is, nil for one a player called
xi.ballista.signup = xi.ballista.signup or nil

local lastSlot = 0

local function isScheduledHere()
    if config.worlds == 'all' then
        return true
    end

    return config.worlds == 'hub' and xi.hardcore ~= nil and xi.hardcore.isHub == true
end

xi.ballista.isScheduledHere = isScheduledHere

local function gameName(signup)
    return xi.ballista.games[signup.game].name
end

local function waitText(seconds)
    if seconds >= 3600 then
        return string.format('%d h %d min', math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
    elseif seconds >= 60 then
        local minutes = math.ceil(seconds / 60)

        return string.format('%d %s', minutes, minutes == 1 and 'minute' or 'minutes')
    end

    return string.format('%d seconds', math.max(0, seconds))
end

xi.ballista.waitText = waitText

local function countNames(signup)
    local count = 0
    for id in pairs(signup.names) do
        if GetPlayerByID(id) then
            count = count + 1
        end
    end

    return count
end

xi.ballista.signupCount = countNames

-- The scheduled match after this moment: its number and its time.
local function nextSlot(t)
    local every = config.everyMinutes * 60
    local slot  = math.floor(t / every) + 1

    return slot, slot * every
end

-- Games take turns, and the level cap moves on after both had it.
local function slotRules(slot)
    local games = config.games

    return games[slot % #games + 1], config.levelCaps[math.floor(slot / #games) % #config.levelCaps + 1]
end

-- What comes next here, for the menu: game name, level cap, seconds until it starts. nil where nothing is scheduled.
xi.ballista.nextScheduled = function()
    if not isScheduledHere() then
        return nil
    end

    local t           = GetSystemTime()
    local slot, start = nextSlot(t)
    local game, cap   = slotRules(slot)

    return xi.ballista.games[game].name, cap, start - t
end

xi.ballista.putDown = function(player)
    local signup = xi.ballista.signup
    if not signup then
        return false, 'there is no match to sign up for'
    end

    signup.names[player:getID()] = true

    return true
end

xi.ballista.takeOff = function(player)
    local signup = xi.ballista.signup
    if signup then
        signup.names[player:getID()] = nil
    end
end

local function capText(cap)
    return cap > 0 and string.format('level %d', cap) or 'no level cap'
end

local function openSignup(signup, text, except)
    signup.names       = signup.names or {}
    signup.told        = {}
    xi.ballista.signup = signup
    xi.ballista.announce(string.format('[%s] %s %s, %d minutes. Type !pvp to sign up.', gameName(signup), text, capText(signup.cap), signup.minutes), except)
end

-- A match for whoever comes, on a server without free bots.
xi.ballista.callPlayers = function(player, options)
    if xi.ballista.signup then
        return false, 'a match is already waiting for players: sign up for that one'
    end

    local why = xi.ballista.whyNot(player) or xi.ballista.games[options.game].whyClosed()
    if why then
        return false, why
    end

    local signup =
    {
        game    = options.game,
        cap     = options.cap,
        size    = config.size,
        fill    = options.size,
        minutes = options.minutes,
        startAt = GetSystemTime() + config.callSeconds,
        names   = { [player:getID()] = true },
    }

    openSignup(signup, string.format('%s looks for opponents! It starts in %s:', player:getName(), waitText(config.callSeconds)), player:getID())

    return true
end

-- Everyone on the list who can go now. The others are told why not.
local function gather(signup)
    local guests = {}
    for id in pairs(signup.names) do
        local player = GetPlayerByID(id)
        local why    = player and xi.ballista.whyNot(player)
        if why then
            xi.ballista.say(player, string.format('[%s] It starts without you: %s. !pvp still joins it while it is on.', gameName(signup), why))
        elseif player then
            table.insert(guests, player)
        end
    end

    return guests
end

local function startSignup(signup)
    xi.ballista.signup = nil

    local guests = gather(signup)
    if #guests == 0 then
        return
    end

    local isOpen, why = false, 'it takes two players here'
    if #guests > 1 or xi.ballista.bots.isAnyOnline() then
        isOpen, why = xi.ballista.host(guests, signup)
    end

    for _, guest in ipairs(guests) do
        if isOpen then
            xi.ballista.say(guest, string.format('[%s] It begins! You fight for the %s.', gameName(signup), xi.ballista.teamName[xi.ballista.sideOf(guest:getID())]))
        else
            xi.ballista.say(guest, string.format('[%s] No match this time: %s.', gameName(signup), why))
        end
    end

    if isOpen then
        xi.ballista.announce(string.format('[%s] The match has begun with %d players. Type !pvp to join it.', gameName(signup), #guests))
    end
end

local function remind(signup, t)
    local left = signup.startAt - t
    for _, minutes in ipairs(config.remindMinutes) do
        if left <= minutes * 60 and not signup.told[minutes] then
            -- One that opened later than this reminder has just been told.
            local isLate = left < minutes * 60 - 30
            signup.told[minutes] = true
            if not isLate then
                xi.ballista.announce(string.format('[%s] Starts in %s, %d signed up. Type !pvp to sign up.', gameName(signup), waitText(left), countNames(signup)))
            end
        end
    end
end

local function tickSchedule(t)
    if not isScheduledHere() or xi.ballista.signup then
        return
    end

    local slot, start = nextSlot(t)
    if slot == lastSlot or start - t > config.openMinutes * 60 then
        return
    end

    lastSlot = slot

    -- Seconds before it, on a server that has just started: the next one, then.
    if start - t < 60 then
        return
    end

    local game, cap = slotRules(slot)
    openSignup(
        {
            game    = game,
            cap     = cap,
            size    = config.size,
            fill    = config.fill,
            minutes = config.minutes,
            startAt = start,
            slot    = slot,
        },
        string.format('A match for everyone starts in %s:', waitText(start - t)))
end

xi.ballista.tickSchedule = function()
    local t = GetSystemTime()
    tickSchedule(t)

    local signup = xi.ballista.signup
    if not signup then
        return
    end

    remind(signup, t)

    if t < signup.startAt then
        return
    end

    -- Another match is still on: this one waits for it, but not for ever.
    if xi.ballista.match then
        if t - signup.startAt > config.waitSeconds then
            xi.ballista.signup = nil
            xi.ballista.announce(string.format('[%s] Called off: another match is still on.', gameName(signup)))
        end

        return
    end

    startSignup(signup)
end

-----------------------------------
-- The match and the schedule run off the bots' heartbeat (ballista_bots.lua). This is for a server where that does not
-- beat, like a hub without bots.
-----------------------------------
m:addOverride('xi.server.onTimeServerTick', function(...)
    local result = super(...)
    if GetSystemTime() - (xi.ballista.beatAt or 0) > 3 then
        xi.ballista.beat()
        xi.ballista.beatAt = 0
    end

    return result
end)

return m
