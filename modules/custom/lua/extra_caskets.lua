-----------------------------------
-- Extra caskets: Treasure Caskets in the areas that have none on retail (Ghelsba, Giddeus, Palborough, Davoi,
-- Beadeaux, Castle Oztroja, the Chains of Promathia and Aht Urhgan areas, ...). The areas that already have
-- caskets keep the game's own ones (and casket_tweaks.lua); this file never touches them.
--
-- These areas have no casket in the game files, so the chest is made by the server, at the monster's body:
--   - same chance as the normal caskets (CASKET_DROP_RATE in the launcher), same loot, gil and golden super casket
--   - only you and your party can open it, and it disappears after 3 minutes
--   - no number-guessing lock (there is no lock window in these areas): touching it opens it, the items go to
--     the treasure pool and the gil to whoever opened it.
--   - (2026-12-24, Xombie in Palborough Mines; Hurami: yes) the launcher's RULES > Comforts "Blue caskets hold
--     everyday items" covers these caskets too. Off (the era): a blue one holds temporary items, like the game's
--     own blue caskets, and they go straight to whoever opens it (temporary items cannot wait in the treasure
--     pool). Brown and golden caskets are the same either way.
-- GM test: !extracasket   spawns one at your feet (in any area).
-----------------------------------
require('modules/module_utils')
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
local m = Module:new('extra_caskets')

-- Settings you can change ---------------------------------------------------
local BROWN_CHANCE = 0.15                          -- brown casket (weapons and armor) instead of blue
local SUPER_CHANCE = 0.05                          -- golden super casket (one cosmetic piece)
local LIFETIME     = 3 * 60                        -- seconds before an unopened casket disappears
local MAX_PER_ZONE = 6                             -- at most this many extra caskets in one area at a time

local BLUE_COUNTS  = { 1, 1, 2, 1, 2, 1, 3, 1, 2, 1 }
local BROWN_COUNTS = { 1, 1, 2, 1, 1, 2, 1, 3, 1, 1 }
local BASE_GIL     = 100
local BLUE_GIL     = { 10, 20 }
local BROWN_GIL    = { 15, 30 }
local SUPER_GIL    = { 30, 60 }
local GIL_SCALE    = 1.0

-- "Blue caskets hold everyday items" off: the temporary items of a blue casket. These areas have no list of their
-- own, so the list is the game's own (scripts/globals/casket_loot.lua) for an area of the monster's level.
local TEMP_COUNTS  = { 1, 3, 1, 2, 1, 2, 1, 1, 3, 1, 2, 1 }   -- how many, as the game's own blue caskets
local TEMP_BANDS   =                               -- up to this monster level: this area's temporary items
{
    {  14, 'WEST_RONFAURE' },                      -- Potion, Ether, Antidote, ...
    {  24, 'VALKURM_DUNES' },
    {  39, 'JUGNER_FOREST' },                      -- Potion +2 and +3, Hi-Potion, Super Ether, ...
    {  49, 'QUFIM_ISLAND' },                       -- Hi-Potion +1 to +3, Hi-Ether, ...
    {  59, 'EASTERN_ALTEPA_DESERT' },              -- X-Potion, Super Ether, ...
    { 255, 'CAPE_TERIGGAN' },                      -- X-Potion +1, Super Ether +1, Hi-Elixir, ...
}

-- The areas (lower-case zone names) that have no caskets of their own
local ZONES = {}
for name in ([[
altaieu alzadaal_undersea_ruins arrapago_reef attohwa_chasm aydeewa_subterrane batallia_downs_s beadeaux
beadeaux_s beaucedine_glacier_s bhaflau_thickets bibiki_bay caedarva_mire carpenters_landing castle_oztroja
castle_oztroja_s castle_zvahl_baileys castle_zvahl_baileys_s castle_zvahl_keep castle_zvahl_keep_s
ceizak_battlegrounds cirdas_caverns crawlers_nest_s davoi dho_gates east_ronfaure_s foret_de_hennetiel
fort_ghelsba fort_karugo_narugo_s garlaige_citadel_s ghelsba_outpost giddeus grand_palace_of_huxzoi grauberg_s
halvung jugner_forest_s kamihr_drifts la_vaule_s lufaise_meadows mamook marjami_ravine meriphataud_mountains_s
misareaux_coast moh_gates monastic_cavern morimar_basalt_fields mount_zhayolm newton_movalpolos
north_gustaberg_s oldton_movalpolos palborough_mines pashhow_marshlands_s phomiuna_aqueducts promyvion_dem
promyvion_holla promyvion_mea promyvion_vahzl psoxja qulun_dome rala_waterways riverne_site_a01
riverne_site_b01 rolanberry_fields_s sacrarium sauromugue_champaign_s sih_gates the_eldieme_necropolis_s
the_garden_of_ruhmet uleguerand_range vunkerl_inlet_s wajaom_woodlands west_sarutabaruta_s woh_gates
xarcabard_s yahse_hunting_grounds yorcia_weald yughott_grotto
]]):gmatch('%S+') do
    ZONES[name] = true
end
-----------------------------------------------------------------------------

local MODEL_BLUE, MODEL_BROWN, MODEL_SUPER = 965, 966, 969
local open = {}                                    -- [zone id] = number of extra caskets standing there

local function channel()
    return (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0
end

local function say(player, text)
    for _, member in pairs(player:getAlliance()) do
        if member:getZoneID() == player:getZoneID() then
            member:printToPlayer(text, channel())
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
    return tbl[math.min(75, math.max(5, math.ceil(level / 5) * 5))]
end

local function rollItems(pool, counts)
    local items, seen = {}, {}
    if pool == nil or #pool == 0 then
        return items
    end

    for _ = 1, utils.randomEntry(counts) do
        for _ = 1, 6 do
            local itemId = pickWeighted(pool)
            if not seen[itemId] then
                seen[itemId] = true
                items[#items + 1] = itemId
                break
            end
        end
    end

    return items
end

local function rollGil(level, range)
    return math.max(1, math.floor((BASE_GIL + level * math.randomInt(range[1], range[2])) * GIL_SCALE))
end

-- the launcher's RULES > Comforts "Blue caskets hold everyday items" (main.BLUE_CASKET_ITEMS, as in casket_tweaks.lua)
local function blueEveryday()
    local main = xi.settings and xi.settings.main
    return main ~= nil and (tonumber(main.BLUE_CASKET_ITEMS) or 0) == 1
end

-- the game's own list of temporary items for a monster of this level, or nil when there is none to take from
local function tempPool(level)
    local lists = xi.casket_loot and xi.casket_loot.casketItems
    if type(lists) ~= 'table' or type(xi.zone) ~= 'table' then
        return nil
    end

    for _, band in ipairs(TEMP_BANDS) do
        if level <= band[1] then
            local zoneId = xi.zone[band[2]]
            local entry  = zoneId ~= nil and lists[zoneId] or nil
            local pool   = entry and (entry.temps or (level > 50 and entry.tempsHi or entry.tempsLow)) or nil
            return (type(pool) == 'table' and #pool > 0) and pool or nil
        end
    end

    return nil
end

-- up to three different temporary items: { itemId, ... } ({} when there is no list)
local function rollTemps(level)
    local temps, seen = {}, {}
    local pool = tempPool(level)
    if pool == nil or not (xi.itemUtils and xi.itemUtils.pickItemRandom) then
        return temps
    end

    for _ = 1, utils.randomEntry(TEMP_COUNTS) do
        for _ = 1, 6 do
            local itemId = xi.itemUtils.pickItemRandom(pool)
            if type(itemId) == 'number' and itemId > 0 and not seen[itemId] then
                seen[itemId] = true
                temps[#temps + 1] = itemId
                break
            end
        end
    end

    return temps
end

local function dropChance(player)
    local rate = xi.settings.main.CASKET_DROP_RATE or 0.1
    if xi.effect.PROWESS_CASKET_RATE and player:hasStatusEffect(xi.effect.PROWESS_CASKET_RATE) then
        rate = rate + player:getStatusEffect(xi.effect.PROWESS_CASKET_RATE):getPower() / 100
    end

    return math.randomFloat(0, 1) < utils.clamp(rate, 0, 1)
end

local function removeCasket(npc)
    if npc:getLocalVar('GONE') == 1 then
        return
    end

    npc:setLocalVar('GONE', 1)
    local zoneId = npc:getZoneID()
    open[zoneId] = math.max(0, (open[zoneId] or 1) - 1)
    npc:setUntargetable(true)
    npc:entityAnimationPacket(xi.animationString.STATUS_DISAPPEAR)
    npc:timer(2000, function(n)
        n:setStatus(xi.status.DISAPPEAR)
        -- (2026-11-21, Bhaflau Thickets: a gone casket left a ghost you could not walk through) setStatus only tells the
        -- players near the NPC, and the engine forgets a disappearing dynamic NPC at once, so a game that still had the
        -- casket drawn kept it, invisible but solid, until you zoned. Tell everyone in the area it is gone (the same
        -- fix as the town crowds in crowds.lua).
        pcall(function()
            n:updateToEntireZone(xi.status.DISAPPEAR, 0)
        end)
    end)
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

-- Keep a refused temporary item available until the original casket expires.
local function takeTemps(player, npc)
    local skipped = 0
    for slot = 1, 3 do
        local key = string.format('TEMP%d', slot)
        local tempId = npc:getLocalVar(key)
        if tempId > 0 then
            local okHas, has = pcall(function()
                return player:hasItem(tempId, xi.inv.TEMP_ITEMS)
            end)
            local given = false
            if okHas and not has then
                local okGive, result = pcall(npcUtil.giveTempItem, player, tempId, { silent = true })
                given = okGive and result == true
            end

            if given then
                npc:setLocalVar(key, 0)
                pcall(function()
                    player:messageSpecial(zones[player:getZoneID()].text.ITEM_OBTAINED, tempId)
                end)
            else
                skipped = skipped + 1
            end
        end
    end

    if skipped > 0 then
        npc:setLocalVar('TEMP_RETRY', 1)
        player:printToPlayer(skipped == 1 and 'One temporary item stays behind. Your party can try again before the casket fades.'
            or string.format('%d temporary items stay behind. Your party can try again before the casket fades.', skipped), channel())
        return
    end

    npc:timer(4000, function(n)
        removeCasket(n)
    end)
end

local function onCasketTrigger(player, npc)
    local retry = npc:getLocalVar('TEMP_RETRY') == 1
    if npc:getLocalVar('GONE') == 1 or (npc:getLocalVar('OPENED') == 1 and not retry) then
        return
    end

    if player:getLeaderID() ~= npc:getLocalVar('PARTYID') then
        player:printToPlayer('This casket belongs to another party.', channel())
        return
    end

    player:delStatusEffect(xi.effect.INVISIBLE)
    if retry then
        npc:setLocalVar('TEMP_RETRY', 0)
        takeTemps(player, npc)
        return
    end

    npc:setLocalVar('OPENED', 1)
    npc:setAnimationSub(1)

    for slot = 1, 4 do
        local itemId = npc:getLocalVar('ITEM' .. slot)
        if itemId > 0 and isCosmetic[itemId] and owns(player, itemId) then
            itemId = newCosmeticFor({ player }) or 0
            if itemId == 0 then
                player:printToPlayer('You already own every costume piece, so this casket holds only gil.', channel())
            end
        end

        if itemId > 0 then
            player:addTreasure(itemId, npc)
        end
    end

    takeTemps(player, npc)

    local gil = npc:getLocalVar('GIL')
    if gil > 0 then
        player:addGil(gil)
        player:printToPlayer(string.format('You find %d gil inside.', gil), channel())
    end

    -- (2026-12-23) 1 casket in 10 holds a potion too (casket_tweaks.lua)
    if xi.caskets and xi.caskets.givePotion then
        xi.caskets.givePotion(player, npc, npc:getLocalVar('POTION'))
    end
end

local function spawnCasket(player, x, y, z, rot, level)
    local zone = player:getZone()
    local zoneId = player:getZoneID()
    if zone == nil or (open[zoneId] or 0) >= MAX_PER_ZONE then
        return nil
    end

    local model, items, gil
    local temps = {}
    local cosmetic = #loot.cosmetics > 0 and math.randomFloat(0, 1) < SUPER_CHANCE and newCosmeticFor(openersOf(player))
    if cosmetic then
        model, items, gil = MODEL_SUPER, { cosmetic }, rollGil(level, SUPER_GIL)
    elseif math.randomFloat(0, 1) < BROWN_CHANCE then
        model, items, gil = MODEL_BROWN, rollItems(poolFor(loot.brown, level), BROWN_COUNTS), rollGil(level, BROWN_GIL)
    else
        model, items, gil = MODEL_BLUE, {}, rollGil(level, BLUE_GIL)
        if not blueEveryday() then
            -- (2026-12-24) the era: temporary items, as in the game's own blue caskets
            temps = rollTemps(level)
        end

        if #temps == 0 then
            -- the switch is on, or there is no list of temporary items to take from: everyday items, as before
            items = rollItems(poolFor(loot.blue, level), BLUE_COUNTS)
        end
    end

    local npc = zone:insertDynamicEntity({
        objtype    = xi.objType.NPC,
        name       = 'Extra_Casket',
        packetName = 'Treasure Casket',
        look       = model,
        x          = x,
        y          = y,
        z          = z,
        rotation   = rot or 0,
        onTrigger  = onCasketTrigger,
        releaseIdOnDisappear = true,
    })

    if npc == nil then
        return nil
    end

    open[zoneId] = (open[zoneId] or 0) + 1
    npc:setLocalVar('PARTYID', player:getLeaderID())
    npc:setLocalVar('GIL', gil)
    if xi.caskets and xi.caskets.rollPotion then
        npc:setLocalVar('POTION', xi.caskets.rollPotion(level))
    end

    for slot = 1, 4 do
        npc:setLocalVar('ITEM' .. slot, items[slot] or 0)
    end

    for slot = 1, 3 do
        npc:setLocalVar('TEMP' .. slot, temps[slot] or 0)
    end

    npc:setAnimationSub(4)
    npc:setStatus(xi.status.NORMAL)
    npc:entityAnimationPacket(xi.animationString.STATUS_VISIBLE)

    if model == MODEL_SUPER then
        say(player, 'The monster was concealing a golden super casket!')
    else
        say(player, 'The monster was concealing a treasure chest!')
    end

    npc:timer(LIFETIME * 1000, function(n)
        if n:getLocalVar('OPENED') == 0 or n:getLocalVar('TEMP_RETRY') == 1 or n:getLocalVar('[bots-caskets]SERIAL') > 0 then
            removeCasket(n)
        end
    end)

    if xi.bots and xi.bots.caskets then
        local ok, err = pcall(xi.bots.caskets.trackExtra, player, npc, removeCasket, #temps > 0)
        if not ok then print('[bots-caskets] extra registration: ' .. tostring(err)) end
    end
    return npc
end

m:addOverride('xi.mob.onMobDeathEx', function(mob, player, isKiller, isWeaponSkillKill)
    super(mob, player, isKiller, isWeaponSkillKill)

    if
        not isKiller or
        player == nil or
        not player:isPC() or
        player:getMainJob() == xi.job.MON or
        mob:getMaster() ~= nil
    then
        return
    end

    local zone = mob:getZone()
    if zone == nil or not ZONES[string.lower(zone:getName())] then
        return
    end

    if dropChance(player) then
        local pos = mob:getPos()
        spawnCasket(player, pos.x, pos.y, pos.z, pos.rot, mob:getMainLvl())
    end
end)

-- GM test: a casket at your feet, in any area
local testCommand = {}
testCommand.cmdprops = { permission = 1, parameters = '' }
testCommand.onTrigger = function(player)
    local pos = player:getPos()
    if spawnCasket(player, pos.x, pos.y, pos.z, pos.rot, player:getMainLvl()) then
        player:printToPlayer('Extra casket spawned.', channel())
    else
        player:printToPlayer('No casket: this area already has the maximum.', channel())
    end
end

xi.module.registerCommand('extracasket', testCommand)

return m
