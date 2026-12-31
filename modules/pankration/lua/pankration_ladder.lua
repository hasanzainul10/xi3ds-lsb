-----------------------------------
-- XI: Forever Offline: Pankration, phase 5 part 3 (2026-12-12). The Pit ladders, the Diablo champion, and bots that
-- visit the Pit.
-- Retail had no ladder; the build plan's Pit ladders section (Dec 12) sets these out, with all numbers starting values:
--   Four ladders of rising difficulty, one per cage: Novice (Annihilation, monsters level 1-15, 10 ranks), Veteran
--   (Bloodlust, 15-30, 15 ranks), Master (Carnage, 30-45, 20 ranks) and Champion (Diablo, 45-50, 10 ranks). Bot
--   trainers fill every rank, each with a ladder monster of its own: higher ranks have higher levels, more discipline,
--   more feral skills and trainers who give better orders (Novice bots mostly say "You're on your own!", Master and
--   Champion bots answer your orders). A bot keeps its own style (bots_craft.lua) on every ladder.
--   Joining: talk to the ladder's cage registrar with your official reflector's monster within the ladder's levels.
--   Novice is open to any; Veteran needs a top 3 Novice rank or 10 Pit wins; Master a top 3 Veteran rank; Champion a
--   top 3 Master rank. Your monster sits on one ladder at a time, and joining another moves it.
--   Challenges: book a trainer up to 2 ranks above you at the registrar, then the cage's official starts the match.
--   A win swaps your places, a loss keeps your rank, and you wait one match before challenging the same trainer
--   again. A monster above the ladder's top level can't climb above rank 3 there.
--   Rewards: jettons the first time you reach each rank; reaching rank 1 the first time pays gil and opens the next
--   ladder; each week ranks 1-3 get jettons and gil (the tables below).
--   The Diablo champion: Champion rank 1 can challenge the champion in the Diablo cage. Beat them and you hold the
--   title, paid each week, until whoever reaches Champion rank 1 next beats you.
--   While you're away: every LADDER_STEP_SECONDS, on each ladder a bot challenges the trainer just above it, and the
--   steps you were offline for are caught up (at most LADDER_CATCH_UP) once you're back, one ladder a second. A bot may
--   challenge you too: your monster defends on its own, as strong as when you last booked a challenge, and you drop at
--   most one rank (or lose the title) a day this way. The registrar and !pitladder say what changed since you last
--   looked.
--   Visits: now and then an online bot with a Pit monster, idle in town, goes to The Colosseum and stands by a
--   platform for a few minutes (bots_life.lua sends it home again); exhibitions pick visiting bots first.
--   Part 4 (Dec 12): reaching rank 1 of Novice, Veteran or Master and taking the Diablo title each give a retail
--   title (pitTitles); a registrar opens on the cage's menu (its ladder, this week's special ladder in
--   pankration_special.lua, the weekly tournament in pankration_tournament.lua, a live match in pankration_coop.lua);
--   a challenge against a player who's here becomes a live match if they accept, otherwise their monster defends as
--   it was when they last came to a registrar (its snapshot, [PitMine]...).
--   Part 5 (Dec 13): a visiting bot goes to a registrar first and signs up there (pankration_visits.lua), and its
--   ladder challenges use ladderChallenge, as the ones played out while you're away do.
-- Not retail: the weekly reset is Monday 00:00 UTC and pays one week's standings however long the server was off.
-- Kept in server variables ([PitLadder]...: each rank's trainer, the champion, the week, the last step) and character
-- variables (a bot's ladder monster as [PitLadder<n>]...; your ladder, best ranks and the rest as [Pankration]...).
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.LADDER_STEP_SECONDS = 600 -- a bot challenge on each ladder this often
xi.pankration.LADDER_CATCH_UP     = 144 -- most missed steps caught up (a day of them)
xi.pankration.LADDER_REACH        = 2   -- ranks above you that you can challenge
xi.pankration.LADDER_OVER_TOP     = 3   -- the best rank for a monster above the ladder's top level
xi.pankration.LADDER_LADDER_SLOTS = 6   -- a ladder monster's feral skills: its innate one and up to 5 more
xi.pankration.LADDER_WEEK_OFFSET  = 4 * 24 * 60 * 60 -- Unix time 0 was a Thursday; weeks start on Monday 00:00 UTC
xi.pankration.LADDER_VISIT_SECONDS = 300 -- a bot visit to the Pit this often
xi.pankration.LADDER_VISITS_MOST   = 6   -- bots in The Colosseum at most before no more are sent
xi.pankration.CHAMPION_BOUT        = 5   -- the ladder number a booked challenge for the Diablo title carries

-- The ladders, easiest first. skills: feral skills a rank's monster has (a range); discipline: its range;
-- orderChance and ownPercent: how often the trainer gives an order and how many are "You're on your own!";
-- counter: the trainer answers your orders; plans: Champion monsters are built as a tank or a striker.
-- rankJettons: paid the first time you reach each rank; clearGil: the first time you reach rank 1;
-- weeklyGil and weeklyJettons: ranks 1, 2 and 3 at the weekly reset; enter: what opens the ladder.
xi.pankration.ladders =
{
    {
        key           = 'novice',
        name          = 'Novice',
        cage          = 'annihilation',
        low           = 1,
        high          = 15,
        ranks         = 10,
        skills        = { 1, 2 },
        discipline    = { 0, 20 },
        orderChance   = 15,
        ownPercent    = 70,
        counter       = false,
        rankJettons   = 25,
        clearGil      = 5000,
        weeklyGil     = { 1000, 500, 250 },
        weeklyJettons = { 300, 200, 100 },
    },
    {
        key           = 'veteran',
        name          = 'Veteran',
        cage          = 'bloodlust',
        low           = 15,
        high          = 30,
        ranks         = 15,
        skills        = { 3, 3 },
        discipline    = { 30, 60 },
        orderChance   = 45,
        ownPercent    = 10,
        counter       = false,
        rankJettons   = 50,
        clearGil      = 15000,
        weeklyGil     = { 3000, 1500, 750 },
        weeklyJettons = { 600, 400, 200 },
        enter         = { top3 = 1, wins = 10 },
    },
    {
        key           = 'master',
        name          = 'Master',
        cage          = 'carnage',
        low           = 30,
        high          = 45,
        ranks         = 20,
        skills        = { 5, 5 },
        discipline    = { 60, 100 },
        orderChance   = 70,
        ownPercent    = 5,
        counter       = true,
        rankJettons   = 100,
        clearGil      = 40000,
        weeklyGil     = { 8000, 4000, 2000 },
        weeklyJettons = { 1200, 800, 400 },
        enter         = { top3 = 2 },
    },
    {
        key           = 'champion',
        name          = 'Champion',
        cage          = 'diablo',
        low           = 45,
        high          = 50,
        ranks         = 10,
        skills        = { 5, 5 },
        discipline    = { 100, 127 },
        orderChance   = 80,
        ownPercent    = 0,
        counter       = true,
        plans         = true,
        rankJettons   = 200,
        clearGil      = 75000,
        weeklyGil     = { 20000, 10000, 5000 },
        weeklyJettons = { 2400, 1600, 800 },
        enter         = { top3 = 3 },
    },
}

-- This week's special ladder (pankration_special.lua) is kept as ladder number SPECIAL; ladderDef finds either kind.
xi.pankration.SPECIAL      = 6
xi.pankration.TOURNEY      = 7 -- the number a booked weekly tournament match carries (pankration_tournament.lua)
xi.pankration.COOP         = 8 -- and a match between two trainers who are both here (co-op, pankration_match.lua)

xi.pankration.ladderDef = function(index)
    if index == xi.pankration.SPECIAL then
        return xi.pankration.specialLadder
    end

    return xi.pankration.ladders[index]
end

-- The Diablo title: paid each week it's held.
xi.pankration.CHAMPION_WEEKLY_GIL     = 25000
xi.pankration.CHAMPION_WEEKLY_JETTONS = 3000

-- The kinds of feral skill effect (pankration_skills.lua) a Champion monster's plan prefers.
xi.pankration.ladderPlans =
{
    { name = 'tank',    kinds = { mods = true, buff = true } },
    { name = 'striker', kinds = { damage = true, status = true, dispel = true } },
}

-- Where a visiting bot stands: by the four command platforms. { x, y, z, rotation }
xi.pankration.visitSpots =
{
    { -551.0, -5.6,  40.0, 128 },
    { -551.0, -5.6, -40.0, 128 },
    { -505.0, -5.6,  40.0,   0 },
    { -505.0, -5.6, -40.0,   0 },
}

-- The towns a bot is idle in (bots_life.lua's HOME): only bots there are sent on a visit.
xi.pankration.visitFromZones =
{
    [230] = true, [231] = true, [232] = true,
    [234] = true, [235] = true, [236] = true,
    [238] = true, [239] = true, [240] = true, [241] = true,
}

xi.pankration.ladderVars =
{
    LADDER      = '[Pankration]Ladder',      -- the ladder your monster is on (0: none)
    BEST        = '[Pankration]LadderBest',  -- [Pankration]LadderBest1..4: the best rank you reached
    SEEN        = '[Pankration]LadderSeen',  -- your rank (or 99 for the title) when you last looked
    BLOCK       = '[Pankration]LadderBlock', -- the trainer who beat you last; cleared after your next match
    DROP_DAY    = '[Pankration]LadderDrop',  -- the day a bot last beat you while you were away
    POWER       = '[Pankration]LadderPower', -- your monster's strength when you last booked a challenge
    TARGET      = '[Pankration]ChallengeWho',
    OWED_GIL    = '[Pankration]OwedGil',     -- weekly pay waiting for you to come online
    OWED_JETTON = '[Pankration]OwedJettons',
    OWED_TITLES = '[Pankration]OwedTitles',  -- titles won while you were away (one bit each, pitTitles below)
    OWED_TROPHY = '[Pankration]OwedTrophy',  -- a trophy waiting for you
}

-- Part 4: the Pit's titles and trophy are retail ones, so the game already has their names and the trophy's look.
xi.pankration.MYTHRIL_TROPHY = 307 -- a furnishing (rare, exclusive): the weekly tournament's trophy

-- The titles, in the order of the bits that keep them owed while you're away.
xi.pankration.pitTitles =
{
    { key = 'novice',     title = 'ANIMAL_TRAINER',                 name = 'Animal Trainer' },                 -- Novice rank 1
    { key = 'veteran',    title = 'MASTER_TAMER',                   name = 'Master Tamer' },                   -- Veteran rank 1
    { key = 'master',     title = 'MASTER_BRAWLER',                 name = 'Master Brawler' },                 -- Master rank 1
    { key = 'diablo',     title = 'CHAMPION_OF_AHT_URHGAN',         name = 'Champion of Aht Urhgan' },         -- the Diablo title
    { key = 'tournament', title = 'ULTIMATE_CHAMPION_OF_THE_WORLD', name = 'Ultimate Champion of the World' }, -- a tournament win
}

-- Your monster as it last came to a registrar, so it can defend while you're away: [PitMine]...
xi.pankration.snapshotVars =
{
    MONSTER = '[PitMine]Monster',
    NAME    = '[PitMine]Name',
    EXP     = '[PitMine]Exp',
    RECORD  = '[PitMine]Record',
    SKILL   = '[PitMine]Skill',
}

local seenChampion = 99

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
    end)
end

local function now()
    return os.time()
end

local function randomIn(range)
    return math.randomInt(range[1], range[2])
end

-----------------------------------
-- Character variables, online or not
-----------------------------------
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

local function isBot(id)
    return BotIsBot ~= nil and BotIsBot(id) == true
end

-----------------------------------
-- The ranks, in server variables
-----------------------------------
local function rankVar(index, rank)
    return string.format('[PitLadder]%s:%d', xi.pankration.ladderDef(index).key, rank)
end

local championVar = '[PitLadder]Champion'
local weekVar     = '[PitLadder]Week'
local stepVar     = '[PitLadder]LastStep'

xi.pankration.ladderIndex = function(key)
    for index, ladder in ipairs(xi.pankration.ladders) do
        if ladder.key == key then
            return index
        end
    end

    return nil
end

-- The ladder whose matches run in this cage, and its number.
xi.pankration.ladderOfCage = function(cageKey)
    for index, ladder in ipairs(xi.pankration.ladders) do
        if ladder.cage == cageKey then
            return ladder, index
        end
    end

    return nil, nil
end

-- Each server variable read goes to the database. Keep one copy for the current operation only.
-- Keep the original slots too, so a gap still closes when the packed list is saved.
local function readRanks(index)
    local ranks = { list = {}, slots = {} }
    for rank = 1, xi.pankration.ladderDef(index).ranks + 1 do
        local id = GetServerVariable(rankVar(index, rank)) or 0
        ranks.slots[rank] = id
        if id > 0 then
            table.insert(ranks.list, id)
        end
    end

    return ranks
end

-- The trainers by rank (a list of character IDs, rank 1 first). A player who joined sits one place below the last
-- rank until they win.
xi.pankration.ladderRanks = function(index)
    return readRanks(index).list
end

xi.pankration.saveLadderRanks = function(index, list, slots)
    for rank = 1, xi.pankration.ladderDef(index).ranks + 1 do
        local id = list[rank] or 0
        if not slots or slots[rank] ~= id then
            SetServerVariable(rankVar(index, rank), id)
        end
    end
end

-- The rank of this trainer on the ladder, or nil.
local function findRank(list, id)
    for rank, who in ipairs(list) do
        if who == id then
            return rank
        end
    end

    return nil
end

xi.pankration.ladderRankOf = function(index, id)
    return findRank(xi.pankration.ladderRanks(index), id)
end

xi.pankration.champion = function()
    return GetServerVariable(championVar) or 0
end

-----------------------------------
-- A bot's ladder monster, in its character variables
-----------------------------------
local function monsterVars(index)
    local prefix = string.format('[PitLadder%d]', index)
    return
    {
        MONSTER = prefix .. 'Monster',
        NAME    = prefix .. 'Name',
        EXP     = prefix .. 'Exp',
        RECORD  = prefix .. 'Record',
        SKILL   = prefix .. 'Skill',
    }
end

-- Ladder monsters read so far: ladderCache[index][bot ID] (false: none).
xi.pankration.ladderCache = xi.pankration.ladderCache or {}

xi.pankration.ladderMonster = function(index, botId)
    xi.pankration.ladderCache[index] = xi.pankration.ladderCache[index] or {}
    local cached = xi.pankration.ladderCache[index][botId]
    if cached == nil then
        local function get(name)
            return GetCharVar(botId, name) or 0
        end

        cached = xi.pankration.unpackBotMonster(get, monsterVars(index), xi.pankration.LADDER_LADDER_SLOTS) or false
        xi.pankration.ladderCache[index][botId] = cached
    end

    return cached or nil
end

xi.pankration.saveLadderMonster = function(index, botId, mon)
    local packed = xi.pankration.packBotMonster(mon, monsterVars(index), xi.pankration.LADDER_LADDER_SLOTS)
    for name, value in pairs(packed) do
        SetCharVar(botId, name, value)
    end

    xi.pankration.ladderCache[index] = xi.pankration.ladderCache[index] or {}
    xi.pankration.ladderCache[index][botId] = mon
end

-- Only its wins and losses: the rest of a monster doesn't change in a match.
xi.pankration.saveLadderRecord = function(index, botId, mon)
    local vars = monsterVars(index)
    SetCharVar(botId, vars.RECORD, xi.pankration.packBotMonster(mon, vars, xi.pankration.LADDER_LADDER_SLOTS)[vars.RECORD])
end

-- The level a monster fights at on this rank: the ladder's top level at rank 1, its bottom one at the last rank.
xi.pankration.rankLevel = function(index, rank)
    local ladder = xi.pankration.ladderDef(index)
    local spread = ladder.high - ladder.low
    local steps  = math.max(1, ladder.ranks - 1)
    local place  = math.min(math.max(rank, 1), ladder.ranks)

    return ladder.high - math.floor((place - 1) * spread / steps + 0.5)
end

-- Feral skills for a ladder monster of this level: up to count, within its FP, preferring the plan's kinds.
xi.pankration.ladderSkills = function(level, count, plan)
    local chosen = {}
    local known  = {}
    local free   = xi.pankration.fpCapacity(level)

    local ids = {}
    for skillId in pairs(xi.data.pankration.feralSkills) do
        table.insert(ids, skillId)
    end

    table.sort(ids)

    while #chosen < count do
        local liked = {}
        local other = {}
        for _, skillId in ipairs(ids) do
            local cost   = xi.pankration.skillCost(skillId)
            local effect = xi.pankration.skillEffect(skillId, 1)
            if
                cost and
                effect and
                not known[skillId] and
                (#chosen == 0 or cost <= free)
            then
                if plan and plan.kinds[effect.kind] then
                    table.insert(liked, skillId)
                else
                    table.insert(other, skillId)
                end
            end
        end

        local pool = #liked > 0 and liked or other
        if #pool == 0 then
            break
        end

        local skillId = pool[math.randomInt(1, #pool)]
        known[skillId] = true
        -- The first one stands for the innate skill, which costs no FP.
        if #chosen > 0 then
            free = free - xi.pankration.skillCost(skillId)
        end

        local level1 = xi.pankration.skillLevels(skillId) and math.min(level, xi.pankration.SKILL_LEVEL_CAP) or 0
        table.insert(chosen, { skillId = skillId, level = level1 })
    end

    return chosen
end

-- A new ladder monster for the bot, in its style's temperament and the ladder's discipline and skills.
xi.pankration.newLadderMonster = function(index, botId)
    local ladder = xi.pankration.ladderDef(index)
    local style  = xi.pankration.botStyle(botId)
    local pools  = ladder.pools and ladder.pools() or xi.pankration.opponentPools or {}
    if #pools == 0 then
        return nil
    end

    local plan
    if ladder.plans then
        plan = xi.pankration.ladderPlans[math.randomInt(1, #xi.pankration.ladderPlans)]
    end

    local mon =
    {
        poolId         = pools[math.randomInt(1, #pools)],
        level          = ladder.high,
        exp            = 0,
        discipline     = randomIn(ladder.discipline),
        temperament    = randomIn(style.temper),
        aggressiveness = randomIn(style.aggro),
        nameFirst      = math.randomInt(0, xi.pankration.ENGLISH_NAMES),
        nameLast       = math.randomInt(0, xi.pankration.ENGLISH_NAMES),
        wins           = 0,
        losses         = 0,
    }
    mon.feralSkills = xi.pankration.ladderSkills(ladder.high, randomIn(ladder.skills), plan)

    return mon
end

-----------------------------------
-- Filling the ladders with bot trainers
-----------------------------------
-- Every trainer on any ladder, and the champion.
local function trainersInUse()
    local used = {}
    for index = 1, #xi.pankration.ladders do
        for _, id in ipairs(xi.pankration.ladderRanks(index)) do
            used[id] = true
        end
    end

    local champion = xi.pankration.champion()
    if champion > 0 then
        used[champion] = true
    end

    return used
end

local function botIds()
    local ids = {}
    if not BotList then
        return ids, {}
    end

    local bots = BotList()
    for id in pairs(bots) do
        table.insert(ids, id)
    end

    table.sort(ids)
    return ids, bots
end

-- Makes sure the bot has a monster for this ladder. Returns false if none can be made.
local function readyBot(index, botId)
    local ladder = xi.pankration.ladderDef(index)
    local mon    = xi.pankration.ladderMonster(index, botId)
    -- The special ladder's monster must fit this week's rules (pankration_special.lua).
    if mon and (not ladder.fits or ladder.fits(mon)) then
        return true
    end

    mon = xi.pankration.newLadderMonster(index, botId)
    if not mon then
        return false
    end

    xi.pankration.saveLadderMonster(index, botId, mon)
    return true
end

-- Fills the ladder's empty ranks with bots that aren't on a ladder yet, and drops trainers that are gone (a bot that
-- left the roster). Players keep their places.
xi.pankration.fillLadder = function(index)
    local ladder    = xi.pankration.ladderDef(index)
    local memberVar = ladder.memberVar or xi.pankration.ladderVars.LADDER
    local ids, bots = botIds()
    local list      = {}
    local ranks     = readRanks(index)
    for _, id in ipairs(ranks.list) do
        -- A player who joined has the ladder's number in [Pankration]Ladder (the special ladder's own variable for
        -- it); a bot never does.
        if
            bots[id] or
            (GetCharVar(id, memberVar) or 0) == index
        then
            table.insert(list, id)
        end
    end

    -- At login and each hour, full ladders need no search through the other ladders for free bots.
    -- The extra place below the last rank stays with the player who joined.
    if #list >= ladder.ranks then
        xi.pankration.saveLadderRanks(index, list, ranks.slots)
        return list
    end

    -- The special ladder takes any bot that isn't on it already; the four ladders, bots on none of them.
    local used = ladder.sharesBots and {} or trainersInUse()
    for _, id in ipairs(list) do
        used[id] = true
    end

    local free = {}
    for _, id in ipairs(ids) do
        if not used[id] then
            table.insert(free, id)
        end
    end

    while #list < ladder.ranks and #free > 0 do
        local botId = table.remove(free, math.randomInt(1, #free))
        if readyBot(index, botId) then
            table.insert(list, botId)
        end
    end

    xi.pankration.saveLadderRanks(index, list, ranks.slots)
    return list
end

-- A bot holds the Diablo title until someone takes it.
xi.pankration.fillChampion = function()
    local champion = xi.pankration.champion()
    if champion > 0 then
        return champion
    end

    local index = xi.pankration.ladderIndex('champion')
    local ids   = botIds()
    local used  = trainersInUse()
    local free  = {}
    for _, id in ipairs(ids) do
        if not used[id] then
            table.insert(free, id)
        end
    end

    while #free > 0 do
        local botId = table.remove(free, math.randomInt(1, #free))
        if readyBot(index, botId) then
            SetServerVariable(championVar, botId)
            return botId
        end
    end

    return 0
end

xi.pankration.fillLadders = function()
    for index = 1, #xi.pankration.ladders do
        xi.pankration.fillLadder(index)
    end

    xi.pankration.fillChampion()
end

-----------------------------------
-- Names and strength
-----------------------------------
local function trainerName(id)
    if BotList then
        local row = BotList()[id]
        if row and row.name then
            return row.name
        end
    end

    local player = GetPlayerByID(id)
    if player then
        return player:getName()
    end

    return 'a trainer'
end

xi.pankration.trainerName = trainerName

-- How strong a monster is when a challenge is played out away from the cage.
xi.pankration.ladderPower = function(level, discipline, skills)
    return level * 10 + math.floor((discipline or 0) / 4) + (skills or 0) * 8
end

local function botPower(index, botId, rank)
    local mon = xi.pankration.ladderMonster(index, botId)
    if not mon then
        return xi.pankration.ladderPower(xi.pankration.rankLevel(index, rank), 0, 0)
    end

    return xi.pankration.ladderPower(xi.pankration.rankLevel(index, rank), mon.discipline, #mon.feralSkills)
end

local function trainerPower(index, id, rank)
    -- The special ladder's monsters match your level, so there strength leaves level out (pankration_special.lua).
    local ladder = xi.pankration.ladderDef(index)
    if ladder.power then
        return ladder.power(id, rank)
    end

    if isBot(id) then
        return botPower(index, id, rank)
    end

    return getVar(id, xi.pankration.ladderVars.POWER)
end

-- The challenger's chance to win, in percent, from the two strengths.
xi.pankration.challengeChance = function(challenger, holder)
    return math.max(10, math.min(90, 50 + math.floor((challenger - holder) / 2)))
end

-----------------------------------
-- Your place
-----------------------------------
local function playerLadder(id)
    local index = getVar(id, xi.pankration.ladderVars.LADDER)
    local rank  = xi.pankration.ladders[index] and xi.pankration.ladderRankOf(index, id)
    if rank then
        return index, rank
    end

    return nil, nil
end

xi.pankration.playerLadder = playerLadder

local function bestVar(index)
    return xi.pankration.ladderVars.BEST .. index
end

-- Whether the ladder is open to you, and if not, why.
xi.pankration.ladderOpenTo = function(player, index)
    local ladder = xi.pankration.ladders[index]
    local enter  = ladder.enter
    if not enter then
        return true, nil
    end

    local best = player:getCharVar(bestVar(enter.top3))
    if best > 0 and best <= 3 then
        return true, nil
    end

    if enter.wins and player:getCharVar(xi.pankration.vars.WINS) >= enter.wins then
        return true, nil
    end

    local before = xi.pankration.ladders[enter.top3].name
    if enter.wins then
        return false, string.format('The %s ladder opens once you reach the top 3 of the %s ladder or have %d Pit wins.', ladder.name, before, enter.wins)
    end

    return false, string.format('The %s ladder opens once you reach the top 3 of the %s ladder.', ladder.name, before)
end

-- The ranks you may challenge now on your ladder (the trainers' ranks), best first.
xi.pankration.challengeTargets = function(index, myRank, myLevel, blocked)
    local ladder  = xi.pankration.ladderDef(index)
    local list    = xi.pankration.ladderRanks(index)
    local targets = {}
    local best    = math.max(1, myRank - xi.pankration.LADDER_REACH)
    if myLevel > ladder.high then
        best = math.max(best, xi.pankration.LADDER_OVER_TOP)
    end

    for rank = best, myRank - 1 do
        local id = list[rank]
        if id and id ~= blocked then
            table.insert(targets, rank)
        end
    end

    return targets
end

-- Moves the trainer from one rank to another, the trainers between shifting one place.
local function moveTrainer(list, from, to)
    local id = table.remove(list, from)
    table.insert(list, to, id)
end

local function addJettons(player, amount)
    local room  = math.max(0, xi.pankration.JETTON_LIMIT - player:getCurrency('jetton'))
    local given = math.min(amount, room)
    if given > 0 then
        player:addCurrency('jetton', given)
    end

    return given
end

-- Pays now if you're online, otherwise the next time the ladders see you online.
local function pay(id, gil, jettons)
    local player = GetPlayerByID(id)
    if player then
        if gil > 0 then
            player:addGil(gil)
        end

        addJettons(player, jettons)
        return true
    end

    local vars = xi.pankration.ladderVars
    SetCharVar(id, vars.OWED_GIL, (GetCharVar(id, vars.OWED_GIL) or 0) + gil)
    SetCharVar(id, vars.OWED_JETTON, (GetCharVar(id, vars.OWED_JETTON) or 0) + jettons)
    return false
end

xi.pankration.pay = pay

-----------------------------------
-- Titles and the trophy
-----------------------------------
local function hasBit(value, bit)
    return math.floor(value / 2 ^ (bit - 1)) % 2 == 1
end

local function titleEntry(key)
    for bit, entry in ipairs(xi.pankration.pitTitles) do
        if entry.key == key then
            return entry, bit
        end
    end

    return nil, nil
end

local function addTitleNow(player, entry)
    local titleId = xi.title and xi.title[entry.title]
    if titleId then
        player:addTitle(titleId)
    end

    return string.format('You earned the title %s.', entry.name)
end

-- Gives the title now if you're online (returns the line), otherwise the next time the Pit sees you.
xi.pankration.giveTitle = function(id, key)
    local entry, bit = titleEntry(key)
    if not entry then
        return nil
    end

    local player = GetPlayerByID(id)
    if player then
        return addTitleNow(player, entry)
    end

    local owed = GetCharVar(id, xi.pankration.ladderVars.OWED_TITLES) or 0
    if not hasBit(owed, bit) then
        SetCharVar(id, xi.pankration.ladderVars.OWED_TITLES, owed + 2 ^ (bit - 1))
    end

    return nil
end

local function giveTrophyNow(player)
    if player:hasItem(xi.pankration.MYTHRIL_TROPHY) then
        return 'You already have a Mythril Trophy, and it\'s one of a kind, so this one stays with the Pit.'
    end

    if player:addItem({ id = xi.pankration.MYTHRIL_TROPHY, silent = true }) then
        return 'You received a Mythril Trophy to set out in your Mog House.'
    end

    player:setCharVar(xi.pankration.ladderVars.OWED_TROPHY, 1)
    return 'Your Mythril Trophy waits for you: make room in your inventory and talk to a registrar.'
end

-- Gives the trophy now if you're online (returns the line), otherwise the next time the Pit sees you.
xi.pankration.giveTrophy = function(id)
    local player = GetPlayerByID(id)
    if player then
        return giveTrophyNow(player)
    end

    SetCharVar(id, xi.pankration.ladderVars.OWED_TROPHY, 1)
    return nil
end

-- Pays what waited for you: gil, jettons, titles and a trophy. Returns the line to show, or nil.
xi.pankration.payOwed = function(player)
    local vars    = xi.pankration.ladderVars
    local lines   = {}
    local gil     = player:getCharVar(vars.OWED_GIL)
    local jettons = player:getCharVar(vars.OWED_JETTON)
    if gil > 0 or jettons > 0 then
        player:setCharVar(vars.OWED_GIL, 0)
        player:setCharVar(vars.OWED_JETTON, 0)
        if gil > 0 then
            player:addGil(gil)
        end

        local given = addJettons(player, jettons)
        table.insert(lines, string.format('Pit ladder pay that waited for you: %d gil and %d jettons.', gil, given))
    end

    local titles = player:getCharVar(vars.OWED_TITLES)
    if titles > 0 then
        player:setCharVar(vars.OWED_TITLES, 0)
        for bit, entry in ipairs(xi.pankration.pitTitles) do
            if hasBit(titles, bit) then
                table.insert(lines, addTitleNow(player, entry))
            end
        end
    end

    if player:getCharVar(vars.OWED_TROPHY) > 0 then
        player:setCharVar(vars.OWED_TROPHY, 0)
        table.insert(lines, giveTrophyNow(player))
    end

    if #lines == 0 then
        return nil
    end

    return table.concat(lines, ' ')
end

-- The rewards for reaching a rank: jettons the first time, and gil the first time at rank 1. Returns lines.
local function reachRank(player, index, rank)
    local ladder = xi.pankration.ladders[index]
    local lines  = {}
    local best   = player:getCharVar(bestVar(index))
    if best ~= 0 and best <= rank then
        return lines
    end

    player:setCharVar(bestVar(index), rank)
    local given = addJettons(player, ladder.rankJettons)
    table.insert(lines, string.format('First time at rank %d of the %s ladder: %d jettons.', rank, ladder.name, given))

    if rank == 1 then
        player:addGil(ladder.clearGil)
        local nextLadder = xi.pankration.ladders[index + 1]
        if nextLadder then
            table.insert(lines, string.format('You cleared the %s ladder: %d gil, and the %s ladder is open to you.', ladder.name, ladder.clearGil, nextLadder.name))
        else
            table.insert(lines, string.format('You cleared the %s ladder: %d gil. You may challenge the Diablo champion with Salyadh.', ladder.name, ladder.clearGil))
        end

        local titleLine = xi.pankration.giveTitle(player:getID(), ladder.key)
        if titleLine then
            table.insert(lines, titleLine)
        end
    elseif rank <= 3 and xi.pankration.ladders[index + 1] then
        table.insert(lines, string.format('A top 3 rank: the %s ladder is open to you.', xi.pankration.ladders[index + 1].name))
    end

    return lines
end

local function markSeen(player)
    local id = player:getID()
    if xi.pankration.champion() == id then
        player:setCharVar(xi.pankration.ladderVars.SEEN, seenChampion)
        return
    end

    local _, rank = playerLadder(id)
    player:setCharVar(xi.pankration.ladderVars.SEEN, rank or 0)
end

xi.pankration.markSeen = markSeen

-- What changed for you while you weren't looking, as a line, or nil.
xi.pankration.ladderNews = function(player)
    local id   = player:getID()
    local seen = player:getCharVar(xi.pankration.ladderVars.SEEN)
    if seen == 0 then
        return nil
    end

    local line
    if seen == seenChampion then
        if xi.pankration.champion() ~= id then
            line = string.format('While you were away, %s took the Diablo title from you.', trainerName(xi.pankration.champion()))
        end
    else
        local index, rank = playerLadder(id)
        if index and rank > seen then
            line = string.format('While you were away, bot trainers beat you on the %s ladder: you\'re rank %d now (you were %d).', xi.pankration.ladders[index].name, rank, seen)
        end
    end

    markSeen(player)
    return line
end

-----------------------------------
-- Joining, leaving and booking a challenge
-----------------------------------
local function officialData(player)
    local item = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    local data = item and item:getExData()
    if not data or (data.poolId or 0) == 0 then
        return nil
    end

    return data
end

local function skillCount(data)
    local count = 0
    for _, skill in ipairs(data.feralSkills or {}) do
        if (skill.skillId or 0) > 0 then
            count = count + 1
        end
    end

    return count
end

xi.pankration.officialData = officialData
xi.pankration.skillCount   = skillCount

-----------------------------------
-- Your monster's snapshot: how it defends a challenge (or a tournament match) while you're away
-----------------------------------
-- Keeps the official reflector's monster (its innate skill first, then up to 5 equipped ones) in your character
-- variables. Called whenever the registrars see it: joining, booking, a tournament sign-up, after a match.
xi.pankration.saveSnapshot = function(player, data)
    data = data or officialData(player)
    if not data then
        return false
    end

    local slots  = xi.pankration.LADDER_LADDER_SLOTS
    local skills = {}
    local list   = data.feralSkills or {}
    local innate = list[xi.pankration.INNATE_SLOT]
    if innate and (innate.skillId or 0) > 0 then
        table.insert(skills, { skillId = innate.skillId, level = innate.level or 0 })
    end

    for slot = 1, xi.pankration.FERAL_SLOTS do
        local skill = list[slot]
        if
            slot ~= xi.pankration.INNATE_SLOT and
            skill and
            (skill.skillId or 0) > 0 and
            #skills < slots
        then
            table.insert(skills, { skillId = skill.skillId, level = skill.level or 0 })
        end
    end

    local mon =
    {
        poolId         = data.poolId,
        level          = data.level or 1,
        exp            = 0,
        discipline     = data.discipline or 0,
        temperament    = data.temperament or 0,
        aggressiveness = data.aggressiveness or 0,
        nameFirst      = data.nameFirst or 0,
        nameLast       = data.nameLast or 0,
        wins           = 0,
        losses         = 0,
        feralSkills    = skills,
    }
    for name, value in pairs(xi.pankration.packBotMonster(mon, xi.pankration.snapshotVars, slots)) do
        player:setCharVar(name, value)
    end

    return true
end

-- A player's snapshot as the other side of a match (no trainer gives it orders), or nil if there's none yet.
xi.pankration.snapshotOpponent = function(id)
    local function get(name)
        return getVar(id, name)
    end

    local mon = xi.pankration.unpackBotMonster(get, xi.pankration.snapshotVars, xi.pankration.LADDER_LADDER_SLOTS)
    if not mon then
        return nil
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
        feralSkills    = mon.feralSkills,
        trainerName    = trainerName(id),
        snapshotOf     = id,
    }
end

-- How strong your monster's snapshot is, for a match played out away from the cage.
xi.pankration.snapshotPower = function(id)
    local opponent = xi.pankration.snapshotOpponent(id)
    if not opponent then
        return 0
    end

    return xi.pankration.ladderPower(opponent.level, opponent.discipline, #opponent.feralSkills)
end

local function leaveLadder(id)
    local index = getVar(id, xi.pankration.ladderVars.LADDER)
    if xi.pankration.ladders[index] then
        local list = xi.pankration.ladderRanks(index)
        for rank, who in ipairs(list) do
            if who == id then
                table.remove(list, rank)
                break
            end
        end

        xi.pankration.saveLadderRanks(index, list)
        xi.pankration.fillLadder(index)
    end

    setVar(id, xi.pankration.ladderVars.LADDER, 0)
end

xi.pankration.joinLadder = function(player, index)
    local ladder = xi.pankration.ladders[index]
    local data   = officialData(player)
    if not data then
        system(player, 'Bring your official soul reflector with a monster in it to join a ladder.')
        return false
    end

    if xi.pankration.champion() == player:getID() then
        system(player, 'You hold the Diablo title. Your monster defends it instead of climbing a ladder.')
        return false
    end

    if data.level < ladder.low or data.level > ladder.high then
        system(player, string.format('The %s ladder is for monsters of level %d to %d, and yours is level %d.', ladder.name, ladder.low, ladder.high, data.level))
        return false
    end

    local open, why = xi.pankration.ladderOpenTo(player, index)
    if not open then
        system(player, why)
        return false
    end

    local id = player:getID()
    leaveLadder(id)
    local list = xi.pankration.fillLadder(index)
    while #list > ladder.ranks do
        table.remove(list)
    end

    table.insert(list, id)
    xi.pankration.saveLadderRanks(index, list)
    player:setCharVar(xi.pankration.ladderVars.LADDER, index)
    player:setCharVar(xi.pankration.ladderVars.POWER, xi.pankration.ladderPower(data.level, data.discipline, skillCount(data)))
    xi.pankration.saveSnapshot(player, data)
    markSeen(player)
    system(player, string.format('You joined the %s ladder, below rank %d. Challenge a trainer up to %d ranks above you here.', ladder.name, ladder.ranks, xi.pankration.LADDER_REACH))
    return true
end

xi.pankration.leaveLadder = function(player)
    local index = playerLadder(player:getID())
    leaveLadder(player:getID())
    if index then
        system(player, string.format('You left the %s ladder.', xi.pankration.ladders[index].name))
    end
end

-- A trainer's monster as the other side of your match (the shape botOpponent gives).
xi.pankration.ladderBotOpponent = function(index, botId, rank)
    local ladder = xi.pankration.ladderDef(index)
    local mon    = xi.pankration.ladderMonster(index, botId)
    if not mon then
        return nil
    end

    local skills = {}
    for _, skill in ipairs(mon.feralSkills) do
        table.insert(skills, { skillId = skill.skillId, level = skill.level })
    end

    return
    {
        poolId         = mon.poolId,
        level          = rank and xi.pankration.rankLevel(index, rank) or ladder.high,
        nameFirst      = mon.nameFirst,
        nameLast       = mon.nameLast,
        temperament    = mon.temperament,
        aggressiveness = mon.aggressiveness,
        discipline     = mon.discipline,
        feralSkills    = skills,
        trainerId      = botId,
        trainerName    = trainerName(botId),
        orderChance    = ladder.orderChance,
        ownPercent     = ladder.ownPercent,
        counter        = ladder.counter,
        ladderKey      = ladder.key,
    }
end

local function canBook(player)
    if player:getCharVar(xi.pankration.vars.RESULT) ~= xi.pankration.result.NONE then
        system(player, 'Confirm your last result with a registrar first.')
        return nil
    end

    local data = officialData(player)
    if not data then
        system(player, 'Bring your official soul reflector with a monster in it.')
        return nil
    end

    if not xi.pankration.pools[data.poolId] then
        system(player, 'This monster\'s image can\'t come onto the field yet.')
        return nil
    end

    return data
end

local function book(player, cage, ladderNumber, rank, targetId, data)
    player:setCharVar(xi.pankration.vars.BOOKED, cage.number)
    player:setCharVar(xi.pankration.vars.CHALLENGE, ladderNumber * 100 + rank)
    player:setCharVar(xi.pankration.ladderVars.TARGET, targetId)
    player:setCharVar(xi.pankration.ladderVars.POWER, xi.pankration.ladderPower(data.level, data.discipline, skillCount(data)))
    xi.pankration.saveSnapshot(player, data)
end

xi.pankration.book = book
xi.pankration.canBook = canBook

xi.pankration.bookChallenge = function(player, index, rank)
    local data = canBook(player)
    if not data then
        return false
    end

    local id       = player:getID()
    local myIndex, myRank = playerLadder(id)
    if myIndex ~= index then
        system(player, 'Join this ladder first.')
        return false
    end

    local blocked = player:getCharVar(xi.pankration.ladderVars.BLOCK)
    local allowed = false
    for _, target in ipairs(xi.pankration.challengeTargets(index, myRank, data.level, blocked)) do
        if target == rank then
            allowed = true
        end
    end

    if not allowed then
        system(player, 'You can\'t challenge that rank now. Look at the ladder again.')
        return false
    end

    local cage     = xi.pankration.cages[xi.pankration.ladders[index].cage]
    local targetId = xi.pankration.ladderRanks(index)[rank]
    book(player, cage, index, rank, targetId, data)
    system(player, string.format('Your challenge against %s (rank %d) is booked. %s will take you to the %s cage\'s command platform.',
        trainerName(targetId), rank, cage.official, cage.name))
    return true
end

xi.pankration.bookChampionBout = function(player)
    local data = canBook(player)
    if not data then
        return false
    end

    local index           = xi.pankration.ladderIndex('champion')
    local myIndex, myRank = playerLadder(player:getID())
    if myIndex ~= index or myRank ~= 1 then
        system(player, 'Only the Champion ladder\'s rank 1 may challenge for the Diablo title.')
        return false
    end

    local champion = xi.pankration.fillChampion()
    if champion == 0 then
        system(player, 'Nobody holds the Diablo title yet.')
        return false
    end

    local cage = xi.pankration.cages.diablo
    book(player, cage, xi.pankration.CHAMPION_BOUT, 1, champion, data)
    system(player, string.format('Your bout for the Diablo title against %s is booked. %s will take you to the Diablo cage\'s command platform.', trainerName(champion), cage.official))
    return true
end

-- Players a challenger turned down a live match with: their monsters defend on their own (by challenger ID).
xi.pankration.declined = xi.pankration.declined or {}

-- A challenge against a player: a live match if they're in The Colosseum and free to take it (pankration_coop.lua),
-- otherwise their monster's snapshot defends on its own. Returns what ladderOpponent does.
local function playerTargetOpponent(player, cage, challenge)
    local targetId = challenge.targetId
    local target   = GetPlayerByID(targetId)
    if xi.pankration.inviteWaiting and xi.pankration.inviteWaiting(player:getID(), targetId) then
        return nil, nil, string.format('%s hasn\'t answered yet. Ask me again once they have.', trainerName(targetId)), true
    end

    if
        target and
        xi.pankration.canTakeInvite and
        xi.pankration.canTakeInvite(target) and
        xi.pankration.declined[player:getID()] ~= targetId
    then
        xi.pankration.sendInvite(player, target, cage, challenge)
        return nil, nil, string.format('%s is here in the Pit, so I\'ve asked them to come and fight it out. They have %d minutes to answer at a registrar.',
            trainerName(targetId), math.floor(xi.pankration.INVITE_SECONDS / 60)), true
    end

    local opponent = xi.pankration.snapshotOpponent(targetId)
    if not opponent then
        return nil, nil, 'That trainer\'s monster isn\'t on record yet. Book again later.'
    end

    return opponent, challenge
end

-- pankration_match.lua asks for the other side of a booked challenge: the opponent and the challenge, or nil and why
-- (and true when the booking stays, because the other trainer was asked to come and fight live).
xi.pankration.ladderOpponent = function(player, cage, data)
    local code     = player:getCharVar(xi.pankration.vars.CHALLENGE)
    local number   = math.floor(code / 100)
    local rank     = code % 100
    local targetId = player:getCharVar(xi.pankration.ladderVars.TARGET)

    -- A weekly tournament match (pankration_tournament.lua).
    if number == xi.pankration.TOURNEY then
        if not xi.pankration.tourneyOpponent then
            return nil, nil, 'The tournament isn\'t running.'
        end

        return xi.pankration.tourneyOpponent(player, cage, data, rank, targetId)
    end

    if number == xi.pankration.CHAMPION_BOUT then
        local index = xi.pankration.ladderIndex('champion')
        if xi.pankration.champion() ~= targetId or cage.key ~= 'diablo' then
            return nil, nil, 'The Diablo title changed hands. Book again with Salyadh.'
        end

        local challenge = { ladder = xi.pankration.CHAMPION_BOUT, rank = 1, targetId = targetId, title = 'Diablo title bout' }
        if not isBot(targetId) then
            return playerTargetOpponent(player, cage, challenge)
        end

        if xi.pankration.isBotBusy(targetId) then
            return nil, nil, 'The champion is in another match right now. Ask me again after its gong.'
        end

        local opponent = xi.pankration.ladderBotOpponent(index, targetId, 1)
        if not opponent then
            return nil, nil, 'The champion\'s monster isn\'t here. Book again later.'
        end

        return opponent, challenge
    end

    -- One of the four ladders, or this week's special ladder (which runs in any cage).
    local ladder = xi.pankration.ladderDef(number)
    if not ladder or (ladder.cage and ladder.cage ~= cage.key) then
        return nil, nil, 'That challenge is booked in another cage.'
    end

    if xi.pankration.ladderRanks(number)[rank] ~= targetId then
        return nil, nil, 'The ranks changed since you booked. Look at the ladder again with the registrar.'
    end

    local challenge =
    {
        ladder   = number,
        rank     = rank,
        targetId = targetId,
        title    = string.format('%s ladder, rank %d', ladder.name, rank),
        rules    = ladder.rules,
    }

    local opponent, problem, keep
    if isBot(targetId) then
        if xi.pankration.isBotBusy(targetId) then
            return nil, nil, 'That trainer is in another match right now. Ask me again after its gong.'
        end

        opponent = xi.pankration.ladderBotOpponent(number, targetId, rank)
        if not opponent then
            return nil, nil, 'That trainer\'s monster isn\'t here. Book again later.'
        end
    else
        opponent, challenge, problem, keep = playerTargetOpponent(player, cage, challenge)
        if not opponent then
            return nil, nil, problem, keep
        end

        if not ladder.adjust then
            opponent.level = math.min(opponent.level, ladder.high)
        end
    end

    -- The special ladder sets the level and this week's rules (pankration_special.lua).
    if ladder.adjust then
        opponent = ladder.adjust(opponent, data, rank)
    end

    return opponent, challenge
end

local function recordBot(index, botId, won)
    local mon = xi.pankration.ladderMonster(index, botId)
    if not mon then
        return
    end

    if won then
        mon.wins = mon.wins + 1
    else
        mon.losses = mon.losses + 1
    end

    xi.pankration.saveLadderRecord(index, botId, mon)
end

-- The title changes hands: the new holder leaves the Champion ladder, and the old one takes their place on it.
local function takeTitle(newId, oldId)
    local index = xi.pankration.ladderIndex('champion')
    local list  = xi.pankration.ladderRanks(index)
    for rank, who in ipairs(list) do
        if who == newId then
            list[rank] = oldId
        end
    end

    xi.pankration.saveLadderRanks(index, list)
    SetServerVariable(championVar, newId)
    if not isBot(newId) then
        setVar(newId, xi.pankration.ladderVars.LADDER, 0)
    end

    if not isBot(oldId) then
        setVar(oldId, xi.pankration.ladderVars.LADDER, index)
    elseif not xi.pankration.ladderMonster(index, oldId) then
        readyBot(index, oldId)
    end
end

-- pankration_match.lua calls this after every match of yours (online or not). A challenge moves the ranks; any
-- match clears the wait on the trainer who last beat you. Returns lines for you.
xi.pankration.onLadderMatchEnd = function(match, result, playerId, player)
    local vars      = xi.pankration.ladderVars
    local challenge = match.challenge
    local lines     = {}
    setVar(playerId, vars.BLOCK, 0)
    xi.pankration.declined[playerId] = nil
    if player then
        xi.pankration.saveSnapshot(player)
    end

    if not challenge then
        return lines
    end

    setVar(playerId, xi.pankration.vars.CHALLENGE, 0)
    setVar(playerId, vars.TARGET, 0)
    local results = xi.pankration.result
    local won     = result == results.WIN

    -- A weekly tournament match (pankration_tournament.lua).
    if challenge.ladder == xi.pankration.TOURNEY then
        if xi.pankration.onTourneyMatchEnd then
            return xi.pankration.onTourneyMatchEnd(match, result, playerId, player)
        end

        return lines
    end

    if challenge.ladder == xi.pankration.CHAMPION_BOUT then
        local index = xi.pankration.ladderIndex('champion')
        recordBot(index, challenge.targetId, not won and result ~= results.DRAW)
        if won and xi.pankration.champion() == challenge.targetId then
            takeTitle(playerId, challenge.targetId)
            table.insert(lines, string.format('You beat %s and hold the Diablo title! It pays %d gil and %d jettons each week you keep it.',
                trainerName(challenge.targetId), xi.pankration.CHAMPION_WEEKLY_GIL, xi.pankration.CHAMPION_WEEKLY_JETTONS))
            local titleLine = xi.pankration.giveTitle(playerId, 'diablo')
            if titleLine then
                table.insert(lines, titleLine)
            end
        elseif result == results.LOSS then
            setVar(playerId, vars.BLOCK, challenge.targetId)
            table.insert(lines, string.format('%s keeps the Diablo title.', trainerName(challenge.targetId)))
        else
            table.insert(lines, 'A draw: the champion keeps the Diablo title.')
        end

        if player then
            markSeen(player)
        end

        return lines
    end

    local index  = challenge.ladder
    local ladder = xi.pankration.ladderDef(index)
    recordBot(index, challenge.targetId, not won and result ~= results.DRAW)

    if won then
        local ranks  = readRanks(index)
        local list   = ranks.list
        local myRank = findRank(list, playerId)
        if myRank and list[challenge.rank] == challenge.targetId then
            list[challenge.rank], list[myRank] = list[myRank], list[challenge.rank]
            -- A bot that fell below the last rank leaves the ladder.
            if myRank > ladder.ranks then
                table.remove(list, myRank)
            end

            xi.pankration.saveLadderRanks(index, list, ranks.slots)
            table.insert(lines, string.format('You took rank %d of the %s ladder from %s.', challenge.rank, ladder.name, trainerName(challenge.targetId)))
            -- First-time rewards are for the four ladders; the special ladder pays at the weekly reset.
            local mainLadder = xi.pankration.ladders[index] ~= nil
            if mainLadder and player then
                for _, line in ipairs(reachRank(player, index, challenge.rank)) do
                    table.insert(lines, line)
                end
            elseif mainLadder then
                local best = GetCharVar(playerId, bestVar(index)) or 0
                if best == 0 or best > challenge.rank then
                    SetCharVar(playerId, bestVar(index), challenge.rank)
                    if challenge.rank == 1 then
                        xi.pankration.giveTitle(playerId, ladder.key)
                    end
                end
            end
        else
            table.insert(lines, 'The ranks changed during the match, so they stay as they are.')
        end
    elseif result == results.LOSS then
        setVar(playerId, vars.BLOCK, challenge.targetId)
        table.insert(lines, string.format('%s keeps rank %d. You can challenge them again after one more match.', trainerName(challenge.targetId), challenge.rank))
    else
        table.insert(lines, string.format('A draw: %s keeps rank %d.', trainerName(challenge.targetId), challenge.rank))
    end

    if player then
        markSeen(player)
    end

    return lines
end

-----------------------------------
-- While you're away: bots challenge each other and you
-----------------------------------
local function dayOf(t)
    return math.floor(t / 86400)
end

local function playerBusy(id)
    return xi.pankration.matches[id] ~= nil or
        getVar(id, xi.pankration.vars.BOOKED) ~= 0 or
        (xi.pankration.inBout ~= nil and xi.pankration.inBout(id))
end

-- One challenge on the ladder: a trainer below challenges the one just above it (a bot two above, now and then).
-- at is the time it happens. Returns true if the ranks changed.
xi.pankration.ladderStep = function(index, at)
    local ranks = readRanks(index)
    local last  = math.min(#ranks.list, xi.pankration.ladderDef(index).ranks)
    if last < 2 then
        return false
    end

    local challenger = math.randomInt(2, last)
    if not isBot(ranks.list[challenger]) then
        return false
    end

    local target = math.max(1, challenger - math.randomInt(1, xi.pankration.LADDER_REACH))
    return xi.pankration.ladderChallenge(index, challenger, target, at, ranks) == true
end

-- Whether the bot at rank challenger may challenge the trainer at rank target now: both free, and a player defends
-- from directly above only, at most once a day, and not while they're in a match or have one booked.
xi.pankration.canLadderChallenge = function(index, challenger, target, at, ranks)
    local ladder  = xi.pankration.ladderDef(index)
    local dropVar = ladder.dropVar or xi.pankration.ladderVars.DROP_DAY
    local list    = ranks and ranks.list or xi.pankration.ladderRanks(index)
    local id      = list[challenger]
    local holder  = list[target]
    if
        not id or
        not holder or
        target >= challenger or
        challenger - target > xi.pankration.LADDER_REACH or
        not isBot(id) or
        xi.pankration.isBotBusy(id) or
        xi.pankration.isBotBusy(holder)
    then
        return false
    end

    if not isBot(holder) then
        if
            target ~= challenger - 1 or
            playerBusy(holder) or
            getVar(holder, dropVar) == dayOf(at)
        then
            return false
        end
    end

    return true
end

-- What a challenge's result does: both records, and a win swaps the two trainers' places (wherever they stand by
-- then: a bout takes three minutes) and costs a player who lost their day. Returns won.
xi.pankration.settleLadderChallenge = function(index, id, holder, won, at, ranks)
    local ladder  = xi.pankration.ladderDef(index)
    local dropVar = ladder.dropVar or xi.pankration.ladderVars.DROP_DAY
    recordBot(index, id, won)
    if isBot(holder) then
        recordBot(index, holder, not won)
    end

    if not won then
        return false
    end

    -- Only an immediate simulation can reuse ranks. A live bout reads them again at the gong.
    ranks = ranks or readRanks(index)
    local list   = ranks.list
    local mine   = findRank(list, id)
    local theirs = findRank(list, holder)
    if mine and theirs and theirs < mine then
        list[theirs], list[mine] = list[mine], list[theirs]
        xi.pankration.saveLadderRanks(index, list, ranks.slots)
    end

    if not isBot(holder) then
        setVar(holder, dropVar, dayOf(at))
    end

    return true
end

-- The bot at rank challenger challenges the trainer at rank target, played out on the two monsters' strength. Returns
-- true if it won (the ranks swap), false if it lost, nil if the challenge can't be made now (canLadderChallenge).
-- Part 5 (Dec 13): bots visiting the Pit book these at a registrar too (pankration_visits.lua).
xi.pankration.ladderChallenge = function(index, challenger, target, at, ranks)
    ranks = ranks or readRanks(index)
    if not xi.pankration.canLadderChallenge(index, challenger, target, at, ranks) then
        return nil
    end

    local id     = ranks.list[challenger]
    local holder = ranks.list[target]
    local chance = xi.pankration.challengeChance(trainerPower(index, id, target), trainerPower(index, holder, target))
    return xi.pankration.settleLadderChallenge(index, id, holder, math.randomInt(1, 100) <= chance, at, ranks)
end

-- Part 6 (Dec 13): the same challenge fought in a cage, the ladder's own first, while someone is in The Colosseum
-- (pankration_exhibition.lua's bouts). Both monsters fight at the target rank's level, as when it's played out; a
-- player's monster defends as its snapshot. onEnd(won) comes after the gong, once the result is settled. Returns the
-- cage's key, or nil if it wasn't started (then play it out with ladderChallenge).
xi.pankration.startLadderBout = function(index, challenger, target, at, onEnd)
    if not xi.pankration.startBout or index > #xi.pankration.ladders then
        return nil
    end

    local ranks = readRanks(index)
    if not xi.pankration.canLadderChallenge(index, challenger, target, at, ranks) then
        return nil
    end

    local ladder  = xi.pankration.ladderDef(index)
    local id      = ranks.list[challenger]
    local holder  = ranks.list[target]
    local allyOpp = xi.pankration.ladderBotOpponent(index, id, target)
    local foeOpp
    if isBot(holder) then
        foeOpp = xi.pankration.ladderBotOpponent(index, holder, target)
    else
        foeOpp = xi.pankration.snapshotOpponent(holder)
    end

    if not allyOpp or not foeOpp then
        return nil
    end

    return xi.pankration.startBout(xi.pankration.cageKeysFrom(ladder.cage), allyOpp, foeOpp,
    {
        title = string.format('%s ladder, rank %d', ladder.name, target),
        holds = { id, holder },
        onEnd = function(result)
            local won = xi.pankration.settleLadderChallenge(index, id, holder, result == xi.pankration.result.WIN, at)
            if onEnd then
                onEnd(won)
            end
        end,
    })
end

-- The Champion ladder's rank 1 bot challenges the champion. You lose the title at most once a day this way.
xi.pankration.championStep = function(at)
    local index      = xi.pankration.ladderIndex('champion')
    local champion   = xi.pankration.champion()
    local challenger = xi.pankration.ladderRanks(index)[1]
    if
        champion == 0 or
        not challenger or
        not isBot(challenger) or
        xi.pankration.isBotBusy(challenger) or
        xi.pankration.isBotBusy(champion)
    then
        return false
    end

    if not isBot(champion) then
        if
            playerBusy(champion) or
            getVar(champion, xi.pankration.ladderVars.DROP_DAY) == dayOf(at)
        then
            return false
        end
    end

    local chance = xi.pankration.challengeChance(trainerPower(index, challenger, 1), trainerPower(index, champion, 1) + 10)
    if math.randomInt(1, 100) > chance then
        return false
    end

    takeTitle(challenger, champion)
    if not isBot(champion) then
        setVar(champion, xi.pankration.ladderVars.DROP_DAY, dayOf(at))
    end

    return true
end

-----------------------------------
-- The weekly reset
-----------------------------------
xi.pankration.weekOf = function(t)
    return math.floor((t - xi.pankration.LADDER_WEEK_OFFSET) / (7 * 86400))
end

-- Pays ranks 1-3 of every ladder and the champion, if they're players. Returns how many were paid.
xi.pankration.payWeek = function()
    local paid = 0
    for index, ladder in ipairs(xi.pankration.ladders) do
        local list = xi.pankration.ladderRanks(index)
        for rank = 1, 3 do
            local id = list[rank]
            if id and not isBot(id) then
                pay(id, ladder.weeklyGil[rank], ladder.weeklyJettons[rank])
                local player = GetPlayerByID(id)
                if player then
                    system(player, string.format('Weekly Pit standings: rank %d of the %s ladder pays %d gil and %d jettons.',
                        rank, ladder.name, ladder.weeklyGil[rank], ladder.weeklyJettons[rank]))
                end

                paid = paid + 1
            end
        end
    end

    local champion = xi.pankration.champion()
    if champion > 0 and not isBot(champion) then
        pay(champion, xi.pankration.CHAMPION_WEEKLY_GIL, xi.pankration.CHAMPION_WEEKLY_JETTONS)
        local player = GetPlayerByID(champion)
        if player then
            system(player, string.format('Weekly Pit standings: the Diablo title pays %d gil and %d jettons.', xi.pankration.CHAMPION_WEEKLY_GIL, xi.pankration.CHAMPION_WEEKLY_JETTONS))
        end

        paid = paid + 1
    end

    return paid
end

-----------------------------------
-- Bots visiting the Pit
-----------------------------------
xi.pankration.nextVisit = xi.pankration.nextVisit or 0

-- Sends one idle town bot with a Pit monster, or (from part 5) a place on a ladder, to The Colosseum. From part 5
-- (Dec 13) the bot goes to a registrar first and signs up there (pankration_visits.lua); a bot with no business there
-- stands by a command platform as before. Returns its ID, or nil.
xi.pankration.sendVisitor = function()
    local zone = GetZone(xi.zone.THE_COLOSSEUM)
    local here = 0
    for _, who in ipairs(zone and zone:getPlayers() or {}) do
        if isBot(who:getID()) then
            here = here + 1
        end
    end

    if here >= xi.pankration.LADDER_VISITS_MOST then
        return nil
    end

    local ids     = xi.pankration.visitorIds and xi.pankration.visitorIds() or xi.pankration.freeBotTrainers()
    local choices = {}
    for _, id in ipairs(ids) do
        local bot = GetPlayerByID(id)
        if
            bot and
            xi.pankration.visitFromZones[bot:getZoneID()] and
            bot:getPartySize() <= 1 and
            not bot:isEngaged()
        then
            table.insert(choices, bot)
        end
    end

    if #choices == 0 then
        return nil
    end

    local bot = choices[math.randomInt(1, #choices)]
    if xi.pankration.beginVisit and xi.pankration.beginVisit(bot) then
        return bot:getID()
    end

    if not xi.pankration.botMonster(bot:getID()) then
        return nil
    end

    local spot = xi.pankration.visitSpots[math.randomInt(1, #xi.pankration.visitSpots)]
    local x    = spot[1] + math.randomInt(-20, 20) / 10
    local z    = spot[3] + math.randomInt(-20, 20) / 10
    xi.pankration.moveBotTo(bot, x, spot[2], z, spot[4])
    return bot:getID()
end

-- Puts a bot at this spot in The Colosseum.
xi.pankration.moveBotTo = function(bot, x, y, z, rotation)
    if xi.navguard and xi.navguard.setPos then
        xi.navguard.setPos(bot, x, y, z, rotation, xi.zone.THE_COLOSSEUM, nil)
    else
        bot:setPos(x, y, z, rotation, xi.zone.THE_COLOSSEUM)
    end
end

-----------------------------------
-- The tick (pankration_bots.lua's, every second while a real player is online)
-----------------------------------
xi.pankration.ladderFilled = xi.pankration.ladderFilled or 0

-- One piece of a challenge step: a single ladder, the special one or the champion. A step is only its own size this
-- way, and the time is kept after each one. All the missed steps used to run in one tick, with the time kept at the end:
-- after a day away that held a slow PC for more than 15 seconds, the server's watchdog stopped it, and it started over
-- at every login (Ziggy VonWolfsbane, Dec 21).
xi.pankration.ladderPart = 0

local function runStepPart(t)
    local last = GetServerVariable(stepVar) or 0
    if last == 0 then
        SetServerVariable(stepVar, t)
        return
    end

    local length = xi.pankration.LADDER_STEP_SECONDS
    if t - last < length then
        return
    end

    -- Kept before the piece runs, so a fault in one can't hold up the others.
    local at      = math.max(last, t - xi.pankration.LADDER_CATCH_UP * length) + length
    local ladders = #xi.pankration.ladders
    local part    = xi.pankration.ladderPart + 1
    xi.pankration.ladderPart = part
    if part >= ladders + 2 then
        xi.pankration.ladderPart = 0
        SetServerVariable(stepVar, at)
    end

    if part <= ladders then
        xi.pankration.ladderStep(part, at)
    elseif part == ladders + 1 then
        if xi.pankration.specialLadder then
            xi.pankration.ladderStep(xi.pankration.SPECIAL, at)
        end
    else
        xi.pankration.championStep(at)
    end
end

xi.pankration.ladderTick = function()
    local t = now()

    -- Filled at start and every hour: a trainer who is gone from this world (a visitor's character removed when it
    -- went home) drops off, and bots take the free ranks (part 6).
    if t >= (xi.pankration.ladderFilled or 0) then
        xi.pankration.ladderFilled = t + 3600
        xi.pankration.fillLadders()
    end

    -- Challenges, with the ones missed while the server was off caught up: one piece a second. Kept apart, so a fault
    -- there can't stop the weekly reset.
    local okStep, stepErr = pcall(runStepPart, t)
    if not okStep then
        print(string.format('[Pankration] ladder step: %s', tostring(stepErr)))
    end

    -- The weekly reset.
    local week   = xi.pankration.weekOf(t)
    local stored = GetServerVariable(weekVar) or 0
    if stored == 0 then
        SetServerVariable(weekVar, week)
    elseif week > stored then
        SetServerVariable(weekVar, week)
        xi.pankration.payWeek()
    end

    -- This week's special ladder and the weekly tournament (part 4) keep their own weeks. Kept apart, so a fault in
    -- one stops neither the other nor the ladders.
    for _, part in ipairs({ 'specialTick', 'tourneyTick' }) do
        if xi.pankration[part] then
            local ok, err = pcall(xi.pankration[part], t)
            if not ok then
                print(string.format('[Pankration] %s: %s', part, tostring(err)))
            end
        end
    end

    if t >= xi.pankration.nextVisit then
        xi.pankration.nextVisit = t + xi.pankration.LADDER_VISIT_SECONDS
        xi.pankration.sendVisitor()
    end

    -- Part 5: visiting bots' business at the registrars (pankration_visits.lua).
    if xi.pankration.visitTick then
        local ok, err = pcall(xi.pankration.visitTick, t)
        if not ok then
            print(string.format('[Pankration] visitTick: %s', tostring(err)))
        end
    end
end

-----------------------------------
-- The registrars' menu and !pitladder
-----------------------------------
local function standingLines(index, myId)
    local ladder = xi.pankration.ladderDef(index)
    local lines  = {}
    local list   = xi.pankration.ladderRanks(index)
    for rank = 1, math.min(5, #list) do
        local id  = list[rank]
        local you = id == myId and ' (you)' or ''
        if ladder.relative then
            table.insert(lines, string.format('%d. %s%s', rank, trainerName(id), you))
        else
            table.insert(lines, string.format('%d. %s%s, level %d', rank, trainerName(id), you, xi.pankration.rankLevel(index, rank)))
        end
    end

    local mine = findRank(list, myId)
    if mine and mine > 5 then
        if mine > ladder.ranks then
            table.insert(lines, string.format('You: below rank %d, challenging upward.', ladder.ranks))
        else
            table.insert(lines, string.format('You: rank %d of %d.', mine, ladder.ranks))
        end
    end

    return lines
end

xi.pankration.standingLines = standingLines
xi.pankration.trainerName   = trainerName

xi.pankration.showStandings = function(player, index)
    local ladder = xi.pankration.ladders[index]
    system(player, string.format('%s ladder (%s cage, monsters level %d to %d):', ladder.name, xi.pankration.cages[ladder.cage].name, ladder.low, ladder.high))
    for _, line in ipairs(standingLines(index, player:getID())) do
        system(player, line)
    end
end

local function championLine()
    local champion = xi.pankration.champion()
    if champion == 0 then
        return 'Nobody holds the Diablo title yet.'
    end

    return string.format('Diablo champion: %s.', trainerName(champion))
end

-- The cage's own ladder: challenges, joining, the standings.
local function ladderMenu(player, cage)
    local ladder, index = xi.pankration.ladderOfCage(cage.key)
    if not ladder then
        return
    end

    local id              = player:getID()
    local myIndex, myRank = playerLadder(id)
    local options         = {}

    if myIndex == index then
        local data    = officialData(player)
        local level   = data and data.level or 0
        local list    = xi.pankration.ladderRanks(index)
        local blocked = player:getCharVar(xi.pankration.ladderVars.BLOCK)
        for _, rank in ipairs(xi.pankration.challengeTargets(index, myRank, level, blocked)) do
            local target = list[rank]
            table.insert(options, { string.format('Challenge rank %d: %s (level %d)', rank, trainerName(target), xi.pankration.rankLevel(index, rank)), function(p)
                xi.pankration.bookChallenge(p, index, rank)
            end })
        end

        if cage.key == 'diablo' and myRank == 1 then
            table.insert(options, { 'Challenge for the Diablo title', xi.pankration.bookChampionBout })
        end
    elseif xi.pankration.champion() ~= id then
        table.insert(options, { string.format('Join the %s ladder', ladder.name), function(p)
            xi.pankration.joinLadder(p, index)
        end })
    end

    table.insert(options, { 'Standings', function(p)
        xi.pankration.showStandings(p, index)
        if cage.key == 'diablo' then
            system(p, championLine())
        end
    end })

    if myIndex == index then
        table.insert(options, { 'Leave the ladder', xi.pankration.leaveLadder })
    end

    table.insert(options, { 'Never mind', function(p)
    end })

    local title = string.format('%s ladder, levels %d to %d', ladder.name, ladder.low, ladder.high)
    if myIndex == index then
        if myRank > ladder.ranks then
            title = string.format('%s: you\'re below rank %d', title, ladder.ranks)
        else
            title = string.format('%s: you\'re rank %d', title, myRank)
        end
    end

    sendMenu(player, { title = title, options = options })
end

-- The registrar's menu: anything that waited for you, then a live challenge waiting for your answer
-- (pankration_coop.lua), otherwise the cage's ladder, this week's special ladder (pankration_special.lua), the weekly
-- tournament (pankration_tournament.lua) and challenging someone here.
xi.pankration.registrarMenu = function(player, cage)
    local owed = xi.pankration.payOwed(player)
    if owed then
        system(player, owed)
    end

    local news = xi.pankration.ladderNews(player)
    if news then
        system(player, news)
    end

    if xi.pankration.inviteMenu and xi.pankration.inviteMenu(player, cage) then
        return
    end

    xi.pankration.mainMenu(player, cage)
end

xi.pankration.mainMenu = function(player, cage)
    local ladder = xi.pankration.ladderOfCage(cage.key)
    if not ladder then
        return
    end

    local options =
    {
        { string.format('The %s ladder', ladder.name), function(p)
            ladderMenu(p, cage)
        end },
    }

    if xi.pankration.specialMenu and xi.pankration.specialLadder then
        table.insert(options, { string.format('This week\'s special ladder: %s', xi.pankration.specialLadder.name), function(p)
            xi.pankration.specialMenu(p, cage)
        end })
    end

    if xi.pankration.tourneyMenu then
        table.insert(options, { 'The weekly tournament', xi.pankration.tourneyMenu })
    end

    if xi.pankration.rivalMenu then
        table.insert(options, { 'Challenge someone here', function(p)
            xi.pankration.rivalMenu(p, cage)
        end })
    end

    table.insert(options, { 'Never mind', function(p)
    end })

    sendMenu(player, { title = string.format('The %s cage\'s registrar', cage.name), options = options })
end

local ladderCommand = {}
ladderCommand.cmdprops = { permission = 0, parameters = 's' }

ladderCommand.onTrigger = function(player, which)
    local owed = xi.pankration.payOwed(player)
    if owed then
        system(player, owed)
    end

    local news = xi.pankration.ladderNews(player)
    if news then
        system(player, news)
    end

    -- This week's special ladder (pankration_special.lua).
    if
        which and
        string.lower(which) == 'special' and
        xi.pankration.showSpecial and
        xi.pankration.specialLadder
    then
        xi.pankration.showSpecial(player)
        return
    end

    local index = which and xi.pankration.ladderIndex(string.lower(which))
    if index then
        xi.pankration.showStandings(player, index)
        return
    end

    local id = player:getID()
    for i, ladder in ipairs(xi.pankration.ladders) do
        local list = xi.pankration.ladderRanks(i)
        local top  = {}
        for rank = 1, math.min(3, #list) do
            table.insert(top, string.format('%d. %s', rank, trainerName(list[rank])))
        end

        local mine = findRank(list, id)
        local you  = ''
        if mine then
            you = mine > ladder.ranks and ' You: below the last rank.' or string.format(' You: rank %d.', mine)
        end

        system(player, string.format('%s (%s cage): %s.%s', ladder.name, xi.pankration.cages[ladder.cage].name, table.concat(top, ', '), you))
    end

    system(player, championLine())
    if xi.pankration.specialLadder then
        system(player, string.format('This week\'s special ladder: %s (%s). Any registrar books it.', xi.pankration.specialLadder.name, xi.pankration.specialLadder.text))
    end

    system(player, '!pitladder <novice, veteran, master, champion or special> shows a ladder\'s standings. Its cage\'s registrar books challenges.')
end

xi.module.registerCommand('pitladder', ladderCommand)
