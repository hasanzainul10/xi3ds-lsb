-----------------------------------
-- XI: Forever Offline: Pankration (2026-12-12). Zandjarl's own wares for jettons, beyond retail's 8.
-- The build plan's prizes (Hurami's choice, Dec 12): costume belts that turn you into a monster for an hour
-- (Mandragora, Goblin, Quadav, Worm). Phase 4 adds the skill rings (pankration_rings.lua), and Pankration's own
-- experience rings (pankration_exp_rings.lua, Dec 12) took the place of the three experience bands he sold before;
-- the conquest overseers still sell those.
-- Not retail: retail's Zandjarl sold only the Soultrappers, soul plates and 4 beastman headpieces, which his own
-- shop scene (event 1900) still does. These come from a menu, !pitshop, said while standing by him.
-- The belts' price is ours, set below. The Kupo Shield (Hurami's ask, Dec 12) is the Pit's top prize, 100,000 jettons.
-----------------------------------
require('modules/module_utils')
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.pankration = xi.pankration or {}

-- Costume belts: each turns you into its monster for an hour (the items' own scripts). Rare ones are one per person.
xi.pankration.QUADAV_BELT = 10848 -- quadav_belt, which has no xi.item name
xi.pankration.belts =
{
    { itemId = xi.item.MANDRAGORA_BELT,   name = 'Mandragora Belt', monster = 'a Mandragora', price = 500, rare = true  },
    { itemId = xi.item.GOBLIN_BELT,       name = 'Goblin Belt',     monster = 'a Goblin',     price = 500, rare = true  },
    { itemId = xi.pankration.QUADAV_BELT, name = 'Quadav Belt',     monster = 'a Quadav',     price = 500, rare = false },
    { itemId = xi.item.WORM_BELT,         name = 'Worm Belt',       monster = 'a Worm',       price = 500, rare = true  },
}

-- The Pit's top prize (the retail Kupo Shield, rare and ex): the most expensive thing Zandjarl sells.
xi.pankration.kupoShield = { itemId = xi.item.KUPO_SHIELD, name = 'Kupo Shield', price = 100000, rare = true }

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

-- True if the player stands by Zandjarl in The Colosseum.
local function byZandjarl(player)
    if player:getZoneID() ~= xi.zone.THE_COLOSSEUM then
        return false
    end

    local zandjarl = player:getZone():queryEntitiesByName('Zandjarl')[1]

    return zandjarl ~= nil and player:checkDistance(zandjarl) <= xi.pankration.BUY_BACK_DISTANCE
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        p:customMenu(menu)
    end)
end

-- True if the player can pay now (still by Zandjarl, with enough jettons); otherwise says why.
xi.pankration.canPay = function(player, price)
    if not byZandjarl(player) then
        system(player, 'Stand by Zandjarl in The Colosseum to shop.')
        return false
    end

    local owned = player:getCurrency('jetton')
    if owned < price then
        system(player, string.format('That costs %d jettons, and you have %d.', price, owned))
        return false
    end

    return true
end

local canPay = xi.pankration.canPay

-----------------------------------
-- Buying
-----------------------------------
-- A belt, or the Kupo Shield: anything with itemId, name, price and rare.
xi.pankration.buyBelt = function(player, belt)
    if not canPay(player, belt.price) then
        return false
    end

    if belt.rare and player:hasItem(belt.itemId) then
        system(player, string.format('You already have a %s, and you can only hold one.', belt.name))
        return false
    end

    if not npcUtil.giveItem(player, belt.itemId) then
        return false
    end

    player:delCurrency('jetton', belt.price)
    system(player, string.format('Zandjarl took %d jettons for the %s. You have %d left.', belt.price, belt.name, player:getCurrency('jetton')))

    return true
end

-----------------------------------
-- !pitshop: the menu
-----------------------------------
xi.pankration.confirmBuy = function(player, question, buy)
    sendMenu(player,
    {
        title   = question,
        options =
        {
            { 'Buy it', buy },
            { 'No', function(p)
            end },
        },
    })
end

local confirm = xi.pankration.confirmBuy

-- Set below: the belts' Back goes to it, and it lists the belts.
local prizesMenu

local function beltsMenu(player)
    local options = {}

    for _, belt in ipairs(xi.pankration.belts) do
        table.insert(options, { string.format('%s: %d jettons', belt.name, belt.price), function(p)
            confirm(p, string.format('Buy the %s (become %s for an hour) for %d jettons?', belt.name, belt.monster, belt.price), function(buyer)
                xi.pankration.buyBelt(buyer, belt)
            end)
        end })
    end

    table.insert(options, { 'Back', prizesMenu })

    sendMenu(player, { title = 'Costume belts', options = options })
end

prizesMenu = function(player)
    local shield  = xi.pankration.kupoShield
    local options = { { 'Costume belts', beltsMenu } }

    table.insert(options, { string.format('%s: %d jettons', shield.name, shield.price), function(p)
        confirm(p, string.format('Buy the %s for %d jettons?', shield.name, shield.price), function(buyer)
            xi.pankration.buyBelt(buyer, shield)
        end)
    end })

    table.insert(options, { 'Back', function(p)
        xi.pankration.shopMenu(p)
    end })

    sendMenu(player, { title = 'Prizes', options = options })
end

xi.pankration.shopMenu = function(player)
    local options = {}

    if xi.pankration.expRingsMenu then
        table.insert(options, { 'Experience rings', xi.pankration.expRingsMenu })
        table.insert(options, { 'Recharge a ring', xi.pankration.rechargeMenu })
    end

    table.insert(options, { 'Prizes: costume belts, the Kupo Shield', prizesMenu })

    if xi.pankration.ringsMenu then
        table.insert(options, { 'Skill rings', function(p)
            xi.pankration.ringsMenu(p, 1)
        end })
    end

    table.insert(options, { 'Never mind', function(p)
    end })

    sendMenu(player, { title = string.format('Zandjarl\'s Pit wares (you have %d jettons)', player:getCurrency('jetton')), options = options })
end

local shopCommand = {}
shopCommand.cmdprops = { permission = 0, parameters = '' }

shopCommand.onTrigger = function(player)
    if not byZandjarl(player) then
        system(player, 'Stand by Zandjarl in The Colosseum to shop.')
        return
    end

    xi.pankration.shopMenu(player)
end

xi.module.registerCommand('pitshop', shopCommand)
