-----------------------------------
-- FFXI Offline: bot players - gear. Used by bots.lua (and bots_growth.lua).
--
-- Like players of the era, a bot upgrades its gear as it levels: now and then in town (after a level up, a job change,
-- or every hour or so) it looks at what it wears against what its job wants at its level (bots_gear_data.lua, built by
-- build_bots_gear.py from the server's item tables and the HorizonXI market prices), wears the best it already owns,
-- and buys the upgrades it can afford: a weapon of its job's usual type, a shield (or a second katana for a Ninja),
-- armor, neck, waist, two earrings, two rings and a back piece. Real items, real gil (spent), worn for real (/check).
-- It only buys a piece that is a clear step up, and spends at most part of its gil: a thrifty or poor bot wears
-- older gear for longer, a rich one shines.
-----------------------------------
local GR = {}

local DATA_PATH   = 'modules/custom/lua/bots_gear_data'
local JOBS        = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
local SLOT_ORDER  = { 0, 1, 5, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 }
local PAIR        = { [12] = 11, [14] = 13 } -- the second earring / ring: a different piece than the first
local SPEND_SHARE = 0.45      -- of its gil, at most, on one shopping trip
local KEEP_GIL    = 500       -- never below this
local STEP_UP     = 1.15      -- a new piece must be this much better (and at least +1 score) to be worth buying
local KEEP_AHEAD  = 15        -- (2026-12-03, DelicateCode) gear it keeps for later: up to this many levels above its own
local EVERY       = 3600      -- seconds between two looks at the auction house (sooner after a level up / job change)

local data -- false when the file is missing

local function gearData()
    if data == nil then
        pcall(require, 'modules/custom/lua/bots_gear_more') -- (2026-12-27) the optional jobs' lists and scores, laid over the tables
        local ok, d = pcall(require, DATA_PATH)
        data = (ok and type(d) == 'table') and d or false
        if not data then
            print('[bots] bot gear is off: bots_gear_data.lua is missing (run build_bots_gear.py): ' .. tostring(d))
        end
    end

    return data or nil
end

function GR.available()
    return gearData() ~= nil
end

local function note(text)
    print('[bots] ' .. text)
end

local function listFor(bot, slot)
    local d = gearData()
    local job = JOBS[bot:getMainJob()]
    return d and job and d[job] and d[job][slot] or nil
end

local function entryOf(list, id)
    if not list or not id or id == 0 then
        return nil
    end

    for _, e in ipairs(list) do
        if e[1] == id then
            return e
        end
    end

    return nil
end

local function equipped(bot, slot)
    local ok, id = pcall(function()
        return bot:getEquipID(slot)
    end)
    return (ok and id) or 0
end

-- Gear lives in the bag or in Mog Wardrobes 1-7 (an inventory routine may put kept gear there). Wardrobe 8 is left to
-- the cosmetic modules.
local function gearBags()
    if not (xi and xi.inv) then
        return { 0 } -- (no enums loaded, as in the kit's stand-in tests: the bag only, as before)
    end

    return {
        xi.inv.INVENTORY, xi.inv.WARDROBE, xi.inv.WARDROBE_2, xi.inv.WARDROBE_3,
        xi.inv.WARDROBE_4, xi.inv.WARDROBE_5, xi.inv.WARDROBE_6, xi.inv.WARDROBE_7,
    }
end

-- the container to equip it from: one holding an unworn copy (so a second ring or dagger is found), else one where it
-- is worn, or nil. findItems returns every copy in every bag at once.
local function containerOf(bot, id)
    local inGearBag = {}
    for _, c in ipairs(gearBags()) do
        inGearBag[c] = true
    end

    local ok, items = pcall(function()
        return bot:findItems(id)
    end)

    local worn
    for _, it in ipairs((ok and items) or {}) do
        local c = it:getLocationID()
        if inGearBag[c] then
            if it:state() ~= xi.itemState.EQUIPPED then
                return c
            end

            worn = worn or c
        end
    end

    return worn
end

-- (the Mog Case counts too: a module may store gear there when the wardrobes are full, so it is not bought again; that
-- module takes it out to wear it)
local function owns(bot, id)
    local bags = gearBags()
    if xi and xi.inv and xi.inv.MOG_CASE then
        bags[#bags + 1] = xi.inv.MOG_CASE
    end

    for _, c in ipairs(bags) do -- (hasItem only: GR.plan asks for many items; it is cheap)
        local ok, has = pcall(function()
            return bot:hasItem(id, c)
        end)
        if ok and has then
            return true
        end
    end

    return false
end

-- tells an inventory routine that gear may leave the bag (this file finds and equips it in the wardrobes)
GR.WARDROBES = true

local function canDualWield(bot)
    return JOBS[bot:getMainJob()] == 'NIN' and bot:getMainLvl() >= 10
end

-- the plan for every slot: { slot, id, buy (true when it has to be bought), price, score }
-- budget: gil it may spend (0: only what it owns)
-- (2026-12-05: "A warrior should prioritize randomly either one handed axe or one handed sword with a shield if
-- they are the tank role. If they are a damage dealer, they can equip a two handed axe or two handed weapon without
-- shield") the party's tank (local var BotTankRole = 1, set when its party forms) takes only one-handed weapons for its
-- main hand, so its shield goes on; of those, its own pick of axe or sword (by its id: half the tanks each) counts a
-- fifth more. A damage dealer takes the best there is, a two-handed one often.
local SKILL_SWORD, SKILL_AXE = 3, 5
-- the gil it keeps back from its weapons and pull gear: GR.reserve when a module sets one per bot (bot-live's market keeps
-- its job's supplies back that way), else KEEP_GIL (2026-12-06)
function GR.keepBack(bot)
    if type(GR.reserve) == 'function' then
        local ok, n = pcall(GR.reserve, bot)
        if ok and type(n) == 'number' then
            return math.max(n, KEEP_GIL)
        end
    end

    return KEEP_GIL
end

local function isTank(bot)
    local ok, v = pcall(function()
        return bot:getLocalVar('BotTankRole')
    end)
    return ok and v == 1
end

local skillCache = {}
local function skillOf(id)
    if skillCache[id] == nil then
        local ok, sk = pcall(function()
            local it = type(GetReadOnlyItem) == 'function' and GetReadOnlyItem(id) or nil
            return it and it:getSkillType() or 0 -- (a weapon's skill; GetSkillType checks the item is a weapon)
        end)
        skillCache[id] = ok and sk or 0
    end

    return skillCache[id]
end

-- opts: { lvl = plan for this level instead of its own (a Level Sync), only = { [slot] = true } }
function GR.plan(bot, budget, opts)
    opts = opts or {}
    local lvl = opts.lvl or bot:getMainLvl()
    local left = budget or 0
    local out, chosen = {}, {}
    local twoHanded = false
    local tank = isTank(bot)
    local likes = (bot:getID() % 2 == 0) and SKILL_AXE or SKILL_SWORD
    local function score(slot, e)
        if slot == 0 and tank and skillOf(e[1]) == likes then
            return e[3] * 1.2
        end

        return e[3]
    end

    for _, slot in ipairs(SLOT_ORDER) do
        local list = listFor(bot, slot)
        local skip = not list or (opts.only and not opts.only[slot]) or
            (slot == 1 and (twoHanded or (JOBS[bot:getMainJob()] == 'NIN' and not canDualWield(bot))))
        if not skip then
            local except = PAIR[slot] and chosen[PAIR[slot]] or nil
            local current = equipped(bot, slot)
            local curEntry = entryOf(list, current)
            if slot == 0 and tank and curEntry and curEntry[5] == 1 then
                curEntry = nil -- (a tank's two-handed weapon comes off for a one-handed one and its shield)
            end
            local curScore = curEntry and current ~= except and curEntry[3] or 0
            local owned, buy = nil, nil
            for _, e in ipairs(list) do
                if e[2] <= lvl and e[1] ~= except and not (slot == 1 and e[1] == chosen[0]) and not (slot == 0 and tank and e[5] == 1) then
                    if (not owned or score(slot, e) > score(slot, owned)) and (e[1] == current or owns(bot, e[1])) then
                        owned = e
                    end

                    if e[4] <= left and (not buy or score(slot, e) > score(slot, buy)) then
                        buy = e
                    end
                end
            end

            -- (nearly as good for much less: a player takes the cheaper one)
            if buy then
                local top = buy[3]
                for _, e in ipairs(list) do
                    if e[2] <= lvl and e[1] ~= except and e[4] < buy[4] and e[3] >= top * 0.9 and not (slot == 1 and e[1] == chosen[0])
                        and not (slot == 0 and tank and e[5] == 1) then
                        buy = e
                    end
                end
            end

            local have = math.max(curScore, owned and owned[3] or 0)
            local pick, buying = nil, false
            if buy and not (owned and owned[1] == buy[1]) and buy[3] >= have * STEP_UP and buy[3] >= have + 1 then
                pick, buying = buy, true
                left = left - buy[4]
            elseif owned and owned[3] > curScore then
                pick = owned
            elseif curEntry and current ~= except then
                pick = curEntry
            end

            if pick then
                chosen[slot] = pick[1]
                if slot == 0 then
                    twoHanded = pick[5] == 1
                end

                if buying or pick[1] ~= current then
                    out[#out + 1] = { slot = slot, id = pick[1], buy = buying, price = pick[4], score = pick[3], two = pick[5] == 1 }
                end
            elseif slot == 0 and curEntry == nil and current ~= 0 then
                -- (a weapon its lists do not know: left on. 2026-12-06: bot-live dresses bots from its own, much bigger gear
                -- index, so a great axe the lists don't know is common; taken for one-handed, the plan put a shield next to
                -- it and the server took the great axe off for it - a bare-handed Warrior. Its weapon skill tells)
                twoHanded = GR.mainTakesBothHands ~= nil and GR.mainTakesBothHands(bot) or false
            end
        end
    end

    return out
end

local function wear(bot, slot, id, two)
    pcall(function()
        if slot == 0 and two then
            bot:unequipItem(1) -- (a shield cannot stay with a two-handed weapon)
        end

        bot:equipItem(id, containerOf(bot, id) or 0, slot)
    end)
end

-- (2026-11-27, Yenkei and Mikoto: bots that never got past level 1-3 gear) A bot with a full bag could never buy
-- anything, and nothing ever emptied it: its gear stopped where its bag filled up. Now it makes room the way a player
-- does, at a shop: first gear it doesn't wear and has no use for (outgrown pieces, other jobs' gear it won't need),
-- then the cheapest stack of ordinary loot. Never crystals, seals, orbs, linkpearls, gathering and fishing tools, or
-- anything that can't go on the auction house (Rare/Ex: quest items and the like). It gets the shop's price.
local NEVER_SELL = {
    [513] = true, [514] = true, [515] = true,                                 -- linkshell, linkpearls
    [605] = true, [1020] = true, [1021] = true, [17391] = true, [17396] = true, -- tools, rods
    [1126] = true, [1127] = true, [2955] = true, [2956] = true, [2957] = true,  -- seals and crests
    [1551] = true, [1552] = true, [1131] = true, [1177] = true, [1130] = true,  -- orbs
    [1175] = true, [1178] = true, [1180] = true, [1553] = true,
}

local function sellToShop(bot, r)
    local item = type(GetReadOnlyItem) == 'function' and GetReadOnlyItem(r.id) or nil
    local price = 0
    if item then
        local ok, p = pcall(function()
            return item:getBasePrice()
        end)
        price = (ok and tonumber(p)) or 0
    end

    -- pay only when the item really left the bag: delItem returns false (no error) when the first stack
    -- holds fewer or is listed in the bazaar, and the bot used to get the gil and keep the item
    local ok, removed = pcall(function()
        return bot:delItem(r.id, r.qty)
    end)
    removed = ok and removed == true
    if removed and price > 0 then
        pcall(function()
            bot:addGil(price * r.qty)
        end)
    end

    return removed
end

local function makeRoom(bot, keep)
    if type(BotInventory) ~= 'function' then
        return false
    end

    local worn = {}
    for slot = 0, 15 do
        worn[equipped(bot, slot)] = true
    end

    -- another module's keep rule (xi.bots.keepAmount(bot, id, default), as the market's seller asks it): an item it
    -- keeps any of is not sold here
    local keepAmount = xi and xi.bots and xi.bots.keepAmount
    local gearPick, junkPick, junkValue = nil, nil, nil
    for _, r in ipairs(BotInventory(bot:getID()) or {}) do
        local id = r.id
        local kept = false
        if keepAmount then
            local ok, n = pcall(keepAmount, bot, id, 0)
            kept = ok and (tonumber(n) or 0) > 0
        end

        if
            r.ah and not kept and not worn[id] and not keep[id] and
            not NEVER_SELL[id] and not (GR.pullItems and GR.pullItems[id]) and
            not (id >= 4096 and id <= 4111)
        then
            local item = type(GetReadOnlyItem) == 'function' and GetReadOnlyItem(id) or nil
            local isGear = false
            local value = 0
            if item then
                pcall(function()
                    isGear = item:isType(xi.itemType.ARMOR) or item:isType(xi.itemType.WEAPON)
                    value = (tonumber(item:getBasePrice()) or 0) * (r.qty or 1)
                end)
            end

            if isGear and not GR.useful(bot, id) then
                gearPick = gearPick or r
            elseif not isGear and (not junkValue or value < junkValue) then
                junkPick, junkValue = r, value
            end
        end
    end

    local pick = gearPick or junkPick
    if pick and sellToShop(bot, pick) then
        note(string.format('%s sold %d x item %d to a shop to make room for gear', bot:getName(), pick.qty or 1, pick.id))
        return bot:getFreeSlotsCount() > 0
    end

    return false
end

-- the gil it keeps back from gear, and the share of its gil one trip may spend: 500 and 45% here; another module may
-- set them per bot (bots_live_market.lua: what its job needs next, the rest for gear)
function GR.reserve(bot)
    return KEEP_GIL
end

function GR.spendShare(bot)
    return SPEND_SHARE
end

-- wears what the plan says, buying what it must (gil spent, the item bought "at the auction house")
local function carryOut(bot, plan, quiet)
    local spent, bought, names = 0, 0, {}
    for _, p in ipairs(plan) do
        if p.buy then
            if bot:getFreeSlotsCount() < 1 and bot:getGil() >= p.price + GR.reserve(bot) then
                local keep = {}
                for _, q in ipairs(plan) do
                    keep[q.id] = true -- (never what this trip buys or puts on)
                end

                makeRoom(bot, keep)
            end

            if bot:getFreeSlotsCount() < 1 or bot:getGil() < p.price + GR.reserve(bot) then
                break
            end

            local ok = pcall(function()
                bot:delGil(p.price)
                bot:addItem(p.id, 1)
            end)
            if ok then
                spent, bought = spent + p.price, bought + 1
                names[#names + 1] = tostring(p.id)
            end
        end

        if not p.buy or owns(bot, p.id) then
            wear(bot, p.slot, p.id, p.two)
        end
    end

    if bought > 0 and not quiet then
        note(string.format('%s bought %d piece%s of gear for %d gil (Lv%d %s): items %s', bot:getName(), bought, bought > 1 and 's' or '',
            spent, bot:getMainLvl(), JOBS[bot:getMainJob()] or '?', table.concat(names, ', ')))
    end

    return bought, spent
end

-- wears the best it owns (after a job change, at log in)
-----------------------------------
-- (2026-12-04) pull gear. Players pulled with a ranged attack, never by running in and hitting the monster, so a
-- bot of a pulling job (Warrior, Thief, Paladin, Dark Knight, Ranger, Samurai, Ninja, Corsair) carries something to pull
-- with. Which kind is its own taste, picked once and kept ([Bot]Pull): a bow and arrows, a crossbow and bolts, a gun and
-- bullets, a boomerang or a chakram (no ammunition), or throwing items (darts, shuriken). A kind it cannot use yet at its
-- level (a gun before 15) waits: it uses another one meanwhile. Mages never buy any: not when a mage is its job, nor
-- while a mage levels a subjob (its real job, [Bot]Main, is a mage then). They pull with a spell (bots_hunt.lua).
-- Bought at the NPC price (else the market's), with at most PULL_SHARE of its gil, never going under KEEP_GIL, and put
-- on when it goes out hunting (bots_hunt.lua): the fishing rod comes off then. Item ids, levels, prices and the jobs
-- that wear them are from the server's item tables and the kit's price files (2026-12-04).
-- [1] item, [2] level, [3] price, [4] jobs that can wear it (the game's job bits)
-----------------------------------
local SLOT_RANGED, SLOT_AMMO = 2, 3
local PULL_SHARE = 0.25          -- of its gil, at most, on its pull gear in one go
local AMMO_BUY, AMMO_LOW = 24, 8 -- it buys this many rounds when it has fewer than AMMO_LOW
GR.AMMO_LOW = AMMO_LOW

local STYLES = {
    bow = {
        weapons = { { 17152, 1, 43, 7665 }, { 17153, 7, 536, 7665 }, { 17167, 10, 1000, 3265 },
                    { 17154, 24, 1300, 7665 }, { 17162, 30, 9000, 3265 }, { 17163, 40, 4000, 3265 }, { 17164, 50, 9000, 3265 } },
        ammo = { { 17318, 1, 4, 7665 }, { 17319, 7, 3, 7665 }, { 17320, 14, 8, 7665 }, { 17321, 24, 17, 7665 },
                 { 18156, 29, 10, 7665 }, { 18155, 40, 10, 7665 }, { 18159, 60, 30, 7665 } },
    },
    crossbow = {
        weapons = { { 17216, 1, 179, 1153 }, { 17223, 10, 1350, 1185 }, { 17230, 25, 6000, 1185 }, { 17219, 50, 15000, 1185 } },
        ammo = { { 17336, 1, 6, 1153 }, { 18153, 30, 12, 1153 }, { 17337, 40, 20, 1153 } },
    },
    gun = {
        weapons = { { 17257, 15, 3000, 70688 }, { 17271, 20, 1000, 70688 }, { 17259, 27, 4900, 70688 }, { 18710, 50, 20000, 70688 } },
        ammo = { { 17343, 1, 60, 70688 }, { 17340, 22, 42, 70688 }, { 17312, 50, 70, 70688 } },
    },
    boomerang = { -- (thrown from the ranged slot: no ammunition)
        weapons = { { 17290, 6, 600, 1057 }, { 17280, 14, 1150, 1057 }, { 17291, 19, 2000, 1057 }, { 17292, 33, 2750, 1057 },
                    { 17293, 47, 4000, 1057 } },
    },
    chakram = { -- (the same, for Thieves and Ninjas)
        weapons = { { 17281, 24, 9000, 4128 }, { 17284, 28, 9996, 4128 }, { 18134, 43, 7000, 4128 }, { 17286, 68, 10000, 4128 } },
    },
    thrown = { -- (from the ammo slot, the ranged slot empty)
        ammo = { { 17307, 7, 10, 2166961 }, { 17308, 14, 60, 2166961 }, { 17301, 18, 29, 4096 }, { 17302, 28, 52, 4096 },
                 { 17303, 48, 100, 4096 }, { 18681, 65, 50, 2166961 } },
    },
}
local STYLE_ORDER = { 'bow', 'crossbow', 'gun', 'boomerang', 'chakram', 'thrown' } -- ([Bot]Pull is an index in here)
local PULL_JOBS = { WAR = true, THF = true, PLD = true, DRK = true, RNG = true, SAM = true, NIN = true, COR = true }
local MAGES = { WHM = true, BLM = true, RDM = true, SMN = true, BLU = true, BRD = true, SCH = true, GEO = true }

local PULL_ITEM = {} -- never sold (bots_craft.lua and the shop above look here)
for _, s in pairs(STYLES) do
    for _, list in ipairs({ s.weapons or {}, s.ammo or {} }) do
        for _, e in ipairs(list) do
            PULL_ITEM[e[1]] = true
        end
    end
end

GR.pullItems = PULL_ITEM
GR.pullStyles = STYLES
if type(xi) == 'table' then
    xi.bots = xi.bots or {}
    xi.bots.pullItems = PULL_ITEM
end

local function jobBit(job)
    return 2 ^ (job - 1)
end

local function wears(e, job, lvl)
    return e[2] <= lvl and math.floor(e[4] / jobBit(job)) % 2 == 1
end

local function countOf(bot, id)
    local ok, n = pcall(function()
        return bot:getItemCount(id)
    end)
    return (ok and tonumber(n)) or 0
end

-- does it play a pulling job (and is it not a mage levelling a subjob)?
function GR.isPuller(bot)
    local job = JOBS[bot:getMainJob()]
    local real = JOBS[bot:getCharVar('[Bot]Main') or 0]
    return PULL_JOBS[job] == true and not (real and MAGES[real])
end

-- a kind of pull gear it can use at its level: something to shoot it with, and rounds for it when it takes some
local function styleUsable(name, job, lvl)
    local s = STYLES[name]
    local function any(list)
        for _, e in ipairs(list or {}) do
            if wears(e, job, lvl) then
                return true
            end
        end

        return false
    end

    if s.weapons and not any(s.weapons) then
        return false
    end

    return not s.ammo or any(s.ammo)
end

-- its taste, picked once among the kinds its job can ever use; then the kind it uses now
function GR.pullStyle(bot)
    local job, lvl = bot:getMainJob(), bot:getMainLvl()
    local pref = STYLE_ORDER[bot:getCharVar('[Bot]Pull') or 0]
    if not pref or not styleUsable(pref, job, 75) then
        local options = {}
        for i, name in ipairs(STYLE_ORDER) do
            if styleUsable(name, job, 75) then
                options[#options + 1] = i
            end
        end

        if #options == 0 then
            return nil
        end

        local pick = options[math.random(1, #options)]
        bot:setCharVar('[Bot]Pull', pick)
        pref = STYLE_ORDER[pick]
    end

    if styleUsable(pref, job, lvl) then
        return pref
    end

    for _, name in ipairs(STYLE_ORDER) do -- (not yet at its level: another kind meanwhile)
        if styleUsable(name, job, lvl) then
            return name
        end
    end

    return nil
end

-- the best piece of a list it can wear: one it owns, else one it can afford (nil: none)
local function pullPick(bot, list, budget)
    local job, lvl = bot:getMainJob(), bot:getMainLvl()
    local best
    for _, e in ipairs(list or {}) do
        if wears(e, job, lvl) and (owns(bot, e[1]) or e[3] <= budget) and (not best or e[2] > best[2]) then
            best = e
        end
    end

    return best
end

local function cheapestBundle(bot, list)
    local job, lvl = bot:getMainJob(), bot:getMainLvl()
    local cheapest = math.huge
    for _, e in ipairs(list or {}) do
        if wears(e, job, lvl) then
            cheapest = math.min(cheapest, e[3] * AMMO_BUY)
        end
    end

    return cheapest
end

-- buys what is missing and puts it on; true when it has something to pull with on now
function GR.pullKit(bot)
    if not GR.isPuller(bot) then
        return false
    end

    local name = GR.pullStyle(bot)
    local style = name and STYLES[name]
    if not style then
        return false
    end

    local gil = bot:getGil()
    local budget = math.max(0, math.floor(math.min(gil - GR.keepBack(bot), gil * PULL_SHARE)))
    local bought = {}
    local function buy(id, qty, price)
        if bot:getFreeSlotsCount() < 1 then
            makeRoom(bot, PULL_ITEM)
        end

        if bot:getFreeSlotsCount() < 1 or price * qty > budget then
            return false
        end

        local ok = pcall(function()
            bot:delGil(price * qty)
            bot:addItem(id, qty)
        end)
        if ok then
            budget = budget - price * qty
            bought[#bought + 1] = qty > 1 and string.format('%d x %d', qty, id) or tostring(id)
        end

        return ok
    end

    local weapon
    if style.weapons then
        weapon = pullPick(bot, style.weapons, budget)
        if weapon and not owns(bot, weapon[1]) then
            -- a weapon that takes rounds only together with them: rounds it has, or the gil for a bundle as well
            local rounds = style.ammo and pullPick(bot, style.ammo, math.huge)
            local hasRounds = not style.ammo or (rounds and countOf(bot, rounds[1]) >= AMMO_LOW)
            if not hasRounds and weapon[3] + cheapestBundle(bot, style.ammo) > budget then
                weapon = nil
            elseif not buy(weapon[1], 1, weapon[3]) then
                weapon = nil
            end
        end

        if not weapon then
            return false -- (nothing it can shoot with yet: it saves up)
        end
    end

    local ammo
    if style.ammo then
        ammo = pullPick(bot, style.ammo, budget / AMMO_BUY)
        if ammo and countOf(bot, ammo[1]) < AMMO_LOW then
            buy(ammo[1], AMMO_BUY, ammo[3])
        end

        if ammo and countOf(bot, ammo[1]) == 0 then
            ammo = nil
        end
    end

    pcall(function()
        if weapon then
            if bot:getEquipID(SLOT_RANGED) ~= weapon[1] then
                bot:equipItem(weapon[1], 0, SLOT_RANGED) -- (the fishing rod comes off)
            end
        elseif bot:getEquipID(SLOT_RANGED) ~= 0 then
            bot:unequipItem(SLOT_RANGED) -- (throwing from the ammo slot: nothing in the ranged slot)
        end

        if ammo then
            if bot:getEquipID(SLOT_AMMO) ~= ammo[1] then
                bot:equipItem(ammo[1], 0, SLOT_AMMO)
            end
        elseif bot:getEquipID(SLOT_AMMO) ~= 0 then
            -- a boomerang or a chakram flies alone; and rounds of another kind (arrows left from its bow) do not fit
            local worn, fits = bot:getEquipID(SLOT_AMMO), false
            for _, e in ipairs(style.ammo or {}) do
                fits = fits or e[1] == worn
            end

            if not fits then
                bot:unequipItem(SLOT_AMMO)
            end
        end
    end)

    if #bought > 0 then
        note(string.format('%s gets its pull gear (Lv%d %s, %s): items %s', bot:getName(), bot:getMainLvl(), JOBS[bot:getMainJob()] or '?',
            name, table.concat(bought, ', ')))
    end

    if not style.ammo then
        return weapon ~= nil and bot:getEquipID(SLOT_RANGED) == weapon[1]
    end

    return ammo ~= nil and bot:getEquipID(SLOT_AMMO) == ammo[1]
end

-- rounds left to pull with: huge for a boomerang or chakram, the stack for a bow, a gun, darts ...; 0 with nothing
function GR.pullRounds(bot)
    local ok, n = pcall(function()
        local ranged, ammo = bot:getEquipID(SLOT_RANGED), bot:getEquipID(SLOT_AMMO)
        if ranged ~= 0 and PULL_ITEM[ranged] and ammo == 0 then
            for _, name in ipairs({ 'boomerang', 'chakram' }) do
                for _, e in ipairs(STYLES[name].weapons) do
                    if e[1] == ranged then
                        return math.huge
                    end
                end
            end
        end

        return ammo ~= 0 and bot:getItemCount(ammo) or 0
    end)
    return (ok and n) or 0
end

-- the fishing rod goes back in the bag when it does something else than fishing (bots_craft.lua, bots_hunt.lua)
function GR.offRod(bot)
    pcall(function()
        if bot:getEquipID(SLOT_RANGED) == 17391 then
            bot:unequipItem(SLOT_RANGED)
        end
    end)
    GR.wearBell(bot)
end

-- (2026-12-27, optional jobs) a Geomancer's handbell sits in the ranged slot, which the gear lists never fill (pull
-- gear and the rod live there). A Geomancer bot wears the Matre Bell that came with its job (bots_jobs.lua
-- J.unlockGift) whenever that slot is empty; without a bell its auras work at half skill. Only a Geomancer.
local MATRE_BELL = 21460
function GR.wearBell(bot)
    local ok, done = pcall(function()
        if bot:getMainJob() ~= 21 or bot:getEquipID(SLOT_RANGED) ~= 0 or not bot:hasItem(MATRE_BELL) then
            return false
        end

        bot:equipItem(MATRE_BELL, 0, SLOT_RANGED)
        return bot:getEquipID(SLOT_RANGED) == MATRE_BELL
    end)

    return ok and done == true
end

-- (2026-12-05, the evening's database: synced to 13, a level 19 Thief wore 2 pieces and a level 20 Warrior had no
-- weapon, with their starting clothes, a Dagger +1 and more in the bag) a slot still empty after its own gear list:
-- the best piece in its bag it can wear now (the highest required level up to its level now, synced or not). The
-- server says whether it fits the job, the slot and the level: a piece it refuses is simply not worn.
local FILL_SLOTS = { 0, 1, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 } -- (not ranged / ammo: pull gear and the rod)
-- (2026-12-05: asking a non-gear item for its level crashed the map server - getReqLvl casts any item to gear in C++,
-- which no pcall can catch. Only armor and weapons are asked now.)
local ITEM_ARMOR, ITEM_WEAPON = 0x08, 0x10
-- ['item:slot:job'] = true: the server refused it there (each refusal is a warning in its log: never asked twice)
local refused = {}

local function isGear(it)
    local armor = (xi.itemType and xi.itemType.ARMOR) or ITEM_ARMOR
    local weapon = (xi.itemType and xi.itemType.WEAPON) or ITEM_WEAPON
    local ok, yes = pcall(function()
        return it:isType(armor) or it:isType(weapon)
    end)
    return ok and yes == true
end

-- (2026-12-05, 17:12: 37 of the 48 party Warriors fought bare-handed - "physical/none" in the combat log - with a shield on:
-- the plan put on their great axe (two-handed, the shield off), then this filled the empty off hand with the shield,
-- and the server took the great axe off for it) the off hand stays empty behind a two-handed weapon or hand-to-hand
-- weapon skills: great sword 4, great axe 6, scythe 7, polearm 8, great katana 10, staff 12; hand-to-hand 1
local BOTH_HANDS = { [1] = true, [4] = true, [6] = true, [7] = true, [8] = true, [10] = true, [12] = true }
local function mainTakesBothHands(bot)
    if bot:getEquipID(0) == 0 then
        return false
    end

    local ok, skill = pcall(function()
        return bot:getWeaponSkillType(0)
    end)
    return ok and BOTH_HANDS[skill] == true
end

GR.mainTakesBothHands = mainTakesBothHands

function GR.fillEmpty(bot)
    local worn, filled = {}, 0
    local ok, items = pcall(function()
        for s = 0, 15 do
            local id = bot:getEquipID(s)
            if id ~= 0 then
                worn[id] = true
            end
        end

        local lvl, out = bot:getMainLvl(), {}
        for _, it in ipairs(bot:getItems(0) or {}) do
            local okI, id, req = false, nil, nil
            if isGear(it) then
                okI, id, req = pcall(function()
                    return it:getID(), it:getReqLvl()
                end)
            end
            if okI and id and req and req > 0 and req <= lvl and not worn[id] then
                out[#out + 1] = { id = id, req = req }
            end
        end

        table.sort(out, function(a, b)
            return a.req > b.req
        end)
        return out
    end)
    if not ok or type(items) ~= 'table' or #items == 0 then
        return 0
    end

    -- (2026-12-06, the morning's log: ~4400 "Item N is not equipable in equip slot N" server warnings in 39 minutes,
    -- every piece of a bot's bag tried in every empty slot when it logs in) the gear index (bots_gear_index.lua, the
    -- server's item tables: { level, slot mask, ... }) says where a piece goes: only those slots are tried. A piece the
    -- index does not know is tried as before.
    if GR.slotIndex == nil then
        pcall(require, 'modules/custom/lua/bots_gear_more') -- (2026-12-27) the optional jobs' lists and scores, laid over the tables
        local okX, idx = pcall(require, 'modules/custom/lua/bots_gear_index')
        GR.slotIndex = (okX and type(idx) == 'table') and idx or false
    end
    local index = GR.slotIndex or nil
    local job = bot:getMainJob()
    for _, slot in ipairs(FILL_SLOTS) do
        if bot:getEquipID(slot) == 0 and not (slot == 1 and mainTakesBothHands(bot)) then
            for _, it in ipairs(items) do
                local key = it.id .. ':' .. slot .. ':' .. job
                local row = index and index[it.id]
                if row and type(row[2]) == 'number' and math.floor(row[2] / 2 ^ slot) % 2 == 0 then
                    refused[key] = true -- (not a piece for this slot: never asked)
                end
                if not worn[it.id] and not refused[key] then
                    pcall(function()
                        bot:equipItem(it.id, 0, slot)
                    end)
                    if bot:getEquipID(slot) == it.id then
                        worn[it.id] = true
                        filled = filled + 1
                        break
                    end

                    refused[key] = true
                end
            end
        end
    end

    if filled > 0 then
        note(string.format('%s puts on %d more piece(s) from its bag (Lv%d now)', bot:getName(), filled, bot:getMainLvl()))
    end

    return filled
end

-- (2026-12-05: "If a bot goes to level, they have to have all of their gear equipped, especially a weapon ... If
-- they level sync and they don't have a weapon that they can equip, they go get one in a npc vendor or the auction
-- house. If they have no money, they ... train on easy monsters for drops and sells the drops in auction house until
-- they acquire the gear they need")
-- a weapon in its main hand (a Monk fights with its fists: counted as one)
function GR.hasWeapon(bot)
    return bot:getMainJob() == 2 or equipped(bot, 0) ~= 0
end

-- no weapon: one is bought now, with any gil it has over KEEP_GIL (a weapon first, before anything else). true: it has one
function GR.weaponFirst(bot)
    if GR.hasWeapon(bot) or not gearData() then
        return GR.hasWeapon(bot)
    end

    local budget = math.max(0, bot:getGil() - GR.keepBack(bot))
    carryOut(bot, GR.plan(bot, budget, { only = { [0] = true } }), false)
    if not GR.hasWeapon(bot) then
        GR.fillEmpty(bot) -- (one in its bag it did not know of)
    end

    return GR.hasWeapon(bot)
end

-- set out with a party in a role ('tank' or 'damage'): its weapons for the role (a tank a one-handed one and a shield,
-- bought if it has none and has the gil); a party under Level Sync to syncLvl: a weapon it can wear at that level is
-- bought too if it has none (into its bag: the swap at the sync puts it on). Returns true when it has a weapon.
function GR.forRole(bot, role, syncLvl)
    pcall(function()
        bot:setLocalVar('BotTankRole', role == 'tank' and 1 or 0)
    end)
    if not gearData() then
        return GR.hasWeapon(bot)
    end

    local budget = math.max(0, bot:getGil() - GR.keepBack(bot))
    carryOut(bot, GR.plan(bot, budget, { only = { [0] = true, [1] = true } }), false)

    if syncLvl and syncLvl < bot:getMainLvl() and bot:getMainJob() ~= 2 then
        local list, best = listFor(bot, 0), nil
        for _, e in ipairs(list or {}) do
            if e[2] <= syncLvl and owns(bot, e[1]) then
                best = e
                break
            end
        end

        if not best then
            -- the cheapest it can wear at that level (it is only for the sync), a one-handed one for a tank
            local cheap
            for _, e in ipairs(list or {}) do
                if e[2] <= syncLvl and not (role == 'tank' and e[5] == 1) and e[4] + GR.keepBack(bot) <= bot:getGil() and (not cheap or e[4] < cheap[4]) then
                    cheap = e
                end
            end

            if cheap and bot:getFreeSlotsCount() > 0 then
                local ok = pcall(function()
                    bot:delGil(cheap[4])
                    bot:addItem(cheap[1], 1)
                end)
                if ok then
                    note(string.format('%s buys a weapon for the Level Sync (Lv%d): item %d for %d gil', bot:getName(), syncLvl, cheap[1], cheap[4]))
                end
            end
        end
    end

    return GR.hasWeapon(bot)
end

function GR.equipOwned(bot)
    if not gearData() then
        return 0
    end

    local n = select(1, carryOut(bot, GR.plan(bot, 0), true))
    return n + GR.fillEmpty(bot)
end

-- in town: time for new gear? (level up, job change, or a while since the last look); true when it bought something
function GR.check(bot, force)
    if not gearData() then
        return false
    end

    local now = os.time()
    local key = bot:getMainJob() * 100 + bot:getMainLvl()
    local fresh = bot:getCharVar('[Bot]GearKey') ~= key
    if not force and not fresh and bot:getCharVar('[Bot]GearAt') + EVERY > now then
        return false
    end

    bot:setCharVar('[Bot]GearKey', key)
    bot:setCharVar('[Bot]GearAt', now)
    local budget = math.max(0, math.floor(math.min(bot:getGil() - GR.reserve(bot), bot:getGil() * GR.spendShare(bot))))
    local bought = carryOut(bot, GR.plan(bot, budget), false)
    -- (2026-12-05) still no weapon (its trip's share of gil did not reach one): a weapon with all the gil it can spare.
    -- After the trip, not before: first, it spent the trip's whole share on top of the weapon (the gear test's 45% cap)
    if not GR.hasWeapon(bot) and GR.weaponFirst(bot) then
        bought = bought + 1
    end
    if bought > 0 and math.random() < 0.35 and BotChat then
        local lines = { 'finally upgraded my gear :)', 'new gear!! feels good', 'spent all my gil on gear again lol', 'got some upgrades at the ah' }
        BotChat(bot:getID(), 0, lines[math.random(1, #lines)])
    end

    return bought > 0
end

-- for bots_growth.lua: shopping it did while you were away (quiet, no chat)
function GR.catchUp(bot)
    if not gearData() then
        return 0
    end

    local budget = math.max(0, math.floor(math.min(bot:getGil() - GR.reserve(bot), bot:getGil() * GR.spendShare(bot))))
    bot:setCharVar('[Bot]GearKey', bot:getMainJob() * 100 + bot:getMainLvl())
    bot:setCharVar('[Bot]GearAt', os.time())
    return select(1, carryOut(bot, GR.plan(bot, budget), true))
end

-- gear worth keeping: a piece of its job's list it can wear within KEEP_AHEAD levels and that beats what it has there
-- now (a level 15 bot keeps the level 30 drop it will wear in 15 levels; it sells what its job never wears)
function GR.useful(bot, id)
    if not gearData() then
        return false
    end

    local lvl = bot:getMainLvl()
    for _, slot in ipairs(SLOT_ORDER) do
        local list = listFor(bot, slot)
        local e = entryOf(list, id)
        if e and e[2] <= lvl + KEEP_AHEAD then
            local cur = entryOf(list, equipped(bot, slot))
            if not cur or e[3] > cur[3] then
                return true
            end
        end
    end

    return false
end

-- how well geared it is for its level (for !bots where and its chat): 'well geared', 'ok gear', 'old gear'
function GR.describe(bot)
    if not gearData() then
        return nil
    end

    local have, best = 0, 0
    for _, slot in ipairs({ 0, 4, 5, 6, 7, 8 }) do
        local list = listFor(bot, slot)
        if list then
            local e = entryOf(list, equipped(bot, slot))
            have = have + (e and e[3] or 0)
            local top = 0
            for _, x in ipairs(list) do
                if x[2] <= bot:getMainLvl() and x[3] > top then
                    top = x[3]
                end
            end

            best = best + top
        end
    end

    if best <= 0 then
        return nil
    end

    local r = have / best
    return r >= 0.8 and 'well geared' or (r >= 0.5 and 'ok gear' or 'old gear')
end

-- for the tests
GR._setData = function(d)
    data = d
end

return GR
