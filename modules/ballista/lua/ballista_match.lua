-----------------------------------
-- XI: Forever Offline: player against player on demand, one match from start to end (2026-12-21).
-- One match at a time on a server, Ballista or Brenner. A player opens it with !pvp or the schedule does, bot players
-- fill both sides, and any real player can take a bot's place.
--
--   forming  everyone is sent to the field and seated as they arrive
--   playing  the game runs its briefing and its rules
--   ended    rewards are paid, and everyone goes back where they came from
--
-- The rules of a game are in its own file, which adds a table to xi.ballista.games (ballista_game.lua lists what it
-- holds). Travel, places, bots, rewards and the way home are the same for both and are here.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('ballista_match')

xi = xi or {}
xi.ballista = xi.ballista or {}

local config = xi.ballista.config

xi.ballista.games = xi.ballista.games or {}

-- Where to send a player home to. Character variables, so a disconnect or a restart does not strand anyone.
local backVar =
{
    ZONE = '[Ballista]BackZone',
    X    = '[Ballista]BackX',
    Y    = '[Ballista]BackY',
    Z    = '[Ballista]BackZ',
    ROT  = '[Ballista]BackRot',
}

-- Real players online, so a new match can be told to them. Filled as they come in.
xi.ballista.online = xi.ballista.online or {}

local function say(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

xi.ballista.say = say

xi.ballista.isBot = function(id)
    return type(BotIsBot) == 'function' and BotIsBot(id) == true
end

local function announce(text, except)
    for id in pairs(xi.ballista.online) do
        local player = GetPlayerByID(id)
        if player and id ~= except then
            say(player, text)
        end
    end
end

xi.ballista.announce = announce

local function conflictOf(match)
    local zone = GetZone(match.game.zone)
    return zone and zone:getConflict() or nil
end

local function isField(zoneId)
    for _, game in pairs(xi.ballista.games) do
        if game.zone == zoneId then
            return true
        end
    end

    return false
end

-----------------------------------
-- Travel
-----------------------------------
xi.ballista.isField = isField

local function rememberPlace(player)
    -- The field itself is never the way home: a second match in a row keeps the first match's place.
    if isField(player:getZoneID()) then
        return
    end

    local pos = player:getPos()
    player:setCharVar(backVar.ZONE, player:getZoneID())
    -- Character variables are whole numbers, so the spot is kept in hundredths.
    player:setCharVar(backVar.X, math.floor(pos.x * 100))
    player:setCharVar(backVar.Y, math.floor(pos.y * 100))
    player:setCharVar(backVar.Z, math.floor(pos.z * 100))
    player:setCharVar(backVar.ROT, pos.rot)
end

local function sendHome(player)
    if not isField(player:getZoneID()) then
        return
    end

    local zoneId = player:getCharVar(backVar.ZONE)
    if zoneId == 0 then
        -- No place kept: Ru'Lude Gardens, where the field's own Pursuivant sends you.
        player:setPos(0, 3, -9, 192, xi.zone.RULUDE_GARDENS)
        return
    end

    local x   = player:getCharVar(backVar.X) / 100
    local y   = player:getCharVar(backVar.Y) / 100
    local z   = player:getCharVar(backVar.Z) / 100
    local rot = player:getCharVar(backVar.ROT)
    for _, name in pairs(backVar) do
        player:setCharVar(name, 0)
    end

    player:setPos(x, y, z, rot, zoneId)
end

xi.ballista.sendHome = sendHome

-- Puts a character at its side's camp, spread out so nobody stands inside another.
xi.ballista.sendToCamp = function(entity, teamIdx, place)
    local game  = xi.ballista.match.game
    local camp  = game.camps[teamIdx]
    local angle = place * 0.9
    local away  = 1 + place * 0.35
    local x     = camp.x + math.cos(angle) * away
    local z     = camp.z + math.sin(angle) * away

    if xi.navguard then
        xi.navguard.setPos(entity, x, camp.y, z, 0, game.zone, camp)
    else
        entity:setPos(x, camp.y, z, 0, game.zone)
    end
end

-----------------------------------
-- Who may play
-----------------------------------
-- nil, or why this player cannot go to a match now.
xi.ballista.whyNot = function(player)
    if player:isDead() then
        return 'you are knocked out'
    elseif player:isEngaged() or player:hasEnmity() then
        return 'you are in a fight'
    elseif player:getBattlefield() or player:getInstance() then
        return 'finish the battle you are in first'
    elseif player:getConflictEntry() then
        return 'you are already in a match'
    elseif player:inMogHouse() then
        return 'come out of your Mog House first'
    elseif player:hasStatusEffect(xi.effect.LEVEL_SYNC) then
        return 'leave the party\'s Level Sync first'
    end

    return nil
end

-----------------------------------
-- The match
-----------------------------------
xi.ballista.sideOf = function(id)
    local match = xi.ballista.match
    if not match then
        return nil
    end

    local member = match.bots[id] or match.players[id]
    return member and member.team or nil
end

local function countSide(members, teamIdx)
    local count = 0
    for _, member in pairs(members) do
        if member.team == teamIdx then
            count = count + 1
        end
    end

    return count
end

xi.ballista.counts = function(teamIdx)
    local match = xi.ballista.match
    return countSide(match.players, teamIdx), countSide(match.bots, teamIdx)
end

-- Every place is numbered, so campers do not share a spot.
local function nextPlace(match)
    match.placed = match.placed + 1
    return match.placed
end

local function addBot(match, bot, teamIdx)
    match.bots[bot:getID()] =
    {
        team  = teamIdx,
        place = nextPlace(match),
        role  = xi.ballista.bots.roleFor(bot, match, teamIdx),
    }
    xi.ballista.bots.enlist(bot, match.bots[bot:getID()])
end

local function addPlayer(match, player, teamIdx)
    rememberPlace(player)
    match.players[player:getID()] = { team = teamIdx, place = nextPlace(match), seen = GetSystemTime() }

    -- After the menu has closed: a menu still open would hold the player at the old place.
    player:timer(1500, function(timed)
        if xi.ballista.match == match and match.players[timed:getID()] then
            xi.ballista.sendToCamp(timed, teamIdx, match.players[timed:getID()].place)
        end
    end)
end

-- The level the bots are picked for: the cap, or about your own.
local function levelFor(guests, cap)
    if cap > 0 then
        return cap
    end

    local total = 0
    for _, guest in ipairs(guests) do
        total = total + guest:getMainLvl()
    end

    return math.floor(total / #guests)
end

-- Two sides of about the same strength: the strongest goes to one side, the next two to the other, and so on.
local function deal(guests)
    local sorted = {}
    for _, guest in ipairs(guests) do
        table.insert(sorted, guest)
    end

    table.sort(sorted, function(a, b)
        if a:getMainLvl() ~= b:getMainLvl() then
            return a:getMainLvl() > b:getMainLvl()
        end

        return a:getID() < b:getID()
    end)

    local teams = {}
    for index, guest in ipairs(sorted) do
        local turn = index % 4
        teams[guest:getID()] = (turn == 1 or turn == 0) and 0 or 1
    end

    return teams
end

-- Opens a match for these players. options:
--   game     'ballista' or 'brenner'
--   cap      level cap, 0 for none
--   size     places a side
--   fill     bots fill a side up to this many (size when left out)
--   minutes  how long it is played
-- False and the reason when it cannot.
xi.ballista.host = function(guests, options)
    if xi.ballista.match then
        return false, 'a match is already on'
    end

    local game = xi.ballista.games[options.game or 'ballista']
    local why  = game.whyClosed()
    if why then
        return false, why
    end

    local level  = levelFor(guests, options.cap)
    local fill   = options.fill or options.size
    -- More players than that and an odd one out: one more bot makes the sides even.
    local want   = math.max(fill * 2, #guests + #guests % 2)
    local bots   = xi.ballista.bots.pick(want - #guests, level, options.cap > 0)
    local people = #guests + #bots
    if people < 2 then
        return false, string.format('no bot player of about level %d is free right now', level)
    end

    -- Even sides: with too few bots free the match is smaller.
    if people % 2 == 1 and #bots > 0 then
        table.remove(bots)
        people = people - 1
    end

    local match =
    {
        game     = game,
        phase    = 'forming',
        cap      = options.cap,
        level    = level,
        fill     = math.ceil(people / 2),
        asked    = fill,
        minutes  = options.minutes,
        openedAt = GetSystemTime(),
        players  = {},
        bots     = {},
        placed   = 0,
    }

    -- With bots in it a match keeps its size, and a player who joins takes a bot's place.
    match.size   = #bots > 0 and match.fill or math.max(options.size, match.fill)
    match.places = math.max(options.size, match.size)

    if not game.open(match) then
        return false, 'the field could not be opened'
    end

    xi.ballista.match = match

    local teams = deal(guests)
    for _, guest in ipairs(guests) do
        addPlayer(match, guest, teams[guest:getID()])
    end

    for _, bot in ipairs(bots) do
        local players0, bots0 = xi.ballista.counts(0)
        local players1, bots1 = xi.ballista.counts(1)
        addBot(match, bot, players1 + bots1 < players0 + bots0 and 1 or 0)
    end

    return true
end

-- Opens a match for one player, and tells everybody.
xi.ballista.open = function(player, options)
    local why = xi.ballista.whyNot(player)
    if why then
        return false, why
    end

    local isOpen, whyClosed = xi.ballista.host({ player }, options)
    if not isOpen then
        return false, whyClosed
    end

    local match = xi.ballista.match
    announce(string.format('[%s] %s opened a match: %d a side, %s, %d minutes. Type !pvp to join.', match.game.name, player:getName(), match.size,
        options.cap > 0 and string.format('level %d', options.cap) or 'no level cap', options.minutes), player:getID())

    return true
end

-- Takes a bot out of the match and sends it back to its own life.
local function releaseBot(match, id)
    match.bots[id] = nil

    local bot = GetPlayerByID(id)
    if bot then
        local entry = bot:getConflictEntry()
        if entry then
            entry:leave()
        end

        xi.ballista.bots.discharge(bot)
    end
end

-- A real player joins a side, in a bot's place when the side is full. False and the reason when it cannot.
xi.ballista.join = function(player, teamIdx)
    local match = xi.ballista.match
    if not match or match.phase == 'ended' then
        return false, 'there is no match to join'
    end

    local why = xi.ballista.whyNot(player)
    if why then
        return false, why
    end

    local conflict = conflictOf(match)
    if conflict and conflict:hasPlayerLeft(player) then
        return false, 'you left this match, so you can only join the next one'
    end

    local players, bots = xi.ballista.counts(teamIdx)
    if players >= match.places then
        return false, string.format('the %s have no place left', xi.ballista.teamName[teamIdx])
    end

    if bots > 0 and players + bots >= match.size then
        releaseBot(match, xi.ballista.bots.leastUseful(match, teamIdx))
    end

    addPlayer(match, player, teamIdx)
    announce(string.format('[%s] %s joins the %s.', match.game.name, player:getName(), xi.ballista.teamName[teamIdx]), player:getID())

    return true
end

local function finish(match)
    match.phase   = 'ended'
    match.homeAt  = GetSystemTime() + config.returnSeconds
end

-- Gives up a place. The match goes on while another real player is in it.
xi.ballista.leave = function(player)
    local match = xi.ballista.match
    if not match or not match.players[player:getID()] then
        return false, 'you are not in a match'
    end

    local entry = player:getConflictEntry()
    if entry then
        entry:leave()
    end

    match.players[player:getID()] = nil
    sendHome(player)

    return true
end

-----------------------------------
-- Rewards
-----------------------------------
xi.ballista.experienceFor = function(level, minutes)
    local amount = 0
    for _, row in ipairs(config.experience) do
        if level >= row.level then
            amount = row.exp
        end
    end

    return math.floor(amount * math.min(minutes, 30) / 30)
end

local function payRewards(match, conflict)
    local game   = match.game
    local winner = game.winner(match, conflict)

    for id, member in pairs(match.players) do
        local player = GetPlayerByID(id)
        local entry  = player and player:getConflictEntry() or nil
        if entry then
            local earned = entry:getPoints() + (member.deeds or 0)
            local share  = (GetSystemTime() - (member.playingSince or GetSystemTime())) / (match.minutes * 60)

            local isIdle = earned < config.rewardMinimumPoints and share < config.rewardMinimumShare
            if isIdle then
                say(player, string.format('[%s] You did not play long enough for a reward.', game.name))
            else
                local bonus  = config.points.draw
                local result = 'A draw'
                if winner ~= nil then
                    bonus  = winner == member.team and config.points.win or config.points.lose
                    result = winner == member.team and 'A win' or 'A loss'
                end

                local before = game.purse.get(player)
                game.purse.add(player, earned + bonus)
                local after = game.purse.get(player)

                local experience = xi.ballista.experienceFor(player:getMainLvl(), match.minutes)

                say(player, string.format('[%s] %s: %d %s (%d in the match, %d for the result). You have %d. Spend them in !pvp.', game.name,
                    result, after - before, game.purse.name, earned, bonus, after))

                match.experience     = match.experience or {}
                match.experience[id] = experience
            end
        end
    end
end

-- Paid once the level cap is off, so it goes to the job at its real level.
local function payExperience(match, player)
    local amount = match.experience and match.experience[player:getID()] or 0
    if amount > 0 then
        match.experience[player:getID()] = nil
        player:addExp(amount)
    end
end

-----------------------------------
-- Once a second
-----------------------------------
-- Seats everyone who has reached the field. True when nobody is still on the way.
local function seat(match, conflict)
    local waiting = 0
    for _, members in ipairs({ match.players, match.bots }) do
        for id, member in pairs(members) do
            local character = GetPlayerByID(id)
            if
                character and
                character:getZoneID() == match.game.zone and
                not character:isInEvent()
            then
                if not character:getConflictEntry() then
                    if conflict:addPlayer(character, member.team) then
                        member.seated = true
                    else
                        waiting = waiting + 1
                    end
                end
            else
                waiting = waiting + 1
            end
        end
    end

    return waiting == 0
end

-- Gone from the field for good: a warp, a log out. A bot takes over from the next one who wants in, not here.
local function dropAbsentPlayers(match, t)
    for id, member in pairs(match.players) do
        local player = GetPlayerByID(id)
        if player and player:getZoneID() == match.game.zone then
            member.seen = t
        elseif t - member.seen > config.awaySeconds then
            match.players[id] = nil
        end
    end
end

-- A place a real player gave up goes to another bot, while there is enough of the match left to walk there.
local function refill(match, t)
    if
        t < (match.refillAt or 0) or
        next(match.players) == nil or
        not match.endsAt or
        match.endsAt - t < 60
    then
        return
    end

    match.refillAt = t + 10

    for teamIdx = 0, 1 do
        local players, bots = xi.ballista.counts(teamIdx)
        if players + bots < match.fill then
            local bot = xi.ballista.bots.pick(1, match.level, match.cap > 0)[1]
            if bot then
                addBot(match, bot, teamIdx)
            end
        end
    end
end

local function closeMatch(match)
    -- Called off before the end: the engine's match goes too, or the field would stay taken.
    local conflict = conflictOf(match)
    if conflict and conflict:getState() <= xi.conflictState.ACTIVE then
        conflict:setCombatEnabled(false)
        conflict:setState(xi.conflictState.CANCELLED)
    end

    for id in pairs(match.bots) do
        releaseBot(match, id)
    end

    for id in pairs(match.players) do
        local player = GetPlayerByID(id)
        if player then
            local entry = player:getConflictEntry()
            if entry then
                entry:leave()
            end

            payExperience(match, player)
            sendHome(player)
        end
    end

    match.game.close(match)
    xi.ballista.match = nil
end

local function tickForming(match, conflict, t)
    local allHere = seat(match, conflict)
    local waited  = t - match.openedAt
    local present = false
    for id in pairs(match.players) do
        local player = GetPlayerByID(id)
        present = present or (player ~= nil and player:getConflictEntry() ~= nil)
    end

    if not present then
        if waited > config.cancelSeconds then
            closeMatch(match)
        end

        return
    end

    if not allHere and waited < config.arriveSeconds then
        return
    end

    if match.game.begin(match, conflict) then
        match.phase = 'playing'
    else
        closeMatch(match)
    end
end

local function tickPlaying(match, conflict, t)
    local game = match.game
    if game.tick then
        game.tick(match, conflict, t)
    end

    if game.isOver(match) then
        payRewards(match, conflict)
        finish(match)
        return
    end

    refill(match, t)
    seat(match, conflict)

    if conflict:isCombatEnabled() then
        for _, member in pairs(match.players) do
            member.playingSince = member.playingSince or t
        end
    end

    -- Bots do not play on for nobody.
    if next(match.players) == nil then
        game.conclude(match, conflict)
        finish(match)
    end
end

xi.ballista.tick = function()
    -- A player left in the field with no match (a restart, a late log in) goes home.
    local t     = GetSystemTime()
    local match = xi.ballista.match
    for id in pairs(xi.ballista.online) do
        local player = GetPlayerByID(id)
        if
            player and
            isField(player:getZoneID()) and
            player:getCharVar(backVar.ZONE) ~= 0 and
            not (match and match.players[id]) and
            not player:isInEvent()
        then
            sendHome(player)
        end
    end

    if not match then
        return
    end

    -- The engine's match is gone (a GM ended it, or the reservation ran out).
    local conflict = conflictOf(match)
    if not conflict then
        closeMatch(match)
        return
    end

    dropAbsentPlayers(match, t)

    if match.phase == 'forming' then
        tickForming(match, conflict, t)
    elseif match.phase == 'playing' then
        tickPlaying(match, conflict, t)
    elseif t >= match.homeAt then
        closeMatch(match)
    end
end

-- One beat of the match and of the schedule.
xi.ballista.beat = function()
    local t = GetSystemTime()
    xi.ballista.beatAt = t
    for _, tick in ipairs({ xi.ballista.tick, xi.ballista.tickSchedule }) do
        local ok, why = pcall(tick)
        if not ok and t >= (xi.ballista.errorAt or 0) then
            xi.ballista.errorAt = t + 30
            print(string.format('[ballista] %s', tostring(why)))
        end
    end
end

-----------------------------------
-- Hooks
-----------------------------------
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)

    if not xi.ballista.isBot(player:getID()) then
        xi.ballista.online[player:getID()] = true
    end
end)

return m
