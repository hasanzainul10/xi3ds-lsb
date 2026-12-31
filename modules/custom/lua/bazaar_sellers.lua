-----------------------------------
-- AFK bazaars and a crafter (XI: Forever Offline, 2026-12-01: Hurami, from Art-Machine's "CRAFT-bot?" suggestion)
--
-- Back in the era, players left their characters by the Auction House with a bazaar open. This puts some there:
--   * Bazaar sellers: 1 to 4 by the Auction House in each town that has one (San d'Oria, Port Bastok, Bastok Mines,
--     Bastok Markets, Windurst Walls, Windurst Woods, Ru'Lude Gardens, Lower Jeuno, Aht Urhgan Whitegate). Who they
--     are, where they sit and what they sell changes every real day (the PC's own midnight): crystals, food, medicine,
--     ninja tools, ammunition, crafting materials, beastmaster supplies. Prices are 10% under the Auction House's fair
--     price (the same prices the auction house simulator and the bot players use, with the launcher's AH price rate).
--     Each has a limited stock for the day, shared by everyone on this server and kept through restarts; what was
--     bought beyond it (the shop window cannot shrink while it is open) is taken back and the gil given back.
--   * The collector (Lower Jeuno, always there): sells the era NM pop items that can only be crafted and never go
--     on the Auction House (Hakutaku Eye Cluster and the others in COLLECTOR below), one or two of each per day.
--   * The crafter (Lower Jeuno, always there): crafts only the collector's pop items (Hakutaku Eye Cluster and the
--     others in COLLECTOR), from your own crystal and ingredients, for a small fee. Never breaks, and always gives the
--     pop item itself (never an HQ version, which would not pop the NM). Era recipes only (the server's own
--     synth_recipes.sql, content switches as for your own synths). Every other synth you still make yourself.
--   * Hardcore Iron, Steel and Silver characters cannot use them (no bazaars, no trades); Randomized can.
-- They look like players (the crowds' looks and names) and sit by the counter. Talk to a seller to open the bazaar.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/shop')
require('scripts/globals/npc_util')
-----------------------------------
local m = Module:new('bazaar_sellers')

local B = {}
xi.bazaarSellers = B

B.DISCOUNT = 0.90
B.AREAS = { 230, 232, 234, 235, 239, 241, 243, 245, 50 }   -- towns with an Auction House (crowds_data 'ah' spots)
B.JEUNO = 245
B.MIN_SELLERS, B.MAX_SELLERS = 1, 4
B.FEE_PER_LEVEL, B.FEE_MIN = 20, 100                       -- the crafter's fee: 20 gil per recipe level, at least 100
B.CRAFTER_SKILL = 100                                      -- era cap
B.VAR = '[Bazaar]'

-- what sellers carry (item ids; every one has a fair price in bots_craft_data.lua)
B.THEMES = {
    crystals  = { 4096, 4097, 4098, 4099, 4100, 4101, 4102, 4103 },
    clusters  = { 4104, 4105, 4106, 4107, 4108, 4109, 4110, 4111 },
    food      = { 4381, 4398, 5174, 4376, 4438, 4442, 4422, 4423, 4441, 4421, 4413, 4410, 5166, 4394, 4578, 4409,
                  4499, 4489, 4419, 4390, 4407, 4416, 4456, 4555, 4558, 4468, 4563, 4302 },
    medicine  = { 4112, 4116, 4128, 4132, 4151, 4150, 4148, 4154, 4155, 4164, 4165, 4156, 4213 },
    ninja     = { 1161, 1164, 1167, 1170, 1173, 1179, 1182, 1191, 1194 },
    ammo      = { 17320, 17321, 18154, 18155, 18156, 18148, 18149, 18150 },
    materials = { 643, 644, 645, 640, 641, 642, 651, 652, 698, 694, 691, 690, 699, 912, 505, 850, 835, 820, 818, 922,
                  930, 4509, 936, 610, 4370, 623, 834 },
    beast     = { 17016, 17017, 17018, 17019, 17020, 17021, 17860, 17862, 17864, 17866, 17870, 17876, 17885, 17887,
                  17889, 17891 },
}
B.THEME_WEIGHT = { crystals = 30, food = 24, medicine = 18, materials = 15, ninja = 10, ammo = 8, beast = 6, clusters = 4 }

-- the collector's pop items (crafted only, never on the Auction House): item id, price, stock per day
B.COLLECTOR = {
    { 1298, 500000, 2 },  -- Hakutaku Eye Cluster (Hakutaku, Den of Rancor)
    { 1825, 500000, 2 },  -- Antlion Trap (Feeler Antlion, Attohwa Chasm)
    { 1823, 500000, 2 },  -- Shrimp Lantern (Shen, Bibiki Bay)
    { 5210, 500000, 2 },  -- Bowl of Adamantoise Soup (Kurrea, Lufaise Meadows)
    { 12359, 500000, 2 },  -- Hickory Shield (Gration, Misareaux Coast)
    { 1827, 500000, 1 },  -- Premium Bag (Goblin Collector, Newton Movalpolos)
    { 18014, 500000, 2 },  -- Odorous Knife (Culberry, Pso'Xja)
    { 1824, 500000, 2 },  -- Haunted Muleta (Geush Urvan, Uleguerand Range)
}
B.COLLECTOR_NAME, B.CRAFTER_NAME = 'Curiomira', 'Tinkertoto'

-- the only things the crafter makes: the collector's pop items
B.CRAFTS = {}
for _, c in ipairs(B.COLLECTOR) do
    B.CRAFTS[c[1]] = true
end

local ANIM_SIT = 47
local RACE_WEIGHT = { 16, 14, 14, 10, 14, 12, 12, 8 }

-------------------------------------------------------------------------------- small helpers
-- one random number stream per day and area (the same sellers after a restart)
local function stream(seed)
    local s = seed % 2147483647
    if s <= 0 then
        s = s + 2147483646
    end

    return function(a, b)
        s = (s * 16807) % 2147483647
        local r = (s - 1) / 2147483646
        if a then
            return a + math.floor(r * (b - a + 1))
        end

        return r
    end
end

local function weighted(r, weights, keys)
    local total = 0
    for _, k in ipairs(keys) do
        total = total + (weights[k] or 0)
    end

    local roll = r() * total
    for _, k in ipairs(keys) do
        roll = roll - (weights[k] or 0)
        if roll < 0 then
            return k
        end
    end

    return keys[#keys]
end

function B.today()
    return tonumber(os.date('%Y%m%d'))
end

local craftOk, craft = pcall(require, 'modules/custom/lua/bots_craft')
if not craftOk or type(craft) ~= 'table' then
    craft = nil
end

-- the Auction House's fair price for one (a stack price split over the stack when there is one), with the AH rate
function B.unitPrice(id)
    if not craft or type(craft.priceOfFull) ~= 'function' and type(craft.priceOf) ~= 'function' then
        return nil, 1
    end

    local single, stack, size = nil, nil, 1
    if type(craft.priceOfFull) == 'function' then
        single, stack, size = craft.priceOfFull(id)
    else
        single = craft.priceOf(id)
    end

    size = tonumber(size) or 1
    if stack and stack > 0 and size > 1 then
        return stack / size, size
    end

    return single, size
end

function B.price(id)
    local unit = B.unitPrice(id)
    if not unit or unit <= 0 then
        return nil
    end

    return math.max(1, math.floor(unit * B.DISCOUNT + 0.5))
end

local function blocked(player)
    if xi.hardcore and type(xi.hardcore.mode) == 'function' then
        local ok, mode = pcall(xi.hardcore.mode, player)
        return ok and mode ~= nil and ((mode >= 1 and mode <= 3) or mode == xi.hardcore.ERA)
    end

    return false
end

local function say(player, who, text)
    player:printToPlayer(text, (xi.msg and xi.msg.channel and xi.msg.channel.SAY) or 0, who)
end

local function system(player, text)
    player:printToPlayer(text, (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0)
end

-------------------------------------------------------------------------------- who sells what today
-- The day's sellers of one area: { { slot, race, face, job, theme names, items = { {id, price, stock} } } }
function B.layout(day, zoneId)
    local r = stream(day * 7919 + zoneId * 104729 + 13)
    local keys = { 'crystals', 'food', 'medicine', 'materials', 'ninja', 'ammo', 'beast', 'clusters' }
    local out = {}
    for slot = 1, r(B.MIN_SELLERS, B.MAX_SELLERS) do
        local themes = { weighted(r, B.THEME_WEIGHT, keys) }
        if r() < 0.4 then
            local second = weighted(r, B.THEME_WEIGHT, keys)
            if second ~= themes[1] then
                themes[2] = second
            end
        end

        local want = r(4, 8)
        local items, seen = {}, {}
        for _ = 1, 40 do
            if #items >= want then
                break
            end

            local pool = B.THEMES[themes[r(1, #themes)]]
            local id = pool[r(1, #pool)]
            if not seen[id] then
                seen[id] = true
                local price = B.price(id)
                local _, size = B.unitPrice(id)
                if price then
                    local stock
                    if size >= 99 then
                        stock = r(33, 99)
                    elseif size >= 12 then
                        stock = size * r(1, 3)
                    else
                        stock = r(3, 12)
                    end

                    items[#items + 1] = { id = id, price = price, stock = stock }
                end
            end
        end

        if #items > 0 then
            out[#out + 1] = { slot = slot, race = weighted(r, RACE_WEIGHT, { 1, 2, 3, 4, 5, 6, 7, 8 }), face = r(0, 15),
                              jobRoll = r(), themes = themes, items = items, seed = day * 31 + zoneId * 7 + slot }
        end
    end

    return out
end

-------------------------------------------------------------------------------- stock kept through restarts
local function soldKey(zoneId, slot, itemId)
    return string.format('%s%d.%d.%d', B.VAR, zoneId, slot, itemId)
end

function B.sold(zoneId, slot, itemId)
    return GetServerVariable(soldKey(zoneId, slot, itemId))
end

function B.addSold(zoneId, slot, itemId, qty)
    SetServerVariable(soldKey(zoneId, slot, itemId), B.sold(zoneId, slot, itemId) + qty)
end

-- a new day: what was sold yesterday is forgotten (yesterday's sellers are worked out again to find their keys)
function B.newDay(day)
    local last = GetServerVariable(B.VAR .. 'day')
    if last == day then
        return false
    end

    if last > 0 then
        for _, zoneId in ipairs(B.AREAS) do
            for _, s in ipairs(B.layout(last, zoneId)) do
                for _, it in ipairs(s.items) do
                    SetServerVariable(soldKey(zoneId, s.slot, it.id), 0)
                end
            end
        end

        for i, it in ipairs(B.COLLECTOR) do
            SetServerVariable(soldKey(B.JEUNO, 90, it[1]), 0)
        end
    end

    SetServerVariable(B.VAR .. 'day', day)
    return true
end

-------------------------------------------------------------------------------- places by the counter
local function ahSpots(zoneId)
    local list = {}
    if xi.crowds and type(xi.crowds.zoneSpots) == 'function' then
        local ok, spots = pcall(xi.crowds.zoneSpots, zoneId)
        for _, s in ipairs(ok and spots or {}) do
            if s.kind == 'ah' then
                list[#list + 1] = s
            end
        end
    end

    return list
end

-- a little way back from an Auction House spot (the spot faces the counter), facing away from the counter
function B.placeBehind(zoneId, spot, back, side)
    local a = (spot.rot or 0) * 2 * math.pi / 256
    local fx, fz = math.cos(a), -math.sin(a)          -- the way the spot faces (towards the counter)
    local cand = { x = spot.x - fx * back - fz * side, y = spot.y, z = spot.z - fz * back + fx * side }
    local x, y, z = cand.x, cand.y, cand.z
    if xi.navguard and type(xi.navguard.snap) == 'function' then
        local ok, rx, ry, rz = pcall(xi.navguard.snap, zoneId, cand, spot, 'anchor')
        if ok and rx then
            x, y, z = rx, ry, rz
        end
    end

    return { x = x, y = y, z = z, rot = ((spot.rot or 0) + 128) % 256 }
end

-------------------------------------------------------------------------------- the people
local live = {}      -- zoneId -> { day = n, npcs = { [npcId] = seller } }
local names = {}     -- names in use today (never twice)

local function lookAndName(race, face, jobRoll, seed, zoneId, fixedName)
    -- the crowds' own looks and names, made the same way every time for this seller and day
    local look, name = string.format('0x0100%02X%02X', face, race) .. string.rep('0', 32), fixedName
    if xi.crowds and type(xi.crowds.makeLook) == 'function' then
        math.randomseed(seed)
        local levels = xi.crowds.levels and xi.crowds.levels(zoneId) or nil
        local bracket = 30
        for lv in pairs(levels or {}) do
            if lv > bracket and lv <= 75 then
                bracket = lv
            end
        end

        local okJob, job = pcall(xi.crowds.pickJob, bracket)
        local okLook, l = pcall(xi.crowds.makeLook, race, face, okJob and job or 'WAR', bracket)
        if okLook and l then
            look = l
        end

        if not name and type(xi.crowds.makeName) == 'function' then
            local okName, n = pcall(xi.crowds.makeName, race, names)
            name = okName and n or nil
        end

        math.randomseed(os.time() + math.floor((os.clock() * 1000) % 100000))
    end

    return look, name or ('Seller' .. seed % 1000)
end

local function spawn(zone, at, look, name, handlers)
    local npc = zone:insertDynamicEntity({
        objtype              = xi.objType.NPC,
        name                 = 'Bazaar' .. name,
        packetName           = name,
        look                 = look,
        x                    = at.x,
        y                    = at.y,
        z                    = at.z,
        rotation             = at.rot,
        widescan             = 0,
        entityFlags          = (xi.crowds and xi.crowds.entityFlags and xi.crowds.entityFlags()) or 27,
        releaseIdOnDisappear = true,
        onTrigger            = handlers.onTrigger,
        onTrade              = handlers.onTrade,
        onShopBuy            = handlers.onShopBuy,
    })
    if npc then
        npc:setAnimation(ANIM_SIT)
    end

    return npc
end

local ensure -- (below)

-- the stock still there: { {id, price}, ... } for the shop window
local function openStock(seller)
    local list = {}
    for _, it in ipairs(seller.items) do
        if B.sold(seller.zone, seller.slot, it.id) < it.stock then
            list[#list + 1] = { it.id, it.price }
        end
    end

    return list
end

local function sellerOf(npc)
    local here = live[npc:getZoneID()]
    return here and here.npcs[npc:getID()] or nil
end

local function onSellerTrigger(player, npc)
    local seller = sellerOf(npc)
    if not seller then
        return
    end

    if blocked(player) then
        system(player, 'Your hardcore rules do not allow bazaars.')
        return
    end

    if seller.day ~= B.today() then
        ensure(npc:getZone())    -- a new day: this seller has packed up and someone else sits here
        system(player, npc:getPacketName() .. ' has packed up for the day.')
        return
    end

    local stock = openStock(seller)
    if #stock == 0 then
        say(player, npc:getPacketName(), seller.collector and 'all sold today, come back tomorrow'
            or 'sold out, sorry! back tomorrow')
        return
    end

    system(player, npc:getPacketName() .. "'s bazaar" .. (seller.collector and ' (crafted NM pop items)' or ''))
    xi.shop.general(player, stock)
end

-- the shop window stays open after the last one went: anything bought beyond the stock is taken back, gil returned
local function onSellerBuy(player, npc, itemId, quantity, gil)
    local seller = sellerOf(npc)
    if not seller then
        return
    end

    for _, it in ipairs(seller.items) do
        if it.id == itemId then
            local left = math.max(0, it.stock - B.sold(seller.zone, seller.slot, itemId))
            local kept = math.min(quantity, left)
            local back = quantity - kept
            if back > 0 then
                player:delItem(itemId, back)
                player:addGil(back * math.floor(gil / math.max(1, quantity)))
                say(player, npc:getPacketName(), kept > 0 and string.format('only had %d of those, here is the rest of your gil', kept)
                    or 'oops, that one just sold out. here is your gil back')
            end

            if kept > 0 then
                B.addSold(seller.zone, seller.slot, itemId, kept)
            end

            return
        end
    end
end

-------------------------------------------------------------------------------- the crafter
local recipes -- key -> recipe (lazy: read once from sql/synth_recipes.sql)

local function contentOn(tag)
    if tag == nil or tag == '' or tag == 'NULL' then
        return true
    end

    local main = xi.settings and xi.settings.main or {}
    local on = main['ENABLE_' .. tag]
    local restrict = main.RESTRICT_CONTENT
    local isOn = on == true or (type(on) == 'number' and on ~= 0)
    local restricts = restrict == true or (type(restrict) == 'number' and restrict ~= 0)
    return isOn or not restricts
end

local function keyOf(crystal, ingredients)
    local list = {}
    for _, id in ipairs(ingredients) do
        list[#list + 1] = id
    end

    table.sort(list)
    return crystal .. ':' .. table.concat(list, ',')
end

-- one line of synth_recipes.sql -> recipe, or nil (desynthesis, a commented-out line, content switched off)
function B.parseRecipe(line)
    if line:sub(1, 26) ~= 'INSERT INTO `synth_recipes' then
        return nil
    end

    local body = line:match('VALUES%s*%((.*)%)%s*;')   -- a comment may follow the ';' (Premium Bag's line has one)
    if not body then
        return nil
    end

    local v = {}
    local rest = body
    for _ = 1, 29 do
        local num, after = rest:match('^%s*(%d+)%s*,(.*)$')
        if not num then
            return nil
        end

        v[#v + 1] = tonumber(num)
        rest = after
    end

    local tag = rest:match(",%s*'([^']*)'%s*$") or ''
    local name = rest:match("^%s*'(.-)'%s*,") or ''
    if v[2] ~= 0 or not contentOn(tag) then
        return nil
    end

    local ingredients = {}
    for i = 14, 21 do
        if v[i] > 0 then
            ingredients[#ingredients + 1] = v[i]
        end
    end

    local level = 0
    for i = 4, 11 do
        level = math.max(level, v[i])
    end

    return { id = v[1], skills = { v[4], v[5], v[6], v[7], v[8], v[9], v[10], v[11] }, level = level,
             crystal = v[12], hqCrystal = v[13], ingredients = ingredients,
             result = { v[22], v[23], v[24], v[25] }, qty = { v[26], v[27], v[28], v[29] }, name = name }
end

function B.loadRecipes(path)
    local list = {}
    local file = io.open(path or 'sql/synth_recipes.sql', 'r')
    if not file then
        print('[bazaar] the crafter has no recipes: sql/synth_recipes.sql could not be read')
        return list
    end

    for line in file:lines() do
        local r = B.parseRecipe(line)
        if r and B.CRAFTS[r.result[1]] then
            for _, crystal in ipairs({ r.crystal, r.hqCrystal }) do
                if crystal and crystal > 0 then
                    local key = keyOf(crystal, r.ingredients)
                    list[key] = list[key] or r
                end
            end
        end
    end

    file:close()
    return list
end

-- the crafter's quality: the game's own HQ tiers for a crafter at CRAFTER_SKILL in every craft (synthutils.cpp)
function B.quality(recipe, roll)
    roll = roll or math.random
    local tier = 4
    for _, need in ipairs(recipe.skills) do
        if need > 0 then
            local diff = need - B.CRAFTER_SKILL
            local t
            if diff >= 1 then
                return 0
            elseif diff >= -10 then
                t = 1
            elseif diff >= -30 then
                t = 2
            elseif diff >= -50 then
                t = 3
            else
                t = 4
            end

            tier = math.min(tier, t)
        end
    end

    local chance = ({ 1.5625, 6.25, 25, 50 })[tier] or 0
    if roll() * 100 > chance then
        return 0
    end

    if tier <= 1 then
        return 1
    end

    local hq = 1
    for _ = 1, (tier == 2 and 1 or 2) do
        if roll() * 100 <= 25 then
            hq = hq + 1
        else
            break
        end
    end

    return hq
end

function B.fee(recipe)
    return math.max(B.FEE_MIN, B.FEE_PER_LEVEL * recipe.level)
end

local function onCrafterTrigger(player, npc)
    if blocked(player) then
        system(player, 'Your hardcore rules do not allow trades with other adventurers.')
        return
    end

    say(player, npc:getPacketName(), "i only make the rare pop items nobody sells, like Curiomira's: Hakutaku Eye Cluster, "
        .. 'Antlion Trap, Shrimp Lantern, Adamantoise Soup, Hickory Shield, Premium Bag, Odorous Knife, Haunted Muleta. '
        .. 'trade me the crystal and every ingredient, i never break, 20 gil per recipe level')
end

local function onCrafterTrade(player, npc, trade)
    local name = npc:getPacketName()
    if blocked(player) then
        system(player, 'Your hardcore rules do not allow trades with other adventurers.')
        return
    end

    recipes = recipes or B.loadRecipes()
    local crystal, ingredients = nil, {}
    for slot = 0, 7 do
        local id = trade:getItemId(slot)
        local qty = trade:getSlotQty(slot)
        if id and id > 0 and qty and qty > 0 then
            for _ = 1, qty do
                if (id >= 4096 and id <= 4103) or (id >= 4238 and id <= 4245) then   -- crystals, HQ crystals
                    if crystal then
                        say(player, name, 'just one crystal please, one synth at a time')
                        return
                    end

                    crystal = id
                else
                    ingredients[#ingredients + 1] = id
                end
            end
        end
    end

    if not crystal or #ingredients == 0 or #ingredients > 8 then
        say(player, name, 'trade me one crystal and all the ingredients of one synth')
        return
    end

    local recipe = recipes[keyOf(crystal, ingredients)]
    if not recipe then
        say(player, name, "sorry, i only make the rare pop items, like the Hakutaku Eye Cluster. "
            .. 'check the recipe, or make that one yourself')
        return
    end

    local fee = B.fee(recipe)
    if player:getGil() < fee then
        say(player, name, string.format('that one is %d gil for my trouble', fee))
        return
    end

    local result, qty = recipe.result[1], recipe.qty[1]   -- always the pop item itself, never an HQ version

    local item = GetItemByID(result)
    if item and bit.band(item:getFlag(), xi.itemFlag.RARE) ~= 0 and player:hasItem(result) then
        say(player, name, "you already have one of those and can't carry two")
        return
    end

    if not npcUtil.giveItem(player, { { result, math.max(1, qty) } }) then
        return    -- no room: nothing taken
    end

    player:confirmTrade()
    player:delGil(fee)
    say(player, name, string.format('there you go. %d gil please, thanks!', fee))
end

-------------------------------------------------------------------------------- an area's sellers
local function remove(zoneId)
    local here = live[zoneId]
    if not here then
        return
    end

    for id, seller in pairs(here.npcs) do
        local npc = GetNPCByID(id)
        if npc then
            pcall(function()
                npc:hideName(true)
            end)
            npc:setStatus(xi.status.DISAPPEAR)
            pcall(function()
                npc:updateToEntireZone(xi.status.DISAPPEAR, 0)
            end)
        end

        names[seller.name or ''] = nil
    end

    live[zoneId] = nil
end

ensure = function(zone)
    if not zone then
        return
    end

    local zoneId = zone:getID()
    local day = B.today()
    B.newDay(day)
    if live[zoneId] and live[zoneId].day == day then
        return
    end

    remove(zoneId)
    local spots = ahSpots(zoneId)
    if #spots == 0 then
        return
    end

    local here = { day = day, npcs = {} }
    live[zoneId] = here
    local sellerHandlers = { onTrigger = onSellerTrigger, onShopBuy = onSellerBuy }
    local sellers = B.layout(day, zoneId)
    for i, s in ipairs(sellers) do
        -- spread along the counter, a little way back from it
        local spot = spots[math.max(1, math.min(#spots, math.floor((i - 0.5) * #spots / #sellers) + 1))]
        local at = B.placeBehind(zoneId, spot, 3.0, ((s.seed % 3) - 1) * 0.8)
        local look, name = lookAndName(s.race, s.face, s.jobRoll, s.seed, zoneId)
        local npc = spawn(zone, at, look, name, sellerHandlers)
        if npc then
            here.npcs[npc:getID()] = { zone = zoneId, slot = s.slot, items = s.items, day = day, name = name }
        end
    end

    if zoneId == B.JEUNO then
        local first, last = spots[1], spots[#spots]
        local items = {}
        for _, c in ipairs(B.COLLECTOR) do
            items[#items + 1] = { id = c[1], price = c[2], stock = c[3] }
        end

        local look = lookAndName(7, 3, 0.5, 7007, zoneId, B.COLLECTOR_NAME)
        local npc = spawn(zone, B.placeBehind(zoneId, first, 4.5, 0), look, B.COLLECTOR_NAME, sellerHandlers)
        if npc then
            here.npcs[npc:getID()] = { zone = zoneId, slot = 90, items = items, day = day, collector = true }
        end

        local crafterLook = lookAndName(5, 9, 0.5, 5005, zoneId, B.CRAFTER_NAME)
        local crafter = spawn(zone, B.placeBehind(zoneId, last, 4.5, 0), crafterLook, B.CRAFTER_NAME,
            { onTrigger = onCrafterTrigger, onTrade = onCrafterTrade })
        if crafter then
            crafter:setAnimation(0)   -- the crafter stands
            here.npcs[crafter:getID()] = { zone = zoneId, slot = 91, items = {}, day = day, crafter = true }
        end
    end
end
B.ensure = ensure

local isArea = {}
for _, id in ipairs(B.AREAS) do
    isArea[id] = true
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if BotIsBot and BotIsBot(player:getID()) then
        return result
    end

    if isArea[player:getZoneID()] then
        player:timer(3000, function(p)
            local ok, err = pcall(ensure, p:getZone())
            if not ok then
                print('[bazaar] ' .. tostring(err))
            end
        end)
    end

    return result
end)

return m
