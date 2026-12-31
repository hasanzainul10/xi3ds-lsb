-----------------------------------
-- XI: Forever Offline: Pankration (2026-12-12). Zandjarl's experience rings, our own, in place of the experience bands
-- he used to sell. Hurami's choice (Dec 12): "lets make all 4 of them original to pankration, make sure their xp rates
-- are reasonable ... players can have 2 of them at any time, increase the cost a bit", and "once they buy the rings
-- they can recharge them for half the price". The four, as agreed that day:
--
--                     bonus   lasts     most bonus exp   charges   between uses   jettons   recharge
--   Brawler's Ring    +25%    120 min   750              10        15 min         1,750     875
--   Gladiator's Ring  +50%    180 min   1,500            5         1 hour         2,250     1,125
--   Champion's Ring   +75%    180 min   3,000            3         8 hours        3,000     1,500
--   Pankrator's Ring  +100%   240 min   5,000            2         16 hours       4,000     2,000 (30 Pit wins to buy)
--
-- Rules: you can hold any two different ones at a time; their bonuses don't add up (the game keeps one experience
-- bonus: a ring can't be used while one is on, as with the bands); Zandjarl recharges a ring in your inventory for half
-- its price, any time. Charges and the wait between uses are the game's own (item_usable, sql/pankration_exp_rings.sql),
-- so the game window shows them; the game files come from the kit's pankration_exp_rings.py.
-- The conquest overseers still sell the Empress, Emperor and Chariot Bands under exp_band.lua's rules.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

xi.pankration.EXP_RINGS_HELD = 2 -- different experience rings you can hold at a time

xi.pankration.expRings =
{
    { itemId = 23887, key = 'brawlers_ring',   name = 'Brawler\'s Ring',   power = 25,  minutes = 120, cap = 750,  charges = 10, wait = 15 * 60,   price = 1750 },
    { itemId = 23888, key = 'gladiators_ring', name = 'Gladiator\'s Ring', power = 50,  minutes = 180, cap = 1500, charges = 5,  wait = 3600,      price = 2250 },
    { itemId = 23889, key = 'champions_ring',  name = 'Champion\'s Ring',  power = 75,  minutes = 180, cap = 3000, charges = 3,  wait = 8 * 3600,  price = 3000 },
    { itemId = 23890, key = 'pankrators_ring', name = 'Pankrator\'s Ring', power = 100, minutes = 240, cap = 5000, charges = 2,  wait = 16 * 3600, price = 4000, wins = 30 },
}

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
    end)
end

xi.pankration.rechargePrice = function(ring)
    return math.floor(ring.price / 2)
end

local function waitText(seconds)
    if seconds >= 3600 then
        return string.format('%d %s', seconds / 3600, seconds == 3600 and 'hour' or 'hours')
    end

    return string.format('%d min', seconds / 60)
end

xi.pankration.expRingText = function(ring)
    return string.format('+%d%% experience for up to %d min (at most %d bonus experience), %d charges, %s between uses',
        ring.power, ring.minutes, ring.cap, ring.charges, waitText(ring.wait))
end

-----------------------------------
-- Using one: the items' own scripts
-----------------------------------
xi.items = xi.items or {}
for _, ring in ipairs(xi.pankration.expRings) do
    local itemObject = xi.items[ring.key] or {}

    itemObject.onItemCheck = function(target, item, caster)
        if target:hasStatusEffect(xi.effect.DEDICATION) then
            return xi.msg.basic.ITEM_UNABLE_TO_USE_2
        end

        return 0
    end

    itemObject.onItemUse = function(target)
        xi.itemUtils.addItemExpEffect(target, xi.effect.DEDICATION, ring.power, ring.minutes * 60, ring.cap)
    end

    xi.items[ring.key] = itemObject
end

-----------------------------------
-- Buying and recharging at Zandjarl
-----------------------------------
-- The experience rings the player holds anywhere, in shop order.
xi.pankration.expRingsHeld = function(player)
    local held = {}
    for _, ring in ipairs(xi.pankration.expRings) do
        if player:hasItem(ring.itemId) then
            table.insert(held, ring)
        end
    end

    return held
end

-- Why the player can't buy this ring now, or nil.
xi.pankration.expRingBlockedReason = function(player, ring)
    if ring.wins and xi.pankration.pitWins(player) < ring.wins then
        return string.format('Zandjarl sells the %s to trainers with %d Pit wins. You have %d. Wins count when you confirm them at a registration officer.',
            ring.name, ring.wins, xi.pankration.pitWins(player))
    end

    if player:hasItem(ring.itemId) then
        return string.format('You already have the %s. Zandjarl can recharge it for %d jettons.', ring.name, xi.pankration.rechargePrice(ring))
    end

    local held = xi.pankration.expRingsHeld(player)
    if #held >= xi.pankration.EXP_RINGS_HELD then
        return string.format('You can hold %d experience rings at a time, and you have the %s and the %s.',
            xi.pankration.EXP_RINGS_HELD, held[1].name, held[2].name)
    end

    return nil
end

xi.pankration.buyExpRing = function(player, ring)
    if not xi.pankration.canPay(player, ring.price) then
        return false
    end

    local reason = xi.pankration.expRingBlockedReason(player, ring)
    if reason then
        system(player, reason)
        return false
    end

    if not npcUtil.giveItem(player, ring.itemId) then
        return false
    end

    player:delCurrency('jetton', ring.price)
    system(player, string.format('Zandjarl took %d jettons for the %s. You have %d left.', ring.price, ring.name, player:getCurrency('jetton')))
    system(player, string.format('%s: %s.', ring.name, xi.pankration.expRingText(ring)))

    return true
end

-- Why the ring can't be recharged now, or nil.
xi.pankration.rechargeBlockedReason = function(player, ring)
    if not player:hasItem(ring.itemId) then
        return string.format('You don\'t have the %s.', ring.name)
    end

    if
        player:getEquipID(xi.slot.RING1) == ring.itemId or
        player:getEquipID(xi.slot.RING2) == ring.itemId
    then
        return string.format('Take off the %s first, so Zandjarl can recharge it.', ring.name)
    end

    local item = player:findItem(ring.itemId, 0)
    if not item then
        return string.format('Put the %s in your inventory first, so Zandjarl can recharge it.', ring.name)
    end

    if item:getCurrentCharges() >= ring.charges then
        return string.format('Your %s still has all %d charges.', ring.name, ring.charges)
    end

    return nil
end

-- Swaps the ring for a fully charged one, for half its price.
xi.pankration.rechargeExpRing = function(player, ring)
    local reason = xi.pankration.rechargeBlockedReason(player, ring)
    if reason then
        system(player, reason)
        return false
    end

    local price = xi.pankration.rechargePrice(ring)
    if not xi.pankration.canPay(player, price) then
        return false
    end

    if not player:delItem(ring.itemId, 1, 0) then
        system(player, string.format('Zandjarl couldn\'t take the %s. Nothing was charged.', ring.name))
        return false
    end

    if not npcUtil.giveItem(player, ring.itemId) then
        -- giveItem fails only for a full inventory, and the old ring has just made room, so this shouldn't happen.
        system(player, string.format('Zandjarl couldn\'t hand the %s back. Make room in your inventory and ask again.', ring.name))
        return false
    end

    player:delCurrency('jetton', price)
    system(player, string.format('Zandjarl recharged the %s for %d jettons: %d charges again. You have %d left.',
        ring.name, price, ring.charges, player:getCurrency('jetton')))

    return true
end

-----------------------------------
-- The !pitshop menus
-----------------------------------
xi.pankration.expRingsMenu = function(player)
    local options = {}
    for _, ring in ipairs(xi.pankration.expRings) do
        local label = string.format('%s: +%d%%, %d jettons', ring.name, ring.power, ring.price)
        if player:hasItem(ring.itemId) then
            label = string.format('%s (you have it)', ring.name)
        end

        table.insert(options, { label, function(p)
            -- (2026-12-18, ticket kupo-105) what the ring does is said in the chat log; with it inside the question the
            -- menu was over the 150 bytes it travels in and its answers were cut off
            system(p, string.format('%s: %s.', ring.name, xi.pankration.expRingText(ring)))
            xi.pankration.confirmBuy(p, string.format('Buy the %s for %d jettons?', ring.name, ring.price), function(buyer)
                xi.pankration.buyExpRing(buyer, ring)
            end)
        end })
    end

    table.insert(options, { 'Back', function(p)
        xi.pankration.shopMenu(p)
    end })

    sendMenu(player, { title = string.format('Experience rings (hold any %d; recharges are half price)', xi.pankration.EXP_RINGS_HELD), options = options })
end

xi.pankration.rechargeMenu = function(player)
    local held = xi.pankration.expRingsHeld(player)
    if #held == 0 then
        system(player, 'You have no experience ring to recharge. Zandjarl sells them under Experience rings.')
        return
    end

    local options = {}
    for _, ring in ipairs(held) do
        local item  = player:findItem(ring.itemId)
        local left  = item and item:getCurrentCharges() or 0
        local price = xi.pankration.rechargePrice(ring)
        table.insert(options, { string.format('%s: %d of %d charges, %d jettons', ring.name, left, ring.charges, price), function(p)
            local function recharge(buyer)
                xi.pankration.rechargeExpRing(buyer, ring)
            end

            local function no(_)
            end

            sendMenu(p,
            {
                title   = string.format('Recharge the %s for %d jettons?', ring.name, price),
                options =
                {
                    { 'Recharge it', recharge },
                    { 'No', no },
                },
            })
        end })
    end

    table.insert(options, { 'Back', function(p)
        xi.pankration.shopMenu(p)
    end })

    sendMenu(player, { title = 'Recharge an experience ring (half its price)', options = options })
end
