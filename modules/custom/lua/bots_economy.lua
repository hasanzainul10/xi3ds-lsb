-----------------------------------
-- Bot players on the auction house: the launcher's settings, and the buying both shopping trips share
-- (2026-12-23, Redacted: bots hardly buy what players list; Tetsu: settings for the bots' side of the market).
--
-- Before: a bot paid gil for a piece of gear or its craft materials and got it "from the auction house", without any
-- listing being bought. So with the simulator off nothing a player listed ever sold, apart from the odd bargain.
-- Now (main.BOT_AH_SHOPPING, on by default) a listing comes first: gear in bots_live_market.lua, materials in
-- bots_craft.lua. What nobody lists still comes from elsewhere as before, unless main.BOT_AH_ONLY is on.
--
--   main.BOT_AH_SHOPPING  1 = gear and materials from real listings first, 0 = as before
--   main.BOT_AH_ONLY      1 = only from real listings and NPC shops: what nobody sells, a bot goes without
--                         (its first weapon, its pulling gear and ammunition, and what it bought while the server
--                         was off are left out of this, so no bot stands there with bare hands)
--   main.BOT_BUY_RATE     how often bots go to the auction house and how much they buy there (0-5, 1 = as before)
--   main.BOT_PAY_RATE     how much over the usual price a bot accepts (0.5-3, 1 = about the usual price)
--   main.BOT_LIST_RATE    how many listings each bot puts up (0-5, 1 = as before, 0 = none: they sell to shops)
--   main.BOT_ASK_RATE     what bots ask for their own listings (0.5-3, 1 = about the usual price)
-----------------------------------
xi = xi or {}
if xi.botsEconomy then
    return xi.botsEconomy -- (required by several files; one table)
end

local E = {}
xi.botsEconomy = E

local BIDS = 8 -- bids for one list of materials at most: every bid is a packet and database work

local function setting(name, default, lo, hi)
    local main = xi.settings and xi.settings.main
    local value = tonumber(main and main[name]) or default
    return math.max(lo, math.min(hi, value))
end

function E.shopping()
    return setting('BOT_AH_SHOPPING', 1, 0, 1) == 1
end

function E.only()
    return E.shopping() and setting('BOT_AH_ONLY', 0, 0, 1) == 1
end

function E.buyRate()
    return setting('BOT_BUY_RATE', 1, 0, 5)
end

function E.payRate()
    return setting('BOT_PAY_RATE', 1, 0.5, 3)
end

function E.listRate()
    return setting('BOT_LIST_RATE', 1, 0, 5)
end

function E.askRate()
    return setting('BOT_ASK_RATE', 1, 0.5, 3)
end

-- a count scaled by a rate: 0 stays 0, anything above keeps at least 1
function E.scaled(count, rate)
    if rate <= 0 then
        return 0
    end

    return math.max(1, math.floor(count * rate + 0.5))
end

-- the auction house answers here: an auction house zone, or map.AH_ANYWHERE
function E.auctionHere(bot)
    local map = xi.settings and xi.settings.map
    if tonumber(map and map.AH_ANYWHERE) == 1 then
        return true
    end

    local ok, yes = pcall(function()
        return bot:canUseMisc(xi.zoneMisc.AUCTION_HOUSE)
    end)

    return ok and yes or false
end

-- one bid; true when the listing was really bought (the gil went down by its price)
function E.bid(bot, itemId, price, stack)
    local before = bot:getGil()
    if price > before then
        return false
    end

    pcall(BotAucBuy, bot:getID(), itemId, price, stack and true or false)
    return before - bot:getGil() >= price
end

-- Buys materials from real listings. missing: { [item] = how many are short }, changed in place to what is still short.
-- priceOf(item) -> single, stack, size (the usual prices). Returns the gil spent and the number of listings bought.
-- A stack is bought when half of it or more is needed; never more than an NPC shop asks (npcCap).
function E.buyListed(bot, missing, priceOf, npcCap, floorGil)
    if
        not E.shopping() or
        type(BotAucListings) ~= 'function' or
        type(BotAucBuy) ~= 'function' or
        not E.auctionHere(bot)
    then
        return 0, 0
    end

    local offers, listed = {}, {}
    for _, l in ipairs(BotAucListings(bot:getID(), 500) or {}) do
        local short = missing[l.id]
        if short and short > 0 then
            local single, stackPrice, size = priceOf(l.id)
            size = math.max(1, size or 1)
            local count = l.stack and size or 1
            local usual = l.stack and (stackPrice or (single and single * size)) or single
            if usual and usual > 0 then
                local limit = usual * 1.05 * E.payRate()
                local cap = npcCap and npcCap(l.id)
                if cap then
                    limit = math.min(limit, cap * count)
                end

                if l.price <= limit and (count == 1 or short * 2 >= count) then
                    offers[#offers + 1] = { id = l.id, stack = l.stack, price = l.price, count = count, each = l.price / count }
                    listed[l.id] = (listed[l.id] or 0) + count
                end
            end
        end
    end

    -- only what is for sale: nothing is bought for a recipe one part of which nobody sells
    if E.only() then
        for item, short in pairs(missing) do
            if short > 0 and (listed[item] or 0) < short and not (npcCap and npcCap(item)) then
                return 0, 0
            end
        end
    end

    table.sort(offers, function(a, b)
        return a.each < b.each
    end)

    local spent, bought, bids = 0, 0, 0
    for _, o in ipairs(offers) do
        if bids >= BIDS or bot:getFreeSlotsCount() < 2 then
            break
        end

        local short = missing[o.id] or 0
        if short > 0 and (o.count == 1 or short * 2 >= o.count) and bot:getGil() - o.price >= (floorGil or 0) then
            bids = bids + 1
            if E.bid(bot, o.id, o.price, o.stack) then
                missing[o.id] = math.max(0, short - o.count)
                spent, bought = spent + o.price, bought + 1
            end
        end
    end

    return spent, bought
end

return E
