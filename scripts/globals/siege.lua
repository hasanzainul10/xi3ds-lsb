-----------------------------------
-- Besieged, for a server with one player (or a few)
-- See modules/besieged/README.md. LSB has the scenes, the 397 monsters and allies without places, and empty functions for them.
-- Sources: BG-Wiki, wiki.ffo.jp, wikiwiki.jp/ffxi, the 2007 Besieged wiki on atwiki.jp, the version updates of 2025, and the client.
-- What stands under "FOR ONE PLAYER" and "GUESSES" isn't retail.
-- Adapted from Ranyxia's solo Besieged.
-----------------------------------
require('scripts/globals/besieged')
require('scripts/globals/npc_util')
require('scripts/globals/candescence')
require('scripts/globals/siege_prisoners')
require('scripts/mixins/job_special')
-----------------------------------
xi = xi or {}
xi.siege = xi.siege or {}

local stronghold = xi.besieged.stronghold
local city       = xi.zone.AL_ZAHBI
local prisoners  = xi.siege.prisoners
local get        = xi.siege.get
local set        = xi.siege.set

-----------------------------------
-- FOR ONE PLAYER
-----------------------------------
-- An army only sets out while a mercenary is in the Near East. Nobody is attacked while you are elsewhere or offline
-- This many attackers, by the level of the march. Retail has up to about a hundred. There are no more than some 65 to choose from
local function armySize(level)
    return math.min(64, 27 + 3 * level)
end

-- If the city is empty when the army arrives, the generals wait this long for you. Then they fight alone, by chance
local patience = 10 * 60

-- Of the fallen generals and soldiers, in percent. atwiki.jp: 70 to 80 for a general, 30 to 50 for a merchant with every soldier.
-- Fewer here, because nobody else sets them free
local captureChance  = 40
local merchantChance = 15

local longest = 60 * 60 -- the beastmen leave after an hour, as on retail

-----------------------------------
-- GUESSES
-----------------------------------
local supportRange  = 25  -- yalms around a general
local generalHP     = 1400 -- percent on top of what the level gives
local escortHP      = 250
local captainHP     = 300
local leaderHP      = 500
local firstDefence  = 100 -- Imperial Defense when nobody has ever given anything
local repair        = 15  -- Imperial Defense for a won battle
local betrayal      = 5   -- percent of the battles with Goblins in which one of them changes sides

-----------------------------------
-- Known numbers
-----------------------------------
-- wikiwiki.jp, wiki.ffo.jp: defences in a row, level of the march, army strength, most experience.
-- Level of the enemies: content level 75 at march 8, then 99, 104, 109, 114, 119. Below 8 a GUESS
local marches =
{
    { wins =  0, level =  1, force = 100, exp =  5000, enemy =  68 },
    { wins =  3, level =  1, force = 110, exp =  5500, enemy =  69 },
    { wins =  6, level =  2, force = 120, exp =  6100, enemy =  70 },
    { wins =  9, level =  3, force = 130, exp =  7375, enemy =  71 },
    { wins = 12, level =  4, force = 140, exp =  8100, enemy =  72 },
    { wins = 15, level =  5, force = 150, exp =  9447, enemy =  74 },
    { wins = 18, level =  6, force = 160, exp =  9690, enemy =  76 },
    { wins = 21, level =  7, force = 170, exp = 10425, enemy =  78 },
    { wins = 24, level =  8, force = 180, exp = 14160, enemy =  80 },
    { wins = 27, level =  8, force = 190, exp = 15000, enemy =  81 },
    { wins = 30, level =  8, force = 200, exp = 15000, enemy =  82 },
    { wins = 33, level =  9, force = 200, exp = 20000, enemy =  99 },
    { wins = 36, level = 10, force = 210, exp = 25000, enemy = 104 },
    { wins = 39, level = 11, force = 220, exp = 30000, enemy = 109 },
    { wins = 42, level = 12, force = 230, exp = 35000, enemy = 114 },
    { wins = 45, level = 13, force = 240, exp = 40000, enemy = 119 },
}

-- (2026-12-27, Hurami: balanced for the 75 era) a world whose level cap is below 99 stops at march 8, the strongest of
-- that time, and its soldiers are never above the cap: 66 for the first march, 75 for march 8 in a world of 75. Captains
-- are 2 above them, the army's leader 3. The generals and their soldiers follow the same level
local eraMarch = 8
local below    = { 9, 8, 7, 6, 5, 4, 3, 2, 1, 0, 0 } -- under the cap, in the order of the list above

local function levelCap()
    return tonumber(xi.settings.main.MAX_LEVEL) or 75
end

-- The strongest march of this world
xi.siege.highest = function()
    return levelCap() < 99 and eraMarch or marches[#marches].level
end

local function ofThisWorld(index)
    local entry, cap = marches[index], levelCap()
    if cap >= 99 then
        return entry
    end

    return { wins = entry.wins, level = entry.level, force = entry.force, exp = entry.exp, enemy = math.max(1, cap - below[index]) }
end

-- Hours until the next march, minutes on the way: BG-Wiki, wikiwiki.jp. Numbers of the monsters: LSB
local armies =
{
    [stronghold.MAMOOK] =
    {
        name     = 'Mamool Ja Savages',
        hours    = { 24, 36 },
        minutes  = { 19, 30 },
        gate     = { -92, 2, 60 },
        gateName = 'West Gate, by the Bastion',
        squads   = { { 1, 9 }, { 10, 18 }, { 19, 27 } },
        kin      = { { 28, 32 }, { 33, 37 }, { 38, 42 }, { 43, 47 }, { 48, 52 }, { 53, 57 } },
        pets     = { 6, 8, 15, 17, 24, 26 },
        ambush   = { { 58, 62 }, { 63, 67 } },
        rush     = { { 68, 71 }, { 72, 75 } },
        captains = { 78, 79, 81, 82, 83, 87, 95, 96 },
        helpers  = { [79] = { 80 }, [83] = { 84, 85 }, [87] = { 88, 89, 90 } },
        leader   = 76,
        summoned = 77,
        elite    = { [12] = { 97, 100 }, [13] = { 101, 104 } },
    },

    [stronghold.HALVUNG] =
    {
        name     = 'Troll Mercenaries',
        hours    = { 28, 46 },
        minutes  = { 23, 30 },
        gate     = { -92, 2, 60 },
        gateName = 'West Gate, by the Bastion',
        squads   = { { 114, 121 }, { 122, 129 }, { 130, 137 } },
        kin      = { { 138, 142 }, { 143, 147 }, { 148, 152 }, { 153, 157 }, { 158, 162 }, { 163, 167 } },
        pets     = { 121, 129, 137 },
        ambush   = { { 168, 172 }, { 173, 177 } },
        rush     = { { 178, 181 }, { 182, 185 } },
        captains = { 188, 189, 190, 191, 192, 193, 198, 199 },
        helpers  = { [193] = { 194, 195, 196, 197 } },
        leader   = 186,
        summoned = 187,
        elite    = { [12] = { 204, 207 }, [13] = { 204, 207 } }, -- LSB's 200 to 203 carry names of the other armies
    },

    [stronghold.ARRAPAGO] =
    {
        name     = 'Undead Swarm',
        hours    = { 37, 56 },
        minutes  = { 13, 19 },
        gate     = { -60, 2, 98 },
        gateName = 'North Gate, by the Bastion',
        squads   = { { 217, 225 }, { 226, 234 }, { 235, 243 } },
        kin      = { { 244, 247 }, { 248, 254 }, { 258, 262 }, { 263, 266 }, { 267, 270 }, { 271, 275 } },
        pets     = { 220, 221, 229, 230, 238, 239, 255, 257 },
        ambush   = { { 276, 280 }, { 281, 285 } },
        rush     = { { 286, 289 }, { 290, 293 } },
        captains = { 296, 297, 298, 299, 300, 307, 308, 309 },
        helpers  = { [300] = { 304, 305 } },
        leader   = 294,
        summoned = 295,
        elite    = { [12] = { 310, 313 }, [13] = { 314, 317 } },
    },
}

-- troops: volunteer, Imperial Trooper, Immortal, Goblin, Qiqirn, the Qiqirn's mine. As many as on retail.
-- In the order in which the rush squads go for them (atwiki.jp). Places and bits: LSB. text: "... has fallen."
local generals =
{
    { id = 335, bit = 0, name = 'Rughadjeen',    at = { 60, 0, 40, 128 },        troops = { { 340, 341, 342 }, { 343, 344 }, {}, { 393 }, { 372, 373 }, 376 }, text = 7817 },
    { id = 339, bit = 2, name = 'Mihli Aliapoh', at = { 37.9, 0.2, 136.7, 220 },   troops = { { 362, 363 }, { 364, 365 }, { 366 }, { 397 }, { 386, 387 }, 388 }, text = 7819 },
    { id = 336, bit = 1, name = 'Gadalar',       at = { -40, -0.4, -115, 192 },     troops = { { 345, 346, 347 }, { 348, 349 }, { 350, 351 }, { 394 }, { 377, 379 }, 378 }, text = 7818 },
    { id = 338, bit = 3, name = 'Zazarg',        at = { -30, -6, -41.5, 192 },    troops = { { 357, 358 }, { 359, 360 }, { 361 }, { 396 }, { 383, 384 }, 385 }, text = 7820 },
    { id = 337, bit = 4, name = 'Najelith',      at = { 41.5, -6, -30.1, 128 },   troops = { { 352, 353 }, { 354, 355 }, { 356 }, { 395 }, { 380, 381 }, 382 }, text = 7821 },
}

-- The sixth district has no general
local bastion = { at = { -42, 0, 42, 90 }, troops = { { 367, 368 }, { 369, 370 }, { 371 }, {}, { 389, 390 }, 391 } }

-- Where the soldiers stand: x, y, z. Each on the same floor as the general, clear of the walls, and a straight walk from him
local posts =
{
    -- The Bastion
    [367] = { -44, 0, 40 }, [368] = { -41, 0, 39 }, [369] = { -45, 0, 43 },
    [370] = { -43, 0, 37 }, [371] = { -47, 0, 41 }, [389] = { -46, 0, 38 },
    [390] = { -39, 0, 41 },
    -- Rughadjeen
    [340] = { 57, 0, 40 }, [341] = { 58.5, 0, 37.5 }, [342] = { 58.5, 0, 42.5 },
    [343] = { 55.5, 0, 37.5 }, [344] = { 55.5, 0, 42.5 }, [393] = { 61.5, 0, 37.5 },
    [372] = { 61.5, 0, 42.5 }, [373] = { 54, 0, 40 },
    -- Mihli Aliapoh
    [362] = { 39.9, 0.2, 138.7 }, [363] = { 36.9, -0.4, 139.7 }, [364] = { 40.9, 0.2, 135.7 },
    [365] = { 38.9, 0.2, 141.7 }, [366] = { 42.9, -0.2, 137.7 }, [397] = { 41.9, 0.2, 140.7 },
    [386] = { 34.9, 0, 137.7 }, [387] = { 38.9, 0.2, 133.7 },
    -- Gadalar
    [345] = { -40, -0.4, -112 }, [346] = { -37.5, -0.5, -113.5 }, [347] = { -43, -0.4, -112.5 },
    [348] = { -37.5, 0, -110.5 }, [349] = { -41.5, 0, -109.5 }, [350] = { -37.5, -0.4, -116.5 },
    [351] = { -39, 0, -108 }, [394] = { -44.5, 0, -110 }, [377] = { -34.5, 0, -111.5 },
    [379] = { -34.5, -0.4, -115.5 },
    -- Zazarg
    [357] = { -33, -6, -42 }, [358] = { -27, -6, -42 }, [359] = { -30, -6, -44.5 },
    [360] = { -27, -6, -45 }, [361] = { -36, -6, -42 }, [396] = { -30, -6, -47.5 },
    [383] = { -39, -6, -41 }, [384] = { -27, -6, -48 },
    -- Najelith
    [352] = { 41.5, -6, -33.1 }, [353] = { 41.5, -6, -27.1 }, [354] = { 44, -6, -28.6 },
    [355] = { 41.5, -6, -36.1 }, [356] = { 46, -6, -30.6 }, [395] = { 45.5, -6, -26.1 },
    [380] = { 47.5, -6, -28.1 }, [381] = { 43, -6, -38.6 },
}

-- Imperial Defense they need: wiki.ffo.jp, wikiwiki.jp. The Qiqirn come at 45 or less
local troopDefence = { 16, 81, 146, 185 }
local qiqirnBelow  = 45

-- The gates, in the order in which they are closed, and what is lost with each: atwiki.jp.
-- id: the bar, which is what the attackers break. door: the door behind it (the client's city map). facing: LSB.
-- needs: the Imperial Defense for each is a GUESS. atwiki.jp: the last one is often open at 160 to 170
local gates =
{
    { id = 327, door = 427, facing = 128, needs = 20,  worth = 10 },
    { id = 328, door = 430, facing = 192, needs = 20,  worth = 10 },
    { id = 333, door = 450, facing = 0, needs = 46,  worth = 5 }, -- Bastion to the main street
    { id = 334, door = 465, facing = 0, needs = 70,  worth = 5 }, -- the same, upstairs
    { id = 329, door = 462, facing = 192, needs = 95,  worth = 5 }, -- main street to the Hall of Binding
    { id = 330, door = 459, facing = 192, needs = 120, worth = 5 }, -- main street to the Residential Area
    { id = 332, door = 453, facing = 64, needs = 145, worth = 5 }, -- Bastion to the chocobos
    { id = 331, door = 456, facing = 0, needs = 171, worth = 5 }, -- chocobos to the Residential Area
}

-- Who brings whom: tamers, dragoons, summoners, puppetmasters
local companions =
{
    [5  ] = 6,   [7  ] = 8,   [14 ] = 15,  [16 ] = 17,  [23 ] = 24, [25] = 26,
    [120] = 121, [128] = 129, [136] = 137,
    [219] = 220, [228] = 229, [237] = 238, [254] = 255,
}

-- The client's city map: two doors on the way into the hall, and in front of it one object for each of the five seals.
-- A "closed" seal shows, an "open" one doesn't
local hallDoors = { 433, 442 }
local seals     = { 437, 438, 439, 440, 441 }
local qufeel   = 87

-- The Astral Candescence in the Hall of Binding
local hall = { 129, 2.6, 120 }

-- What each general gives to those around, the client's Serpent's Guile (May 2025 update). The numbers are GUESSES
local support =
{
    [0] = { { xi.mod.DMG, -1000 }, { xi.mod.REGEN, 10 }, { xi.mod.DEFP, 20 }, { xi.mod.STATUSRES, 20 } },
    [1] = { { xi.mod.MATT, 40 }, { xi.mod.MACC, 40 }, { xi.mod.REFRESH, 5 }, { xi.mod.MAGIC_CRITHITRATE, 10 } },
    [2] = { { xi.mod.REGEN, 20 }, { xi.mod.MEVA, 40 }, { xi.mod.MDEF, 20 } },
    [3] = { { xi.mod.ATTP, 20 }, { xi.mod.ACC, 40 }, { xi.mod.ALL_WSDMG_ALL_HITS, 10 } },
    [4] = { { xi.mod.RATTP, 20 }, { xi.mod.RACC, 40 }, { xi.mod.EVA, 40 }, { xi.mod.CRITHITRATE, 10 } },
}

-- LSB's list of items has no names for these
local demoralizer1 = 5305
local giantsDrink  = 5241
local wizardsDrink = 5242

-- BG-Wiki: who gives what. Whoever is a prisoner gives nothing
local temporaryItems = -- in the order of xi.siege.prisoners.list
{
    { xi.item.DAEDALUS_WING, xi.item.DUSTY_WING },
    { xi.item.DUSTY_POTION, xi.item.FLASK_OF_HEALING_POWDER },
    { xi.item.DUSTY_ETHER, xi.item.PINCH_OF_MANA_POWDER },
    { xi.item.BOTTLE_OF_GNOSTICS_DRINK, xi.item.BOTTLE_OF_SHEPHERDS_DRINK },
    { xi.item.BOTTLE_OF_SPRINTERS_DRINK, xi.item.BOTTLE_OF_SPYS_DRINK },
    { xi.item.SCROLL_OF_INSTANT_RERAISE, xi.item.BOTTLE_OF_CHAMPIONS_DRINK },
    { wizardsDrink, xi.item.BOTTLE_OF_ASSASSINS_DRINK },
    { demoralizer1, xi.item.BOTTLE_OF_MONARCHS_DRINK },
    { xi.item.HI_ELIXIR, xi.item.DUSTY_ELIXIR },
    { xi.item.BOTTLE_OF_LETHE_WATER, xi.item.BOTTLE_OF_FIGHTERS_DRINK },
    { xi.item.BOTTLE_OF_FANATICS_DRINK, xi.item.BOTTLE_OF_BRAVERS_DRINK },
    { xi.item.BOTTLE_OF_FOOLS_DRINK, xi.item.BOTTLE_OF_ORACLES_DRINK },
    { xi.item.MEGALIXIR, xi.item.BOTTLE_OF_CLERICS_DRINK },
    { giantsDrink, xi.item.BOTTLE_OF_BARBARIANS_DRINK },
    { xi.item.REVITALIZER, xi.item.BOTTLE_OF_SOLDIERS_DRINK },
}

-- "The Mamool Ja Savages are on the move." The other lines follow in the same order in every zone
local regionText =
{
    [xi.zone.AL_ZAHBI              ] = 8122,
    [xi.zone.AHT_URHGAN_WHITEGATE  ] = 9909,
    [xi.zone.WAJAOM_WOODLANDS      ] = 7447,
    [xi.zone.NASHMAU               ] = 10868,
    [xi.zone.ARRAPAGO_REEF         ] = 8512,
    [xi.zone.MOUNT_ZHAYOLM         ] = 7529,
    [xi.zone.HALVUNG               ] = 7965,
    [xi.zone.MAMOOK                ] = 8147,
    [xi.zone.AYDEEWA_SUBTERRANE    ] = 7437,
    [xi.zone.CAEDARVA_MIRE         ] = 7528,
}

-- The rest of the Near East, whose lines aren't known here
local otherZones =
{
    [xi.zone.BHAFLAU_THICKETS       ] = true,
    [xi.zone.ALZADAAL_UNDERSEA_RUINS] = true,
}

local line =
{
    MARCH     = -1, -- + army
    ARRIVED   = 2,  -- + army
    BESIEGED  = 6,
    OVER      = 7,
    RETREATED = 8,  -- + army
    TAKEN     = 13, -- + army
}

-----------------------------------
-- Small helpers
-----------------------------------
local function idOf(zoneId, number)
    return bit.bor(0x1000000, bit.lshift(zoneId, 12), number)
end

local function unit(number)
    return GetMobByID(idOf(city, number))
end

local function say(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3, '')
end

-- The fork includes bot players and squad bodies in zone:getPlayers().
-- Their presence must not start an attack or keep a city battle alive.
local function humanPlayers(zoneId)
    local result = {}
    local zone   = GetZone(zoneId)
    for _, player in pairs(zone and zone:getPlayers() or {}) do
        if not (type(BotIsBot) == 'function' and BotIsBot(player:getID())) and not player:inMogHouse() then
            table.insert(result, player)
        end
    end

    return result
end

local function eachPlayer(action)
    local count = 0
    for _, list in ipairs({ regionText, otherZones }) do
        for zoneId, _ in pairs(list) do
            for _, player in ipairs(humanPlayers(zoneId)) do
                count = count + 1
                action(player, zoneId)
            end
        end
    end

    return count
end

-- One of the client's lines for everybody in the Near East
local function announce(number, text)
    eachPlayer(function(player, zoneId)
        if regionText[zoneId] then
            player:messageSpecial(regionText[zoneId] + number)
        else
            say(player, text)
        end
    end)
end

local function defenders()
    return humanPlayers(city)
end

-- Somebody who has a part in the battle that is going on. A knock-out there costs a Hardcore character nothing, as in a
-- Ballista match (modules/custom/late/hardcore.lua)
xi.siege.isDefending = function(player)
    local battle = xi.siege.battle

    return battle ~= nil and player:getZoneID() == city and battle.players[player:getID()] ~= nil
end

-- A general who is a prisoner
local function isCaptive(general)
    return prisoners.isAway(prisoners.ofGeneral(general.bit))
end

local function missing()
    local count = 0
    for _, general in ipairs(generals) do
        count = count + (isCaptive(general) and 1 or 0)
    end

    return count
end

local function defence()
    if get('DefenceSet') == 0 then
        set('DefenceSet', 1)
        if GetServerVariable('[Besieged]ImperialDefense') < firstDefence then
            SetServerVariable('[Besieged]ImperialDefense', firstDefence)
        end
    end

    return GetServerVariable('[Besieged]ImperialDefense')
end

local function loseDefence(points)
    SetServerVariable('[Besieged]ImperialDefense', math.max(0, defence() - points))
end

local function moveDoor(number, open)
    local door      = GetNPCByID(idOf(city, number))
    local animation = open and xi.animation.OPEN_DOOR or xi.animation.CLOSE_DOOR
    if door and door:getAnimation() ~= animation then
        door:setAnimation(animation)
    end
end

-- The Hall of Binding is open while nobody seals it, and while the beastmen have the Candescence (wiki.ffo.jp)
local function showHall(open)
    for _, number in ipairs(hallDoors) do
        moveDoor(number, open)
    end
end

-- One for every general still standing. None in times of peace
local function showSeals(count)
    for index, number in ipairs(seals) do
        moveDoor(number, index > count)
    end
end

xi.siege.march = function()
    local wins    = get('Wins')
    local highest = xi.siege.highest()
    local hard    = math.min(get('Hard'), highest)
    local found   = 1
    for index, entry in ipairs(marches) do
        if entry.level <= highest and wins >= entry.wins then
            found = index
        end
    end

    if marches[found].level < hard then
        for index, entry in ipairs(marches) do
            if entry.level >= hard then
                return ofThisWorld(index)
            end
        end
    end

    return ofThisWorld(found)
end

-- Not retail: this many times the attackers (1: normal, up to 3)
xi.siege.setSwarm = function(times)
    set('Swarm', utils.clamp(times, 1, 3))
end

-- Not retail: every army is at least of this level (0: off, up to 13, or 8 in a world below 99), and its leader comes. The defences in a row stay as they are
xi.siege.setHard = function(level)
    set('Hard', utils.clamp(level, 0, xi.siege.highest()))
end

-----------------------------------
-- The battle
-----------------------------------
local function standingGenerals()
    local list = {}
    for _, general in ipairs(generals) do
        local mob = unit(general.id)
        if not isCaptive(general) and mob and mob:isSpawned() and mob:isAlive() then
            table.insert(list, general)
        end
    end

    return list
end

local function addMorale(battle, amount)
    battle.morale = math.max(0, math.min(100, battle.morale + amount))
end

local function showBars(battle)
    local left = 0
    for _, own in pairs(battle.units) do
        left = left + (own.extra and 0 or 1)
    end

    left = left + #battle.queue
    for _, player in pairs(defenders()) do
        player:objectiveUtility({
            countdown = math.max(0, battle.ends - GetSystemTime()),
            bars =
            {
                { title = 'Morale', value = math.floor(battle.morale) },
                { title = 'Enemy forces', value = math.floor(100 * left / battle.total) },
            },
        })
    end
end

local function hideBars(player)
    player:objectiveUtility({})
end

local function giveItems(player, count, own)
    local pool = {}
    for index, items in ipairs(temporaryItems) do
        if not prisoners.isAway(index) then
            for _, itemId in ipairs(items) do
                table.insert(pool, itemId)
            end
        end
    end

    if #pool == 0 then
        return
    end

    local given = false
    for _ = 1, count do
        local itemId = utils.randomEntry(pool)
        if not player:hasItem(itemId, xi.inv.TEMP_ITEMS) and player:addTempItem(itemId, 1) then
            own.items[itemId] = true
            given = true
        end
    end

    if given then
        player:messageSpecial(regionText[city] + 39)
    end
end

-- Everybody who comes into the city while it lasts. Whoever leaves and returns starts over, as on retail
local function join(player)
    local battle = xi.siege.battle
    if not battle or player:getLocalVar('[Siege]Safe') == 1 then
        return
    end

    local own = { damage = 0, kills = 0, items = {} }
    battle.players[player:getID()] = own
    player:addMod(xi.mod.EXPERIENCE_RETAINED, 100) -- nobody loses experience here. Gone with the next zone
    player:setLocalVar('[Siege]Safe', 1)
    giveItems(player, 4, own)
end

-- A defender may have temporary items from other content. Leave them alone.
local function leave(player, own)
    hideBars(player)
    player:delStatusEffectSilent(xi.effect.SERPENTS_GUILE)
    for itemId, _ in pairs(own.items) do
        if player:hasItem(itemId, xi.inv.TEMP_ITEMS) then
            player:delItem(itemId, 1, xi.inv.TEMP_ITEMS)
        end
    end

    if player:getLocalVar('[Siege]Safe') == 1 then
        player:setLocalVar('[Siege]Safe', 0)
        player:delMod(xi.mod.EXPERIENCE_RETAINED, 100)
    end
end

xi.siege.onZoneOut = function(player)
    local battle = xi.siege.battle
    local id     = player:getID()
    if battle and battle.players[id] then
        leave(player, battle.players[id])
        battle.players[id] = nil
    end
end

local function strengthen(mob, percent)
    mob:setMod(xi.mod.HPP, percent)
    mob:updateHealth()
    mob:setHP(mob:getMaxHP())
end

-- Two-hour abilities. Not for dragoons: LSB's monsters have no wyvern to call here
local function special(mob)
    if mob:getMainJob() ~= xi.job.DRG then
        g_mixins.job_special(mob)
    end
end

local function prepare(mob, level)
    mob:setMobLevel(level, true)
    mob:setMobMod(xi.mobMod.NO_DROPS, 1)
    mob:setMobMod(xi.mobMod.EXP_BONUS, -100)
    mob:setMobMod(xi.mobMod.GIL_MAX, -1)
    mob:setMobMod(xi.mobMod.CHARMABLE, 0)
    mob:setRoamFlags(xi.roamFlag.SCRIPTED)
end

-- A random spot around a place, where one can walk
local function near(place, spread)
    local zone = GetZone(city)
    for _ = 1, 20 do
        local x = place[1] + math.randomInt(-10 * spread, 10 * spread) / 10
        local z = place[3] + math.randomInt(-10 * spread, 10 * spread) / 10
        if zone:isNavigablePoint({ x = x, y = place[2], z = z }) then
            return x, place[2], z
        end
    end

    return place[1], place[2], place[3]
end

-- An attacker enters. goal: position in the list of generals that it goes for first
local enter
enter = function(battle, entry)
    local mob = unit(entry.id)
    if not mob or mob:isSpawned() then
        return
    end

    local army  = armies[battle.army]
    local place = army.gate
    if entry.within then -- those that come from the air
        place = utils.randomEntry(generals).at
    end

    local x, y, z = near(place, entry.within and 6 or 9)
    mob:setSpawn(x, y, z, 0)
    -- job_special initializes the abilities in PRESPAWN.
    if entry.rank then
        special(mob)
    end

    SpawnMob(mob:getID())
    prepare(mob, battle.level + (entry.rank == 'leader' and 3 or entry.rank == 'captain' and 2 or 0))

    if entry.rank == 'leader' or entry.rank == 'summoned' then
        strengthen(mob, leaderHP)
    elseif entry.rank == 'captain' then
        strengthen(mob, captainHP)
    end

    battle.units[entry.id] = { goal = entry.goal, rank = entry.rank, extra = entry.extra, moved = GetSystemTime(), x = x, z = z }

    -- BG-Wiki: his copies come with Utsusemi
    if entry.id == qufeel then
        mob:removeListener('SIEGE_COPIES')
        mob:addListener('MAGIC_USE', 'SIEGE_COPIES', function(mobArg, target, spell)
            if
                spell:getID() >= xi.magic.spell.UTSUSEMI_ICHI and
                spell:getID() <= xi.magic.spell.UTSUSEMI_SAN and
                xi.siege.battle
            then
                xi.siege.bringHelpers(xi.siege.battle, qufeel)
            end
        end)
    end

    if companions[entry.id] then
        enter(battle, { id = companions[entry.id], goal = entry.goal, extra = true, within = entry.within })
    end
end

-- A bar is a monster: LSB lets it stroll off and turn as soon as it appears. This puts it back in its brackets
local function pinBar(mob, facing)
    local place = mob:getSpawnPos()
    if
        math.abs(mob:getXPos() - place.x) + math.abs(mob:getYPos() - place.y) + math.abs(mob:getZPos() - place.z) > 0.01 or
        mob:getRotPos() ~= facing
    then
        mob:clearPath()
        mob:setPos(place.x, place.y, place.z, facing)
    end
end

local function spawnAlly(number, post, facing, level, health)
    local mob = unit(number)
    if not mob then
        return
    end

    DespawnMob(mob:getID())
    mob:setSpawn(post[1], post[2], post[3], facing)
    if number >= 335 and number <= 339 then
        special(mob)
    end

    SpawnMob(mob:getID())
    mob:setPos(post[1], post[2], post[3], facing) -- LSB moves and turns monsters a little when they appear
    mob:setAllegiance(xi.allegiance.PLAYER)
    prepare(mob, level)
    mob:setMobMod(xi.mobMod.NO_REST, 1)
    strengthen(mob, health)

    return mob
end

local shown = false -- by xi.siege.showGates

local function openGate(gate)
    DespawnMob(idOf(city, gate.id))
    moveDoor(gate.door, true)
end

-- Puts the bar up and closes the door behind it
local function closeGate(gate)
    local mob = unit(gate.id)
    DespawnMob(mob:getID())
    SpawnMob(mob:getID())
    mob:setAllegiance(xi.allegiance.PLAYER)
    mob:setMobMod(xi.mobMod.NO_DROPS, 1)
    mob:setMobMod(xi.mobMod.NO_MOVE, 1)
    mob:setMobMod(xi.mobMod.NO_REST, 1)
    mob:setMod(xi.mod.RECEIVED_DAMAGE_CAP, 1) -- January 2026: every hit takes 1
    mob:setMod(xi.mod.DEF, 1) -- so that no hit does nothing
    mob:setMod(xi.mod.EVA, 1)
    mob:setUntargetable(false) -- LSB's monsters can't attack what can't be targeted
    mob:setAutoAttackEnabled(false)
    mob:setMagicCastingEnabled(false)
    mob:setMobAbilityEnabled(false)
    -- LSB turns monsters in any direction and moves them a little when they appear, and turns them to whoever hits them. A bar has to stay in its brackets
    mob:setBehavior(bit.bor(mob:getBehavior(), xi.behavior.NO_TURN))
    -- A gate can be hit but must not acquire a target. Otherwise clearing
    -- its combat animation makes the AI enter combat again on every tick.
    mob:setRoamFlags(bit.bor(xi.roamFlag.SCRIPTED, xi.roamFlag.IGNORE))
    mob:setMobMod(xi.mobMod.ROAM_DISTANCE, 0)
    mob:clearPath()
    pinBar(mob, gate.facing)
    -- A direct engagement outside roaming must not tilt the bar either.
    mob:removeListener('SIEGE_BAR')
    mob:addListener('ENGAGE', 'SIEGE_BAR', function(bar)
        bar:setAnimation(xi.animation.NONE)
    end)
    moveDoor(gate.door, false)
end

local function spawnAllies(battle)
    local strength  = defence()
    battle.defence  = strength
    battle.allies   = {}
    battle.gates    = {}
    battle.traitor  = strength >= troopDefence[4] and math.randomInt(1, 100) <= betrayal

    for _, general in ipairs(generals) do
        if not isCaptive(general) then
            spawnAlly(general.id, general.at, general.at[4], battle.level, generalHP)
        end
    end

    for _, place in ipairs({ bastion, unpack(generals) }) do
        -- wiki.ffo.jp: a general's soldiers are missing with the general
        if not place.bit or not isCaptive(place) then
            for kind = 1, 5 do
                local wanted = kind == 5 and strength <= qiqirnBelow or kind < 5 and strength >= troopDefence[kind]
                for _, number in ipairs(wanted and place.troops[kind] or {}) do
                    if spawnAlly(number, posts[number], place.at[4], battle.level - (kind == 5 and 5 or 2), kind == 4 and generalHP or escortHP) then
                        battle.allies[number] = { at = place.at, post = posts[number], kind = kind, mine = place.troops[6] }
                    end
                end
            end
        end
    end

    for _, gate in ipairs(gates) do
        if strength >= gate.needs then
            closeGate(gate)
            battle.gates[gate.id] = gate
        end
    end
end

-- Pets and helpers aren't counted, as on retail
local function pick(list, range, pets, count, rank, goal, within)
    local numbers = {}
    for number = range[1], range[2] do
        if not utils.contains(number, pets) then
            table.insert(numbers, number)
        end
    end

    for _ = 1, math.min(count, #numbers) do
        local number = table.remove(numbers, math.randomInt(1, #numbers))
        table.insert(list, { id = number, rank = rank, goal = goal, within = within })
    end
end

local function gather(battle)
    local army   = armies[battle.army]
    local level  = battle.march.level
    local size   = armySize(level) * battle.swarm
    local last   = {}
    local queue  = {}

    -- The captain of the level comes last. From 9 on the eighth, with two of the others
    table.insert(last, { id = army.captains[math.min(level, 8)], rank = 'captain', goal = 1 })
    if level >= 8 then
        for _ = 1, 2 do
            local id   = army.captains[math.randomInt(1, 7)]
            local twin = false
            for _, entry in ipairs(last) do
                twin = twin or entry.id == id
            end

            if not twin then
                table.insert(last, { id = id, rank = 'captain', goal = math.randomInt(1, 5) })
            end
        end
    end

    if battle.leader then
        table.insert(last, { id = army.leader, rank = 'leader', goal = 1 })
    end

    for threshold, range in pairs(army.elite) do
        if level == threshold then
            pick(last, range, {}, 3, nil, math.randomInt(1, 5))
        end
    end

    if level >= 2 then
        pick(queue, army.ambush[1], {}, 5, nil, math.randomInt(1, 5), true)
    end

    if level >= 5 then -- atwiki.jp: up to two
        pick(queue, army.ambush[2], {}, 5, nil, math.randomInt(1, 5), true)
    end

    if level >= 3 then
        pick(last, army.rush[math.randomInt(1, 2)], {}, 4, nil, 1)
    end

    -- The rest: beastmen and their creatures, half and half
    local squad, kin = 1, utils.shuffle(army.kin)
    local turn       = 1
    while #queue + #last < size and turn < 20 do
        local room = size - #queue - #last
        if turn % 2 == 1 and army.squads[squad] then
            pick(queue, army.squads[squad], army.pets, math.min(7, room), nil, math.randomInt(1, 5))
            squad = squad + 1
        elseif kin[math.ceil(turn / 2)] then
            pick(queue, kin[math.ceil(turn / 2)], army.pets, math.min(5, room), nil, math.randomInt(1, 5))
        end

        turn = turn + 1
    end

    -- A larger army than there are different soldiers: the rest is whoever isn't on the field when the wave comes
    if battle.swarm > 1 then
        while #queue + #last < size do
            table.insert(queue, { goal = math.randomInt(1, 5) }) -- no id yet
        end
    end

    for _, entry in ipairs(last) do
        table.insert(queue, entry)
    end

    return queue
end

xi.siege.start = function(armyId)
    if
        xi.siege.battle or
        not armies[armyId] or
        not xi.besieged.isOn() or
        xi.candescence.getHolder() ~= stronghold.AL_ZAHBI or
        not GetZone(city)
    then
        return false
    end

    local march  = xi.siege.march()
    local battle =
    {
        army    = armyId,
        march   = march,
        level   = march.enemy,
        leader  = march.level >= 5 and (get('Hard') > 0 or math.randomInt(1, 100) <= 50), -- wiki.ffo.jp: from level 5 on, how often is a GUESS
        ends    = GetSystemTime() + longest,
        units   = {},
        players = {},
        beaten  = 0,
        bonus   = 0,
        merchants = 0,
        swarm   = math.max(1, get('Swarm')),
        mines   = {},
        wave    = 0,
        empty   = GetSystemTime(),
        morale  = math.max(0, 20 + math.floor(defence() / 10) - 5 * missing()),
    }

    xi.siege.battle = battle
    battle.queue    = gather(battle)
    battle.total    = #battle.queue
    battle.waves    = math.min(6, 3 + math.floor(march.level / 3))
    battle.size     = math.ceil(battle.total / battle.waves)
    battle.next     = GetSystemTime() + 20 -- the scene comes first

    -- An interrupted battle restarts at the gate, including a forced attack.
    set('Arrives', GetSystemTime())
    set('Waiting', 0)
    set('Marching', armyId)

    if shown then
        shown = false
        for _, gate in ipairs(gates) do
            openGate(gate)
        end
    end

    prisoners.refresh()
    spawnAllies(battle)
    showHall(#standingGenerals() == 0)
    showSeals(#standingGenerals())
    announce(line.BESIEGED, 'Al Zahbi is Besieged! Defend the Astral Candescence!')

    for _, player in pairs(defenders()) do
        join(player)
        if not player:isInEvent() then
            xi.besieged.startSiegeEvent(player, { stronghold = armyId, outcome = xi.besieged.outcome.START, leader = battle.leader })
        end
    end

    return true
end

-----------------------------------
-- The end
-----------------------------------
local function reward(player, battle, won)
    local own = battle.players[player:getID()]
    if not own or xi.besieged.getMercenaryRank(player) == 0 then
        return
    end

    -- A quarter of all there was to do is the most anybody needs
    local share = math.min(1, math.max(own.damage / math.max(1, (battle.health or 0) * 0.25), own.kills / math.max(1, battle.total * 0.3)))
    if own.damage == 0 then -- watching isn't enough
        return
    end

    local exp      = math.floor(battle.march.exp * share * (1 + battle.bonus / 100) * (won and 1 or 0.5))
    local standing = math.min(5000, math.floor(exp / 3)) -- wiki.ffo.jp
    if player:isAlive() then
        player:addExp(exp)
        if player:getMainLvl() >= 99 then
            player:addCapacityPoints(math.floor(exp / 4)) -- BG-Wiki
        end
    end

    player:addCurrency('imperial_standing', standing)
    player:messageSpecial(regionText[city] - 53, standing)

    -- BG-Wiki: 100 at level 9, 200 at level 10
    if battle.march.level >= 9 then
        local accolades = math.floor(100 * (battle.march.level - 8) * share * (won and 1 or 0.5))
        player:addCurrency('is_accolades', accolades)
        player:messageSpecial(regionText[city] - 52, accolades)
    end
end

local function nextReady(armyId, hoursFrom, hoursTo)
    set('Rest' .. armyId, GetSystemTime())
    set('Ready' .. armyId, GetSystemTime() + math.randomInt(hoursFrom * 60, hoursTo * 60) * 60)
end

-- The army's part of the story, with or without anybody there to see it
local function settle(armyId, won, fallen, merchants)
    local army = armies[armyId]
    set('Marching', 0)
    set('Waiting', 0)
    set('Arrives', 0)

    local taken = {}
    for _, general in ipairs(fallen) do
        if math.randomInt(1, 100) <= captureChance then
            table.insert(taken, prisoners.ofGeneral(general.bit))
        end
    end

    -- Everybody but the generals comes before them in the list
    for _ = 1, merchants do
        table.insert(taken, math.randomInt(1, prisoners.ofGeneral(0) - 1))
    end

    for _, index in ipairs(taken) do
        if prisoners.capture(index, armyId) then
            local text = string.format('%s has been taken to %s.', prisoners.list[index].name, prisoners.places[armyId].name)
            for _, player in pairs(defenders()) do
                say(player, text)
            end
        end
    end

    nextReady(armyId, unpack(army.hours))

    if won then
        set('Wins', get('Wins') + 1)
        set('Victories', get('Victories') + 1)
        SetServerVariable('[Besieged]ImperialDefense', math.min(200, defence() + repair)) -- donations end at 150 (LSB)
        announce(line.OVER, 'Al Zahbi is no longer Besieged.')
        announce(line.RETREATED + armyId, string.format('The %s have retreated.', army.name))
    else
        set('Wins', 0)
        set('Defeats', get('Defeats') + 1)
        xi.candescence.setHolder(armyId)
        showHall(true)
        announce(line.TAKEN + armyId, string.format('The %s have taken the Astral Candescence.', army.name))
    end
end

xi.siege.finish = function(won)
    local battle = xi.siege.battle
    if not battle then
        return
    end

    local fallen = {}
    for _, general in ipairs(generals) do
        if not isCaptive(general) and battle.down and battle.down[general.id] then
            table.insert(fallen, general)
        end
    end

    xi.siege.battle = nil

    for number = 1, 397 do
        local mob = unit(number)
        if mob and mob:isSpawned() then
            -- Retire pending attacks and timers before the three-second fade.
            mob:resetAI()
            DespawnMob(mob:getID())
        end
    end

    for _, gate in ipairs(gates) do
        moveDoor(gate.door, true)
    end

    showHall(false)
    showSeals(0)
    settle(battle.army, won, fallen, math.min(3, battle.merchants))
    prisoners.refresh()

    for _, player in pairs(defenders()) do
        local own = battle.players[player:getID()]
        if own then
            leave(player, own)
            reward(player, battle, won)
        end

        if not player:isInEvent() then
            xi.besieged.startSiegeEvent(player, { stronghold = battle.army, outcome = won and xi.besieged.outcome.WIN or xi.besieged.outcome.LOSS })
        end
    end
end

-- To look at: every gate closed, without a battle. Again: open. With a number (1 to 8) the player is taken to that gate
xi.siege.showGates = function(player, number)
    if xi.siege.battle then
        return false
    end

    local gate = gates[number]
    shown = gate ~= nil or not shown
    for _, other in ipairs(gates) do
        if not shown then
            openGate(other)
        elseif not unit(other.id):isSpawned() then
            closeGate(other)
        end
    end

    if gate then
        -- In front of the bar. Those of the Bastion have the door behind them, seen from the city
        local place = unit(gate.id):getSpawnPos()
        local angle = gate.facing / 128 * math.pi
        local side  = gate.worth == 10 and -5 or 5
        player:setPos(place.x + side * math.cos(angle), place.y, place.z - side * math.sin(angle), (gate.facing + (gate.worth == 10 and 0 or 128)) % 256, city)
    end

    return true, shown
end

-- Nobody came: the generals fight alone
local function fightAlone(armyId)
    local march  = xi.siege.march()
    local chance = math.max(10, 90 - 5 * march.level - 10 * missing())
    local won    = math.randomInt(1, 100) <= chance
    local fallen = {}
    for _, general in ipairs(generals) do
        if not isCaptive(general) and (not won or math.randomInt(1, 100) <= 15) then
            table.insert(fallen, general)
        end
    end

    loseDefence(20)
    settle(armyId, won, fallen, defence() >= troopDefence[2] and math.randomInt(0, 1) or 0)
    prisoners.refresh()
end

-----------------------------------
-- What the fighters do
-----------------------------------
-- On the same floor: LSB's distances don't care about the height
local function closest(mob, list, range)
    local best, bestDistance
    for _, other in ipairs(list) do
        local distance = mob:checkDistance(other)
        if distance <= range and math.abs(mob:getYPos() - other:getYPos()) <= 3 and (not bestDistance or distance < bestDistance) then
            best, bestDistance = other, distance
        end
    end

    return best
end

local function walk(mob, own, place)
    -- Stuck somewhere: a step ahead, close to the goal
    local now = GetSystemTime()
    if math.abs(mob:getXPos() - own.x) + math.abs(mob:getZPos() - own.z) > 3 then
        own.x, own.z, own.moved = mob:getXPos(), mob:getZPos(), now
    elseif now - own.moved > 45 then
        own.moved = now
        mob:setPos(near(place, 4))
        return
    end

    if not mob:isFollowingPath() then
        mob:pathTo(place[1], place[2], place[3], bit.bor(xi.pathflag.RUN, xi.pathflag.SCRIPT))
    end
end

local function directAttackers(battle, standing)
    for number, own in pairs(battle.units) do
        local mob = unit(number)
        if not mob or not mob:isSpawned() then
            battle.units[number] = nil
        elseif mob:isAlive() then
            -- The hall is open: whoever gets to the Candescence takes it
            if
                #standing == 0 and
                mob:checkDistance({ x = hall[1], y = hall[2], z = hall[3] }) < 6
            then
                return true
            end

            local gate
            if not mob:isEngaged() then
                for gateId, _ in pairs(battle.gates) do
                    local other = unit(gateId)
                    if other:isAlive() and mob:checkDistance(other) <= 7 then
                        gate = other
                    end
                end
            end

            if gate then
                mob:clearPath()
                mob:updateEnmity(gate)
            elseif not mob:isEngaged() then
                if #standing > 0 then
                    local general = standing[(own.goal - 1) % #standing + 1]
                    local target  = unit(general.id)
                    if mob:checkDistance(target) <= 15 then
                        -- Some go for the soldiers around the general
                        if math.randomInt(1, 100) <= 60 then
                            local soldiers = {}
                            for allyNumber, ally in pairs(battle.allies) do
                                if ally.at == general.at and unit(allyNumber):isAlive() then
                                    table.insert(soldiers, unit(allyNumber))
                                end
                            end

                            target = #soldiers > 0 and utils.randomEntry(soldiers) or target
                        end

                        mob:clearPath()
                        mob:updateEnmity(target)
                    else
                        walk(mob, own, general.at)
                    end
                else
                    walk(mob, own, hall)
                end
            else
                own.moved = GetSystemTime()
            end
        end
    end

    return false
end

-- Gates and soldiers that fell since the last look
local function countLosses(battle)
    for gateId, gate in pairs(battle.gates) do
        if not unit(gateId):isAlive() then
            battle.gates[gateId] = nil
            moveDoor(gate.door, true)
            loseDefence(gate.worth)
            for _, player in pairs(defenders()) do
                say(player, 'A gate has fallen.')
            end
        end
    end

    for number, ally in pairs(battle.allies) do
        local mob = unit(number)
        if not mob:isAlive() then
            battle.allies[number] = nil
            loseDefence(1) -- they count, but how much is a GUESS

            -- wiki.ffo.jp: merchants are only taken if the defence was at 81 or more
            if battle.defence >= troopDefence[2] and math.randomInt(1, 100) <= merchantChance then
                battle.merchants = battle.merchants + 1
            end
        elseif ally.kind == 4 and battle.traitor and mob:getHPP() < 70 then
            -- wiki.ffo.jp: some Goblins change sides
            battle.traitor       = false
            battle.allies[number] = nil
            battle.units[number] = { goal = 1, extra = true, moved = GetSystemTime(), x = mob:getXPos(), z = mob:getZPos() }
            mob:disengage()
            mob:setAllegiance(xi.allegiance.MOB)
        elseif ally.kind == 5 and not ally.fled and mob:getHPP() < 50 then
            -- wiki.ffo.jp: Qiqirn run when they are hurt, and leave a mine
            ally.fled  = true
            local mine = unit(ally.mine)
            mine:setSpawn(mob:getXPos(), mob:getYPos(), mob:getZPos(), 0)
            SpawnMob(mine:getID())
            mine:setAllegiance(xi.allegiance.PLAYER)
            mine:setMobMod(xi.mobMod.NO_MOVE, 1)
            mine:setAutoAttackEnabled(false)
            mine:setMobAbilityEnabled(false)
            battle.mines[ally.mine] = GetSystemTime() + 6
            mob:disengage()
            mob:pathTo(ally.post[1], ally.post[2], ally.post[3], bit.bor(xi.pathflag.RUN, xi.pathflag.SCRIPT))
        end
    end

    for number, time in pairs(battle.mines) do
        if GetSystemTime() >= time then
            battle.mines[number] = nil
            local mine = unit(number)
            for other, _ in pairs(battle.units) do
                local mob = unit(other)
                if mob:isAlive() and mob:checkDistance(mine) <= 8 then
                    mob:takeDamage(math.floor(mob:getMaxHP() / 10), mine, xi.attackType.PHYSICAL, xi.damageType.BLUNT) -- a GUESS
                end
            end

            DespawnMob(mine:getID())
        end
    end
end

-- How far they chase somebody from their post. A GUESS
local leash = 30

local function directAllies(battle)
    local enemies = {}
    for number, _ in pairs(battle.units) do
        local mob = unit(number)
        if mob and mob:isSpawned() and mob:isAlive() then
            table.insert(enemies, mob)
        end
    end

    local fighters = {}
    for _, general in ipairs(generals) do
        fighters[general.id] = general.at
    end

    for number, ally in pairs(battle.allies) do
        fighters[number] = ally.post
    end

    for gateId, gate in pairs(battle.gates) do
        local bar = unit(gateId)
        if bar:isSpawned() and bar:isAlive() then
            pinBar(bar, gate.facing)
        end
    end

    for number, place in pairs(fighters) do
        local ally = unit(number)
        if ally:isSpawned() and ally:isAlive() then
            local away = ally:checkDistance({ x = place[1], y = place[2], z = place[3] })
            if ally:isEngaged() and away > leash then
                ally:disengage()
                ally:clearPath()
                ally:pathTo(place[1], place[2], place[3], bit.bor(xi.pathflag.RUN, xi.pathflag.SCRIPT))
            elseif not ally:isEngaged() and (away <= leash or not ally:isFollowingPath()) then
                local enemy = closest(ally, enemies, 18)
                if enemy then
                    ally:updateEnmity(enemy)
                elseif away > 3 and not ally:isFollowingPath() then
                    ally:pathTo(place[1], place[2], place[3], bit.bor(xi.pathflag.RUN, xi.pathflag.SCRIPT))
                end
            end

            -- At full morale the generals hit harder and recover (May 2025 update). How much is a GUESS
            if battle.morale >= 100 and not battle.allies[number] then
                ally:addTP(100)
                ally:addHP(math.floor(ally:getMaxHP() / 400))
            end
        end
    end
end

-- Serpent's Guile for those near a general once morale is over half
local function giveSupport(battle)
    for _, player in pairs(defenders()) do
        local power, which = 0, nil
        if battle.morale > 50 then
            for _, general in ipairs(standingGenerals()) do
                if player:checkDistance(unit(general.id)) <= supportRange then
                    power, which = battle.morale, general.bit
                end
            end
        end

        local effect = player:getStatusEffect(xi.effect.SERPENTS_GUILE)
        if which and not effect then
            player:addStatusEffect(xi.effect.SERPENTS_GUILE, { power = power, duration = 60, origin = player, silent = true })
            effect = player:getStatusEffect(xi.effect.SERPENTS_GUILE)
            if effect then
                for _, entry in ipairs(support[which]) do
                    effect:addMod(entry[1], math.floor(entry[2] * power / 100))
                end
            end
        end
    end
end

-- Somebody of the army who isn't on the field, neither standing nor lying
local function freeSoldiers(battle)
    local army = armies[battle.army]
    local free = {}
    for _, group in ipairs({ army.squads, army.kin }) do
        for _, range in ipairs(group) do
            for number = range[1], range[2] do
                if not utils.contains(number, army.pets) and not unit(number):isSpawned() then
                    table.insert(free, number)
                end
            end
        end
    end

    return utils.shuffle(free)
end

xi.siege.battleTick = function()
    local battle = xi.siege.battle
    if not battle then
        return
    end

    local now     = GetSystemTime()
    local players = defenders()

    for _, player in pairs(players) do
        join(player)
    end

    -- The city can't be left to itself for long
    battle.empty = #players == 0 and battle.empty or now
    if now - battle.empty > patience then
        xi.siege.finish(math.randomInt(1, 100) <= 15 * #standingGenerals())
        return
    end

    -- A new wave when the last one has thinned out
    local alive = 0
    for _, own in pairs(battle.units) do
        alive = alive + (own.extra and 0 or 1)
    end

    local wave = battle.size
    local entered = false
    local due     = #battle.queue > 0 and now >= battle.next and (alive <= wave * 0.5 or now >= battle.next + 90)
    local free    = due and battle.swarm > 1 and freeSoldiers(battle) or {}
    if due and (battle.swarm == 1 or #free >= math.min(wave, #battle.queue) * 0.5) then
        entered = true
        for _ = 1, math.min(wave, #battle.queue) do
            local entry = battle.queue[1]
            local id    = entry.id
            while not id or unit(id):isSpawned() do
                id = table.remove(free)
                if not id then
                    break
                end
            end

            if not id then
                break
            end

            table.remove(battle.queue, 1)
            entry.id = id
            enter(battle, entry)
        end

        -- With a hundred others around somebody always shouts. Alone you would have to guess
        battle.wave  = battle.wave + 1
        battle.waves = math.max(battle.waves, battle.wave)
        for _, player in pairs(players) do
            say(player, string.format('Wave %d of %d: the enemy is at the %s.', battle.wave, battle.waves, armies[battle.army].gateName))
        end

        battle.next   = now + 15
        battle.health = battle.health or 0
        for number, own in pairs(battle.units) do
            if not own.counted then
                own.counted   = true
                battle.health = battle.health + unit(number):getMaxHP()
            end
        end
    end

    -- Generals that fell since the last look
    battle.down    = battle.down or {}
    local standing = standingGenerals()
    for _, general in ipairs(generals) do
        local mob = unit(general.id)
        if not isCaptive(general) and not battle.down[general.id] and mob and not mob:isAlive() then
            battle.down[general.id] = true
            showSeals(#standing)
            addMorale(battle, -15)
            for _, player in pairs(players) do
                player:messageSpecial(general.text)
                if #standing == 0 then
                    showHall(true)
                    player:messageSpecial(7822) -- All forces to the Hall of Binding!
                end
            end
        end
    end

    countLosses(battle)

    if directAttackers(battle, standing) then
        xi.siege.finish(false)
        return
    end

    directAllies(battle)
    giveSupport(battle)

    if now >= (battle.shown or 0) then
        battle.shown = now + 5
        showBars(battle)
    end

    -- They withdraw when hardly anybody is left, or after an hour
    if (#battle.queue == 0 and not entered and alive <= math.floor(battle.total * 0.1)) or now >= battle.ends then
        xi.siege.finish(true)
    end
end

-----------------------------------
-- LSB calls these for every monster and ally of Besieged
-----------------------------------
local function numberOf(mob)
    return bit.band(mob:getID(), 0xFFF)
end

xi.besieged.onMobInitialize = function(mob)
    mob:addListener('TAKE_DAMAGE', 'SIEGE_DAMAGE', function(mobArg, damage, attacker)
        local battle = xi.siege.battle
        local master = attacker and (attacker:getMaster() or attacker)
        if battle and master and master:isPC() and battle.players[master:getID()] then
            local own  = battle.players[master:getID()]
            own.damage = own.damage + math.max(0, damage)
        end
    end)
end

xi.besieged.onMobSpawn = function(mob)
end

local function onUnitDeath(mob, player)
    local battle = xi.siege.battle
    local number = numberOf(mob)
    local own    = battle and battle.units[number]
    if not own then
        return
    end

    battle.units[number] = nil
    if own.extra then
        return
    end

    battle.beaten = battle.beaten + 1
    addMorale(battle, 100 / battle.total * (player and 2 or 0.7)) -- your own work counts for more. A GUESS

    for _, player in pairs(defenders()) do
        local entry = battle.players[player:getID()]
        if entry and player:checkDistance(mob) <= 50 then
            entry.kills = entry.kills + 1
            if entry.kills % 5 == 0 then
                giveItems(player, 2, entry)
            end
        end
    end

    -- On retail 80 for the captain and 200 for the leader when the most was 1,450
    if own.rank then
        battle.bonus = battle.bonus + (own.rank == 'captain' and 5 or 13)
    end
end

xi.siege.onUnitDeath = onUnitDeath

-- Called for every player who had a part in it, and once without one
xi.besieged.onMobDeath = function(mob, player, optParams)
    onUnitDeath(mob, player)
end

xi.besieged.onMobDespawn = function(mob)
    if xi.siege.battle then
        xi.siege.battle.units[numberOf(mob)] = nil
    end
end

-- Helpers come when their captain is in trouble
xi.siege.bringHelpers = function(battle, number)
    local army = armies[battle.army]
    local own  = battle.units[number]
    local mob  = unit(number)
    if not own or own.called or not mob:isAlive() then
        return
    end

    own.called = true
    local list = { unpack(army.helpers[number] or {}) }

    -- BG-Wiki: the captain of level 8 calls the big one, only at a strength of 200 or more
    if number == army.captains[8] and battle.march.force >= 200 then
        table.insert(list, army.summoned)
    end

    for _, helper in ipairs(list) do
        local pet = unit(helper)
        if pet and not pet:isSpawned() then
            pet:setSpawn(mob:getXPos() + 1, mob:getYPos(), mob:getZPos() + 1, 0)
            if helper == army.summoned then
                special(pet)
            end

            SpawnMob(pet:getID())
            prepare(pet, battle.level)
            if helper == army.summoned then
                strengthen(pet, leaderHP)
            end

            if mob:getTarget() then
                pet:updateEnmity(mob:getTarget())
            end

            battle.units[helper] = { goal = own.goal, rank = helper == army.summoned and 'summoned' or nil, extra = true, moved = GetSystemTime(), x = pet:getXPos(), z = pet:getZPos(), counted = true }
        end
    end
end

local function callHelpers(battle)
    for number, own in pairs(battle.units) do
        if own.rank == 'captain' and not own.called and unit(number):getHPP() < 60 then
            xi.siege.bringHelpers(battle, number)
            return
        end
    end
end

-----------------------------------
-- The clock
-----------------------------------
local function firstTime()
    for armyId, _ in pairs(armies) do
        if get('Ready' .. armyId) == 0 then
            nextReady(armyId, armyId * 4 - 2, armyId * 4) -- a first army within hours, not days
        end
    end

    defence()
    prisoners.prepare()
    if not xi.siege.battle then
        showHall(xi.candescence.getHolder() ~= stronghold.AL_ZAHBI)
        showSeals(0)
    end
end

local function mercenaryAround()
    local found = false
    eachPlayer(function(player)
        found = found or xi.besieged.getMercenaryRank(player) > 0
    end)

    return found
end

xi.siege.setOut = function(armyId)
    local army = armies[armyId]
    if
        not army or
        xi.siege.battle or
        not xi.besieged.isOn() or
        get('Marching') ~= 0 or
        xi.candescence.getHolder() ~= stronghold.AL_ZAHBI
    then
        return false
    end

    set('Arrives', GetSystemTime() + math.randomInt(army.minutes[1] * 60, army.minutes[2] * 60))
    set('Waiting', 0)
    set('Marching', armyId)
    announce(line.MARCH + armyId, string.format('The %s are on the move.', army.name))
    return true
end

-----------------------------------
-- The Siege Officer, not retail: the settings without a GM command. He stands at the entrance from Whitegate
-----------------------------------
local officerAt = { 107, -2, 43.5, 6 }

-- What the Imperial Gate Guards wear (Falzuuk). LSB would cut the numbers short in the look itself
local uniform =
{
    [xi.slot.HEAD]  = 0x10AE,
    [xi.slot.BODY]  = 0x20AB,
    [xi.slot.HANDS] = 0x30AB,
    [xi.slot.LEGS]  = 0x40AB,
    [xi.slot.FEET]  = 0x50AB,
    [xi.slot.MAIN]  = 0x615D,
    [xi.slot.SUB]   = 0x7000,
}

local numbers   = { { 'Normal', 1 }, { 'Double', 2 }, { 'Triple', 3 } }

local function strengths()
    if xi.siege.highest() <= eraMarch then
        return { { 'As usual', 0 }, { 'Level 5 or more', 5 }, { 'Level 8', 8 } }
    end

    return { { 'As usual', 0 }, { 'Level 5 or more', 5 }, { 'Level 9 or more', 9 }, { 'Level 13', 13 } }
end

-- The game shows about 150 letters in all. A menu can't follow another at once
local function menu(player, title, options)
    player:timer(50, function(playerArg)
        playerArg:customMenu({ title = title, options = options })
    end)
end

local function choose(player, title, list, now, action)
    local options = {}
    for _, entry in ipairs(list) do
        table.insert(options, { entry[1], function(playerArg)
            action(entry[2])
            say(playerArg, string.format('%s: %s, from the next battle.', title, string.lower(entry[1])))
        end })
    end

    local current = 'other'
    for _, entry in ipairs(list) do
        current = entry[2] == now and string.lower(entry[1]) or current
    end

    menu(player, string.format('%s (now: %s)', title, current), options)
end

xi.siege.onOfficer = function(player)
    if xi.coop and xi.coop.isGuest and xi.coop.isGuest(player) then
        xi.siege.report(player)
        return
    end

    player:customMenu({
        title   = 'Besieged settings',
        options =
        {
            { 'Number of enemies', function(playerArg)
                choose(playerArg, 'Enemies', numbers, math.max(1, get('Swarm')), xi.siege.setSwarm)
            end },
            { 'Strength of the army', function(playerArg)
                choose(playerArg, 'Strength', strengths(), math.min(get('Hard'), xi.siege.highest()), xi.siege.setHard)
            end },
            { 'How things stand', function(playerArg)
                xi.siege.report(playerArg)
            end },
            { 'Nothing', function()
            end },
        },
    })
end

-- Made once. Away during a battle, like everybody who doesn't fight
local function officer()
    local npc = xi.siege.officer and GetNPCByID(xi.siege.officer)
    if not npc then
        npc = GetZone(city):insertDynamicEntity({
            objtype    = xi.objType.NPC,
            name       = 'Siege_Officer',
            packetName = 'Siege Officer',
            look       = '0x0100080100000000000000000000000000000000', -- a Hume. His clothes follow
            x          = officerAt[1],
            y          = officerAt[2],
            z          = officerAt[3],
            rotation   = officerAt[4],
            widescan   = 1,
            onTrigger  = function(player, npcArg)
                xi.siege.onOfficer(player)
            end,
        })

        if not npc then
            return
        end

        for slot, model in pairs(uniform) do
            npc:setModelId(model, slot)
        end

        xi.siege.officer = npc:getID()
    end

    local status = xi.siege.battle and xi.status.DISAPPEAR or xi.status.NORMAL
    if npc:getStatus() ~= status then
        npc:setStatus(status)
    end
end

-- Besieged was switched off: whatever was going on is over. The Candescence and every prisoner are home again, so no
-- service stays closed. The defences in a row stay for the day it is switched on again
local function standDown()
    if xi.siege.stoodDown or not GetZone(city) then
        return
    end

    xi.siege.stoodDown = true
    if xi.candescence.getHolder() ~= stronghold.AL_ZAHBI then
        xi.candescence.setHolder(stronghold.AL_ZAHBI)
    end

    for index = 1, #prisoners.list do
        if prisoners.isAway(index) then
            prisoners.release(index, true)
        end
    end

    if get('Marching') ~= 0 then
        set('Marching', 0)
        set('Waiting', 0)
        set('Arrives', 0)
    end
end

xi.siege.clock = function()
    if not xi.besieged.isOn() then
        standDown()
        return
    end

    xi.siege.stoodDown = nil

    if not xi.siege.ready then
        if not GetZone(city) then
            return
        end

        firstTime()
        xi.siege.ready = true
    end

    officer()

    if xi.siege.battle then
        xi.siege.battleTick()
        if xi.siege.battle then
            callHelpers(xi.siege.battle)
        end

        return
    end

    local now = GetSystemTime()
    if now < (xi.siege.look or 0) then
        return
    end

    xi.siege.look = now + 10
    prisoners.homecoming()

    -- wiki.ffo.jp: 1 a day in Vana'diel, up to 150
    if get('Day') ~= VanadielUniqueDay() then
        set('Day', VanadielUniqueDay())
        if defence() < 150 then
            SetServerVariable('[Besieged]ImperialDefense', defence() + 1)
        end
    end

    -- The hall closes when the Candescence is back
    local holder = xi.candescence.getHolder()
    if holder ~= xi.siege.lastHolder then
        xi.siege.lastHolder = holder
        showHall(holder ~= stronghold.AL_ZAHBI)
    end

    local marching = get('Marching')
    if holder ~= stronghold.AL_ZAHBI or (marching ~= 0 and not armies[marching]) then
        if marching ~= 0 then
            set('Marching', 0)
            set('Waiting', 0)
            set('Arrives', 0)
        end

        return
    end

    if marching > 0 then
        if now < get('Arrives') then
            return
        elseif #defenders() > 0 then
            xi.siege.start(marching)
        elseif not mercenaryAround() then
            -- Nobody is in the region. A returning mercenary gets the full
            -- grace period, even if the clock advanced during a shutdown.
            if get('Waiting') ~= 0 then
                set('Waiting', 0)
            end
        elseif get('Waiting') == 0 then
            set('Waiting', now + patience)
            announce(line.ARRIVED + marching, string.format('The %s have breached the Balrahn Defense Line!', armies[marching].name))
        elseif now >= get('Waiting') then
            fightAlone(marching)
        end

        return
    end

    if not mercenaryAround() then
        return
    end

    for armyId, _ in pairs(armies) do
        if now >= get('Ready' .. armyId) then
            xi.siege.setOut(armyId)
            return
        end
    end
end

-- Archaic Mirrors make the armies grow. Without one it takes longer (how much is a GUESS)
xi.siege.onMirrorBroken = function(zoneId)
    for armyId, place in pairs(prisoners.places) do
        if place.zone == zoneId then
            set('Ready' .. armyId, math.max(GetSystemTime(), get('Ready' .. armyId)) + 2 * 60 * 60)
        end
    end
end

-- Registered by the module alongside the existing XIFO death hooks.
xi.siege.onMobDeathEx = function(mob)
    if mob:getName() == 'Archaic_Mirror' and mob:getLocalVar('[Siege]Broken') == 0 then
        mob:setLocalVar('[Siege]Broken', 1)
        xi.siege.onMirrorBroken(mob:getZoneID())
    end
end

-- What the region map of the game shows. The map module asks for this when sending a packet.
-- Orders: data/enums/al_zahbi_orders.yaml and beastman_orders.yaml
xi.siege.map = function()
    if not xi.besieged.isOn() then
        return nil
    end

    local holder   = xi.candescence.getHolder()
    local marching = get('Marching')
    local battle   = xi.siege.battle
    local march    = xi.siege.march()
    local now      = GetSystemTime()
    local result   = { holder, battle and 0 or holder > 0 and 3 or marching > 0 and 1 or 2 }

    for armyId = 1, 3 do
        local rest, ready = get('Rest' .. armyId), get('Ready' .. armyId)
        local grown       = ready > rest and math.max(0, math.min(1, (now - rest) / (ready - rest))) or 0
        local force       = math.floor(march.force * (0.5 + 0.5 * grown))
        local orders      = force >= 100 and 5 or 0
        if holder == armyId then
            orders = 4
            force  = march.force
        elseif battle and battle.army == armyId then
            orders = 2
            force  = march.force
        elseif holder == stronghold.AL_ZAHBI and marching == armyId then
            orders = 1
            force  = march.force
        end

        local mirrors = 0
        local zone    = GetZone(prisoners.places[armyId].zone)
        for _, mirror in pairs(zone and zone:queryEntitiesByName('Archaic_Mirror') or {}) do
            mirrors = mirrors + (mirror:isAlive() and 1 or 0)
        end

        table.insert(result, orders)
        table.insert(result, force)
        table.insert(result, force >= 100 and march.level or 0)
        table.insert(result, math.min(15, mirrors))
        table.insert(result, math.min(15, prisoners.count(armyId)))
    end

    return result
end

-- What !besieged shows
xi.siege.report = function(player)
    local march = xi.siege.march()
    say(player, string.format('Defences in a row: %d. The next march is of level %d. Victories %d, defeats %d. Imperial Defense %d.', get('Wins'), march.level, get('Victories'), get('Defeats'), defence()))
    if get('Hard') > 0 then
        say(player, string.format('The hard mode is on: every army is at least of level %d.', math.min(get('Hard'), xi.siege.highest())))
    end

    if get('Swarm') > 1 then
        say(player, string.format('The swarm mode is on: %d times the attackers.', get('Swarm')))
    end

    local marching = get('Marching')
    for armyId, army in pairs(armies) do
        local left = get('Ready' .. armyId) - GetSystemTime()
        if xi.siege.battle and xi.siege.battle.army == armyId then
            say(player, string.format('%s: attacking Al Zahbi.', army.name))
        elseif xi.candescence.getHolder() == armyId then
            say(player, string.format('%s: holding the Astral Candescence.', army.name))
        elseif armyId == marching then
            say(player, string.format('%s: marching, %d minutes to go.', army.name, math.max(0, math.ceil((get('Arrives') - GetSystemTime()) / 60))))
        else
            say(player, string.format('%s: %s.', army.name, left <= 0 and 'ready to march' or string.format('ready in %d hours', math.ceil(left / 3600))))
        end
    end

    for index, person in ipairs(prisoners.list) do
        local captor = get('Captor' .. index)
        if captor > 0 then
            say(player, string.format('%s is a prisoner in %s.', person.name, prisoners.places[captor].name))
        elseif prisoners.isAway(index) then
            say(player, string.format('%s is on the way home.', person.name))
        end
    end
end

-- For the command and the tests
xi.siege.armies    = armies
xi.siege.generals  = generals
xi.siege.posts     = posts
xi.siege.marches   = marches
xi.siege.hall      = hall
xi.siege.gates     = gates
xi.siege.hallDoors = hallDoors
xi.siege.seals     = seals
xi.siege.defence   = defence
xi.siege.alone     = fightAlone
