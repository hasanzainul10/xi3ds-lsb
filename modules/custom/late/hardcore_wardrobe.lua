-----------------------------------
-- Hardcore cosmetic wardrobe (XI: Forever Offline, 2026-11-27, the user)
-- (2026-12-01, the user, from Tetsu's suggestion: "make it cosmetic for people who dont have the expanded inventory
-- option on") With classic bags every character gets it, not only hardcore ones: Mog Wardrobe 8 opens at 80 slots
-- for costumes and event gear (beta gifts included). With full bags on, a normal character's Wardrobe 8 stays an
-- ordinary wardrobe, as before.
--
-- With classic bags (CONFIG > Rates, full bags off) a hardcore character (Iron, Steel, Silver, Randomized) has Mog
-- Wardrobe 8 open at 80 slots from the start, for costumes and event gear only. Wardrobe 8 is the one no mission or
-- quest opens (Phoenix's wardrobe unlocks open 1-4), so nothing a hardcore player earns is given away early.
-- The C++ half (custom/cpp/hardcore_wardrobe.cpp) refuses anything else moved into it.
-- With full bags every wardrobe is already open at 80 for everyone, so this does nothing.
--
-- The list: Phoenix's cosmetic wardrobe list (modules/phoenix/lua/data/cosmetic_wardrobe_items.lua), the hardcore
-- milestone cosmetics (xi.hardcore.cosmeticPool) and the Forever items below.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('hardcore_wardrobe')

local EXTRA =
{
    23867, -- Forever Patch
    23868, -- Forever Jeans
    25725, -- Forever Beta Shirt
    23869, -- Forever Gloves (2026-11-28, Saru: they would not go in on Steel)
    25723, -- FOXI Polo (2026-12-01)
    -- (2026-12-09, Jaymz: "Costume weapons don't go in 8") the Forever weapons, damage-1 look weapons from Ventures
    23030, -- Stringcutter
    23031, -- Carbuncle's Crescent
    23032, -- Ferrywake
    17031, -- Shell Scepter (2026-12-10, Akiraheaven: the gift from Hurami would not go in)
    -- (2026-12-03, Penta: "Dream trousers wont go in Wardrobe 8") the Starlight Celebration pieces our event gives
    -- (starlight_smilebringers.lua) that came after the era, so Phoenix's list does not have them
    10382, -- Dream Mittens
    10383, -- Dream Mittens +1
    11965, -- Dream Trousers
    11966, -- Dream Trousers +1
    11967, -- Dream Pants
    11968, -- Dream Pants +1
    -- (2026-12-07, Jaymz: "Costumes not going in wardrobe 8") costumes Phoenix's list leaves out
    12491, -- Onion Cap
    12619, -- Onion Harness
    26524, -- Gil Nabber Shirt
}

local function classicBags()
    local ok, cfg = pcall(require, 'modules/custom/lua/storage_config')
    return ok and type(cfg) == 'table' and cfg.full_bags == false
end

local function buildList()
    local allowed, count = {}, 0
    local function add(itemId)
        if type(itemId) == 'number' and not allowed[itemId] and
            (type(GetReadOnlyItem) ~= 'function' or GetReadOnlyItem(itemId) ~= nil)
        then
            allowed[itemId] = true
            count = count + 1
        end
    end

    local ok, list = pcall(require, 'modules/phoenix/lua/data/cosmetic_wardrobe_items')
    if ok and type(list) == 'table' then
        for _, itemId in pairs(list) do
            add(itemId)
        end
    end

    if xi.hardcore and type(xi.hardcore.cosmeticPool) == 'function' then
        for _, itemId in ipairs(xi.hardcore.cosmeticPool()) do
            add(itemId)
        end
    end

    for _, itemId in ipairs(EXTRA) do
        add(itemId)
    end

    -- (2026-12-21) the cosmetics that only the Ballista and Brenner shops sell (modules/ballista/lua/ballista_shop.lua)
    if xi.ballista and xi.ballista.shop then
        for _, itemId in ipairs(xi.ballista.shop.cosmetics()) do
            add(itemId)
        end
    end

    -- the looks that only the HELM shop sells (custom/late/helm_shop.lua)
    if xi.helmSkills and xi.helmSkills.cosmetics then
        for _, itemId in ipairs(xi.helmSkills.cosmetics()) do
            add(itemId)
        end
    end

    -- (2026-12-07, Jaymz: the Gil Nabber Shirt and Onion Cap would not go in) every costume a casket can give
    -- (casket_loot_custom.lua, cosmetics) goes in too
    local okLoot, loot = pcall(require, 'modules/custom/lua/casket_loot_custom')
    if okLoot and type(loot) == 'table' and type(loot.cosmetics) == 'table' then
        for _, itemId in ipairs(loot.cosmetics) do
            add(itemId)
        end
    end

    -- (2026-12-08, Hurami: "usable items in the wardrobe ... without having to put it back into your inventory (example xp
    -- rings)") every piece of gear with an enchantment goes in too: Exp rings and bands, warp rings, teleport earrings...
    -- Worn from Wardrobe 8 it is used from the Items menu or with /item, as the costumes already are.
    -- The 3DS card lists them ahead (3ds/make_enchanted_gear.py): its server keeps every item it loads, and loading them
    -- all does not fit in its memory.
    local okGear, gear = pcall(require, 'modules/custom/lua/hardcore_enchanted_gear')
    if okGear and type(gear) == 'table' and type(xi.item) == 'table' then
        local named = {}
        for _, itemId in pairs(xi.item) do
            named[itemId] = true
        end

        for _, itemId in ipairs(gear) do
            if named[itemId] and not allowed[itemId] then
                allowed[itemId] = true
                count = count + 1
            end
        end
    elseif type(GetReadOnlyItem) == 'function' and type(xi.item) == 'table' and xi.itemType then
        for _, itemId in pairs(xi.item) do
            if type(itemId) == 'number' and not allowed[itemId] then
                local item = GetReadOnlyItem(itemId)
                if item and item:isType(xi.itemType.ARMOR) and item:getCurrentCharges() > 0 then   -- (all gear counts as USABLE; an enchantment has charges)
                    add(itemId)
                end
            end
        end
    end

    return allowed, count
end

m:addOverride('xi.server.onServerStart', function()
    -- published before super(), as Phoenix's cosmetic wardrobe does: another module's error must not leave it unset
    xi.hardcore = xi.hardcore or {}
    -- (2026-11-28, the user: Steel and Silver earn their bags) published whatever the bags setting: with full bags on,
    -- a Steel or Silver character has classic bags too, and Wardrobe 8 must not become 80 free slots for it
    local allowed, count = buildList()
    xi.hardcore.cosmeticWardrobe = allowed
    -- (2026-12-01) read by the C++ half: with classic bags, everyone's Wardrobe 8 is the cosmetic wardrobe
    xi.hardcore.cosmeticWardrobeForAll = classicBags()
    print(string.format('hardcore_wardrobe: Mog Wardrobe 8 is the hardcore cosmetic wardrobe (%d items allowed%s)', count,
        classicBags() and '' or ', full bags on'))

    super()
end)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if zoning or not (xi.hardcore and xi.hardcore.cosmeticWardrobe) or xi.hardcore.isHub then
        return result
    end

    if (BotIsBot and BotIsBot(player:getID())) or type(xi.hardcore.mode) ~= 'function' then
        return result
    end

    local hardcore = xi.hardcore.mode(player) ~= 0
    if not hardcore and not xi.hardcore.cosmeticWardrobeForAll then
        return result   -- full bags: a normal character's Wardrobe 8 is an ordinary wardrobe
    end

    local size = player:getContainerSize(xi.inv.WARDROBE_8)
    if size < 80 then
        player:changeContainerSize(xi.inv.WARDROBE_8, 80 - size)
        player:printToPlayer(string.format('Your Mog Wardrobe 8 is open: 80 slots for costumes and event gear (%s).',
            hardcore and 'hardcore cosmetic wardrobe' or 'cosmetic wardrobe'), xi.msg.channel.SYSTEM_3)
    end

    return result
end)

return m
