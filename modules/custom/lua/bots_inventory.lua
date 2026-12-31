-----------------------------------
-- Bot players: inventory management (handoff L10) - reference implementation.
-- Reads, trashes and sells through the game's own Lua API (getItems, delItemAt, addGil, xi.shop's sell price).
-- Stacking is upstream's bots_stack.lua (in the server since v0.4.8). Only moving between bags needs the C++ of
-- cpp-changes.md (C3 BotMoveItem). Each step is skipped while what it needs is missing.
--
-- Goal: a bot always has room (a free-slot reserve) for loot, gifts, trades, rewards and wardrobe moves; it keeps what
-- its own behaviour uses, up to caps; it puts gear in its wardrobes and stock in its Mog Safe; it sells surplus in town,
-- lowest value first; it trashes true junk in the field only when it can't take loot any more.
--
-- Bindings (cpp-changes.md): BotMoveItem(id, from, slot, to, qty) -> ok, reason (C3: the stack in that slot).
-- Upstream: bots_stack.lua S.stack(bot) -> slots freed (loose stacks in the bag put back as full ones).
--
-- Entry point: INV.tidy(bot, reason)  reason = 'town' | 'loot' | 'trade' | 'lot'
--   'town'  : everything (merge, put away, safe, sell)               - from the town gear check / market trip
--   'loot'  : merge, gear to wardrobes, field trash if below HARD_MIN  - after a fight's loot
--   'trade' : like 'loot', in town also sell; in the field trash known junk up to TRADE_ROOM - before a trade window
--             opens (C1 addendum)
--   'lot'   : like 'loot'                                             - before a bot lots (C2)
-- Returns the number of free bag slots afterwards.
--
-- Required changes elsewhere (listed in HANDOFF.md L10, "Integration"):
--   * bots_gear.lua owns(): bot:hasItem(id) in any container (not only 0); wear(): equip from the container holding it.
--   * bots_bcnm.lua orb trip: count seals in bag + Mog Safe; INV.fetch(bot, sealId, n) before trading them in town.
--   * bots_craft.lua: export C.usesMaterial(bot, itemId) (true when a recipe near its skill uses it) and keep
--     sellables() away from items INV.keepAmount() still wants.
--   * bots_live_keep.lua (L3) ownedSet(): count gear in the wardrobes too, once gear lives there.
-----------------------------------
local INV = {}

-- ---- tuning (one table) ----------------------------------------------------------------------------------------
INV.RESERVE    = 10   -- free bag slots it tries to keep
INV.HARD_MIN   = 2    -- below this, in the field, it trashes true junk to keep playing
INV.TRADE_ROOM = 9    -- free slots it tries to have before a trade (8 items + gil)
INV.SELLS_PER_VISIT = 40   -- (one town visit clears the bag; the player wants bots to leave town nearly empty)
INV.MATERIAL_BAG_STACKS  = 2  -- stacks of a material its craft uses, kept in the bag
INV.MATERIAL_SAFE_STACKS = 2  -- more in the Mog Safe (only with USE_SAFE)
-- (review 2) the Mog Safe is off until bots_craft.lua and bots_bcnm.lua look there (they read the bag only and would buy
-- again what was stored): HANDOFF L10 integration 2-3. Then set USE_SAFE = true.
INV.USE_SAFE = false
-- (review 3) gear worth keeping for a job outside its favorites (bots_live_keep.lua L.usefulAnyJob) stays while its
-- wardrobes and Mog Case together have at least this many free slots; below that it is the first gear sold
INV.STORE_MIN = 20
-- the Mog Case (usable anywhere) keeps this many slots free for later; quest items and stray Rare/Ex gear go there
INV.CASE_RESERVE = 10
-- (2026-12-02, the user) a spare copy of a top-tier piece is valued at least this much: among the last things given up,
-- but given up for another top-tier piece or something it needs; never hoarded
INV.TOP_SPARE_VALUE = 5000
-- (review 3, M6) a trade clears a full window (TRADE_ROOM) at most once per this many seconds; in between, a trade
-- only gets the everyday minimum, so repeated trade requests can't wear its bags down
INV.TRADE_TRASH_GAP = 600
local tradeTrashAt = {} -- [botId] = os.time()
-- (2026-12-05 play test: a second trade a minute after the first was refused) a trade that gives the bot something is
-- no empty window: bots_live_inventory.lua clears the bot's entry on a gift, so the next trade gets a full window again
INV.tradeTrashAt = tradeTrashAt
-- (review 2) gear is sold only while the every-job keep rule (L3, bots_live_keep.lua 'on') answers GR.useful; with the
-- old rule (current job only) every piece is kept. Set by bots_live_inventory.lua.
INV.SELL_GEAR = false
-- in the field it trashes only items it knows are worth little (or can't be sold), never Rare ones
INV.TRASH_MAX_WORTH = 200
-- surplus worth this much or more is never sold to an NPC (the AH / bazaar get it)
INV.NPC_MAX_WORTH = 5000
-- making room for something better (a lot, a trade): an item is given up only for something worth at least this many
-- times as much (no churn between near-equal items). A gear upgrade outranks anything it may give up.
INV.ROOM_MARGIN = 2
-- free slots promised to lots it may still win ([botId] = n), kept up to date by bots_live_loot.lua: every other
-- step treats them as taken
INV.pendingLots = {}
INV.CAPS = {                  -- [itemId] = total kept (bag + safe); autonomy items
    -- elemental crystals: 2 stacks each (synths); clusters 1 stack
    [xi.item.FIRE_CRYSTAL] = 24, [xi.item.ICE_CRYSTAL] = 24,
    [xi.item.WIND_CRYSTAL] = 24, [xi.item.EARTH_CRYSTAL] = 24,
    [xi.item.LIGHTNING_CRYSTAL] = 24, [xi.item.WATER_CRYSTAL] = 24,
    [xi.item.LIGHT_CRYSTAL] = 24, [xi.item.DARK_CRYSTAL] = 24,
    [xi.item.FIRE_CLUSTER] = 12, [xi.item.ICE_CLUSTER] = 12,
    [xi.item.WIND_CLUSTER] = 12, [xi.item.EARTH_CLUSTER] = 12,
    [xi.item.LIGHTNING_CLUSTER] = 12, [xi.item.WATER_CLUSTER] = 12,
    [xi.item.LIGHT_CLUSTER] = 12, [xi.item.DARK_CLUSTER] = 12,
    [xi.item.SHIHEI] = 99,                             -- Shihei (L7; 2026-12-02: a full stack)
    [xi.item.PICKAXE] = 12, [xi.item.SICKLE] = 12, [xi.item.HATCHET] = 12,     -- pickaxe, sickle, hatchet (HELM)
    [xi.item.WILLOW_FISHING_ROD] = 1, [xi.item.LITTLE_WORM] = 99,                -- willow fishing rod, little worm
}
INV.NEVER = {                 -- never sold, trashed or moved
    -- linkshell, pearlsack, linkpearl
    [xi.item.LINKSHELL] = true, [xi.item.PEARLSACK] = true,
    [xi.item.LINKPEARL] = true,
    -- (review 2) seals, crests and orbs: the orb trip needs up to 99 seals (Themis Orb), and bots_bcnm.lua counts and
    -- trades them from the bag only. Upstream protects them too (bots_gear NEVER_SELL, bots_craft KEEP_FOR_ORBS).
    [xi.item.BEASTMENS_SEAL] = true, [xi.item.KINDREDS_SEAL] = true,
    [xi.item.KINDREDS_CREST] = true, [xi.item.HIGH_KINDREDS_CREST] = true,
    [xi.item.SACRED_KINDREDS_CREST] = true,
    [xi.item.CLOUDY_ORB] = true, [xi.item.SKY_ORB] = true,
    [xi.item.STAR_ORB] = true, [xi.item.COMET_ORB] = true,
    [xi.item.MOON_ORB] = true, [xi.item.CLOTHO_ORB] = true,
    [xi.item.LACHESIS_ORB] = true, [xi.item.ATROPOS_ORB] = true,
    [xi.item.THEMIS_ORB] = true,
}
-- Goals (later phases: quest steps, relic and mythic stages, a job plan) tell the routine what a bot needs:
-- INV.addNeeds(name, function(bot) return { [itemId] = qty, ... } end). A needed item is kept up to that amount,
-- never sold or given up, and claimed first in lotting (bots_live_loot.lua). Answers are cached per bot for 60 s.
INV.needProviders = {}
function INV.addNeeds(name, fn)
    INV.needProviders[name] = fn
    INV.needsChanged = true -- (a new or replaced source: cached answers are stale)
end

-- Rare/Ex items some quest, mission, battlefield or NPC script names (generated: tools/gen_quest_items.py). A Rare/Ex
-- non-gear item on it is kept (it may be a quest, relic or mythic item and can't be bought back); one not on it is junk.
-- Without the file every Rare/Ex item is kept.
local okQ, QUEST_ITEMS = pcall(require, 'modules/custom/lua/bots_quest_items')
INV.QUEST_ITEMS = (okQ and type(QUEST_ITEMS) == 'table') and QUEST_ITEMS or nil

-- how many of a capped item stay in the bag (the rest goes to the Mog Safe in town, with USE_SAFE); default: its cap or
-- a stack
INV.BAG_WANT = {}
-- watch mode: log what it would do ("would: ... sell ..."), change nothing (set by bots_live_inventory.lua)
INV.DRY = false
-- surplus worth listing (a fair price of at least this, AH-tradable) is left to bots_craft's market trip only while
-- at least TOWN_FREE_SHARE of the bag is free; otherwise it is sold to an NPC (below NPC_MAX_WORTH). Bots leave town
-- with a mostly empty bag, so loot, lots and trades always have room.
INV.AH_FLOOR = 50
INV.TOWN_FREE_SHARE = 0.5

local C_INV, C_SAFE, C_CASE = xi.inv.INVENTORY, xi.inv.MOG_SAFE, xi.inv.MOG_CASE
-- Wardrobe 1-7; Wardrobe 8 is left to the costume modules
local WARDROBES = { xi.inv.WARDROBE, xi.inv.WARDROBE_2, xi.inv.WARDROBE_3, xi.inv.WARDROBE_4, xi.inv.WARDROBE_5, xi.inv.WARDROBE_6, xi.inv.WARDROBE_7 }

local said, saidCount = {}, 0 -- watch: each line once an hour
local function log(text)
    if INV.DRY then
        local now = os.time()
        if (said[text] or 0) + 3600 > now then
            return
        end

        if saidCount > 20000 then
            said, saidCount = {}, 0
        end

        said[text], saidCount = now, saidCount + 1
    end

    print(string.format('[bots] inventory: %s%s', INV.DRY and 'would: ' or '', text))
end

local function basePrice(id)
    local ok, p = pcall(function()
        return GetReadOnlyItem(id):getBasePrice()
    end)

    return (ok and tonumber(p)) or 0
end

local function nameOf(id)
    local ok, n = pcall(function()
        return GetReadOnlyItem(id):getName()
    end)

    return string.format('%s (%d)', ok and n or '?', id)
end

-- the Mog Safe: only in a Mog menu zone (0x029_item_move.cpp: Nomad Moogles, residential areas)
local function safeHere(bot)
    if not (xi and xi.zoneMisc and xi.zoneMisc.MOGMENU) then
        return false
    end

    local ok, yes = pcall(function()
        return bot:canUseMisc(xi.zoneMisc.MOGMENU)
    end)

    return ok and yes or false
end

-- a town, for selling: a city zone (the three capitals, Jeuno: no Mog menu flag, review 2026-12-01) or a Mog menu zone
local function inTown(bot)
    local okC, city = pcall(function()
        return bit.band(bot:getZone():getTypeMask(), xi.zoneType.CITY) ~= 0
    end)

    return (okC and city) or safeHere(bot)
end

-- ---- the bags, through the game's own Lua API ------------------------------------------------------------------

-- one bag: rows { slot, id, qty, stack, ah, rare, ex, nosale, linkshell, gear, equipped, busy }, then its free slots.
-- getItems returns the bag's items in one call (slot 0, the gil, is left out); the stack size comes from BotInventory
-- for the main bag (the item API has none), else 12.
local function rows(bot, container)
    local okI, items = pcall(function()
        return bot:getItems(container)
    end)

    if not okI or type(items) ~= 'table' then
        return {}, 0
    end

    local stacks = {}
    if container == C_INV and type(BotInventory) == 'function' then
        for _, b in ipairs(BotInventory(bot:getID()) or {}) do
            stacks[b.slot] = b.stack
        end
    end

    local list = {}
    for _, item in ipairs(items) do
        local okR, r = pcall(function()
            local id, slot = item:getID(), item:getSlotID()
            if not id or id == 0 or id == xi.item.GIL or slot == 0 then
                return nil
            end

            local flags = tonumber(item:getFlag()) or 0
            local state = tonumber(item:state()) or 0
            local okCat, cat = pcall(function()
                return item:getAHCat()
            end)
            return {
                slot = slot, id = id, qty = item:getQuantity(), stack = stacks[slot], ah = bit.band(flags, xi.itemFlag.NO_AUCTION) == 0 and state == xi.itemState.FREE,
                rare = (bit.band(flags, xi.itemFlag.RARE) ~= 0), ex = (bit.band(flags, xi.itemFlag.EXCLUSIVE) ~= 0), nosale = (bit.band(flags, xi.itemFlag.NO_SALE) ~= 0),
                linkshell = (bit.band(flags, xi.itemFlag.LINKSHELL) ~= 0), gear = item:isType(xi.itemType.ARMOR) or item:isType(xi.itemType.WEAPON),
                noauction = bit.band(flags, xi.itemFlag.NO_AUCTION) ~= 0 or (okCat and (tonumber(cat) or 0) == 0),
                equipped = state == xi.itemState.EQUIPPED, busy = state ~= xi.itemState.FREE,
            }
        end)

        if okR and r then
            list[#list + 1] = r
        end
    end

    local okF, free = pcall(function()
        return bot:getFreeSlotsCount(container)
    end)

    return list, (okF and free) or 0
end

-- throw one bag stack away (n of it): the game's own removal of exactly that slot. Never linkshells, worn or busy items.
local function dropRow(bot, r, n)
    if INV.NEVER[r.id] or r.linkshell or r.busy then
        return 0
    end

    local ok, done = pcall(function()
        return bot:delItemAt(r.id, n, r.container or C_INV, r.slot)
    end)

    return (ok and done) and n or 0
end

-- the fame area a town's shops price by: its nation's (xi.shop.onSellPriceCheck)
local function fameArea(bot)
    local ok, nation = pcall(function()
        return bot:getNation()
    end)

    return (ok and tonumber(nation)) or 0
end

-- sell n of one bag stack to an NPC at the player's price (xi.shop.onSellPriceCheck): the item first, then the gil, so
-- a failed removal pays nothing (upstream bots_gear sellToShop paid either way). Returns sold, gil, reason.
local function sellRow(bot, r, n)
    if r.nosale or r.busy or INV.NEVER[r.id] or r.linkshell then
        return 0, 0, 'no sale'
    end

    local okP, price = pcall(function()
        return xi.shop.onSellPriceCheck(bot, r.id, fameArea(bot))
    end)

    price = (okP and tonumber(price)) or 0
    if price <= 0 then
        return 0, 0, 'worthless'
    end

    if dropRow(bot, r, n) == 0 then
        return 0, 0, 'not removed'
    end

    local gil = price * n
    pcall(function()
        bot:addGil(gil)
    end)

    return n, gil, ''
end

INV.rows, INV.dropRow, INV.sellRow = rows, dropRow, sellRow -- (the in-game test command and later modules)
INV._rows = rows -- (tests)

local function freeSlots(bot, container)
    local ok, n = pcall(function()
        return bot:getFreeSlotsCount(container)
    end)

    return ok and n or 0
end

-- ---- what an item is to this bot ----------------------------------------------------------------------------------
local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')
local okV, VALUE = pcall(require, 'modules/custom/lua/bots_gear_value')
local okC, CRAFT = pcall(require, 'modules/custom/lua/bots_craft')
local okP, PRICES = pcall(require, 'modules/custom/lua/bots_npc_prices')

-- ---- spell scrolls (2026-12-02, the user) ---------------------------------------------------------------------------
-- A scroll teaches a spell (scroll item = 4608 + spell id, as bots_party.lua buys them). One its main or sub job can
-- learn now: it learns it (the tidy uses the scroll). One a favorite job (or its current one) will learn later: kept,
-- in storage. One it knows already, or no job of its plans learns: surplus (sold; an Ex one thrown away).
local SCROLL_ITEM = 4608
local function scrollSpell(id)
    if id <= SCROLL_ITEM or id >= SCROLL_ITEM + 1024 then
        return nil
    end

    local ok, spell = pcall(function()
        local n = GetReadOnlyItem(id):getName()
        return n:sub(1, 10) == 'scroll_of_' and GetSpell(id - SCROLL_ITEM) and (id - SCROLL_ITEM) or nil
    end)

    return ok and spell or nil
end

local function learnAt(spell, job)
    if not job or job == 0 then
        return nil
    end

    local ok, l = pcall(function()
        return GetSpell(spell):getLevel(job)
    end)
    l = ok and tonumber(l)
    return (l and l > 0 and l < 255) and l or nil
end

-- (2026-12-04 review) upstream's scroll rules (bots_party.lua P.scrollUse): with the launcher's "Spells from scrolls" off
-- bots learn every spell by level, and with it on they learn the spells below this level by themselves, so only a spell
-- at this level or above needs its scroll
INV.SCROLL_LEVEL = 18

-- 'known' / 'now' / 'later' / 'no'
function INV.scrollUse(bot, id)
    local spell = scrollSpell(id)
    if not spell then
        return nil
    end

    local okK, known = pcall(function()
        return bot:hasSpell(spell)
    end)
    if okK and known then
        return 'known', spell
    end

    local okO, scrollsOn = pcall(function()
        return type(xi.bots) ~= 'table' or type(xi.bots.scrollsOn) ~= 'function' or xi.bots.scrollsOn(bot)
    end)
    if okO and not scrollsOn then
        return 'no', spell
    end

    local function needs(job)
        local l = learnAt(spell, job)
        return (l and l >= INV.SCROLL_LEVEL) and l or nil
    end

    local main, mlvl = bot:getMainJob(), bot:getMainLvl()
    local okS, sub, slvl = pcall(function()
        return bot:getSubJob(), bot:getSubLvl()
    end)
    local a, b = needs(main), okS and needs(sub) or nil
    if (a and a <= mlvl) or (b and b <= (slvl or 0)) then
        return 'now', spell
    end

    local L = xi.botsLive
    local jobs = { main }
    if L and L.fav and type(L.fav.keepJobs) == 'function' then
        local okJ, list = pcall(L.fav.keepJobs, bot)
        jobs = (okJ and list) or jobs
    end

    for _, j in ipairs(jobs) do
        if needs(j) then
            return 'later', spell
        end
    end

    return 'no', spell
end

-- ---- consumables (2026-12-02, the user: keep some to use, not sell them all; using them is later work) --------------
-- bots_consumables.lua (tools/gen_consumables.py, from the item scripts) says what each usable item does. A bot keeps
-- a working stock of what it owns: per kind the best for its job, up to INV.STOCK kinds (cures: one per status); one
-- stack of each (three of a potion that doesn't stack). The rest is surplus. Raw ingredients aren't in the list.
local okK, CONSUME = pcall(require, 'modules/custom/lua/bots_consumables')
if not okK or type(CONSUME) ~= 'table' then
    CONSUME = nil
end

INV.STOCK = { food = 2, hp = 1, mp = 1, elixir = 1, reraise = 1, sneak = 1, invisible = 1, warp = 1, cure = 4 }
local CASTERS = { [3] = 2, [4] = 2, [5] = 3, [10] = 2, [15] = 2, [20] = 2, [21] = 2 } -- WHM BLM SMN BRD SCH GEO casters, RDM both (role bits)
local TANKS = { [7] = 5, [13] = 5, [22] = 5 }                     -- PLD NIN RUN: tank and melee
local MP_JOBS = { [3] = true, [4] = true, [5] = true, [7] = true, [8] = true, [10] = true, [15] = true, [16] = true, [20] = true, [21] = true, [22] = true }
local stockCache = {} -- [botId] = { at, set = { [itemId] = amount } }

local function roleOf(job)
    return CASTERS[job] or TANKS[job] or 1
end


local function isGear(id, r)
    if r and r.gear ~= nil then
        return r.gear and true or false -- (C4a gives the flag)
    end

    local item = type(GetReadOnlyItem) == 'function' and GetReadOnlyItem(id) or nil
    if not item then
        return okV and type(VALUE) == 'table' and VALUE[id] ~= nil
    end

    local ok, yes = pcall(function()
        return item:isType(xi.itemType.ARMOR) or item:isType(xi.itemType.WEAPON)
    end)

    return ok and yes
end

-- value of one item to sell (what it would get), used to order surplus: lowest first
local function worth(id)
    if okC and type(CRAFT) == 'table' and type(CRAFT.priceOf) == 'function' then
        local ok, p = pcall(CRAFT.priceOf, id)
        if ok and p then
            return p
        end
    end

    if okP and type(PRICES) == 'table' and PRICES[id] then
        return PRICES[id]
    end

    -- (review 3) no market price: what a shop pays (its base price); 0 = unknown, never sold or trashed on a guess
    return basePrice(id)
end

-- free slots in its long-term storage: Wardrobes 1-7 and the Mog Case
function INV.storageFree(bot)
    local n = 0
    for _, c in ipairs({ C_CASE, unpack(WARDROBES) }) do
        local ok, f = pcall(function()
            return bot:getFreeSlotsCount(c)
        end)
        n = n + ((ok and tonumber(f)) or 0)
    end

    return n
end

function INV.stockOf(bot)
    if not CONSUME then
        return {}
    end

    local c = stockCache[bot:getID()]
    if c and os.time() - c.at < 60 then
        return c.set
    end

    local job = bot:getMainJob()
    local role = roleOf(job)
    local cats = {} -- [category] = { { id, score, sub }, ... }
    local seen = {}
    for _, cont in ipairs({ C_INV, C_SAFE, C_CASE }) do
        for _, r in ipairs((rows(bot, cont))) do
            local e = CONSUME[r.id]
            if e and not seen[r.id] then
                seen[r.id] = true
                local kind = e[1]
                local cat = kind:sub(1, 5) == 'cure_' and 'cure' or kind
                if cat ~= 'mp' or MP_JOBS[job] then
                    local score = e[3] + ((cat == 'food' and bit.band(e[2], role) ~= 0) and 100000 or 0)
                    cats[cat] = cats[cat] or {}
                    table.insert(cats[cat], { id = r.id, score = score, sub = kind, stack = e[4] })
                end
            end
        end
    end

    local set = {}
    for cat, list in pairs(cats) do
        table.sort(list, function(x, y)
            return x.score > y.score or (x.score == y.score and x.id < y.id)
        end)

        local kinds, n = {}, 0
        for _, it in ipairs(list) do
            local key = cat == 'cure' and it.sub or it.id
            if not kinds[key] and n < (INV.STOCK[cat] or 0) then
                kinds[key] = true
                n = n + 1
                local amount = it.stack > 1 and math.min(it.stack, 12) or ((cat == 'hp' or cat == 'mp' or cat == 'elixir') and 3 or 1)
                set[it.id] = amount
            end
        end
    end

    stockCache[bot:getID()] = { at = os.time(), set = set }
    return set
end

-- (loot survey) would this consumable, if it had it, be part of its working stock? (its job can use the kind; the
-- kind has room, or it beats the weakest kept one)
function INV.wouldStock(bot, id)
    local e = CONSUME and CONSUME[id]
    if not e then
        return false
    end

    local job = bot:getMainJob()
    local kind = e[1]
    local cat = kind:sub(1, 5) == 'cure_' and 'cure' or kind
    if (cat == 'mp' and not MP_JOBS[job]) or (cat == 'food' and bit.band(e[2], roleOf(job)) == 0) then
        return false
    end

    local kept, weakest = 0, nil
    for otherId in pairs(INV.stockOf(bot)) do
        local o = CONSUME[otherId]
        local ocat = o and (o[1]:sub(1, 5) == 'cure_' and 'cure' or o[1])
        if ocat == cat then
            if cat == 'cure' and o[1] == kind then
                return false -- (one per status, and it has one for this status)
            end

            kept = kept + 1
            weakest = (not weakest or o[3] < weakest) and o[3] or weakest
        end
    end

    return kept < (INV.STOCK[cat] or 0) or (weakest ~= nil and e[3] > weakest)
end

-- (2026-12-02 log review: upstream's make-room step sold Adventurer Coupons and quest necklaces) whether it keeps a
-- NON-GEAR item it owns (quest item, consumable stock, scroll, crafting material, capped item, goal): the upstream
-- sellers ask GR.useful, which asks this. Gear has its own rule (no call back into GR.useful from here).
-- an item's flags as a bag row (for questions about an item it doesn't hold yet: a pool item, upstream's seller)
function INV.itemRow(id)
    local f, cat = 0, nil
    pcall(function()
        local item = GetReadOnlyItem(id)
        f = tonumber(item:getFlag()) or 0
        cat = tonumber(item:getAHCat())
    end)
    return {
        id = id, qty = 1,
        rare = bit.band(f, xi.itemFlag.RARE) ~= 0, ex = bit.band(f, xi.itemFlag.EXCLUSIVE) ~= 0,
        nosale = bit.band(f, xi.itemFlag.NO_SALE) ~= 0, linkshell = bit.band(f, xi.itemFlag.LINKSHELL) ~= 0,
        noauction = bit.band(f, xi.itemFlag.NO_AUCTION) ~= 0 or cat == 0,
    }
end

-- (2026-12-04) can't be sold anywhere: Ex, or NoSale (no shop) and no auction house either. With the AH simulator on,
-- NoSale alone is not junk: Goblin Masks can't go to a shop but its buyers take them (bots_craft.lua lists them). With
-- it off (the user: bots keep only a few listings there; bots_craft.lua C.simulatorOn) a NoSale item has no buyer.
function INV.unsellable(r)
    if r.ex then
        return true
    end

    if not r.nosale then
        return false
    end

    local sim = okC and type(CRAFT) == 'table' and type(CRAFT.simulatorOn) == 'function' and CRAFT.simulatorOn()
    return r.noauction or not sim
end

function INV.keepsItem(bot, id)
    if isGear(id) then
        return false
    end

    local ok, n = pcall(INV.keepAmount, bot, INV.itemRow(id))
    return ok and (n or 0) > 0
end

-- how many of this item the bot keeps in total (bag + safe); math.huge = all of it
function INV.keepAmount(bot, r)
    local id = r.id
    if INV.NEVER[id] or r.equipped or r.linkshell then
        return math.huge
    end

    local need = INV.needOf(bot, id)

    if INV.CAPS[id] then
        -- (Fable review) crystals and clusters are kept only for its own craft; a bot that doesn't craft with them sells them
        local isCrystal = id >= xi.item.FIRE_CRYSTAL and id <= xi.item.DARK_CLUSTER
        local craftUses = false
        if
            isCrystal and
            okC and
            type(CRAFT) == 'table' and
            type(CRAFT.usesMaterial) == 'function'
        then
            local okU, uses = pcall(CRAFT.usesMaterial, bot, id)
            craftUses = okU and uses
        end

        if isCrystal and not craftUses then
            return need
        end

        return math.max(INV.CAPS[id], need) -- (review) a goal may need more than the everyday cap
    end

    if isGear(id) then
        -- gear: the keep tiers (D3). Until the full tiers exist: L3's rule (useful for a job it can play) or a strong
        -- value-table entry for any job keeps it; Rare/Ex can't be rebought, keep while it fits a job it has.
        if not INV.SELL_GEAR or need > 0 then
            return math.huge
        end

        -- (D1/D3) GR.useful is the keep rule (bots_live_keep.lua): gear for its current job and its favorite jobs, by
        -- the stat lists and players' gear sets. One copy is enough (two for earrings and rings): spares are surplus.
        local keep = okG and type(GR) == 'table' and type(GR.useful) == 'function' and GR.useful(bot, id)
        -- (2026-12-02) top tier: kept whatever its jobs and whatever the storage (bots_live_keep.lua L.isTopTier)
        local okT, top = pcall(function()
            return type(xi.botsGearTopTier) == 'function' and xi.botsGearTopTier(id)
        end)
        if okT and top then
            -- its copies (one; two of an earring or ring); a spare beyond them is an ordinary valuable item
            local okC, n = pcall(function()
                return type(xi.botsGearCopies) == 'function' and xi.botsGearCopies(id) or 1
            end)
            return (okC and type(n) == 'number') and n or 1
        end

        if not keep then
            -- (review 3) gear for another job it has levelled, or a players' set piece for any job: kept while storage
            -- has room, so nothing it may use again is sold just because it isn't a favorite
            local okA, any = pcall(function()
                return type(xi.botsGearUsefulAny) == 'function' and xi.botsGearUsefulAny(bot, id)
            end)
            if not (okA and any) or INV.storageFree(bot) < INV.STORE_MIN then
                return 0
            end
        end

        if type(xi.botsGearCopies) == 'function' then
            local ok, n = pcall(xi.botsGearCopies, id)
            if ok and type(n) == 'number' then
                return n
            end
        end

        return math.huge
    end

    -- (2026-12-02) a spell scroll: one copy while its job or a favorite job will learn it, else surplus
    local okU, use = pcall(INV.scrollUse, bot, id)
    use = okU and use or nil
    if use then
        return (use == 'now' or use == 'later') and math.max(need, 1) or need
    end

    -- (2026-12-02) a consumable in its working stock
    local okSt, stockSet = pcall(INV.stockOf, bot)
    local stock = okSt and type(stockSet) == 'table' and stockSet[id] or nil
    if stock then
        return math.max(need, stock)
    end

    if
        okC and
        type(CRAFT) == 'table' and
        type(CRAFT.usesMaterial) == 'function'
    then
        local ok, uses = pcall(CRAFT.usesMaterial, bot, id)
        if ok and uses then
            return math.max(need, (r.stack or 12) * (INV.MATERIAL_BAG_STACKS + (INV.USE_SAFE and INV.MATERIAL_SAFE_STACKS or 0)))
        end
    end

    if r.rare or r.ex or r.nosale then
        -- can't be bought back or sold: kept if some quest/mission/battlefield/NPC script names it (or with no list at
        -- all); one no script uses is junk
        if not INV.QUEST_ITEMS or INV.QUEST_ITEMS[id] then
            return math.huge
        end

        return need
    end

    return need
end

-- what its goals need of an item (INV.addNeeds), 0 if none
local needCache = {} -- [botId] = { at, set }
function INV.needOf(bot, id)
    if next(INV.needProviders) == nil then
        return 0
    end

    if INV.needsChanged then
        needCache, INV.needsChanged = {}, false
    end

    local key = bot:getID()
    local c = needCache[key]
    if not c or os.time() - c.at > 60 then
        local set = {}
        for name, fn in pairs(INV.needProviders) do
            local ok, list = pcall(fn, bot)
            if ok and type(list) == 'table' then
                for itemId, qty in pairs(list) do
                    set[itemId] = math.max(set[itemId] or 0, tonumber(qty) or 0)
                end
            elseif not ok then
                print(string.format('[bots] inventory: needs provider %s: %s', name, tostring(list)))
            end
        end

        c = { at = os.time(), set = set }
        needCache[key] = c
    end

    return c.set[id] or 0
end

-- ---- the steps ----------------------------------------------------------------------------------------------------
-- upstream's stacking (bots_stack.lua): loose stacks in the bag put back as full ones; it checks the whole bag before
-- and after and turns itself off if anything doesn't add up
local okS, STACK = pcall(require, 'modules/custom/lua/bots_stack')
local function merge(bot)
    if
        INV.DRY or
        not okS or
        type(STACK) ~= 'table' or
        type(STACK.stack) ~= 'function'
    then
        return
    end

    local ok, n = pcall(STACK.stack, bot)
    if ok and (n or 0) > 0 then
        log(string.format('%s stacked its bag: %d slots freed', bot:getName(), n))
    end
end

-- gear it keeps (not worn, not busy) into the first wardrobe with room; anywhere. Gear it doesn't keep stays in the bag
-- to be sold.
-- Gear may only leave the bag once bots_gear.lua finds and equips it in the wardrobes (HANDOFF L10 integration 1);
-- the patched bots_gear.lua says so with GR.WARDROBES = true.
function INV.wardrobesOk(bot)
    return okG and type(GR) == 'table' and GR.WARDROBES == true
end

local function gearToWardrobes(bot)
    if type(BotMoveItem) ~= 'function' or not INV.wardrobesOk(bot) then
        return
    end

    -- (2026-12-02 storage review) a capped tool put in a wardrobe before (a fishing rod) comes back to the bag, where
    -- bots_craft.lua looks for it
    for _, w in ipairs(WARDROBES) do
        for _, r in ipairs((rows(bot, w))) do
            if INV.CAPS[r.id] and not r.busy and freeSlots(bot) > INV.HARD_MIN then
                if INV.DRY then
                    log(string.format('%s take %s back to its bag', bot:getName(), nameOf(r.id)))
                elseif BotMoveItem(bot:getID(), w, r.slot, C_INV, r.qty or 1) then
                    log(string.format('%s took %s back to its bag (a tool)', bot:getName(), nameOf(r.id)))
                end
            end
        end
    end

    -- (2026-12-02 test: 10 Shell Earrings went in where 2 are kept) only as many copies as it keeps: the wardrobes'
    -- own copies count, the spares stay in the bag for the town tidy to sell
    local stored = {}
    for _, w in ipairs(WARDROBES) do
        for _, r in ipairs((rows(bot, w))) do
            stored[r.id] = (stored[r.id] or 0) + (r.qty or 1)
        end
    end

    local list = rows(bot, C_INV)
    for _, r in ipairs(list) do
        -- (2026-12-02 storage review: a fishing rod went to a wardrobe, and bots_craft, counting the bag only, bought a new
        -- rod for every trip) capped tools stay in the bag
        if
            isGear(r.id, r) and
            not INV.CAPS[r.id] and
            not r.equipped and
            not r.busy and
            not INV.NEVER[r.id] and
            (stored[r.id] or 0) < INV.keepAmount(bot, r)
        then
            stored[r.id] = (stored[r.id] or 0) + (r.qty or 1)
            -- (log: Mog Wardrobe n, not the container id: Wardrobe 1 is container 8)
            local placed = false
            for n, w in ipairs(WARDROBES) do
                -- Read the current count after each move without rebuilding every item.
                if freeSlots(bot, w) > 0 then
                    if INV.DRY then
                        log(string.format('%s store %s in Mog Wardrobe %d', bot:getName(), nameOf(r.id), n))
                    elseif BotMoveItem(bot:getID(), C_INV, r.slot, w, r.qty or 1) then
                        log(string.format('%s stored %s in Mog Wardrobe %d', bot:getName(), nameOf(r.id), n))
                    end

                    placed = true
                    break
                end
            end

            -- (2026-12-02) no wardrobe room: kept gear goes to the Mog Case (its reserve stays free); it stays in the
            -- bag only when that is full too
            if not placed and bot:getFreeSlotsCount(C_CASE) > INV.CASE_RESERVE then
                if INV.DRY then
                    log(string.format('%s store %s in its Mog Case (wardrobes full)', bot:getName(), nameOf(r.id)))
                elseif BotMoveItem(bot:getID(), C_INV, r.slot, C_CASE, r.qty or 1) then
                    log(string.format('%s stored %s in its Mog Case (wardrobes full)', bot:getName(), nameOf(r.id)))
                end
            end
        end
    end
end

-- (review 3) the Mog Case (usable anywhere): quest items it keeps for good (Rare/Ex/NoSale items a script names) and
-- Rare/Ex gear no job of its own uses; never seals or linkshells (the never list), never what its goals need (it may
-- use them), and always CASE_RESERVE slots left free
-- (2026-12-02) a scroll its main or sub job can learn now: it learns the spell, using the scroll up. The bag and the
-- Mog Case (2026-12-02: a scroll kept for later waits there, and is learned once the job is high enough).
-- (2026-12-02 session A, the user: see it used like a real player) with BotUseItem (C++ C4) it uses the scroll: the game
-- shows "<bot> uses a scroll of ..." / "<bot> learns ...!" and the item's script teaches the spell. One at a time (a use
-- takes a moment); a scroll in the Mog Case comes to the bag first. INV.checkLearning sees it learned (INV.onLearned).
-- Without BotUseItem: learned at once (addSpell), the scroll used up, INV.onLearned called.
INV.learning = INV.learning or {} -- [botId] = { spell, item, at }
local function learnScrolls(bot)
    local busy = INV.learning[bot:getID()]
    if busy and os.time() - busy.at < 30 then
        return -- (a scroll being used)
    end

    local list = {}
    for _, c in ipairs({ C_INV, C_CASE }) do
        for _, r in ipairs((rows(bot, c))) do
            r.container = c
            list[#list + 1] = r
        end
    end

    for _, r in ipairs(list) do
        if not r.busy then
            local okU, use, spell = pcall(INV.scrollUse, bot, r.id)
            if okU and use == 'now' and type(BotUseItem) == 'function' and not INV.DRY then
                local slot = r.slot
                if r.container == C_CASE then
                    -- (the game uses items from the bag: the Mog Case's scroll comes out first)
                    local before = {}
                    for _, b in ipairs((rows(bot, C_INV))) do
                        before[b.slot] = b.id
                    end

                    slot = nil
                    if freeSlots(bot) > INV.HARD_MIN and BotMoveItem(bot:getID(), C_CASE, r.slot, C_INV, 1) then
                        for _, b in ipairs((rows(bot, C_INV))) do
                            if b.id == r.id and before[b.slot] ~= r.id and not b.busy then
                                slot = b.slot
                            end
                        end
                    end
                end

                local okB, used, why = false, false, nil
                if slot then
                    okB, used, why = pcall(BotUseItem, bot:getID(), C_INV, slot)
                end

                if okB and used then
                    INV.learning[bot:getID()] = { spell = spell, item = r.id, at = os.time() }
                    log(string.format('%s uses its %s to learn spell %d', bot:getName(), nameOf(r.id), spell))
                    return
                end

                log(string.format('%s could not use its %s yet: %s', bot:getName(), nameOf(r.id), tostring(why or 'no bag slot')))
                return
            elseif okU and use == 'now' then
                if INV.DRY then
                    log(string.format('%s learn spell %d from its %s', bot:getName(), spell, nameOf(r.id)))
                else
                    local ok = pcall(function()
                        bot:addSpell(spell, { silentLog = true })
                    end)
                    if ok and dropRow(bot, r, 1) > 0 then
                        log(string.format('%s learned spell %d from its %s', bot:getName(), spell, nameOf(r.id)))
                        if type(INV.onLearned) == 'function' then
                            pcall(INV.onLearned, bot, spell, r.id, false)
                        end
                    end
                end
            end
        end
    end
end

-- (2026-12-02 session A2) learn the scrolls it can learn now, outside a tidy (a scroll just won in the field)
function INV.learnNow(bot)
    learnScrolls(bot)
end

-- a scroll in use: learned (the spell is known) -> INV.onLearned; not after 60 s -> given up (the next tidy tries again)
function INV.checkLearning()
    for id, e in pairs(INV.learning) do
        local okP, bot = pcall(GetPlayerByID, id)
        local okK, known = pcall(function()
            return bot:hasSpell(e.spell)
        end)
        if okP and bot and okK and known then
            INV.learning[id] = nil
            log(string.format('%s learned spell %d from its %s', bot:getName(), e.spell, nameOf(e.item)))
            if type(INV.onLearned) == 'function' then
                pcall(INV.onLearned, bot, e.spell, e.item, true)
            end
        elseif os.time() - e.at > 60 then
            INV.learning[id] = nil
        end
    end
end

local function stashToCase(bot)
    if type(BotMoveItem) ~= 'function' then
        return
    end

    for _, r in ipairs((rows(bot, C_INV))) do
        local caseFree = bot:getFreeSlotsCount(C_CASE)
        if caseFree <= INV.CASE_RESERVE then
            return
        end

        local questItem = not isGear(r.id, r) and (r.rare or r.ex or r.nosale) and INV.keepAmount(bot, r) == math.huge
        -- gear no job keeps that can't be sold (Rare/Ex, NoSale or no price): kept in storage, never thrown away
        local strayGear = isGear(r.id, r) and (r.rare or r.ex or r.nosale or worth(r.id) <= 0) and INV.keepAmount(bot, r) == 0
        -- a scroll for a job it will learn it on later
        local okL, use = pcall(INV.scrollUse, bot, r.id)
        local laterScroll = okL and use == 'later'
        if
            not r.busy and
            not INV.NEVER[r.id] and
            INV.needOf(bot, r.id) == 0 and
            (questItem or strayGear or laterScroll)
        then
            if INV.DRY then
                log(string.format('%s store %s in its Mog Case', bot:getName(), nameOf(r.id)))
            elseif BotMoveItem(bot:getID(), C_INV, r.slot, C_CASE, r.qty) then
                log(string.format('%s stored %s in its Mog Case', bot:getName(), nameOf(r.id)))
            end
        end
    end
end

-- how much of a kept (not gear) item the bag holds for work: the rest of what it keeps waits in the Mog Safe
local function bagWantOf(id, r, cap)
    return INV.BAG_WANT[id] or (INV.CAPS[id] and math.min(cap, r.stack or cap)) or (r.stack or 12) * INV.MATERIAL_BAG_STACKS
end

-- (2026-12-02 storage review) the other way: what the bag is short of its working amount comes back from the Mog Safe
-- (town). bots_craft.lua and the ninja tool check count the bag only: without this a bot bought crystals and
-- materials its safe held, and sold the extra at its next town visit.
local function restockFromSafe(bot)
    if not INV.USE_SAFE or type(BotMoveItem) ~= 'function' or not safeHere(bot) then
        return
    end

    -- (the stack size is known for bag rows only: else 12 if the safe holds more than one in a slot, else 1 - never
    -- above the real size, so stockToSafe never sends any of it back)
    local inBag, stackOf = {}, {}
    for _, r in ipairs((rows(bot, C_INV))) do
        inBag[r.id] = (inBag[r.id] or 0) + (r.qty or 1)
        stackOf[r.id] = r.stack or stackOf[r.id]
    end

    local safeRows = rows(bot, C_SAFE)
    for _, r in ipairs(safeRows) do
        if not stackOf[r.id] and (r.qty or 1) > 1 then
            stackOf[r.id] = 12
        end
    end

    for _, r in ipairs(safeRows) do
        local cap = (not r.busy and not isGear(r.id, r)) and INV.keepAmount(bot, r) or 0
        if cap > 0 and cap ~= math.huge and freeSlots(bot) > INV.HARD_MIN then
            local want = bagWantOf(r.id, { stack = stackOf[r.id] or 1 }, cap)
            local short = math.min(want - (inBag[r.id] or 0), r.qty or 1)
            if short > 0 then
                if INV.DRY then
                    log(string.format('%s take %d x %s from its Mog Safe', bot:getName(), short, nameOf(r.id)))
                elseif BotMoveItem(bot:getID(), C_SAFE, r.slot, C_INV, short) then
                    inBag[r.id] = (inBag[r.id] or 0) + short
                    log(string.format('%s took %d x %s from its Mog Safe', bot:getName(), short, nameOf(r.id)))
                end
            end
        end
    end
end

-- capped items above the bag's working amount into the Mog Safe; town only
local function stockToSafe(bot)
    if not INV.USE_SAFE or type(BotMoveItem) ~= 'function' or not safeHere(bot) then
        return
    end

    -- per item: what the bag holds (stack by stack, in slot order) and what the safe already holds
    local bag, order = {}, {}
    for _, r in ipairs((rows(bot, C_INV))) do
        if not r.busy then
            local b = bag[r.id]
            if not b then
                b = { sample = r, total = 0, stacks = {} }
                bag[r.id] = b
                order[#order + 1] = r.id
            end

            b.total = b.total + (r.qty or 1)
            b.stacks[#b.stacks + 1] = r
        end
    end

    local inSafe = {}
    for _, r in ipairs((rows(bot, C_SAFE))) do
        inSafe[r.id] = (inSafe[r.id] or 0) + (r.qty or 1)
    end

    for _, id in ipairs(order) do
        local b = bag[id]
        local r = b.sample
        local cap = INV.keepAmount(bot, r)
        if cap > 0 and cap ~= math.huge and not isGear(id, r) then
            local bagWant = bagWantOf(id, r, cap)
            -- what goes to the safe: above the bag's working amount, but not beyond the cap (that part is surplus, sold)
            local extra = math.min(b.total - bagWant, cap - bagWant - (inSafe[id] or 0))
            if extra > 0 then
                if INV.DRY then
                    log(string.format('%s store %d x %s in its Mog Safe', bot:getName(), extra, nameOf(id)))
                else
                    -- BotMoveItem (C3) moves the stack in one slot per call
                    local moved = 0
                    for _, s in ipairs(b.stacks) do
                        local n = math.min(s.qty or 1, extra - moved)
                        if n <= 0 or not BotMoveItem(bot:getID(), C_INV, s.slot, C_SAFE, n) then
                            break
                        end

                        moved = moved + n
                    end

                    if moved > 0 then
                        log(string.format('%s stored %d x %s in its Mog Safe', bot:getName(), moved, nameOf(id)))
                    end
                end
            end
        end
    end
end

-- everything above what it keeps, lowest value first: { { id, qty, worth, container }, ... }
local function surplus(bot)
    local total = {}
    local scan = { C_INV, C_SAFE, C_CASE }
    for _, w in ipairs(WARDROBES) do
        scan[#scan + 1] = w
    end

    for _, c in ipairs(scan) do
        for _, r in ipairs((rows(bot, c))) do
            local t = total[r.id] or { id = r.id, qty = 0, rows = {}, sample = r }
            t.qty = t.qty + (r.qty or 1)
            t.rows[#t.rows + 1] = { container = c, slot = r.slot, id = r.id, qty = r.qty or 1, busy = r.busy, linkshell = r.linkshell, nosale = r.nosale }
            total[r.id] = t
        end
    end

    local out = {}
    for id, t in pairs(total) do
        local keep = INV.keepAmount(bot, t.sample)
        if keep ~= math.huge and t.qty > keep then
            out[#out + 1] = { id = id, qty = t.qty - keep, worth = worth(id), rows = t.rows, nosale = t.sample.nosale, ex = t.sample.ex, rare = t.sample.rare, ah = t.sample.ah, noauction = t.sample.noauction, gear = isGear(id, t.sample), needed = INV.needOf(bot, id) > 0 }
        end
    end

    table.sort(out, function(a, b)
        return a.worth < b.worth
    end)

    return out
end

local refusals = {} -- ['botId:itemId'] = os.time() of a shop's refusal
local function refused(bot, id, set)
    local key = string.format('%d:%d', bot:getID(), id)
    if set then
        refusals[key] = os.time()
        return true
    end

    return (refusals[key] or 0) + 3600 > os.time()
end

-- town: get rid of ALL surplus in the bag, cheapest first, at most SELLS_PER_VISIT actions a visit (the rest next time).
-- Sellable -> an NPC at the shop price; NoSale / Ex, not gear, no use -> trashed, as players toss junk. An item with
-- no known price waits (it may be missing from the price tables).
-- (Surplus worth listing could go to the AH instead: bots_craft's market trip lists what sellables() returns; with
-- INV.keepAmount() respected there, the AH gets the valuable surplus first and this step takes what is left.)
-- (2026-12-04) With upstream's seller (bots_craft.lua sellPlan, v0.4.11: shop junk, auction listings, reserves; it asks
-- INV.keepAmount through xi.bots.keepAmount) this step sells nothing: it only throws away what can't be sold anywhere.
local function sellSurplus(bot)
    if not inTown(bot) then
        return
    end

    local upstreamSells = okC and type(CRAFT) == 'table' and type(CRAFT.sellPlan) == 'function'
    local acts = 0
    local list, free = rows(bot, C_INV)
    local short = (free or 0) < math.ceil((#list + (free or 0)) * INV.TOWN_FREE_SHARE)
    for _, s in ipairs(surplus(bot)) do
        if acts >= INV.SELLS_PER_VISIT then
            break
        end

        -- worth listing: the market trip lists it (bots_craft sellables), unless the bag is over half full.
        -- (2026-12-02 economy review, the user: the auction house is no income - bots buy from bots - only NPC sales,
        -- quests and gil drops bring gil in) only GEAR goes to the auction house (players and bots buy their gear there);
        -- everything else it doesn't keep is sold to an NPC, whatever its auction value
        local forAh = s.gear and s.ah and not s.nosale and s.worth >= INV.AH_FLOOR and not short
        -- (review 8) only what a shop will buy is fetched and sold; a refusal is remembered for an hour
        local sellable = not upstreamSells and not s.nosale and s.worth > 0 and (not s.gear or s.worth < INV.NPC_MAX_WORTH) and basePrice(s.id) > 0 and not refused(bot, s.id)
        forAh = forAh and not upstreamSells
        -- unsellable things no job or goal uses: junk that isn't gear and can't be sold anywhere. Gear is never trashed
        -- (2026-12-02: the starting Onion weapons can't be sold and aren't in every gear list; they were a bot's only
        -- weapon): gear that can't be sold goes to the Mog Case, or stays
        local trashable = not s.gear and INV.unsellable(s) and not s.rare
        local left = (forAh or not (sellable or trashable)) and 0 or s.qty
        for _, r in ipairs(s.rows) do
            if left <= 0 or acts >= INV.SELLS_PER_VISIT then
                break
            end

            -- surplus in a wardrobe or the safe comes back to the bag first (wardrobes anywhere, the safe in town)
            local pulledFrom
            if
                r.container ~= C_INV and
                not r.busy and
                type(BotMoveItem) == 'function' and
                freeSlots(bot) > INV.HARD_MIN and
                (r.container ~= C_SAFE or safeHere(bot))
            then
                if INV.DRY then
                    r.container = C_INV
                else
                    -- its new bag slot: the one holding this item that wasn't there before the move
                    local before = {}
                    for _, b in ipairs((rows(bot, C_INV))) do
                        before[b.slot] = b.id
                    end

                    if BotMoveItem(bot:getID(), r.container, r.slot, C_INV, math.min(left, r.qty)) then
                        pulledFrom = r.container
                        r.container, r.slot = C_INV, nil
                        for _, b in ipairs((rows(bot, C_INV))) do
                            if b.id == s.id and before[b.slot] ~= s.id and not b.busy then
                                r.slot, r.qty = b.slot, b.qty
                            end
                        end
                    end
                end
            end

            if r.container == C_INV and not r.busy and r.slot then
                local n = math.min(left, r.qty)
                if sellable then
                    if INV.DRY then
                        acts, left = acts + 1, left - n
                        log(string.format('%s sell %d x %s to an NPC (surplus)', bot:getName(), n, nameOf(s.id)))
                    else
                        local done, gil, why = sellRow(bot, r, n)
                        if (done or 0) > 0 then
                            acts, left = acts + 1, left - done
                            log(string.format('%s sold %d x %s to an NPC for %d gil (surplus)', bot:getName(), done, nameOf(s.id), gil or 0))
                        else
                            acts = acts + 1
                            refused(bot, s.id, true)
                            -- (review) a refused sale must not cost a bag slot: put a pulled item back
                            if pulledFrom then
                                BotMoveItem(bot:getID(), C_INV, r.slot, pulledFrom, n)
                            end

                            log(string.format('%s could not sell %s: %s', bot:getName(), nameOf(s.id), tostring(why)))
                            break
                        end
                    end
                elseif trashable then
                    -- (review 2026-12-01) only what can't be sold (NoSale / Ex) is trashed in town; an item with no
                    -- known price may just be missing from the price tables, so it waits
                    if INV.DRY then
                        acts, left = acts + 1, left - n
                        log(string.format('%s trash %d x %s (cannot be sold, no use)', bot:getName(), n, nameOf(s.id)))
                    else
                        local d = dropRow(bot, r, n)
                        if d > 0 then
                            acts, left = acts + 1, left - d
                            log(string.format('%s trashed %d x %s (cannot be sold, no use)', bot:getName(), d, nameOf(s.id)))
                        end
                    end
                end
            end
        end
    end
end

-- a real player is in its party
function INV.withPlayer(bot)
    local ok, members = pcall(function()
        return bot:getParty()
    end)

    for _, m in ipairs((ok and members) or {}) do
        local okI, mid = pcall(function()
            return m:getID()
        end)
        if okI and mid then
            local isBot = (type(BotIsBot) == 'function' and BotIsBot(mid)) or (mid >= 16000000 and mid < 16777216)
            if not isBot then
                return true
            end
        end
    end

    return false
end

-- in the field, below HARD_MIN: trash the lowest-value surplus that is not gear, cheapest first.
-- (2026-12-04, the user) A bot on its own keeps what sells: upstream's market errand (bots_hunt.lua, v0.4.11) takes a
-- full bag to town and back. With a real player in its party it never leaves, so cheap junk goes as before.
local function trashJunk(bot, target, forPlayer)
    if freeSlots(bot) >= target then
        return
    end

    local errand = okC and type(CRAFT) == 'table' and type(CRAFT.sellPlan) == 'function'
    local cheapGoes = not errand or forPlayer or INV.withPlayer(bot) -- (a trade: the player is right there)
    local freed = 0
    for _, s in ipairs(surplus(bot)) do
        if freeSlots(bot) + freed >= target then
            break
        end

        -- (review 6) only junk it knows: never gear, never Rare, never an unknown price.
        -- (Fable review) Only a whole bag stack that is all surplus (anything less frees no slot), judged by what the whole
        -- stack is worth (12 x 199 gil is not junk).
        -- (fuzz test: a quest's Rain Lily thrown away as cheap junk) never an item some quest names; it may still be sold
        if not s.gear and not s.rare and ((cheapGoes and s.worth > 0) or INV.unsellable(s)) and not (INV.QUEST_ITEMS and INV.QUEST_ITEMS[s.id]) then
            -- (2026-12-05 play test: a bag of one non-stacking junk item freed a single slot before a trade) every bag
            -- row of it that is still surplus, until there is room
            local gone = 0
            for _, r in ipairs(s.rows) do
                if freeSlots(bot) + freed >= target then
                    break
                end

                if
                    r.container == C_INV and
                    not r.busy and
                    gone + r.qty <= s.qty and
                    s.worth * r.qty <= INV.TRASH_MAX_WORTH
                then
                    gone = gone + r.qty
                    if INV.DRY then
                        freed = freed + 1
                        log(string.format('%s trash %d x %s (bag full in the field)', bot:getName(), r.qty, nameOf(s.id)))
                    else
                        local n = dropRow(bot, r, r.qty)
                        if n > 0 then
                            log(string.format('%s trashed %d x %s (bag full in the field)', bot:getName(), n, nameOf(s.id)))
                        end
                    end
                end
            end
        end
    end
end

function INV.tidy(bot, reason)
    local ok, err = pcall(function()
        merge(bot)
        gearToWardrobes(bot)
        learnScrolls(bot)
        stashToCase(bot)
        local town = inTown(bot)
        if reason == 'town' or ((reason == 'trade' or reason == 'lot') and town) then
            restockFromSafe(bot)
            stockToSafe(bot)
            sellSurplus(bot)
        end

        -- a trade: room for a full window (8 items + gil), from known cheap junk only; otherwise just enough to play on.
        -- Slots promised to pending lots don't count as free.
        local pending = INV.pendingLots[bot:getID()] or 0
        local fullWindow = reason == 'trade' and (tradeTrashAt[bot:getID()] or 0) + INV.TRADE_TRASH_GAP <= os.time()
        local need = (fullWindow and INV.TRADE_ROOM or INV.HARD_MIN) + pending
        if not town and freeSlots(bot) < need then
            if fullWindow then
                tradeTrashAt[bot:getID()] = os.time()
            end

            trashJunk(bot, need, reason == 'trade')
        end

        -- a trade still without a single usable slot: a player's gift is worth the least valuable thing it can give up
        if reason == 'trade' and freeSlots(bot) < 1 + pending then
            INV.makeRoomFor(bot, 1 + pending, math.huge, 'a trade')
        end
    end)

    if not ok then
        log(string.format('error: %s', tostring(err)))
    end

    return freeSlots(bot)
end

INV.inTown = inTown
INV.worth = worth

-- what it could give up for something better: items whose every bag stack is surplus (so dropping them frees whole
-- slots), not Rare, with a known worth (or known worthless: NoSale / Ex). Cheapest first:
-- { { id, qty, slots, cost }, ... } where cost = worth x qty
function INV.giveable(bot)
    local out = {}
    for _, s in ipairs(surplus(bot)) do
        local known = s.worth > 0 or s.nosale or s.ex
        -- a spare copy of a top-tier piece: valued like a high-value item, priced or not
        local okT, topSpare = pcall(function()
            return s.gear and type(xi.botsGearTopTier) == 'function' and xi.botsGearTopTier(s.id)
        end)
        topSpare = okT and topSpare
        local value = topSpare and math.max(s.worth, INV.TOP_SPARE_VALUE) or s.worth
        -- (2026-12-02) gear only with a price: unpriced gear (starting weapons, NoSale gear) is never given up, except a
        -- top-tier spare
        if (known or topSpare) and not s.rare and not s.needed and not (s.gear and s.worth <= 0 and not topSpare) then
            local qty, slots, busy, bagRows = 0, 0, false, {}
            for _, r in ipairs(s.rows) do
                if r.container == C_INV then
                    qty, slots = qty + r.qty, slots + 1
                    busy = busy or r.busy or r.linkshell
                    bagRows[#bagRows + 1] = r
                end
            end

            if slots > 0 and not busy and qty <= s.qty then
                out[#out + 1] = { id = s.id, qty = qty, slots = slots, cost = value * qty, rows = bagRows }
            end
        end
    end

    table.sort(out, function(a, b)
        return a.cost < b.cost
    end)

    return out
end

-- make `need` free bag slots for an incoming item worth `value` each (math.huge: a gear upgrade or a player's gift):
-- merge, sell in town, then trash what it can give up, cheapest first, and only what costs less than value / ROOM_MARGIN.
-- Returns true when `need` slots are free. In DRY (watch) it logs what it would give up and returns false.
function INV.makeRoomFor(bot, need, value, forName)
    if freeSlots(bot) >= need then
        return true
    end

    merge(bot)
    if inTown(bot) and freeSlots(bot) < need then
        sellSurplus(bot)
    end

    if freeSlots(bot) >= need then
        return true
    end

    -- (review) plan first: trash nothing unless what it may give up really makes the room
    local plan, slots = {}, 0
    for _, g in ipairs(INV.giveable(bot)) do
        if freeSlots(bot) + slots >= need then
            break
        end

        if value ~= math.huge and g.cost * INV.ROOM_MARGIN >= value then
            break -- (cheapest first: the rest cost more)
        end

        plan[#plan + 1] = g
        slots = slots + g.slots
    end

    if freeSlots(bot) + slots < need then
        return false
    end

    -- (2026-12-03 soak 3: a bot trashed all 59 slots of one junk item to make room for a ring) only the slots still
    -- needed go, the smallest stacks first; the plan above counted whole items, so it can only overshoot
    local dryFree = freeSlots(bot)
    for _, g in ipairs(plan) do
        if (INV.DRY and dryFree or freeSlots(bot)) >= need then
            break
        end

        local unit = g.cost / math.max(1, g.qty)
        table.sort(g.rows, function(a, b)
            return a.qty < b.qty
        end)

        local n = 0
        for _, r in ipairs(g.rows) do
            if (INV.DRY and dryFree or freeSlots(bot)) >= need then
                break
            end

            if INV.DRY then
                n, dryFree = n + r.qty, dryFree + 1
            else
                n = n + dropRow(bot, r, r.qty)
            end
        end

        if n > 0 then
            log(string.format('%s %s %d x %s (worth %d) to make room for %s', bot:getName(), INV.DRY and 'trash' or 'trashed', n, nameOf(g.id), math.floor(unit * n + 0.5), forName or 'an item'))
        end
    end

    return not INV.DRY and freeSlots(bot) >= need
end

-- take n of an item out of the Mog Safe into the bag (town): for the orb trip, a synth
function INV.fetch(bot, itemId, n)
    if type(BotMoveItem) ~= 'function' or INV.DRY then
        return 0
    end

    -- the Mog Case anywhere, the Mog Safe in town; BotMoveItem moves the stack in one slot per call
    local moved = 0
    for _, c in ipairs({ C_CASE, C_SAFE }) do
        if c == C_CASE or safeHere(bot) then
            for _, r in ipairs((rows(bot, c))) do
                if moved >= n then
                    return moved
                end

                if r.id == itemId and not r.busy then
                    local q = math.min(r.qty or 1, n - moved)
                    if not BotMoveItem(bot:getID(), c, r.slot, C_INV, q) then
                        break
                    end

                    moved = moved + q
                end
            end
        end
    end

    return moved
end

INV._surplus = surplus -- (tests)
return INV
