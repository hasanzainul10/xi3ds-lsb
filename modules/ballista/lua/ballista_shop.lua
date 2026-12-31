-----------------------------------
-- XI: Forever Offline: what Ballista Points and Brenner Marks buy (2026-12-21), from !pvp.
-- The cosmetics are only had here: nothing else on this server gives, sells or drops them. Keep it so when you add one
-- (hardcore_wardrobe.lua lets them into Mog Wardrobe 8 by itself). Each is bought once. Supplies are bought again and
-- again, with either kind of points.
-----------------------------------
-- No Module:new here: this file adds no overrides, and the server logs a module without any as an error.

xi = xi or {}
xi.ballista = xi.ballista or {}
xi.ballista.shop = xi.ballista.shop or {}

local shop = xi.ballista.shop

-- { item id, name, price, how many }
local supplies =
{
    { 1179, 'Shihei x99',          40, 99 },
    { 4198, 'Dragon Chronicles',  200,  1 },
    { 4164, 'Prism Powder x12',    40, 12 },
    { 4165, 'Silent Oil x12',      40, 12 },
    { 4155, 'Remedy x12',          60, 12 },
    { 4120, 'X-Potion',            15,  1 },
    { 4132, 'Hi-Ether',            10,  1 },
    { 5149, 'Sole Sushi x12',      60, 12 },
    { 4381, 'Meat Mithkabob x12',  40, 12 },
    { 4558, 'Yagudo Drink',         8,  1 },
    { 4213, 'Icarus Wing',         40,  1 },
    { 4181, 'Instant Warp',         5,  1 },
}

shop.stock =
{
    ballista =
    {
        {
            name  = 'Costumes',
            goods =
            {
                { 11321, 'Racing Silks orange', 300, 1 },
                { 11322, 'Racing Silks black',  300, 1 },
                { 11323, 'Racing Silks purple', 300, 1 },
                { 11324, 'Racing Silks sky',    300, 1 },
                { 11325, 'Racing Silks blue',   300, 1 },
                { 11326, 'Racing Silks red',    300, 1 },
                { 11327, 'Racing Silks white',  300, 1 },
                { 11328, 'Racing Silks green',  300, 1 },
                { 27760, 'Chocobo Masque +1',   500, 1 },
                { 27906, 'Chocobo Suit +1',     900, 1 },
            },
        },
        {
            name  = 'Look weapons',
            goods =
            {
                { 26414, 'Twinned Shield',        600, 1 },
                { 21623, 'Twinned Blade',         600, 1 },
                { 26409, 'Dullahan Shield',       900, 1 },
                { 21745, 'Dullahan Axe',          900, 1 },
                { 26412, 'Kamlanaut\'s Shield',  1200, 1 },
                { 20665, 'Kamlanaut\'s Sword',   1200, 1 },
                { 21609, 'Save the Queen II',    2000, 1 },
            },
        },
        { name = 'Supplies', goods = supplies },
    },

    brenner =
    {
        {
            name  = 'Costumes',
            goods =
            {
                { 25777, 'Iratsugo Happi (male)',  300, 1 },
                { 25778, 'Iratsume Happi (fem.)',  300, 1 },
                { 10446, 'Ahriman Cap',            400, 1 },
                { 25669, 'Crab Cap +1',            500, 1 },
                { 27718, 'Worm Masque +1',         500, 1 },
                { 27758, 'Bomb Masque +1',         500, 1 },
                { 25776, 'Black Chocobo Suit',    1000, 1 },
                { 26799, 'Behemoth Masque +1',    1000, 1 },
                { 26955, 'Behemoth Suit +1',      2000, 1 },
            },
        },
        {
            name  = 'Look weapons',
            goods =
            {
                { 20668, 'Firetongue', 600, 1 },
                { 22067, 'Levin',      800, 1 },
            },
        },
        { name = 'Supplies', goods = supplies },
    },
}

-- Every cosmetic of both shops, for Mog Wardrobe 8.
shop.cosmetics = function()
    local list = {}
    for _, shelves in pairs(shop.stock) do
        for _, shelf in ipairs(shelves) do
            if shelf.goods ~= supplies then
                for _, row in ipairs(shelf.goods) do
                    table.insert(list, row[1])
                end
            end
        end
    end

    return list
end

local isCosmetic = {}
for _, itemId in ipairs(shop.cosmetics()) do
    isCosmetic[itemId] = true
end

-- Buys one row. False and the reason when it cannot, and then nothing is taken.
shop.buy = function(player, gameKey, row)
    local purse                   = xi.ballista.games[gameKey].purse
    local itemId, _, price, count = unpack(row)
    if purse.get(player) < price then
        return false, string.format('you need %d %s and have %d', price, purse.name, purse.get(player))
    end

    -- A cosmetic or a Rare item is held once, and one in any bag counts.
    local item = GetReadOnlyItem(itemId)
    if not item then
        return false, 'this server does not know that item'
    end

    local isOnce = isCosmetic[itemId] or bit.band(item:getFlag(), xi.itemFlag.RARE) ~= 0
    if isOnce and player:hasItem(itemId) then
        return false, 'you already have one'
    end

    if player:getFreeSlotsCount() == 0 then
        return false, 'your inventory is full'
    end

    if not player:addItem({ id = itemId, quantity = count }) then
        return false, 'you cannot carry that'
    end

    purse.take(player, price)

    return true
end
