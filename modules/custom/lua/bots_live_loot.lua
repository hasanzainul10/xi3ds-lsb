-----------------------------------
-- Bot players: lotting (handoff C2's Lua policy). Loads after bots_live.lua (modules/init.txt).
-- Mode: bots_live.lua L.FEATURES.loot ('off' / 'watch' / 'on'). Any growth setting.
-- Reads the pool through the game's own Lua object (bot:getTreasurePool(): getItems / getMembers / getType). Lotting
-- and passing need the two C++ bindings of cpp-changes.md C2 (BotLot, BotPass); without them it does nothing and the
-- server keeps today's rule (bots pass everything when a real player is there).
--
-- Today: bots never lot. With a real player in the pool they pass at once; in a bot-only pool nobody acts, so items
-- wait 5 minutes and are lost if the party breaks up first (B22).
-- The launcher's "Bots pass all loot" switch wins: with it on (its default) bots pass everything, as today, and this
-- module does nothing. These rules apply only while that switch is off (today: nobody acts, the timer decides).
-- With 'on':
--   * a real player decides first. Bots never lot while a real player in the pool hasn't answered an item (a player
--     who passed can't lot again), so a bot's lot can never beat a player's. When a player lots, the bots pass (on
--     the next tick, about a second later), so the item goes to the player;
--   * a bot decides an item when the pool is bots only or every real player has passed it. The bot with the best
--     claim lots, and only after that lot is accepted do the other bots pass;
--   * (2026-12-02, the user: like players, bots seek the gear they need and let the rest go) a bot lots only on a WANT:
--     a true upgrade for its current job or a favorite, at any level (L.upgradeFor), a spell scroll its jobs learn now
--     or later, or a drop the player gave it. Everything else (sale value, crystals, seals, spares, gear for other
--     jobs) it leaves alone: no lot and no pass, so the server hands it to a random member who hasn't passed, on the
--     timer or when a full pool pushes it out. Bots-only parties too. Claims come from sources (L.addLootClaim, highest
--     rank first); only those marked want lot, the others value items for making room and the guard;
--   * with a player in the pool, a bot says once in party chat that it wants a drop (bots_live_jobtalk.lua): "go
--     ahead" (or its name, or "all need lot") makes it lot at once, "no" keeps it out, a player's lot wins, and an
--     unanswered want gets a countdown ("lotting in 15s unless you want it") near the item's end, or when a full pool
--     threatens it while the party fights. Each bot keeps KEEP_FREE slots out of the random draw. See "wants the
--     player sees" below for reactions and memory.
--
-- Never lose a won item (the server deletes an item whose winner has a full bag, treasure_pool.cpp ~505-518):
--   * a lot it may still win (its lot is the highest) holds a slot: "room" = free slots - such pending lots;
--   * a goal item or upgrade still open in the pool holds a slot for its best claimant, so trash drops can't take it;
--   * a bot lots on a goal item or upgrade with room >= 1 + SAFETY, on anything else with room >= 1 + SPARE + SAFETY
--     (SAFETY: free slots kept for the unexpected, e.g. a trade in the same second; all in Lua, decided 2026-12-01);
--   * without that room it makes room first (L10, inventory 'on'), and only if the whole plan works: merge, sell in
--     town, then trash what it can give up, cheapest first, only items worth less than half the drop (anything it may
--     give up for a goal item or upgrade). Never gear it uses, needed items, seals, capped items, its craft's
--     materials, Rare items or anything with an unknown price. If it can't, it waits until the item's last call
--     (URGENT seconds left): a bot that wants it and has a free slot then stays in and the timer gives it to one of
--     them (the server checks the slot at that moment);
--   * every second, while it holds lots, a guard checks that its free slots still cover them: it makes room, or else
--     gives up (passes) its least valuable lot so the item goes to someone else instead of being deleted;
--   * exposure: the server hands an item nobody lotted to a random member with room who hasn't passed it (its timer,
--     or an 11th drop pushing the oldest out). A bot never leaves more items open than it has unpromised slots; if it
--     does, it passes the open items worth least to it. A bot with no free slot can't be handed anything and never
--     passes for this. While a player is deciding and the pool is nearly full, the items next in line to be pushed
--     out (the oldest few, T.BURST) get their last call, as in their last seconds (!botloot timeout).
--   * zone pools (Dynamis): bots don't lot yet; with a real player in the pool they pass everything at once.
-- 'watch' keeps today's rule and logs what it would decide in bot-only pools.
-- Logs: "[bots-live] loot: ..." (decisions), "[bots] inventory: ... trashed ... to make room for ..." and bots.cpp's
-- "[bots-loot] <Bot> lots on item N (pool slot S)".
-----------------------------------
require('modules/custom/v2/member') -- (Squadmates V2 step 3) xi.v2.member: control and perks
local L = require('modules/custom/lua/bots_live')

-- (2026-12-02 test plan) the timing probe (bots_live.lua L.timed), or a plain pcall without it
local function timed(name, fn, ...)
    if type(L.timed) == 'function' then
        return L.timed(name, fn, ...)
    end

    return pcall(fn, ...)
end
if L.lootInstalled then
    return
end

L.FEATURES.loot = L.FEATURES.loot or 'on'
L.lootInstalled = true

-- tuning (read at each decision, so a server admin or a test can change it):
--   URGENT: seconds left when an item gets its last call (a bot that wants it and has a free slot stays in for the timer)
--   SPARE : slots a bot keeps beyond a non-upgrade lot, for an upgrade on the next kill
--   SAFETY: free slots beyond every lot it may win, for the unexpected (2-5)
--   LIFE  : seconds an item stays in a pool (treasure_pool.cpp treasure_livetime)
--   BURST : drops one kill can add to a pool (a pool of 10 - BURST + 1 items or more: that many of its oldest are at
--           risk of being pushed out; 4: from 7 items, 2026-12-02, the user)
--   KEEP_FREE : free slots a bot keeps out of the random draw (lots it may win and slots held for wants come on top):
--               with fewer it passes the open items it doesn't want, cheapest first, so an upgrade it wins has room
--   WARN, URGENT_MIN : an unanswered want: the bot says "I'll lot in WARN s" and lots then (at least URGENT_MIN s
--               before the item's end); THREAT_AGE: seconds an item sits before a full pool counts as a threat to it;
--   FIGHT_GAP : seconds after the last engaged member that the party still counts as fighting (more drops coming)
L.LOOT = L.LOOT or {}
-- SHARE_AGE: seconds a bots-only pool's unclaimed drop waits (any want decided first) before the bots share it out
--            (2026-12-03 soak log review: 15 -> 5; wants are decided in the same tick, and a party that zones out after
--            its last kill took the waiting drops with it, 0.4-1.4% of pool items)
-- SCAN_EVERY: seconds between reads of an empty pool (2026-12-03 soak 3, the user: spread the scan over 3 s). A pool
--             with items is read every second, so a new drop is noticed within SCAN_EVERY s and then handled at once
for k, v in pairs({ URGENT = 20, SPARE = 1, SAFETY = 2, LIFE = 300, BURST = 4, KEEP_FREE = 3, WARN = 15, URGENT_MIN = 5,
    THREAT_AGE = 30, FIGHT_GAP = 20, SHARE_AGE = 5, SCAN_EVERY = 3 }) do
    if L.LOOT[k] == nil then
        L.LOOT[k] = v
    end
end
local T = L.LOOT

-- ---- the player's own choices: !botloot (saved on the player's character) -------------------------------------------
--   !botloot lot | pass   lot: by these rules (default; an unanswered want gets a countdown, then the bot lots); pass:
--                         bots pass everything (the old rule)
-- ---- a drop the player gives to a bot (2026-12-02, the user: "Celesdeaulois lot on the empress hairpin") ---------
-- bots_live_jobtalk.lua finds the item in the pool, asks the player, and on "yes" calls L.directLoot. That bot lots
-- on it at once (making room if it must), every other bot passes, and it doesn't wait for the player: the player gave
-- it away. If the player lots on it after all, that completes the set and the higher roll wins (as a late lot).
L.lootDirect = L.lootDirect or {} -- ['slot:itemId:timestamp'] = { bots = { [botId] = held }, from, at, id }
-- (2026-12-02, the user: "yotri and grunug lot", "all need lot") several bots may be given the same drop: each of them
-- lots and they roll for it, every other bot passes
function L.directLoot(slot, itemId, ts, botId, from)
    local now = os.time()
    for k, d in pairs(L.lootDirect) do
        if now - d.at > T.LIFE + 60 then
            L.lootDirect[k] = nil
        end
    end

    -- (how many it held, so the tick sees when it won it: a drop the player gave it is kept like a gift)
    local held = 0
    pcall(function()
        held = GetPlayerByID(botId):getItemCount(itemId)
    end)
    local key = string.format('%d:%d:%d', slot, itemId, ts)
    local d = L.lootDirect[key] or { bots = {}, id = itemId }
    d.from, d.at = tostring(from), now
    d.bots[botId] = d.bots[botId] or held
    L.lootDirect[key] = d
end

-- (2026-12-02, the user: kept "similar to a gift") a directed drop it won: recorded as a gift from that player
local function directedWon()
    local INV = xi.botsInventory
    for k, d in pairs(L.lootDirect) do
        for botId, held in pairs(d.bots or {}) do
            local okB, bot = pcall(GetPlayerByID, botId)
            local okC, n = pcall(function()
                return bot:getItemCount(d.id)
            end)
            if okB and bot and okC and (tonumber(n) or 0) > held then
                if INV and type(INV.recordGift) == 'function' then
                    pcall(INV.recordGift, bot, { { id = d.id, qty = 1 } }, d.from)
                end

                L.lootDirect[k] = nil
                break
            end
        end
    end
end

-- (2026-12-04, the user) one setting for bots passing, two choices: pass (bots pass every drop at once, bots.cpp) or
-- lot (these rules). The launcher's "Bots pass all loot" sets it at every server start (bots_life.lua BOTS_PASS_LOOT,
-- which bots.cpp reads every tick); !botloot lot | pass changes it until the next start. An unanswered want always
-- gets its countdown, then the bot lots (returned as timeout 'lot', what the rules below read).
function L.lootSettings()
    return L.launcherPassesLoot() and 'pass' or 'lot', 'lot'
end


local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')

local function itemIsGear(id)
    local ok, yes = pcall(function()
        local item = GetReadOnlyItem(id)
        return item:isType(xi.itemType.ARMOR) or item:isType(xi.itemType.WEAPON)
    end)

    return ok and yes
end

local function itemIsRare(id)
    local ok, f = pcall(function()
        return GetReadOnlyItem(id):getFlag()
    end)

    return ok and bit.band(tonumber(f) or 0, xi.itemFlag.RARE) ~= 0
end

local function itemIsEx(id)
    local ok, f = pcall(function()
        return GetReadOnlyItem(id):getFlag()
    end)

    return ok and bit.band(tonumber(f) or 0, xi.itemFlag.EXCLUSIVE) ~= 0
end

local function itemName(id)
    local ok, n = pcall(function()
        return GetReadOnlyItem(id):getName()
    end)

    return string.format('%s (%d)', ok and n or '?', id)
end

local function isBot(id)
    if type(BotIsBot) == 'function' then
        local ok, yes = pcall(BotIsBot, id)
        if ok then
            return yes == true
        end
    end

    return id >= 16000000 and id < 16777216 -- (bots.cpp: bot characters use 16000000-16777215)
end

local function inv()
    local INV = xi.botsInventory
    return type(INV) == 'table' and INV or nil
end

-- sale value of one item (bots_inventory's scale); 0 = unknown or worthless
local function worthOf(id)
    local INV = inv()
    if INV and type(INV.worth) == 'function' then
        local ok, w = pcall(INV.worth, id)
        if ok and type(w) == 'number' then
            return w
        end
    end

    return 0
end

local function owns(bot, id)
    local ok, yes = pcall(function()
        return bot:hasItem(id) -- (any container)
    end)

    return ok and yes == true
end

-- ---- claims: sources ranked; the best one a bot has decides its claim -----------------------------------------------
-- L.addLootClaim(name, rank, fn): fn(bot, item) returns a value (math.huge: priceless) when the bot wants it, else nil.
-- item = { id, gear, rare, worth }. Same name replaces.
-- (2026-12-02, the user: bots seek the gear they need and let the rest go, as players do) want = true: a claim a bot
-- lots for (a true upgrade, a spell it learns); every other claim only values an item (what it gives up for room, the
-- guard's order): the bots do nothing on those items, and the server hands them out at random on the timer or when a
-- full pool pushes them out (passing would hand them all to the player).
L.lootClaims = L.lootClaims or {}
function L.addLootClaim(name, rank, fn, want)
    for i, c in ipairs(L.lootClaims) do
        if c.name == name then
            table.remove(L.lootClaims, i)
            break
        end
    end

    L.lootClaimSeq = (L.lootClaimSeq or 0) + 1
    L.lootClaims[#L.lootClaims + 1] = { name = name, rank = rank, fn = fn, seq = L.lootClaimSeq, want = want == true }
    -- (loot survey: 'use' and 'value' shared rank 1 and 'value' came first, so 'use' never won) by rank, then in the
    -- order they were added
    table.sort(L.lootClaims, function(a, b)
        if a.rank ~= b.rank then
            return a.rank > b.rank
        end

        return a.seq < b.seq
    end)
end

-- 3: its goals need it (INV.addNeeds) and it holds fewer than they need
L.addLootClaim('goal', 3, function(bot, item)
    local INV = inv()
    if INV and type(INV.needOf) == 'function' then
        local need = INV.needOf(bot, item.id)
        if need > 0 then
            local ok, held = pcall(function()
                return bot:getItemCount(item.id)
            end)

            if (ok and tonumber(held) or 0) < need then
                return math.huge
            end
        end
    end
end)

-- 2: gear it would keep and doesn't own yet (a copy it owns is no upgrade)
-- (D1) With the keep rule's gear claim (bots_live_keep.lua L.gearClaim): which of its jobs wants it and how much.
-- Bots with an upgrade claim are ordered by that: the job it is on now (3), then its focus (2), then another favorite
-- (1), then players' set weight (3 core / 2 likely). So a paladin in your party wins a shield over a mage who keeps
-- paladin as a third favorite. Priceless (anything it may give up makes room) only for its current job or focus; for
-- another favorite it is worth UPGRADE_VALUE (or its sale value, if more) when making room.
L.LOOT.UPGRADE_VALUE = L.LOOT.UPGRADE_VALUE or 3000
L.addLootClaim('upgrade', 2, function(bot, item)
    if not item.gear then
        return nil
    end

    -- (2026-12-02) a TRUE upgrade (bots_live_keep.lua L.upgradeFor): better than what it owns for that slot, for its
    -- current job or a favorite, at any level gap (a second ring or earring counts)
    if type(L.upgradeFor) == 'function' then
        local ok, u = pcall(L.upgradeFor, bot, item.id)
        if not ok or not u then
            return nil
        end

        -- (D1) the job it is on, then its focus, then another favorite; wearable now before later; then the gain
        local value = (u.rank >= 2 and u.now) and math.huge or math.max(T.UPGRADE_VALUE, item.worth * 2)
        return value, u.rank * 10 + (u.now and 5 or 0) + math.min(4, u.rel * 4), u
    end

    if owns(bot, item.id) then
        return nil
    end

    if type(L.gearClaim) == 'function' then
        local ok, g = pcall(L.gearClaim, bot, item.id)
        if not ok or not g then
            return nil
        end

        local value = (g.rank >= 2) and math.huge or math.max(T.UPGRADE_VALUE, item.worth * 2)
        return value, g.rank * 10 + g.weight
    end

    if okG and type(GR) == 'table' and type(GR.useful) == 'function' then
        local ok, useful = pcall(GR.useful, bot, item.id)
        if ok and useful then
            return math.huge, 0
        end
    end
end, true)

-- 1: a sale value it can get rid of later (gear only while the keep rule lets it sell gear); (loot survey) not for
-- near-worthless junk: at least MIN_VALUE gil
L.LOOT.MIN_VALUE = L.LOOT.MIN_VALUE or 10
L.addLootClaim('value', 1, function(bot, item)
    if item.worth >= T.MIN_VALUE and (not item.gear or L.mode('keep') == 'on') then
        return item.worth
    end
end)

-- 1: a quest/mission/relic-style item (Rare/Ex/NoSale, named by some script: INV.QUEST_ITEMS) it doesn't hold yet. It
-- has no sale value, so it would otherwise get no claim and, in a bots-only pool, be lost. Valued like a
-- QUEST_VALUE-gil item for making room.
L.LOOT.QUEST_VALUE = L.LOOT.QUEST_VALUE or 1000
-- (2026-12-02) 2: a spell scroll its jobs learn: one it can learn now beats any sale, one for a favorite job later is
-- worth UPGRADE_VALUE; one it knows, or no job of its plans learns, is only its sale value
L.addLootClaim('spell', 2, function(bot, item)
    local INV = inv()
    if not (INV and type(INV.scrollUse) == 'function') or owns(bot, item.id) then
        return nil
    end

    -- (2026-12-02, the user: a spell for later is wanted too, and saved until it is high enough)
    local ok, use = pcall(INV.scrollUse, bot, item.id)
    if ok and use == 'now' then
        return math.huge, 5, { spell = true, now = true }
    elseif ok and use == 'later' then
        return math.max(T.UPGRADE_VALUE, item.worth * 2), 1, { spell = true, now = false }
    end
end, true)

-- (2026-12-02) 1: a consumable it has none of (its working stock, bots_inventory.lua INV.stockOf), or a material its
-- craft uses: worth a little more than its sale value
L.LOOT.USE_VALUE = L.LOOT.USE_VALUE or 300
-- (2026-12-02, the user) 1.8: future use - gear no kept job of this bot claims (the upgrade claim comes first) but it
-- would keep: top tier (any bot with room; unsellable Rare/Ex gear too), else gear for a job it has levelled, a players'
-- set piece or the best of its level bracket while its storage has room. Bots that levelled a job that wears it first.
L.addLootClaim('future', 1.8, function(bot, item)
    if not item.gear or owns(bot, item.id) or type(L.futureClaim) ~= 'function' then
        return nil
    end

    local ok, f = pcall(L.futureClaim, bot, item.id)
    if ok and f then
        -- (a top-tier piece is worth giving up a top-tier spare for: 20000 > 2 x its 5000)
        return f.top and math.max(20000, item.worth * 2) or math.max(1000, item.worth * 2), f.sub
    end
end)

-- (loot survey) rank 1.5: above a plain sale value; a consumable only if its working stock would keep it (no ethers
-- for a warrior, no caster food for a melee job)
L.addLootClaim('use', 1.5, function(bot, item)
    local INV = inv()
    if not INV or item.gear then
        return nil
    end

    if type(INV.wouldStock) == 'function' and not owns(bot, item.id) then
        local okW, yes = pcall(INV.wouldStock, bot, item.id)
        if okW and yes then
            return math.max(T.USE_VALUE, item.worth * 2)
        end
    end

    local okR, CRAFT = pcall(require, 'modules/custom/lua/bots_craft')
    if okR and type(CRAFT) == 'table' and type(CRAFT.usesMaterial) == 'function' then
        local okU, uses = pcall(CRAFT.usesMaterial, bot, item.id)
        if okU and uses then
            return math.max(T.USE_VALUE, item.worth * 2)
        end
    end
end)

-- (loot survey: Rare/Ex quest items worth 1-5 gil lost every claim once 'value' needed 10 gil) any quest item it
-- doesn't hold, whatever its price
L.addLootClaim('quest', 1, function(bot, item)
    local INV = inv()
    if
        not item.gear and
        INV and
        type(INV.QUEST_ITEMS) == 'table' and
        INV.QUEST_ITEMS[item.id] and
        not owns(bot, item.id)
    then
        return math.max(T.QUEST_VALUE, item.worth)
    end
end)

-- rank, value, name of the bot's best claim on an item (0 = it doesn't want it)
local function claimOf(bot, item)
    if item.rare and owns(bot, item.id) then
        return 0, 0, 'rare held' -- (the server refuses a second copy)
    end

    for _, c in ipairs(L.lootClaims) do
        local ok, value, sub = pcall(c.fn, bot, item)
        if ok and value then
            return c.rank, value, c.name, tonumber(sub) or 0
        end
    end

    return 0, 0, nil, 0
end

-- its best WANT claim (a true upgrade, a spell it learns): rank, value, name, sub, info; rank 0 = it lets the item go
local function wantOf(bot, item)
    if item.rare and owns(bot, item.id) then
        return 0, 0, nil, 0
    end

    for _, c in ipairs(L.lootClaims) do
        if c.want then
            local ok, value, sub, info = pcall(c.fn, bot, item)
            if ok and value then
                return c.rank, value, c.name, tonumber(sub) or 0, type(info) == 'table' and info or nil
            end
        end
    end

    return 0, 0, nil, 0
end

L._wantOf = wantOf -- (tests)

local watched, watchedCount = {}, 0 -- log each decision once
local function once(key)
    if watched[key] then
        return false
    end

    if watchedCount > 5000 then
        watched, watchedCount = {}, 0
    end

    watched[key], watchedCount = true, watchedCount + 1
    return true
end

-- ---- the pool, read through the game's Lua object --------------------------------------------------------------------
-- { key, type, players, bots = { [id] = { id, bot, free, pending = {}, reserved } },
--   items = { { slot, id, rare, gear, worth, leftSec, acted = { [memberId] = lot }, playersLotted, playersPending,
--   highLot, highId } } }
local function readPool(bot, cover)
    -- (2026-12-03 soak 3) the methods called directly, not through a new closure each: the scan runs for hundreds of
    -- bots a second, and the closures were garbage for the collector
    local okP, pool = pcall(bot.getTreasurePool, bot)
    if not okP or not pool then
        return nil
    end

    local okI, items = pcall(pool.getItems, pool)

    -- (2026-12-03 overnight soak: the loot tick took 16 ms a second at 650 bots) most pools are empty: nothing more to
    -- read then (every caller wants the items; the members of an empty pool are not used)
    local any = false
    for _, it in ipairs((okI and type(items) == 'table') and items or {}) do
        if it.id and it.id ~= 0 then
            any = true
            break
        end
    end

    if not any then
        if not okI or type(items) ~= 'table' then
            return nil
        end

        -- (2026-12-03 soak 3: the scan read 548 pools a second, about 200 of them distinct) cover: the ids of this
        -- pool's members, so the tick reads a shared empty pool once, not once per bot in it
        local view = { type = 0, players = 0, bots = {}, items = {}, key = math.huge, members = {} }
        if cover then
            local okM, members = pcall(pool.getMembers, pool)
            view.cover = {}
            for _, m in ipairs((okM and type(members) == 'table') and members or {}) do
                local okId, mid = pcall(m.getID, m)
                if okId and mid then
                    view.cover[#view.cover + 1] = mid
                end
            end
        end

        return view
    end

    local okM, members = pcall(function()
        return pool:getMembers()
    end)

    local okT, ptype = pcall(function()
        return pool:getType()
    end)

    if not okM or not okI or type(members) ~= 'table' or type(items) ~= 'table' then
        return nil
    end

    local view = { type = okT and tonumber(ptype) or 0, players = 0, bots = {}, items = {}, key = math.huge, members = members }
    for _, m in ipairs(members) do
        local okId, id = pcall(function()
            return m:getID()
        end)

        if okId and id then
            view.key = math.min(view.key, id)
            -- (Squadmates V2 step 3) asked as the perk "takes no share of gil and drops" (design 3.3)
            if xi.v2 and xi.v2.member and xi.v2.member.perk(id, 'noShare') then
                -- (2026-12-10, recruits stage 3) a recruit takes no loot: it is neither one of the bots that may want a
                -- drop nor a player they wait for. squad_recruits.lua passes everything for it.
                view.recruits = (view.recruits or 0) + 1
            elseif isBot(id) then
                local okF, free = pcall(function()
                    return m:getFreeSlotsCount()
                end)

                view.bots[id] = { id = id, bot = m, free = okF and free or 0, pending = {}, reserved = 0 }
            else
                view.players = view.players + 1
                view.player = view.player or m
            end
        end
    end

    local now = os.time()
    for _, it in ipairs(items) do
        if it.id and it.id ~= 0 then
            local row = { slot = it.slotId, id = it.id, ts = it.timestamp or 0, acted = {}, playersLotted = 0, playersActed = 0, highLot = 0, highId = 0 }
            local age = (it.timestamp and it.timestamp > 0) and (now - it.timestamp) or 0
            row.leftSec = T.LIFE - age
            for _, lt in ipairs(it.lotters or {}) do
                local okL, mid = pcall(function()
                    return lt.member:getID()
                end)

                if okL and mid then
                    local lot = tonumber(lt.lot) or 0
                    row.acted[mid] = lot
                    if lot > row.highLot then
                        row.highLot, row.highId = lot, mid
                    end

                    if not isBot(mid) then
                        row.playersActed = row.playersActed + 1
                        if lot > 0 then
                            row.playersLotted = row.playersLotted + 1
                        end
                    end
                end
            end

            row.playersPending = view.players - row.playersActed
            local d = L.lootDirect[string.format('%d:%d:%d', row.slot, row.id, row.ts)]
            if d then
                for botId in pairs(d.bots or {}) do
                    if view.bots[botId] then
                        row.directedSet = row.directedSet or {}
                        row.directedSet[botId] = true
                        row.directed, row.directedBy = row.directed or botId, d.from
                    end
                end
            end
            row.rare, row.ex, row.gear, row.worth = itemIsRare(it.id), itemIsEx(it.id), itemIsGear(it.id), worthOf(it.id)
            view.items[#view.items + 1] = row

            local b = row.highLot > 0 and view.bots[row.highId]
            if b then
                b.pending[#b.pending + 1] = row
            end
        end
    end

    return view
end

local function refreshFree(b)
    local ok, free = pcall(function()
        return b.bot:getFreeSlotsCount()
    end)

    if ok and free then
        b.free = free
    end
end

local function makeRoom(b, need, value, it)
    if type(xi.botsInventoryMakeRoom) ~= 'function' then
        return false
    end

    local done = xi.botsInventoryMakeRoom(b.bot, need, value, itemName(it.id))
    refreshFree(b)
    return done == true
end

local function publishPending(view)
    local INV = inv()
    if INV and type(INV.pendingLots) == 'table' then
        for id, b in pairs(view.bots) do
            INV.pendingLots[id] = #b.pending + b.reserved -- (held slots too: a trade must not take them)
        end
    end
end

-- what a pending lot is worth to the bot holding it (goal item or upgrade: math.huge)
local function valueTo(b, it)
    it.valueFor = it.valueFor or {}
    if it.valueFor[b.id] == nil then
        local _, v = claimOf(b.bot, it)
        it.valueFor[b.id] = v
    end

    return it.valueFor[b.id]
end

-- the guard: a bot's free slots must cover every lot it may still win (and the safety margin, if room can be made)
local function guard(view)
    for _, b in pairs(view.bots) do
        if #b.pending > 0 and #b.pending + T.SAFETY > b.free then
            -- the least valuable lot first: making room is measured against it, and it is the one given up if needed
            table.sort(b.pending, function(x, y)
                return valueTo(b, x) < valueTo(b, y)
            end)

            makeRoom(b, #b.pending + T.SAFETY, valueTo(b, b.pending[1]), b.pending[1])

            while #b.pending > b.free and #b.pending > 0 do
                local it = table.remove(b.pending, 1)
                BotPass(b.id, it.slot)
                L.log('loot', string.format('%s gives up its lot on %s: no room to receive it', b.bot:getName(), itemName(it.id)))
            end
        end
    end
end

-- the bots other than `except` that haven't passed `it` and have a free slot to spare beyond the lots they hold. The
-- bag is read now, not from the start of the tick: an item handed out meanwhile (a pass completing another item) may
-- have taken the slot (2026-12-02 loot fuzz)
local function roomyOthers(view, it, except)
    local n = 0
    for id, b in pairs(view.bots) do
        local okF, freeNow = pcall(function()
            return b.bot:getFreeSlotsCount()
        end)
        freeNow = math.min(b.free, (okF and tonumber(freeNow)) or b.free)
        if id ~= except and it.acted[id] ~= 0 and freeNow - #b.pending >= 1 then
            n = n + 1
        end
    end

    return n
end

local function decideItem(view, it, mode, cands)
    local why = (view.players == 0 and 'bots only') or 'every player passed'
    local final = it.leftSec <= T.URGENT
    if it.lastCall then
        why = 'the player did not lot (timeout: lot)'
    end

    if it.directed then
        why = string.format('%s gave it to this bot', it.directedBy)
    end

    -- (2026-12-02, the user: "yotri and grunug lot", "all need lot") a drop the player gave to several bots: each of them
    -- lots (making room once if it must) and they roll; every other bot passes
    if mode == 'on' and it.directedSet and #cands > 0 and cands[1].name == 'given' then
        for _, c in ipairs(cands) do
            local b = c.b
            local need = 1 + T.SAFETY
            local fits = (b.free - #b.pending - b.reserved) >= need
            if not fits and once(string.format('make:%d:%d:%d:%d:%d', view.key, it.slot, it.id, it.ts, b.id)) then
                fits = makeRoom(b, b.free + (need - (b.free - #b.pending - b.reserved)), math.huge, it) and (b.free - #b.pending - b.reserved) >= need
            end

            if fits and BotLot(b.id, it.slot) then
                it.acted[b.id] = 1
                b.pending[#b.pending + 1] = it
                L.log('loot', string.format('%s lots on %s (%s, given claim)', b.bot:getName(), itemName(it.id), why))
            end
        end

        for id in pairs(view.bots) do
            if it.acted[id] == nil and not it.directedSet[id] then
                BotPass(id, it.slot)
                it.acted[id] = 0
            end
        end

        return
    end

    -- (2026-12-05 play test, the user: with no preference from the player, everyone interested rolls, as among players)
    -- a drop a real player passed or left unanswered: every bot that wants it lots and they roll; the other bots pass.
    -- A bot without room makes room once (not on the last call: the player may still lot). If none of them can lot,
    -- the rules below go on (it waits for room; the last call).
    if mode == 'on' and view.players > 0 and not it.directed then
        local lotted = {}
        for _, c in ipairs(cands) do
            local b = c.b
            if c.reservedHere then
                b.reserved = b.reserved - 1 -- (its own held slot is for this item)
            end

            local need = ((c.rank >= 2 or final) and 1 or 1 + T.SPARE) + T.SAFETY
            local fits = (b.free - #b.pending - b.reserved) >= need
            if
                not fits and
                not it.lastCall and
                once(string.format('make:%d:%d:%d:%d:%d', view.key, it.slot, it.id, it.ts, b.id))
            then
                fits = makeRoom(b, b.free + (need - (b.free - #b.pending - b.reserved)), c.value, it) and (b.free - #b.pending - b.reserved) >= need
            end

            if fits and BotLot(b.id, it.slot) then
                it.acted[b.id] = 1
                b.pending[#b.pending + 1] = it
                lotted[b.id] = true
                L.log('loot', string.format('%s lots on %s (%s, %s claim; every bot that wants it rolls)', b.bot:getName(), itemName(it.id), why, c.name))
            elseif c.reservedHere then
                b.reserved = b.reserved + 1
            end
        end

        if next(lotted) ~= nil then
            for id in pairs(view.bots) do
                if it.acted[id] == nil then
                    BotPass(id, it.slot)
                    it.acted[id] = 0
                end
            end

            return
        end
    end

    if mode ~= 'on' then
        if cands[1] and once(string.format('%d:%d:%d', view.key, it.slot, it.id)) then
            local c = cands[1]
            local need = (c.rank >= 2 and 1 or 1 + T.SPARE) + T.SAFETY
            L.log('loot', string.format('WOULD have %s lot on %s (%s; %s claim, %d bot(s) want it; room %d of %d needed)', c.b.bot:getName(), itemName(it.id), why, c.name, #cands, (c.b.free - #c.b.pending - c.b.reserved), need))
        end

        return
    end

    -- best claim first, tier by tier (the claim kind, then how much it matters to the bot: D1); within a tier, first
    -- every bot that has the room, then one that makes room. A stronger claim makes room before a weaker one with room
    -- gets the item: the paladin clears a slot for the shield rather than a mage taking it.
    local winner
    local tiers = {}
    for _, c in ipairs(cands) do
        local key = c.rank * 1000 + (c.sub or 0)
        if tiers[#tiers] ~= key then
            tiers[#tiers + 1] = key
        end
    end

    for _, tier in ipairs(tiers) do
        local rank = math.floor(tier / 1000)
        for _, pass in ipairs({ 'room', 'make' }) do
            for _, c in ipairs(cands) do
                if not winner and c.rank * 1000 + (c.sub or 0) == tier then
                    local b = c.b
                    if c.reservedHere then
                        b.reserved = b.reserved - 1 -- (its own held slot is for this item)
                    end

                    -- a goal item or upgrade needs 1 free slot; anything else 1 + SPARE, or just 1 on the last call; + SAFETY
                    local need = ((rank >= 2 or final) and 1 or 1 + T.SPARE) + T.SAFETY
                    -- (2026-12-02 loot fuzz) bots only, its last call: one free slot is enough (the timer would hand it
                    -- the same slot; lotting makes it certain before its bag fills up)
                    if final and view.players == 0 then
                        need = 1
                    end
                    local fits = (b.free - #b.pending - b.reserved) >= need
                    -- (review) one make-room attempt per bot and item, not one every second while it waits
                    -- (no trashing for an item the player may still lot on)
                    if
                        not fits and
                        pass == 'make' and
                        not it.lastCall and
                        it.acted[b.id] == nil and
                        once(string.format('make:%d:%d:%d:%d:%d', view.key, it.slot, it.id, it.ts, b.id))
                    then
                        fits = makeRoom(b, b.free + (need - (b.free - #b.pending - b.reserved)), c.value, it) and (b.free - #b.pending - b.reserved) >= need
                    end

                    if fits and BotLot(b.id, it.slot) then
                        winner = c
                        b.pending[#b.pending + 1] = it
                        c.freeBefore = b.free
                    elseif c.reservedHere then
                        b.reserved = b.reserved + 1
                    end
                end
            end
        end
    end

    local wants = {}
    for _, c in ipairs(cands) do
        wants[c.b.id] = true
    end

    if winner then
        L.log('loot', string.format('%s lots on %s (%s, %s claim)', winner.b.bot:getName(), itemName(it.id), why, winner.name))
    elseif final then
        if once(string.format('none:%d:%d:%d', view.key, it.slot, it.id)) then
            L.log('loot', string.format('no bot has the room to lot on %s (%s): the timer gives it to a bot that wants it and has a free slot, if any', itemName(it.id), why))
        end
    elseif
        #cands > 0 and
        once(string.format('wait:%d:%d:%d', view.key, it.slot, it.id))
    then
        -- not yet the last call: a bot that wants it but has no room waits (an early pass in a bots-only pool would
        -- delete it at once); the exposure check keeps that wait safe
        L.log('loot', string.format('%s waits: no bot that wants it has room yet (%s)', itemName(it.id), why))
    end

    -- the other bots pass: every bot once there is a winner or on the last call, else the bots that don't want it.
    -- (review) An item no bot claims in a bots-only pool is left alone: if they all passed, the server would delete it
    -- at once; unclaimed, it goes to a random bot with room on the timer, as today (the exposure check keeps that safe).
    -- (review) On the last call without a winner, a bot that wants it and has a free slot it hasn't promised stays in: the
    -- timer hands the item to one of them (the server checks the slot then). If they all passed it would be deleted.
    -- an unanswered item (timeout: lot): the winner lots, the other bots pass; a player who still lots rolls against it
    -- (2026-12-02, the user: "if a player waited that long they missed out already"). No winner: the bots pass and it
    -- goes to the player.
    if it.lastCall then
        for id in pairs(view.bots) do
            if it.acted[id] == nil and (not winner or id ~= winner.b.id) then
                BotPass(id, it.slot)
                it.acted[id] = 0
            end
        end

        return
    end

    local unclaimed = #cands == 0 and view.players == 0
    for id, b in pairs(view.bots) do
        local keepsChance = wants[id] and b.free - #b.pending >= 1
        local passIt = (winner and id ~= winner.b.id) or (not winner and ((final and not keepsChance) or not wants[id]))
        -- (2026-12-02 loot fuzz) bots only, no winner: a bot that doesn't want it stays in (the wanter may lose its room;
        -- this bot is then the item's way out of a deletion); once a bot lots, the others pass and it is decided
        if passIt and view.players == 0 and not winner and not wants[id] then
            passIt = false
        end
        -- (2026-12-02 loot fuzz: a wanted item whose wanters had no room was deleted, every bot with room having passed)
        -- bots only, no winner: a bot with room never makes the pass that leaves no bot able to receive it; the timer
        -- then hands it to a bot with room instead of the server deleting it
        if passIt and view.players == 0 and not winner and b.free >= 1 and roomyOthers(view, it, id) == 0 then
            passIt = false
        end

        if
            not unclaimed and
            it.acted[id] == nil and
            passIt
        then
            BotPass(id, it.slot)
            it.acted[id] = 0
        end
    end

    -- in a bots-only pool the last pass hands the item over at once: refresh the winner's bag so this tick doesn't
    -- count the item twice (in the bag and as a pending lot)
    if winner then
        local b = winner.b
        refreshFree(b)
        if b.free < (winner.freeBefore or b.free) then
            for i, p in ipairs(b.pending) do
                if p == it then
                    table.remove(b.pending, i)
                    break
                end
            end
        end
    end
end

-- exposure and the free-slot reserve (2026-12-02, the user: bots keep enough free slots that an upgrade is never lost):
-- a bot stays open on at most as many items as its free slots allow, after the lots it may win and KEEP_FREE (an open
-- want counts too: it holds a slot); over that it passes, the items it doesn't want first, cheapest first. A bot with no
-- free slot can't be handed anything (the server checks), and in a bots-only pool the last bot that hasn't passed an
-- item stays in (all passing would delete it).
local function exposure(view)
    for _, b in pairs(view.bots) do
        local unacted = {}
        for _, it in ipairs(view.items) do
            if it.acted[b.id] == nil and it.highLot == 0 and it.playersLotted == 0 then
                unacted[#unacted + 1] = it
            end
        end

        -- (2026-12-04 review) the reserve is for the items it wants: an unwanted item may use only the slots above the
        -- reserve and above its wants; a want may use every free slot (asking "may I lot?" and then passing it for the
        -- reserve made the player's "go ahead" do nothing)
        local function wants(it)
            return it.wanted ~= nil and it.wanted[b.id] == true
        end

        local nWant = 0
        for _, it in ipairs(unacted) do
            nWant = nWant + (wants(it) and 1 or 0)
        end

        local free = b.free - #b.pending
        local overOther = math.max(0, (#unacted - nWant) - math.max(0, free - T.KEEP_FREE - nWant))
        local overWant = math.max(0, nWant - math.max(0, free))
        if overOther + overWant > 0 and b.free > 0 then
            table.sort(unacted, function(x, y)
                if wants(x) ~= wants(y) then
                    return not wants(x)
                end

                return valueTo(b, x) < valueTo(b, y)
            end)

            -- (sorted: the unwanted first, then the wants, each cheapest first)
            local nOther = #unacted - nWant
            for i, it in ipairs(unacted) do
                if i <= overOther or (i > nOther and i <= nOther + overWant) then
                    -- (2026-12-02 loot fuzz) in a bots-only pool: never an item some bot wants (its last call decides who
                    -- passes: the wanter may lose its room before then, and these bots are the item's way out of a
                    -- deletion), and it stays in when no other bot that hasn't passed has room
                    if view.players > 0 or (next(it.wanted or {}) == nil and roomyOthers(view, it, b.id) > 0) then
                        BotPass(b.id, it.slot)
                        it.acted[b.id] = 0
                        L.log('loot', string.format('%s passes on %s: keeping its free slots (%d free)', b.bot:getName(), itemName(it.id), b.free))
                    end
                end
            end
        end
    end
end

-- the items next in line to be pushed out of a nearly full pool (treasure_pool.cpp addItem: the oldest non-Rare/Ex
-- first, then the oldest non-Ex, then the oldest; one kill can add up to T.BURST drops)
local function riskOf(view)
    local atRisk = {}
    local push = #view.items + T.BURST - 10
    if push > 0 then
        local order = {}
        for _, it in ipairs(view.items) do
            order[#order + 1] = it
        end

        local function class(it)
            return (it.ex and 2) or (it.rare and 1) or 0
        end

        table.sort(order, function(x, y)
            if class(x) ~= class(y) then
                return class(x) < class(y)
            end

            return (x.ts or 0) < (y.ts or 0)
        end)
        for i = 1, math.min(push, #order) do
            atRisk[order[i]] = true
        end
    end

    return atRisk
end

-- is the party fighting (more drops coming)? any member engaged now or within T.FIGHT_GAP seconds
local lastFight = {} -- [pool key] = os.time()
local function fightingNow(view)
    local function engaged(e)
        local ok, yes = pcall(function()
            return e:isEngaged()
        end)
        return ok and yes == true
    end

    local any = view.player ~= nil and engaged(view.player)
    for _, b in pairs(view.bots) do
        any = any or engaged(b.bot)
    end

    local now = os.time()
    if any then
        lastFight[view.key] = now
    end

    return (lastFight[view.key] or 0) + T.FIGHT_GAP >= now
end

-- ---- wants the player sees: what the bots say, how it ends, what they remember (2026-12-02, the user) ---------------
-- A bot that wants a drop says so once (bots_live_jobtalk.lua speaks through L.lootSay, if installed); the player can
-- answer "go ahead" (it lots at once, as a drop the player gave it), "no" (it stays out), lot on it themselves, or let
-- it be (the bot lots at the last call). Each watched item is followed to its end: who got it decides the reaction and,
-- for a notable piece, one diary line (xi.bots.diary, the bot's own memory, which its AI chat reads). Loot drops often,
-- so memory is kept for what a player would remember: a big upgrade for its level, top-tier gear, a costly scroll; at
-- most one ordinary loot memory per bot every LOOT.MEMORY_GAP seconds. A tally per player (bot char vars
-- [BotLoot]G<name> given, [BotLoot]T<name> taken) turns into one opinion line at a few milestones.
L.LOOT.SAY_GAP = L.LOOT.SAY_GAP or 10 -- seconds between two "I want that" lines of one bot
L.LOOT.MEMORY_GAP = L.LOOT.MEMORY_GAP or 1800
L.lootWatch = L.lootWatch or {} -- [itemKey] = { id, playerId, playerName, playerHeld, bots = { [botId] = { held, info, said } }, ... }
L.lootDeclined = L.lootDeclined or {} -- [itemKey] = { [botId] = true }: the player said no

local function itemKey(it)
    return string.format('%d:%d:%d', it.slot, it.id, it.ts or 0)
end

local function countOf(entity, id)
    local ok, n = pcall(function()
        return entity:getItemCount(id)
    end)

    return (ok and tonumber(n)) or 0
end

local function plainName(id)
    local ok, n = pcall(function()
        return GetReadOnlyItem(id):getName()
    end)

    return ok and type(n) == 'string' and (n:gsub('_', ' ')) or tostring(id)
end

function L.declineLoot(slot, itemId, ts, botId)
    local key = string.format('%d:%d:%d', slot, itemId, ts or 0)
    L.lootDeclined[key] = L.lootDeclined[key] or { at = os.time() }
    L.lootDeclined[key][botId] = true
end

-- (2026-12-03 puppet point test: Mogug announced "I will lot", Sayalia lotted) the bot decideItem will pick: in the
-- best tier, the first one with the room (else the first, which makes room)
local function likelyLotter(it, cands)
    local best = cands[1]
    if not best then
        return nil
    end

    local tier = best.rank * 1000 + (best.sub or 0)
    local final = it.leftSec <= T.URGENT
    for _, c in ipairs(cands) do
        if c.rank * 1000 + (c.sub or 0) == tier then
            local b = c.b
            local need = ((c.rank >= 2 or final) and 1 or 1 + T.SPARE) + T.SAFETY
            local reserved = b.reserved - (c.reservedHere and 1 or 0)
            if (b.free - #b.pending - reserved) >= need then
                return c
            end
        end
    end

    return best
end

-- (2026-12-03 puppet point test) two bots with the same claim are ordered at random, but by one roll per item and bot
-- for as long as the item is in the pool: a new roll every second made the bot that announced the countdown and the
-- bot that lotted differ half the time. Dropped with the item (lootTick).
local tieRolls = {} -- [itemKey] = { [botId] = roll }
local function tieRoll(it, botId)
    local key = itemKey(it)
    local t = tieRolls[key]
    if not t then
        t = {}
        tieRolls[key] = t
    end

    t[botId] = t[botId] or math.random()
    return t[botId]
end

local said = {} -- [botId] = os.time() of its last "I want that"
local function watchWants(view, it, cands)
    local key = itemKey(it)
    local w = L.lootWatch[key]
    if not w then
        local p = view.player
        w = { id = it.id, at = os.time(), bots = {}, playerId = p and p:getID(), playerName = p and p:getName(),
            playerHeld = p and countOf(p, it.id) or 0 }
        L.lootWatch[key] = w
    end

    for _, c in ipairs(cands) do
        local b = c.b
        local wb = w.bots[b.id]
        if not wb then
            wb = { held = countOf(b.bot, it.id), info = c.info, claim = c.name }
            w.bots[b.id] = wb
        end

        -- it speaks once, while the player can still lot, not for a drop the player already gave a bot
        if
            not wb.said and
            it.playersPending > 0 and
            not it.directed and
            (said[b.id] or 0) + T.SAY_GAP <= os.time() and
            type(L.lootSay) == 'function'
        then
            wb.said = true
            said[b.id] = os.time()
            pcall(L.lootSay, 'want', { bot = b.bot, player = w.playerName, id = it.id, item = plainName(it.id), info = c.info,
                slot = it.slot, ts = it.ts or 0, left = it.leftSec, others = #cands - 1 })
        end
    end

    -- the countdown (poolTick set w.deadline): the bot that would lot says when, once; nothing to say with no time left
    local now = os.time()
    if w.deadline and not w.warned and not it.directedSet and it.playersPending > 0 then
        w.warned = true
        local secs = w.deadline - now
        if secs >= 5 and type(L.lootSay) == 'function' then
            pcall(L.lootSay, 'countdown', { bot = likelyLotter(it, cands).b.bot, player = w.playerName, id = it.id, item = plainName(it.id),
                secs = secs, why = w.why, slot = it.slot, ts = it.ts or 0 })
        end
    end
end

-- what the bots and the player did to watched items this tick (read before the bots act on them)
-- (2026-12-02, the user: no hidden item loss) the server deletes a won item silently when the winner's bag is full
-- (treasure_pool.cpp treasureLost logs nothing). Every item a bot holds the highest lot on is remembered with its bag
-- count; when the item leaves the pool and that bot didn't get it, a line says so - with its free slots, so a deletion
-- (0 free) stands out from a lot someone else beat.
L.lootLots = L.lootLots or {} -- [itemKey] = { bot, id, held, free }
local function noteLots(view)
    for _, it in ipairs(view.items) do
        local b = it.highLot > 0 and view.bots[it.highId]
        local key = itemKey(it)
        if b then
            local e = L.lootLots[key]
            if not e or e.bot ~= b.id then
                e = { bot = b.id, id = it.id, held = countOf(b.bot, it.id), playerLotted = false }
                L.lootLots[key] = e
            end

            e.free = b.free
            e.playerLotted = e.playerLotted or it.playersLotted > 0
        end
    end
end

local function settleLots(seenKeys)
    for key, e in pairs(L.lootLots) do
        if not seenKeys[key] then
            L.lootLots[key] = nil
            local okB, bot = pcall(GetPlayerByID, e.bot)
            if okB and bot and countOf(bot, e.id) <= e.held then
                local okF, nowFree = pcall(function()
                    return bot:getFreeSlotsCount()
                end)
                e.free = math.min(e.free or 1, (okF and tonumber(nowFree)) or 1)
                if e.free <= 0 then
                    L.log('loot', string.format('LOST? %s held the winning lot on %s but did not get it, with a full bag (0 free): the server may have deleted it', bot:getName(), itemName(e.id)))
                else
                    L.log('loot', string.format('%s did not get %s it lotted on (%s; %d free)', bot:getName(), itemName(e.id),
                        e.playerLotted and 'a player rolled too' or 'another lot won, or it zoned', e.free or -1))
                end
            end
        end
    end
end

-- (2026-12-02 test plan: the item ledger) every pool item: how many of it each member held when it was first seen;
-- when it leaves the pool, the member whose count went up got it. Nobody: it was deleted (everyone passed, full bags,
-- pushed out of a full pool) or the party changed - always logged. TRACE = 'all' also logs who got each item
-- (tools/ledger_diff.py explains drops with it); 'off' logs nothing.
T.TRACE = T.TRACE or 'lost'
-- (2026-12-03 soak log review) a pool a real player is in can leave the bots' view while the item is still in it (the
-- bots left the party): its players are checked until the pool's timer has run out before the item counts as lost.
-- A lost item's line gives its age and whether the bots had no room, so a party that zoned out before the share-out
-- can be told from full bags.
L.lootTrace = L.lootTrace or {} -- [itemKey] = { id, held = { [memberId] = count }, seen, players, size, noRoom }
local function traceNote(view)
    for _, it in ipairs(view.items) do
        local key = itemKey(it)
        if not L.lootTrace[key] then
            local held, players, size = {}, 0, 0
            for _, m in ipairs(view.members or {}) do
                local okI, mid = pcall(function()
                    return m:getID()
                end)
                if okI and mid then
                    held[mid] = countOf(m, it.id)
                    size = size + 1
                    if not isBot(mid) then
                        players = players + 1
                    end
                end
            end

            L.lootTrace[key] = { id = it.id, held = held, seen = os.time() - math.max(0, T.LIFE - (it.leftSec or T.LIFE)), players = players, size = size }
        end
    end
end

local function traceSettle(seenKeys)
    for key, e in pairs(L.lootTrace) do
        if not seenKeys[key] then
            local got
            for mid, n in pairs(e.held) do
                local okP, ent = pcall(GetPlayerByID, mid)
                if not got and okP and ent and countOf(ent, e.id) > n then
                    got = ent
                end
            end

            -- a player's pool: the item may still be there (the bots left it); look again until its timer has run out
            local wait = not got and (e.players or 0) > 0 and os.time() < (e.seen or 0) + T.LIFE + 10
            if not wait then
                L.lootTrace[key] = nil
            end

            -- (2026-12-02 session A2) a bot that got a spell scroll learns it soon, not at its next town visit
            if got and e.id > 4608 and e.id < 5632 and isBot(got:getID()) and type(xi.botsLearnSoon) == 'function' then
                pcall(xi.botsLearnSoon, got)
            end

            -- (2026-12-02 session A2) a bot that got gear wears it soon if it is better (bots_live_keep.lua L.dress)
            if got and itemIsGear(e.id) and isBot(got:getID()) and type(xi.botsDressSoon) == 'function' then
                pcall(xi.botsDressSoon, got)
            end

            if got and T.TRACE == 'all' then
                L.log('loot', string.format('pool: %s got %s', got:getName(), itemName(e.id)))
            elseif not got and not wait and T.TRACE ~= 'off' then
                L.log('loot', string.format('pool: %s left the pool and no member got it after %d s (%d in the party, %d players%s; deleted: all passed, full bags or pushed out; or the party left the zone)',
                    itemName(e.id), os.time() - (e.seen or os.time()), e.size or 0, e.players or 0, e.noRoom and ', no bot had room' or ''))
            end
        end
    end
end

local function noteWatched(view)
    pcall(noteLots, view)
    for _, it in ipairs(view.items) do
        local w = L.lootWatch[itemKey(it)]
        if w then
            w.seen = os.time()
            w.playerLotted = w.playerLotted or (it.playersLotted > 0)
            w.playerPassed = w.playerPassed or (it.playersActed > 0 and it.playersLotted == 0)
            w.directedSet = it.directedSet or w.directedSet
            for id, lot in pairs(it.acted) do
                if w.bots[id] and lot > 0 then
                    w.bots[id].lotted = true
                end
            end
        end
    end
end

local function notable(info, worth)
    if type(info) ~= 'table' then
        return false, false
    end

    if info.spell then
        return worth >= 3000, worth >= 20000
    end

    -- relative: a low-level bot is impressed by a modest step up; at high level only top-tier gear or a big jump counts
    local big = info.top == true or (info.rel or 0) >= 0.5
    return big or (info.rel or 0) >= 0.2, big
end

local lastMemory = {} -- [botId] = os.time()
local OPINION = {
    G = { { 3, '%s has been generous with loot' }, { 10, '%s is very generous, always lets me have the gear I need' } },
    T = { { 3, '%s tends to keep the loot I want' }, { 10, '%s always takes the good loot for themselves' } },
}

local function tally(bot, who, which, n)
    local var = string.format('[BotLoot]%s%s', which, who)
    local okG, old = pcall(function()
        return bot:getCharVar(var)
    end)
    old = (okG and tonumber(old)) or 0
    local new = old + n
    pcall(function()
        bot:setCharVar(var, new)
    end)

    -- one opinion line per milestone; "keeps the loot" only while it has taken more than it gave
    for _, m in ipairs(OPINION[which]) do
        if old < m[1] and new >= m[1] then
            local other = 0
            pcall(function()
                other = tonumber(bot:getCharVar(string.format('[BotLoot]%s%s', which == 'G' and 'T' or 'G', who))) or 0
            end)

            if which == 'G' or new > other then
                pcall(xi.bots.diary, bot, string.format(m[2], who), false)
                L.log('loot', string.format('%s now thinks: %s', bot:getName(), string.format(m[2], who)))
            end
        end
    end
end

local function remember(bot, who, outcome, w, wb)
    local worth = worthOf(w.id)
    local isNotable, big = notable(wb.info, worth)
    local name = plainName(w.id)
    if outcome == 'given' or outcome == 'passed' then
        tally(bot, who, 'G', big and 2 or 1)
        -- (friendship, bots_friends.lua's [BotF] points; 2026-12-03, the user: gifts should win a bot over) any item you
        -- let it have +1, a notable piece +4, a big upgrade +6 (a friend at 25; a minute in your party is +1)
        pcall(function()
            local var = string.format('[BotF]%s', who)
            local add = big and 6 or (isNotable and 4 or 1)
            bot:setCharVar(var, math.min(1000, (tonumber(bot:getCharVar(var)) or 0) + add))
        end)
    elseif outcome == 'taken' or outcome == 'rolllost' then
        tally(bot, who, 'T', 1)
    end

    local text
    if outcome == 'given' or outcome == 'passed' then
        -- (2026-12-02 play test: a scroll is no "upgrade")
        local why = (wb.info and wb.info.spell) and 'a spell I really wanted' or 'a big upgrade for me'
        text = big and string.format('%s let me have the %s, %s', who, name, why) or string.format('got the %s from %s', name, who)
    elseif big and outcome == 'rollwon' then
        text = string.format('won the %s in a roll against %s', name, who)
    elseif big and outcome == 'rolllost' then
        text = string.format('lost the roll for the %s to %s', name, who)
    elseif big and outcome == 'taken' then
        text = string.format('%s took the %s I was hoping for', who, name)
    end

    local now = os.time()
    if text and isNotable and (big or (lastMemory[bot:getID()] or 0) + T.MEMORY_GAP <= now) then
        lastMemory[bot:getID()] = now
        pcall(xi.bots.diary, bot, text, false)
        L.log('loot', string.format('%s remembers: %s', bot:getName(), text))
    end

    return isNotable, big
end

-- items no longer in any pool: who got them
local function settleWatched(seenKeys)
    local now = os.time()
    for key, w in pairs(L.lootWatch) do
        if not seenKeys[key] then
            L.lootWatch[key] = nil
            local player = w.playerId and GetPlayerByID(w.playerId)
            local playerGot = player and countOf(player, w.id) > w.playerHeld
            for botId, wb in pairs(w.bots) do
                local okB, bot = pcall(GetPlayerByID, botId)
                if okB and bot then
                    local won = countOf(bot, w.id) > wb.held
                    local outcome
                    if won then
                        outcome = (w.directedSet and w.directedSet[botId] and 'given') or (w.playerLotted and 'rollwon') or (w.playerPassed and 'passed') or 'won'
                    elseif playerGot then
                        outcome = wb.lotted and 'rolllost' or 'taken'
                    end

                    -- reactions only where the player knew: it said so, or the player gave it the drop
                    -- (2026-12-02 session A) a scroll it got from this player's pool: it thanks them once it learns it
                    if outcome and outcome ~= 'taken' and outcome ~= 'rolllost' and wb.info and wb.info.spell and w.playerName then
                        L.spellFrom = L.spellFrom or {}
                        L.spellFrom[string.format('%d:%d', botId, w.id)] = { player = w.playerName, at = os.time() }
                    end

                    if outcome and (wb.said or outcome == 'given') and w.playerName then
                        local okR, isNotable, big = pcall(remember, bot, w.playerName, outcome, w, wb)
                        L.log('loot', string.format('%s: %s %s (%s)', bot:getName(), outcome, itemName(w.id), w.playerName))
                        if type(L.lootSay) == 'function' then
                            pcall(L.lootSay, outcome, { bot = bot, player = w.playerName, id = w.id, item = plainName(w.id),
                                info = wb.info, notable = okR and isNotable, big = okR and big })
                        end
                    end
                end
            end
        end
    end

    for key, d in pairs(L.lootDeclined) do
        if now - (d.at or 0) > T.LIFE + 60 then
            L.lootDeclined[key] = nil
        end
    end
end

-- every player passed an item no bot wants: each bot with room (its free-slot reserve kept) lots, the others pass, and
-- the server rolls it among them at once. No bot with that much room: those with any room lot. None: it is left to
-- the timer (the random draw).
-- (2026-12-03 soak log review: 233 Goblin Masks and the like lotted to clear the pool, then trashed in town) junk the
-- bots would only throw away: bots_inventory's trash rule (not gear, NoSale or Ex, not Rare) and none of them keeps it
-- (INV.keepsItem: quest items, stock, materials, goals). Without the inventory module nothing counts as junk.
local function junkForAll(view, id)
    local INV = inv()
    -- (2026-12-04) junk = can't be sold anywhere (INV.unsellable): a NoSale item the auction house takes (Goblin Mask) is
    -- lotted and sold like any loot
    if
        not (INV and type(INV.keepsItem) == 'function' and type(INV.unsellable) == 'function') or
        itemIsGear(id) or
        itemIsRare(id) or
        not INV.unsellable(INV.itemRow(id))
    then
        return false
    end

    for _, b in pairs(view.bots) do
        local ok, keeps = pcall(INV.keepsItem, b.bot, id)
        if not ok or keeps then
            return false
        end
    end

    return true
end

local function clearPassed(view, it, why)
    -- junk every bot would trash: they all pass, which clears the pool just the same (the server drops an item everyone
    -- passed) without a trip to the bag and the trash
    if junkForAll(view, it.id) then
        local n = 0
        for id in pairs(view.bots) do
            if it.acted[id] == nil then
                BotPass(id, it.slot)
                it.acted[id] = 0
                n = n + 1
            end
        end

        if n > 0 then
            L.log('loot', string.format('the bots pass %s (%s; junk none of them keeps)', itemName(it.id), why or 'every player passed'))
        end

        return
    end

    local lotters = {}
    for _, need in ipairs({ 1 + T.SAFETY + T.KEEP_FREE, 1 + T.SAFETY }) do
        for id, b in pairs(view.bots) do
            if it.acted[id] == nil and not (it.rare and owns(b.bot, it.id)) and (b.free - #b.pending - b.reserved) >= need then
                lotters[#lotters + 1] = b
            end
        end

        if #lotters > 0 then
            break
        end
    end

    if #lotters == 0 then
        local e = L.lootTrace and L.lootTrace[itemKey(it)]
        if e then
            e.noRoom = true
        end

        return
    end

    local names = {}
    for _, b in ipairs(lotters) do
        if BotLot(b.id, it.slot) then
            it.acted[b.id] = 1
            b.pending[#b.pending + 1] = it
            names[#names + 1] = b.bot:getName()
        end
    end

    if #names == 0 then
        return
    end

    for id in pairs(view.bots) do
        if it.acted[id] == nil then
            BotPass(id, it.slot)
            it.acted[id] = 0
        end
    end

    L.log('loot', string.format('%s lot on %s (%s)', table.concat(names, ', '), itemName(it.id), why or 'every player passed, no bot wants it: clearing the pool'))
end

-- (2026-12-02 play test, the user: "who wants the cassie earring?") what each party bot wants in the pool of this bot:
-- { { row = { slot, id, ts, ... }, wants = { { bot, info, claim, lot = its lot (nil: not acted) } } } }, or nil
function L.poolWants(bot)
    local view = readPool(bot)
    if not view then
        return nil
    end

    local out = {}
    for _, row in ipairs(view.items) do
        local e = { row = row, wants = {} }
        for id, b in pairs(view.bots) do
            local rank, _, name, _, info = wantOf(b.bot, row)
            if rank > 0 then
                e.wants[#e.wants + 1] = { bot = b.bot, info = info or {}, claim = name, lot = row.acted[id] }
            end
        end

        table.sort(e.wants, function(x, y)
            return x.bot:getID() < y.bot:getID()
        end)
        out[#out + 1] = e
    end

    return out
end

local function poolTick(view, mode)
    pcall(noteWatched, view)
    local _, setTimeout = L.lootSettings()
    -- a real player lotted: the item is theirs; every bot that hasn't acted (or holds a lot) passes.
    if mode == 'on' then
        local atRisk = riskOf(view)
        local fighting = fightingNow(view)
        local now = os.time()
        for _, it in ipairs(view.items) do
            local lastCall = it.playersPending > 0 and (it.leftSec <= T.URGENT or atRisk[it] == true)
            if it.playersLotted > 0 or (lastCall and setTimeout == 'pass') then
                -- (2026-12-02) a player who lotted and then still gave it to bots ("you lotted already, want me to lot
                -- too?" - yes): those bots lot, the others pass, and they all roll for it. No room: it passes too.
                local rolls = {}
                if it.playersLotted > 0 and it.directedSet then
                    for id in pairs(it.directedSet) do
                        local b = view.bots[id]
                        if
                            b and
                            it.acted[id] == nil and
                            not (it.rare and owns(b.bot, it.id)) and
                            (b.free - #b.pending - b.reserved) >= 1 + T.SAFETY and
                            BotLot(id, it.slot)
                        then
                            it.acted[id] = 1
                            b.pending[#b.pending + 1] = it
                            L.log('loot', string.format('%s lots on %s too (%s lotted and gave the go-ahead: a roll)', b.bot:getName(), itemName(it.id), it.directedBy))
                        end

                        rolls[id] = (it.acted[id] or 0) > 0
                    end
                end

                -- first every bot holding a lot takes it back, then the others pass: the last pass completes the set and
                -- the server decides at once, so a bot's lot must be gone by then (else it could beat the player's)
                for _, first in ipairs({ true, false }) do
                    for id in pairs(view.bots) do
                        local holds = (it.acted[id] or 0) > 0
                        if not rolls[id] and ((first and holds) or (not first and it.acted[id] == nil)) then
                            BotPass(id, it.slot)
                            it.acted[id] = 0
                        end
                    end
                end
            elseif setTimeout == 'lot' and it.playersPending > 0 and L.mode('jobtalk') == 'on' then
                -- (2026-12-04 review) only a bot that can speak counts down (job talk 'on' says it): never a silent lot
                -- while the player has not decided; without it a want waits for the player's pass or the timer
                -- (2026-12-02, the user) a want the player hasn't answered: the bot announces a countdown ("I'll lot on
                -- it in 15s unless you want it") and lots when it runs out. The countdown starts near the item's own
                -- end (URGENT + WARN seconds left), or when the item is threatened: next in line to be pushed out of a
                -- nearly full pool, at least THREAT_AGE seconds old, while the party fights (no fight, no new drops:
                -- the timer is safe). A huge multi-drop can still push it out first: then the random draw decides,
                -- with the bot in it.
                local w = L.lootWatch[itemKey(it)]
                if w and not w.deadline then
                    local threatened = atRisk[it] == true and fighting and (T.LIFE - it.leftSec) >= T.THREAT_AGE
                    if it.leftSec <= T.URGENT + T.WARN or threatened then
                        w.deadline = now + math.max(0, math.min(T.WARN, it.leftSec - T.URGENT_MIN))
                        w.why = (it.leftSec <= T.URGENT + T.WARN) and 'timer' or 'pool'
                    end
                end

                if (w and w.deadline and now >= w.deadline) or (not w and it.leftSec <= T.URGENT) then
                    it.lastCall = true
                end
            end
            -- (timeout ignore: the bots do nothing; the server picks among those who haven't passed)
        end
    end

    -- claims for every open item; a goal item or upgrade still open holds a slot for its best claimant
    local open = {}
    for _, it in ipairs(view.items) do
        if it.playersLotted == 0 and (it.highLot == 0 or it.directedSet) then
            local cands = {}
            if it.directedSet then
                -- the player gave it to these bots: the only claims (above every other kind), worth anything they can
                -- give up; several given bots roll for it
                for id in pairs(it.directedSet) do
                    -- (2026-12-02 loot fuzz) never a Rare item it holds already: the server can't add a second one, so a
                    -- winning lot would lose the item
                    if it.acted[id] == nil and view.bots[id] and not (it.rare and owns(view.bots[id].bot, it.id)) then
                        cands[#cands + 1] = { b = view.bots[id], rank = 4, value = math.huge, name = 'given', sub = 99, roll = math.random() }
                    end
                end
            else
                -- (2026-12-02) only WANTS (a true upgrade, a spell it learns); a bot the player told "no" stays out
                local declined = L.lootDeclined[itemKey(it)] or {}
                for _, b in pairs(view.bots) do
                    if it.acted[b.id] == nil and not declined[b.id] then
                        local rank, value, name, sub, info = wantOf(b.bot, it)
                        if rank > 0 then
                            cands[#cands + 1] = { b = b, rank = rank, value = value, name = name, sub = sub, roll = tieRoll(it, b.id), info = info }
                        end
                    end
                end
            end

            -- claim kind first, then how much it matters to each bot (an upgrade for the job it is on beats one for a
            -- third favorite), then at random
            table.sort(cands, function(x, y)
                if x.rank ~= y.rank then
                    return x.rank > y.rank
                end

                if x.sub ~= y.sub then
                    return x.sub > y.sub
                end

                return x.roll < y.roll
            end)

            if cands[1] and cands[1].rank >= 2 then
                cands[1].b.reserved = cands[1].b.reserved + 1
                cands[1].reservedHere = true
            end

            open[#open + 1] = { it = it, cands = cands }
            it.wanted = {}
            for _, c in ipairs(cands) do
                it.wanted[c.b.id] = true
            end

            -- (2026-12-02, the user) a player can still lot: each bot that wants it says so in party chat (once), and
            -- the item is watched to the end (who got it: thanks, grats, and the rare memory)
            if mode == 'on' and view.players > 0 and #cands > 0 then
                pcall(watchWants, view, it, cands)
            end

            -- (review) a player still deciding: the bots that don't want it pass now, as today, so the timer or a
            -- pushed-out drop can't hand it to them
            -- (with timeout lot or ignore they stay in: the player may leave it to them, see !botloot)
            if mode == 'on' and view.players > 0 and it.playersPending > 0 and setTimeout == 'pass' then
                local wants = {}
                for _, c in ipairs(cands) do
                    wants[c.b.id] = true
                end

                for id in pairs(view.bots) do
                    if it.acted[id] == nil and not wants[id] then
                        BotPass(id, it.slot)
                        it.acted[id] = 0
                    end
                end
            end
        end
    end

    if mode == 'on' then
        guard(view)
    end

    -- goal items and upgrades first, so a trash drop decided in the same second can't take their slot
    table.sort(open, function(x, y)
        local rx, ry = x.cands[1] and x.cands[1].rank or 0, y.cands[1] and y.cands[1].rank or 0
        if rx ~= ry then
            return rx > ry
        end

        return x.it.slot < y.it.slot
    end)

    for _, o in ipairs(open) do
        -- (2026-12-02 play test, the user: a player may pass items just to clear the pool) every player passed and no
        -- bot wants it: the bots with room lot and roll for it, so it leaves the pool now instead of at its timer
        if mode == 'on' and #o.cands == 0 and view.players > 0 and o.it.playersPending == 0 and o.it.playersLotted == 0 and not o.it.directedSet then
            pcall(clearPassed, view, o.it, 'every player passed, no bot wants it: clearing the pool')
        end

        -- (2026-12-02 economy review: 75 crystals and seals deleted in an evening) a bots-only party that ends its hunt
        -- leaves the zone with unclaimed drops still waiting for the 5-minute random draw, and the server deletes the pool
        -- with them. An item no bot wants is shared out at once instead: the bots with room lot and roll for it (the same
        -- random outcome, now) - every crystal ends up in a bag, to be sold or crafted with
        if mode == 'on' and #o.cands == 0 and view.players == 0 and not o.it.directedSet and T.LIFE - o.it.leftSec >= T.SHARE_AGE then
            pcall(clearPassed, view, o.it, 'bots only, no bot wants it: shared out')
        end

        -- decided by the bots only when no real player can still lot it; an item no bot wants is left alone (2026-12-02:
        -- the server hands it out at random among those who haven't passed)
        if #o.cands > 0 and (view.players == 0 or o.it.playersPending == 0 or o.it.lastCall or o.it.directed) then
            local ok, err = pcall(decideItem, view, o.it, mode, o.cands)
            if not ok then
                L.log('loot', string.format('error: %s', tostring(err)))
            end
        end
    end

    if mode == 'on' then
        exposure(view)
        publishPending(view)
    end
end

-- BOTS_PASS_LOOT (bots_life.lua, the launcher's "Bots pass all loot") drives bots.cpp's pass-everything loop. Only
-- !botloot changes it here: while it is on (or unknown) the bots pass everything and these rules stay out of the way.
function L.launcherPassesLoot()
    return BOTS_PASS_LOOT ~= false
end

local lastTick = 0
local nextRead = {} -- bot id -> os.time() of its pool's next read (SCAN_EVERY)
L._lootNextRead = nextRead -- (tests)
local function lootTick()
    pcall(directedWon)
    local mode = L.launcherPassesLoot() and 'off' or L.mode('loot')
    local ready = type(BotLot) == 'function' and type(BotPass) == 'function' and type(BotList) == 'function'

    local now = os.time()
    if now == lastTick then
        return
    end

    lastTick = now

    -- (review) cleared every second whatever the mode, rebuilt below only when 'on' (a bot in no pool has none)
    local INV = inv()
    if INV and type(INV.pendingLots) == 'table' then
        for k in pairs(INV.pendingLots) do
            INV.pendingLots[k] = nil
        end
    end

    if mode == 'off' or not ready then
        return
    end

    local seen, seenKeys, covered, views = {}, {}, {}, {}
    -- (2026-12-03 soak 3) timed in parts (loot.scan, loot.pools, loot.settle) inside the whole (loot)
    local every = math.max(1, math.floor(tonumber(T.SCAN_EVERY) or 1))
    local okS, errS = timed('loot.scan', function()
        for id, row in pairs(BotList() or {}) do
            -- (2026-12-03 soak 3, the user) an empty pool is read every SCAN_EVERY s, one with items every second; a bot
            -- not read yet waits for its turn (id mod SCAN_EVERY), so the first pass is spread out too
            local due = nextRead[id]
            if due == nil then
                due = (id % every == now % every) and now or now + 1
            end

            if row.online and not covered[id] and due <= now then
                local okB, bot = pcall(GetPlayerByID, id)
                local view = okB and bot and readPool(bot, true)
                local nextAt = now + ((view and #view.items > 0) and 1 or every)
                nextRead[id] = nextAt
                -- (2026-12-03 overnight soak) its party's bots share this pool: read once a second, not once per bot
                for bid in pairs((view and view.bots) or {}) do
                    covered[bid] = true
                    nextRead[bid] = nextAt
                end

                for _, bid in ipairs((view and view.cover) or {}) do
                    covered[bid] = true
                    nextRead[bid] = nextAt
                end

                if view and #view.items > 0 and not seen[view.key] then
                    seen[view.key] = true
                    views[#views + 1] = view
                end
            end
        end
    end)

    if not okS then
        L.log('loot', string.format('error: %s', tostring(errS)))
    end

    local okV, errV = timed('loot.pools', function()
        for _, view in ipairs(views) do
            if view.type == xi.treasurePool.ZONE then
                -- (review) zone pools (Dynamis): bots don't lot there yet. With a real player in it they pass everything,
                -- as today's rule would (bots.cpp's pass loop stands aside while lotting is on); bots-only: left alone.
                if mode == 'on' and view.players > 0 then
                    for _, it in ipairs(view.items) do
                        for bid in pairs(view.bots) do
                            if it.acted[bid] == nil then
                                BotPass(bid, it.slot)
                            end
                        end
                    end
                end
            else
                for _, it in ipairs(view.items) do
                    seenKeys[itemKey(it)] = true
                end

                pcall(traceNote, view)
                local ok, err = pcall(poolTick, view, mode)
                if not ok then
                    L.log('loot', string.format('error: %s', tostring(err)))
                end
            end
        end
    end)

    if not okV then
        L.log('loot', string.format('error: %s', tostring(errV)))
    end

    timed('loot.settle', function()
        for key in pairs(tieRolls) do
            if not seenKeys[key] then
                tieRolls[key] = nil
            end
        end

        local okT, errT = pcall(traceSettle, seenKeys)
        if not okT then
            L.log('loot', string.format('error: %s', tostring(errT)))
        end

        if mode == 'on' then
            local ok, err = pcall(settleWatched, seenKeys)
            if not ok then
                L.log('loot', string.format('error: %s', tostring(err)))
            end

            ok, err = pcall(settleLots, seenKeys)
            if not ok then
                L.log('loot', string.format('error: %s', tostring(err)))
            end
        end
    end)
end

-- !botloot: show or change the setting until the next server start: !botloot, !botloot lot, !botloot pass ("mode
-- lot|pass" works too). The launcher's option sets it again at every start; the reply says how to keep a change.
if xi.module and type(xi.module.registerCommand) == 'function' then
    -- (2026-12-05 play test: the one long line was hard to follow) short lines, what a player needs to know
    local MODE_TEXT =
    {
        lot = { 'Bots ask before lotting on upgrades and spells they need.', "If you lot, they pass. If you pass or don't answer, they lot. (!botloot pass: bots pass everything)" },
        pass = { 'Bots pass every drop at once, so it all comes to you. (!botloot lot: bots ask for what they need)' },
        timer = { 'Bots neither lot nor pass (bot lotting is off on this server): the timer decides.' },
    }
    local command = { cmdprops = { permission = 0, parameters = 'ss' } }
    command.onTrigger = function(player, what, value)
        what = string.lower(what or '')
        value = string.lower(value or '')
        local channel = xi.msg.channel.SYSTEM_3
        local choice = (what == 'mode') and value or what
        if choice == 'lot' and L.mode('loot') ~= 'on' then
            -- (2026-12-04 review) without the lotting rules nobody would act on a drop: the timer would decide
            player:printToPlayer('[BotLoot] Bot lotting is not switched on on this server (bots_live.lua L.FEATURES.loot), so bots keep passing every drop.', channel)
            return
        elseif choice == 'lot' or choice == 'pass' then
            BOTS_PASS_LOOT = choice == 'pass'
        elseif choice ~= '' then
            player:printToPlayer('[BotLoot] !botloot lot | pass', channel)
            return
        end

        local m = L.lootSettings()
        local lines = (m == 'lot' and L.mode('loot') ~= 'on') and MODE_TEXT.timer or MODE_TEXT[m]
        for i, text in ipairs(lines) do
            player:printToPlayer(i == 1 and string.format('[BotLoot] %s: %s', m, text) or string.format('[BotLoot] %s', text), channel)
        end

        -- what the launcher set at this start (bots_life.lua reads it once, at the start)
        local okLife, life = pcall(require, 'modules/custom/lua/bots_life')
        local cfg = okLife and type(life) == 'table' and type(life.config) == 'function' and life.config() or nil
        local launcherPass = type(cfg) ~= 'table' or cfg.passLoot ~= false
        if launcherPass ~= (m == 'pass') then
            player:printToPlayer(string.format('[BotLoot] This lasts until the server restarts. To keep it, turn "Bots pass all loot" %s in the launcher.',
                launcherPass and 'off' or 'on'), channel)
        end

        -- (2026-12-16, plans) the Friends tab shows it (bots.lua; nothing without plans)
        if xi.bots and type(xi.bots.friendSettings) == 'function' then
            pcall(xi.bots.friendSettings, player)
        end
    end

    xi.module.registerCommand('botloot', command)
end

if xi.bots and type(xi.bots.onTick) == 'function' then
    L.extend(xi.bots, 'onTick', 'loot', function(onTick, ...)
        local ok, err = timed('loot', lootTick)
        if not ok then
            -- (an error leaves the pool to the server, as with the launcher switch off today)
            L.log('loot', string.format('error: %s', tostring(err)))
        end

        return onTick(...)
    end)
else
    L.log('loot', 'xi.bots.onTick not found: lotting not installed')
end
