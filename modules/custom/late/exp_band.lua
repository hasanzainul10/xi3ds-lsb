-----------------------------------
-- Experience bands (XI: Forever Offline house rules; 2026-11-07, Horizon's values since 2026-11-29)
--
-- The three bands work as on HorizonXI (the user, 2026-11-29: "ideally I'd like them to match Horizon's"):
--
--                 bonus   lasts     most bonus exp   charges   between uses   price / full recharge
--   Empress Band  +50%    180 min   1000             10        15 min         1000 conquest points
--   Emperor Band  +75%    150 min   2250             5         1 hour         1100 conquest points
--   Chariot Band  +100%   240 min   4000             3         16 hours       1200 conquest points
--
-- Kept from the era (the user: "yes we're keeping this rule"):
--   * only one experience band at a time (Empress, Emperor or Chariot), and
--   * buying or recharging one counts for the conquest period: once per period (char var CONQUEST_RING_RECHARGE until
--     the next tally), so a band bought this period can't be recharged until the next one.
--
-- The tutorial's Conquest Promotion Voucher (Alaune / Gulldago / Selele) pays for one band of your choice.
-- Zandjarl in The Colosseum sold them for jettons until 2026-12-12; he now sells Pankration's own experience rings
-- instead (modules/pankration/lua/pankration_exp_rings.lua). xi.expBand below is kept for other modules.
-- Buying: the era game's overseer list has lines for the Chariot and Empress Bands (not the Emperor Band, and the
-- prices it shows are the era's). Picking either line opens this server's own band list with all three bands and the
-- prices above. Recharging: trade the band to a Conquest Overseer; a part-used band costs that share of the price.
-- Charges and the wait between uses are also in the database (item_usable, written by the launcher's house_rules.py
-- before the servers start, so the game window shows them); the char vars here hold them even without that.
-- The bands' descriptions in the game window are patched by the launcher (client-patches\exp_bands.json).
-----------------------------------
require('modules/module_utils')
require('scripts/globals/conquest')
-----------------------------------
local m = Module:new('exp_band')

-- ids are the item ids; opt = the overseer list line that opens the band list (Emperor has none in the era game)
local BANDS =
{
    { id = 15762, key = 'empress_band', name = 'Empress Band', opt = 32934, power = 50,  minutes = 180, cap = 1000, charges = 10, wait = 15 * 60,    price = 1000 },
    { id = 15763, key = 'emperor_band', name = 'Emperor Band', opt = 32935, power = 75,  minutes = 150, cap = 2250, charges = 5,  wait = 3600,       price = 1100 },
    { id = 15761, key = 'chariot_band', name = 'Chariot Band', opt = 32933, power = 100, minutes = 240, cap = 4000, charges = 3,  wait = 16 * 3600,  price = 1200 },
}
local BY_ID, BY_OPT = {}, {}
for _, b in ipairs(BANDS) do
    BY_ID[b.id] = b
    BY_OPT[b.opt] = b
end

local RECHARGE = 'CONQUEST_RING_RECHARGE'
local USES     = '[ExpBand]Uses'  -- uses since it was bought or recharged
local NEXT_USE = '[ExpBand]Next'  -- when it can be used again

local function say(player, text)
    player:printToPlayer(text)
end

local function now()
    return os.time()
end

local function waitText(seconds)
    if seconds >= 3600 then
        return string.format('%dh %02dm', math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
    end

    return string.format('%d min', math.max(1, math.ceil(seconds / 60)))
end

local function everyText(b)
    if b.wait >= 3600 then
        return string.format('%d %s', b.wait / 3600, b.wait == 3600 and 'hour' or 'hours')
    end

    return string.format('%d min', b.wait / 60)
end

local function usedThisPeriod(player)
    return xi.settings.main.BYPASS_EXP_RING_ONE_PER_WEEK ~= 1 and player:getCharVar(RECHARGE) ~= 0
end

local function bandHeld(player)
    for _, b in ipairs(BANDS) do
        if player:hasItem(b.id) then
            return b
        end
    end

    return nil
end

local function freshBand(player)
    player:setCharVar(USES, 0)
    player:setCharVar(NEXT_USE, 0)
    player:setCharVar(RECHARGE, 1, NextConquestTally())
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        p:customMenu(menu)
    end)
end

-----------------------------------
-- using one
-----------------------------------
for _, b in ipairs(BANDS) do
    m:addOverride('xi.items.' .. b.key .. '.onItemCheck', function(target, item, caster)
        if target:hasStatusEffect(xi.effect.DEDICATION) then
            return xi.msg.basic.ITEM_UNABLE_TO_USE_2
        end

        if target:getCharVar(USES) >= b.charges then
            say(target, string.format('Your %s has no charges left. Recharge it at a Conquest Overseer.', b.name))
            return xi.msg.basic.ITEM_UNABLE_TO_USE_2
        end

        local wait = target:getCharVar(NEXT_USE) - now()
        if wait > 0 then
            say(target, string.format('Your %s can be used again in %s.', b.name, waitText(wait)))
            return xi.msg.basic.ITEM_UNABLE_TO_USE_2
        end

        return 0
    end)

    m:addOverride('xi.items.' .. b.key .. '.onItemUse', function(target)
        xi.itemUtils.addItemExpEffect(target, xi.effect.DEDICATION, b.power, b.minutes * 60, b.cap)
        target:setCharVar(USES, target:getCharVar(USES) + 1)
        target:setCharVar(NEXT_USE, now() + b.wait)
    end)
end

-----------------------------------
-- buying one: the overseer's band lines open the band list
-----------------------------------
-- Why the player can't have a new band now, or nil: one band at a time, one purchase or recharge a period.
local function blockedReason(player)
    local held = bandHeld(player)
    if held and xi.settings.main.ALLOW_MULTIPLE_EXP_RINGS ~= 1 then
        return string.format('You already have an experience band (%s). Only one at a time: trade it to an overseer to recharge it.', held.name)
    end

    if usedThisPeriod(player) then
        return 'You already bought or recharged an experience band this conquest period. Come back after the next conquest tally.'
    end

    return nil
end

-- Gives a band that has been paid for, fully charged. Returns false if it couldn't be given (a full inventory).
local function handOver(player, b)
    if not npcUtil.giveItem(player, b.id) then
        return false
    end

    freshBand(player)
    say(player, string.format('%s: +%d%% experience for up to %d min (at most %d bonus experience), %d charges, %s between uses.',
        b.name, b.power, b.minutes, b.cap, b.charges, everyText(b)))

    return true
end

-- Pankration's jetton shop sells the bands too (modules/pankration/lua/pankration_shop.lua), under the same rules.
xi.expBand =
{
    bands         = BANDS,
    blockedReason = blockedReason,
    handOver      = handOver,
}

local function buy(player, b)
    local reason = blockedReason(player)
    if reason then
        say(player, reason)
        return false
    end

    -- the tutorial's Conquest Promotion Voucher pays for one band (as in retail; it still counts for the period)
    local voucher = player:hasKeyItem(xi.keyItem.CONQUEST_PROMOTION_VOUCHER)
    if not voucher and player:getCP() < b.price then
        say(player, string.format('The %s costs %d conquest points (you have %d).', b.name, b.price, player:getCP()))
        return false
    end

    if not handOver(player, b) then
        return false
    end

    if voucher then
        player:delKeyItem(xi.keyItem.CONQUEST_PROMOTION_VOUCHER)
        say(player, 'Your Conquest Promotion Voucher paid for it.')
    else
        player:delCP(b.price)
    end

    return true
end

local function bandList(player)
    local options = {}
    for _, b in ipairs(BANDS) do
        local cost = player:hasKeyItem(xi.keyItem.CONQUEST_PROMOTION_VOUCHER) and 'voucher' or string.format('%d CP', b.price)
        table.insert(options, { string.format('%s: +%d%%, %s', b.name, b.power, cost), function(p)
            buy(p, b)
        end })
    end

    table.insert(options, { 'Details', function(p)
        for _, b in ipairs(BANDS) do
            say(p, string.format('%s: +%d%%, up to %d min and %d bonus exp a use, %d charges, %s between uses, %d CP.',
                b.name, b.power, b.minutes, b.cap, b.charges, everyText(b), b.price))
        end

        say(p, 'Only one band at a time, and one purchase or recharge each conquest period.')
    end })
    table.insert(options, { 'Never mind', function(p)
    end })

    -- The entire quoted menu must fit in the 150-byte chat payload.
    sendMenu(player, { title = string.format('EXP bands (%d CP)', player:getCP()), options = options })
end

m:addOverride('xi.conquest.overseerOnEventUpdate', function(player, csid, option, guardNation)
    if not BY_OPT[option] then
        return super(player, csid, option, guardNation)
    end

    -- 2 = can equip it, 0 = enough points: the event always goes on, and the band list says the real price
    player:updateEvent(2, 0, BY_OPT[option].id)
end)

m:addOverride('xi.conquest.overseerOnEventFinish', function(player, csid, option, guardNation, guardType, guardRegion)
    if not BY_OPT[option] then
        return super(player, csid, option, guardNation, guardType, guardRegion)
    end

    bandList(player)
end)

-----------------------------------
-- recharging one (trade it to the overseer)
-----------------------------------
m:addOverride('xi.conquest.overseerOnTrade', function(player, npc, trade, guardNation, guardType)
    local b
    for _, band in ipairs(BANDS) do
        if npcUtil.tradeHas(trade, band.id) then
            b = band
            break
        end
    end

    if not b then
        return super(player, npc, trade, guardNation, guardType)
    end

    if usedThisPeriod(player) then
        say(player, string.format('Your %s was already bought or recharged this conquest period. Come back after the next conquest tally.', b.name))
        return
    end

    local used = math.max(0, math.min(b.charges, player:getCharVar(USES)))
    if used == 0 then
        say(player, string.format('The %s is already fully charged.', b.name))
        return
    end

    local cost = math.ceil(b.price * used / b.charges)
    if player:getCP() < cost then
        say(player, string.format('Recharging the %s costs %d conquest points (you have %d).', b.name, cost, player:getCP()))
        return
    end

    player:delCP(cost)
    player:confirmTrade()
    player:addItem(b.id)
    freshBand(player)
    say(player, string.format('Your %s is fully recharged (%d conquest points). Next recharge: after the conquest tally.', b.name, cost))
end)

return m
