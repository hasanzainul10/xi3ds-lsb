-----------------------------------
-- XI: Forever Offline: Pankration, phase 1 (2026-12-12). From a soul plate to an Official Soul Reflector.
-- Retail (Allakhazam, Pankration): a Soul Reflector Manager (Abhrem and one per cage) takes a soul plate and an ice
-- crystal and gives a soul reflector "if the plate is one that contains the image of a summonable monster"; an
-- official soul screener (Kadjayhal and one per cage) inspects a reflector and, if it passes, makes it official; a
-- forger shows the monster's data and renames it when you trade it an official reflector.
-- The plate's level sets the monster's starting level (plate level is the captured monster's level / 10, BG Wiki,
-- Feral Skills Guide by Shoya, marked unverified there), and a monster's innate skill often matches the plate's skill.
-- Not retail yet: the managers, screeners and forgers speak in chat lines, not their retail scenes and menus, because
-- the Pit's event IDs and menus are not decoded (see modules/pankration/EVENTS.md). !pitevent maps them in game.
-- Which NPCs forge is a guess: the four with Hume names, one per cage (no source names them).
-- Phase 4: a screener also teaches a soul plate's feral skill to the official reflector traded with it, and the
-- forger's readout lists the skills (pankration_skills.lua).
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('pankration_reflectors')

xi = xi or {}
xi.pankration = xi.pankration or {}

-- Soul Reflector Managers, official soul screeners and forgers, one of each per cage (Annihilation, Bloodlust,
-- Carnage, Diablo).
xi.pankration.managers  = { 'Abhrem', 'Idjham', 'Biwhal', 'Whashai' }
xi.pankration.screeners = { 'Kadjayhal', 'Ghalizham', 'Wharoub', 'Zhashdi' }
xi.pankration.forgers   = { 'Bebo_Jhatabia', 'Masya_Rhaliduva', 'Saco_Alyahka', 'Vyki_Parabuji' }

-- How close to a forger !pitname works, in yalms.
xi.pankration.FORGER_DISTANCE = 6

-- Names 0-31 are the English ones; 32-63 are the French and German names.
xi.pankration.ENGLISH_NAMES = 31

-- The highest raw temperament and aggressiveness (4 bits each).
xi.pankration.MAX_TEMPER = 15

-- Feral skill slots 1-5 are equipped, 6 is the innate skill and 7 the extra slot (pankration_skills.lua).
xi.pankration.FERAL_SLOTS  = 7
xi.pankration.INNATE_SLOT  = 6

-- A plate's level is the captured monster's level divided by this.
xi.pankration.PLATE_LEVEL_DIVISOR = 10

-- Trade windows hold this many slots.
xi.pankration.TRADE_SLOTS = 8

-- !pitevent: the next talk to a Pit NPC starts this event instead, and its menu answers are printed.
xi.pankration.probes = xi.pankration.probes or {}

-- These NPCs have no core script, so the tables the map server looks in are made here.
xi.zones = xi.zones or {}
xi.zones.The_Colosseum = xi.zones.The_Colosseum or {}
xi.zones.The_Colosseum.npcs = xi.zones.The_Colosseum.npcs or {}

for _, group in ipairs({ xi.pankration.managers, xi.pankration.screeners, xi.pankration.forgers }) do
    for _, name in ipairs(group) do
        xi.zones.The_Colosseum.npcs[name] = xi.zones.The_Colosseum.npcs[name] or {}
    end
end

local function say(player, npc, text)
    player:printToPlayer(text, xi.msg.channel.SAY, npc:getPacketName())
end

local function enumName(enumTable, value)
    for key, entry in pairs(enumTable) do
        if entry == value then
            local words = string.lower(string.gsub(key, '_', ' '))

            return (string.gsub(words, '(%a)(%w*)', function(first, rest)
                return string.format('%s%s', string.upper(first), rest)
            end))
        end
    end

    return string.format('#%d', value)
end

local function nameValue(enumTable, word)
    local value = enumTable[string.upper(word or '')]
    if not value or value > xi.pankration.ENGLISH_NAMES then
        return nil
    end

    return value
end

-- The first traded slot that holds this item, or nil.
local function tradedSlot(trade, itemId)
    for slot = 0, xi.pankration.TRADE_SLOTS - 1 do
        if trade:getItemId(slot) == itemId then
            return slot
        end
    end

    return nil
end

-- A probe armed by !pitevent starts its event and returns true.
local function startProbe(player)
    local probe = xi.pankration.probes[player:getID()]
    if not probe or probe.started then
        return false
    end

    probe.started = true
    player:printToPlayer(string.format('[Pit probe] Starting event %d.', probe.csid), xi.msg.channel.SYSTEM_3)
    player:startEvent(probe.csid, probe.params)

    return true
end

local function reportProbe(player, csid, option, step)
    local probe = xi.pankration.probes[player:getID()]
    if not probe or probe.csid ~= csid then
        return
    end

    player:printToPlayer(string.format('[Pit probe] Event %d %s: option %d.', csid, step, option), xi.msg.channel.SYSTEM_3)

    if step == 'finish' then
        xi.pankration.probes[player:getID()] = nil
    end
end

-- The match module's officers (pankration_match.lua) use these too.
xi.pankration.enumName    = enumName
xi.pankration.startProbe  = startProbe
xi.pankration.reportProbe = reportProbe

local function addProbeEvents(name)
    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onEventUpdate', name), function(player, csid, option, npc)
        reportProbe(player, csid, option, 'update')
    end)

    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onEventFinish', name), function(player, csid, option, npc)
        reportProbe(player, csid, option, 'finish')
    end)
end

-----------------------------------
-- Soul Reflector Managers: a soul plate and an ice crystal into a Soul Reflector
-----------------------------------
xi.pankration.makeReflector = function(plateData)
    local level = math.max(1, math.floor((plateData.level or 0) / xi.pankration.PLATE_LEVEL_DIVISOR))
    local skills = {}

    for slot = 1, xi.pankration.FERAL_SLOTS do
        skills[slot] = { skillId = 0, level = 0 }
    end

    if (plateData.feralSkill or 0) > 0 then
        skills[xi.pankration.INNATE_SLOT] = { skillId = plateData.feralSkill, level = level }
    end

    return
    {
        nameFirst      = math.randomInt(0, xi.pankration.ENGLISH_NAMES),
        nameLast       = math.randomInt(0, xi.pankration.ENGLISH_NAMES),
        poolId         = plateData.poolId,
        exp            = 0,
        discipline     = 0,
        temperament    = math.randomInt(0, xi.pankration.MAX_TEMPER),
        aggressiveness = math.randomInt(0, xi.pankration.MAX_TEMPER),
        level          = level,
        feralSkills    = skills,
    }
end

local function managerTrade(player, npc, trade)
    local plateSlot = tradedSlot(trade, xi.item.SOUL_PLATE)
    if
        not plateSlot or
        trade:getItemCount() ~= 2 or
        not trade:hasItemQty(xi.item.ICE_CRYSTAL, 1)
    then
        say(player, npc, 'One soul plate and one ice crystal, please. Nothing more, nothing less.')
        return
    end

    local plateData = trade:getItem(plateSlot):getExData()
    if
        (plateData.poolId or 0) == 0 or
        xi.pankration.prohibitedFamilies[plateData.familyId]
    then
        say(player, npc, 'The image on this plate is not one the Pit can summon. I cannot forge a reflector from it.')
        return
    end

    if player:getFreeSlotsCount() == 0 then
        say(player, npc, 'Your bags are full. Make room before I hand you a reflector.')
        return
    end

    local reflector = player:addItem({ id = xi.item.SOUL_REFLECTOR, silent = true })
    if not reflector then
        say(player, npc, 'Your bags are full. Make room before I hand you a reflector.')
        return
    end

    reflector:setExData(xi.pankration.makeReflector(plateData))
    player:tradeComplete()
    player:messageSpecial(zones[xi.zone.THE_COLOSSEUM].text.ITEM_OBTAINED, xi.item.SOUL_REFLECTOR)
    say(player, npc, 'Done. Take it to an official soul screener before you enter it in the Pit.')
end

for _, name in ipairs(xi.pankration.managers) do
    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrigger', name), function(player, npc)
        if startProbe(player) then
            return
        end

        say(player, npc, 'Bring me a soul plate and an ice crystal, and I will forge you a soul reflector.')
    end)

    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrade', name), managerTrade)
    addProbeEvents(name)
end

-----------------------------------
-- Official soul screeners: a Soul Reflector into an Official Soul Reflector
-----------------------------------
local function screenerTrade(player, npc, trade)
    -- A soul plate with the official reflector teaches the plate's feral skill (pankration_skills.lua).
    local plateSlot    = tradedSlot(trade, xi.item.SOUL_PLATE)
    local officialSlot = tradedSlot(trade, xi.item.OFFICIAL_SOUL_REFLECTOR)
    if plateSlot and officialSlot and trade:getItemCount() == 2 then
        xi.pankration.teachSkill(player, npc, trade, plateSlot, officialSlot)
        return
    end

    local slot = tradedSlot(trade, xi.item.SOUL_REFLECTOR)
    if not slot or trade:getItemCount() ~= 1 then
        say(player, npc, 'Hand me a single soul reflector to inspect, or a soul plate with your official reflector to teach its skill.')
        return
    end

    local data = trade:getItem(slot):getExData()
    if (data.poolId or 0) == 0 then
        say(player, npc, 'This reflector holds no monster. It fails inspection.')
        return
    end

    if player:hasItem(xi.item.OFFICIAL_SOUL_REFLECTOR) then
        say(player, npc, 'You already carry an official soul reflector. You may only hold one.')
        return
    end

    player:tradeComplete()

    -- The traded reflector's slot is free now, so this only fails if something else went wrong: then the plain
    -- reflector comes back with its monster.
    local official = player:addItem({ id = xi.item.OFFICIAL_SOUL_REFLECTOR, silent = true })
    if not official then
        local returned = player:addItem({ id = xi.item.SOUL_REFLECTOR, silent = true })
        if returned then
            returned:setExData(data)
        end

        say(player, npc, 'Something went wrong. Here is your reflector back.')
        return
    end

    official:setExData(data)
    -- The special ladder's fresh catch weeks look at when (pankration_special.lua).
    if xi.pankration.weekOf then
        player:setCharVar(xi.pankration.vars.OFFICIAL_WEEK, xi.pankration.weekOf(os.time()) + 1)
    end

    player:messageSpecial(zones[xi.zone.THE_COLOSSEUM].text.ITEM_OBTAINED, xi.item.OFFICIAL_SOUL_REFLECTOR)
    say(player, npc, 'It passes every test. This reflector is now official.')
end

for _, name in ipairs(xi.pankration.screeners) do
    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrigger', name), function(player, npc)
        if startProbe(player) then
            return
        end

        say(player, npc, string.format('Only official soul reflectors may enter the Pit. Hand me a soul reflector and I will inspect it. Hand me a soul plate with your official reflector, and for %d jetton your monster learns the plate\'s skill.', xi.pankration.TEACH_JETTONS))
    end)

    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrade', name), screenerTrade)
    addProbeEvents(name)
end

-----------------------------------
-- Forgers: view an official reflector's monster, rename it with !pitname
-----------------------------------
xi.pankration.describeReflector = function(data)
    local lines =
    {
        string.format('%s %s, level %d (monster pool %d).',
            enumName(xi.pankration.firstName, data.nameFirst),
            enumName(xi.pankration.secondName, data.nameLast),
            data.level,
            data.poolId),
        string.format('Discipline: %s. Temperament: %s. Aggressiveness: %s.',
            enumName(xi.pankration.discipline, math.floor(data.discipline / 16)),
            enumName(xi.pankration.temperament, math.floor(data.temperament / 2)),
            enumName(xi.pankration.aggressiveness, math.floor(data.aggressiveness / 2))),
    }

    return lines
end

local function forgerTrade(player, npc, trade)
    local slot = tradedSlot(trade, xi.item.OFFICIAL_SOUL_REFLECTOR)
    if not slot or trade:getItemCount() ~= 1 then
        say(player, npc, 'Show me your official soul reflector and I will read your monster for you.')
        return
    end

    local data = trade:getItem(slot):getExData()
    for _, line in ipairs(xi.pankration.describeReflector(data)) do
        say(player, npc, line)
    end

    for _, line in ipairs(xi.pankration.skillLines(player, data)) do
        say(player, npc, line)
    end

    player:printToPlayer('To rename it: !pitname <first> <last> by a forger. !pitname list shows the names.', xi.msg.channel.SYSTEM_3)
end

for _, name in ipairs(xi.pankration.forgers) do
    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrigger', name), function(player, npc)
        if startProbe(player) then
            return
        end

        say(player, npc, 'Trade me your official soul reflector to see your monster, or to give it a new name.')
    end)

    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrade', name), forgerTrade)
    addProbeEvents(name)
end

local function nameList(enumTable)
    local names = {}
    for key, value in pairs(enumTable) do
        if value <= xi.pankration.ENGLISH_NAMES then
            names[value + 1] = string.lower(key)
        end
    end

    return table.concat(names, ' ')
end

-----------------------------------
-- !pitname <first> <last> | list
-----------------------------------
local pitnameCommand = {}
pitnameCommand.cmdprops = { permission = 0, parameters = 'ss' }

pitnameCommand.onTrigger = function(player, firstArg, lastArg)
    if string.lower(firstArg or '') == 'list' then
        player:printToPlayer(string.format('First names: %s', nameList(xi.pankration.firstName)), xi.msg.channel.SYSTEM_3)
        player:printToPlayer(string.format('Last names: %s', nameList(xi.pankration.secondName)), xi.msg.channel.SYSTEM_3)
        return
    end

    local first = nameValue(xi.pankration.firstName, firstArg)
    local last  = nameValue(xi.pankration.secondName, lastArg)
    if not first or not last then
        player:printToPlayer('Usage: !pitname <first> <last>, for example !pitname bloody beast. !pitname list shows the names.', xi.msg.channel.SYSTEM_3)
        return
    end

    local nearForger = false
    if player:getZoneID() == xi.zone.THE_COLOSSEUM then
        for _, name in ipairs(xi.pankration.forgers) do
            local forger = player:getZone():queryEntitiesByName(name)[1]
            if forger and player:checkDistance(forger) <= xi.pankration.FORGER_DISTANCE then
                nearForger = true
            end
        end
    end

    if not nearForger then
        player:printToPlayer('Stand by a reflector forger in The Colosseum to rename your monster.', xi.msg.channel.SYSTEM_3)
        return
    end

    local official = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    if not official then
        player:printToPlayer('You have no official soul reflector with you.', xi.msg.channel.SYSTEM_3)
        return
    end

    official:setExData({ nameFirst = first, nameLast = last })
    player:printToPlayer(string.format('Your monster is now %s %s.', enumName(xi.pankration.firstName, first), enumName(xi.pankration.secondName, last)), xi.msg.channel.SYSTEM_3)
end

xi.module.registerCommand('pitname', pitnameCommand)

-----------------------------------
-- !pitevent <event id> [p0,p1,...,p7] | off
-- Talk to a Pit manager, screener or forger next to see that event, then each menu answer is printed.
-----------------------------------
local pitEventCommand = {}
pitEventCommand.cmdprops = { permission = 0, parameters = 'ss' }

pitEventCommand.onTrigger = function(player, csidArg, paramsArg)
    if string.lower(csidArg or '') == 'off' then
        xi.pankration.probes[player:getID()] = nil
        player:printToPlayer('[Pit probe] Off.', xi.msg.channel.SYSTEM_3)
        return
    end

    local csid = tonumber(csidArg or '')
    if not csid or csid ~= math.floor(csid) or csid < 0 or csid > 65535 then
        player:printToPlayer('Usage: !pitevent <event id> [p0,p1,...,p7], then talk to a Pit manager, screener or forger. !pitevent off cancels.', xi.msg.channel.SYSTEM_3)
        return
    end

    local params = {}
    local index  = 0
    for value in string.gmatch(paramsArg or '', '[^,]+') do
        local number = tonumber(value)
        if not number or index > 7 then
            player:printToPlayer('Parameters are up to 8 whole numbers, separated by commas.', xi.msg.channel.SYSTEM_3)
            return
        end

        params[index] = number
        index = index + 1
    end

    xi.pankration.probes[player:getID()] = { csid = csid, params = params }
    player:printToPlayer(string.format('[Pit probe] Event %d is ready: talk to a Pit manager, screener or forger.', csid), xi.msg.channel.SYSTEM_3)
end

xi.module.registerCommand('pitevent', pitEventCommand)

return m
