-----------------------------------
-- HELM skills: Pickett's shop near the auction house in Lower Jeuno (main.HELM_SKILLS, custom/late/helm_skills.lua)
--
-- Finds earn HELM points: 5 each where an area asks for 0, up to 25 where it asks for 80, and double for an unlocked item.
-- One skill brings in about 12000 on the way from 0 to 100.
--
-- The looks are only had here: nothing else on this server gives, sells or drops them. Keep it so when you add one
-- (hardcore_wardrobe.lua lets them into Mog Wardrobe 8 by itself). Each is bought once. The master's helm is not for sale:
-- it is for all four skills at 100.
--
-- A menu travels in one chat packet of 150 bytes: its title and every choice, each in quotes. The client cuts a longer one
-- off, and a row that is cut cannot be bought. So a shelf goes over pages: up to five rows, More while rows are left, and
-- Back. Nothing here asks another module for its menu helpers: Pankration has some, and a player can switch it off.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('helm_shop')

xi = xi or {}
xi.helmSkills = xi.helmSkills or {}

local channel    = xi.msg.channel.NS_SAY
local keeperName = 'Pickett'
local masterVar  = 'HelmSkill[Master]' -- 1 = all four skills reached 100, 2 = and the helm is given
local masterHelm = 11485               -- Spelunker's Helm
local menuBytes  = 150                 -- GP_SERV_COMMAND_CHAT_STD Mes[150]
local pageRows   = 5                   -- rows of a shelf on one page, where the bytes allow more
local moreLabel  = 'More'

-- isLook = only had here, bought once, and let into Mog Wardrobe 8. women = the item women wear, where it is another one
xi.helmSkills.stock =
{
    {
        name  = 'Field gear',
        goods =
        {
            { item = 14374, name = 'Field Tunica', price = 500 },
            { item = 14817, name = 'Field Gloves', price = 500 },
            { item = 14297, name = 'Field Hose',   price = 500 },
            { item = 14176, name = 'Field Boots',  price = 500 },
        },
    },

    {
        name  = 'Worker gear',
        goods =
        {
            { item = 14375, name = 'Worker Tunica', price = 2500 },
            { item = 14818, name = 'Worker Gloves', price = 2500 },
            { item = 14298, name = 'Worker Hose',   price = 2500 },
            { item = 14177, name = 'Worker Boots',  price = 2500 },
        },
    },

    {
        name   = 'Farmer\'s outfit',
        isLook = true,
        goods  =
        {
            { item = 27733, name = 'Straw Hat',    price = 1500, women = 27734 },
            { item = 27879, name = 'Overalls',     price = 1500, women = 27880 },
            { item = 28023, name = 'Work Gloves',  price = 1000, women = 28024 },
            { item = 28302, name = 'Thatch Boots', price = 1000, women = 28303 },
            { item = 23754, name = 'Sandogasa +1', price = 1500 },
            { item = 20909, name = 'Hoe',          price = 2000 },
            { item = 21820, name = 'Lost Sickle',  price = 2000 },
        },
    },

    {
        name   = 'Guild smocks',
        isLook = true,
        goods  =
        {
            { item = 11329, name = 'Carpenter\'s Smock',  price = 3000 },
            { item = 11330, name = 'Blacksmith\'s Smock', price = 3000 },
            { item = 11331, name = 'Goldsmith\'s Smock',  price = 3000 },
            { item = 11332, name = 'Weaver\'s Smock',     price = 3000 },
            { item = 11333, name = 'Tanner\'s Smock',     price = 3000 },
            { item = 11334, name = 'Boneworker\'s Smock', price = 3000 },
            { item = 11335, name = 'Alchemist\'s Smock',  price = 3000 },
            { item = 11336, name = 'Culinarian\'s Smock', price = 3000 },
            { item = 11337, name = 'Fisherman\'s Smock',  price = 3000 },
            { item = 23801, name = 'Cancrine Apron +1',   price = 3000 },
        },
    },

    {
        name   = 'Trainee tools',
        isLook = true,
        goods  =
        {
            { item = 18502, name = 'Trainee Axe',      price = 1500 },
            { item = 18763, name = 'Trainee Scissors', price = 1500 },
            { item = 19274, name = 'Trainee Burin',    price = 1500 },
        },
    },

    {
        name  = 'Tools by the dozen',
        goods =
        {
            { item = xi.item.PICKAXE, name = 'Pickaxe x12', price = 60, count = 12 },
            { item = xi.item.HATCHET, name = 'Hatchet x12', price = 60, count = 12 },
            { item = xi.item.SICKLE,  name = 'Sickle x12',  price = 60, count = 12 },
        },
    },
}

-- Every look that is only had here, for Mog Wardrobe 8
xi.helmSkills.cosmetics = function()
    local list = { masterHelm }
    for _, shelf in ipairs(xi.helmSkills.stock) do
        if shelf.isLook then
            for _, row in ipairs(shelf.goods) do
                table.insert(list, row.item)
                if row.women then
                    table.insert(list, row.women)
                end
            end
        end
    end

    return list
end

-- Buys one row. The reason when it cannot, and then nothing is taken.
local function buy(player, shelf, row)
    local itemId = row.women and player:getGender() == 0 and row.women or row.item
    local points = player:getCharVar(xi.helmSkills.POINTS)
    if points < row.price then
        return string.format('That is %d points, and you have %d.', row.price, points)
    elseif shelf.isLook and player:hasItem(itemId) then
        return 'You already have one.'
    elseif player:getFreeSlotsCount() == 0 then
        return 'Your bag is full.'
    elseif not player:addItem({ id = itemId, quantity = row.count or 1 }) then
        return 'You cannot carry that.'
    end

    player:setCharVar(xi.helmSkills.POINTS, points - row.price)

    return nil
end

local function show(player, menu)
    -- One menu closes before the next opens.
    player:timer(100, function(playerArg)
        playerArg:customMenu(menu)
    end)
end

-- One page of a menu, from the row it starts at. rows = { label, function(player, first) }: a row is told the page it is on,
-- so a shelf can open there again. last is the choice every page ends with, most the rows a page may have (nil: as many
-- as fit).
local function showPage(player, title, rows, last, first, most)
    local options = {}
    local used    = #title + 2 + #last[1] + 2
    local index   = first
    while index <= #rows do
        local row  = rows[index]
        local size = #row[1] + 2
        local more = index < #rows and #moreLabel + 2 or 0
        if #options > 0 and (#options == most or used + size + more > menuBytes) then
            break
        end

        table.insert(options,
        {
            row[1],
            function(chooser)
                row[2](chooser, first)
            end,
        })

        used  = used + size
        index = index + 1
    end

    if index <= #rows then
        table.insert(options,
        {
            moreLabel,
            function(chooser)
                showPage(chooser, title, rows, last, index, most)
            end,
        })
    end

    table.insert(options, last)
    show(player, { title = title, options = options })
end

local openShelves
local openShelf

local function confirm(player, shelf, row, first)
    show(player,
    {
        title   = string.format('%s for %d points?', row.name, row.price),
        options =
        {
            {
                'Buy',
                function(buyer)
                    local problem = buy(buyer, shelf, row)
                    buyer:printToPlayer(problem or string.format('Here you go: %s. You have %d points left.', row.name, buyer:getCharVar(xi.helmSkills.POINTS)), channel, keeperName)
                    openShelf(buyer, shelf, first)
                end,
            },
            {
                'Back',
                function(buyer)
                    openShelf(buyer, shelf, first)
                end,
            },
        },
    })
end

openShelf = function(player, shelf, first)
    local rows = {}
    for _, row in ipairs(shelf.goods) do
        table.insert(rows,
        {
            string.format('%s: %d', row.name, row.price),
            function(chooser, pageFirst)
                confirm(chooser, shelf, row, pageFirst)
            end,
        })
    end

    showPage(player, string.format('%s (you have %d)', shelf.name, player:getCharVar(xi.helmSkills.POINTS)), rows, { 'Back', openShelves }, first or 1, pageRows)
end

openShelves = function(player)
    local rows = {}
    for _, shelf in ipairs(xi.helmSkills.stock) do
        table.insert(rows,
        {
            shelf.name,
            function(chooser)
                openShelf(chooser, shelf)
            end,
        })
    end

    local last =
    {
        'Nothing today',
        function(chooser)
            chooser:printToPlayer('Good digging out there.', channel, keeperName)
        end,
    }

    showPage(player, string.format('HELM points: %d', player:getCharVar(xi.helmSkills.POINTS)), rows, last, 1)
end

local function onTrigger(player)
    if not xi.helmSkills.isFor(player) then
        player:printToPlayer('You gather the old way, and that earns no points here.', channel, keeperName)
        return
    end

    if player:getCharVar(masterVar) == 1 then
        if player:getFreeSlotsCount() == 0 or not player:addItem(masterHelm) then
            player:printToPlayer('All four trades mastered! I have a helm for you. Make some room in your bag and talk to me again.', channel, keeperName)
            return
        end

        player:setCharVar(masterVar, 2)
        player:messageSpecial(zones[player:getZoneID()].text.ITEM_OBTAINED, masterHelm)
        player:printToPlayer('All four trades mastered! This helm is yours. You will not find another like it.', channel, keeperName)
        return
    end

    player:printToPlayer('Every find earns you points. The deeper the area, the more it brings.', channel, keeperName)
    openShelves(player)
end

xi.helmSkills.openShop = function(zone)
    zone:insertDynamicEntity({
        objtype    = xi.objType.NPC,
        name       = 'HelmShop',
        packetName = keeperName,
        look       = '0x01000301EB106920693069406950006000700000', -- a Hume in Worker gear and the master's helm
        x          = -29.478,
        y          = 0.000,
        z          = -45.849,
        rotation   = 104,
        onTrigger  = onTrigger,
    })
end

m:addOverride('xi.zones.Lower_Jeuno.Zone.onInitialize', function(zone)
    super(zone)

    if xi.helmSkills.isOn() then
        xi.helmSkills.openShop(zone)
    end
end)

return m
