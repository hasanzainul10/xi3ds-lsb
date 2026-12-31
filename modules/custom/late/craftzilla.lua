-----------------------------------
-- XI: Forever Offline: Craftzilla in the game (2026-12-03, the user: "a crafting simulator but connected to your game ...
-- we can simultaneously build it in game like we've done with ventures / weather, it can be under /craftzilla").
--
-- The add-on's window (addons-src/craftzilla, /craftzilla) is the XIFO app's Crafting screen. Here is what stands behind
-- it in the game: !craftzilla, which the window sends for the player. One craft takes the materials and the crystal out
-- of the bags the character carries (inventory, Mog Satchel, Mog Sack, Mog Case; never what is worn), rolls the result
-- with the game's own crafting numbers (craftzilla_rules.lua, the same file the app's engine.ts was ported to: with
-- the character's crafting gear, guild support and food), puts the result into the inventory and raises the skill, right away. The
-- character does no crafting animation and can keep playing.
--
--   !craftzilla hello                  what the window needs to know: rates, content, skills, gil
--   !craftzilla craft <recipe> [1]     one craft; with 1, what is missing is bought first (auto-rebuy)
--   !craftzilla buy <item> <count>     buy materials: the guild / NPC shop price or the auction house price, the lower
--   !craftzilla stock <recipe> <n>     buy what is missing for n crafts of a recipe (1-12)
--   !craftzilla trove <recipe>         (2026-12-18) what XITrove holds of a recipe's materials
--
-- * One craft every 30 seconds a character (the window waits them out; a craft asked for sooner is refused).
-- * A hardcore character (Iron, Steel, Silver) buys only what guild and NPC shops sell: no auction house, as in the game.
-- * Recipes are the server's own, for the content that is switched on; key item recipes need their key item; a Rare
--   result you already hold is refused; a recipe more than 15 levels above the skill is refused.
-- * Every answer is a short line that starts with "cz|": the window reads them and keeps them out of the chat log.
--     cz|hello|rate|hq|cap|spec|modern|ahRate|ah|mode|tags|gil|seconds      cz|skills|8 skills (tenths)|8 ranks
--     cz|bought|item|count|price|shop or ah|gil                             cz|stocked|recipe|crafts|spent|gil
--     cz|result|recipe|outcome|item|qty|lost items|craft:tenths,...|gil     cz|stop|why
--     cz|trove|recipe|item:count,...   ("-" in the place of the list: no XITrove for this character)
--     (2026-12-18) hello has a 13th field: 1 = XITrove is read for this character (the window then asks "trove")
-- * (2026-12-18, Discord, Hasuko; Hurami: "yes craftzilla should read the trove") XITrove counts as well: its craft
--   storage and its plain stacks. The bags come first; what they lack for a craft is taken out of XITrove into the
--   inventory (its own withdrawals: XiTroveBagTake / XiTroveTake, wildthing's, nothing of his is changed here) and the
--   craft then runs as always. Auto-rebuy and "stock" buy only what bags and XITrove together do not hold. A world
--   without XITrove, a hub visitor, a refusal: everything is as it was before.
--
-- A command and nothing else, so there is no Module:new here (see drop_subjob.lua).
-----------------------------------
require('modules/module_utils')

local okData, D = pcall(require, 'modules/custom/lua/craftzilla_data')
local okRules, R = pcall(require, 'modules/custom/lua/craftzilla_rules')

xi = xi or {}
xi.craftzilla = xi.craftzilla or {}
local CZ = xi.craftzilla

local SKILL0   = 49                -- xi.skill.WOODWORKING; the eight crafts follow it
local CARRIED  = { 0, 5, 6, 7, 1, 2, 4, 9 }    -- inventory, Mog Satchel, Mog Sack, Mog Case; then (2026-12-08, FalconX51) Mog Safe, Storage, Mog Locker, Mog Safe 2
local COOLDOWN = 29                -- seconds between two crafts (the window's 30, less a second for the way here)
local NEXT_VAR = '[CZ]next'

local byId = {}
local material = {}                -- what can be bought here: the crystals and ingredients of the recipes, nothing else
if okData and type(D) == 'table' then
    for _, recipe in ipairs(D.recipes) do
        byId[recipe[1]] = recipe
        material[recipe[4]] = true
        for _, ingredient in ipairs(recipe[5]) do
            material[ingredient] = true
        end
    end
end

local function send(player, line)
    player:printToPlayer('cz|' .. line, xi.msg.channel.SYSTEM_3)
end

local function truthy(v)
    return v == true or (type(v) == 'number' and v ~= 0)
end

-- the character's own value for a setting (a hardcore profile's, or a hub visitor's), else the world's
local function setting(player, key, default)
    local value = nil
    local hardcore = xi.hardcore
    if hardcore and type(hardcore.rateFor) == 'function' then
        value = hardcore.rateFor(player, key)
    end

    if value == nil then
        local section, name = key:match('^(%w+)%.(.+)$')
        local settings = xi.settings and xi.settings[section]
        value = settings and settings[name]
    end

    return tonumber(value) or default
end

CZ.worldOf = function(player)
    local hardcore = xi.hardcore
    local mode = hardcore and type(hardcore.mode) == 'function' and hardcore.mode(player) or 0
    local main = xi.settings and xi.settings.main or {}
    local map = xi.settings and xi.settings.map or {}
    local tags = { [0] = true }
    for i, tag in ipairs(D.tags) do
        if tag ~= '' then
            -- (as luautils::IsContentEnabled: switched-off content only counts while content is restricted)
            tags[i - 1] = truthy(main['ENABLE_' .. tag]) or not truthy(main.RESTRICT_CONTENT)
        end
    end

    return {
        rate   = setting(player, 'map.CRAFT_CHANCE_MULTIPLIER', 1),
        hq     = setting(player, 'map.CRAFT_HQ_CHANCE_MULTIPLIER', 1),
        cap    = tonumber(map.CRAFT_COMMON_CAP) or 700,
        spec   = tonumber(map.CRAFT_SPECIALIZATION_POINTS) or 400,
        modern = truthy(map.CRAFT_MODERN_SYSTEM),
        ahRate = math.max(0.1, math.min(10, setting(player, 'main.AH_PRICE_RATE', 1))),
        ah     = not (mode >= 1 and mode <= 3),
        mode   = mode,
        tags   = tags,
    }
end

-- (2026-12-04) and the crafting gear worn in the game, as the game counts it: WOOD..COOK (mods 128-135) on the skill a
-- recipe is measured against, the guild rings (SYNTH_ANTI_HQ_*, mods 144-151): +1% success and no HQ, and (2026-12-12)
-- the Pankration skill rings (WOODWORKING_SKILLUP_RATE..COOKING_SKILLUP_RATE, mods 1223-1230): more skill-up chance
local MOD_CRAFT, MOD_RING, MOD_SKILLUP = 128, 144, 1223
-- (2026-12-28) and what food, advanced guild support and some gear add. The skill of guild support needs nothing of its
-- own: the Imagery effect raises WOOD..COOK, as gear does. SYNTH_SUCCESS_RATE, SYNTH_SKILL_GAIN, SYNTH_MATERIAL_LOSS,
-- SYNTH_HQ_RATE; SYNTH_MATERIAL_LOSS_FIRE.._DARK and _WOODWORKING.._COOKING
local MOD_SUCCESS, MOD_GAIN, MOD_LOSS, MOD_HQ, MOD_LOSS_ELEMENT, MOD_LOSS_CRAFT = 851, 852, 861, 862, 917, 925
local function modOf(player, id)
    local ok, v = pcall(function() return player:getMod(id) end)
    return ok and tonumber(v) or 0
end

CZ.skillsOf = function(player)
    local s = { skill = {}, rank = {}, bonus = {}, ring = {}, up = {}, loss = { all = modOf(player, MOD_LOSS), element = {}, craft = {} },
        success = modOf(player, MOD_SUCCESS), gain = modOf(player, MOD_GAIN), hq = modOf(player, MOD_HQ) }
    for c = 0, 7 do
        s.skill[c] = player:getCharSkillLevel(SKILL0 + c)
        s.rank[c] = player:getSkillRank(SKILL0 + c)
        s.bonus[c] = modOf(player, MOD_CRAFT + c)
        s.ring[c] = modOf(player, MOD_RING + c) ~= 0
        s.up[c] = modOf(player, MOD_SKILLUP + c)
        s.loss.element[c] = modOf(player, MOD_LOSS_ELEMENT + c)
        s.loss.craft[c] = modOf(player, MOD_LOSS_CRAFT + c)
    end

    return s
end

-- What the character carries, less what is worn: { item = how many }, and where each stack is ({ loc, slot, item, qty }).
CZ.bagsOf = function(player)
    local worn = {}
    for slot = 0, 15 do
        local item = player:getEquippedItem(slot)
        if item ~= nil then
            worn[item:getLocationID() * 256 + item:getSlotID()] = true
        end
    end

    local have, stacks = {}, {}
    for _, loc in ipairs(CARRIED) do
        local size = player:getContainerSize(loc) or 0
        for slot = 1, size do
            local item = player:getStorageItem(loc, slot, 255)
            if item ~= nil and not worn[loc * 256 + slot] then
                local id, qty = item:getID(), item:getQuantity()
                have[id] = (have[id] or 0) + qty
                stacks[#stacks + 1] = { loc, slot, id, qty }
            end
        end
    end

    return have, stacks
end

-- Take `count` of an item out of those stacks. Returns how many could not be taken (0 = all of it).
local function take(player, stacks, id, count)
    for _, s in ipairs(stacks) do
        if count <= 0 then
            break
        end

        if s[3] == id and s[4] > 0 then
            local n = math.min(count, s[4])
            if player:delItemAt(id, n, s[1], s[2]) then
                s[4] = s[4] - n
                count = count - n
            end
        end
    end

    return count
end

local function list(t, fn)
    local out = {}
    for i, v in ipairs(t) do
        out[i] = fn and fn(v) or tostring(v)
    end

    return table.concat(out, ',')
end

local function skillLine(s)
    local skills, ranks = {}, {}
    for c = 0, 7 do
        skills[#skills + 1] = tostring(s.skill[c])
        ranks[#ranks + 1] = tostring(s.rank[c])
    end

    return table.concat(skills, ',') .. '|' .. table.concat(ranks, ',')
end

CZ.sayHello = function(player)
    local world = CZ.worldOf(player)
    local tags = {}
    for i = 0, #D.tags - 1 do
        if world.tags[i] then
            tags[#tags + 1] = tostring(i)
        end
    end

    -- (2026-12-18) the 13th: XITrove is read for this character (CZ.troveOf is further down: asked for when this runs)
    send(player, string.format('hello|%s|%s|%d|%d|%d|%s|%d|%d|%s|%d|%d|%d', tostring(world.rate), tostring(world.hq), world.cap, world.spec,
        world.modern and 1 or 0, tostring(world.ahRate), world.ah and 1 or 0, world.mode, table.concat(tags, ','), player:getGil(), R.CRAFT_SECONDS,
        CZ.troveOf(player) ~= nil and 1 or 0))
    send(player, 'skills|' .. skillLine(CZ.skillsOf(player)))
end

local function stop(player, why)
    send(player, 'stop|' .. why)
    return false, why
end

-----------------------------------
-- (2026-12-18) XITrove
-----------------------------------
local TROVE_CRAFT = 4294967295     -- xitrove.cpp CraftMate: the craft storage in the place of a bag; a row's id is its item id
local TROVE_PAGE  = 50             -- XiTrovePage rejects larger requests (xitrove.cpp MaxPageRows)
local TROVE_PAGES = 4000 / TROVE_PAGE
local troveSeq    = 0

local function troveCall(name, ...)
    local fn = rawget(_G, name)
    if type(fn) ~= 'function' then
        return nil
    end

    local ok, r = pcall(fn, ...)
    return ok and type(r) == 'table' and r or nil
end

-- What XITrove holds of the things recipes use: { item = { in the craft storage, in the trove } }. nil: this world has
-- no XITrove (or an older one), or it does not answer this character (a hub visitor, a bot player, a halt).
CZ.troveOf = function(player)
    for _, name in ipairs({ 'XiTroveScope', 'XiTroveBagTake', 'XiTroveTake', 'XiTrovePage' }) do
        if type(rawget(_G, name)) ~= 'function' then
            return nil
        end
    end

    local r = troveCall('XiTroveStock', player)
    if r == nil or r.ok ~= true or type(r.rows) ~= 'table' then
        return nil
    end

    local stock = {}
    for _, row in ipairs(r.rows) do
        stock[tonumber(row.itemId) or 0] = { tonumber(row.craft) or 0, tonumber(row.trove) or 0 }
    end

    return stock
end

local function troveCount(stock, item)
    local s = stock and stock[item]
    return s and (s[1] + s[2]) or 0
end

-- Take things out of XITrove into the inventory: `pulls` is { { item, count }, ... }. The craft storage first, then the
-- trove's plain stacks, the smallest first (as XITrove's own crafting does). Returns true, or false and why
-- ('full', 'rare', 'materials' or 'trove'). What came out before a refusal stays in the inventory: nothing is lost.
CZ.troveTake = function(player, pulls, stock)
    local okScope, scope = pcall(rawget(_G, 'XiTroveScope'), player)
    if not okScope or type(scope) ~= 'string' then
        return false, 'trove'
    end

    local function reqid()
        troveSeq = troveSeq + 1
        return string.format('cz%x-%x-%x', player:getID(), os.time(), troveSeq)
    end

    local function refusal(r)
        local code = r and tostring(r.code) or ''
        return false, (code == 'invfull' and 'full') or (code == 'rare' and 'rare') or 'trove'
    end

    -- the trove's stacks of the things wanted from it (one walk through its pages for all of them)
    local wanted, rows = {}, {}
    for _, pull in ipairs(pulls) do
        local s = stock[pull[1]] or { 0, 0 }
        if pull[2] > s[1] + s[2] then
            return false, 'materials'
        end

        if pull[2] > s[1] then
            wanted[pull[1]], rows[pull[1]] = true, {}
        end
    end

    if next(wanted) ~= nil then
        local after = 0
        for _ = 1, TROVE_PAGES do
            local page = troveCall('XiTrovePage', player, after, TROVE_PAGE)
            if page == nil or page.ok ~= true or type(page.rows) ~= 'table' then
                return refusal(page)
            end

            for _, row in ipairs(page.rows) do
                after = math.max(after, tonumber(row.id) or 0)
                if wanted[row.itemId] and row.signed ~= true and row.extra ~= true and row.corrupt ~= true and row.unknown ~= true then
                    table.insert(rows[row.itemId], { tonumber(row.id) or 0, tonumber(row.qty) or 0 })
                end
            end

            if page.more ~= true then
                break
            end
        end
    end

    for _, pull in ipairs(pulls) do
        local item, left = pull[1], pull[2]
        local stack = math.max(1, D.items[item] and D.items[item][2] or 1)
        local inCraft = stock[item] and stock[item][1] or 0
        while left > 0 and inCraft > 0 do
            local n = math.min(left, inCraft, stack)
            local r = troveCall('XiTroveBagTake', player, TROVE_CRAFT, scope, reqid(), item, item, n)
            if r == nil or r.ok ~= true then
                return refusal(r)
            end

            left, inCraft = left - n, inCraft - n
        end

        if left > 0 then
            table.sort(rows[item] or {}, function(x, y)
                if x[2] ~= y[2] then
                    return x[2] < y[2]
                end

                return x[1] < y[1]
            end)

            for _, row in ipairs(rows[item] or {}) do
                if left <= 0 then
                    break
                end

                local n = math.min(left, row[2], stack)
                if n > 0 then
                    local r = troveCall('XiTroveTake', player, scope, reqid(), row[1], item, n)
                    if r == nil or r.ok ~= true then
                        return refusal(r)
                    end

                    left = left - n
                end
            end
        end

        if left > 0 then
            return false, 'materials'
        end
    end

    return true
end

-- cz|trove|recipe|item:count,...: what XITrove holds of a recipe's materials (both crystals), for the window
CZ.sayTrove = function(player, id)
    local recipe = byId[id]
    if recipe == nil then
        return stop(player, 'recipe')
    end

    local stock = CZ.troveOf(player)
    if stock == nil then
        send(player, string.format('trove|%d|-', id))
        return false
    end

    local items, seen = {}, {}
    local function add(item)
        if not seen[item] and troveCount(stock, item) > 0 then
            items[#items + 1] = item
        end

        seen[item] = true
    end

    add(recipe[4])
    add(recipe[4] + R.HQ_CRYSTAL_STEP)
    for _, ingredient in ipairs(recipe[5]) do
        add(ingredient)
    end

    table.sort(items)
    send(player, string.format('trove|%d|%s', id, list(items, function(item) return item .. ':' .. troveCount(stock, item) end)))
    return true
end

-- Buy `count` of an item into the inventory. Returns true, source, price; or false, why.
CZ.buy = function(player, id, count, world)
    local item = D.items[id]
    world = world or CZ.worldOf(player)
    local source, price = R.offerOf(item, world)
    if not source or not material[id] or count < 1 or count > 99 then
        return false, 'unsold'
    end

    if price * count > player:getGil() then
        return false, 'gil'
    end

    local stacks = math.ceil(count / math.max(1, item[2]))
    if player:getFreeSlotsCount() < stacks then
        return false, 'full'
    end

    player:delGil(price * count)
    if player:addItem(id, count) == nil then
        player:addGil(price * count)       -- nothing arrived: the gil goes back
        return false, 'full'
    end

    send(player, string.format('bought|%d|%d|%d|%s|%d', id, count, price, source, player:getGil()))
    return true, source, price
end

-- Buy what is missing for `crafts` crafts of a recipe (the crystals too). Answers stocked|recipe|crafts|spent|gil.
CZ.stock = function(player, id, crafts)
    local recipe = byId[id]
    if recipe == nil or crafts < 1 or crafts > 12 then
        return stop(player, 'recipe')
    end

    local world = CZ.worldOf(player)
    local have = CZ.bagsOf(player)
    local stock = CZ.troveOf(player)       -- (2026-12-18) what XITrove holds is not bought again
    local need = R.needOf(recipe)
    need[recipe[4]] = (need[recipe[4]] or 0) + 1
    local buying, cost, slots, unsold = {}, 0, 0, false
    for item, count in pairs(need) do
        local short = count * crafts - (have[item] or 0) - troveCount(stock, item)
        if item == recipe[4] then
            short = short - (have[item + R.HQ_CRYSTAL_STEP] or 0) - troveCount(stock, item + R.HQ_CRYSTAL_STEP)
        end

        if short > 0 then
            local source, price = R.offerOf(D.items[item], world)
            if source then
                buying[#buying + 1] = { item, short, price }
                cost = cost + price * short
                slots = slots + math.ceil(short / math.max(1, D.items[item][2]))
            else
                unsold = true
            end
        end
    end

    if #buying == 0 then
        return stop(player, unsold and 'unsold' or 'enough')
    end

    if cost > player:getGil() then
        return stop(player, 'gil')
    end

    if player:getFreeSlotsCount() < slots then
        return stop(player, 'full')
    end

    table.sort(buying, function(x, y) return x[1] < y[1] end)
    local before = player:getGil()
    for _, b in ipairs(buying) do
        local left = b[2]
        while left > 0 do                      -- (99 at a time at most)
            local n = math.min(left, 99)
            local ok, why = CZ.buy(player, b[1], n, world)
            if not ok then
                return stop(player, why)
            end

            left = left - n
        end
    end

    send(player, string.format('stocked|%d|%d|%d|%d', id, crafts, before - player:getGil(), player:getGil()))
    return true
end

-- One craft. Answers result|recipe|outcome|item|qty|lost|skill changes|gil (and the skills), or stop|why.
CZ.craft = function(player, id, rebuy, rng)
    local recipe = byId[id]
    if recipe == nil then
        return stop(player, 'recipe')
    end

    if player:isDead() then
        return stop(player, 'dead')
    end

    local now = os.time()
    if now < player:getLocalVar(NEXT_VAR) then
        return stop(player, 'wait')
    end

    local world = CZ.worldOf(player)
    local s = CZ.skillsOf(player)
    if not world.tags[recipe[8]] then
        return stop(player, 'content')
    end

    if recipe[2] ~= 0 and not player:hasKeyItem(recipe[2]) then
        return stop(player, 'key')
    end

    if not R.skillOk(recipe, s) then
        return stop(player, 'skill')
    end

    local result = D.items[recipe[6][1]]
    if result and result[3] % 2 == 1 and player:hasItem(recipe[6][1]) then
        return stop(player, 'rare')
    end

    -- what it takes: the ingredients and one crystal (the HQ crystal when it is the only one at hand)
    -- (2026-12-18) XITrove counts too, and is only asked when the bags are short: `stock` stays nil otherwise
    local have = CZ.bagsOf(player)
    local stock = nil
    local hqCrystal = recipe[4] + R.HQ_CRYSTAL_STEP
    local crystal, need
    local function plan()
        crystal = recipe[4]
        if (have[crystal] or 0) + troveCount(stock, crystal) < 1 and (have[hqCrystal] or 0) + troveCount(stock, hqCrystal) > 0 then
            crystal = hqCrystal
        end

        need = R.needOf(recipe)
        need[crystal] = (need[crystal] or 0) + 1
    end

    plan()
    for item, count in pairs(need) do
        if (have[item] or 0) < count then
            stock = CZ.troveOf(player)
            if stock ~= nil then
                plan()
            end

            break
        end
    end

    local buying, cost, slots = {}, 0, 0
    for item, count in pairs(need) do
        local lacking = count - (have[item] or 0)                   -- what the bags do not hold
        local short = lacking - troveCount(stock, item)             -- and XITrove does not either: that is bought
        if lacking > 0 and stock ~= nil then
            -- (what comes out of XITrove needs room in the inventory until the craft uses it)
            slots = slots + math.ceil(math.min(lacking, troveCount(stock, item)) / math.max(1, D.items[item][2]))
        end

        if short > 0 then
            local source, price = R.offerOf(D.items[item], world)
            if not rebuy or not source then
                return stop(player, 'materials')
            end

            buying[#buying + 1] = { item, short, price, source }
            cost = cost + price * short
            slots = slots + math.ceil(short / math.max(1, D.items[item][2]))
        end
    end

    table.sort(buying, function(x, y) return x[1] < y[1] end)
    if cost > player:getGil() then
        return stop(player, 'gil')
    end

    if player:getFreeSlotsCount() < slots + 1 then      -- (and one for the result)
        return stop(player, 'full')
    end

    for _, b in ipairs(buying) do
        local ok, why = CZ.buy(player, b[1], b[2], world)
        if not ok then
            return stop(player, why)
        end
    end

    -- look again (what was bought is in the bags now): nothing is taken unless all of it is there
    local stacks
    have, stacks = CZ.bagsOf(player)
    if stock ~= nil then
        -- (2026-12-18) what the bags still lack comes out of XITrove into the inventory, when it holds all of that
        local pulls = {}
        for item, count in pairs(need) do
            if (have[item] or 0) < count then
                if count - (have[item] or 0) > troveCount(stock, item) then
                    return stop(player, 'materials')
                end

                pulls[#pulls + 1] = { item, count - (have[item] or 0) }
            end
        end

        if #pulls > 0 then
            table.sort(pulls, function(x, y) return x[1] < y[1] end)
            local ok, why = CZ.troveTake(player, pulls, stock)
            if not ok then
                return stop(player, why)
            end

            have, stacks = CZ.bagsOf(player)
        end
    end

    for item, count in pairs(need) do
        if (have[item] or 0) < count then
            return stop(player, 'materials')
        end
    end

    -- the roll, then what it used: the crystal always; in a break only the materials that were lost
    local outcome, broke = R.rollSynth(recipe, s, world, rng)
    local using, lost, item, qty = { { crystal, 1 } }, {}, 0, 0
    if outcome == 'fail' then
        lost = R.rollLoss(recipe, rng, s, broke)
        for _, ingredient in ipairs(lost) do
            using[#using + 1] = { ingredient, 1 }
        end
    else
        for ingredient, count in pairs(R.needOf(recipe)) do
            using[#using + 1] = { ingredient, count }
        end
    end

    local taken = {}
    for _, u in ipairs(using) do
        local left = take(player, stacks, u[1], u[2])
        if u[2] - left > 0 then
            taken[#taken + 1] = { u[1], u[2] - left }
        end

        if left > 0 then
            -- the game is holding one of them (a trade, a synthesis under way): everything goes back, nothing happened
            for _, back in ipairs(taken) do
                player:addItem(back[1], back[2])
            end

            return stop(player, 'busy')
        end
    end

    if outcome ~= 'fail' then
        item, qty = R.resultOf(recipe, outcome)
        player:addItem(item, qty)
    end

    local ups = R.rollSkillUps(recipe, s, world, outcome, rng)
    local changed = {}
    for _, up in ipairs(ups) do
        changed[up[1]] = true
    end

    for c in pairs(changed) do
        player:setSkillLevel(SKILL0 + c, s.skill[c])
    end

    player:setLocalVar(NEXT_VAR, now + COOLDOWN)
    send(player, string.format('result|%d|%s|%d|%d|%s|%s|%d', id, outcome, item, qty, list(lost),
        list(ups, function(up) return up[1] .. ':' .. up[2] end), player:getGil()))
    send(player, 'skills|' .. skillLine(s))

    return true, outcome
end

local command = {}
command.cmdprops = { permission = 0, parameters = 'sss' }       -- every player, on their own character

command.onTrigger = function(player, verb, a, b)
    if not okData or not okRules or type(D) ~= 'table' or type(R) ~= 'table' then
        player:printToPlayer('Craftzilla is not installed on this server (its data or rules file is missing).', xi.msg.channel.SYSTEM_3)
        return
    end

    verb = tostring(verb or ''):lower()
    if verb == 'hello' then
        CZ.sayHello(player)
    elseif verb == 'craft' then
        CZ.craft(player, tonumber(a) or 0, tostring(b or '') == '1')
    elseif verb == 'buy' then
        local id, count = tonumber(a) or 0, math.floor(tonumber(b) or 0)
        local ok, why = CZ.buy(player, id, count)
        if not ok then
            stop(player, why)
        end
    elseif verb == 'stock' then
        CZ.stock(player, tonumber(a) or 0, math.floor(tonumber(b) or 0))
    elseif verb == 'trove' then
        CZ.sayTrove(player, tonumber(a) or 0)
    else
        player:printToPlayer('Craftzilla runs from its window: turn on "craftzilla" in the launcher (OPTIONS > Addons), then type /craftzilla.',
            xi.msg.channel.SYSTEM_3)
    end
end

xi.module.registerCommand('craftzilla', command)
