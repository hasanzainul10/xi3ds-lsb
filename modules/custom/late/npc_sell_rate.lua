-----------------------------------
-- NPC sell prices (XI: Forever Offline, 2026-11-28; Tailspin33 asked)
--
-- The launcher's Rules page, "NPC sell prices" (main.NPC_SELL_RATE): multiplies the gil an NPC shop pays for an item.
-- Guild shops too (2026-11-30).
-- 1 = retail. The price shown when you pick the item and the gil you get both come from xi.shop.onSellPriceCheck,
-- so they always agree. Iron / Steel / Silver and Era characters always sell at 1x (their rates are locked).
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('npc_sell_rate')

local function rateFor(player)
    local rate = tonumber(xi.settings.main.NPC_SELL_RATE) or 1
    if rate == 1 or rate < 0 then
        return 1
    end

    local mode = player and player:getCharVar('[HC]Mode') or 0
    if (mode >= 1 and mode <= 3) or (xi.hardcore and mode == xi.hardcore.ERA) then
        return 1
    end

    return rate
end

m:addOverride('xi.shop.onSellPriceCheck', function(player, itemId, fameArea)
    local price = super(player, itemId, fameArea)
    local rate  = rateFor(player)
    if rate == 1 or not price or price <= 0 then
        return price
    end

    return math.max(1, math.min(999999999, math.floor(price * rate)))
end)

-- (2026-11-30, Dugahst: "sell price adjustment not applying to guild shops") guild shops price their own buy-back
-- (scripts/globals/guild_shops.lua), so the rate goes on there too: the price in the guild's sell list and the gil paid.
local function scaled(price, rate)
    return math.max(1, math.min(999999999, math.floor(price * rate)))
end

m:addOverride('xi.guildShops.onPlayerSell', function(player, npc, itemId, quantity)
    local result = super(player, npc, itemId, quantity)
    local rate   = rateFor(player)
    if rate ~= 1 and type(result) == 'table' and (result.sold or 0) > 0 and (result.price or 0) > 0 then
        result.price = scaled(result.price, rate)
    end

    return result
end)

m:addOverride('xi.guildShops.onSellList', function(player, npc)
    local items = super(player, npc)
    local rate  = rateFor(player)
    if rate == 1 or type(items) ~= 'table' then
        return items
    end

    for _, item in ipairs(items) do
        if (item.price or 0) ~= 0 then        -- a hidden item's price is negative (bit 31 set)
            local hidden = bit.band(item.price, 0x80000000) ~= 0      -- the "hide from the first menu" bit
            local price  = scaled(bit.band(item.price, 0x7FFFFFFF), rate)
            item.price   = hidden and bit.bor(price, 0x80000000) or price
        end
    end

    return items
end)

return m
