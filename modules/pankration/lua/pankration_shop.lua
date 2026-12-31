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

-----------------------------------
-- Menus that fit (2026-12-18, Hexblood's ticket kupo-105: "XP ring section has an error in the listing for Champ ring")
-----------------------------------
-- A menu travels in one chat packet of 150 bytes (GP_SERV_COMMAND_CHAT_STD Mes[150]): the title and every choice, each
-- in quotes. The client gets a longer one cut off. The experience rings menu was 213 bytes: the Champion's Ring read
-- "+", and the Pankrator's Ring and Back were not there at all. Each ring's "Buy the ... ?" question was 154 to 159:
-- its answers were cut, so the rings could not be bought. With two skill rings owned, their first page was over too.
-- fitMenu makes any menu fit: a title that is too long is said in the chat log in full and shortened in the menu, and
-- choices that still do not fit go to further pages behind "More". The menu's own last choice (Back, No, Never mind)
-- is the last choice of the last page, as it was.
--
-- (2026-12-24, Decimus: "when I select pankration ring, nothing happens ... I was able to buy champions ring np")
-- The answer comes back in a tell of 128 bytes (GP_CLI_COMMAND_CHAT_NAME Mes[128]) that holds the trainer's name, the
-- title and the choice: GMTELL(<name>): Question(<title>): Result (<choice>). Too long together and its end is cut
-- off; the server then finds no choice that reads like it, and nothing happens, without a word. Under the experience
-- rings' title a trainer with a 7 letter name could buy the Champion's Ring (127 bytes) and not the Pankrator's Ring
-- (129); a longer name lost more of them. fitMenu also shortens the title until the longest choice of its page comes
-- back whole (the full title is said in the chat log, as for a title that is too long to send).
xi.pankration.MENU_BYTES        = 150
xi.pankration.MENU_MORE         = 'More'
xi.pankration.MENU_ANSWER_BYTES = 127 -- (one under the 128: whether the last byte can be used was not seen)

local ANSWER_WRAP = #'GMTELL(): Question(): Result ()'
local NAME_MOST   = 15 -- the longest name a character can have
local TITLE_LEAST = 8  -- a title is never cut shorter than this for the answer's sake

local function menuBytes(title, options, first)
    local total = #title + 2
    for i = first or 1, #options do
        total = total + #tostring(options[i][1]) + 2
    end

    return total
end

xi.pankration.menuBytes = function(menu)
    return menuBytes(tostring(menu.title or ''), menu.options or {})
end

-- a long text as chat lines (a chat line is cut after 150 bytes too): broken at spaces
local function sayLong(player, text)
    local line = ''
    for word in text:gmatch('%S+') do
        if line ~= '' and #line + #word + 1 > 140 then
            player:printToPlayer(line, xi.msg.channel.SYSTEM_3)
            line = word
        else
            line = line == '' and word or (line .. ' ' .. word)
        end
    end

    if line ~= '' then
        player:printToPlayer(line, xi.msg.channel.SYSTEM_3)
    end
end

-- how many bytes a title and one choice may be together for this player's answer to come back whole
xi.pankration.menuAnswerRoom = function(player)
    local name = NAME_MOST
    local ok, got = pcall(function()
        return player:getName()
    end)
    if ok and type(got) == 'string' and #got > 0 then
        name = math.min(#got, NAME_MOST)
    end

    return xi.pankration.MENU_ANSWER_BYTES - ANSWER_WRAP - name
end

local function longestChoice(options)
    local longest = 0
    for _, option in ipairs(options) do
        longest = math.max(longest, #tostring(option[1]))
    end

    return longest
end

-- menu: { title, options = { { label, function }, ... } }. first: the choice a later page starts at.
xi.pankration.fitMenu = function(player, menu, first)
    local limit   = xi.pankration.MENU_BYTES
    local more    = xi.pankration.MENU_MORE
    local options = menu.options or {}
    local title   = tostring(menu.title or '')
    local answer  = xi.pankration.menuAnswerRoom(player)
    local said    = false
    first = first or 1

    if first == 1 and menuBytes(title, options) <= limit and #title + longestChoice(options) <= answer then
        return menu
    end

    -- the title: all of it if the choices leave room; else what is left beside the choices (when that is still a
    -- readable line), else what is left beside the longest choice and "More"
    local beside = limit - (menuBytes('', options) - 2) - 2
    if #title > beside then
        local longest = 0
        for _, option in ipairs(options) do
            longest = math.max(longest, #tostring(option[1]) + 2)
        end

        local room = beside >= 40 and beside or math.max(12, limit - longest - (#more + 2) - 2)
        if #title > room then
            if first == 1 then
                sayLong(player, title)
                said = true
            end

            title = title:sub(1, room - 3) .. '...'
        end
    end

    local page  = {}
    local used  = #title + 2
    local index = first
    while index <= #options do
        local size  = #tostring(options[index][1]) + 2
        local after = index == #options and 0 or (#more + 2) -- (room for "More" unless this is the last choice)
        if #page > 0 and used + size + after > limit then
            break
        end

        page[#page + 1] = options[index]
        used  = used + size
        index = index + 1
    end

    if index <= #options then
        local nextFirst = index
        page[#page + 1] = { more, function(p)
            p:timer(50, function(q)
                q:customMenu(xi.pankration.fitMenu(q, menu, nextFirst))
            end)
        end }
    end

    -- the answer: beside the longest choice of this page ("More" counts) the title may be this long
    local fits = math.max(TITLE_LEAST, answer - longestChoice(page))
    if #title > fits then
        if first == 1 and not said then
            sayLong(player, tostring(menu.title or ''))
        end

        title = title:sub(1, fits - 3) .. '...'
    end

    local fitted = {}
    for key, value in pairs(menu) do
        fitted[key] = value
    end

    fitted.title   = title
    fitted.options = page

    return fitted
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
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
