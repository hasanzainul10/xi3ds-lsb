-----------------------------------
-- Bot players: inventory management (handoff L10). Loads after bots_live.lua (modules/init.txt);
-- the routine is the library bots_inventory.lua.
-- Mode: bots_live.lua L.FEATURES.inventory ('off' / 'watch' / 'on'). Applies under every growth setting: a full bag
-- stops any bot from looting, trading or buying (B20).
--
-- Reading, selling and trashing use the game's own Lua API; stacking is upstream's bots_stack.lua. Moving between bags
-- needs the C++ of cpp-changes.md (C3 BotMoveItem); the trade step needs its hook (xi.bots.onTradeRequest). Without
-- them those steps are skipped.
--
--   watch : logs "[bots] inventory: would: <bot> sell 3 x Bat Wing (921) ..." and changes nothing
--   on    : merges stacks, moves kept gear to the wardrobes (only once bots_gear.lua sets GR.WARDROBES, see HANDOFF
--           L10 integration 1), stores material stock in the Mog Safe, sells surplus in town, trashes true junk in the
--           field only when the bag can't take loot. Every action is logged as "[bots] inventory: ...".
--
-- When it runs:
--   * town: before each gear check (bots.lua town life, job changes), at most once per TOWN_GAP per bot;
--   * field: roughly every five seconds, a bot outside town below INV.RESERVE free tidies ('loot': merge, gear to the
--     wardrobes, junk only below HARD_MIN), at most once per LOOT_GAP.
--   * trade: when a player offers it a trade (C1 addendum) and it has fewer than INV.TRADE_ROOM free, every time.
--     Town: put away and sell; field: trash known cheap junk (and, with no slot at all, its least valuable item). If it
--     is still short it tells the player why; a trade into a full bag then fails at OK with the game's own message.
-----------------------------------
local L = require('modules/custom/lua/bots_live')

-- (2026-12-02 test plan) the timing probe (bots_live.lua L.timed), or a plain pcall without it
local function timed(name, fn, ...)
    if type(L.timed) == 'function' then
        return L.timed(name, fn, ...)
    end

    return pcall(fn, ...)
end
if L.inventoryInstalled then
    return
end

L.FEATURES.inventory = L.FEATURES.inventory or 'on'

local okI, INV = pcall(require, 'modules/custom/lua/bots_inventory')
if not okI or type(INV) ~= 'table' or type(INV.tidy) ~= 'function' then
    L.log('inventory', 'modules/custom/lua/bots_inventory.lua not found: inventory management not installed')
    return
end

L.inventoryInstalled = true

local TOWN_GAP = 300
local LOOT_GAP = 60

-- (2026-12-15, the owner: mate inventory) asks the recruit kit (squad_recruit_kit.lua) about a squad mate's body: false
-- without the kit (a free bot player, or a server without squad recruits)
local function kitSays(bot, what)
    local R = rawget(xi, 'recruits')
    local K = type(R) == 'table' and rawget(R, 'kit') or nil
    if type(K) ~= 'table' or type(K[what]) ~= 'function' then
        return false
    end

    local ok, yes = pcall(K[what], bot)
    return ok and yes == true
end

-- what its craft uses: bots_craft.lua's own rule (materials of recipes near its craft level, its wanted() :606),
-- for a bots_craft.lua that doesn't export C.usesMaterial yet (HANDOFF L10 integration 2)
local okC, CRAFT = pcall(require, 'modules/custom/lua/bots_craft')
local okD, CDATA = pcall(require, 'modules/custom/lua/bots_craft_data')
if
    okC and
    type(CRAFT) == 'table' and
    type(CRAFT.usesMaterial) ~= 'function' and
    type(CRAFT.personality) == 'function' and
    okD and
    type(CDATA) == 'table' and
    type(CDATA.recipes) == 'table'
then
    local CRAFT_SKILL = { 49, 50, 51, 52, 53, 54, 55, 56 } -- (as bots_craft.lua: woodworking .. cooking)
    local cache = {} -- [botId] = { at, set }
    CRAFT.usesMaterial = function(bot, id)
        local key = bot:getID()
        local c = cache[key]
        if not c or os.time() - c.at > 60 then
            local set = {}
            local okP, p = pcall(CRAFT.personality, bot)
            local craft = okP and type(p) == 'table' and p.craft
            if craft and CRAFT_SKILL[craft] then
                local okS, real = pcall(function()
                    return bot:getCharSkillLevel(CRAFT_SKILL[craft])
                end)

                local lvl = math.floor(((okS and real) or 0) / 10)
                for _, r in ipairs(CDATA.recipes) do
                    if r[1] == craft and r[2] > lvl - 2 and r[2] <= lvl + 8 then
                        set[r[3]] = true
                        for _, ing in ipairs(r[4]) do
                            set[ing] = true
                        end
                    end
                end
            end

            c = { at = os.time(), set = set }
            cache[key] = c
        end

        return c.set[id] == true
    end
end

local last = {} -- ['town:botId'] / ['loot:botId'] = os.time()
local TOWN_SPREAD = 60

local function run(bot, reason, gap, spread)
    local mode = L.mode('inventory')
    if mode == 'off' then
        return
    end

    local key = string.format('%s:%d', reason, bot:getID())
    local now = os.time()
    -- (review 4) the tick's town tidies are spread out, so many bots in town don't all tidy in the same second: a bot
    -- first seen tidies within TOWN_SPREAD seconds, and each later one comes 0-25% after its gap
    if spread and last[key] == nil then
        last[key] = now - gap + math.random(0, TOWN_SPREAD)
    end

    if (last[key] or 0) + gap > now then
        return
    end

    last[key] = now + (spread and math.random(0, math.floor(gap / 4)) or 0)

    INV.DRY = mode ~= 'on'
    INV.SELL_GEAR = L.mode('keep') == 'on' -- (review) gear goes only under the every-job keep rule (L3)
    local ok, free = timed('tidy', INV.tidy, bot, reason)
    INV.DRY = false
    if ok and reason == 'town' and free < INV.RESERVE then
        L.log('inventory', string.format('%s: %d free after tidying (reserve %d)%s', bot:getName(), free, INV.RESERVE, mode ~= 'on' and ' [watch: nothing changed]' or ''))
    end
end

-- town: before the gear check (it buys into the room this makes)
local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')
if okG and type(GR) == 'table' and type(GR.check) == 'function' then
    L.extend(GR, 'check', 'inventory', function(check, bot, ...)
        pcall(run, bot, 'town', TOWN_GAP)
        return check(bot, ...)
    end)
else
    L.log('inventory', 'bots_gear.lua not found or changed: no town tidy')
end

-- a tidy before a bot lots (bots_live_loot.lua): only when this feature is 'on'; returns its free slots, or nil
xi.botsInventoryTidy = function(bot, reason)
    if L.mode('inventory') ~= 'on' then
        return nil
    end

    INV.DRY = false
    INV.SELL_GEAR = L.mode('keep') == 'on'
    local ok, free = timed('tidy', INV.tidy, bot, reason)
    return ok and free or nil
end

-- make room before a lot (bots_live_loot.lua): `need` free slots for an item worth `value` each (math.huge: a gear
-- upgrade). Only when this feature is 'on'; returns true/false, or nil when it is not 'on'.
xi.botsInventoryMakeRoom = function(bot, need, value, forName)
    if L.mode('inventory') ~= 'on' then
        return nil
    end

    INV.DRY = false
    INV.SELL_GEAR = L.mode('keep') == 'on'
    local ok, done = pcall(INV.makeRoomFor, bot, need, value, forName)
    return ok and done == true
end

-- (2026-12-04) one keep rule for every seller. Upstream's seller (bots_craft.lua sellPlan, v0.4.11) asks
-- xi.bots.keepAmount(bot, id, default) how many of an item a bot keeps; with this feature 'on' the answer is the larger
-- of its own (gear useful now, crystal and material reserves, one rod, a valuable item it likes) and ours
-- (INV.keepAmount: gear for every job it plays at any level, gifts, goals, supplies, scrolls it will learn). Neither
-- rule's items are sold. Off or watch: upstream's answer stands.
xi.bots = xi.bots or {}
xi.bots.keepAmount = function(bot, id, default)
    if L.mode('inventory') ~= 'on' then
        return default
    end

    INV.SELL_GEAR = L.mode('keep') == 'on'
    local ok, n = pcall(INV.keepAmount, bot, INV.itemRow(id))
    if not ok or type(n) ~= 'number' then
        return default
    end

    return math.max(n, tonumber(default) or 0)
end

-- (2026-12-04, the user) scrolls: a bot gets the scroll and visibly uses it in the field (learnScrolls, BotUseItem).
-- Upstream's seller learns a scroll silently at the market when xi.bots.scrollUse says 'learn', and sells one it says
-- nothing for. With this feature 'on' a scroll ours will use or keeps is 'later' (kept, never learned silently); one it
-- knows or no kept job learns is sold. With "Spells from scrolls" off upstream's answer stands (bots learn every
-- spell by level, so scrolls are only worth their price).
local upstreamScrollUse = xi.bots.scrollUse
if type(upstreamScrollUse) == 'function' then
    xi.bots.scrollUse = function(bot, itemId, ...)
        local scrollsOn = type(xi.bots.scrollsOn) ~= 'function' or xi.bots.scrollsOn(bot)
        if L.mode('inventory') ~= 'on' or not scrollsOn or type(INV.scrollUse) ~= 'function' then
            return upstreamScrollUse(bot, itemId, ...)
        end

        local ok, use = pcall(INV.scrollUse, bot, itemId)
        if ok and (use == 'now' or use == 'later') then
            return 'later'
        end

        return nil
    end
end

-- field: a bag getting full outside town (loot, rewards). A free-slot count per online bot roughly every five seconds
-- (no C++ scan): the tidy itself runs only below the reserve, at most once per LOOT_GAP per bot.
local UPKEEP = 300 -- (seconds between two upkeeps of one bot: dress, learn scrolls; the user: a catch-all every few minutes)
local SHOP_GAP = 300 -- (seconds between two gear checks of a party bot in town)
local lastShop = {}

local withPlayer = INV.withPlayer
local seenLevel, nextUpkeep = {}, {} -- [botId] = job * 100 + level last seen / os.time() of its next upkeep
-- (2026-12-02 session A2: a scroll won in the field waited for the next town visit or a full bag) a bot that just got a
-- spell scroll (bots_live_loot.lua's pool trace calls xi.botsLearnSoon) learns it as soon as it is out of combat
INV.learnQueue = INV.learnQueue or {} -- [botId] = timestamp when it got a scroll
xi.botsLearnSoon = function(bot)
    INV.learnQueue[bot:getID()] = GetSystemTime()
end

local function fieldBot(id, bot)
    -- (2026-12-02 field review: a bot in a party never runs upstream's gear check) a level or job change -
    -- a level up, a Level Sync on or off, a new job - may make gear and scrolls it carries usable: it dresses
    -- and learns soon; and every UPKEEP seconds (spread) the same, for anything else it got in the field
    -- (a casket, a quest reward, a craft)
    pcall(function()
        local now = os.time()
        local key = bot:getMainJob() * 100 + bot:getMainLvl()
        nextUpkeep[id] = nextUpkeep[id] or now + math.random(60, UPKEEP)
        if (seenLevel[id] and seenLevel[id] ~= key) or now >= nextUpkeep[id] then
            nextUpkeep[id] = now + UPKEEP
            if type(xi.botsDressSoon) == 'function' then
                pcall(xi.botsDressSoon, bot)
            end

            xi.botsLearnSoon(bot)
        end

        seenLevel[id] = key
    end)
    if bot:isEngaged() then
        return
    end

    -- (review 3) in town: the full tidy (a bot in a party never runs the town gear check it hangs on)
    if INV.inTown(bot) then
        run(bot, 'town', TOWN_GAP, true)
        -- (2026-12-02, the user: party bots shop in town too - also while they wait there after a death or a
        -- trip to change jobs) upstream's gear check runs only for bots on their own: a bot in a real
        -- player's party runs it here, at most every SHOP_GAP seconds (supplies first, then gear)
        -- (2026-12-03 review: watch must change nothing) the gear check with inventory on; with only the supplies
        -- features on (ammo, ninjatools), the supplies restock alone
        -- (2026-12-15, the owner: mate inventory) a squad mate's body at world levels 1 and 2 shops for nothing:
        -- its outfit, food, supplies and bag are the squad's (squad_recruit_kit.lua K.kitBag). With the "Supplies"
        -- perk off it still buys its ammunition and ninja tools (no ranged weapon, no scrolls)
        local mate = kitSays(bot, 'kitBag')
        if mate and kitSays(bot, 'buysSupplies') and (lastShop[id] or 0) + SHOP_GAP <= os.time() and
            type(L.restockSupplies) == 'function' and withPlayer(bot)
        then
            lastShop[id] = os.time()
            pcall(L.restockSupplies, bot, { noRanged = true })
        elseif not mate and withPlayer(bot) and (lastShop[id] or 0) + SHOP_GAP <= os.time() then
            if L.mode('inventory') == 'on' and okG and type(GR.check) == 'function' then
                lastShop[id] = os.time()
                if type(L.buyEssentials) == 'function' then
                    pcall(L.buyEssentials, bot)
                end

                pcall(GR.check, bot, true)
            elseif
                (L.mode('ammo') == 'on' or L.mode('ninjatools') == 'on' or L.mode('jobtools') == 'on') and
                type(L.restockSupplies) == 'function'
            then
                lastShop[id] = os.time()
                pcall(L.restockSupplies, bot)
            end
        end
    elseif bot:getFreeSlotsCount() < INV.RESERVE then
        run(bot, 'loot', LOOT_GAP)
    end
end

-- (2026-12-02 head-start test: 822 quest rewards lost to full bags) before upstream's head start and its away-time
-- catch-up (bots_growth.lua G.headStart / G.catchUp: quests and missions with rewards) a bot short of room tidies:
-- surplus sold, cheap junk thrown away, as at a town visit (the history it gets covers town visits too)
do
    local okGr, growth = pcall(require, 'modules/custom/lua/bots_growth')
    if okGr and type(growth) == 'table' then
        -- (2026-12-04 review) through L.extend, as every other part: a plain wrap here, followed by another L.extend on
        -- the same function, made a loop
        for _, fn in ipairs({ 'headStart', 'catchUp' }) do
            L.extend(growth, fn, 'inventory', function(nextFn, bot, ...)
                pcall(function()
                    if L.mode('inventory') ~= 'off' and bot:getFreeSlotsCount() < INV.RESERVE then
                        run(bot, 'town', 0)
                    end
                end)

                return nextFn(bot, ...)
            end)
        end
    end
end

if xi.bots and type(xi.bots.onTick) == 'function' then
    require('modules/custom/lua/bots_bag_upkeep').install(L, INV, fieldBot)
end

-- trade: a player offered it a trade (bots.cpp's hook in the gift open step, about 1.5 s after the request)
-- (installed whatever the mode at start: the mode is read at each request)
if xi.bots then
    local told = {} -- ['botId:player'] = os.time(): one explanation per 30 s
    local request = xi.bots.onTradeRequest
    xi.bots.onTradeRequest = function(bot, info, ...)
        pcall(function()
            local mode = L.mode('inventory')
            local pending = INV.pendingLots[bot:getID()] or 0 -- (slots promised to lots it may win)
            if mode == 'off' or bot:getFreeSlotsCount() - pending >= INV.TRADE_ROOM then
                return
            end

            INV.DRY = mode ~= 'on'
            INV.SELL_GEAR = L.mode('keep') == 'on'
            pcall(INV.tidy, bot, 'trade')
            INV.DRY = false

            local free = math.max(0, bot:getFreeSlotsCount() - pending) -- (in watch: the bag as it is)
            local from = type(info) == 'table' and info.from
            if
                free >= INV.TRADE_ROOM or
                type(from) ~= 'string' or
                type(BotTell) ~= 'function'
            then
                return
            end

            local key = string.format('%d:%s', bot:getID(), from)
            if (told[key] or 0) + 30 > os.time() then
                return
            end

            told[key] = os.time()

            local town = INV.inTown(bot)
            local text
            if free == 0 then
                text = town and 'sorry, my bags are full and I have nothing left I can sell' or 'sorry, my bags are full - I\'ll clear some room next time I\'m in town'
            else
                text = string.format('heads up, I only have room for %d thing%s right now (gil takes a slot too)', free, free == 1 and '' or 's')
            end

            -- (2026-12-18, Discord Tetsu "Squad Chat OFF Sends Tells After Trade") a squadmate's body sends no tell: its
            -- squad answers a trade in party chat (v2/items.lua)
            local v2 = rawget(xi, 'v2')
            local member = type(v2) == 'table' and v2.member or nil
            local okH, owner = false, nil
            if type(member) == 'table' and type(member.heldBy) == 'function' then
                okH, owner = pcall(member.heldBy, bot:getID())
            end

            local squadBody = okH and owner ~= nil

            -- (2026-12-04 review: watch changes nothing the player sees) the tell only when 'on'
            if mode == 'on' and not squadBody then
                BotTell(bot:getID(), from, text)
            end

            L.log('inventory', string.format('%s: trade from a player with %d free%s', bot:getName(), free, mode ~= 'on' and string.format(' [watch: WOULD tell: %s]', text) or ''))
        end)

        if type(request) == 'function' then
            return request(bot, info, ...)
        end
    end
end

-- gifts: what a player gives a bot is kept (a 'gifts' needs source; HANDOFF D3 gives gifts their own keep tier).
-- Saved in char vars, so it survives restarts: [BotGift]n = how many, [BotGift]i<k> / [BotGift]q<k> = item / quantity.
-- A gift is kept until the bot no longer holds it (used, given back, or a goal took it); at most GIFT_MAX entries.
local GIFT_MAX = 30
local function readGifts(bot)
    local out = {}
    local okN, n = pcall(function()
        return bot:getCharVar('[BotGift]n')
    end)

    for k = 1, (okN and tonumber(n)) or 0 do
        local ok, id, q = pcall(function()
            return bot:getCharVar(string.format('[BotGift]i%d', k)), bot:getCharVar(string.format('[BotGift]q%d', k))
        end)

        if ok and id and id > 0 then
            out[#out + 1] = { id = id, qty = q }
        end
    end

    return out
end

local function writeGifts(bot, list)
    pcall(function()
        for k = 1, GIFT_MAX do
            bot:setCharVar(string.format('[BotGift]i%d', k), 0)
            bot:setCharVar(string.format('[BotGift]q%d', k), 0)
        end

        for k, g in ipairs(list) do
            if k > GIFT_MAX then
                break
            end

            bot:setCharVar(string.format('[BotGift]i%d', k), g.id)
            bot:setCharVar(string.format('[BotGift]q%d', k), g.qty)
        end

        bot:setCharVar('[BotGift]n', math.min(#list, GIFT_MAX))
    end)
end

-- (2026-12-02 test: bots passed every Beastmen's Seal) seals and crests are a goal: bots_bcnm.lua trades them at Shami
-- for orbs (20-99 a time) and runs the battlefield, so each bot works toward a stack of each (BF.SEALS). A goal is the
-- first claim in lotting and is never given up. Only with upstream's battlefield module installed.
local SEAL_GOAL = 99
function INV.sealNeeds(bot)
    local ok, BF = pcall(require, 'modules/custom/lua/bots_bcnm')
    if not ok or type(BF) ~= 'table' or type(BF.SEALS) ~= 'table' then
        return {}
    end

    local out = {}
    for _, id in ipairs(BF.SEALS) do
        out[id] = SEAL_GOAL
    end

    return out
end

INV.addNeeds('seals', INV.sealNeeds)

INV.addNeeds('gifts', function(bot)
    local set, live = {}, {}
    local changed = false
    for _, g in ipairs(readGifts(bot)) do
        local okC, held = pcall(function()
            return bot:getItemCount(g.id)
        end)

        local keep = math.min(g.qty, (okC and tonumber(held)) or 0)
        if keep > 0 then
            set[g.id] = (set[g.id] or 0) + keep
            live[#live + 1] = { id = g.id, qty = keep }
        end

        changed = changed or keep ~= g.qty
    end

    if changed then
        writeGifts(bot, live)
    end

    return set
end)

if xi.bots then
    -- a gift is kept like a goal: never sold or given up while it holds it (also a drop the player gave it: loot)
    function INV.recordGift(bot, items, from)
        local list = readGifts(bot)
        for _, it in ipairs(items) do
            list[#list + 1] = { id = it.id, qty = it.qty or 1 }
        end

        while #list > GIFT_MAX do
            table.remove(list, 1) -- (the oldest go first)
        end

        writeGifts(bot, list)
        INV.needsChanged = true
        L.log('inventory', string.format('%s keeps %d gift(s) from %s', bot:getName(), #items, tostring(from)))
        -- (2026-12-02 session A2) a gift of gear: worn soon if better; a scroll: learned soon
        if type(xi.botsDressSoon) == 'function' then
            pcall(xi.botsDressSoon, bot)
        end

        if type(xi.botsLearnSoon) == 'function' then
            pcall(xi.botsLearnSoon, bot)
        end
    end

    local gift = xi.bots.onGift
    xi.bots.onGift = function(bot, info, ...)
        pcall(function()
            -- (2026-12-04 review: watch writes nothing) gifts are recorded with the feature 'on'
            if
                L.mode('inventory') ~= 'on' or
                type(info) ~= 'table' or
                type(info.items) ~= 'table' or
                #info.items == 0
            then
                return
            end

            INV.recordGift(bot, info.items, info.from)
            if type(INV.tradeTrashAt) == 'table' then
                INV.tradeTrashAt[bot:getID()] = nil -- (a real trade: the next one may clear a full window again)
            end
        end)

        if type(gift) == 'function' then
            return gift(bot, info, ...)
        end
    end
end

xi.botsInventory = INV
