-----------------------------------
-- XI: Forever Offline: Pankration, phase 5 part 1 (2026-12-12). Bot trainers in the Pit.
-- The build plan (Dec 12): bots catch monsters while they hunt and keep their own official reflectors, so each bot
-- trainer has a monster of its own; bots take the queue spot the computer's monster used to fill; they give orders
-- in line with their personality; and their monsters level up from real matches.
-- How it works here:
--   Catching: a bot that has no monster yet has a CATCH_PERCENT chance to catch each monster it defeats, if the
--     monster's family isn't prohibited and its look is known (pankration_pools.lua). The monster's level, name,
--     innate skill, temperament and aggressiveness follow the same rules as yours (makeReflector), with temperament
--     and aggressiveness leaning the way the bot's style does (bots_craft.lua: hunter, crafter, gatherer, merchant,
--     allround). Kills are seen through a DEFEATED_MOB listener on each online bot, set up from xi.bots.onTick.
--   Matches: when you sign up, a bot trainer whose monster is within OPPONENT_SPREAD levels of yours takes the other
--     side (pankration_match.lua); with none, the computer's monster fights you as before. The bot's monster brings
--     its feral skills, and the bot shouts orders through its speaking tube every ORDER_SECONDS, as often as its
--     style likes, obeyed as often as its monster's discipline allows.
--   Growth: after the match the bot's monster gains experience and levels by the same table as yours, its skills
--     gain a level, its discipline rises if the bot gave orders, and on each new level it may learn a feral skill.
--   !pitbots lists the bot trainers and their monsters. !pitbots catch <bot> gives a bot a monster near your
--     monster's level now, for testing, instead of waiting for it to catch one.
-- Not retail: bots don't use a Soultrapper item or plates (exhibitions are in pankration_exhibition.lua, and the
-- ladders, ladder trainers' orders and bots visiting the Pit in pankration_ladder.lua, part 3). From part 5 (Dec 13)
-- a visiting bot signs up at a registrar and waits in the queue, and findBotOpponent picks a waiting bot first
-- (pankration_visits.lua). A bot's monster is kept in its character variables ([PitBot]...), not
-- in an item.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.CATCH_PERCENT      = 3   -- chance per defeated monster, for a bot with no monster yet
xi.pankration.CATCH_SCAN_SECONDS = 5   -- how often online bots are checked for a zone change (their listener)
xi.pankration.BOT_MOST_SKILLS    = 4   -- the innate skill and up to 3 learned ones
xi.pankration.BOT_LEARN_PERCENT  = 50  -- chance to learn a feral skill on each new level
xi.pankration.BOT_OWN_PERCENT    = 15  -- chance an order is "You're on your own!"
xi.pankration.BOT_LIST_MOST      = 20  -- lines !pitbots shows

xi.pankration.botVars =
{
    MONSTER = '[PitBot]Monster', -- pool + level, temperament and aggressiveness
    NAME    = '[PitBot]Name',
    EXP     = '[PitBot]Exp',     -- experience + discipline
    RECORD  = '[PitBot]Record',  -- wins and losses
    SKILL   = '[PitBot]Skill',   -- [PitBot]Skill1..4: skill ID and level
}

-- The styles in bots_craft.lua's order ([Bot]Style 1-5). temper and aggro are the ranges a caught monster starts
-- in, orders the percent chance to give one every ORDER_SECONDS, leans the orders it likes when nothing presses.
xi.pankration.botStyles =
{
    { name = 'hunter',   temper = { 10, 15 }, aggro = { 10, 15 }, orders = 60, discipline = 8,  leans = { 'Wild', 'Aggressive' } },
    { name = 'crafter',  temper = { 0, 5 },   aggro = { 5, 10 },  orders = 40, discipline = 24, leans = { 'Tame' } },
    { name = 'gatherer', temper = { 5, 10 },  aggro = { 0, 5 },   orders = 30, discipline = 16, leans = { 'Defensive' } },
    { name = 'merchant', temper = { 0, 5 },   aggro = { 0, 5 },   orders = 25, discipline = 16, leans = { 'Tame', 'Defensive' } },
    { name = 'allround', temper = { 4, 11 },  aggro = { 4, 11 },  orders = 45, discipline = 8,  leans = { 'Tame', 'Wild', 'Defensive', 'Aggressive' } },
}
xi.pankration.BOT_STYLE_DEFAULT = 5

-- Bot monsters read so far, by bot character ID (false: none).
xi.pankration.botCache = xi.pankration.botCache or {}
-- The zone each online bot's catch listener was set up in.
xi.pankration.botHooks = xi.pankration.botHooks or {}

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function randomIn(range)
    return math.randomInt(range[1], range[2])
end

local function sortedIds(list)
    local ids = {}
    for id in pairs(list) do
        table.insert(ids, id)
    end

    table.sort(ids)
    return ids
end

-----------------------------------
-- A bot's monster in its character variables
-----------------------------------
local pack =
{
    level      = 8192,     -- pool IDs go up to 8171
    temper     = 524288,   -- level (6 bits) above the pool
    aggro      = 8388608,  -- temperament (4 bits) above the level
    last       = 64,
    discipline = 1024,     -- experience is at most EXP_MOST (250)
    wins       = 65536,
    most       = 32767,
    skill      = 64,       -- skill levels are at most 50
}

-- vars and slots default to the bot's own monster's; a ladder monster (pankration_ladder.lua) has its own.
xi.pankration.packBotMonster = function(mon, vars, slots)
    vars  = vars or xi.pankration.botVars
    slots = slots or xi.pankration.BOT_MOST_SKILLS
    local packed =
    {
        [vars.MONSTER] = mon.poolId + mon.level * pack.level + mon.temperament * pack.temper + mon.aggressiveness * pack.aggro,
        [vars.NAME]    = mon.nameFirst * pack.last + mon.nameLast,
        [vars.EXP]     = mon.exp + mon.discipline * pack.discipline,
        [vars.RECORD]  = math.min(mon.wins, pack.most) * pack.wins + math.min(mon.losses, pack.most),
    }

    for slot = 1, slots do
        local skill = mon.feralSkills[slot]
        packed[vars.SKILL .. slot] = skill and (skill.skillId * pack.skill + skill.level) or 0
    end

    return packed
end

-- The monster from its variables (get(name) returns one), or nil if the bot has none.
xi.pankration.unpackBotMonster = function(get, vars, slots)
    vars          = vars or xi.pankration.botVars
    slots         = slots or xi.pankration.BOT_MOST_SKILLS
    local monster = get(vars.MONSTER)
    if monster <= 0 then
        return nil
    end

    local name   = get(vars.NAME)
    local exp    = get(vars.EXP)
    local record = get(vars.RECORD)
    local mon    =
    {
        poolId         = monster % pack.level,
        level          = math.floor(monster / pack.level) % 64,
        temperament    = math.floor(monster / pack.temper) % 16,
        aggressiveness = math.floor(monster / pack.aggro) % 16,
        nameFirst      = math.floor(name / pack.last),
        nameLast       = name % pack.last,
        exp            = exp % pack.discipline,
        discipline     = math.floor(exp / pack.discipline),
        wins           = math.floor(record / pack.wins),
        losses         = record % pack.wins,
        feralSkills    = {},
    }

    for slot = 1, slots do
        local value = get(vars.SKILL .. slot)
        if value > 0 then
            table.insert(mon.feralSkills, { skillId = math.floor(value / pack.skill), level = value % pack.skill })
        end
    end

    return mon
end

-- The bot's monster (cached), or nil.
xi.pankration.botMonster = function(botId)
    local cached = xi.pankration.botCache[botId]
    if cached == nil then
        local function get(name)
            return GetCharVar(botId, name) or 0
        end

        cached = xi.pankration.unpackBotMonster(get) or false
        xi.pankration.botCache[botId] = cached
    end

    return cached or nil
end

xi.pankration.saveBotMonster = function(botId, mon)
    for name, value in pairs(xi.pankration.packBotMonster(mon)) do
        SetCharVar(botId, name, value)
    end

    xi.pankration.botCache[botId] = mon
end

xi.pankration.botMonsterName = function(mon)
    return string.format('%s %s', xi.pankration.enumName(xi.pankration.firstName, mon.nameFirst),
        xi.pankration.enumName(xi.pankration.secondName, mon.nameLast))
end

-- The bot's style (a botStyles entry), from its [Bot]Style.
xi.pankration.botStyle = function(botId)
    local index = GetCharVar(botId, '[Bot]Style') or 0
    return xi.pankration.botStyles[index] or xi.pankration.botStyles[xi.pankration.BOT_STYLE_DEFAULT]
end

-- A new monster for the bot, as a soul plate of a level mobLevel monster with this pool and innate skill would make.
xi.pankration.newBotMonster = function(botId, poolId, mobLevel, innateSkill)
    local style = xi.pankration.botStyle(botId)
    local level = math.max(1, math.min(xi.pankration.LEVEL_CAP, math.floor((mobLevel or 0) / xi.pankration.PLATE_LEVEL_DIVISOR)))
    local mon   =
    {
        poolId         = poolId,
        level          = level,
        exp            = 0,
        discipline     = style.discipline,
        temperament    = randomIn(style.temper),
        aggressiveness = randomIn(style.aggro),
        nameFirst      = math.randomInt(0, xi.pankration.ENGLISH_NAMES),
        nameLast       = math.randomInt(0, xi.pankration.ENGLISH_NAMES),
        wins           = 0,
        losses         = 0,
        feralSkills    = {},
    }

    if (innateSkill or 0) > 0 then
        mon.feralSkills[1] = { skillId = innateSkill, level = xi.pankration.skillLevels(innateSkill) and level or 0 }
    end

    return mon
end

-----------------------------------
-- Catching while hunting
-----------------------------------
local function tellNews(botId, text)
    local bot = GetPlayerByID(botId)
    if bot and xi.bots and xi.bots.diary then
        xi.bots.diary(bot, text, true)
    end
end

-- A bot defeated a monster: maybe it catches it. Returns the new monster, or nil.
xi.pankration.onBotDefeat = function(botId, mob)
    if not mob or xi.pankration.botMonster(botId) then
        return nil
    end

    if
        mob:getZoneID() == xi.zone.THE_COLOSSEUM or
        math.randomInt(1, 100) > xi.pankration.CATCH_PERCENT
    then
        return nil
    end

    local poolId = mob:getPool()
    if
        xi.pankration.prohibitedFamilies[mob:getFamily()] or
        not xi.pankration.pools[poolId]
    then
        return nil
    end

    local innate = xi.pankration.getRandomFeralSkill(mob)
    local mon    = xi.pankration.newBotMonster(botId, poolId, mob:getMainLvl(), innate)
    xi.pankration.saveBotMonster(botId, mon)
    tellNews(botId, string.format('caught a monster for the Pankration Pit and named it %s', xi.pankration.botMonsterName(mon)))

    return mon
end

local function hookBot(botId, bot)
    local zoneId = bot:getZoneID()
    if xi.pankration.botHooks[botId] == zoneId then
        return
    end

    xi.pankration.botHooks[botId] = zoneId
    bot:removeListener('PANKRATION_CATCH')
    bot:addListener('DEFEATED_MOB', 'PANKRATION_CATCH', function(mob)
        xi.pankration.onBotDefeat(botId, mob)
    end)
end

-- Every second from xi.bots.onTick: every CATCH_SCAN_SECONDS, sets up the catch listener on bots that came online or
-- changed zone (a listener doesn't follow the bot to a new zone).
xi.pankration.botTick = function()
    -- Exhibition matches between bot trainers (pankration_exhibition.lua). Kept apart so a fault there can't stop
    -- bots catching monsters.
    if xi.pankration.exhibitionTick then
        local ok, err = pcall(xi.pankration.exhibitionTick)
        if not ok then
            print(string.format('[Pankration] exhibitions: %s', tostring(err)))
        end
    end

    -- The Pit ladders and bot visits (pankration_ladder.lua), kept apart the same way.
    if xi.pankration.ladderTick then
        local ok, err = pcall(xi.pankration.ladderTick)
        if not ok then
            print(string.format('[Pankration] ladders: %s', tostring(err)))
        end
    end

    local now = os.time()
    if now < (xi.pankration.nextCatchScan or 0) or not BotList then
        return
    end

    xi.pankration.nextCatchScan = now + xi.pankration.CATCH_SCAN_SECONDS
    for id, row in pairs(BotList()) do
        local bot = row.online and GetPlayerByID(id)
        if bot then
            hookBot(id, bot)
        else
            xi.pankration.botHooks[id] = nil
        end
    end
end

-- Wrapped once; the wrapper looks up botTick when it runs, so reloading this file takes effect.
if
    xi.bots and
    type(xi.bots.onTick) == 'function' and
    xi.bots.onTick ~= xi.pankration.wrappedBotTick
then
    local onTick = xi.bots.onTick
    xi.pankration.wrappedBotTick = function(...)
        local result = onTick(...)
        pcall(xi.pankration.botTick)
        return result
    end

    xi.bots.onTick = xi.pankration.wrappedBotTick
end

-----------------------------------
-- Finding a bot trainer to fight
-----------------------------------
-- Bots whose monster is in a match now (yours or an exhibition), by bot ID.
xi.pankration.botBusy = xi.pankration.botBusy or {}

-- Whether the bot's monster is in a match now. A mark left by a match that's gone is cleared.
xi.pankration.isBotBusy = function(id)
    local key = xi.pankration.botBusy[id]
    if key == nil then
        return false
    end

    local match = xi.pankration.matches[key]
    if match and not match.over then
        return true
    end

    xi.pankration.botBusy[id] = nil
    return false
end

-- Bots with a monster that can come up on the field and isn't in a match now, by ID in order.
xi.pankration.freeBotTrainers = function()
    local ids = {}
    if not BotList then
        return ids, {}
    end

    local bots = BotList()
    for _, id in ipairs(sortedIds(bots)) do
        local mon = xi.pankration.botMonster(id)
        if
            mon and
            not xi.pankration.isBotBusy(id) and
            xi.pankration.pools[mon.poolId]
        then
            table.insert(ids, id)
        end
    end

    return ids, bots
end

-- The bot's monster as one side of a match (the shape makeOpponent and the reflector data have).
xi.pankration.botOpponent = function(id, name)
    local mon    = xi.pankration.botMonster(id)
    local skills = {}
    for _, skill in ipairs(mon.feralSkills) do
        table.insert(skills, { skillId = skill.skillId, level = skill.level })
    end

    return
    {
        poolId         = mon.poolId,
        level          = mon.level,
        nameFirst      = mon.nameFirst,
        nameLast       = mon.nameLast,
        temperament    = mon.temperament,
        aggressiveness = mon.aggressiveness,
        discipline     = mon.discipline,
        feralSkills    = skills,
        trainerId      = id,
        trainerName    = name,
    }
end

-- A bot trainer whose monster is within OPPONENT_SPREAD levels, as an opponent for startMatch, or nil.
xi.pankration.findBotOpponent = function(myLevel)
    local ids, bots  = xi.pankration.freeBotTrainers()
    local candidates = {}
    local waiting    = {}
    for _, id in ipairs(ids) do
        if math.abs(xi.pankration.botMonster(id).level - myLevel) <= xi.pankration.OPPONENT_SPREAD then
            table.insert(candidates, id)
            if xi.pankration.isWaitingBot and xi.pankration.isWaitingBot(id) then
                table.insert(waiting, id)
            end
        end
    end

    -- Part 5: a bot that signed up at a registrar and waits in the queue (pankration_visits.lua) goes first.
    if #waiting > 0 then
        candidates = waiting
    end

    if #candidates == 0 then
        return nil
    end

    local id = candidates[math.randomInt(1, #candidates)]
    if xi.pankration.leaveQueue then
        xi.pankration.leaveQueue(id)
    end

    return xi.pankration.botOpponent(id, bots[id].name)
end

-- A bot trainer if one is near your monster's level, otherwise the computer's monster.
xi.pankration.chooseOpponent = function(myLevel)
    return xi.pankration.findBotOpponent(myLevel) or xi.pankration.makeOpponent(myLevel)
end

-----------------------------------
-- The bot's orders during a match
-----------------------------------
local function ordersWithLean(lean)
    local list = {}
    for _, order in ipairs(xi.pankration.orders) do
        if order.lean == lean then
            table.insert(list, order)
        end
    end

    return list
end

local function ownOrder()
    for _, order in ipairs(xi.pankration.orders) do
        if order.own then
            return order
        end
    end
end

local otherSide = { ally = 'foe', foe = 'ally' }

local function sideMobId(match, side)
    return side == 'ally' and match.allyId or match.foeId
end

-- The order the side's bot gives now: hold back when its monster is hurt, press when the other is, otherwise its
-- style's lean.
-- The lean that answers the other side's last obeyed order (ladder bots on Master and Champion), or nil.
local function counterLean(match, side)
    local theirs = match.brains and match.brains[otherSide[side]]
    if not theirs then
        return nil
    end

    if (theirs.aggroPush or 0) > 0 then
        return 'Defensive'
    elseif (theirs.aggroPush or 0) < 0 then
        return 'Aggressive'
    elseif (theirs.temperPush or 0) > 0 then
        return 'Tame'
    elseif (theirs.temperPush or 0) < 0 then
        return 'Wild'
    end

    return nil
end

xi.pankration.chooseBotOrder = function(match, side)
    side = side or 'foe'
    local bot        = match.bots[side]
    local ownPercent = bot.ownPercent or xi.pankration.BOT_OWN_PERCENT
    if math.randomInt(1, 100) <= ownPercent then
        return ownOrder()
    end

    local mine   = GetMobByID(sideMobId(match, side))
    local theirs = GetMobByID(sideMobId(match, otherSide[side]))
    local lean
    if mine and mine:getHPP() < xi.pankration.LOW_HPP then
        lean = 'Defensive'
    elseif theirs and theirs:getHPP() < xi.pankration.LOW_HPP then
        lean = 'Aggressive'
    elseif bot.counter and counterLean(match, side) then
        lean = counterLean(match, side)
    else
        local leans = bot.style.leans
        lean = leans[math.randomInt(1, #leans)]
    end

    local list = ordersWithLean(lean)
    return list[math.randomInt(1, #list)]
end

-- Who hears a bot's order: you in your match; in an exhibition, whoever watches nearby (pankration_exhibition.lua).
local function hearOrder(key, match, text, name)
    if match.exhibition then
        xi.pankration.tellWatchers(match, text, name)
        return
    end

    local player = GetPlayerByID(key)
    if player then
        player:printToPlayer(text, xi.msg.channel.SAY, name)
    end
end

-- One chance for the side's bot to give an order. Returns the order given, or nil.
xi.pankration.botOrderTurn = function(key, match, side)
    side = side or 'foe'
    local bot = match.bots[side]
    if math.randomInt(1, 100) > (bot.orderChance or bot.style.orders) then
        return nil
    end

    local order = xi.pankration.chooseBotOrder(match, side)
    bot.orders  = bot.orders + 1
    hearOrder(key, match, string.format('"%s"', order.text), bot.name)

    if math.randomInt(1, 100) > xi.pankration.obeyChance(bot.discipline) then
        return order
    end

    local brain = match.brains[side]
    if order.own then
        brain.temperPush = 0
        brain.aggroPush  = 0
    else
        brain.temperPush = order.temper ~= 0 and order.temper or brain.temperPush
        brain.aggroPush  = order.aggro ~= 0 and order.aggro or brain.aggroPush
    end

    return order
end

-- Called after onMatchStart for each side a bot trains (your opponent is the foe side; side defaults to it). Marks
-- the bot busy and starts its orders. key is the match's key in xi.pankration.matches.
xi.pankration.onBotMatchStart = function(key, match, opponent, side)
    side = side or 'foe'
    if not opponent.trainerId then
        return
    end

    match.bots       = match.bots or {}
    match.bots[side] =
    {
        id         = opponent.trainerId,
        name       = opponent.trainerName,
        style      = xi.pankration.botStyle(opponent.trainerId),
        discipline = opponent.discipline or 0,
        orders     = 0,
        -- A ladder trainer (pankration_ladder.lua) gives orders as its ladder does and keeps its ladder monster.
        orderChance = opponent.orderChance,
        ownPercent  = opponent.ownPercent,
        counter     = opponent.counter,
        ladder      = opponent.ladderKey,
    }
    xi.pankration.botBusy[opponent.trainerId] = key

    local mob = GetMobByID(sideMobId(match, side))
    if not mob then
        return
    end

    local serial = match.serial
    local function loop(self)
        local current = xi.pankration.matches[key]
        if
            not current or
            current.serial ~= serial or
            current.over or
            not self:isAlive()
        then
            return
        end

        xi.pankration.botOrderTurn(key, current, side)
        self:timer(xi.pankration.ORDER_SECONDS * 1000, loop)
    end

    mob:timer(xi.pankration.ORDER_SECONDS * 1000, loop)
end

-----------------------------------
-- After the match
-----------------------------------
-- A feral skill the monster can learn now (it does something in the Pit and fits its free FP), or nil.
xi.pankration.botSkillToLearn = function(mon)
    if #mon.feralSkills >= xi.pankration.BOT_MOST_SKILLS then
        return nil
    end

    local known = {}
    local used  = 0
    for slot, skill in ipairs(mon.feralSkills) do
        known[skill.skillId] = true
        if slot > 1 then
            used = used + (xi.pankration.skillCost(skill.skillId) or 0)
        end
    end

    local free    = xi.pankration.fpCapacity(mon.level) - used
    local choices = {}
    for _, skillId in ipairs(sortedIds(xi.data.pankration.feralSkills)) do
        local cost = xi.pankration.skillCost(skillId)
        if
            cost and
            cost <= free and
            not known[skillId] and
            xi.pankration.skillEffect(skillId, 1)
        then
            table.insert(choices, skillId)
        end
    end

    if #choices == 0 then
        return nil
    end

    return choices[math.randomInt(1, #choices)]
end

-- A bot's monster after a match: experience and levels, skill levels, discipline if its bot gave orders, a new skill
-- now and then on a new level, and its record. winNews is told to the server on a win. Returns the monster, or nil.
xi.pankration.growBotMonster = function(bot, myLevel, theirLevel, result, winNews)
    xi.pankration.botBusy[bot.id] = nil
    local mon = xi.pankration.botMonster(bot.id)
    if not mon then
        return nil
    end

    local results = xi.pankration.result
    local gained  = xi.pankration.matchExp(myLevel, theirLevel, result)
    local levels
    mon.level, mon.exp, levels = xi.pankration.gainExp(mon.level, mon.exp, gained)

    for _, skill in ipairs(mon.feralSkills) do
        if
            skill.level < xi.pankration.SKILL_LEVEL_CAP and
            xi.pankration.skillLevels(skill.skillId)
        then
            skill.level = skill.level + 1
        end
    end

    for _ = 1, levels do
        if math.randomInt(1, 100) <= xi.pankration.BOT_LEARN_PERCENT then
            local skillId = xi.pankration.botSkillToLearn(mon)
            if skillId then
                table.insert(mon.feralSkills, { skillId = skillId, level = xi.pankration.skillLevels(skillId) and 1 or 0 })
            end
        end
    end

    if bot.orders > 0 then
        mon.discipline = math.min(xi.pankration.MAX_DISCIPLINE, mon.discipline + xi.pankration.DISCIPLINE_PER_MATCH)
    end

    if result == results.WIN then
        mon.wins = mon.wins + 1
        if winNews then
            tellNews(bot.id, winNews)
        end
    elseif result == results.LOSS then
        mon.losses = mon.losses + 1
    end

    xi.pankration.saveBotMonster(bot.id, mon)
    return mon
end

-- The result for the other side: a win is the other's loss.
xi.pankration.otherResult = function(result)
    local results = xi.pankration.result
    if result == results.WIN then
        return results.LOSS
    elseif result == results.LOSS then
        return results.WIN
    end

    return results.DRAW
end

-- pankration_match calls this when your match ends (result is yours). With a bot trainer, its monster grows.
xi.pankration.onBotMatchEnd = function(match, result, player)
    local bot = match.bots and match.bots.foe
    if not bot then
        return nil
    end

    -- A ladder monster's level comes from its rank, and pankration_ladder.lua keeps its record.
    if bot.ladder then
        xi.pankration.botBusy[bot.id] = nil
        return nil
    end

    local news = string.format('won a Pankration match against %s\'s %s', player and player:getName() or 'a trainer', match.allyName)
    return xi.pankration.growBotMonster(bot, match.foeLevel, match.allyLevel, xi.pankration.otherResult(result), news)
end

-----------------------------------
-- !pitbots
-----------------------------------
local function findBotByName(name)
    if not BotList or not name or name == '' then
        return nil
    end

    local wanted = string.lower(name)
    for id, row in pairs(BotList()) do
        if row.name and string.lower(row.name) == wanted then
            return id, row.name
        end
    end

    return nil
end

local function listBots(player)
    if not BotList then
        system(player, 'There are no bots on this server.')
        return
    end

    local bots     = BotList()
    local trainers = {}
    for _, id in ipairs(sortedIds(bots)) do
        local mon = xi.pankration.botMonster(id)
        if mon then
            table.insert(trainers, { name = bots[id].name or '?', mon = mon })
        end
    end

    if #trainers == 0 then
        system(player, 'No bot has caught a monster yet. Bots catch one now and then while they hunt.')
        return
    end

    table.sort(trainers, function(a, b)
        if a.mon.level ~= b.mon.level then
            return a.mon.level > b.mon.level
        end

        return a.name < b.name
    end)

    system(player, string.format('Bot trainers in the Pit: %d.', #trainers))
    for index, trainer in ipairs(trainers) do
        if index > xi.pankration.BOT_LIST_MOST then
            system(player, string.format('...and %d more.', #trainers - xi.pankration.BOT_LIST_MOST))
            break
        end

        local mon = trainer.mon
        system(player, string.format('%s: %s, level %d, %d feral skills, %d wins and %d losses.',
            trainer.name, xi.pankration.botMonsterName(mon), mon.level, #mon.feralSkills, mon.wins, mon.losses))
    end
end

local function catchFor(player, name)
    local botId, botName = findBotByName(name)
    if not botId then
        system(player, 'Usage: !pitbots catch <bot name>, with the name of one of your server\'s bots.')
        return
    end

    if xi.pankration.botMonster(botId) then
        system(player, string.format('%s already has a monster. !pitbots lists it.', botName))
        return
    end

    local pools = xi.pankration.opponentPools or {}
    if #pools == 0 then
        system(player, 'No monster looks are known, so no bot can catch one.')
        return
    end

    local item   = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    local data   = item and item:getExData()
    local level  = (data and (data.poolId or 0) > 0 and data.level) or 1
    local innate = xi.pankration.getRandomFeralSkill(nil)
    local mon    = xi.pankration.newBotMonster(botId, pools[math.randomInt(1, #pools)], level * xi.pankration.PLATE_LEVEL_DIVISOR, innate)
    xi.pankration.saveBotMonster(botId, mon)

    system(player, string.format('%s caught %s (level %d). Sign up at a registration desk to fight it.',
        botName, xi.pankration.botMonsterName(mon), mon.level))
end

local pitbotsCommand = {}
pitbotsCommand.cmdprops = { permission = 0, parameters = 'ss' }

pitbotsCommand.onTrigger = function(player, action, name)
    if string.lower(action or '') == 'catch' then
        catchFor(player, name)
        return
    end

    listBots(player)
end

xi.module.registerCommand('pitbots', pitbotsCommand)
