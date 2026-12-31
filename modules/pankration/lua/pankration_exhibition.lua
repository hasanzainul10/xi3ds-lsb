-----------------------------------
-- XI: Forever Offline: Pankration, phase 5 part 2 (2026-12-12). Exhibition matches between bot trainers.
-- The build plan (Dec 12): bot trainers fight each other in the exhibition cages, so the Pit is busy when you walk
-- in, and you can watch.
-- How it works here:
--   While a player (not a bot) is in The Colosseum, each exhibition cage (pankration_data.lua: Bloodlust and Carnage)
--   starts a match EXHIBITION_GAP_SECONDS after its last one ended, between two bot trainers whose monsters are
--   within OPPONENT_SPREAD levels of each other and aren't in another match. A match runs like yours: three minutes,
--   the same temperament and orders (pankration_orders.lua), feral skills (pankration_skills.lua), and both bots shout
--   orders as part 1's bot trainers do (pankration_bots.lua). Both monsters grow afterwards, the winner's bot tells
--   the server's news.
--   Watching: everyone in The Colosseum hears when a match starts and ends. Standing within WATCH_DISTANCE of a cage,
--   you hear its bots' orders. !pitwatch lists the exhibition cages and how their matches stand; !pitwatch <cage>
--   takes you to that cage's platform.
-- Not retail: the bots and their monsters don't queue at the registrars, no jettons change hands, and you can't bet
-- or cheer. From part 3 (Dec 12) a cage where a trainer's own match is on runs no exhibition until its gong, and bots
-- that visit the Pit (pankration_ladder.lua) are picked first.
-- Part 6 (Dec 13): bouts. A visiting bot's ladder challenge (pankration_visits.lua) and a tournament match no player
-- here is offered (pankration_tournament.lua) are fought in a free cage the same way while someone is in The Colosseum,
-- in the ladder's cage or Diablo first. A player's monster that defends there fights on its own, as it was when they
-- last came to a registrar. !pitwatch lists and takes you to those cages too.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.EXHIBITION_GAP_SECONDS   = 60 -- between one exhibition's end and the next one's start in a cage
xi.pankration.EXHIBITION_RETRY_SECONDS = 10 -- before a cage looks again for two bots that can fight
xi.pankration.WATCH_DISTANCE           = 30 -- yalms from a cage's centre to hear its bots' orders

-- Each exhibition cage's next start time, by cage key.
xi.pankration.exhibitions = xi.pankration.exhibitions or {}

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function exhibitionKey(cageKey)
    return 'exhibition:' .. cageKey
end

xi.pankration.exhibitionKey = exhibitionKey

local function sortedCageKeys()
    local keys = {}
    for key in pairs(xi.pankration.exhibitionCages or {}) do
        table.insert(keys, key)
    end

    table.sort(keys)
    return keys
end

-- The players in The Colosseum now, bots left out.
xi.pankration.colosseumWatchers = function()
    local watchers = {}
    local zone     = GetZone(xi.zone.THE_COLOSSEUM)
    if not zone then
        return watchers
    end

    for _, player in ipairs(zone:getPlayers() or {}) do
        if not (BotIsBot and BotIsBot(player:getID())) then
            table.insert(watchers, player)
        end
    end

    return watchers
end

local function announce(text)
    for _, player in ipairs(xi.pankration.colosseumWatchers()) do
        system(player, text)
    end
end

-- A bot's order in an exhibition, to the players standing near the cage.
xi.pankration.tellWatchers = function(match, text, name)
    local centre = match.cage.centre
    for _, player in ipairs(xi.pankration.colosseumWatchers()) do
        local dx = player:getXPos() - centre[1]
        local dz = player:getZPos() - centre[3]
        if math.sqrt(dx * dx + dz * dz) <= xi.pankration.WATCH_DISTANCE then
            player:printToPlayer(text, xi.msg.channel.SAY, name)
        end
    end
end

local function trainerText(match, side)
    local bot     = match.bots and match.bots[side]
    local name    = side == 'ally' and match.allyName or match.foeName
    local trainer = (bot and bot.name) or (side == 'ally' and match.allyTrainer or match.foeTrainer)
    if trainer then
        return string.format('%s\'s %s', trainer, name)
    end

    return name
end

xi.pankration.trainerText = trainerText

-- Two bot trainers whose monsters can fight each other, or nil.
xi.pankration.pickExhibitionPair = function()
    local ids, bots = xi.pankration.freeBotTrainers()
    if #ids < 2 then
        return nil
    end

    -- A bot that came to the Pit (pankration_ladder.lua's visits) goes first if it has a monster.
    local here = {}
    local zone = GetZone(xi.zone.THE_COLOSSEUM)
    for _, who in ipairs(zone and zone:getPlayers() or {}) do
        here[who:getID()] = true
    end

    local visiting = {}
    for index, id in ipairs(ids) do
        if here[id] then
            table.insert(visiting, index)
        end
    end

    local first
    if #visiting > 0 then
        first = visiting[math.randomInt(1, #visiting)]
    else
        first = math.randomInt(1, #ids)
    end

    for step = 0, #ids - 1 do
        local id       = ids[(first + step - 1) % #ids + 1]
        local level    = xi.pankration.botMonster(id).level
        local partners = {}
        for _, other in ipairs(ids) do
            if
                other ~= id and
                math.abs(xi.pankration.botMonster(other).level - level) <= xi.pankration.OPPONENT_SPREAD
            then
                table.insert(partners, other)
            end
        end

        if #partners > 0 then
            local other = partners[math.randomInt(1, #partners)]
            return xi.pankration.botOpponent(id, bots[id].name), xi.pankration.botOpponent(other, bots[other].name)
        end
    end

    return nil
end

-----------------------------------
-- The end of an exhibition
-----------------------------------
local function growSide(match, side, result)
    local bot = match.bots and match.bots[side]
    if not bot then
        return nil
    end

    local other      = side == 'ally' and 'foe' or 'ally'
    local myLevel    = side == 'ally' and match.allyLevel or match.foeLevel
    local theirLevel = side == 'ally' and match.foeLevel or match.allyLevel
    local news       = string.format('won an exhibition match in the Pit\'s %s cage against %s', match.cage.name, trainerText(match, other))
    local ok, mon = pcall(xi.pankration.growBotMonster, bot, myLevel, theirLevel, result, news)
    if not ok then
        print(string.format('[Pankration] exhibition, after the match: %s', tostring(mon)))
        return nil
    end

    if mon and mon.level > myLevel then
        return string.format('%s reached level %d.', trainerText(match, side), mon.level)
    end

    return nil
end

-- Ends an exhibition (or a bot bout, below) once: decides the result, clears the cage and tells the Colosseum. An
-- exhibition grows both bots' Pit monsters; a bout hands its result to its own onEnd, which tells the Colosseum what
-- it means (a ladder rank, a tournament round).
xi.pankration.endExhibition = function(cageKey, loserSide)
    local key   = exhibitionKey(cageKey)
    local match = xi.pankration.matches[key]
    if not match or match.over then
        return
    end

    match.over = true
    xi.pankration.matches[key] = nil

    local result = xi.pankration.sideResult(match, loserSide)
    xi.pankration.onMatchEnd(match, nil)
    xi.pankration.onSkillsEnd(match, nil)

    xi.pankration.despawnIfUp(match.allyId)
    xi.pankration.despawnIfUp(match.foeId)
    for id in pairs(match.holds or {}) do
        if xi.pankration.boutHolds[id] == key then
            xi.pankration.boutHolds[id] = nil
        end
    end

    if match.onEnd then
        for _, bot in pairs(match.bots or {}) do
            xi.pankration.botBusy[bot.id] = nil
        end

        -- A bout leaves the cage free for the next exhibition at once.
        local ok, err = pcall(match.onEnd, result, match)
        if not ok then
            print(string.format('[Pankration] bout, after the match: %s', tostring(err)))
        end

        return
    end

    local allyGrew = growSide(match, 'ally', result)
    local foeGrew  = growSide(match, 'foe', xi.pankration.otherResult(result))
    xi.pankration.exhibitions[cageKey] = os.time() + xi.pankration.EXHIBITION_GAP_SECONDS

    local line
    if result == xi.pankration.result.WIN then
        line = string.format('The gong sounds in the %s cage: %s beats %s.', match.cage.name, trainerText(match, 'ally'), trainerText(match, 'foe'))
    elseif result == xi.pankration.result.LOSS then
        line = string.format('The gong sounds in the %s cage: %s beats %s.', match.cage.name, trainerText(match, 'foe'), trainerText(match, 'ally'))
    else
        line = string.format('The gong sounds in the %s cage: %s and %s draw.', match.cage.name, trainerText(match, 'ally'), trainerText(match, 'foe'))
    end

    announce(line)
    for _, grew in ipairs({ allyGrew or false, foeGrew or false }) do
        if grew then
            announce(grew)
        end
    end
end

-----------------------------------
-- The start of an exhibition
-----------------------------------
-- Puts two monsters in the cage and starts their match, under the cage's exhibition key. opts (for a bout): onEnd,
-- called with the ally side's result; holds, trainers whose monsters are fighting here (a player's snapshot defending
-- is held so nothing else challenges it meanwhile); title, the start line's opening. Returns true if it started.
local function startInCage(cageKey, zone, allyOpp, foeOpp, opts)
    local cage = xi.pankration.cages[cageKey]
    local ally, foe = xi.pankration.freeSlots(zone)
    if not cage or not ally then
        return false
    end

    local allySide =
    {
        poolId     = allyOpp.poolId,
        level      = allyOpp.level,
        name       = xi.pankration.monsterName(allyOpp),
        spot       = cage.ally,
        allegiance = xi.allegiance.PLAYER,
    }
    local foeSide =
    {
        poolId     = foeOpp.poolId,
        level      = foeOpp.level,
        name       = xi.pankration.monsterName(foeOpp),
        spot       = cage.foe,
        allegiance = xi.allegiance.MOB,
    }

    if not xi.pankration.setUpMonster(zone, ally, allySide) then
        return false
    end

    if not xi.pankration.setUpMonster(zone, foe, foeSide) then
        xi.pankration.despawnIfUp(ally:getID())
        return false
    end

    opts = opts or {}
    local key = exhibitionKey(cageKey)
    xi.pankration.matchSerial = xi.pankration.matchSerial + 1
    local serial = xi.pankration.matchSerial
    local match  =
    {
        serial     = serial,
        cage       = cage,
        exhibition = cageKey,
        startedAt  = os.time(),
        allyId     = ally:getID(),
        foeId      = foe:getID(),
        allyLevel  = allySide.level,
        foeLevel   = foeSide.level,
        allyName   = allySide.name,
        foeName    = foeSide.name,
        onEnd      = opts.onEnd,
        holds      = {},
        -- Trainers' names for the lines, also for a side no bot gives orders to (a snapshot defending).
        allyTrainer = allyOpp.trainerName,
        foeTrainer  = foeOpp.trainerName,
    }
    xi.pankration.matches[key] = match
    for _, id in ipairs(opts.holds or {}) do
        match.holds[id] = true
        xi.pankration.boutHolds[id] = key
    end

    for side, mob in pairs({ ally = ally, foe = foe }) do
        mob:removeListener('PANKRATION_DEATH')
        mob:addListener('DEATH', 'PANKRATION_DEATH', function()
            local current = xi.pankration.matches[key]
            if current and current.serial == serial then
                xi.pankration.endExhibition(cageKey, side)
            end
        end)
    end

    ally:addEnmity(foe, 1, 1)
    foe:addEnmity(ally, 1, 1)
    xi.pankration.onMatchStart(key, match, allyOpp, foeOpp)
    xi.pankration.onSkillsStart(match, allyOpp, foeOpp)
    for side, opponent in pairs({ ally = allyOpp, foe = foeOpp }) do
        local ok, err = pcall(xi.pankration.onBotMatchStart, key, match, opponent, side)
        if not ok then
            print(string.format('[Pankration] exhibition, bot trainer\'s orders: %s', tostring(err)))
        end
    end

    ally:timer(xi.pankration.ROUND_SECONDS * 1000, function()
        local current = xi.pankration.matches[key]
        if current and current.serial == serial then
            xi.pankration.endExhibition(cageKey, nil)
        end
    end)

    announce(string.format('%s in the %s cage: %s (level %d) against %s (level %d). !pitwatch %s takes you to its platform.',
        opts.title or 'Exhibition', cage.name, trainerText(match, 'ally'), allySide.level, trainerText(match, 'foe'), foeSide.level, cageKey))
    return true
end

-- Starts an exhibition in the cage if two bots can fight and two slots are free. Returns true if it started.
xi.pankration.startExhibition = function(cageKey, zone)
    local allyOpp, foeOpp = xi.pankration.pickExhibitionPair()
    if not allyOpp then
        return false
    end

    return startInCage(cageKey, zone, allyOpp, foeOpp, nil)
end

-----------------------------------
-- Bouts: bot trainers' ladder challenges and tournament matches, fought in a cage while someone watches
-----------------------------------
-- (2026-12-13, Hurami: "can bot vs bot matches be shown in the cage?") A match between trainers who aren't here to
-- give orders themselves (bots, or a player's monster defending on its own) is fought in a free cage while a player
-- is in The Colosseum to see it, and played out on the monsters' strength otherwise, as before. BOUTS_LIVE switches it.
xi.pankration.BOUTS_LIVE = true

-- Trainers whose monsters are fighting a bout now, with the bout's key.
xi.pankration.boutHolds = xi.pankration.boutHolds or {}

xi.pankration.inBout = function(id)
    local key = xi.pankration.boutHolds[id]
    if key == nil then
        return false
    end

    local match = xi.pankration.matches[key]
    if match and not match.over and match.holds and match.holds[id] then
        return true
    end

    xi.pankration.boutHolds[id] = nil
    return false
end

-- A trainer who is here and has booked this cage for their own match keeps it free.
local function bookedHere(cage)
    for _, player in ipairs(xi.pankration.colosseumWatchers()) do
        if player:getCharVar(xi.pankration.vars.BOOKED) == cage.number then
            return true
        end
    end

    return false
end

-- The cage a bout can use now: the first of these keys that's free, or nil. Always nil with nobody here to watch.
xi.pankration.freeBoutCage = function(cageKeys)
    if not xi.pankration.BOUTS_LIVE or #xi.pankration.colosseumWatchers() == 0 then
        return nil
    end

    for _, cageKey in ipairs(cageKeys) do
        local cage = xi.pankration.cages[cageKey]
        if
            cage and
            not xi.pankration.cageBusy(cageKey) and
            not bookedHere(cage)
        then
            return cageKey
        end
    end

    return nil
end

-- Starts a bout between two opponents (the shape botOpponent gives) in the first free cage of cageKeys. opts as
-- startInCage's. Returns the cage's key, or nil if it wasn't started (then play it out away from the cage).
xi.pankration.startBout = function(cageKeys, allyOpp, foeOpp, opts)
    if not allyOpp or not foeOpp then
        return nil
    end

    for _, opponent in ipairs({ allyOpp, foeOpp }) do
        if
            not xi.pankration.pools[opponent.poolId] or
            (opponent.trainerId and xi.pankration.isBotBusy(opponent.trainerId))
        then
            return nil
        end
    end

    local cageKey = xi.pankration.freeBoutCage(cageKeys)
    local zone    = GetZone(xi.zone.THE_COLOSSEUM)
    if not cageKey or not zone then
        return nil
    end

    if not startInCage(cageKey, zone, allyOpp, foeOpp, opts) then
        return nil
    end

    return cageKey
end

-- Every cage, the given one first.
xi.pankration.cageKeysFrom = function(first)
    local keys = { first }
    for _, key in ipairs({ 'annihilation', 'bloodlust', 'carnage', 'diablo' }) do
        if key ~= first and xi.pankration.cages[key] then
            table.insert(keys, key)
        end
    end

    return keys
end

-- Called every second from the bot tick (pankration_bots.lua). Starts exhibitions while someone is in The Colosseum
-- to see them, and ends any that ran past the gong while the zone wasn't running its timers.
xi.pankration.exhibitionTick = function()
    if not xi.pankration.exhibitionCages then
        return
    end

    local now = os.time()
    for _, cageKey in ipairs(xi.pankration.cageKeysFrom('annihilation')) do
        local match = xi.pankration.matches[exhibitionKey(cageKey)]
        if match and now > match.startedAt + xi.pankration.ROUND_SECONDS + 10 then
            xi.pankration.endExhibition(cageKey, nil)
        end
    end

    if #xi.pankration.colosseumWatchers() == 0 then
        return
    end

    local zone = GetZone(xi.zone.THE_COLOSSEUM)
    for _, cageKey in ipairs(sortedCageKeys()) do
        if
            not xi.pankration.cageBusy(cageKey) and
            now >= (xi.pankration.exhibitions[cageKey] or 0)
        then
            if not xi.pankration.startExhibition(cageKey, zone) then
                xi.pankration.exhibitions[cageKey] = now + xi.pankration.EXHIBITION_RETRY_SECONDS
            end
        end
    end
end

-----------------------------------
-- !pitwatch
-----------------------------------
local function listExhibitions(player)
    local now  = os.time()
    local keys = sortedCageKeys()
    -- A bout in another cage is listed too.
    for _, cageKey in ipairs(xi.pankration.cageKeysFrom('annihilation')) do
        if
            not xi.pankration.exhibitionCages[cageKey] and
            xi.pankration.matches[exhibitionKey(cageKey)]
        then
            table.insert(keys, cageKey)
        end
    end

    for _, cageKey in ipairs(keys) do
        local cage  = xi.pankration.cages[cageKey]
        local match = xi.pankration.matches[exhibitionKey(cageKey)]
        if match then
            local ally = GetMobByID(match.allyId)
            local foe  = GetMobByID(match.foeId)
            local left = math.max(0, match.startedAt + xi.pankration.ROUND_SECONDS - now)
            system(player, string.format('%s: %s at %d%% against %s at %d%%, %d:%02d to the gong.',
                cage.name,
                trainerText(match, 'ally'), (ally and ally:isAlive()) and ally:getHPP() or 0,
                trainerText(match, 'foe'), (foe and foe:isAlive()) and foe:getHPP() or 0,
                math.floor(left / 60), left % 60))
        else
            system(player, string.format('%s: no match now. One starts while you\'re in The Colosseum, once two bot trainers\' monsters are within %d levels of each other.',
                cage.name, xi.pankration.OPPONENT_SPREAD))
        end
    end

    system(player, '!pitwatch <cage> takes you to a cage\'s platform.')
end

local function goWatch(player, cageKey)
    -- Exhibition cages, and a cage where a bout is on.
    local cage = xi.pankration.exhibitionCages[cageKey]
    if not cage and xi.pankration.matches[exhibitionKey(cageKey or '')] then
        cage = xi.pankration.cages[cageKey]
    end

    if not cage then
        system(player, string.format('Usage: !pitwatch, or !pitwatch with a cage: %s.', table.concat(sortedCageKeys(), ' or ')))
        return
    end

    if player:getZoneID() ~= xi.zone.THE_COLOSSEUM then
        system(player, 'You can watch from The Colosseum only.')
        return
    end

    if xi.pankration.matches[player:getID()] then
        system(player, 'Your own match is on. Watch once it\'s over.')
        return
    end

    local platform = cage.platform
    player:setPos(platform[1], platform[2], platform[3], platform[4])
end

local pitwatchCommand = {}
pitwatchCommand.cmdprops = { permission = 0, parameters = 's' }

pitwatchCommand.onTrigger = function(player, cageKey)
    if not cageKey or cageKey == '' then
        listExhibitions(player)
        return
    end

    goWatch(player, string.lower(cageKey))
end

xi.module.registerCommand('pitwatch', pitwatchCommand)
