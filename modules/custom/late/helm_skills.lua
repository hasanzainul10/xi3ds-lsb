-----------------------------------
-- HELM skills: Mining, Logging, Harvesting and Excavation as four skills from 0 to 100, after AscensionXI's gathering.
-- main.HELM_SKILLS, on by default; 0 = the era's gathering.
--
-- Areas     An area asks for a skill (0, 20, 40, 60 or 80) and turns you away below it, before the tool is used.
-- Finds     Half of the swings find something at the area's need, 80% where it stops teaching.
-- Skill     A find can raise it by 0.1 to 0.4, up to 30 over the need, and half as often over the last 10. HELM_SKILL_RATE
--           scales it.
-- Items     The area's own, and more join them as the skill grows. The rare ones keep the game's limits, also where they join.
-- Clusters  Two kinds for each skill, 2.5% each on a find. HELM_CLUSTER_RATE scales it.
-- Tools     Only a swing that finds nothing can break one, at the area's own chance.
-- Gear      Each piece of Field gear for the job: 10% for a second item, and 5 off the breaking chance. Worker gear counts double,
--           and three pieces of it always bring a second item and never break a tool.
-- Points    A point holds four finds for each player. Then it comes back elsewhere after a minute, or at once if it was the
--           last one open to them. With other players around it stays where it is for them.
-- Shop      Finds earn HELM points for the shop in Lower Jeuno (custom/late/helm_shop.lua).
-- Start     A character from before the skills starts at 80% of its highest job level.
--
-- Areas, needs and items: custom/lua/helm_skills_data.lua. The areas without points of their own: custom/late/helm_areas.lua.
--
-- Not for bot players, nor for Hardcore, Randomized or Era characters: those gather by the era's rules. The skills are
-- character variables in tenths (HelmSkill[Mining] = 123 is 12.3). They must not start with [HELM][, which
-- xi.helm.onZoneOut clears.
--
-- Visiting  The skills and the HELM points are the character's: they go along to a friend's world or The Hub and come home
--           with it. On The Hub a visitor gathers at the two rates of its home world, like its other rates.
--
--   !helm                       your four skills, your HELM points, and what this area has for you
--   !helm mining                every area for one skill
--   !helm set mining 40         GMs, for testing: also "set points 5000"
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('helm_skills')

local data = require('modules/custom/lua/helm_skills_data')

xi = xi or {}
xi.helmSkills = xi.helmSkills or {}

local channel     = xi.msg.channel.SYSTEM_3
local positionVar = '[HELM]PositionIndex' -- where a point stands, as the original keeps it
local startVar    = 'HelmSkill[Start]'    -- 1 once the head start is given
local masterVar   = 'HelmSkill[Master]'   -- 1 once all four skills are at 100

local config =
{
    -- skills, in tenths
    maxSkill       = 1000,
    teaches        = 300, -- an area teaches this far above its need
    fullSpeed      = 200, -- up to here above the need at the full chance, then at half

    -- percent
    gainChance     = 50,  -- for each find
    findLow        = 50,  -- of the swings find something at the area's need
    findHigh       = 80,  -- and where it stops teaching
    clusterChance  = 2.5, -- for each find and kind
    secondItem     = 10,  -- for each piece of Field gear
    lessBreaking   = 5,   -- off the breaking chance, for each piece of Field gear
    always         = 1000000,

    fullSet        = 3,   -- pieces of Worker gear that help with one job
    findsPerPoint  = 4,
    backLater      = 60,  -- seconds
    backAtOnce     = 5,   -- seconds
    company        = 50,  -- yalms: with another player this close, a point stays

    -- milliseconds
    moveDelay      = 3000, -- for the client to put a point away before it moves
    textDelay      = 3000, -- so the chat follows the swing
}

local gearMods =
{
    [xi.helmType.HARVESTING] = { xi.mod.HARVESTING_RESULT_NQ, xi.mod.HARVESTING_RESULT_HQ },
    [xi.helmType.EXCAVATION] = { xi.mod.MINING_RESULT_NQ,     xi.mod.MINING_RESULT_HQ     }, -- the gear names no excavation: a pickaxe is a pickaxe
    [xi.helmType.LOGGING]    = { xi.mod.LOGGING_RESULT_NQ,    xi.mod.LOGGING_RESULT_HQ    },
    [xi.helmType.MINING]     = { xi.mod.MINING_RESULT_NQ,     xi.mod.MINING_RESULT_HQ     },
}

-- The original turns a red rock it picks into the rock of the day.
local dayRocks =
{
    [xi.item.RED_ROCK]         = true,
    [xi.item.TRANSLUCENT_ROCK] = true,
    [xi.item.GREEN_ROCK]       = true,
    [xi.item.YELLOW_ROCK]      = true,
    [xi.item.PURPLE_ROCK]      = true,
    [xi.item.BLUE_ROCK]        = true,
    [xi.item.WHITE_ROCK]       = true,
    [xi.item.BLACK_ROCK]       = true,
}

-- The points helm_areas.lua put in areas that have none of their own: [helm type][zone id] = { npc id, ... }
xi.helmSkills.placed = xi.helmSkills.placed or {}

xi.helmSkills.POINTS = 'HelmSkill[Points]'

xi.helmSkills.isOn = function()
    return (tonumber(xi.settings.main.HELM_SKILLS) or 0) ~= 0
end

-- Does this character gather by skill at all?
xi.helmSkills.isFor = function(player)
    if not xi.helmSkills.isOn() or (BotIsBot and BotIsBot(player:getID())) then
        return false
    end

    return not (xi.comfortsLocked and xi.comfortsLocked(player))
end

-- The area's entry when this character gathers by skill here, nil when the era's rules apply
xi.helmSkills.ruleFor = function(player, helmType)
    local rule = data.zones[helmType] and data.zones[helmType][player:getZoneID()]
    if rule and xi.helmSkills.isFor(player) then
        return rule
    end

    return nil
end

-- HELM_SKILL_RATE or HELM_CLUSTER_RATE for this character: the world's setting, or on The Hub the rate a visitor brought
-- from home, like its other rates (custom/late/hardcore.lua rateFor, the launcher's HUB_RATE_KEYS)
local function rateOf(player, name)
    local own = xi.hardcore and xi.hardcore.rateFor and xi.hardcore.rateFor(player, 'main.' .. name)

    return math.max(0, tonumber(own or xi.settings.main[name]) or 1)
end

local function itemName(itemId)
    local name = string.gsub(GetReadOnlyItem(itemId):getName(), '_', ' ')
    return name
end

-- What a skill opens and teaches: the need, and where an area stops teaching, in tenths
local function rangeOf(rule)
    local need = rule.need * 10
    return need, math.min(config.maxSkill, need + config.teaches)
end

xi.helmSkills.tellNeed = function(player, helmType, rule)
    local skill = data.skills[helmType]
    player:printToPlayer(string.format('%s asks for %s %d. Yours is %.1f.', rule.name, skill.name, rule.need, player:getCharVar(skill.var) / 10), channel)
end

-----------------------------------
-- The points
-----------------------------------
-- What each player took from the area they are in: taken[player id] = { zone, points = { [npc id] = { position, finds, back } } }
local taken = {}

local function workAt(player, npc)
    local playerId = player:getID()
    local zoneId   = player:getZoneID()
    if not taken[playerId] or taken[playerId].zone ~= zoneId then
        taken[playerId] = { zone = zoneId, points = {} }
    end

    -- A point that stands elsewhere now, or whose minute is over, is a fresh one.
    local points   = taken[playerId].points
    local position = npc:getLocalVar(positionVar)
    local work     = points[npc:getID()]
    if
        not work or
        work.position ~= position or
        (work.back and GetSystemTime() >= work.back)
    then
        work = { position = position, finds = 0 }
        points[npc:getID()] = work
    end

    return work
end

local function pointIds(zoneId, helmType)
    local placed = xi.helmSkills.placed[helmType]
    if placed and placed[zoneId] then
        return placed[zoneId]
    end

    return zones[zoneId].npc[xi.helm.dataTable[helmType].id]
end

local function hasCompany(player, npc)
    for _, other in pairs(player:getZone():getPlayers()) do
        if
            other:getID() ~= player:getID() and
            not (BotIsBot and BotIsBot(other:getID())) and
            other:checkDistance(npc) <= config.company
        then
            return true
        end
    end

    return false
end

-- Puts a point away for a while and sets it up where none of its kind stands.
local function movePoint(npc, helmType, seconds)
    local zoneId    = npc:getZoneID()
    local positions = xi.helm.dataTable[helmType].zone[zoneId].points
    local isUsed    = {}
    for _, npcId in ipairs(pointIds(zoneId, helmType)) do
        local other = GetNPCByID(npcId)
        if other then
            isUsed[other:getLocalVar(positionVar)] = true
        end
    end

    local free = {}
    for index = 1, #positions do
        if not isUsed[index] then
            table.insert(free, index)
        end
    end

    npc:hideNPC(seconds)

    if #free > 0 then
        local index = utils.randomEntry(free)
        npc:setLocalVar(positionVar, index)
        npc:queue(config.moveDelay, function(entity)
            entity:setPos(positions[index][1], positions[index][2], positions[index][3], 0)
        end)
    end
end

-- One find less at this point.
local function usePoint(player, npc, helmType, later)
    local work = workAt(player, npc)
    work.finds = work.finds + 1
    if work.finds < config.findsPerPoint then
        return
    end

    local isLast = true
    for _, npcId in ipairs(pointIds(player:getZoneID(), helmType)) do
        local other = GetNPCByID(npcId)
        if
            other and
            npcId ~= npc:getID() and
            other:getStatus() == xi.status.NORMAL and
            not workAt(player, other).back
        then
            isLast = false
        end
    end

    if not hasCompany(player, npc) then
        movePoint(npc, helmType, isLast and config.backAtOnce or config.backLater)
    elseif isLast then
        work.finds = 0
    else
        work.back = GetSystemTime() + config.backLater
        table.insert(later.lines, 'This point has nothing more for you for a minute.')
    end
end

-----------------------------------
-- What a find brings
-----------------------------------
-- Items go into the bag at once. later = { items, lines }: what the chat says about it when the swing is over
local function sayLater(player, later)
    if #later.items == 0 and #later.lines == 0 then
        return
    end

    player:timer(config.textDelay, function(playerArg)
        local text = zones[playerArg:getZoneID()].text
        for _, itemId in ipairs(later.items) do
            playerArg:messageSpecial(text.ITEM_OBTAINED, itemId)
        end

        for _, line in ipairs(later.lines) do
            playerArg:printToPlayer(line, channel)
        end
    end)
end

local function give(player, itemId, later)
    if
        player:getFreeSlotsCount() > 0 and
        player:addItem({ id = itemId, quantity = 1, silent = true })
    then
        table.insert(later.items, itemId)
    end
end

local function addDrop(mine, weight, itemId, isUnlock)
    table.insert(mine.drops, { weight, itemId })

    if mine.dailyCap[itemId] or utils.contains(itemId, mine.depletion.pool) then
        return
    end

    if data.perDay[itemId] then
        mine.dailyCap[itemId] = data.perDay[itemId]
    elseif
        isUnlock and
        utils.contains(itemId, data.perVisit.pool) and
        mine.depletion.max == data.perVisit.max -- a pool shares one count, so one of another size is left alone
    then
        table.insert(mine.depletion.pool, itemId)
    end
end

-- The area's table for this character and this one swing: the unlocks joined in with their limits, and the rolls already made.
-- The limits count in the original's own variables.
local function tableFor(zoneInfo, rule, value, isFound, isBroken)
    local mine =
    {
        obtainRate = isFound and config.always or 0,
        breakRate  = isBroken and config.always or 0,
        points     = zoneInfo.points,
        drops      = {},
        dailyCap   = {},
        depletion  = { max = data.perVisit.max, pool = {} },
    }

    for itemId, limit in pairs(zoneInfo.dailyCap or {}) do
        mine.dailyCap[itemId] = limit
    end

    if zoneInfo.depletion then
        mine.depletion.max = zoneInfo.depletion.max
        for _, itemId in ipairs(zoneInfo.depletion.pool) do
            table.insert(mine.depletion.pool, itemId)
        end
    end

    for _, drop in ipairs(zoneInfo.drops) do
        addDrop(mine, drop[1], drop[2], false)
    end

    for _, unlock in ipairs(rule.unlocks) do
        if value >= unlock[1] * 10 then
            addDrop(mine, unlock[2], unlock[3], true)
        end
    end

    return mine
end

-- One more pick from the same table, without its rare items and the day's rock
local function pickSecond(mine)
    local sum   = 0
    local plain = {}
    for _, drop in ipairs(mine.drops) do
        if
            drop[2] ~= xi.item.RED_ROCK and
            not mine.dailyCap[drop[2]] and
            not utils.contains(drop[2], mine.depletion.pool)
        then
            sum = sum + drop[1]
            table.insert(plain, drop)
        end
    end

    local roll = math.randomInt(1, sum)
    for _, drop in ipairs(plain) do
        roll = roll - drop[1]
        if roll <= 0 then
            return drop[2]
        end
    end
end

-- How often gear brings a second item, and what it takes off the breaking chance
local function gearHelp(player, helmType)
    local field  = player:getMod(gearMods[helmType][1])
    local worker = player:getMod(gearMods[helmType][2])
    if worker >= config.fullSet then
        return 100, 100
    end

    local pieces = field + worker * 2
    return pieces * config.secondItem, pieces * config.lessBreaking
end

local function checkMaster(player, later)
    if player:getCharVar(masterVar) > 0 then
        return
    end

    for _, skill in ipairs(data.skills) do
        if player:getCharVar(skill.var) < config.maxSkill then
            return
        end
    end

    player:setCharVar(masterVar, 1)
    player:printToArea(string.format('%s has reached 100 in Mining, Logging, Harvesting and Excavation!', player:getName()), xi.msg.channel.SYSTEM_3, xi.msg.area.SYSTEM, '', false)
    table.insert(later.lines, 'You are a master gatherer. Pickett in Lower Jeuno has something for you.')
end

local function raiseSkill(player, helmType, rule, later)
    local skill         = data.skills[helmType]
    local need, ceiling = rangeOf(rule)
    local before        = player:getCharVar(skill.var)
    local chance        = before < need + config.fullSpeed and config.gainChance or config.gainChance / 2

    if before >= ceiling or math.randomFloat(0, 100) >= chance then
        return
    end

    -- HELM_SKILL_RATE scales the amount. A part of a tenth is settled by chance.
    local gain  = math.randomInt(1, 4) * rateOf(player, 'HELM_SKILL_RATE')
    local whole = math.floor(gain)
    if math.randomFloat(0, 1) < gain - whole then
        whole = whole + 1
    end

    local after = math.min(ceiling, before + whole)
    if after == before then
        return
    end

    player:setCharVar(skill.var, after)
    table.insert(later.lines, string.format('Your %s skill rises %.1f points, to %.1f.', skill.name, (after - before) / 10, after / 10))

    for _, unlock in ipairs(rule.unlocks) do
        if before < unlock[1] * 10 and after >= unlock[1] * 10 then
            table.insert(later.lines, string.format('You can now find this in %s: %s.', rule.name, itemName(unlock[3])))
        end
    end

    local opened = {}
    for _, other in pairs(data.zones[helmType]) do
        if before < other.need * 10 and after >= other.need * 10 then
            table.insert(opened, other.name)
        end
    end

    if #opened > 0 then
        table.sort(opened)
        table.insert(later.lines, string.format('%s is now open to you in: %s.', skill.name, table.concat(opened, ', ')))
    end

    if after == ceiling and ceiling < config.maxSkill then
        table.insert(later.lines, string.format('%s has nothing more to teach you about %s.', rule.name, string.lower(skill.name)))
    end

    if after == config.maxSkill then
        checkMaster(player, later)
    end
end

-- 5 HELM points at need 0, up to 25 at need 80. An unlocked item earns double, and so does the day's rock where rocks unlock.
local function earnPoints(player, rule, itemId, later)
    local earned = 5 + math.floor(rule.need / 4)
    local found  = dayRocks[itemId] and xi.item.RED_ROCK or itemId
    for _, unlock in ipairs(rule.unlocks) do
        if unlock[3] == found then
            earned = earned * 2
            break
        end
    end

    if player:getCharVar(xi.helmSkills.POINTS) == 0 then
        table.insert(later.lines, 'Finds earn HELM points. Pickett in Lower Jeuno trades them for gathering gear and looks. !helm shows yours.')
    end

    player:incrementCharVar(xi.helmSkills.POINTS, earned)
end

-----------------------------------
-- A swing
-----------------------------------
-- The original tells what came of a swing only here: the item, or 0
local outcome = nil

m:addOverride('xi.helm.result', function(player, helmType, broke, itemID)
    super(player, helmType, broke, itemID)

    outcome = itemID
end)

-- true when a swing was made. The original returns nothing, and so does this for a character on the era's rules.
m:addOverride('xi.helm.onTrade', function(player, npc, trade, helmType, csid, func)
    local info = xi.helm.dataTable[helmType]
    local rule = xi.helmSkills.ruleFor(player, helmType)
    if
        not rule or
        not trade:hasItemQty(info.tool, 1) or
        trade:getItemCount() ~= 1
    then
        return super(player, npc, trade, helmType, csid, func)
    end

    local skill         = data.skills[helmType]
    local value         = player:getCharVar(skill.var)
    local need, ceiling = rangeOf(rule)
    if value < need then
        player:printToPlayer(string.format('You need %s %d to gather in %s. Yours is %.1f.', skill.name, rule.need, rule.name, value / 10), channel)
        return
    end

    if workAt(player, npc).back then
        player:printToPlayer('This point has nothing more for you right now. Try another one.', channel)
        return
    end

    local zoneId               = player:getZoneID()
    local zoneInfo             = info.zone[zoneId]
    local relocateRate         = info.relocateRate
    local second, lessBreaking = gearHelp(player, helmType)
    local progress             = math.min(1, (value - need) / (ceiling - need))
    local isFound              = math.randomFloat(0, 100) < config.findLow + (config.findHigh - config.findLow) * progress
    local isBroken             = not isFound and math.randomFloat(0, 100) < zoneInfo.breakRate - lessBreaking
    local mine                 = tableFor(zoneInfo, rule, value, isFound, isBroken)

    -- The original does the swing, with the emote, the scene, the bag and the quests. For this one trade the area's table is
    -- this character's, and the point stays where it is: usePoint moves it.
    xi.helm.onZoneIn(player) -- a new day's limits: the original asks only on the way into Mount Zhayolm
    outcome           = nil
    info.zone[zoneId] = mine
    info.relocateRate = 0

    local isOk, err = pcall(super, player, npc, trade, helmType, csid, func)

    info.zone[zoneId] = zoneInfo
    info.relocateRate = relocateRate

    if not isOk then
        error(err, 0)
    end

    -- Too soon after the last swing, or a quest took the find
    if not outcome then
        return
    end

    local later = { items = {}, lines = {} }

    -- Our own points have no scene that tells the result.
    if not csid then
        if outcome > 0 then
            table.insert(later.items, outcome)
        elseif isFound then
            table.insert(later.lines, 'You find something, but you cannot carry any more.')
        elseif isBroken then
            table.insert(later.lines, string.format('You find nothing, and your %s breaks.', itemName(info.tool)))
        else
            table.insert(later.lines, 'You find nothing.')
        end
    end

    if outcome > 0 then
        if math.randomFloat(0, 100) < second then
            give(player, pickSecond(mine), later)
        end

        local clusterChance = config.clusterChance * rateOf(player, 'HELM_CLUSTER_RATE')
        for _, clusterId in ipairs(skill.clusters) do
            if math.randomFloat(0, 100) < clusterChance then
                give(player, clusterId, later)
            end
        end

        raiseSkill(player, helmType, rule, later)
        earnPoints(player, rule, outcome, later)
        usePoint(player, npc, helmType, later)
    end

    sayLater(player, later)

    return true
end)

m:addOverride('xi.helm.onTrigger', function(player, helmType)
    super(player, helmType)

    local rule = xi.helmSkills.ruleFor(player, helmType)
    if rule then
        xi.helmSkills.tellNeed(player, helmType, rule)
    end
end)

-----------------------------------
-- The head start
-----------------------------------
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if
        zoning or
        not xi.helmSkills.isFor(player) or
        player:getCharVar(startVar) > 0
    then
        return result
    end

    local level = 1
    for jobId = xi.job.WAR, xi.job.RUN do
        level = math.max(level, player:getJobLevel(jobId))
    end

    -- Level 75 starts at 60: every area it could gather in before stays open but Ifrit's Cauldron.
    local start = math.floor(level * 0.8)
    player:setCharVar(startVar, 1)

    for _, skill in ipairs(data.skills) do
        if player:getCharVar(skill.var) < start * 10 then
            player:setCharVar(skill.var, start * 10)
        end
    end

    if start > 0 then
        player:printToPlayer(string.format('Gathering has skills now. Your level gives you a head start: Mining, Logging, Harvesting and Excavation at %d. !helm shows where to go.', start), channel)
    end

    return result
end)

-----------------------------------
-- !helm
-----------------------------------
-- The names of a skill's areas that pass a test, in order
local function areaNames(helmType, isWanted)
    local names = {}
    for _, rule in pairs(data.zones[helmType]) do
        if isWanted(rule) then
            table.insert(names, rule.name)
        end
    end

    table.sort(names)

    return names
end

local function tellSkill(player, helmType)
    local skill    = data.skills[helmType]
    local value    = player:getCharVar(skill.var)
    local teachers = areaNames(helmType, function(rule)
        local need, ceiling = rangeOf(rule)
        return value >= need and value < ceiling
    end)

    local nextNeed = nil
    for _, rule in pairs(data.zones[helmType]) do
        if value < rule.need * 10 and (not nextNeed or rule.need < nextNeed) then
            nextNeed = rule.need
        end
    end

    if #teachers == 0 then
        player:printToPlayer(string.format('%s %.1f. No area can teach you more.', skill.name, value / 10), channel)
    else
        player:printToPlayer(string.format('%s %.1f. It can rise in: %s.%s', skill.name, value / 10, table.concat(teachers, ', '),
            nextNeed and string.format(' More areas open at %d.', nextNeed) or ''), channel)
    end
end

local function tellAreas(player, helmType)
    local skill = data.skills[helmType]
    local value = player:getCharVar(skill.var)
    for need = 0, 80, 20 do
        local names = areaNames(helmType, function(rule)
            return rule.need == need
        end)

        player:printToPlayer(string.format('%s %d%s: %s.', skill.name, need, value < need * 10 and ' (closed to you)' or '', table.concat(names, ', ')), channel)
    end
end

local function tellHere(player, helmType)
    local rule = xi.helmSkills.ruleFor(player, helmType)
    if not rule then
        return
    end

    local lines = {}
    for _, unlock in ipairs(rule.unlocks) do
        table.insert(lines, string.format('%d %s', unlock[1], itemName(unlock[3])))
    end

    player:printToPlayer(string.format('%s here asks for %d and unlocks: %s.', data.skills[helmType].name, rule.need, table.concat(lines, ', ')), channel)
end

local function skillNamed(name)
    for helmType, skill in ipairs(data.skills) do
        if string.lower(skill.name) == string.lower(name or '') then
            return helmType, skill
        end
    end
end

local function setForTesting(player, name, value)
    local _, skill = skillNamed(name)
    if skill then
        local later = { items = {}, lines = {} }
        player:setCharVar(skill.var, utils.clamp(value * 10, 0, config.maxSkill))
        checkMaster(player, later)
        sayLater(player, later)
    elseif name == 'points' then
        player:setCharVar(xi.helmSkills.POINTS, math.max(0, value))
    end
end

local command = {}
command.cmdprops = { permission = 0, parameters = 'ssi' } -- every player

command.onTrigger = function(player, action, name, value)
    if not xi.helmSkills.isOn() then
        player:printToPlayer('HELM skills are off in this world.', channel)
        return
    elseif not xi.helmSkills.isFor(player) then
        player:printToPlayer('This character gathers by the era\'s rules, without HELM skills.', channel)
        return
    end

    local wanted = skillNamed(action)
    if wanted then
        tellAreas(player, wanted)
        return
    end

    if action == 'set' and value and player:getGMLevel() > 0 then
        setForTesting(player, name, value)
    end

    for helmType in ipairs(data.skills) do
        tellSkill(player, helmType)
    end

    player:printToPlayer(string.format('HELM points: %d. Pickett in Lower Jeuno trades them for gathering gear and looks.', player:getCharVar(xi.helmSkills.POINTS)), channel)

    for helmType in ipairs(data.skills) do
        tellHere(player, helmType)
    end
end

xi.module.registerCommand('helm', command)

return m
