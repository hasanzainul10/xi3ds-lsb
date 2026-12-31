-----------------------------------
-- XI: Forever Offline comforts (2026-11-22). Off by default (the era); switched on in the launcher, Rules > Comforts.
--   main.CASKET_SHOW_CODE (Dugahst): a locked treasure casket tells your party its combination when you touch it.
--     The lock game itself is unchanged: enter the number and it opens.
--   main.GUILD_SHOPS_ALWAYS_STOCKED (delukard): guild shops never run out. Each item a shop stocks is back at its usual
--     daily amount every time you open the shop or buy, and items that were sold out at the start of the day are
--     offered anyway. Prices are the game's own.
--   map.FULL_MERITS (PTgamerguy, Ricc) is in the C++ (merit.cpp): no per-group merit caps.
--   main.PLAYER_DAMAGE_TAKEN_MULTIPLIER (Poptart; experimental): the damage players and squad mates take, as a
--     multiplier (0.5 = half, 2 = double). Put on with the game's own "damage taken" stats that have no cap (the ones
--     gear does not use), so it does not eat into the -50% that gear can give.
--   main.GUILD_SHOPS_ALWAYS_OPEN (Dugahst; the user: on by default): guild shops have no closing hours and no weekly
--     holiday. Off = the era's hours (and the holiday, when main.GUILD_SHOP_HOLIDAYS is on).
--   main.ANCESTRY_MOOGLES (Yenkei; off by default): the Ancestry Moogles are there (zoneutils.cpp) and change your race,
--     face, hair and size for free, as often as you like (no 14-day wait, no paid eligibility).
--   main.DIG_SKILL_RATE (delukard; 1 = the era): scales the digging experience each find gives
--     (xi.chocoboDig.experiencePerItem, the Phoenix digging module), so digging skill rises faster.
--   main.TREASURE_WAIT_MULTIPLIER (Rysan, Frost; 1 = the era): scales the 15-60 minute "illusion" wait after a chest or
--     coffer is opened (main.CHEST_/COFFER_MIN/MAX_ILLUSION_TIME). 0 = every chest and coffer gives its loot.
--   main.TRADEABLE_DROPS (Hurami, 2026-12-01; off = as before): a monster drop that Square Enix later made Rare/Ex comes
--     as the item it was before (the same stats and look, but you can trade it, bazaar it, sell it): Bounding Boots ->
--     Leaping Boots, Empress Hairpin -> Emperor Hairpin and the others in TRADEABLE below. Monster drops only (mob
--     death, mob_entity.cpp calls xi.lootSwap); not for Hardcore or Randomized characters (their rules stay as they are).
--   main.LEVEL_CAPS_OFF (Ricc, 2026-12-17; off by default): level caps do nothing. A capped fight or area still puts
--     its Level Restriction on you (and still takes your buffs off, as the game does on the way in), but your level,
--     gear and squad stay as they are. Not for Hardcore, Randomized or Era characters, and not for Horro's goo.
--   main.SIGNET_NEVER_EXPIRES (blitz, 2026-12-17; off by default): Signet, Sanction and Sigil do not run out. They stay
--     until another one replaces them. Not for Hardcore, Randomized or Era characters.
--   Always on (no switch): Castle Oztroja's top-floor brass door stays open twice as long once its four torches are
--     lit (Hasuko, 2026-12-17: too tight on foot without Flee for the limit break crest).
-----------------------------------
require('modules/module_utils')
require('scripts/globals/caskets')
require('scripts/globals/guild_shops')
require('scripts/globals/ancestry_moogle')
require('scripts/effects/level_restriction')
require('scripts/effects/signet')
require('scripts/effects/sanction')
require('scripts/effects/sigil')
-----------------------------------
local m = Module:new('comforts')

local function on(name)
    local v = xi.settings and xi.settings.main and xi.settings.main[name]
    return v == true or (type(v) == 'number' and v ~= 0)
end

-- Tradeable drops ---------------------------------------------------------------
-- the Rare/Ex drop -> the item it was before (same equipment row, same stats; found by comparing item_equipment,
-- item_weapon and item_mods, kept to the ones a monster drops)
local TRADEABLE = {
    [15351] = 13014,   -- Bounding Boots -> Leaping Boots (Leaping Lizzy)
    [15224] = 12486,   -- Empress Hairpin -> Emperor Hairpin
    [15515] = 13056,   -- Peacock Amulet -> Peacock Charm
    [15899] = 13189,   -- Velocious Belt -> Speed Belt
    [15551] = 13514,   -- Shikaree Ring -> Archer's Ring
    [27456] = 15322,   -- Crier's Gaiters -> Herald's Gaiters
    [18714] = 17187,   -- Valis Bow -> Eurytos Bow
    [18752] = 17472,   -- Retaliators -> Cross-Counters
    [15736] = 14080,   -- Trotter Boots -> Strider Boots (Simurgh; Syfin, game-bugs 2026-12-25: the first pass
                       -- paired Trotter with Areion Boots and dropped it)
}
xi.comfortsTradeable = TRADEABLE

xi.lootSwap = function(player, itemId)
    if not on('TRADEABLE_DROPS') then
        return nil
    end

    if player and xi.hardcore and type(xi.hardcore.mode) == 'function' then
        local ok, mode = pcall(xi.hardcore.mode, player)
        if ok and mode ~= nil and mode ~= 0 then
            return nil
        end
    end

    return TRADEABLE[itemId]
end

-- Treasure caskets ------------------------------------------------------------
m:addOverride('xi.caskets.onTrigger', function(player, npc)
    if
        on('CASKET_SHOW_CODE') and
        npc:getLocalVar('[caskets]LOCKED') == 1 and
        player:getLeaderID() == npc:getLocalVar('[caskets]PARTYID')
    then
        local code = npc:getLocalVar('[caskets]CORRECT_NUM')
        if code >= 10 and code <= 99 then
            player:printToPlayer(string.format('The lock\'s combination is %d.', code), xi.msg.channel.SYSTEM_3)
        end
    end

    return super(player, npc)
end)

-- Guild shops -----------------------------------------------------------------
-- the shop's own state (scripts/globals/guild_shops.lua keeps it in xi.guildShops.state, by the shared shop's name)
local function refill(npc)
    if not on('GUILD_SHOPS_ALWAYS_STOCKED') or xi.data == nil or xi.data.guildShops == nil then
        return
    end

    local name  = npc:getName()
    local cfg   = xi.data.guildShops[name]
    local canon = (cfg and cfg.sharedStock) or name
    local shop  = xi.data.guildShops[canon]
    local state = xi.guildShops.state and xi.guildShops.state[canon]
    if shop == nil or state == nil or state.items == nil then
        return
    end

    for _, item in ipairs(shop.stock or {}) do
        local now = state.items[item.id]
        -- only what the guild stocks itself (not pieces it only resells when players sell them to it)
        if now ~= nil and ((item.initial or 0) > 0 or (item.restockRate or 0) > 0) then
            local full = (item.targetStock or 0) > 0 and item.targetStock or (item.maxStock or 0)
            if full > 0 and now.stock < full then
                now.stock = full
            end

            now.offered = full > 0 or now.offered
        end
    end
end

m:addOverride('xi.guildShops.onBuyList', function(player, npc)
    if not on('GUILD_SHOPS_ALWAYS_STOCKED') then
        return super(player, npc)
    end

    super(player, npc) -- (rolls the shop to today first)
    refill(npc)
    return super(player, npc)
end)

m:addOverride('xi.guildShops.onPlayerBuy', function(player, npc, itemId, quantity)
    refill(npc)
    return super(player, npc, itemId, quantity)
end)

-- Damage taken -----------------------------------------------------------------
-- The four uncapped "damage taken" stats (physical, magic, breath, ranged): 10000 = 100%. What was put on is kept on
-- the entity itself (plus 20000, as these numbers cannot be negative), so it is put on once and follows a change of
-- the setting; a new entity (a zone line, a mate called again) starts clean and gets it again.
local DAMAGE_TAKEN = { 'UDMGPHYS', 'UDMGMAGIC', 'UDMGBREATH', 'UDMGRANGE' }

xi.comforts = xi.comforts or {}
xi.comforts.damageTaken = function(entity)
    local rate = tonumber(xi.settings.main.PLAYER_DAMAGE_TAKEN_MULTIPLIER) or 1
    rate = math.max(0.1, math.min(3, rate))
    local want  = math.floor((rate - 1) * 10000 + 0.5)
    local saved = entity:getLocalVar('XIFO_DMG_TAKEN')
    local have  = saved == 0 and 0 or saved - 20000
    if have == want then
        return 0
    end

    for _, name in ipairs(DAMAGE_TAKEN) do
        local id = xi.mod[name]
        if id ~= nil then
            entity:addMod(id, want - have)
        end
    end

    entity:setLocalVar('XIFO_DMG_TAKEN', want + 20000)
    return want - have
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    pcall(xi.comforts.damageTaken, player)
    return result
end)

-- Always open: the hours and the holiday live in the shop data (scripts/data/guild_shops.lua), which every check in
-- guild_shops.lua and the game's own "open" answer read. Open from 0 to 24 with no holiday is open all the time. The
-- setting is read when the servers start, so the data is changed once, the first time a guild shop is used.
local openedAllDay = false
local function alwaysOpen()
    if openedAllDay or not on('GUILD_SHOPS_ALWAYS_OPEN') or xi.data == nil or xi.data.guildShops == nil then
        return
    end

    openedAllDay = true
    for _, shop in pairs(xi.data.guildShops) do
        if type(shop) == 'table' and type(shop.hours) == 'table' then
            shop.hours   = { 0, 24 }
            shop.holiday = nil
        end
    end
end

m:addOverride('xi.guildShops.onTrigger', function(player, npc)
    alwaysOpen()
    return super(player, npc)
end)

-- Ancestry Moogles --------------------------------------------------------------
m:addOverride('xi.ancestryMoogle.onTrigger', function(player, npc)
    -- (2026-11-26, Ruri: the Windurst Walls moogle froze the game) The era game files hold Windurst Walls' events as
    -- they were numbered before the November 2026 game update, which moved this moogle's number by one. Its window
    -- is then looked up under the wrong NPC and the game waits for it for good. Until the era files catch up, this
    -- one moogle only says where the working ones are. (Port Bastok's and Port San d'Oria's numbers did not move.)
    -- (2026-11-28) back on: the launcher gives the era event files the November numbers at PLAY (launcher_era_shift.py)
    if false and player:getZoneID() == xi.zone.WINDURST_WALLS then
        player:printToPlayer('This Ancestry Moogle is out of order for now (the era game files). ' ..
            'The Ancestry Moogles in Port Bastok and Port San d\'Oria can help you.', xi.msg.channel.SYSTEM_3)
        return
    end

    if on('ANCESTRY_MOOGLES') then
        local now = GetSystemTime()
        player:setCharVar('[RaceChange]Last', 0)                          -- no 14-day wait
        if player:getCharVar('[RaceChange]Eligible') <= now + 600 then
            player:setCharVar('[RaceChange]Eligible', now + 3600, now + 3600) -- the service, free (an hour to use it)
        end
    end

    return super(player, npc)
end)

-- Treasure chest and coffer wait ------------------------------------------------
do
    local main = xi.settings and xi.settings.main
    if main then
        local keys = { 'CHEST_MIN_ILLUSION_TIME', 'CHEST_MAX_ILLUSION_TIME', 'COFFER_MIN_ILLUSION_TIME', 'COFFER_MAX_ILLUSION_TIME' }
        xi.comfortsTreasureBase = xi.comfortsTreasureBase or {}            -- the values before scaling (a reload scales once)
        local scale = tonumber(main.TREASURE_WAIT_MULTIPLIER) or 1
        scale = math.max(0, scale)
        for _, key in ipairs(keys) do
            local base = xi.comfortsTreasureBase[key] or tonumber(main[key])
            if base then
                xi.comfortsTreasureBase[key] = base
                main[key] = math.floor(base * scale)
            end
        end
    end
end

-- Chocobo digging skill speed -----------------------------------------------------
do
    local main = xi.settings and xi.settings.main
    local per  = xi.chocoboDig and xi.chocoboDig.experiencePerItem
    if main and type(per) == 'table' then
        xi.comfortsDigBase = xi.comfortsDigBase or {}                     -- the values before scaling (a reload scales once)
        local scale = math.max(0, tonumber(main.DIG_SKILL_RATE) or 1)
        for rank, base in pairs(per) do
            base = xi.comfortsDigBase[rank] or base
            xi.comfortsDigBase[rank] = base
            per[rank] = math.floor(base * scale + 0.5)
        end
    end
end

-- Hardcore, Randomized and Era characters keep their own rules; a squad mate that is a character follows its owner's
local function lockedCharacter(entity)
    if entity == nil or xi.hardcore == nil or type(xi.hardcore.mode) ~= 'function' then
        return false
    end

    local who = entity
    if xi.recruits ~= nil and type(xi.recruits.ownerOf) == 'function' then
        local okO, ownerId = pcall(xi.recruits.ownerOf, entity:getID())
        if okO and ownerId ~= nil then
            local okP, owner = pcall(GetPlayerByID, ownerId)
            who = okP and owner or nil
            if who == nil then
                return true -- (its owner is not here to ask: the era's way)
            end
        end
    end

    local ok, mode = pcall(xi.hardcore.mode, who)
    return ok and mode ~= nil and mode ~= 0
end

xi.comfortsLocked = lockedCharacter -- (custom/late/helm_remedy.lua asks it too)

-- Level caps off ------------------------------------------------------------------
-- (Ricc, 2026-12-17; the owner: "a level cap off switch, off by default, in Comforts") every cap comes through the Level
-- Restriction effect, whoever puts it on (battlefields and capped areas in the C++, Promyvion, Pso'Xja and the mission
-- fights in Lua), so the effect itself is where it is switched off: it is still gained and lost as always, it just does
-- not lower the level. Horro's goo (level 1, horros_visit.lua) is a game of its own and stays.
xi.comfortsNoLevelCap = function(target, effect)
    if not on('LEVEL_CAPS_OFF') or target == nil or target:getObjType() ~= xi.objType.PC then
        return false
    end

    local okP, power = pcall(function() return effect:getPower() end)
    if not okP or (tonumber(power) or 0) <= 1 or target:getCharVar('Horro_Goo') == 1 then
        return false
    end

    return not lockedCharacter(target)
end

m:addOverride('xi.effects.level_restriction.onEffectGain', function(target, effect)
    local okN, skip = pcall(xi.comfortsNoLevelCap, target, effect)
    if okN and skip == true then
        pcall(function()
            target:printToPlayer(string.format('Level caps are off in this world: this one (level %d) does not lower your level.', effect:getPower()),
                xi.msg.channel.SYSTEM_3)
        end)
        return
    end

    super(target, effect)
end)

-- Signet, Sanction and Sigil never run out -------------------------------------------
-- (blitz, 2026-12-17) with the switch on, the three stay until another one replaces them: their time is taken off when
-- they are gained (also when a character with one logs in, which changes nothing the second time). Switched off again,
-- one that was made endless stays so until it is replaced.
xi.comfortsEndlessSignet = function(target, effect)
    if not on('SIGNET_NEVER_EXPIRES') or target == nil or target:getObjType() ~= xi.objType.PC or lockedCharacter(target) then
        return false
    end

    effect:setDuration(0)
    return true
end

for _, name in ipairs({ 'signet', 'sanction', 'sigil' }) do
    m:addOverride('xi.effects.' .. name .. '.onEffectGain', function(target, effect)
        super(target, effect)
        pcall(xi.comfortsEndlessSignet, target, effect)
    end)
end

-- Castle Oztroja: the top-floor brass door stays open twice as long -----------------------
-- (Hasuko, 2026-12-17; the owner: "natively have that door open for double the time") the four torch stands _m72-_m75
-- open the brass door _477 once all are lit: 35 seconds on retail, with the torches going out 4 seconds later. Too tight
-- on foot without Flee (hardcore characters walk at the base speed and have no auction house for Powder Boots).
xi.comfortsOztrojaDoor = { door = 70, torches = 74 }
for _, stand in ipairs({ '_m72', '_m73', '_m74', '_m75' }) do
    m:addOverride('xi.zones.Castle_Oztroja.npcs.' .. stand .. '.onEventFinish', function(player, csid, option, npc)
        if option ~= 1 then
            return
        end

        local ID = zones[xi.zone.CASTLE_OZTROJA]
        local brassDoor = GetNPCByID(ID.npc.BRASS_DOOR_FLOOR_4_H7)
        if brassDoor and brassDoor:getAnimation() == xi.animation.CLOSE_DOOR then
            brassDoor:openDoor(xi.comfortsOztrojaDoor.door)
            for i = 2, 5 do
                local torch = GetNPCByID(ID.npc.BRASS_DOOR_FLOOR_4_H7 + i)
                if torch then
                    torch:setAnimation(xi.animation.CLOSE_DOOR)
                    torch:openDoor(xi.comfortsOztrojaDoor.torches)
                end
            end
        else
            GetNPCByID(ID.npc.BRASS_DOOR_FLOOR_4_H7 + 2):openDoor()
        end
    end)
end

return m
