-----------------------------------
-- XI: Forever Offline: Pankration, phase 5 part 5 (2026-12-13). Bots sign up at the Pit's registrars.
-- The build plan (Dec 12): bots go to the Pit as one of their town activities, sign up through the same NPCs and
-- menus as you, and take the queue spot a computer monster used to fill. bots_bcnm.lua is the model: a bot can't
-- answer an NPC's menu, so it walks up to the NPC, is seen to talk to it, and the exchange the menu would make is
-- made for it through the same functions yours use.
-- How it works here:
--   Every LADDER_VISIT_SECONDS (pankration_ladder.lua) an idle town bot with a Pit monster or a place on a ladder
--   comes to The Colosseum and goes to a cage's registrar with one piece of business, the first that fits:
--   - The weekly tournament: a bot on the Champion or Master ladder whose monster is level TOURNEY_LEVEL or more signs
--     up for next week (pankration_tournament.lua). Bots take at most TOURNEY_BOT_SEATS seats this way.
--   - A ladder challenge (VISIT_CHALLENGE_PERCENT of the time, or always for a bot with no Pit monster): the bot books
--     a trainer up to LADDER_REACH ranks above it at its ladder's registrar, by the same rules as the ladder's other
--     challenges (canLadderChallenge: a player defends from directly above only, once a day, and never while they're
--     here), then goes to the cage's command platform, and VISIT_BOUT_SECONDS later the two monsters fight it out in
--     a free cage, its ladder's first (part 6, pankration_exhibition.lua's bouts), or it's played out on their
--     strength when no cage is free.
--   - The queue: the bot signs up for a match and waits by that cage's command platform for QUEUE_SECONDS. When you
--     sign up for a match, a waiting bot whose monster is within OPPONENT_SPREAD levels of yours takes the other side
--     before any other bot trainer, and before the computer's monster (pankration_bots.lua's findBotOpponent).
--   The bot bows to the registrar and says what it wants in /say, and everyone in The Colosseum is told what was
--   signed or booked. bots_life.lua sends the bot home again after a few minutes, as before.
-- Not retail: bots pay no fees (they have no jettons), and a bot doesn't challenge a player who is in The Colosseum.
-- Kept in memory only: a visit or a place in the queue is lost if the server restarts.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.VISIT_TALK_SECONDS      = 4   -- after arriving, before the bot speaks to the registrar
xi.pankration.VISIT_ARRIVE_MOST       = 30  -- seconds to wait for the bot to come into The Colosseum
xi.pankration.VISIT_BOUT_SECONDS      = 20  -- between booking a ladder challenge and its result
xi.pankration.VISIT_CHALLENGE_PERCENT = 60  -- chance a bot that could book a challenge does, rather than queue
xi.pankration.QUEUE_SECONDS           = 240 -- how long a bot waits in the queue for your match
xi.pankration.VISIT_STAND_DISTANCE    = 2   -- yalms from the registrar where the bot stands

-- Bots on their way to a registrar or waiting for a challenge's result, by bot ID:
-- { kind ('tourney', 'challenge' or 'queue'), cage (key), phase, at, since, index, holder }.
xi.pankration.visits = xi.pankration.visits or {}

-- Bots waiting in the queue for a match, by bot ID: { cage (key), expires }.
xi.pankration.waitingBots = xi.pankration.waitingBots or {}

local cageKeys = { 'annihilation', 'bloodlust', 'carnage', 'diablo' }

local function now()
    return os.time()
end

local function isBot(id)
    return BotIsBot ~= nil and BotIsBot(id) == true
end

local function sortedKeys(list)
    local keys = {}
    for key in pairs(list) do
        table.insert(keys, key)
    end

    table.sort(keys)
    return keys
end

local function botSay(id, text)
    if BotChat then
        BotChat(id, 0, text)
    end
end

local function tellColosseum(text)
    for _, player in ipairs(xi.pankration.colosseumWatchers()) do
        player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
    end
end

-----------------------------------
-- Who visits, and why
-----------------------------------
-- The main ladder (1 to 4) a bot is on, and its rank there, or nil.
xi.pankration.botLadderPlace = function(id)
    for index = 1, #xi.pankration.ladders do
        local rank = xi.pankration.ladderRankOf(index, id)
        if rank then
            return index, rank
        end
    end

    return nil
end

-- Bots that could visit: free bot trainers with a Pit monster, and bots on a main ladder. By ID in order.
xi.pankration.visitorIds = function()
    local seen = {}
    local ids  = {}
    local function add(id)
        if
            not seen[id] and
            not xi.pankration.visits[id] and
            not xi.pankration.isBotBusy(id)
        then
            seen[id] = true
            table.insert(ids, id)
        end
    end

    for _, id in ipairs((xi.pankration.freeBotTrainers())) do
        add(id)
    end

    for index = 1, #xi.pankration.ladders do
        for _, id in ipairs(xi.pankration.ladderRanks(index)) do
            if isBot(id) then
                add(id)
            end
        end
    end

    table.sort(ids)
    return ids
end

local function playerHere(id)
    local player = not isBot(id) and GetPlayerByID(id)
    return player and player:getZoneID() == xi.zone.THE_COLOSSEUM
end

-- The ranks a bot at this place could book now, best first.
local function challengeTargets(index, rank, at)
    local targets = {}
    for target = rank - 1, math.max(1, rank - xi.pankration.LADDER_REACH), -1 do
        local holder = xi.pankration.ladderRanks(index)[target]
        if
            xi.pankration.canLadderChallenge(index, rank, target, at) and
            not playerHere(holder)
        then
            table.insert(targets, target)
        end
    end

    return targets
end

local function hasPitMonster(id)
    local mon = xi.pankration.botMonster(id)
    return mon ~= nil and xi.pankration.pools[mon.poolId] ~= nil
end

-- What a bot comes to do at a registrar: { kind, cage, index, holder }, or nil.
xi.pankration.chooseBusiness = function(id, at)
    for _, key in ipairs({ 'champion', 'master' }) do
        local index = xi.pankration.ladderIndex(key)
        if
            xi.pankration.ladderRankOf(index, id) and
            xi.pankration.tourneyBotCanSignUp(id)
        then
            return { kind = 'tourney', cage = xi.pankration.ladderDef(index).cage, index = index }
        end
    end

    local pit = hasPitMonster(id)
    local index, rank = xi.pankration.botLadderPlace(id)
    if index then
        local targets = challengeTargets(index, rank, at)
        if
            #targets > 0 and
            (not pit or math.randomInt(1, 100) <= xi.pankration.VISIT_CHALLENGE_PERCENT)
        then
            local target   = targets[math.randomInt(1, #targets)]
            local business =
            {
                kind   = 'challenge',
                cage   = xi.pankration.ladderDef(index).cage,
                index  = index,
                holder = xi.pankration.ladderRanks(index)[target],
            }
            return business
        end
    end

    if pit then
        return { kind = 'queue', cage = cageKeys[math.randomInt(1, #cageKeys)] }
    end

    return nil
end

-----------------------------------
-- Where the bot stands
-----------------------------------
local function registrarOf(cageKey)
    local zone = GetZone(xi.zone.THE_COLOSSEUM)
    local cage = xi.pankration.cages[cageKey]
    if not zone or not cage then
        return nil
    end

    return (zone:queryEntitiesByName(cage.registrar) or {})[1]
end

-- The game's facing from one point toward another, 0 to 255.
xi.pankration.facing = function(fromX, fromZ, toX, toZ)
    local angle = math.floor(math.atan2(toZ - fromZ, toX - fromX) * -(128 / math.pi))
    if angle < 0 then
        angle = angle + 256
    end

    return angle % 256
end

-- In front of the registrar, on the side toward the cage's command platform, facing the registrar.
xi.pankration.registrarSpot = function(cageKey)
    local cage = xi.pankration.cages[cageKey]
    local npc  = registrarOf(cageKey)
    if not npc then
        return { cage.platform[1], cage.platform[2], cage.platform[3], cage.platform[4] }
    end

    local x, y, z  = npc:getXPos(), npc:getYPos(), npc:getZPos()
    local dx, dz   = cage.platform[1] - x, cage.platform[3] - z
    local distance = math.sqrt(dx * dx + dz * dz)
    if distance < 0.01 then
        dx, dz, distance = 1, 0, 1
    end

    local standX = x + dx / distance * xi.pankration.VISIT_STAND_DISTANCE
    local standZ = z + dz / distance * xi.pankration.VISIT_STAND_DISTANCE
    return { standX, y, standZ, xi.pankration.facing(standX, standZ, x, z) }
end

-----------------------------------
-- The visit
-----------------------------------
-- Sends this bot to a registrar with its business. Returns false if it has none.
xi.pankration.beginVisit = function(bot)
    local id       = bot:getID()
    local t        = now()
    local business = xi.pankration.chooseBusiness(id, t)
    if not business then
        return false
    end

    local spot     = xi.pankration.registrarSpot(business.cage)
    business.phase = 'arriving'
    business.since = t
    business.at    = t
    xi.pankration.moveBotTo(bot, spot[1], spot[2], spot[3], spot[4])
    xi.pankration.visits[id] = business
    return true
end

local function walkToPlatform(id, cageKey)
    local platform = xi.pankration.cages[cageKey].platform
    if BotMoveTo then
        BotMoveTo(id, platform[1] + math.randomInt(-15, 15) / 10, platform[2], platform[3] + math.randomInt(-15, 15) / 10)
    end
end

local function ladderText(index)
    return xi.pankration.ladderDef(index).name .. ' ladder'
end

-- Signs up for next week's tournament.
local function signUp(id, registrar)
    if not xi.pankration.tourneyBotSignUp(id) then
        botSay(id, 'Oh, the tournament\'s full? Next week, then.')
        return
    end

    botSay(id, string.format('%s, put me down for next week\'s tournament, please.', registrar))
    tellColosseum(string.format('%s signs up for next week\'s tournament with %s.', xi.pankration.trainerName(id), registrar))
end

-- Books a challenge; the result comes VISIT_BOUT_SECONDS later. Returns true if it was booked.
local function book(id, visit, registrar, t)
    local index  = visit.index
    local rank   = xi.pankration.ladderRankOf(index, id)
    local target = xi.pankration.ladderRankOf(index, visit.holder)
    if
        not rank or
        not target or
        playerHere(visit.holder) or
        not xi.pankration.canLadderChallenge(index, rank, target, t)
    then
        botSay(id, 'Hm, never mind. Another time.')
        return false
    end

    local holderName = xi.pankration.trainerName(visit.holder)
    botSay(id, string.format('%s, I challenge %s for rank %d.', registrar, holderName, target))
    tellColosseum(string.format('%s challenges %s for rank %d of the %s.', xi.pankration.trainerName(id), holderName, target, ladderText(index)))
    walkToPlatform(id, visit.cage)
    return true
end

-- Tells The Colosseum how a challenge went (won: true, false, or nil when it was called off).
local function tellResult(id, visit, target, won)
    local index  = visit.index
    local name   = xi.pankration.trainerName(id)
    local holder = xi.pankration.trainerName(visit.holder)
    if won == nil then
        tellColosseum(string.format('%s\'s challenge against %s is called off.', name, holder))
    elseif won then
        botSay(id, 'Yes! That rank is mine!')
        tellColosseum(string.format('%s beats %s and takes rank %d of the %s.', name, holder, target, ladderText(index)))
    else
        botSay(id, 'Next time...')
        tellColosseum(string.format('%s holds rank %d of the %s against %s.', holder, target, ladderText(index), name))
    end
end

-- Fights a booked challenge in a cage while someone watches (part 6), or plays it out, and tells The Colosseum how it
-- went. A bot that went home has it played out.
local function bout(id, visit, t, here)
    local index  = visit.index
    local rank   = xi.pankration.ladderRankOf(index, id)
    local target = rank and xi.pankration.ladderRankOf(index, visit.holder)
    if
        here and
        target and
        xi.pankration.startLadderBout(index, rank, target, t, function(won)
            tellResult(id, visit, target, won)
        end)
    then
        return
    end

    local won = target and xi.pankration.ladderChallenge(index, rank, target, t)
    tellResult(id, visit, target, won)
end

-- Signs up for a match and waits in the queue.
local function queue(id, visit, registrar, t)
    if not hasPitMonster(id) or xi.pankration.isBotBusy(id) then
        return
    end

    xi.pankration.waitingBots[id] = { cage = visit.cage, expires = t + xi.pankration.QUEUE_SECONDS }
    botSay(id, string.format('%s, sign me up for a match, please. I\'ll wait for an opponent.', registrar))
    walkToPlatform(id, visit.cage)
end

local function talk(id, visit, t)
    local npc       = registrarOf(visit.cage)
    local registrar = xi.pankration.cages[visit.cage].registrar
    if BotEmote and xi.emote and xi.emote.BOW then
        BotEmote(id, npc, xi.emote.BOW, (xi.emoteMode and xi.emoteMode.MOTION) or 2)
    end

    if visit.kind == 'tourney' then
        signUp(id, registrar)
    elseif visit.kind == 'challenge' then
        if book(id, visit, registrar, t) then
            visit.phase = 'bout'
            visit.at    = t + xi.pankration.VISIT_BOUT_SECONDS
            return
        end
    else
        queue(id, visit, registrar, t)
    end

    xi.pankration.visits[id] = nil
end

-- Called every second from the ladder's tick.
xi.pankration.visitTick = function(t)
    for _, id in ipairs(sortedKeys(xi.pankration.visits)) do
        local visit = xi.pankration.visits[id]
        local bot   = GetPlayerByID(id)
        if not bot then
            xi.pankration.visits[id] = nil
        elseif visit.phase == 'arriving' then
            if bot:getZoneID() == xi.zone.THE_COLOSSEUM then
                visit.phase = 'talk'
                visit.at    = t + xi.pankration.VISIT_TALK_SECONDS
            elseif t - visit.since > xi.pankration.VISIT_ARRIVE_MOST then
                xi.pankration.visits[id] = nil
            end
        elseif t >= visit.at then
            if bot:getZoneID() ~= xi.zone.THE_COLOSSEUM then
                -- Gone home already: a booked challenge is still played out, as the ladder's own are.
                if visit.phase == 'bout' then
                    bout(id, visit, t, false)
                end

                xi.pankration.visits[id] = nil
            elseif visit.phase == 'talk' then
                talk(id, visit, t)
            else
                bout(id, visit, t, true)
                xi.pankration.visits[id] = nil
            end
        end
    end

    for _, id in ipairs(sortedKeys(xi.pankration.waitingBots)) do
        local bot = GetPlayerByID(id)
        if
            t >= xi.pankration.waitingBots[id].expires or
            not bot or
            bot:getZoneID() ~= xi.zone.THE_COLOSSEUM
        then
            xi.pankration.waitingBots[id] = nil
        end
    end
end

-----------------------------------
-- The queue, for pankration_bots.lua's findBotOpponent
-----------------------------------
xi.pankration.isWaitingBot = function(id)
    local waiting = xi.pankration.waitingBots[id]
    if not waiting then
        return false
    end

    local bot = GetPlayerByID(id)
    return now() < waiting.expires and bot ~= nil and bot:getZoneID() == xi.zone.THE_COLOSSEUM
end

xi.pankration.leaveQueue = function(id)
    xi.pankration.waitingBots[id] = nil
end
