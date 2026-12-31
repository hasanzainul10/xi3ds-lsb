-----------------------------------
-- Bot players: keep gear for every job a bot can play (handoff L3, fixes B19). Loads after
-- bots_live.lua (modules/init.txt). Mode: bots_live.lua L.FEATURES.keep ('off' / 'watch' / 'on').
-- This is a bug fix, so it applies under every growth setting (not only Live).
--
-- B19: GR.useful (bots_gear.lua) decides what a bot may sell - to a shop when its bag is full (makeRoom) and on the
-- auction house / bazaar (bots_craft.lua keeps -> sellables). It only looks at the job the bot is playing NOW, so a
-- MNK 19 levelling THF sold its Cesti and Bone Earring, and a WHM 20 levelling RDM listed its whole WHM set.
--
-- New rule: a piece is worth keeping when, for ANY job the bot can play (the six starting jobs + unlocked jobs), it is
-- in that job's gear list (bots_gear_data.lua) and no other piece the bot owns beats it there: same slot, a level no
-- higher than max(this piece's level, the job's level), and a score at least as good. Rings and earrings keep two.
-- So outgrown gear still goes once something better is owned, but a job not levelled yet keeps the low-level pieces
-- it will need (a Wax Sword stays while a sword job is at level 1 and owns no better sword).
-- Logs (grep "[bots-live] keep"): every piece the old rule would have let go and the new one keeps (once per bot and
-- piece per hour), and every piece the new rule lets go that the old one kept.
-----------------------------------
local L = require('modules/custom/lua/bots_live')
if L.keepInstalled then
    return
end

L.FEATURES.keep = L.FEATURES.keep or 'on'

local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')
pcall(require, 'modules/custom/lua/bots_gear_more') -- (2026-12-27) the optional jobs' lists and scores, laid over the tables
local okD, DATA = pcall(require, 'modules/custom/lua/bots_gear_data')
if
    not okG or
    type(GR) ~= 'table' or
    type(GR.useful) ~= 'function' or
    not okD or
    type(DATA) ~= 'table'
then
    L.log('keep', 'bots_gear.lua / bots_gear_data.lua not found or changed: keep rule not installed')
    return
end

L.keepInstalled = true

local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
local PAIR = { [11] = true, [12] = true, [13] = true, [14] = true } -- (earrings, rings: two may be worn)
local bit = bit or require('bit')
-- (D1/D3) the gear value table built from players' gear sets (handoff L6, data/bots_gear_value.lua in modules/custom/lua):
-- [itemId] = { [job] = { weight 3 strong / 2 likely / 1 inferred, situations, rank } }
local okV, VALUE = pcall(require, 'modules/custom/lua/bots_gear_value')
if not okV or type(VALUE) ~= 'table' then
    VALUE = {}
end

local OUTGROWN = 20 -- a weight-2 piece stays kept until the job is this many levels above the item
local LOG_GAP = 3600

-- (2026-12-02) ALL gear, not only upstream's shopping lists: bots_gear_index.lua (tools/gen_gear_index.py) scores every
-- piece up to level 75 for every job that can wear it (upstream's formula, raised where real players' sets disagree).
-- bots_gear_data.lua names only about 250 pieces sold on the auction market: on it alone, drops, Ex/Rare gear, quest
-- rewards, AF and starting weapons were invisible (and the Onion weapons were thrown away). Without the index file
-- the shopping lists are used, as before.
local okI, INDEX = pcall(require, 'modules/custom/lua/bots_gear_index')
if not okI or type(INDEX) ~= 'table' then
    INDEX = nil
    L.log('keep', 'bots_gear_index.lua not found: the keep rule sees only the gear lists (about 250 pieces)')
end

local JOB_ID = {}
for i, j in ipairs(JOBS) do
    JOB_ID[j] = i
end

-- (2026-12-27) The optional jobs. JOBS stays the era's 18: the rules that look at "every job" (is this gear at all? how
-- many copies?) go on asking those, so nothing a bot keeps or sells today changes. A bot that IS on one of the four,
-- or has one while its switch is on, gets its own lists and scores (bots_gear_more.lua) through jobNameOf / OPTIONAL.
local OPTIONAL = { [19] = 'DNC', [20] = 'SCH', [21] = 'GEO', [22] = 'RUN' }
for id, name in pairs(OPTIONAL) do
    JOB_ID[name] = id
end

local function optionalOpen(id)
    local okB, botJobs = pcall(require, 'modules/custom/lua/bots_jobs')
    return okB and type(botJobs) == 'table' and type(botJobs.open) == 'function' and botJobs.open(id) == true
end

local function jobNameOf(id)
    return JOBS[id] or (OPTIONAL[id] ~= nil and optionalOpen(id) and OPTIONAL[id]) or nil
end

-- slot groups an item fits, by the game's equip slots: main 0, sub 1 (shields; katanas for a ninja), ranged 2, ammo 3,
-- head 4 ... waist 10, ears 11 (two), rings 13 (two), back 15
local GROUP_MASKS = { { 2, 4 }, { 3, 8 }, { 4, 16 }, { 5, 32 }, { 6, 64 }, { 7, 128 }, { 8, 256 }, { 9, 512 }, { 10, 1024 }, { 11, 6144 }, { 13, 24576 }, { 15, 32768 } }
local function groupsOf(e, job)
    local mask, out = e[2], {}
    if bit.band(mask, 1) ~= 0 then
        out[#out + 1] = 0
    end

    -- sub slot: shields, a ninja's off-hand katana, and (loot survey: never kept or worn before) grips and straps, the
    -- sub-slot pieces for a two-handed weapon (sub slot only, no main hand, no shield)
    local subOnly = bit.band(mask, 2) ~= 0 and bit.band(mask, 1) == 0
    if e[3] == 1 or subOnly or (job == 'NIN' and bit.band(mask, 2) ~= 0 and bit.band(mask, 1) ~= 0) then
        out[#out + 1] = 1
    end

    for _, g in ipairs(GROUP_MASKS) do
        if bit.band(mask, g[2]) ~= 0 then
            out[#out + 1] = g[1]
        end
    end

    return out
end

-- entriesFor(job, itemId) = { { slot, level, score }, ... } (an item can fit several slots); built on demand
local fromLists = {}
local function listsOf(job)
    fromLists[job] = {}
    for slot, list in pairs(DATA[job] or {}) do
        for _, e in ipairs(list) do
            local t = fromLists[job][e[1]] or {}
            t[#t + 1] = { slot = slot, level = e[2], score = e[3] }
            fromLists[job][e[1]] = t
        end
    end
end

for _, job in ipairs(JOBS) do
    listsOf(job)
end

for _, job in pairs(OPTIONAL) do
    listsOf(job)
end

local NONE = {}
local cache = {} -- [job][itemId]
local function entriesFor(job, itemId)
    if not INDEX then
        return fromLists[job] and fromLists[job][itemId] or NONE
    end

    cache[job] = cache[job] or {}
    local c = cache[job][itemId]
    if c then
        return c
    end

    local e = INDEX[itemId]
    local score = e and e[6][JOB_ID[job]]
    c = NONE
    -- (2026-12-03) a fishing rod is no gear choice (the index scores rods in the ranged slot for every job): not kept,
    -- wanted, bought or compared by these rules (as gear it is never sold; bots_craft's fishing keeps its own rod)
    if score and not (type(L.isRod) == 'function' and L.isRod(itemId)) then
        c = {}
        for _, g in ipairs(groupsOf(e, job)) do
            c[#c + 1] = { slot = g, level = e[1], score = score, dummy = e[7] == 1 }
        end
    end

    cache[job][itemId] = c
    return c
end

L.gearIndex = INDEX
L.entriesFor = entriesFor

-- (2026-12-02 session A, the user: Inferno Sabots +1 - DEF and MP - is no Thief piece) how good the best piece is that a
-- job could wear in a slot at a level: the best score among the pieces of that level or up to BAND levels below it.
-- A true upgrade must reach UPGRADE_FIT of it: a sensible pick for that job, not just better than what the bot owns.
L.UPGRADE_FIT = L.UPGRADE_FIT or 0.7
local BAND = 5
local bestCache = {} -- ['job:slot'] = { [level] = best score }
local function bestNear(job, slot, level)
    local key = job .. ':' .. tostring(slot)
    local t = bestCache[key]
    if not t then
        local base = {}
        for id in pairs(INDEX or {}) do
            for _, e in ipairs(entriesFor(job, id)) do
                if e.slot == slot and not e.dummy and e.score > (base[e.level] or 0) then
                    base[e.level] = e.score
                end
            end
        end

        t = {}
        for lvl = 1, 99 do
            local b = 0
            for l = math.max(1, lvl - BAND), lvl do
                b = math.max(b, base[l] or 0)
            end
            t[lvl] = b
        end

        bestCache[key] = t
    end

    return t[math.max(1, math.min(99, level or 1))] or 0
end

L.bestNear = bestNear

-- (2026-12-02, the user: true top-end gear is saved for the future) top tier: a players' core piece for any job, or
-- Rare/Ex gear of level 50 and up (gear index field 8). Whoever owns it keeps it, whatever its jobs: never sold (shop,
-- auction house, bazaar) nor thrown away. A friend may make that job a favorite later.
function L.isTopTier(id)
    local e = INDEX and INDEX[id]
    return e ~= nil and e[8] == 1
end

xi.botsGearTopTier = L.isTopTier

-- the jobs whose gear it keeps, with their level: with favorite jobs on (bots_live_favorites.lua), its current main
-- job and its favorites only; otherwise every job it can play (the L3 rule)
local function playable(bot)
    local out = {}
    local only = L.fav and L.fav.keepJobs(bot)
    if only then
        for _, id in ipairs(only) do
            local ok, lvl = pcall(function()
                return bot:getJobLevel(id)
            end)

            local name = jobNameOf(id)
            if name then
                out[#out + 1] = { job = name, id = id, level = (ok and tonumber(lvl)) or 1 }
            end
        end

        return out
    end

    for id, job in ipairs(JOBS) do
        local has = id <= 6
        if not has then
            local ok, h = pcall(function()
                return bot:hasJob(id)
            end)

            has = ok and h
        end

        if has then
            local ok, lvl = pcall(function()
                return bot:getJobLevel(id)
            end)

            out[#out + 1] = { job = job, id = id, level = (ok and tonumber(lvl)) or 1 }
        end
    end

    -- (2026-12-27) an optional job it has, while its switch is on
    for id = 19, 22 do
        local name = jobNameOf(id)
        local okH, h = pcall(function()
            return bot:hasJob(id)
        end)
        if name and okH and h then
            local okL, lvl = pcall(function()
                return bot:getJobLevel(id)
            end)

            out[#out + 1] = { job = name, id = id, level = (okL and tonumber(lvl)) or 1 }
        end
    end

    return out
end

-- everything it owns (bag, wardrobes + worn), briefly cached: makeRoom and sellables ask once per item
local owned = {} -- [botId] = { at, set = { [itemId] = count } }
local function ownedSet(bot)
    local id = bot:getID()
    local c = owned[id]
    if c and os.time() - c.at < 2 then -- (os.time: os.clock is CPU time on Linux; review 2026-12-01)
        return c.set, c.play, c
    end

    local set = {}
    -- (L10) the bag and Wardrobes 1-7 (gear lives there once bots_inventory.lua moves it), one getItems call per bag
    -- (2026-12-02) and the Mog Safe and Mog Case: a better piece in storage still makes a worse spare surplus
    for _, c in ipairs({ xi.inv.INVENTORY, xi.inv.MOG_SAFE, xi.inv.MOG_CASE, xi.inv.WARDROBE, xi.inv.WARDROBE_2, xi.inv.WARDROBE_3, xi.inv.WARDROBE_4, xi.inv.WARDROBE_5, xi.inv.WARDROBE_6, xi.inv.WARDROBE_7 }) do
        local okI, items = pcall(function()
            return bot:getItems(c)
        end)

        for _, item in ipairs((okI and items) or {}) do
            local okR, n, q = pcall(function()
                return item:getID(), item:getQuantity()
            end)

            if okR and n and n ~= 0 and n ~= xi.item.GIL then
                set[n] = (set[n] or 0) + (q or 1)
            end
        end
    end

    for slot = 0, 15 do
        local ok, e = pcall(function()
            return bot:getEquipID(slot)
        end)

        if ok and e and e ~= 0 then
            set[e] = math.max(set[e] or 0, 1)
        end
    end

    local play = playable(bot) -- (cached with the bag: makeRoom / sellables ask once per item)
    -- (2026-12-27) keep / any: this bag's answers (keepFor, L.usefulAnyJob), kept as long as the bag itself
    c = { at = os.time(), set = set, play = play, keep = {}, any = {} }
    owned[id] = c
    return set, play, c
end

local function reqLevel(itemId)
    local ok, lvl = pcall(function()
        return GetReadOnlyItem(itemId):getReqLvl()
    end)

    return (ok and tonumber(lvl)) or 0
end

-- the job (and why) this piece is worth keeping for, or nil; also the value table's weight for that job (0 if none)
local function findKeep(bot, itemId, jobs)
    local set, play = ownedSet(bot)
    play = jobs or play
    -- (D3) players' gear sets first: a core piece (weight 3) for one of its jobs is always kept, whatever the level gap
    -- (2026-12-02: something it owns; the 10-level window is for lotting); a likely one (2) until it is outgrown.
    -- (2026-12-04, the user) whatever level it needs: a bot never sells gear it will wear later, a gift for much later
    -- included
    local need = reqLevel(itemId)
    for _, p in ipairs(play) do
        local v = VALUE[itemId] and VALUE[itemId][p.id]
        if
            v and
            (v[1] == 3 or (v[1] == 2 and need + OUTGROWN >= p.level))
        then
            return p.job, string.format('%s Lv%d, players\' %s set piece (item Lv%d)', p.job, p.level, v[1] == 3 and 'core' or 'likely', need), v[1], p.id
        end
    end

    -- (fuzz test: 61 core pieces of non-favorite jobs sold when storage ran short) a core piece for ANY job it has
    -- levelled past 1 is always kept, not only for its current job and favorites (only when no job list is given)
    if VALUE[itemId] and not jobs then
        for jobId, v in pairs(VALUE[itemId]) do
            if v[1] == 3 and JOBS[jobId] then
                local okL, lvl = pcall(function()
                    return bot:getJobLevel(jobId)
                end)
                lvl = (okL and tonumber(lvl)) or 0
                if lvl > 1 or jobId == bot:getMainJob() then
                    return JOBS[jobId], string.format('%s Lv%d, players\' core set piece (item Lv%d)', JOBS[jobId], lvl, need), 3, jobId
                end
            end
        end
    end

    for _, p in ipairs(play) do
        for _, mine in ipairs(entriesFor(p.job, itemId)) do
            local cap = math.max(mine.level, p.level)
            -- (best now, or the best it grows into at any later level: 2026-12-04, the user)
            local better, enough = 0, PAIR[mine.slot] and 2 or 1
            for otherId, n in pairs(set) do
                if better >= enough then
                    break
                end

                if otherId ~= itemId then
                    for _, o in ipairs(entriesFor(p.job, otherId)) do
                        -- (review) a strictly better piece, or an equal one with a lower item id: two equal pieces must not
                        -- each count as "better" than the other (both would be sold)
                        -- (fuzz test: a Judge's Sword made real knuckles surplus) a placeholder weapon (base relic, delay
                        -- 999) is never the better piece
                        if not o.dummy and o.slot == mine.slot and o.level <= cap and (o.score > mine.score or (o.score == mine.score and otherId < itemId)) then
                            better = better + n
                        end
                    end
                end
            end

            if better < enough then
                return p.job, string.format('%s Lv%d, slot %d, item Lv%d', p.job, p.level, mine.slot, mine.level), 0, p.id
            end
        end
    end

    return nil
end

-- (2026-12-27, krazy's FFXI-4001: the map server stood still in this rule while bots tidied their bags) one tidy asks
-- about the same piece many times, and each answer goes through everything the bot owns: the answer is kept with the bag
local function keepFor(bot, itemId, jobs)
    if jobs then
        return findKeep(bot, itemId, jobs)
    end

    local _, _, bag = ownedSet(bot)
    local known = bag.keep[itemId]
    if not known then
        known = { findKeep(bot, itemId) }
        bag.keep[itemId] = known
    end

    return known[1], known[2], known[3], known[4]
end

local logged = {} -- ['bot:item:what'] = os.time()
local function note(bot, itemId, what, why)
    local key = string.format('%d:%d:%s', bot:getID(), itemId, what)
    if (logged[key] or 0) + LOG_GAP > os.time() then
        return
    end

    logged[key] = os.time()
    L.log('keep', string.format('%s %s item %d (%s) [main %s Lv%d]', bot:getName(), what, itemId, why or '-',
        L.jobName(bot) or '?', bot:getMainLvl()))
end

L.extend(GR, 'useful', 'keep', function(useful, bot, id, ...)
    -- (review) a player's gift or an item a goal needs (bots_inventory.lua INV.needOf) is never sold, by any seller
    -- (2026-12-02 test plan: with keep and inventory both off, upstream's answer stands unchanged)
    local INV = xi.botsInventory
    -- (2026-12-03 review: watch must change nothing) with keep or inventory on
    if type(INV) == 'table' and type(INV.needOf) == 'function' and (L.mode('keep') == 'on' or L.mode('inventory') == 'on') then
        local okN, need = pcall(INV.needOf, bot, id)
        if okN and need > 0 then
            return true
        end
    end

    local old = useful(bot, id, ...)
    local mode = L.mode('keep')
    if mode == 'off' then
        return old
    end

    -- (2026-12-03 review) a fishing rod is out of the gear rules (entriesFor): kept, never sold (a fishing trip would
    -- buy it again)
    if mode == 'on' and L.isRod(id) then
        return true
    end

    -- (2026-12-02 review, the user) its supplies (bots_live_fixes.lua L.keepsSupply): Shihei and ammo it uses now or for a
    -- favorite Ninja / Ranger / Corsair job, kept whatever the job lists rank them (a gun's bullets rank below arrows,
    -- and a Warrior's lists don't rank its put-away Ranger's arrows at all)
    if type(L.keepsSupply) == 'function' then
        local okS, keeps = pcall(L.keepsSupply, bot, id)
        if okS and keeps then
            return true
        end
    end

    -- top tier: its kept copies (one, two of an earring or ring) are never sold, by any seller; a spare beyond them is
    -- an ordinary valuable item (2026-12-02, the user: no hoarding of copies), sold on the auction house where it can
    if mode == 'on' and L.isTopTier(id) then
        local set = ownedSet(bot)
        return (set[id] or 0) <= L.gearCopies(id)
    end

    -- not gear any job list knows (tools, materials...): another rule's answer stands (e.g. ninja tools, bots_live_fixes)
    local known = VALUE[id] ~= nil
    for _, j in ipairs(JOBS) do
        if entriesFor(j, id)[1] then
            known = true
            break
        end
    end

    if not known then
        -- (2026-12-04 review) non-gear: upstream's answer stands. What the inventory rules keep reaches every seller as a
        -- count through xi.bots.keepAmount (bots_live_inventory.lua, inventory 'on'); answering 'useful' here kept every
        -- copy of it (in watch too), and with inventory on no non-gear item was ever sold or listed
        return old
    end

    local okJ, job, why = pcall(keepFor, bot, id)
    if not okJ then
        return old -- (never break selling over an error here)
    end

    local new = job ~= nil
    -- (2026-12-02 log review) gear of its storage tier (another levelled job, a players' set piece, levelling gear) is
    -- kept while its storage has room, for upstream's sellers too (bots_inventory.lua keepAmount does the same)
    if not new and mode == 'on' then
        local okS, free = pcall(function()
            return INV and type(INV.storageFree) == 'function' and INV.storageFree(bot)
        end)
        local okA, any = pcall(L.usefulAnyJob, bot, id)
        if okS and free and free >= (INV.STORE_MIN or 20) and okA and any then
            new = true
            why = 'storage tier'
        end
    end

    -- (2026-12-02, the user) the storage tier's "keeps" line was 76% of the log: quiet unless L.LOG_STORAGE_TIER
    if new and not old and (why ~= 'storage tier' or L.LOG_STORAGE_TIER) then
        note(bot, id, mode == 'on' and 'keeps' or 'WOULD keep', why)
    elseif old and not new then
        note(bot, id, mode == 'on' and 'lets go' or 'WOULD let go', 'old rule kept it')
    end

    if mode == 'on' then
        return new
    end

    return old
end)

-- (D1, for bots_live_loot.lua) how much a bot wants a piece of gear for its jobs: nil, or { rank = 3 its current job /
-- 2 its focus / 1 another favorite (bots_live_favorites.lua; 1 for any job it plays without it), weight = the value
-- table's 3 / 2 (0: only the stat lists), job = job id }
function L.gearClaim(bot, id)
    if L.mode('keep') ~= 'on' then
        return nil
    end

    -- (loot survey: a PLD 75 passed on Ragnarok, a core WAR piece, because only the first job named was asked and
    -- WAR 60 was too far below it) every kept job is asked on its own; the best claim whose level window passes wins.
    -- No claim on a piece that job can't wear for more than 10 levels yet (review 3, M2); one it can wear now ranks
    -- above one it has to grow into (weight + 4: still below the next job rank, which counts 10).
    local _, play = ownedSet(bot)
    local need = reqLevel(id)
    local best
    for _, p in ipairs(play) do
        local okJ, job, _, weight = pcall(keepFor, bot, id, { p })
        if okJ and job and need <= p.level + 10 then
            local rank = 1
            if L.fav then
                rank = L.fav.rank(bot, p.id)
            elseif p.id == bot:getMainJob() then
                rank = 3
            end

            local w = (weight or 0) + (need <= p.level and 4 or 0)
            if rank > 0 and (not best or rank > best.rank or (rank == best.rank and w > best.weight)) then
                best = { rank = rank, weight = w, job = p.id }
            end
        end
    end

    return best
end

-- (2026-12-02, the user) future use: gear no kept job of this bot claims (L.gearClaim comes first), but that it would
-- keep: top tier (any bot with room), or gear for a job it has levelled / a players' set piece / the best of its level
-- bracket (its storage tier, only while its storage has room). Bots that have levelled a job that can wear it come
-- first, the nearer its level the better; top tier above the rest. Returns { top, sub } or nil.
function L.futureClaim(bot, id)
    if L.mode('keep') ~= 'on' or not INDEX or not INDEX[id] then
        return nil
    end

    local e = INDEX[id]
    local top = e[8] == 1
    if not top then
        local okU, any = pcall(L.usefulAnyJob, bot, id)
        local INV = xi.botsInventory
        local okS, free = pcall(function()
            return INV and INV.storageFree and INV.storageFree(bot)
        end)
        if not (okU and any) or not (okS and free and free >= (INV.STORE_MIN or 20)) then
            return nil
        end
    end

    local near = nil
    for jobId, score in pairs(e[6]) do
        local okL, lvl = pcall(function()
            return bot:getJobLevel(jobId)
        end)
        lvl = (okL and tonumber(lvl)) or 0
        if score and lvl > 1 then
            local d = 20 - math.min(20, math.abs(e[1] - lvl))
            near = math.max(near or 0, d)
        end
    end

    local sub = (near and (20 + near) or 0) + (top and 50 or 0)
    return { top = top, sub = sub }
end

-- (2026-12-02, the user: bots seek the gear they need, like players, and let the rest go) a TRUE upgrade for one of its
-- jobs (its current job and favorites): the piece beats what it owns for that slot, by the full index, at the level it
-- can wear it (the piece's level, or the job's level if higher; any level gap: players want gear for later too).
-- Earrings and rings: it must beat the second best (two are worn). Placeholder weapons never count. Returns nil or
-- { job = id, rank = 3 its current job / 2 focus / 1 another favorite, now = wearable now, level = the piece's level,
-- gain = score gained, rel = gain / the score it replaces (1 when the slot is empty), top = top tier }; the best by rank,
-- then wearable now, then gain.
-- anyFit: skip the UPGRADE_FIT rule (the market: a piece better than what it owns is worth buying even when the best of
-- its level is far stronger, e.g. NM drops; the fit rule is for what it asks for in the pool)
function L.upgradeFor(bot, id, anyFit)
    if not INDEX or not INDEX[id] then
        return nil
    end

    -- (2026-12-03 play test: "iron arrow!! upgrade for my thief") ammo is no upgrade without a weapon it fits
    if type(L.isAmmo) == 'function' and L.isAmmo(id) and type(L.canShoot) == 'function' then
        local okS, can = pcall(L.canShoot, bot, id)
        if okS and not can then
            return nil
        end
    end

    local set, play = ownedSet(bot)
    local best
    for _, p in ipairs(play) do
        local rank = 1
        if L.fav then
            rank = L.fav.rank(bot, p.id)
        elseif p.id == bot:getMainJob() then
            rank = 3
        end

        for _, mine in ipairs(rank > 0 and entriesFor(p.job, id) or NONE) do
            -- (a sensible pick for the job at its level: UPGRADE_FIT of the best piece there)
            if not mine.dummy and (anyFit or mine.score >= L.UPGRADE_FIT * bestNear(p.job, mine.slot, mine.level)) then
                local cap = math.max(mine.level, p.level)
                local scores = {}
                for otherId, n in pairs(set) do
                    for _, o in ipairs(entriesFor(p.job, otherId)) do
                        if not o.dummy and o.slot == mine.slot and o.level <= cap then
                            for _ = 1, math.min(n, 2) do
                                scores[#scores + 1] = o.score
                            end
                        end
                    end
                end

                table.sort(scores, function(x, y)
                    return x > y
                end)

                local replaces = scores[PAIR[mine.slot] and 2 or 1] or 0
                if mine.score > replaces + 0.01 then
                    local u = { job = p.id, rank = rank, now = mine.level <= p.level, level = mine.level, gain = mine.score - replaces,
                        rel = replaces > 0 and (mine.score - replaces) / replaces or 1, top = L.isTopTier(id), slot = mine.slot }
                    if
                        not best or
                        u.rank > best.rank or
                        (u.rank == best.rank and u.now and not best.now) or
                        (u.rank == best.rank and u.now == best.now and u.gain > best.gain)
                    then
                        best = u
                    end
                end
            end
        end
    end

    return best
end

-- (D3) how many copies of a kept piece are worth having: 2 for earrings and rings, else 1 (bots_inventory.lua)
function L.gearCopies(id)
    local copies = 1
    for _, j in ipairs(JOBS) do
        for _, e in ipairs(entriesFor(j, id)) do
            if e.slot == xi.slot.AMMO then
                return math.huge -- (review) ammunition: the whole stack (it is used up)
            end

            if PAIR[e.slot] then
                copies = 2
            end
        end
    end

    return copies
end

xi.botsGearCopies = L.gearCopies

-- ---- dressing (2026-12-02, the user: bots must consider all gear) ------------------------------------------------
-- Upstream's gear check wears only pieces from its shopping lists, so a bot never wore a drop, AF, a quest reward or its
-- starting weapon. After that check this wears, in every slot, the best piece it carries for its current job (bag and
-- Wardrobes 1-7) by the full index, when it beats what it has on; the game's own canEquipItem (job and level) has the
-- last word. Left alone: placeholder weapons (base relics), pieces that cover another slot. Ranged weapons have their
-- own step (the ammo slot), ammo too (the refill).
-- A two-handed weapon wins over a shield. Earrings and rings: the best two of each.
-- (2026-12-02 storage review) a piece in the Mog Case (usable anywhere) comes to the bag, to be worn: the game equips
-- only from the bag and the wardrobes. Keeps 2 bag slots free. True when it moved.
function L.fromCase(bot, caseSlot)
    if type(BotMoveItem) ~= 'function' or not caseSlot then
        return false
    end

    local okF, free = pcall(function()
        return bot:getFreeSlotsCount()
    end)

    if not okF or (tonumber(free) or 0) < 2 then
        return false
    end

    local ok, moved = pcall(BotMoveItem, bot:getID(), xi.inv.MOG_CASE, caseSlot, xi.inv.INVENTORY, 1)
    return ok and moved == true
end

local CARRY = { xi.inv.INVENTORY, xi.inv.WARDROBE, xi.inv.WARDROBE_2, xi.inv.WARDROBE_3, xi.inv.WARDROBE_4,
    xi.inv.WARDROBE_5, xi.inv.WARDROBE_6, xi.inv.WARDROBE_7 }
local DRESS_SLOTS = { 0, 1, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15 }

-- (2026-12-03) fishing rods go in the ranged slot and the index scores them for every job: never worn as a weapon
local rodCache = {}
function L.isRod(id)
    local c = rodCache[id]
    if c == nil then
        local ok, skill = pcall(function()
            return GetReadOnlyItem(id):getSkillType()
        end)
        c = ok and skill == 48 or false -- (fishing)
        rodCache[id] = c
    end

    return c
end

local function scoreOf(job, id)
    local e = INDEX and INDEX[id]
    return e and e[6][JOB_ID[job]] or nil
end

function L.dress(bot)
    if not INDEX or L.mode('keep') ~= 'on' then
        return 0
    end

    local job = jobNameOf(bot:getMainJob())
    local lvl = bot:getMainLvl()
    if not job then
        return 0
    end

    -- what it carries that its job could wear: { id, c (container), slot, score, groups }. (2026-12-02 storage review)
    -- The Mog Case too: kept gear goes there when the wardrobes are full; such a piece comes to the bag to be worn.
    local cands = {}
    local scan = { unpack(CARRY) }
    if type(BotMoveItem) == 'function' then
        scan[#scan + 1] = xi.inv.MOG_CASE
    end

    for _, c in ipairs(scan) do
        local ok, items = pcall(function()
            return bot:getItems(c)
        end)
        for _, it in ipairs((ok and items) or {}) do
            pcall(function()
                local id = it:getID()
                local e = id and INDEX[id]
                local s = e and e[6][JOB_ID[job]]
                if s and e[1] <= lvl and e[4] == 0 and e[7] ~= 1 and it:state() == xi.itemState.FREE and not L.isRod(id) then
                    local okS, at = pcall(function()
                        return it:getSlotID()
                    end)
                    cands[#cands + 1] = { id = id, c = c, slot = okS and at or nil, score = s, groups = groupsOf(e, job), two = e[5] == 1,
                        shield = e[3] == 1, grip = e[3] ~= 1 and bit.band(e[2], 1) == 0 and bit.band(e[2], 2) ~= 0 }
                end
            end)
        end
    end

    table.sort(cands, function(x, y)
        return x.score > y.score
    end)

    local function worn(slot)
        local ok, id = pcall(function()
            return bot:getEquipID(slot)
        end)
        return (ok and tonumber(id)) or 0
    end

    local changed, used = 0, {}
    local function tryWear(cand, slot)
        local before = worn(slot)
        local fromCase = cand.c == xi.inv.MOG_CASE
        if not pcall(function()
            if bot:canEquipItem(cand.id, true) then
                -- (the game equips only from the bag and the wardrobes: a piece in the Mog Case comes to the bag first)
                if fromCase then
                    if not L.fromCase(bot, cand.slot) then
                        return
                    end

                    cand.c = xi.inv.INVENTORY
                end

                if slot == 0 and cand.two and worn(1) ~= 0 then
                    bot:unequipItem(1) -- (a shield cannot stay with a two-handed weapon, as upstream's wear())
                end

                bot:equipItem(cand.id, cand.c, slot)
            end
        end) then
            return false
        end

        if worn(slot) == cand.id and before ~= cand.id then
            used[cand] = true
            changed = changed + 1
            L.log('keep', string.format('%s wears item %d (slot %d) instead of %d: better for %s Lv%d%s', bot:getName(), cand.id, slot, before, job, lvl,
                fromCase and ' (from its Mog Case)' or ''))
            return true
        end

        return false
    end

    for _, slot in ipairs(DRESS_SLOTS) do
        local group = slot
        local mainTwo = slot == 1 and INDEX[worn(0)] and INDEX[worn(0)][5] == 1
        do
            local pair = slot == 11 or slot == 13
            local wornNow = pair and { worn(slot), worn(slot + 1) } or { worn(slot) }
            -- a worn piece the index doesn't know (or can't score for this job) is left on
            local floor = {}
            for k, id in ipairs(wornNow) do
                floor[k] = id == 0 and -1 or scoreOf(job, id) or math.huge
            end

            for k = 1, #wornNow do
                local s = pair and slot + k - 1 or slot
                for _, cand in ipairs(cands) do
                    if not used[cand] then
                        local fits = false
                        for _, g in ipairs(cand.groups) do
                            fits = fits or g == group
                        end

                        -- (the sub slot: a grip goes with a two-handed weapon, a shield or katana with a one-handed one)
                        if slot == 1 and fits then
                            fits = (mainTwo and cand.grip) or (not mainTwo and not cand.grip)
                        end

                        -- (the weakest worn piece of a pair is replaced first)
                        local weakest = pair and ((floor[1] <= (floor[2] or math.huge)) and 1 or 2) or 1
                        if fits and cand.score > floor[weakest] + 0.001 then
                            local target = pair and (slot + weakest - 1) or s
                            if tryWear(cand, target) then
                                floor[weakest] = cand.score
                            end

                            break
                        elseif fits then
                            break -- (the best that fits doesn't beat it: nothing will)
                        end
                    end
                end
            end
        end
    end

    -- (2026-12-03 play test: a won Shortbow and Silver Gun went to the wardrobe, never worn) the ranged slot: the best
    -- ranged piece it carries for its job (a Bard's instruments are scored for BRD only), when it beats the one on. The
    -- server (charutils EquipItem) takes the ammo-slot item off only when that item is itself a weapon (arrows, bullets,
    -- throwing ammo) of another kind; a stat piece there always stays. On such a clash the ranged piece goes on for the
    -- jobs it is the tool of (RNG, COR, BRD: fitting ammo goes on below); any other job keeps its ammo and the piece waits.
    local function clashes(ammoId, candId)
        local okW, weapon = pcall(function()
            return GetReadOnlyItem(ammoId):isType(xi.itemType.WEAPON)
        end)
        if not (okW and weapon) then
            return false
        end

        local skill, sub
        if type(L.rangedKindOf) == 'function' then
            skill, sub = L.rangedKindOf(candId)
        end

        return not (skill and type(L.ammoFits) == 'function' and L.ammoFits(ammoId, skill, sub))
    end

    do
        -- (a rod upstream's fishing left on counts as an empty slot; while it fishes - its fishing pose - the slot is left)
        local wornR = worn(xi.slot.RANGED)
        local rodOn = wornR ~= 0 and L.isRod(wornR)
        local okA, anim = pcall(function()
            return bot:getAnimation()
        end)
        local fishing = rodOn and okA and (anim == 38 or anim == 39)
        local floorR = (wornR == 0 or rodOn) and -1 or scoreOf(job, wornR) or math.huge
        for _, cand in ipairs(fishing and {} or cands) do
            local fits = false
            for _, g in ipairs(cand.groups) do
                fits = fits or g == xi.slot.RANGED
            end

            if fits and not used[cand] then
                if cand.score > floorR + 0.001 then
                    local ammo = worn(xi.slot.AMMO)
                    -- (2026-12-03 review: a Ranger swapped its bow and arrows for a won crossbow it had no bolts for) a
                    -- Ranger or Corsair takes a clashing weapon only when it carries ammo for it
                    local function carriesAmmoFor(id)
                        local skill, sub
                        if type(L.rangedKindOf) == 'function' then
                            skill, sub = L.rangedKindOf(id)
                        end

                        if not skill or type(L.ammoFits) ~= 'function' then
                            return true
                        end

                        for _, c in ipairs(CARRY) do
                            local okI, items = pcall(function()
                                return bot:getItems(c)
                            end)
                            for _, it in ipairs((okI and items) or {}) do
                                local okF, fits = pcall(function()
                                    return L.ammoFits(it:getID(), skill, sub)
                                end)
                                if okF and fits then
                                    return true
                                end
                            end
                        end

                        return false
                    end

                    -- (2026-12-03 review: with only "carries ammo" a better crossbow never went on - ammo is bought for
                    -- the weapon worn) in town, ammo an NPC sells for it that it can afford (a dozen rounds) also does:
                    -- the restock that follows buys it
                    local function canBuyAmmoFor(id)
                        local skill, sub
                        if type(L.rangedKindOf) == 'function' then
                            skill, sub = L.rangedKindOf(id)
                        end

                        if not skill or type(L.bestAmmo) ~= 'function' then
                            return false
                        end

                        local okT, town = pcall(function()
                            return xi.botsInventory and xi.botsInventory.inTown(bot)
                        end)
                        local okB, aid, price = pcall(L.bestAmmo, bot, skill, sub)
                        return okT and town and okB and aid ~= nil and bot:getGil() >= (tonumber(L.KEEP_GIL) or 500) + 12 * price
                    end

                    local go = ammo == 0 or not clashes(ammo, cand.id) or job == 'BRD' or
                        ((job == 'RNG' or job == 'COR') and (carriesAmmoFor(cand.id) or canBuyAmmoFor(cand.id)))
                    if go then
                        tryWear(cand, xi.slot.RANGED)
                    end
                end

                break -- (the best ranged piece decides; a weaker one never beats what the best couldn't)
            end
        end
    end

    -- (2026-12-02, the user: rangers and corsairs need their ammo) an empty ammo slot: the best stack it carries that fits
    -- its ranged weapon (bots_live_fixes.lua L.ammoFits: any other kind would take the weapon off)
    if worn(xi.slot.AMMO) == 0 and type(L.ammoKind) == 'function' then
        local skill, sub = L.ammoKind(bot)
        if skill then
            local pick, pickC, pickLvl
            for _, c in ipairs(scan) do
                local ok, items = pcall(function()
                    return bot:getItems(c)
                end)
                for _, it in ipairs((ok and items) or {}) do
                    pcall(function()
                        local id = it:getID()
                        local e = INDEX and INDEX[id]
                        local lvl = e and e[1] or 1
                        if c ~= xi.inv.MOG_CASE and L.ammoFits(id, skill, sub) and lvl <= bot:getMainLvl() and it:state() == xi.itemState.FREE and
                            (not pick or lvl > pickLvl) then
                            pick, pickC, pickLvl = id, c, lvl
                        end
                    end)
                end
            end

            if pick then
                pcall(function()
                    bot:equipItem(pick, pickC, xi.slot.AMMO)
                end)
                if worn(xi.slot.AMMO) == pick then
                    changed = changed + 1
                    L.log('keep', string.format('%s puts on ammo %d (its ammo slot was empty)', bot:getName(), pick))
                end
            end
        end
    end

    return changed
end

-- (2026-12-02 test: rings and shields swapped back and forth at every gear check) upstream's plan (bots_gear.lua GR.plan)
-- knows only its shopping list: a worn piece outside it counts as 0, so it "upgrades" to a worse piece it owns, or buys
-- one, and L.dress swaps back. Each planned change is judged on the full index for the main job: dropped when the worn
-- piece scores at least as well (a dropped main-hand change drops the sub-slot change with it). bots_live_market.lua
-- wraps GR.plan after this (it loads later), so it only sees the changes that stand.
do
    local okP, GRp = pcall(require, 'modules/custom/lua/bots_gear')
    if okP and type(GRp) == 'table' and type(GRp.plan) == 'function' then
        L.extend(GRp, 'plan', 'keep', function(plan, bot, budget, ...)
            local out = plan(bot, budget, ...)
            if type(out) ~= 'table' or not INDEX or L.mode('keep') == 'off' then
                return out
            end

            local job = jobNameOf(bot:getMainJob())
            if not job then
                return out
            end

            local kept, dropMain = {}, false
            for _, p in ipairs(out) do
                local okE, cur = pcall(function()
                    return bot:getEquipID(p.slot)
                end)
                cur = (okE and tonumber(cur)) or 0
                local new = scoreOf(job, p.id)
                local old = cur ~= 0 and cur ~= p.id and scoreOf(job, cur) or nil
                local drop = (new and old and old >= new) or (p.slot == 1 and dropMain)
                if drop then
                    if p.slot == 0 then
                        dropMain = true
                    end

                    note(bot, p.id, 'skips', string.format('upstream %s it for slot %d; worn %d is as good: %.1f vs %.1f',
                        p.buy and 'would buy' or 'would wear', p.slot, cur, old or 0, new or 0))
                end

                if not drop or L.mode('keep') ~= 'on' then
                    kept[#kept + 1] = p
                end
            end

            return kept
        end)
    end
end

-- (2026-12-02, the user: "bots are supposed to keep leveling gear as well, not just their best gear, so they have gear to
-- level new jobs") levelling gear: for every job that can wear it (levelled or not), the best piece it owns in its slot
-- for its 10-level bracket (1-10, 11-20, ...), one copy (two of an earring or ring). Kept like the storage tier: while
-- its wardrobes and Mog Case have room, the first gear sold when they run short.
function L.levelingPiece(bot, id)
    local set = ownedSet(bot)
    -- (2026-12-28) every job that exists in this world: the era's 18, and an optional job only while its switch is on
    -- (JOB_ID names all 22, and their scores are in the index whatever the switches say)
    local jobs = {}
    for _, job in ipairs(JOBS) do
        jobs[#jobs + 1] = job
    end

    for id19 = 19, 22 do
        local name = jobNameOf(id19)
        if name then
            jobs[#jobs + 1] = name
        end
    end

    for _, job in ipairs(jobs) do
        for _, mine in ipairs(entriesFor(job, id)) do
            local bracket = math.ceil(math.max(mine.level, 1) / 10)
            local better, enough = 0, PAIR[mine.slot] and 2 or 1
            for otherId, n in pairs(set) do
                if better >= enough then
                    break
                end

                if otherId ~= id then
                    for _, o in ipairs(entriesFor(job, otherId)) do
                        if
                            o.slot == mine.slot and
                            math.ceil(math.max(o.level, 1) / 10) == bracket and
                            (o.score > mine.score or (o.score == mine.score and otherId < id))
                        then
                            better = better + n
                        end
                    end
                end
            end

            if better < enough then
                return true, job
            end
        end
    end

    return false
end

-- (D3, review 3) worth keeping while storage has room: useful for any job it has levelled (not only its favorites), or
-- a core or likely piece in players' sets for any job at all (a job it may take up later). bots_inventory.lua keeps
-- these until its wardrobes and Mog Case run short, then sells them first.
local function findUsefulAny(bot, id)
    for _, v in pairs(VALUE[id] or {}) do
        if v[1] >= 2 then
            return true
        end
    end

    local all = {}
    for jobId, job in ipairs(JOBS) do
        local ok, lvl = pcall(function()
            return bot:getJobLevel(jobId)
        end)
        lvl = (ok and tonumber(lvl)) or 0
        if lvl > 0 then
            all[#all + 1] = { job = job, id = jobId, level = lvl }
        end
    end

    local ok, job = pcall(keepFor, bot, id, all)
    if ok and job ~= nil then
        return true
    end

    return (L.levelingPiece(bot, id))
end

function L.usefulAnyJob(bot, id)
    local _, _, bag = ownedSet(bot)
    if bag.any[id] == nil then
        bag.any[id] = findUsefulAny(bot, id)
    end

    return bag.any[id]
end

xi.botsGearUsefulAny = L.usefulAnyJob

-- (2026-12-02 session A2, the user: Mitri won a Maple Shield and kept wearing her Lauan Shield) a bot that got gear (a
-- drop from the pool, a gift) dresses as soon as it is out of combat, not at its next town gear check
L.dressQueue = L.dressQueue or {} -- [botId] = timestamp when it got the gear
xi.botsDressSoon = function(bot)
    L.dressQueue[bot:getID()] = GetSystemTime()
end

-- Inventory normally owns the shared queue. Keep can also run alone.
if not L.inventoryInstalled and xi.bots and type(xi.bots.onTick) == 'function' then
    require('modules/custom/lua/bots_bag_upkeep').install(L)
end

L.log('keep', string.format('installed (mode %s)', L.mode('keep')))
