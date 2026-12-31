-----------------------------------
-- XI: Forever Offline: Pankration, phase 5 part 4 (2026-12-12). The weekly tournament.
-- The build plan's weekly tournament (Dec 12), with all numbers starting values:
--   Sign up at any cage's registrar during the week for the next tournament: TOURNEY_FEE jettons, with an official
--   reflector's monster of level TOURNEY_LEVEL or more. Up to TOURNEY_SEATS players.
--   At the weekly reset (Monday 00:00 UTC, as the Pit ladders') the bracket is drawn: the Diablo champion first, then
--   the players who signed up, then the Champion ladder's bot trainers by rank, then the Master ladder's, until there
--   are 16. Four rounds, one match every TOURNEY_GAP_SECONDS while someone is online.
--   Your match: if you're in The Colosseum and free, you're offered it in the Diablo cage. Talk to Niwawa within
--   TOURNEY_OFFER_SECONDS to fight it, with your orders. If you're away or busy, your monster fights on its own (as it
--   was when you last came to a registrar): the stronger monster is likelier to win. Bot against bot is played out the
--   same way, and everyone in The Colosseum hears each result.
--   Prizes, for players: jettons for each match you win (TOURNEY_ROUND_JETTONS); the winner gets TOURNEY_WIN_GIL gil,
--   a Mythril Trophy (a retail Mog House furnishing) and the title Ultimate Champion of the World; the runner-up
--   TOURNEY_SECOND_GIL; the two other semi-finalists TOURNEY_SEMI_GIL. Pay waits for you if you're offline.
--   Part 5 (Dec 13): bots on the Champion and Master ladders sign up at a registrar too, when they visit the Pit
--   (pankration_visits.lua), in at most TOURNEY_BOT_SEATS seats and with no fee, and are drawn with that ladder's
--   monster.
--   Part 6 (Dec 13): a match that no player here fights themselves (bot against bot, or a player's monster defending
--   on its own) is fought in a cage, Diablo first, while someone is in The Colosseum to watch; otherwise played out.
-- Not retail: retail had no tournament. Two players who meet in the bracket don't fight live (the one online fights
-- the other's monster as it defends on its own).
-- Kept in server variables ([PitTourney]...: the sign-ups, the bracket, the round and match, the winners).
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.TOURNEY_SEATS         = 16
xi.pankration.TOURNEY_ROUNDS        = 4
xi.pankration.TOURNEY_FEE           = 100   -- jettons to sign up
xi.pankration.TOURNEY_LEVEL         = 30    -- the lowest monster level that may sign up
xi.pankration.TOURNEY_GAP_SECONDS   = 60    -- between one match and the next
xi.pankration.TOURNEY_OFFER_SECONDS = 600   -- to start your offered match with Niwawa
xi.pankration.TOURNEY_ROUND_JETTONS = { 100, 200, 300, 500 } -- for a win in round 1, 2, 3 and the final
xi.pankration.TOURNEY_WIN_GIL       = 100000
xi.pankration.TOURNEY_SECOND_GIL    = 50000
xi.pankration.TOURNEY_SEMI_GIL      = 25000

-- Where each seed sits in the bracket, so the top seeds meet last.
xi.pankration.tourneySeatOrder = { 1, 16, 8, 9, 5, 12, 4, 13, 6, 11, 3, 14, 7, 10, 2, 15 }

local roundNames = { 'Round 1', 'The quarter-finals', 'The semi-finals', 'The final' }

local tv =
{
    WEEK  = '[PitTourney]Week',     -- the week (plus 1) whose bracket this is
    SIGN  = '[PitTourney]Sign',     -- Sign1..16: players signed up for the next tournament
    SEAT  = '[PitTourney]Seat',     -- Seat1..16: the bracket's trainers (0: an empty seat)
    FROM  = '[PitTourney]From',     -- From1..16: the ladder a bot's monster comes from (0 for a player)
    LEVEL = '[PitTourney]Level',    -- Level1..16: a bot monster's level
    ROUND = '[PitTourney]Round',    -- the round being played (0: no tournament; 5: over)
    MATCH = '[PitTourney]Match',    -- the match being played in the round
    WIN   = '[PitTourney]Win',      -- Win<round>_<match>: who won
    NEXT  = '[PitTourney]Next',     -- when the next match is played
    OFFER = '[PitTourney]Offer',    -- when a player's offered match runs out (0: none)
    WHO   = '[PitTourney]OfferWho', -- the player offered it
}

xi.pankration.tourneyVars = tv

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
    end)
end

local function isBot(id)
    return BotIsBot ~= nil and BotIsBot(id) == true
end

local function getVar(id, name)
    local player = GetPlayerByID(id)
    if player then
        return player:getCharVar(name)
    end

    return GetCharVar(id, name) or 0
end

local function setVar(id, name, value)
    local player = GetPlayerByID(id)
    if player then
        player:setCharVar(name, value)
        return
    end

    SetCharVar(id, name, value)
end

local function get(name)
    return GetServerVariable(name) or 0
end

local function set(name, value)
    SetServerVariable(name, value)
end

local function name(id)
    if id == 0 then
        return 'nobody'
    end

    return xi.pankration.trainerName(id)
end

-----------------------------------
-- Sign-ups
-----------------------------------
xi.pankration.tourneySignups = function()
    local list = {}
    for seat = 1, xi.pankration.TOURNEY_SEATS do
        local id = get(tv.SIGN .. seat)
        if id > 0 then
            table.insert(list, id)
        end
    end

    return list
end

local function saveSignups(list)
    for seat = 1, xi.pankration.TOURNEY_SEATS do
        set(tv.SIGN .. seat, list[seat] or 0)
    end
end

local function signedUp(id)
    for _, who in ipairs(xi.pankration.tourneySignups()) do
        if who == id then
            return true
        end
    end

    return false
end

xi.pankration.tourneySignUp = function(player)
    local id   = player:getID()
    local data = xi.pankration.officialData(player)
    if not data then
        system(player, 'Bring your official soul reflector with a monster in it to sign up.')
        return false
    end

    if signedUp(id) then
        system(player, 'You\'re signed up already.')
        return false
    end

    if data.level < xi.pankration.TOURNEY_LEVEL then
        system(player, string.format('The tournament is for monsters of level %d or more, and yours is level %d.', xi.pankration.TOURNEY_LEVEL, data.level))
        return false
    end

    local list = xi.pankration.tourneySignups()
    if #list >= xi.pankration.TOURNEY_SEATS then
        system(player, 'Next week\'s tournament is full.')
        return false
    end

    local owned = player:getCurrency('jetton')
    if owned < xi.pankration.TOURNEY_FEE then
        system(player, string.format('Signing up costs %d jettons, and you have %d.', xi.pankration.TOURNEY_FEE, owned))
        return false
    end

    player:delCurrency('jetton', xi.pankration.TOURNEY_FEE)
    table.insert(list, id)
    saveSignups(list)
    xi.pankration.saveSnapshot(player, data)
    system(player, string.format('You\'re signed up for the next weekly tournament (%d jettons). It starts after the weekly reset, Monday 00:00 UTC. Be in the Pit then to fight your matches yourself.', xi.pankration.TOURNEY_FEE))
    return true
end

-- Part 5 (Dec 13): a bot on the Champion or Master ladder signs up at a registrar. Bots pay no fee (they have no
-- jettons) and take at most TOURNEY_BOT_SEATS seats this way, so players always find room. Returns true if it did.
xi.pankration.TOURNEY_BOT_SEATS = 8

xi.pankration.tourneyBotCanSignUp = function(id)
    if signedUp(id) then
        return false
    end

    local list = xi.pankration.tourneySignups()
    local bots = 0
    for _, who in ipairs(list) do
        if isBot(who) then
            bots = bots + 1
        end
    end

    if #list >= xi.pankration.TOURNEY_SEATS or bots >= xi.pankration.TOURNEY_BOT_SEATS then
        return false
    end

    for _, key in ipairs({ 'champion', 'master' }) do
        local index = xi.pankration.ladderIndex(key)
        local rank  = xi.pankration.ladderRankOf(index, id)
        if
            rank and
            xi.pankration.ladderMonster(index, id) and
            xi.pankration.rankLevel(index, rank) >= xi.pankration.TOURNEY_LEVEL
        then
            return true
        end
    end

    return false
end

xi.pankration.tourneyBotSignUp = function(id)
    if not xi.pankration.tourneyBotCanSignUp(id) then
        return false
    end

    local list = xi.pankration.tourneySignups()
    table.insert(list, id)
    saveSignups(list)
    return true
end

xi.pankration.tourneyWithdraw = function(player)
    local id   = player:getID()
    local list = xi.pankration.tourneySignups()
    for seat, who in ipairs(list) do
        if who == id then
            table.remove(list, seat)
            saveSignups(list)
            player:addCurrency('jetton', xi.pankration.TOURNEY_FEE)
            system(player, string.format('You withdrew from next week\'s tournament, and your %d jettons came back.', xi.pankration.TOURNEY_FEE))
            return true
        end
    end

    return false
end

-----------------------------------
-- The bracket
-----------------------------------
local function matchesIn(round)
    return xi.pankration.TOURNEY_SEATS / 2 ^ round
end

-- The two trainers of this match: the seats in round 1, the winners of the round before after that.
xi.pankration.tourneyPair = function(round, match)
    if round == 1 then
        return get(tv.SEAT .. (2 * match - 1)), get(tv.SEAT .. (2 * match))
    end

    return get(string.format('%s%d_%d', tv.WIN, round - 1, 2 * match - 1)), get(string.format('%s%d_%d', tv.WIN, round - 1, 2 * match))
end

local function seatOf(id)
    for seat = 1, xi.pankration.TOURNEY_SEATS do
        if get(tv.SEAT .. seat) == id then
            return seat
        end
    end

    return nil
end

-- Draws the bracket from the sign-ups, the Diablo champion and the ladders' bots. Returns how many seats were filled.
xi.pankration.drawBracket = function(signups)
    local seeds = {}
    local from  = {}
    local level = {}
    local taken = {}

    local function add(id, ladder, lv)
        if id and id > 0 and not taken[id] and #seeds < xi.pankration.TOURNEY_SEATS then
            taken[id] = true
            table.insert(seeds, id)
            from[id]  = ladder
            level[id] = lv
        end
    end

    local champion = xi.pankration.ladderIndex('champion')
    local master   = xi.pankration.ladderIndex('master')
    local holder   = xi.pankration.champion()
    if holder > 0 then
        add(holder, isBot(holder) and champion or 0, xi.pankration.rankLevel(champion, 1))
    end

    -- A bot that signed up at a registrar (part 5, pankration_visits.lua) brings its Champion or Master ladder
    -- monster; one that has left both ladders since has none, and its seat goes to the next bot.
    for _, id in ipairs(signups) do
        if not isBot(id) then
            add(id, 0, 0)
        else
            for _, index in ipairs({ champion, master }) do
                local rank = xi.pankration.ladderRankOf(index, id)
                if rank and xi.pankration.ladderMonster(index, id) then
                    add(id, index, xi.pankration.rankLevel(index, rank))
                    break
                end
            end
        end
    end

    for _, index in ipairs({ champion, master }) do
        for rank, id in ipairs(xi.pankration.ladderRanks(index)) do
            if isBot(id) and xi.pankration.ladderMonster(index, id) then
                add(id, index, xi.pankration.rankLevel(index, rank))
            end
        end
    end

    for seed, seat in ipairs(xi.pankration.tourneySeatOrder) do
        local id = seeds[seed] or 0
        set(tv.SEAT .. seat, id)
        set(tv.FROM .. seat, id > 0 and from[id] or 0)
        set(tv.LEVEL .. seat, id > 0 and level[id] or 0)
    end

    for round = 1, xi.pankration.TOURNEY_ROUNDS do
        for match = 1, matchesIn(round) do
            set(string.format('%s%d_%d', tv.WIN, round, match), 0)
        end
    end

    return #seeds
end

-- How strong a trainer's monster is for a match played out away from the cage.
local function power(id)
    if id == 0 then
        return 0
    end

    local seat = seatOf(id)
    local from = seat and get(tv.FROM .. seat) or 0
    if from > 0 then
        local mon = xi.pankration.ladderMonster(from, id)
        if mon then
            return xi.pankration.ladderPower(get(tv.LEVEL .. seat), mon.discipline, #mon.feralSkills)
        end
    end

    return xi.pankration.snapshotPower(id)
end

-- A tournament opponent's monster for your live match (the shape botOpponent gives), or nil.
local function opponentFor(id)
    local seat = seatOf(id)
    local from = seat and get(tv.FROM .. seat) or 0
    if from > 0 then
        local opponent = xi.pankration.ladderBotOpponent(from, id, nil)
        if opponent then
            opponent.level = get(tv.LEVEL .. seat)
        end

        return opponent
    end

    return xi.pankration.snapshotOpponent(id)
end

local function tellAll(text)
    local told = {}
    for _, player in ipairs(xi.pankration.colosseumWatchers and xi.pankration.colosseumWatchers() or {}) do
        told[player:getID()] = true
        system(player, text)
    end

    for seat = 1, xi.pankration.TOURNEY_SEATS do
        local id     = get(tv.SEAT .. seat)
        local player = id > 0 and not told[id] and GetPlayerByID(id)
        if player and not isBot(id) then
            told[id] = true
            system(player, text)
        end
    end
end

-----------------------------------
-- Prizes
-----------------------------------
local function prize(id, gil, jettons, what)
    if id == 0 or isBot(id) then
        return
    end

    xi.pankration.pay(id, gil, jettons)
    local player = GetPlayerByID(id)
    if player then
        if gil > 0 and jettons > 0 then
            system(player, string.format('%s: %d gil and %d jettons.', what, gil, jettons))
        elseif gil > 0 then
            system(player, string.format('%s: %d gil.', what, gil))
        else
            system(player, string.format('%s: %d jettons.', what, jettons))
        end
    end
end

local function finish()
    local final = xi.pankration.TOURNEY_ROUNDS
    local winner = get(string.format('%s%d_1', tv.WIN, final))
    local a, b   = xi.pankration.tourneyPair(final, 1)
    local second = winner == a and b or a
    tellAll(string.format('%s wins the weekly Pankration tournament!', name(winner)))

    prize(winner, xi.pankration.TOURNEY_WIN_GIL, 0, 'You won the weekly tournament')
    if winner > 0 and not isBot(winner) then
        local player = GetPlayerByID(winner)
        for _, line in ipairs({ xi.pankration.giveTrophy(winner), xi.pankration.giveTitle(winner, 'tournament') }) do
            if player and line then
                system(player, line)
            end
        end
    end

    prize(second, xi.pankration.TOURNEY_SECOND_GIL, 0, 'Runner-up in the weekly tournament')
    for match = 1, 2 do
        local x, y = xi.pankration.tourneyPair(final - 1, match)
        local won  = get(string.format('%s%d_%d', tv.WIN, final - 1, match))
        prize(won == x and y or x, xi.pankration.TOURNEY_SEMI_GIL, 0, 'A semi-final in the weekly tournament')
    end

    set(tv.ROUND, final + 1)
end

-- Records the winner of the match being played and moves on to the next one.
local function record(winner, loser, how)
    local round = get(tv.ROUND)
    local match = get(tv.MATCH)
    set(string.format('%s%d_%d', tv.WIN, round, match), winner)
    set(tv.OFFER, 0)
    set(tv.WHO, 0)

    if winner > 0 and loser > 0 then
        tellAll(string.format('Weekly tournament, %s: %s beat %s%s.', string.lower(roundNames[round]), name(winner), name(loser), how or ''))
    end

    prize(winner, 0, xi.pankration.TOURNEY_ROUND_JETTONS[round], string.format('You won your %s tournament match', string.lower(roundNames[round])))

    if match < matchesIn(round) then
        set(tv.MATCH, match + 1)
    elseif round < xi.pankration.TOURNEY_ROUNDS then
        set(tv.ROUND, round + 1)
        set(tv.MATCH, 1)
        tellAll(string.format('Weekly tournament: %s begin.', string.lower(roundNames[round + 1])))
    else
        finish()
    end
end

-- Plays the match out away from the cage, by the two monsters' strength.
local function playOut(a, b)
    if a == 0 or b == 0 then
        record(a == 0 and b or a, 0)
        return
    end

    local chance = xi.pankration.challengeChance(power(a), power(b))
    if math.randomInt(1, 100) <= chance then
        record(a, b)
    else
        record(b, a)
    end
end

-- Whether the player can be offered a live match now.
local function canOffer(id)
    local player = GetPlayerByID(id)
    return player ~= nil and
        player:getZoneID() == xi.zone.THE_COLOSSEUM and
        xi.pankration.matches[id] == nil and
        player:getCharVar(xi.pankration.vars.BOOKED) == 0 and
        player:getCharVar(xi.pankration.vars.RESULT) == xi.pankration.result.NONE and
        xi.pankration.officialData(player) ~= nil
end

local function offer(t, playerId, otherId)
    local round  = get(tv.ROUND)
    local match  = get(tv.MATCH)
    local player = GetPlayerByID(playerId)
    local cage   = xi.pankration.cages.diablo
    player:setCharVar(xi.pankration.vars.BOOKED, cage.number)
    player:setCharVar(xi.pankration.vars.CHALLENGE, xi.pankration.TOURNEY * 100 + round * 20 + match)
    player:setCharVar(xi.pankration.ladderVars.TARGET, otherId)
    set(tv.OFFER, t + xi.pankration.TOURNEY_OFFER_SECONDS)
    set(tv.WHO, playerId)
    system(player, string.format('Weekly tournament, %s: your match against %s is ready in the Diablo cage. Talk to %s within %d minutes, or your monster fights on its own.',
        string.lower(roundNames[round]), name(otherId), cage.official, math.floor(xi.pankration.TOURNEY_OFFER_SECONDS / 60)))
end

-- Part 6 (Dec 13): a match no player here fights themselves, between bots or a monster defending on its own, is
-- fought in a cage (Diablo first) while someone is in The Colosseum to see it (pankration_exhibition.lua's bouts).
-- The bout being fought, in memory: { week, round, match }. A restart forgets it, and the match is played again.
xi.pankration.tourneyBout = nil

local function boutOn()
    local bout = xi.pankration.tourneyBout
    if not bout then
        return false
    end

    local match = xi.pankration.matches[bout.key]
    if match and not match.over and match.serial == bout.serial then
        return true
    end

    xi.pankration.tourneyBout = nil
    return false
end

local function startBout(a, b)
    if a == 0 or b == 0 or not xi.pankration.startBout then
        return false
    end

    local round   = get(tv.ROUND)
    local match   = get(tv.MATCH)
    local week    = get(tv.WEEK)
    local cageKey = xi.pankration.startBout(xi.pankration.cageKeysFrom('diablo'), opponentFor(a), opponentFor(b),
    {
        title = string.format('Weekly tournament, %s', string.lower(roundNames[round])),
        holds = { a, b },
        onEnd = function(result, bout)
            xi.pankration.tourneyBout = nil
            if get(tv.WEEK) ~= week or get(tv.ROUND) ~= round or get(tv.MATCH) ~= match then
                return
            end

            local aWins = result == xi.pankration.result.WIN
            if result == xi.pankration.result.DRAW then
                -- A draw at the gong: the stronger monster is likelier to go through, as when it's played out.
                aWins = math.randomInt(1, 100) <= xi.pankration.challengeChance(power(a), power(b))
            end

            local how = string.format(' in the %s cage', bout.cage.name)
            if aWins then
                record(a, b, how)
            else
                record(b, a, how)
            end

            set(tv.NEXT, os.time() + xi.pankration.TOURNEY_GAP_SECONDS)
        end,
    })
    if not cageKey then
        return false
    end

    local key = xi.pankration.exhibitionKey(cageKey)
    xi.pankration.tourneyBout = { key = key, serial = xi.pankration.matches[key].serial }
    return true
end

-- The next match: offered to a player who's here and free, otherwise fought in a cage for those here to watch, or
-- played out.
local function nextMatch(t)
    local a, b = xi.pankration.tourneyPair(get(tv.ROUND), get(tv.MATCH))
    for _, pair in ipairs({ { a, b }, { b, a } }) do
        local id = pair[1]
        if id > 0 and not isBot(id) and canOffer(id) then
            offer(t, id, pair[2])
            return
        end
    end

    if startBout(a, b) then
        return
    end

    playOut(a, b)
end

-- An offer that ran out: the booking goes, and the match is played out.
local function offerLapsed()
    local who  = get(tv.WHO)
    local code = getVar(who, xi.pankration.vars.CHALLENGE)
    if math.floor(code / 100) == xi.pankration.TOURNEY then
        setVar(who, xi.pankration.vars.BOOKED, 0)
        setVar(who, xi.pankration.vars.CHALLENGE, 0)
        setVar(who, xi.pankration.ladderVars.TARGET, 0)
    end

    local player = GetPlayerByID(who)
    if player then
        system(player, 'Your tournament match wasn\'t started in time, so your monster fought it on its own.')
    end

    local a, b = xi.pankration.tourneyPair(get(tv.ROUND), get(tv.MATCH))
    playOut(a, b)
end

-- A tournament still running is played out to its end.
local function playOutAll()
    xi.pankration.tourneyBout = nil
    local guard = 0
    while
        get(tv.ROUND) >= 1 and
        get(tv.ROUND) <= xi.pankration.TOURNEY_ROUNDS and
        guard < xi.pankration.TOURNEY_SEATS
    do
        guard = guard + 1
        if get(tv.OFFER) > 0 then
            offerLapsed()
        else
            local a, b = xi.pankration.tourneyPair(get(tv.ROUND), get(tv.MATCH))
            playOut(a, b)
        end
    end
end

-- Draws the bracket from the sign-ups (which then empty for the next week) and starts the first round.
xi.pankration.startTourney = function(t)
    local signups = xi.pankration.tourneySignups()
    saveSignups({})
    xi.pankration.drawBracket(signups)
    set(tv.ROUND, 1)
    set(tv.MATCH, 1)
    set(tv.OFFER, 0)
    set(tv.WHO, 0)
    set(tv.NEXT, t + xi.pankration.TOURNEY_GAP_SECONDS)
    tellAll(string.format('The weekly Pankration tournament is drawn: %d trainers, one match a minute. !pittourney shows the bracket.', xi.pankration.TOURNEY_SEATS))
end

-----------------------------------
-- The tick (pankration_ladder.lua's)
-----------------------------------
xi.pankration.tourneyTick = function(t)
    local week   = xi.pankration.weekOf(t)
    local stored = get(tv.WEEK)
    if stored ~= week + 1 then
        -- A tournament still running when the week ends is played out to its end first.
        playOutAll()

        set(tv.WEEK, week + 1)
        -- Only when someone signed up. The first time this runs, the week is simply noted, and any sign-ups wait for
        -- the next one.
        if stored == 0 or #xi.pankration.tourneySignups() == 0 then
            set(tv.ROUND, 0)
            return
        end

        xi.pankration.startTourney(t)
        return
    end

    local round = get(tv.ROUND)
    if round < 1 or round > xi.pankration.TOURNEY_ROUNDS then
        return
    end

    -- A bout in a cage: its gong moves the tournament on.
    if boutOn() then
        return
    end

    local offered = get(tv.OFFER)
    if offered > 0 then
        local who = get(tv.WHO)
        -- Waiting for the offered match to start, or for its gong.
        if xi.pankration.matches[who] or t < offered then
            return
        end

        offerLapsed()
        set(tv.NEXT, t + xi.pankration.TOURNEY_GAP_SECONDS)
        return
    end

    if t >= get(tv.NEXT) then
        nextMatch(t)
        set(tv.NEXT, t + xi.pankration.TOURNEY_GAP_SECONDS)
    end
end

-----------------------------------
-- Your live match (pankration_ladder.lua's ladderOpponent and onLadderMatchEnd send it here)
-----------------------------------
local function decode(code)
    return math.floor(code / 20), code % 20
end

xi.pankration.tourneyOpponent = function(player, cage, data, code, targetId)
    local round, match = decode(code)
    local id           = player:getID()
    local a, b         = xi.pankration.tourneyPair(round, match)
    if
        get(tv.ROUND) ~= round or
        get(tv.MATCH) ~= match or
        get(tv.WHO) ~= id or
        not ((a == id and b == targetId) or (b == id and a == targetId))
    then
        return nil, nil, 'That tournament match was already decided.'
    end

    if cage.key ~= 'diablo' then
        return nil, nil, 'Tournament matches are in the Diablo cage.'
    end

    if isBot(targetId) and xi.pankration.isBotBusy(targetId) then
        return nil, nil, 'Your opponent is in another match right now. Ask me again after its gong.'
    end

    local opponent = opponentFor(targetId)
    if not opponent then
        return nil, nil, 'Your opponent\'s monster isn\'t here. Ask me again in a moment.'
    end

    return opponent, { ladder = xi.pankration.TOURNEY, rank = code, targetId = targetId, title = string.format('Weekly tournament, %s', string.lower(roundNames[round])) }
end

xi.pankration.onTourneyMatchEnd = function(match, result, playerId, player)
    local lines        = {}
    local challenge    = match.challenge
    local round, which = decode(challenge.rank)
    if get(tv.ROUND) ~= round or get(tv.MATCH) ~= which then
        return lines
    end

    local results = xi.pankration.result
    local other   = challenge.targetId
    local won     = result == results.WIN
    local how     = ''
    if result == results.DRAW then
        -- A draw goes to the stronger monster, by the same odds as a match played out.
        won = math.randomInt(1, 100) <= xi.pankration.challengeChance(xi.pankration.snapshotPower(playerId), power(other))
        how = ' after a draw, on the judges\' call'
    end

    if won then
        table.insert(lines, string.format('You beat %s in the weekly tournament%s.', name(other), how))
        record(playerId, other, how)
    else
        table.insert(lines, string.format('%s beat you in the weekly tournament%s.', name(other), how))
        record(other, playerId, how)
    end

    set(tv.NEXT, os.time() + xi.pankration.TOURNEY_GAP_SECONDS)
    return lines
end

-----------------------------------
-- The registrars' tournament menu and !pittourney
-----------------------------------
local function bracketLines(myId)
    local lines = {}
    local round = get(tv.ROUND)
    if round < 1 then
        table.insert(lines, 'No tournament this week.')
    elseif round > xi.pankration.TOURNEY_ROUNDS then
        table.insert(lines, string.format('This week\'s tournament is over: %s won it.', name(get(string.format('%s%d_1', tv.WIN, xi.pankration.TOURNEY_ROUNDS)))))
    else
        table.insert(lines, string.format('This week\'s tournament: %s, match %d of %d.', string.lower(roundNames[round]), get(tv.MATCH), matchesIn(round)))
        for match = 1, matchesIn(round) do
            local a, b = xi.pankration.tourneyPair(round, match)
            local won  = get(string.format('%s%d_%d', tv.WIN, round, match))
            local you  = (a == myId or b == myId) and ' (you)' or ''
            if won > 0 then
                table.insert(lines, string.format('%s against %s: %s won%s.', name(a), name(b), name(won), you))
            else
                table.insert(lines, string.format('%s against %s%s.', name(a), name(b), you))
            end
        end
    end

    local signups = xi.pankration.tourneySignups()
    local mine    = signedUp(myId) and ' You\'re signed up.' or ''
    table.insert(lines, string.format('Next week\'s tournament: %d of %d players signed up.%s', #signups, xi.pankration.TOURNEY_SEATS, mine))
    return lines
end

local function showBracket(player)
    for _, line in ipairs(bracketLines(player:getID())) do
        system(player, line)
    end
end

xi.pankration.showBracket = showBracket

xi.pankration.tourneyMenu = function(player)
    local options = {}
    if signedUp(player:getID()) then
        table.insert(options, { string.format('Withdraw (your %d jettons back)', xi.pankration.TOURNEY_FEE), xi.pankration.tourneyWithdraw })
    else
        table.insert(options, { string.format('Sign up for next week: %d jettons', xi.pankration.TOURNEY_FEE), xi.pankration.tourneySignUp })
    end

    table.insert(options, { 'This week\'s bracket', showBracket })
    table.insert(options, { 'Never mind', function(p)
    end })

    sendMenu(player, { title = string.format('The weekly tournament: monsters level %d and up, 16 trainers', xi.pankration.TOURNEY_LEVEL), options = options })
end

local tourneyCommand = {}
tourneyCommand.cmdprops = { permission = 0, parameters = 's' }

-- !pittourney shows the bracket. A GM can start the tournament now with !pittourney start, from whoever signed up,
-- to try it without waiting for Monday (a tournament still running is played out first).
tourneyCommand.onTrigger = function(player, arg)
    if string.lower(arg or '') == 'start' and player:getGMLevel() > 0 then
        playOutAll()
        xi.pankration.startTourney(os.time())
        return
    end

    showBracket(player)
    system(player, 'Sign up at any cage\'s registrar in The Colosseum.')
end

xi.module.registerCommand('pittourney', tourneyCommand)
