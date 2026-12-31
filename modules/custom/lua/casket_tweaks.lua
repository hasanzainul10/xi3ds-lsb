-----------------------------------
-- Casket changes for the solo server.
--   Blue caskets:  hold real everyday items (not temporary items).
--   Brown caskets: hold weapons and armor.
--   Every casket also holds gil, paid out when the casket is opened.
--   One casket in twenty is a golden "super casket" holding one level 1 cosmetic costume piece.
-- Everything else is the game's own: the drop chance (CASKET_DROP_RATE), the blue/brown mix, the lock game,
-- the 3 minute timer and the rule that only your party can open it.
-- The item lists come from casket_loot_custom.lua, which build_casket_loot.py writes from your own database.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/caskets')
-- The loot lists take about 1 MB of Lua memory, so they load when the first
-- casket needs them.
local loot = setmetatable({}, {
    __index = function(proxy, key)
        local lists = require('modules/custom/lua/casket_loot_custom')
        setmetatable(proxy, { __index = lists })
        return lists[key]
    end,
})
-----------------------------------
local m = Module:new('casket_tweaks')

-- Settings you can change ---------------------------------------------------
local SUPER_CHANCE = 0.05                          -- chance that a casket is a super casket (0.05 = 1 in 20 caskets)
local SUPER_MODEL  = 969                           -- the golden chest model

local BLUE_COUNTS  = { 1, 1, 2, 1, 2, 1, 3, 1, 2, 1 }   -- how many items a blue casket holds (one of these is picked at random)
local BROWN_COUNTS = { 1, 1, 2, 1, 1, 2, 1, 3, 1, 1 }   -- the same for brown caskets

-- Gil in a casket = (BASE_GIL + the monster's level x a random number in the range) x GIL_SCALE
-- A level 20 monster's blue casket holds 300-500 gil, a level 50 one 600-1100, a level 75 one 850-1600.
local BASE_GIL  = 100                              -- every casket holds at least this much, however low the level
local BLUE_GIL  = { 10, 20 }
local BROWN_GIL = { 15, 30 }                       -- brown (locked) caskets pay half as much again
local SUPER_GIL = { 30, 60 }
local GIL_SCALE = 1.0                              -- multiplies everything (2.0 = double)

-- (2026-12-23, Hurami: "add some potions in there, 10% of the time an appropriate potion") a potion on top of the rest
local POTION_CHANCE = 0.10                         -- 0.10 = 1 casket in 10
local POTIONS =                                    -- by the monster's level: up to this level, this potion
{
    { 25, xi.item.POTION },
    { 50, xi.item.HI_POTION },
    { 99, xi.item.X_POTION },
}
-----------------------------------------------------------------------------

local ITEM_LOOT_TYPE = 2 -- the game's own "items" chest type (1 = temporary items)
local STATUS_CLOSED  = 1
local STATUS_OPEN    = 2

local function say(player, text)
    local channel = (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0
    for _, member in pairs(player:getAlliance()) do
        if member:getZoneID() == player:getZoneID() then
            member:printToPlayer(text, channel)
        end
    end
end

local function pickWeighted(pool)
    local total = 0
    for _, entry in ipairs(pool) do
        total = total + entry[2]
    end

    local roll = math.randomFloat(0, total)
    for _, entry in ipairs(pool) do
        roll = roll - entry[2]
        if roll <= 0 then
            return entry[1]
        end
    end

    return pool[#pool][1]
end

local function poolFor(tbl, level)
    local band = math.min(75, math.max(5, math.ceil(level / 5) * 5))
    return tbl[band]
end

-- Picks several different items; unused slots stay 0
local function rollItems(pool, counts)
    local wanted = utils.randomEntry(counts)
    local items  = {}
    local seen   = {}

    for _ = 1, wanted do
        for _ = 1, 6 do
            local itemId = pickWeighted(pool)
            if not seen[itemId] then
                seen[itemId] = true
                items[#items + 1] = itemId
                break
            end
        end
    end

    while #items < 4 do
        items[#items + 1] = 0
    end

    return items
end

local function rollGil(level, range)
    return math.max(1, math.floor((BASE_GIL + level * math.randomInt(range[1], range[2])) * GIL_SCALE))
end

-- Fills the casket with ready-made items using the game's own variables, so its normal open/take logic does the rest
local function fillChest(npc, items, gil)
    npc:setLocalVar('[caskets]LOOT_TYPE', ITEM_LOOT_TYPE)
    for slot = 1, 4 do
        npc:setLocalVar('[caskets]ITEM' .. slot, items[slot] or 0)
    end

    npc:setLocalVar('[caskets]ITEMS_SET', 1)
    npc:setLocalVar('[caskets]GIL', gil)
end

-- Potions: rolled when a casket appears, handed to whoever opens it (extra_caskets.lua uses the same two)
xi.caskets.rollPotion = function(level)
    if math.randomFloat(0, 1) >= POTION_CHANCE then
        return 0
    end

    for _, tier in ipairs(POTIONS) do
        if level <= tier[1] then
            return tier[2]
        end
    end

    return POTIONS[#POTIONS][2]
end

xi.caskets.givePotion = function(player, npc, itemId)
    if itemId == nil or itemId == 0 then
        return
    end

    -- (2026-12-26) to the opener's XITrove, when their Auto-store drops takes it
    if xi.caskets.storeLoot(player, itemId, 1) then
        player:messageSpecial(zones[player:getZoneID()].text.ITEM_OBTAINED, itemId)
        return
    end

    -- into the bag of whoever opened it; with a full bag it goes to the treasure pool, so it is never lost
    if player:getFreeSlotsCount() == 0 or not npcUtil.giveItem(player, itemId) then
        player:addTreasure(itemId, npc)
    end
end

-- (2026-11-23) a Randomized character's casket holds random items of the area instead (custom/late/hardcore.lua)
local function randomized(player, items)
    if xi.hardcore and type(xi.hardcore.randomCasket) == 'function' then
        local ok, swapped = pcall(xi.hardcore.randomCasket, player, items)
        if ok and type(swapped) == 'table' then
            return swapped
        end
    end

    return items
end

-- (2026-12-01, Hasuko: "Golden caskets dropping dupe items") a super casket's costume piece is one you don't own yet
-- (Rare: you couldn't take a second one). nil when you own them all: then it is an ordinary casket.
-- (2026-12-14, Jaymz: a golden casket held an Aldo Unity shirt he already had in Wardrobe 8, and opening it gave him
-- nothing) the piece was picked against whoever landed the killing blow, which can be a squadmate, so it is now picked
-- against every real player in the killer's party, and checked again against whoever opens the casket.
local isCosmetic = {}
for _, itemId in ipairs(loot.cosmetics) do
    isCosmetic[itemId] = true
end

local function owns(player, itemId)
    local ok, has = pcall(function() return player:hasItem(itemId) end)
    return ok and has
end

local function isBot(entity)
    return type(BotIsBot) == 'function' and BotIsBot(entity:getID()) and true or false
end

-- The real players who can open the killer's casket; the killer alone in a group of bots
local function openersOf(killer)
    local people = {}
    local ok, alliance = pcall(function() return killer:getAlliance() end)
    for _, member in pairs(ok and alliance or {}) do
        if member:getObjType() == xi.objType.PC and not isBot(member) then
            people[#people + 1] = member
        end
    end

    if #people == 0 then
        people[1] = killer
    end

    return people
end

local function newCosmeticFor(players)
    local fresh = {}
    for _, itemId in ipairs(loot.cosmetics) do
        local ownedBy = false
        for _, player in ipairs(players) do
            if owns(player, itemId) then
                ownedBy = true
                break
            end
        end

        if not ownedBy then
            fresh[#fresh + 1] = itemId
        end
    end

    return #fresh > 0 and utils.randomEntry(fresh) or nil
end

-- Swaps a costume piece the opener already owns for one they don't, or empties the slot when they own them all
local function checkCosmeticFor(player, npc)
    local query  = '[caskets]ITEM1'
    local itemId = npc:getLocalVar(query)
    if itemId == 0 or not isCosmetic[itemId] or not owns(player, itemId) then
        return
    end

    local channel = (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0
    local swapped = newCosmeticFor({ player })
    npc:setLocalVar(query, swapped or 0)
    if not swapped then
        player:printToPlayer('You already own every costume piece, so this casket holds only gil.', channel)
    end
end

-- (2026-12-21) the launcher's RULES > Comforts "Blue caskets hold everyday items" (main.BLUE_CASKET_ITEMS, off = the era)
local function blueEveryday()
    local main = xi.settings and xi.settings.main
    return main ~= nil and (tonumber(main.BLUE_CASKET_ITEMS) or 0) == 1
end

local function tweakNewCaskets(player, zone, since)
    for _, npc in ipairs(zone:queryEntitiesByName('Treasure_Casket')) do
        if
            npc:getLocalVar('[caskets]SPAWNSTATUS') == STATUS_CLOSED and
            npc:getLocalVar('[caskets]SPAWNTIME') >= since and
            npc:getLocalVar('[caskets]TWEAKED') == 0
        then
            npc:setLocalVar('[caskets]TWEAKED', 1)

            local level  = npc:getLocalVar('[caskets]MOBLVL')
            npc:setLocalVar('[caskets]POTION', xi.caskets.rollPotion(level))
            local locked = npc:getLocalVar('[caskets]LOCKED') == 1

            local cosmetic = #loot.cosmetics > 0 and math.randomFloat(0, 1) < SUPER_CHANCE and newCosmeticFor(openersOf(player))
            if cosmetic then
                npc:setModelId(SUPER_MODEL)
                npc:setLocalVar('[caskets]LOCKED', 0)
                npc:setLocalVar('[caskets]SUPER', 1)
                fillChest(npc, { cosmetic, 0, 0, 0 }, rollGil(level, SUPER_GIL))
                say(player, '...and it is a golden super casket!')
            elseif locked then
                -- (2026-11-29, Hasuko; the user: "brown chests should be giving gear") a brown casket keeps its weapons
                -- and armour for a Randomized character too: they are already a random pick at the monster's level.
                -- Only blue caskets swap their items for the area's (randomized() below).
                fillChest(npc, rollItems(poolFor(loot.brown, level), BROWN_COUNTS), rollGil(level, BROWN_GIL))
            elseif blueEveryday() then
                fillChest(npc, randomized(player, rollItems(poolFor(loot.blue, level), BLUE_COUNTS)), rollGil(level, BLUE_GIL))
            else
                -- (2026-12-21, Xombie; Hurami: yes) "Blue caskets hold everyday items" off = the era: the game's own
                -- temporary items of the area stay in it; only the gil is added
                npc:setLocalVar('[caskets]GIL', rollGil(level, BLUE_GIL))
            end
        end
    end
end

-- A monster has been killed: let the game decide whether a casket appears, then fill whatever appeared
m:addOverride('xi.caskets.spawnCasket', function(player, mob, x, y, z, r)
    local since = GetSystemTime()
    super(player, mob, x, y, z, r)
    tweakNewCaskets(player, mob:getZone(), since)
end)

-- Before a casket's items are shown or handed over: a golden casket's costume piece is one the opener doesn't own
xi.caskets.checkContents = function(player, npc)
    if npc:getLocalVar('[caskets]SUPER') == 1 and player:getLeaderID() == npc:getLocalVar('[caskets]PARTYID') then
        checkCosmeticFor(player, npc)
    end
end

-- The gil and the potion, paid once, when the casket is open (late/casket_take_all.lua calls it too)
xi.caskets.payExtras = function(player, npc)
    if
        npc:getLocalVar('[caskets]SPAWNSTATUS') == STATUS_OPEN and
        npc:getLocalVar('[caskets]GIL_PAID') == 0 and
        player:getLeaderID() == npc:getLocalVar('[caskets]PARTYID')
    then
        local gil = npc:getLocalVar('[caskets]GIL')
        npc:setLocalVar('[caskets]GIL_PAID', 1)

        if gil > 0 then
            player:addGil(gil)
            local channel = (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0
            player:printToPlayer(string.format('You find %d gil inside.', gil), channel)
        end

        xi.caskets.givePotion(player, npc, npc:getLocalVar('[caskets]POTION'))
    end
end

-- The casket was touched: after the game has handled it, pay out the gil the first time it is open
m:addOverride('xi.caskets.onTrigger', function(player, npc)
    xi.caskets.checkContents(player, npc)
    super(player, npc)
    xi.caskets.payExtras(player, npc)
end)

return m
