-----------------------------------
-- FFXI Offline: bot players, step 4.4b - personalities, crafting, HELM gathering and the auction house.
-- Used by bots.lua (not listed in init.txt). Data: bots_craft_data.lua (made by build_bots_craft.py).
--
-- Every bot has a personality, kept on the character (char vars), chosen on its first day:
--   style: hunter / crafter / gatherer / merchant / all-rounder  (what it likes to do with its time)
--   main craft (woodworking ... cooking), favourite HELM (mining, logging, harvesting, excavation)
--   thrift: how hard it bargains on the auction house
-- In town it picks what to do next from its style: go hunting (bots_hunt.lua), craft, go gathering, or visit
-- the auction house. Everything goes through the real game:
--   crafting: real synthesis packets, real recipes of its craft just above its skill, real skill-ups (era rules),
--     breaks and HQs; it ranks up when it hits its rank's cap (as if it passed the guild's test item).
--     Materials: what it has, cheap auction listings, else bought "from a guild or vendor" for gil (its gil goes down).
--   HELM: it buys tools (gil), goes to a gathering area for its level, walks to the real gathering points and
--     trades its tool to them (the server's own HELM rules: items, breaks, moving points, daily caps).
--   auction house: lists what it made, gathered or looted at a fair price (some bargain, some ask more), and buys
--     listings below the fair price - yours too: if a bot buys your item, the gil reaches you as with any sale.
-----------------------------------
local C = {}
local ECO = require('modules/custom/lua/bots_economy') -- (2026-12-23) the launcher's bot market settings

local DATA_PATH = 'modules/custom/lua/bots_craft_data'

local STYLES = { 'hunter', 'crafter', 'gatherer', 'merchant', 'allround' }
local STYLE_WEIGHT = { hunter = 30, crafter = 20, gatherer = 15, merchant = 10, allround = 25 }
-- what each style does when it has time (weights); "town" = stay and hang around
local PLAN = {
    hunter   = { hunt = 55, craft = 5, gather = 5, market = 15, town = 10, quest = 10, fish = 3 },
    crafter  = { hunt = 15, craft = 40, gather = 10, market = 20, town = 10, quest = 5, fish = 5 },
    gatherer = { hunt = 15, craft = 10, gather = 30, market = 20, town = 10, quest = 5, fish = 15 },
    merchant = { hunt = 15, craft = 15, gather = 10, market = 35, town = 20, quest = 5, fish = 5 },
    allround = { hunt = 25, craft = 15, gather = 15, market = 15, town = 10, quest = 20, fish = 8 },
}
local CRAFT_SKILL = { 49, 50, 51, 52, 53, 54, 55, 56 } -- woodworking smithing goldsmithing clothcraft leathercraft bonecraft alchemy cooking
local CRAFT_NAMES = { 'woodworking', 'smithing', 'goldsmithing', 'clothcraft', 'leathercraft', 'bonecraft', 'alchemy', 'cooking' }
local START_GIL = { 1500, 6000 }
-- a goal it works towards (kept on the character); it pushes what the bot chooses to do
local GOALS = {
    { name = 'level', weight = 40, push = { hunt = 25 } },     -- "reach level N"
    { name = 'craft', weight = 25, push = { craft = 25 } },    -- "reach N in its craft"
    { name = 'gil', weight = 20, push = { market = 15, gather = 15 } }, -- "save up N gil"
    { name = 'helm', weight = 10, push = { gather = 25 } },    -- "gather a lot"
    { name = 'rank', weight = 20, push = { quest = 30 } },     -- "reach nation rank N" (missions)
    { name = 'quests', weight = 10, push = { quest = 25 } },   -- "do every quest in town"
}

local SYNTH_EVERY   = { 18, 24 }    -- seconds between two syntheses (the server wants 15)
local SYNTHS        = { 4, 10 }     -- per crafting session
local MAX_LISTINGS  = 6             -- auction listings per bot
local MARKET_STEP   = { 3, 7 }      -- seconds between two auction actions
local GATHER_TRIES  = { 2, 4 }      -- tries at one gathering point before the next one
local GATHER_MIN    = { 15, 35 }    -- minutes out gathering
local TOOLS_BUY     = { 6, 12 }
local TOOL_PRICE    = { [605] = 200, [1020] = 300, [1021] = 500 } -- pickaxe, sickle, hatchet (vendor prices)
local PLAYER_SPACE  = 40

local HELM_TYPES = { 'MINING', 'LOGGING', 'HARVESTING', 'EXCAVATION' }
local HELM_NPC = { MINING = 'Mining_Point', LOGGING = 'Logging_Point', HARVESTING = 'Harvesting_Point', EXCAVATION = 'Excavation_Point' }
-- era gathering areas and the level a bot wants before going there (a first gate: each gathering point is then checked
-- for the monsters around it, safePoints)
local HELM_ZONES = {
    MINING     = { { 172, 1 }, { 143, 12 }, { 142, 20 }, { 196, 22 }, { 11, 35 }, { 12, 45 }, { 205, 55 } },  -- Zeruhn, Palborough, Yughott, Gusgen, Oldton, Newton, Ifrit's
    LOGGING    = { { 101, 1 }, { 140, 8 }, { 104, 15 }, { 118, 18 }, { 123, 30 }, { 124, 35 } },             -- East Ronfaure, Ghelsba, Jugner, Buburimu, Yuhtunga, Yhoator
    HARVESTING = { { 115, 1 }, { 145, 12 }, { 123, 30 }, { 124, 35 } },                                       -- West Sarutabaruta, Giddeus, Yuhtunga, Yhoator (Pashhow has no points here)
    EXCAVATION = { { 117, 8 }, { 198, 15 }, { 173, 25 } },                                                    -- Tahrongi, Maze of Shakhrami, Korroloka
}
local HOME = { [0] = { 230, 231, 232 }, [1] = { 234, 235, 236 }, [2] = { 238, 239, 240, 241 } }

local data
local hunt                     -- bots_hunt.lua (fighting back while gathering)
local busyPoint = {}           -- [npc id] = bot id gathering there

local function note(text)
    print('[bots] ' .. text)
end

local function rnd(a, b)
    return math.random(a, b)
end

local function now()
    return os.time()
end

local function pick(list)
    return list[rnd(1, #list)]
end

local function weighted(weights)
    local total = 0
    for _, w in pairs(weights) do
        total = total + w
    end

    local roll = math.random() * total
    for k, w in pairs(weights) do
        roll = roll - w
        if roll <= 0 then
            return k
        end
    end

    return next(weights)
end

local function d2(a, b)
    return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2
end

local function craftData()
    if data == nil then
        local ok, d = pcall(require, DATA_PATH)
        data = (ok and type(d) == 'table') and d or { recipes = {}, items = {}, made = {} }
        if not ok then
            print('[bots] crafting data missing (run build_bots_craft.py): ' .. tostring(d))
        end
    end

    return data
end

-- bots.cpp registers these only when it is built with step 4.4b (an older xi_map.exe does not have them)
local function cppReady()
    return type(BotInventory) == 'function' and type(BotSynth) == 'function' and type(BotTrade) == 'function'
        and type(BotAucSell) == 'function' and type(BotAucBuy) == 'function' and type(BotAucCount) == 'function'
end

C.ready = cppReady

local gearMod                  -- bots_gear.lua (gear it keeps instead of selling)

function C.setup(huntModule)
    hunt = huntModule
end

function C.setGear(g)
    gearMod = g
end

-----------------------------------
-- the auction house market
-----------------------------------
-- With the launcher's AH simulator on (rates.json "ah_sim") its buyers take bot listings, so a bot lists up to
-- MAX_LISTINGS. With it off only other bots and the player buy: a bot keeps QUIET_LISTINGS up, at most QUIET_PER_ITEM
-- copies of one item and QUIET_TOTAL bot listings in all are up, and the rest goes to a shop. A listing that came back
-- unsold (BotCollectReturns) is not listed again for NO_BUYER_FOR: that item goes to a shop (a char var that expires,
-- so a server restart does not forget it).
local QUIET_LISTINGS = 1
local QUIET_PER_ITEM = 2
local QUIET_TOTAL    = 100
local NO_BUYER_FOR   = 7 * 86400
local MARKET_LOOK    = 300 -- seconds between two looks at the setting and at what is up

local market = { at = -MARKET_LOOK, sim = false, total = 0, perItem = {} }

local function marketNow()
    if os.time() - market.at < MARKET_LOOK then
        return market
    end

    market.at = os.time()
    market.sim = false
    local okP, paths = pcall(require, 'modules/custom/lua/kit_paths')
    if okP and type(paths) == 'table' and type(paths.kit) == 'string' then
        local f = io.open(string.format('%srates.json', paths.kit), 'r')
        if f then
            market.sim = f:read('*a'):match('"ah_sim"%s*:%s*true') ~= nil
            f:close()
        end
    end

    -- what bots have up (BotAucListings(0, n) leaves out the simulator's own stock, seller 0; the player's listings
    -- don't count; with the quiet caps the newest 500 are all of them)
    market.total, market.perItem = 0, {}
    if not market.sim and type(BotAucListings) == 'function' then
        local ok, rows = pcall(BotAucListings, 0, 500)
        for _, l in ipairs((ok and rows) or {}) do
            if type(BotIsBot) ~= 'function' or BotIsBot(l.seller) then
                market.total = market.total + 1
                market.perItem[l.id] = (market.perItem[l.id] or 0) + 1
            end
        end
    end

    return market
end

-- (for other modules) is the AH simulator on (its buyers take bot listings)?
function C.simulatorOn()
    return marketNow().sim
end

-- how many more listings it may put up now
local function listRoom(bot)
    local rate = ECO.listRate()
    if rate <= 0 then
        return 0
    end

    local m = marketNow()
    local up = BotAucCount(bot:getID())
    if m.sim then
        return ECO.scaled(MAX_LISTINGS, rate) - up
    end

    return math.min(ECO.scaled(QUIET_LISTINGS, rate) - up, ECO.scaled(QUIET_TOTAL, rate) - m.total)
end

-- its gil from sales: the server puts it in the delivery box (bots.cpp BotCollectSales takes it out). Items whose
-- listings expired unsold come back there too (BotCollectReturns): into its bag while it has room, remembered so they
-- go to a shop next.
function C.collectSales(bot)
    if type(BotCollectReturns) == 'function' then
        local ok, back = pcall(BotCollectReturns, bot:getID(), math.max(0, bot:getFreeSlotsCount() - 2))
        for _, r in ipairs((ok and back) or {}) do
            bot:setCharVar(string.format('[Bot]NoBuyer%d', r.id), 1, os.time() + NO_BUYER_FOR)
            note(string.format('%s takes back %d x item %d: its auction listing did not sell', bot:getName(), r.qty, r.id))
        end
    end

    if type(BotCollectSales) ~= 'function' then
        return 0
    end

    local ok, gil = pcall(BotCollectSales, bot:getID())
    if ok and gil and gil > 0 then
        bot:addGil(gil)
        note(string.format('%s collects %d gil from its auction house sales', bot:getName(), gil))
        return gil
    end

    return 0
end

-- loot it keeps rather than sells: gear it can use (now or soon), and now and then something valuable it just likes
-- (the same choice every time for the same bot and item; a hard bargainer keeps more)
local function keeps(bot, id, single)
    if gearMod and gearMod.useful and gearMod.useful(bot, id) then
        return true
    end

    if (single or 0) >= 5000 then
        local thrift = math.max(1, math.min(3, bot:getCharVar('[Bot]Thrift')))
        return (bot:getID() * 31 + id * 17) % 100 < 5 + thrift * 8
    end

    return false
end

-----------------------------------
-- personality
-----------------------------------
function C.personality(bot)
    local style = bot:getCharVar('[Bot]Style')
    if style == 0 then
        local name = weighted(STYLE_WEIGHT)
        for i, s in ipairs(STYLES) do
            if s == name then
                style = i
            end
        end

        bot:setCharVar('[Bot]Style', style)
        bot:setCharVar('[Bot]Craft', rnd(1, 8))
        bot:setCharVar('[Bot]Helm', rnd(1, 4))
        bot:setCharVar('[Bot]Thrift', rnd(1, 3)) -- 1 generous ... 3 hard bargainer
        local gw = {}
        for i, g in ipairs(GOALS) do
            gw[i] = g.weight
        end

        local goal = weighted(gw)
        bot:setCharVar('[Bot]Goal', goal)
        bot:setCharVar('[Bot]GoalN', ({ rnd(2, 7) * 10, rnd(2, 6) * 10, rnd(5, 50) * 10000, 0, rnd(3, 10), 0 })[goal])
        if bot:getGil() < 500 then
            bot:addGil(rnd(START_GIL[1], START_GIL[2])) -- what it brought from home on its first day
        end
    end

    local goal = GOALS[bot:getCharVar('[Bot]Goal')] or GOALS[1]
    return {
        goal = goal, goalN = bot:getCharVar('[Bot]GoalN'),
        style = STYLES[style] or 'allround',
        craft = math.max(1, math.min(8, bot:getCharVar('[Bot]Craft'))),
        helm = HELM_TYPES[math.max(1, math.min(4, bot:getCharVar('[Bot]Helm')))],
        thrift = math.max(1, math.min(3, bot:getCharVar('[Bot]Thrift'))),
    }
end

-- what it does next in town: 'hunt', 'craft', 'gather', 'market' or 'town'
function C.choose(bot)
    local p = C.personality(bot)
    if not cppReady() then
        return math.random() < 0.5 and 'hunt' or 'town' -- (no crafting before the rebuild)
    end

    local weights = {}
    for k, v in pairs(PLAN[p.style]) do
        weights[k] = v
    end

    -- its goal pushes it (until it is reached)
    local rankNow = 1
    pcall(function()
        rankNow = bot:getRank(bot:getNation())
    end)
    local reached = (p.goal.name == 'level' and bot:getMainLvl() >= p.goalN) or (p.goal.name == 'gil' and bot:getGil() >= p.goalN)
        or (p.goal.name == 'rank' and rankNow >= p.goalN)
    if not reached then
        for k, v in pairs(p.goal.push) do
            weights[k] = (weights[k] or 0) + v
        end
    end

    -- level 1-9 adventurers want exp first, whatever their style
    if bot:getMainLvl() < 10 then
        weights.hunt = weights.hunt + 30
    end

    if not C.hasSellables(bot) then
        weights.market = math.floor(weights.market / 4)
        weights.market = math.floor(weights.market * ECO.buyRate() + 0.5) -- (nothing to sell: this visit is to buy)
    elseif bot:getFreeSlotsCount() <= 2 then
        return 'market' -- (its bag is full: it sells before anything else)
    end

    return weighted(weights)
end

-----------------------------------
-- inventory helpers
-----------------------------------
local function inventory(bot)
    local inv = BotInventory(bot:getID()) or {}
    local count, rows = {}, {}
    for _, r in ipairs(inv) do
        count[r.id] = (count[r.id] or 0) + r.qty
        rows[#rows + 1] = r
    end

    return count, rows
end

local function equippedIds(bot)
    local out = {}
    for slot = 0, 15 do
        local ok, id = pcall(function()
            return bot:getEquipID(slot)
        end)
        if ok and id and id ~= 0 then
            out[id] = true
        end
    end

    return out
end

-- (2026-12-03, DelicateCode) the bag places its worn gear is in: a spare copy of something it wears (13 more fishing
-- rods next to the one in its hand) is not worn and can be sold. nil when the server can't tell (then: by item id)
local function wornPlaces(bot)
    local ok, out = pcall(function()
        local worn = {}
        for slot = 0, 15 do
            local item = bot:getStorageItem(0, 0, slot)
            if item and item:getLocationID() == xi.inv.INVENTORY then
                worn[item:getSlotID()] = true
            end
        end

        return worn
    end)

    return ok and out or nil
end

-- (2026-11-21, Tasou) the launcher's "Auction house prices" rate (main.AH_PRICE_RATE): bots price and bid with it too
local function priceRate()
    local r = tonumber(xi.settings and xi.settings.main and xi.settings.main.AH_PRICE_RATE) or 1
    return math.max(0.1, math.min(10, r))
end

-- (2026-11-28, the user: "some items can be bought from NPCs and sold for more on the auction house") the lowest NPC
-- shop price of each item (bots_npc_prices.lua, made by the kit's dev/ah/make_npc_prices.py --lua): a bot never
-- prices, sells or buys anything above it, as the AH simulator does (ah_sim.py)
local npcCaps
local function npcCap(id)
    if npcCaps == nil then
        local ok, d = pcall(require, 'modules/custom/lua/bots_npc_prices')
        npcCaps = (ok and type(d) == 'table') and d or {}
        if not ok then
            print('[bots] NPC shop prices missing (bots_npc_prices.lua): bot prices are not capped: ' .. tostring(d))
        end
    end

    return npcCaps[id]
end

local function priceOf(id)
    local it = craftData().items[id]
    local rate = priceRate()
    local single = it and it[1] or nil
    local stack = it and it[2] or nil
    local size = it and it[3] or 1
    if rate ~= 1 then
        single = single and math.max(1, math.floor(single * rate)) or nil
        stack = stack and math.max(1, math.floor(stack * rate)) or nil
    end

    local cap = npcCap(id)
    if cap then
        if single and single > cap then
            single = cap
        end

        if stack and stack > cap * size then
            stack = cap * size
        end
    end

    return single, stack, size, it and it[4] == 1
end

-- seals (traded to Shami for orbs, bots_bcnm.lua) and the orbs themselves are never put on the auction house
local KEEP_FOR_ORBS = {
    [1126] = true, [1127] = true, [2955] = true, [2956] = true, [2957] = true,                 -- seals and crests
    [1551] = true, [1552] = true, [1131] = true, [1177] = true, [1130] = true,                 -- Cloudy .. Moon Orb
    [1175] = true, [1178] = true, [1180] = true, [1553] = true,                                -- Clotho .. Themis Orb
}
-- fair single price of an item (for other modules: bots_bcnm.lua's orbs)
function C.priceOf(id)
    return (priceOf(id))
end

-- (2026-12-01) single price, stack price, stack size (bazaar_sellers.lua: the AFK bazaars sell 10% under these)
function C.priceOfFull(id)
    local single, stack, size = priceOf(id)
    return single, stack, size
end

-- the lowest NPC shop price of an item, or nil (bots_trade.lua: a WTB offer never goes above it)
function C.npcCap(id)
    return npcCap(id)
end

-----------------------------------
-- (2026-12-03, DelicateCode) what to sell, and where: the auction house only for what is worth it, a shop for junk
--   * the auction house gets a listing only if it earns at least MIN_AH gil (a single, or a whole stack) and clearly
--     more than a shop pays (NPC_MARGIN): no 18-gil fishing rods, no armor listed under its shop price
--   * the rest goes to a shop at the shop's price (what a player does with junk), at most NPC_PER_STEP a step
--   * crystals and its craft's materials: a reserve is kept, only whole stacks above it are sold
--   * part stacks of things it does not craft with wait to fill up only while its bag has room (more than PART_ROOM
--     free places); then they go (to the auction house as singles if they are worth it, else to a shop)
--   * what it has no use for, by job or by craft, is sold: gear of other jobs or levels (bots_gear.lua decides what
--     is useful), materials of other crafts, scrolls of other jobs' spells. A scroll of its own job's spell is learned
--     (only with "Spells from scrolls" on; else it learns them all by itself); nothing is ever thrown away
-- One pass over the bag; the craft's materials and the shop prices are worked out once and reused.
-----------------------------------
local MIN_AH       = 100    -- gil a listing must earn at least
local NPC_MARGIN   = 1.25   -- an AH listing must earn this much more than the shop pays
local NPC_PER_STEP = 4      -- shop sales (and scrolls learned) in one market step (database writes: spread out)
local TIGHT        = 5      -- free places at or below which its bag counts as getting full (extra steps, no shopping)
local ROOMY        = 8      -- ... and how many free places it sells back up to
local PART_ROOM    = 20     -- part stacks wait to fill up only while it has more free places than this
local ROD, BAIT_ID = 17391, 17396
local SCROLLS      = { 4609, 5119 } -- spell scrolls (item 4608 + spell id)

local function isCrystal(id)
    return id >= 4096 and id <= 4103
end

local craftLevel -- (its craft skill / 10: defined with the crafting below)

-- the shop price of an item (the game's own item table), asked once per item id
local shopPrices = {}
local function shopPrice(id)
    local p = shopPrices[id]
    if p == nil then
        p = 0
        if type(GetReadOnlyItem) == 'function' then
            local ok, v = pcall(function()
                local item = GetReadOnlyItem(id)
                return item and item:getBasePrice()
            end)
            p = (ok and tonumber(v)) or 0
        end

        shopPrices[id] = p
    end

    return p
end

-- materials of its own craft near its level: [item id] = how many one synthesis uses (most of its recipes)
-- (the same list for every bot of that craft and level: built once)
local wantedCache = {}
local function wanted(bot, craft)
    local lvl = craftLevel(bot, craft)
    local key = craft * 1000 + lvl
    local out = wantedCache[key]
    if out then
        return out
    end

    out = {}
    for _, r in ipairs(craftData().recipes) do
        if r[1] == craft and r[2] > lvl - 2 and r[2] <= lvl + 8 then
            local per = { [r[3]] = 1 }
            for _, ing in ipairs(r[4]) do
                per[ing] = (per[ing] or 0) + 1
            end

            for item, n in pairs(per) do
                out[item] = math.max(out[item] or 0, n)
            end
        end
    end

    wantedCache[key] = out
    return out
end

-- how many of an item it keeps for itself (0: it may sell them all)
--   crystals: 2 or 3 stacks of those its craft uses (its own number per crystal), 1 stack of the others
--   its craft's materials: enough for a long crafting session (SYNTHS[2] syntheses), at least a stack; of a material
--   that does not stack (rusty gear a smith refines) only two syntheses' worth: each piece takes a place in its bag
--   one fishing rod
local function reserveOf(bot, id, size, keep)
    if isCrystal(id) then
        return (keep[id] and (2 + (bot:getID() * 7 + id) % 2) or 1) * size
    end

    local per = keep[id]
    if per then
        return size == 1 and per * 2 or math.max(size, per * SYNTHS[2])
    end

    return id == ROD and 1 or 0
end

-- a material it should buy: it has less than its reserve of it (never more than it would keep)
local function needs(bot, id, have, keep)
    if not keep[id] then
        return false
    end

    local size = select(3, priceOf(id)) or 1
    if isCrystal(id) then
        return (have or 0) < size -- (crystals: it buys a stack when it has less than one; Signet brings the rest)
    end

    return (have or 0) < reserveOf(bot, id, size, keep)
end

-- its bag, sorted out: ah = rows worth an auction listing (best first when mode is 'sorted'), shop = rows for a shop
-- tight = bag getting full, learn = scrolls whose spell it learns now;
-- mode 'any': it stops at the first thing it could do (C.hasSellables)
local function sellPlan(bot, keep, mode)
    local count, rows = inventory(bot)
    local worn = wornPlaces(bot)
    local equipped = not worn and equippedIds(bot) or nil
    local free = bot:getFreeSlotsCount()
    local tight, roomy = free <= TIGHT, free > PART_ROOM
    local scrollUse = xi.bots and xi.bots.scrollUse
    -- listings it may still put up ('bazaar': no limit, the bazaar shows all of them)
    local room = mode == 'bazaar' and math.huge or (type(BotAucCount) == 'function' and listRoom(bot) or 0)
    local m = marketNow()
    -- how many of an item it keeps: this module's answer (keeps, reserveOf), or a module's own rule given that answer
    -- (xi.bots.keepAmount(bot, id, default) returns a count, math.huge = all of it)
    local keepAmount = xi.bots and xi.bots.keepAmount
    local ah, shop, learn, left = {}, {}, {}, {} -- left: what stays after the rows already picked (several slots of
                                                 -- one item never eat into its reserve)

    for _, r in ipairs(rows) do
        local id = r.id
        local use = nil
        if scrollUse and id >= SCROLLS[1] and id <= SCROLLS[2] then
            use = scrollUse(bot, id) -- 'learn', 'later' (kept for a few levels) or nil (of no use to it: sold)
            if use == 'learn' then
                learn[#learn + 1] = r
                if mode == 'any' then
                    return ah, shop, tight, count, learn
                end
            end
        end

        local wearing = (worn and worn[r.slot]) or (equipped and equipped[id])
        local pullGear = xi.bots and xi.bots.pullItems and xi.bots.pullItems[id] -- (its bow, arrows ... for pulling: bots_gear.lua)
        if not use and r.ah and not wearing and not pullGear and not TOOL_PRICE[id] and id ~= BAIT_ID and not KEEP_FOR_ORBS[id] then
            local single, stackPrice, size, ahOk = priceOf(id)
            local stays = (left[id] or count[id]) - r.qty
            local reserve = keeps(bot, id, single) and math.huge or reserveOf(bot, id, size, keep)
            if keepAmount then
                local ok, n = pcall(keepAmount, bot, id, reserve)
                reserve = (ok and tonumber(n)) or reserve
            end

            if stays >= reserve then
                local full = size > 1 and r.qty >= size
                local worth = (full and stackPrice) or ((size == 1 or not roomy) and single) or nil
                local vendor = shopPrice(id) * r.qty
                -- worth a listing; whether it gets one of the listings it may put up is decided below, best first
                r.shopOk = vendor > 0 and not (isCrystal(id) or keep[id]) and (size == 1 or full or not roomy)
                -- not listed again: an item whose listing came back unsold lately; simulator off, a third copy (the
                -- bazaar offers both: a player at its stall may want them)
                local listable = mode == 'bazaar' or
                    (bot:getCharVar(string.format('[Bot]NoBuyer%d', id)) == 0 and (m.sim or (m.perItem[id] or 0) < math.max(QUIET_PER_ITEM, ECO.scaled(QUIET_PER_ITEM, ECO.listRate()))))
                if id ~= ROD and worth and ahOk and worth >= MIN_AH and worth >= vendor * NPC_MARGIN and listable then
                    -- what it crafts with and crystals go last (it sells those only above its reserve anyway)
                    r.rank = (full and 0 or 1) + ((isCrystal(id) or keep[id]) and 2 or 0)
                    r.price = worth
                    ah[#ah + 1] = r
                    left[id] = stays
                    if mode == 'any' and (room > 0 or r.shopOk) then
                        return ah, shop, tight, count, learn
                    end
                elseif isCrystal(id) or keep[id] then
                    -- (a loose part of its reserve stock: kept, bag stacking puts it together)
                elseif vendor > 0 and (size == 1 or full or not roomy or (single or 0) * size < MIN_AH) then
                    -- junk, an item a shop pays more for, or a part stack once room is getting short
                    shop[#shop + 1] = r
                    left[id] = stays
                    if mode == 'any' then
                        return ah, shop, tight, count, learn
                    end
                end
                -- (nothing is ever thrown away: what a shop takes for nothing and the auction house prices under
                -- MIN_AH stays; goblin masks and the like are priced from the market data in bots_craft_data.lua)
            end
        end
    end

    if #ah > 1 and mode ~= 'any' then
        table.sort(ah, function(x, y)
            if x.rank ~= y.rank then
                return x.rank < y.rank
            end

            return x.price > y.price
        end)
    end

    -- the listings it may put up go to the best; the rest go to a shop (one a shop won't buy stays)
    if #ah > room then
        local listed = {}
        for i, r in ipairs(ah) do
            if i <= room then
                listed[#listed + 1] = r
            elseif r.shopOk then
                shop[#shop + 1] = r
            end
        end

        ah = listed
    end

    return ah, shop, tight, count, learn
end

-- (bots_trade.lua: what it can put in its bazaar: the same things it would list at the auction house)
local function craftOfBot(bot)
    return math.max(1, math.min(8, bot:getCharVar('[Bot]Craft')))
end

function C.sellables(bot)
    return (sellPlan(bot, wanted(bot, craftOfBot(bot)), 'bazaar'))
end

-- (for checks and !bots debugging) what it would list and what it would take to a shop right now
function C.sellPlan(bot)
    local ah, shop, tight, _, learn = sellPlan(bot, wanted(bot, craftOfBot(bot)), 'sorted')
    return ah, shop, tight, learn
end

function C.hasSellables(bot)
    local ah, shop, _, _, learn = sellPlan(bot, wanted(bot, craftOfBot(bot)), 'any')
    return #ah + #shop + #learn > 0
end

-----------------------------------
-- crafting
-----------------------------------
craftLevel = function(bot, craft)
    local skill = CRAFT_SKILL[craft]
    local ok, real = pcall(function()
        return bot:getCharSkillLevel(skill)
    end)
    return math.floor(((ok and real) or 0) / 10), skill
end

-- at its rank's cap it ranks up (as if it had passed the guild's test item)
local function rankUp(bot, craft)
    local lvl, skill = craftLevel(bot, craft)
    local ok, rank = pcall(function()
        return bot:getSkillRank(skill)
    end)
    rank = (ok and rank) or 0
    if lvl >= (rank + 1) * 10 and rank < 9 then
        pcall(function()
            bot:setSkillRank(skill, rank + 1)
        end)
        return true
    end

    return false
end

-- a recipe of its craft just above its skill (where skill-ups happen), whose materials it can get
local function chooseRecipe(bot, craft, lvl)
    local list, near = {}, {}
    for _, r in ipairs(craftData().recipes) do
        if r[1] == craft then
            if r[2] > lvl and r[2] <= lvl + 6 then
                list[#list + 1] = r
            elseif r[2] >= lvl - 3 and r[2] <= lvl + 10 then
                near[#near + 1] = r
            end
        end
    end

    local count = inventory(bot)
    local made = craftData().made
    local function obtainable(r)
        for _, ing in ipairs(r[4]) do
            if made[ing] and (count[ing] or 0) == 0 then
                return false -- a crafted part it does not have (it may still buy one on the auction house later)
            end
        end

        return true
    end

    for _, pool in ipairs({ list, near }) do
        local ok = {}
        for _, r in ipairs(pool) do
            if obtainable(r) then
                ok[#ok + 1] = r
            end
        end

        if #ok > 0 then
            return pick(ok)
        end
    end

    return nil
end

-- buys what is missing for n syntheses: auction listings at about the usual price first (bots_economy.lua), else from a
-- guild or vendor (gil). With "Bots buy only what is for sale" on, only what an NPC shop sells comes from there.
local function buyMaterials(bot, r, n)
    local id = bot:getID()
    local need = {}
    need[r[3]] = n
    for _, ing in ipairs(r[4]) do
        need[ing] = (need[ing] or 0) + n
    end

    local count = inventory(bot)
    local cost, missing = 0, {}
    for item, qty in pairs(need) do
        local short = qty - (count[item] or 0)
        if short > 0 then
            local single = priceOf(item) or 100
            missing[item] = short
            cost = cost + single * short
        end
    end

    if cost == 0 then
        return true
    end

    if bot:getGil() < cost + 300 then
        return false
    end

    local slots = 0
    for _ in pairs(missing) do
        slots = slots + 1
    end

    if bot:getFreeSlotsCount() < slots + 1 then
        return false
    end

    local spent, listings = ECO.buyListed(bot, missing, priceOf, npcCap, 300)
    if listings > 0 then
        note(string.format('%s buys materials at the auction house: %d listing%s for %d gil', bot:getName(), listings, listings > 1 and 's' or '', spent))
    end

    -- (what is still short is checked again: listings may have cost a little more than the usual price)
    local rest = 0
    for item, qty in pairs(missing) do
        if qty > 0 then
            if ECO.only() and not npcCap(item) then
                return false -- (nobody sells it: it crafts something else, and keeps what it bought for another day)
            end

            rest = rest + (priceOf(item) or 100) * qty
        end
    end

    if bot:getGil() < rest then
        return false
    end

    for item, qty in pairs(missing) do
        if qty > 0 then
            local single = priceOf(item) or 100
            bot:delGil(single * qty)
            bot:addItem(item, qty)
        end
    end

    return true
end

local function startCraft(bot, st, p)
    -- a synthesis needs a free place for what it makes: with a full bag the server refuses every attempt
    if bot:getFreeSlotsCount() < 1 then
        return false
    end

    rankUp(bot, p.craft)
    local lvl = craftLevel(bot, p.craft)
    local r = chooseRecipe(bot, p.craft, lvl)
    if not r then
        return false
    end

    local n = rnd(SYNTHS[1], SYNTHS[2])
    while n > 1 and not buyMaterials(bot, r, n) do
        n = n - 2
    end

    if n < 1 or not buyMaterials(bot, r, math.max(1, n)) then
        return false
    end

    st.task = { kind = 'craft', recipe = r, left = math.max(1, n), at = now() + rnd(4, 10), craft = p.craft, startLvl = lvl }
    note(string.format('%s crafts %s x%d (%s %d, recipe level %d)', bot:getName(), r[7], math.max(1, n), CRAFT_NAMES[p.craft], lvl, r[2]))
    BotHeal(bot:getID(), false)
    BotStop(bot:getID())
    return true
end

local function thinkCraft(bot, st)
    local task = st.task
    local t = now()
    if t < task.at then
        return
    end

    if task.left <= 0 then
        st.task = nil
        rankUp(bot, task.craft)
        local lvl = craftLevel(bot, task.craft)
        if lvl > task.startLvl and math.random() < 0.3 then
            BotChat(bot:getID(), 0, pick({ 'skill up :)', 'finally a skill up', CRAFT_NAMES[task.craft] .. ' ' .. lvl .. ' now', 'woo ' .. CRAFT_NAMES[task.craft] .. ' up' }))
        end

        return
    end

    local r = task.recipe
    local count = inventory(bot)
    if (count[r[3]] or 0) < 1 then
        st.task = nil
        return
    end

    for _, ing in ipairs(r[4]) do
        if (count[ing] or 0) < 1 then
            st.task = nil
            return
        end
    end

    if bot:getFreeSlotsCount() < 1 then
        st.task = nil -- (bag full: it stops; C.choose sends it to the auction house next)
        return
    end

    if BotSynth(bot:getID(), r[3], r[4]) then
        xi.bots = xi.bots or {}
        xi.bots.synthUntil = xi.bots.synthUntil or {}
        xi.bots.synthUntil[bot:getID()] = os.time() + 20 -- (a synthesis takes about 15 s: bots.lua isCasting)
    end

    task.left = task.left - 1
    task.at = t + rnd(SYNTH_EVERY[1], SYNTH_EVERY[2])
end

-----------------------------------
-- the auction house
-----------------------------------
local function ahSpot(bot)
    -- an auction house spot of the crowds in its nation's towns (only towns with an auction house have them)
    local ok, nation = pcall(function()
        return bot:getNation()
    end)
    local zones = HOME[(ok and nation) or 0] or HOME[0]
    local here = {}
    if xi.crowds and xi.crowds.zoneSpots then
        for _, s in ipairs(xi.crowds.zoneSpots(bot:getZoneID()) or {}) do
            if s.kind == 'ah' then
                here[#here + 1] = s
            end
        end

        if #here > 0 then
            return bot:getZoneID(), pick(here)
        end

        for _, z in ipairs(zones) do
            local list = {}
            for _, s in ipairs(xi.crowds.zoneSpots(z) or {}) do
                if s.kind == 'ah' then
                    list[#list + 1] = s
                end
            end

            if #list > 0 then
                return z, pick(list)
            end
        end
    end

    return nil
end

local function startMarket(bot, st, p)
    local zoneId, spot = ahSpot(bot)
    if not spot then
        return false
    end

    st.task = { kind = 'market', at = now() + rnd(6, 12), sold = 0, bought = 0, steps = rnd(3, 7), thrift = p.thrift, craft = p.craft }
    BotHeal(bot:getID(), false)
    if bot:getZoneID() ~= zoneId then
        if xi.navguard then xi.navguard.setPos(bot, spot.x, spot.y, spot.z, spot.rot or 0, zoneId, nil) else bot:setPos(spot.x, spot.y, spot.z, spot.rot or 0, zoneId) end
        return 'zoning'
    end

    BotMoveTo(bot:getID(), spot.x, spot.y, spot.z)
    return true
end

local GEAR_LOOK = 60 * 60 -- (2026-12-03) a market visit is a look at gear upgrades too, if the last one is this old
                          -- (bots_gear.lua looks about hourly anyway: never more often than that)

-- a shop buys a bag row at the item's shop price; true when it was sold
local function shopSale(bot, r, task)
    local price = shopPrice(r.id) * r.qty
    local ok, removed = pcall(function()
        -- (2026-12-03, DelicateCode) from the bag place it chose: delItem takes the first place holding the item,
        -- which can be the rod in its hand (the server refuses a worn item: the spares were never sold)
        if r.slot and bot.delItemAt then
            return bot:delItemAt(r.id, r.qty, xi.inv.INVENTORY, r.slot)
        end

        return bot:delItem(r.id, r.qty)
    end)
    if not ok or removed == false then -- (delItem says false when the item was not there: no gil for nothing)
        return false
    end

    if price > 0 then
        bot:addGil(price)
    end

    task.shopped = (task.shopped or 0) + 1
    task.shopGil = (task.shopGil or 0) + price
    return true
end

-- one market step: shop sales (junk), one auction listing, then shopping (what it needs, or a bargain)
local function marketStep(bot, task)
    local id = bot:getID()
    local keep = wanted(bot, task.craft)
    if not task.collected then
        task.collected = true
        C.collectSales(bot) -- (the gil from what sold since its last visit)
    end

    local ah, shop, tight, have, learn = sellPlan(bot, keep, 'sorted')

    -- 1. scrolls of its own job's spells: learned (used up), as a player would
    local sold = 0
    for _, r in ipairs(learn) do
        if sold >= NPC_PER_STEP then
            break
        end

        if xi.bots.learnScroll and xi.bots.learnScroll(bot, r.id) then
            sold = sold + 1
            task.learned = (task.learned or 0) + 1
        end
    end

    -- 2. a shop takes the junk (at most NPC_PER_STEP a step: database writes)
    for _, r in ipairs(shop) do
        if sold >= NPC_PER_STEP then
            break
        end

        if shopSale(bot, r, task) then
            sold = sold + 1
        end
    end

    -- 3. one auction listing, while it may put one up (listRoom: the AH simulator setting and the caps)
    local listed = false
    if #ah > 0 and listRoom(bot) > 0 then
        local mood = (0.85 + math.random() * 0.3 + (task.thrift - 2) * 0.05) * ECO.askRate()
        for _, r in ipairs(ah) do
            local stack = r.stack > 1 and r.qty >= r.stack
            local price = math.max(MIN_AH, math.floor(r.price * mood))
            -- (2026-12-03) the mood comes first, the shop's price last: a bot asking more never asks more than an NPC
            -- shop sells it for (no buyer pays that: ah_sim.py never does, and such a listing never sold). The same
            -- rule as the AH simulator's: a shop price only counts when it is above what a shop pays for the item.
            local cap = npcCap(r.id)
            if cap and cap > shopPrice(r.id) then
                price = math.min(price, cap * (stack and r.stack or 1))
            end

            if BotAucSell(id, r.id, price, stack) then
                market.total = market.total + 1 -- (counted until the next look)
                market.perItem[r.id] = (market.perItem[r.id] or 0) + 1
                note(string.format('%s puts %s %d on the auction house for %d gil', bot:getName(), stack and 'a stack of item' or 'item', r.id, price))
                task.sold = task.sold + 1
                listed = true
                break
            end
        end
    end

    local buyRate, payRate = ECO.buyRate(), ECO.payRate()
    if listed or tight or task.bought >= ECO.scaled(2, buyRate) then
        return -- (no shopping while it is still making room)
    end

    -- 4. buy: a material its craft needs (at about the fair price), else now and then a bargain
    local budget = bot:getGil() * 0.3
    local listings = BotAucListings(id, 200) or {}
    for _ = 1, ECO.scaled(20, buyRate) do
        if #listings == 0 then
            break
        end

        local l = table.remove(listings, rnd(1, #listings))
        local single, stackPrice, size = priceOf(l.id)
        local fair = l.stack and stackPrice or single
        if fair and fair > 0 and l.price <= budget then
            local need = needs(bot, l.id, have[l.id], keep)
            local limit = (need and fair * 1.05 or fair * (0.85 - (task.thrift - 1) * 0.1)) * payRate
            local cap = npcCap(l.id)
            if cap then
                -- never more than an NPC shop asks (materials at 1.05 x fair could go above it)
                limit = math.min(limit, l.stack and cap * (size or 1) or cap)
            end

            -- a bargain only if it is worth reselling: not something it would just sell to a shop again
            local bargain = not need and math.random() < math.min(0.95, 0.4 * buyRate) and fair >= MIN_AH and not isCrystal(l.id) and not keep[l.id]
            if l.price <= limit and (need or bargain) then
                if BotAucBuy(id, l.id, l.price, l.stack) then
                    note(string.format('%s bids %d gil for item %d%s (seller %d)', bot:getName(), l.price, l.id, l.stack and ' (stack)' or '', l.seller))
                    task.bought = task.bought + 1
                    return
                end
            end
        end
    end
end

-- a market visit at once, for a bot a real player sent to town to sell (its party waits for it): up to `steps` market
-- steps (scrolls, shop sales, one auction listing each), no buying, until it has ROOMY free places.
-- Returns its free places and what it did ({ shopped, shopGil, sold, learned }).
function C.sellNow(bot, steps)
    local p = C.personality(bot)
    local task = { kind = 'market', sold = 0, bought = math.huge, steps = 0, thrift = p.thrift, craft = p.craft } -- (bought: no buying)
    for _ = 1, steps or 8 do
        marketStep(bot, task)
        if bot:getFreeSlotsCount() >= ROOMY then
            break
        end
    end

    -- still short of room (its listings are up, or more than a listing a step was needed): what it would list goes
    -- to a shop instead, as a player in a hurry does. An item a shop won't buy stays.
    if bot:getFreeSlotsCount() < ROOMY then
        local ah = sellPlan(bot, wanted(bot, task.craft), 'sorted')
        for _, r in ipairs(ah) do
            if bot:getFreeSlotsCount() >= ROOMY then
                break
            end

            if shopPrice(r.id) > 0 then
                shopSale(bot, r, task)
            end
        end
    end

    return bot:getFreeSlotsCount(), task
end

-- (2026-12-15, Discord Syfin: "No shop would take what I have, and my auction listings are full" from a mate whose bag was
-- its own gear) why a sell trip sold nothing: 'listings' (something is worth a listing and it may put up no more), 'kept'
-- (nothing it carries may go: gear and reserves it keeps, worn things, Ex/Rare and what no one pays for), or nil
function C.unsoldReason(bot)
    local ok, ah, shop, _, _, learn = pcall(sellPlan, bot, wanted(bot, craftOfBot(bot)), 'bazaar')
    if not ok or type(ah) ~= 'table' or type(shop) ~= 'table' then
        return nil
    end

    if #ah == 0 and #shop == 0 and #(learn or {}) == 0 then
        return 'kept'
    end

    if #ah > 0 and type(BotAucCount) == 'function' then
        local okR, room = pcall(listRoom, bot)
        if okR and (tonumber(room) or 0) <= 0 then
            return 'listings'
        end
    end

    return nil
end

local function thinkMarket(bot, st)
    local task = st.task
    local t = now()
    if BotIsMoving(bot:getID()) or t < task.at then
        return
    end

    -- a bag getting full: it stays a few more steps until it has room again (at most 8 more)
    if task.steps <= 0 and (task.extra or 0) < 8 and bot:getFreeSlotsCount() < ROOMY then
        local ah, shop = sellPlan(bot, wanted(bot, task.craft))
        if #shop > 0 or (#ah > 0 and listRoom(bot) > 0) then
            task.extra = (task.extra or 0) + 1
            task.steps = 1
        end
    end

    if task.steps <= 0 then
        local ah, shop = sellPlan(bot, wanted(bot, task.craft))
        note(string.format('%s leaves the auction house: %d listed, %d sold to a shop for %d gil, %d scrolls learned, %d bought (%d more it could list, %d for a shop, %d free places, %d gil)',
            bot:getName(), task.sold, task.shopped or 0, task.shopGil or 0, task.learned or 0, task.bought, #ah, #shop,
            bot:getFreeSlotsCount(), bot:getGil()))
        st.task = nil
        -- with the gil from its sales: a look at gear upgrades (bots_gear.lua; not more often than GEAR_LOOK)
        if gearMod and gearMod.check and t - bot:getCharVar('[Bot]GearAt') >= GEAR_LOOK then
            pcall(gearMod.check, bot, true)
        end

        return
    end

    marketStep(bot, task)
    task.steps = task.steps - 1
    task.at = t + rnd(MARKET_STEP[1], MARKET_STEP[2])
end

-----------------------------------
-- HELM gathering
-----------------------------------
local function helmInfo(kind)
    local ok, info = pcall(function()
        return xi.helm.dataTable[xi.helmType[kind]]
    end)
    return ok and info or nil
end

-- the areas open to its level, in the order it tries them: one of the two highest first, then down (2026-12-11: each one
-- is checked for safe points, safePoints; was: one of the two highest, unchecked)
local function gatherZones(bot, kind)
    local info = helmInfo(kind)
    if not info or not info.zone then
        return {}
    end

    local lvl, options = bot:getMainLvl(), {}
    for _, z in ipairs(HELM_ZONES[kind]) do
        if lvl >= z[2] and info.zone[z[1]] then
            options[#options + 1] = z[1]
        end
    end

    local out = {}
    for k = #options, 1, -1 do
        out[#out + 1] = options[k]
    end

    if #out >= 2 and math.random() < 0.5 then
        out[1], out[2] = out[2], out[1]
    end

    return out
end

local function realPlayersIn(zone)
    local out = {}
    for _, p in ipairs(zone:getPlayers()) do
        if not BotIsBot(p:getID()) then
            out[#out + 1] = p
        end
    end

    return out
end

local function freePoints(zone, kind, botId)
    local ok, list = pcall(function()
        return zone:queryEntitiesByName(HELM_NPC[kind])
    end)
    if not ok or not list then
        return {}
    end

    local players = realPlayersIn(zone)
    local out = {}
    for _, npc in ipairs(list) do
        local ok2, visible = pcall(function()
            return npc:getStatus() == 0 -- shown (a moved point is hidden until it comes back)
        end)
        local np = npc:getPos()
        local near = false
        for _, p in ipairs(players) do
            if d2(p:getPos(), np) <= PLAYER_SPACE * PLAYER_SPACE then
                near = true
            end
        end

        local owner = busyPoint[npc:getID()]
        if (not ok2 or visible) and not near and (not owner or owner == botId) then
            out[#out + 1] = npc
        end
    end

    return out
end

-- (2026-12-11) the free points no monster around would kill it at (bots_hunt.lua nodeRisk); and why the others
-- are not (the first reason, for the log)
-- (2026-12-12, the 17:32 session: Poltergeists roam most of north-east Tahrongi, far past their spawn area, and killed
-- three gatherers there) a gatherer killed at its work closes that zone's points
-- for DEATH_BLOCK seconds to gatherers up to its level or its killer's, the higher; C.deaths[zoneId] = { {lvl, untilT, why} }
C.DEATH_BLOCK = 60 * 60
C.REST_MAX = 6 * 60 -- seconds: a gatherer's rest never lasts longer
C.deaths = C.deaths or {}
function C.noteDeath(zoneId, lvl, killer, killerLvl)
    local list = C.deaths[zoneId] or {}
    C.deaths[zoneId] = list
    list[#list + 1] = { math.max(lvl or 0, killerLvl or 0), now() + C.DEATH_BLOCK,
        string.format('a Lv%d gatherer died here%s', lvl or 0, killer and string.format(' to %s Lv%d', killer, killerLvl or 0) or '') }
end

function C.deathRisk(zoneId, lvl)
    local list = C.deaths[zoneId]
    if not list then
        return nil
    end

    local t, why = now(), nil
    for i = #list, 1, -1 do
        if list[i][2] <= t then
            table.remove(list, i)
        elseif lvl <= list[i][1] and not why then
            why = string.format('%s %d min ago', list[i][3], math.floor((t - (list[i][2] - C.DEATH_BLOCK)) / 60))
        end
    end

    return why
end

local function safePoints(zone, points, lvl, opts)
    if not hunt or not hunt.nodeRisk then
        return points, nil
    end

    local dead = zone and C.deathRisk(zone:getID(), lvl)
    if dead then
        return {}, dead
    end

    local out, why = {}, nil
    for _, npc in ipairs(points) do
        local okR, risk = pcall(hunt.nodeRisk, zone, npc:getPos(), lvl, opts)
        if not okR or risk == nil then
            out[#out + 1] = npc
        else
            why = why or risk
        end
    end

    return out, why
end

C.safePoints = safePoints

-- (2026-12-12) the node check's options for this bot: a caster (it fights back with spells), the watch at its point
function C.riskOpts(bot, watch)
    local caster, cap = false, nil
    pcall(function()
        caster = hunt and hunt.usesMP and hunt.usesMP(bot) and true or false
        -- (2026-12-12) a weak job (WHM, BLM, BRD, SMN) alone: nothing tougher than easy prey near (bots_hunt.lua nodeRisk)
        if hunt and hunt.SOLO_WEAK_JOBS and hunt.SOLO_WEAK_JOBS[bot:getMainJob()] and bot:getMainLvl() >= 5 then
            cap = hunt.SOLO_CHECK_WEAK
        end
    end)
    return { caster = caster, watch = watch, cap = cap, bot = cap and bot or nil }
end

-- (2026-12-11) how many items its bag holds (the gather lines: what a trip brought)
function C.bagCount(bot)
    local n = 0
    for _, q in pairs(inventory(bot)) do
        n = n + q
    end

    return n
end

local function startGather(bot, st, p)
    local kind = p.helm
    local zones = gatherZones(bot, kind)
    if #zones == 0 then
        kind = 'LOGGING' -- every nation has an easy logging area nearby
        zones = gatherZones(bot, kind)
    end

    local info = helmInfo(kind)
    if #zones == 0 or not info then
        note(string.format('%s would go %s, but there is no area for it', bot:getName(), string.lower(tostring(kind))))
        return false
    end

    -- the first area with a free point it can survive at
    local zoneId, zone, points, allFree = nil, nil, {}, 0
    local refused = {}
    for _, zid in ipairs(zones) do
        local z = GetZone(zid)
        local free = z and freePoints(z, kind, bot:getID()) or {}
        local safe, why = safePoints(z, free, bot:getMainLvl(), C.riskOpts(bot))
        if #safe > 0 then
            zoneId, zone, points, allFree = zid, z, safe, #free
            break
        end

        refused[#refused + 1] = string.format('%s (%s)', z and z:getName() or tostring(zid),
            #free == 0 and 'every point taken or seen by a player' or ('no point safe: ' .. (why or '?')))
    end

    if not zoneId then
        note(string.format('%s would go %s, but finds no place it would live through: %s', bot:getName(), string.lower(kind),
            table.concat(refused, '; ')))
        return false
    end

    local tool = info.tool
    local count = inventory(bot)
    if (count[tool] or 0) < 2 then
        local n = rnd(TOOLS_BUY[1], TOOLS_BUY[2])
        local price = TOOL_PRICE[tool] or 300
        if bot:getGil() < price * n + 200 or bot:getFreeSlotsCount() < 3 then
            note(string.format('%s would go %s, but %s', bot:getName(), string.lower(kind),
                bot:getFreeSlotsCount() < 3 and 'its bag is full' or string.format('it cannot pay %d gil for tools (it has %d)', price * n, bot:getGil())))
            return false
        end

        bot:delGil(price * n)
        bot:addItem(tool, n)
    end

    local npc = pick(points)
    local np = npc:getPos()
    st.task = { kind = 'gather', helm = kind, tool = tool, zone = zoneId, point = npc:getID(), tries = rnd(GATHER_TRIES[1], GATHER_TRIES[2]),
                at = now() + 4, untilT = now() + rnd(GATHER_MIN[1], GATHER_MIN[2]) * 60, lastHP = 100 }
    busyPoint[npc:getID()] = bot:getID()
    st.task.trades, st.task.items0, st.task.since = 0, C.bagCount(bot), now()
    note(string.format('%s goes %s in %s (%d points free there, %d safe for its Lv%d%s, %d tools)', bot:getName(), string.lower(kind),
        zone:getName(), allFree, #points, bot:getMainLvl(), #refused > 0 and (', passed over: ' .. table.concat(refused, '; ')) or '',
        (inventory(bot)[tool] or 0)))
    BotHeal(bot:getID(), false)
    st.life = nil
    local a = math.random() * 2 * math.pi
    if bot:getZoneID() ~= zoneId then
        if xi.navguard then xi.navguard.setPos(bot, np.x + 6 * math.cos(a), np.y, np.z + 6 * math.sin(a), 0, zoneId, np) else bot:setPos(np.x + 6 * math.cos(a), np.y, np.z + 6 * math.sin(a), 0, zoneId) end
        return 'zoning'
    end

    BotMoveTo(bot:getID(), np.x, np.y, np.z)
    return true
end

local function endGather(bot, st, why)
    local task = st.task
    if task and task.point and busyPoint[task.point] == bot:getID() then
        busyPoint[task.point] = nil
    end

    -- (2026-12-11)
    if task then
        note(string.format('%s stops %s after %d min: %s | %d tries, %d items more in its bag', bot:getName(),
            string.lower(tostring(task.helm)), math.floor((now() - (task.since or now())) / 60), why or '?', task.trades or 0,
            C.bagCount(bot) - (task.items0 or C.bagCount(bot))))
    end

    st.task = nil
    return 'home'
end

local function thinkGather(bot, st)
    local task = st.task
    local id = bot:getID()
    local t = now()
    local zone = bot:getZone()
    if not zone or bot:getZoneID() ~= task.zone then
        return -- (still zoning in)
    end

    if bot:isDead() then
        -- (2026-12-12) its killer: the monster it was fighting back (bots_hunt.lua defend)
        local killer, killerLvl = nil, nil
        pcall(function()
            local mob = st.defend and st.defend.target and GetMobByID(st.defend.target)
            if mob then
                killer, killerLvl = mob:getName(), mob:getMainLvl()
            end
        end)
        C.noteDeath(task.zone, bot:getMainLvl(), killer, killerLvl)
        note(string.format('%s: %s gathering closed for an hour to gatherers up to Lv%d', bot:getName(), zone:getName(),
            math.max(bot:getMainLvl(), killerLvl or 0)))
        st.defend = nil
        endGather(bot, st, 'it was killed' .. (killer and string.format(' by %s Lv%d', killer, killerLvl or 0) or ''))
        return 'dead'
    end

    -- attacked while gathering: fight back first (bots_hunt.lua)
    local hp = bot:getHPP()
    if (hp < task.lastHP or task.fighting) and hunt and hunt.defend then
        task.fighting = hunt.defend(bot, st)
    end

    task.lastHP = hp
    if task.fighting then
        task.resting = nil -- (it rests again from the end of this fight)
        return
    end

    if t >= task.untilT then
        return endGather(bot, st, 'its time is up')
    end

    -- (2026-12-12) every half minute: its point still safe? (night monsters about to spawn there, H.nightRisk; or a
    -- strong one come near) another safe point, else home
    if hunt and hunt.nodeRisk and t >= (task.watchAt or 0) then
        task.watchAt = t + 30
        local here = GetNPCByID and GetNPCByID(task.point) or nil
        local okR, risk = pcall(hunt.nodeRisk, zone, here and here:getPos() or bot:getPos(), bot:getMainLvl(), C.riskOpts(bot, true))
        if okR and risk then
            busyPoint[task.point] = nil
            local points = safePoints(zone, freePoints(zone, task.helm, id), bot:getMainLvl(), C.riskOpts(bot))
            if #points == 0 then
                return endGather(bot, st, 'its point is no longer safe (' .. risk .. ') and no other is')
            end

            local npc = pick(points)
            note(string.format('%s leaves its %s point: %s; another one', bot:getName(), string.lower(tostring(task.helm)), risk))
            task.point, task.tries = npc:getID(), rnd(GATHER_TRIES[1], GATHER_TRIES[2])
            busyPoint[task.point] = id
            local np = npc:getPos()
            BotMoveTo(id, np.x, np.y, np.z)
            task.at = t + 2
            task.resting = nil
            return
        end
    end

    -- (2026-12-12, the 17:32 session: a Lv21 White Mage won against a Ghost with 1 MP left and dug on; a Poltergeist
    -- killed it 40 s later) hurt or low on MP: it rests to full first, the rule of a
    -- bot hunting alone (bots_hunt.lua needsRest / rested: from under 95%, up to 100%, and while poisoned)
    if hunt and hunt.needsRest and hunt.rested then
        if not task.resting and hunt.needsRest(bot, { bot }) then
            task.resting = t
            note(string.format('%s rests at its %s point (HP %d%%, MP %d%%)', bot:getName(), string.lower(tostring(task.helm)),
                bot:getHPP(), bot:getMPP()))
        end

        if task.resting then
            if hunt.rested({ bot }) or t - task.resting >= C.REST_MAX then
                task.resting = nil
                BotHeal(id, false)
                task.at = t + 2
            else
                BotHeal(id, true)
            end

            return
        end
    end

    if BotIsMoving(id) or t < task.at then
        return
    end

    local count = inventory(bot)
    if (count[task.tool] or 0) == 0 then
        return endGather(bot, st, 'out of tools') -- out of tools: home to sell what it found
    end

    if bot:getFreeSlotsCount() == 0 then
        return endGather(bot, st, 'its bag is full')
    end

    local npc = GetNPCByID and GetNPCByID(task.point) or nil
    if not npc or task.tries <= 0 then
        -- the next point
        busyPoint[task.point] = nil
        local points, why = safePoints(zone, freePoints(zone, task.helm, id), bot:getMainLvl(), C.riskOpts(bot))
        if #points == 0 then
            return endGather(bot, st, why and ('no safe point left (' .. why .. ')') or 'no free point left')
        end

        npc = pick(points)
        task.point, task.tries = npc:getID(), rnd(GATHER_TRIES[1], GATHER_TRIES[2])
        busyPoint[task.point] = id
        local np = npc:getPos()
        BotMoveTo(id, np.x, np.y, np.z)
        task.at = t + 2
        return
    end

    local np = npc:getPos()
    if d2(np, bot:getPos()) > 4 * 4 then
        BotMoveTo(id, np.x, np.y, np.z)
        task.at = t + 2
        return
    end

    BotTrade(id, npc, task.tool, 1)
    task.trades = (task.trades or 0) + 1
    task.tries = task.tries - 1
    task.at = t + rnd(5, 9)
end

-----------------------------------
-- fishing (the minigame is skipped): rod and bait, a port town's dock, the server's own fish for that place
-----------------------------------
local ROD, BAIT = 17391, 17396           -- Willow Fishing Rod, Little Worm
local ROD_PRICE, BAIT_PRICE = 250, 4
local FISH_SKILL = 48
local FISH_MIN = { 15, 40 }              -- minutes at the water
local BITE_EVERY = { 20, 55 }            -- seconds between two bites
local FISH_HOME = { [0] = { 232 }, [1] = { 236 }, [2] = { 240 } }
local ANIM_FISHING, ANIM_CAUGHT, ANIM_STOP = 38, 39, 43

-- (2026-11-21, Sunie: a bot fishing in the middle of Port San d'Oria) bot players fish only at spots marked at the
-- water with !crowd mark fish (crowds_spots_user.lua). Before, any of the crowd's standing spots in the port was
-- used, most of them nowhere near the water. A town with no fishing spot marked has no bots fishing.
local function fishSpots(zoneId)
    local out = {}
    if xi.crowds and xi.crowds.zoneSpots then
        for _, s in ipairs(xi.crowds.zoneSpots(zoneId) or {}) do
            if s.kind == 'fish' then
                out[#out + 1] = s
            end
        end
    end

    return out
end

local function fishZones(bot)
    local ok, nation = pcall(function()
        return bot:getNation()
    end)
    local list = {}
    for _, z in ipairs(FISH_HOME[(ok and nation) or 0] or FISH_HOME[0]) do
        list[#list + 1] = z
    end

    if bot:getMainLvl() >= 15 then
        for _, z in ipairs({ 248, 249 }) do -- Selbina, Mhaura
            list[#list + 1] = z
        end
    end

    local out = {}
    for _, z in ipairs(list) do
        if (craftData().fishing or {})[z] and #fishSpots(z) > 0 then
            out[#out + 1] = z
        end
    end

    return out
end

local function setAnim(bot, a)
    pcall(function()
        bot:setAnimation(a)
    end)
end

local function startFish(bot, st, p)
    local zones = fishZones(bot)
    if #zones == 0 or not xi.crowds or not xi.crowds.zoneSpots then
        return false
    end

    local zoneId = pick(zones)
    local spots = fishSpots(zoneId)

    if #spots == 0 then
        return false
    end

    local count = inventory(bot)
    local cost = ((count[ROD] or 0) == 0 and ROD_PRICE or 0) + ((count[BAIT] or 0) < 6 and BAIT_PRICE * 36 or 0)
    if bot:getGil() < cost + 200 or bot:getFreeSlotsCount() < 4 then
        return false
    end

    if (count[ROD] or 0) == 0 then
        bot:delGil(ROD_PRICE)
        bot:addItem(ROD, 1)
    end

    if (count[BAIT] or 0) < 6 then
        bot:delGil(BAIT_PRICE * 36)
        bot:addItem(BAIT, 36)
    end

    -- Only the rod is worn. The bait used to be worn too: when the worn stack ran out (others still in the bag) the
    -- ammo slot kept pointing at that bag place, and the next thing caught landed in it - "Item 14117 (rusty
    -- leggings) is not equipable in equip slot 3". The catches here do not need bait to be equipped.
    pcall(function()
        bot:equipItem(ROD)
        if bot:getEquipID(3) == BAIT then
            bot:unequipItem(3)
        end
    end)
    local spot = pick(spots)
    st.task = { kind = 'fish', zone = zoneId, at = now() + rnd(8, 15), untilT = now() + rnd(FISH_MIN[1], FISH_MIN[2]) * 60, caught = 0 }
    BotHeal(bot:getID(), false)
    st.life = nil
    note(string.format('%s goes fishing (fishing %d)', bot:getName(), math.floor(((bot:getCharSkillLevel(FISH_SKILL) or 0)) / 10)))
    if bot:getZoneID() ~= zoneId then
        if xi.navguard then xi.navguard.setPos(bot, spot.x, spot.y, spot.z, spot.rot or 0, zoneId, nil) else bot:setPos(spot.x, spot.y, spot.z, spot.rot or 0, zoneId) end
        return 'zoning'
    end

    BotMoveTo(bot:getID(), spot.x, spot.y, spot.z)
    return true
end

local function endFish(bot, st)
    setAnim(bot, ANIM_STOP)
    local task = st.task
    st.task = nil
    -- (2026-12-04: bots wore their fishing rod everywhere) the rod goes back in the bag after fishing
    pcall(function()
        if bot:getEquipID(2) == ROD then
            bot:unequipItem(2)
        end
    end)
    if task and task.caught > 0 then
        note(string.format('%s stops fishing: %d caught', bot:getName(), task.caught))
    end
end


-- one bait used up. The last one is taken off first: the server would free an item that is still worn (and then save
-- garbage for that slot, which crashes the next login)
local function useBait(bot)
    pcall(function()
        if bot:getItemCount(BAIT) <= 1 and bot:getEquipID(3) == BAIT then
            bot:unequipItem(3)
        end
    end)

    bot:delItem(BAIT, 1)
end

local function thinkFish(bot, st)
    local task = st.task
    local t = now()
    if bot:getZoneID() ~= task.zone or BotIsMoving(bot:getID()) then
        return
    end

    if bot:isEngaged() or bot:isDead() then
        return endFish(bot, st)
    end

    local count = inventory(bot)
    if t >= task.untilT or (count[BAIT] or 0) == 0 or (count[ROD] or 0) == 0 or bot:getFreeSlotsCount() == 0 then
        endFish(bot, st)
        return
    end

    if not task.casting then
        task.casting = true
        setAnim(bot, ANIM_FISHING)
    end

    if t < task.at then
        return
    end

    task.at = t + rnd(BITE_EVERY[1], BITE_EVERY[2])
    -- something bites: what lives here, rarer fish less often, fish far above its skill seldom land
    local real = bot:getCharSkillLevel(FISH_SKILL) or 0
    local skill = math.floor(real / 10)
    local weights = {}
    for i, f in ipairs(craftData().fishing[task.zone] or {}) do
        if f[2] <= skill + 15 then
            weights[i] = math.max(1, f[3])
        end
    end

    if next(weights) == nil then
        return endFish(bot, st)
    end

    local f = craftData().fishing[task.zone][weighted(weights)]
    local landChance = math.max(0.1, math.min(0.9, 0.85 - (f[2] - skill) * 0.04))
    if math.random() < landChance then
        bot:addItem(f[1], 1)
        useBait(bot)
        task.caught = task.caught + 1
        setAnim(bot, ANIM_CAUGHT)
        task.casting = false
        -- a skill-up for a fish above its skill (era style: 0.1 - 0.3 at a time, up to 100)
        if f[2] > skill and real < 1000 and math.random() < 0.35 then
            pcall(function()
                bot:setSkillLevel(FISH_SKILL, real + rnd(1, 3))
            end)
        end
    elseif math.random() < 0.5 then
        useBait(bot) -- it got away with the bait
    end
end

-----------------------------------
-- the bot's next thing to do in town (called from bots.lua); returns true / 'zoning' when a task started
-----------------------------------
function C.start(bot, st, kind)
    if not cppReady() then
        return false
    end

    local p = C.personality(bot)
    if kind == 'craft' then
        return startCraft(bot, st, p)
    elseif kind == 'market' then
        return startMarket(bot, st, p)
    elseif kind == 'gather' then
        return startGather(bot, st, p)
    elseif kind == 'fish' then
        return startFish(bot, st, p)
    end

    return false
end

-- one second of the current task; returns 'zoning', 'home' (back to town) or nil
function C.think(bot, st)
    local task = st.task
    if not task then
        return
    end

    if not cppReady() then
        st.task = nil
        return
    end

    if task.kind == 'craft' then
        return thinkCraft(bot, st)
    elseif task.kind == 'market' then
        return thinkMarket(bot, st)
    elseif task.kind == 'gather' then
        return thinkGather(bot, st)
    elseif task.kind == 'fish' then
        return thinkFish(bot, st)
    end

    st.task = nil
end

-- it joined your party: drop what it was doing
function C.drop(bot, st)
    if st.task then
        if st.task.point and busyPoint[st.task.point] == bot:getID() then
            busyPoint[st.task.point] = nil
        end

        st.task = nil
    end
end

function C.describe(st)
    local task = st.task
    if not task then
        return nil
    end

    if task.kind == 'craft' then
        return string.format('crafting (%s, %s)', CRAFT_NAMES[task.craft], task.recipe[7])
    elseif task.kind == 'market' then
        return 'at the auction house'
    elseif task.kind == 'gather' then
        return 'gathering (' .. string.lower(task.helm) .. ')'
    elseif task.kind == 'fish' then
        return string.format('fishing (%d caught)', task.caught or 0)
    end

    return task.kind
end

-- for bots_growth.lua: what it likes to spend time on (weights), and its craft
function C.planWeights(bot)
    local p = C.personality(bot)
    local w = {}
    for k, v in pairs(PLAN[p.style]) do
        w[k] = v
    end

    for k, v in pairs(p.goal.push) do
        w[k] = (w[k] or 0) + v
    end

    w.town = nil
    return w
end

function C.craftOf(bot)
    local p = C.personality(bot)
    local lvl, skill = craftLevel(bot, p.craft)
    return p.craft, lvl, skill, CRAFT_NAMES[p.craft]
end

C.rankUp = rankUp

function C.goalName(bot)
    return C.personality(bot).goal.name
end

function C.styleName(bot)
    local p = C.personality(bot)
    local goal = ({ level = 'reach level ' .. p.goalN, craft = 'reach ' .. p.goalN .. ' in ' .. CRAFT_NAMES[p.craft],
                    gil = 'save up ' .. p.goalN .. ' gil', helm = 'gather a lot', rank = 'reach rank ' .. p.goalN,
                    quests = 'do every quest in town' })[p.goal.name]
    return p.style, CRAFT_NAMES[p.craft], string.lower(p.helm), craftLevel(bot, p.craft), goal
end

return C
