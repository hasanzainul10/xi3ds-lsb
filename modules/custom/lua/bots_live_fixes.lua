-----------------------------------
-- Bot players: two fixes where bots are worse off than players (handoff L7). Loads after
-- bots_live.lua (modules/init.txt). Modes: bots_live.lua L.FEATURES.crate / .ninjatools.
-- Bug fixes, so they apply under every growth setting.
--
-- B22 crate: in a bot-only battlefield the leader opens the Armoury Crate at once, but the bots walk out 75 s after the
--   win and then leave the party (bots_bcnm.lua finish -> BotLeaveParty). A party's treasure pool only pays out an
--   item after 5 minutes (nobody lots), and the pool is deleted with its items when the last member leaves, so the
--   crate's items were lost. Now a bot that is out of the battlefield after a win waits in the party until the pool
--   has paid out (HOLD seconds after the win), then the run ends as before. Runs with a real player are not affected
--   (bots.lua only runs bcnm.think for bots without a real leader).
-- B21 ninja tools: no bot code buys ninja tools, and the server refuses ninjutsu without them, so NIN bots (and /NIN)
--   learned Utsusemi but could never cast it. Now, on its town gear check, a bot with NIN (main, or sub at level 12+)
--   keeps a stack of Shihei, bought at the NPC price, and does not sell it.
-- B21b ammo (2026-12-02, the user: rangers and corsairs need ammo or they are much less effective): no bot code buys
--   ammunition. Now, on its town gear check, a bot with a bow, crossbow or gun keeps a stack of the best ammo an NPC
--   sells that fits it (data/bots_ammo.lua: the server takes a ranged weapon off for ammo of another kind), and wears it.
-- Job tools (2026-12-05): the same restock for the other tools of its job: a ninja tool for each ninjutsu it knows (NIN
--   main, or sub at 12+), and a Corsair's cards for each Quick Draw of its level.
-- Job supplies (2026-12-05): a player may let the bots in their party have their consumables (Shihei, ninja tools,
--   cards, ammo) for free: topped up in the field too, at no gil cost (!bots supplies job free). Bots without a real
--   player in their party always buy them.
-- Supplies come before gear: they are bought first, and the gear budget keeps the gil for a restock (GR.reserve).
-- Logs: grep "[bots-live] crate" / "[bots-live] ninjatools" / "[bots-live] jobtools" / "[bots-live] ammo".
-----------------------------------
local L = require('modules/custom/lua/bots_live')
if L.fixesInstalled then
    return
end

-- ---- configuration (2026-12-05) -------------------------------------------------------------------------------------
-- the world default for the bots in a real player's party: 'stocked' (they buy their consumables with their own gil, in
-- town) or 'free' (topped up at no cost, in the field too). A player overrides it with !bots supplies job free|stocked.
L.SUPPLY_DEFAULT = L.SUPPLY_DEFAULT or 'stocked'
L.SUPPLY_VAR = 'BOTS_SUPPLIES'   -- char var on the player: 0 = the world default, 1 = free, 2 = stocked
L.SUPPLY_FIELD_EVERY = 45        -- seconds between two free top-ups of one bot in the field
-- -----------------------------------------------------------------------------------------------------------------

L.fixesInstalled = true
L.FEATURES.crate = L.FEATURES.crate or 'on'
L.FEATURES.ninjatools = L.FEATURES.ninjatools or 'on'
L.FEATURES.ammo = L.FEATURES.ammo or 'on'
L.FEATURES.jobtools = L.FEATURES.jobtools or 'on'

-- ---- B22: wait for the treasure pool after a bot-only battlefield win -----------------------------------------------
local HOLD = 5 * 60 + 20 -- the pool's 5 minutes, plus a little

local okB, BF = pcall(require, 'modules/custom/lua/bots_bcnm')
if okB and type(BF) == 'table' and type(BF.think) == 'function' then
    local think = BF.think
    BF.think = function(bot, st, ...)
        local bf = type(st) == 'table' and st.bf or nil
        local mode = L.mode('crate')
        if bf and bf.won and bf.wonAt and mode ~= 'off' then
            local okIn, inside = pcall(function()
                return bot:getBattlefield() ~= nil
            end)

            local left = bf.wonAt + HOLD - os.time()
            -- (C2) with lotting on it waits only while the pool still holds items (lotting empties it in seconds); the
            -- game's own pool object (bot:getTreasurePool():getItems())
            local pending = true
            if L.mode('loot') == 'on' then
                local okP, n = pcall(function()
                    local count = 0
                    for _, it in ipairs(bot:getTreasurePool():getItems()) do
                        if it.id and it.id ~= 0 then
                            count = count + 1
                        end
                    end

                    return count
                end)

                pending = not okP or n > 0
            end

            if okIn and not inside and left > 0 and pending then
                if not bf.liveCrateLogged then
                    bf.liveCrateLogged = true
                    L.log('crate', string.format('%s %s in the party %ds after the win (treasure pool)', bot:getName(),
                        mode == 'on' and 'waits' or 'WOULD wait', left))
                end

                if mode == 'on' then
                    return -- (stay in the party; the run ends on a later tick)
                end
            end
        end

        return think(bot, st, ...)
    end
else
    L.log('crate', 'bots_bcnm.lua not found or changed: crate fix not installed')
end

-- ---- B21: ninja tools -----------------------------------------------------------------------------------------------
local SHIHEI = xi.item.SHIHEI
-- (2026-12-02, the user: ninjas should keep plenty of tools so they don't run out in the field) a full stack
local KEEP_STACK, BUY_TO = 40, 99   -- restock below 40, up to 99
local KEEP_GIL = 500
L.KEEP_GIL = KEEP_GIL -- (bots_live_market.lua: the restock keeps this back too)
local NIN = 13

local function ninLevel(bot)
    local main, sub = 0, 0
    pcall(function()
        if bot:getMainJob() == NIN then
            main = bot:getMainLvl()
        end

        if bot:getSubJob() == NIN then
            sub = bot:getSubLvl()
        end
    end)

    return math.max(main, sub)
end

local function npcPrice(id)
    local okP, prices = pcall(require, 'modules/custom/lua/bots_npc_prices')
    return (okP and type(prices) == 'table' and prices[id]) or 124
end

L.SHIHEI_LOW = 15 -- (bots_live_jobtalk.lua warns the party below this)

-- ---- job tools (2026-12-05) -----------------------------------------------------------------------------------------
-- (the user: a ninja or corsair bot should have the tools its job abilities and spells use up) a few of each kind: there
-- are many kinds, and Shihei (Utsusemi) stays the big stack above
local TOOL_LOW, TOOL_TO = 10, 24
local CARD_LOW, CARD_TO = 10, 24
-- the ninjutsu spell ids (sql/spell_list.sql, skill 39): the tool each one uses is the spell's mpCost column
local NINJUTSU = {}
for id = 318, 354 do
    NINJUTSU[#NINJUTSU + 1] = id
end

for id = 505, 510 do
    NINJUTSU[#NINJUTSU + 1] = id
end

-- every Quick Draw is a Corsair Lv40 ability (sql/abilities.sql); each shot uses its card (corsair.lua
-- quickDrawDataTable). Trump Cards are left out: they cost far more and cover only a missing card.
local QUICK_DRAW_LEVEL = 40
local CARDS = { 'FIRE_CARD', 'ICE_CARD', 'WIND_CARD', 'EARTH_CARD', 'THUNDER_CARD', 'WATER_CARD', 'LIGHT_CARD', 'DARK_CARD' }

-- the tools its job uses besides Shihei: { id, low, to, what } - one per ninja tool of a ninjutsu it knows and can cast
-- now, and the Quick Draw cards of a Corsair (main job) of level 40+. Looked at again once a minute per bot.
local toolCache = {}
function L.jobTools(bot)
    local key = bot:getID()
    local c = toolCache[key]
    if c and os.time() - c.at < 60 then
        return c.list
    end

    local list, seen = {}, {}
    local nin = ninLevel(bot)
    if nin >= 12 then
        for _, spellId in ipairs(NINJUTSU) do
            pcall(function()
                if not bot:hasSpell(spellId) then
                    return
                end

                local sp = GetSpell(spellId)
                local lvl = tonumber(sp:getLevel(NIN)) or 255
                local tool = tonumber(sp:getMPCost()) or 0
                if
                    lvl > 0 and
                    lvl <= nin and
                    tool > 0 and
                    tool ~= SHIHEI and
                    not seen[tool]
                then
                    seen[tool] = true
                    list[#list + 1] = { id = tool, low = TOOL_LOW, to = TOOL_TO, what = 'ninja tool' }
                end
            end)
        end
    end

    if bot:getMainJob() == xi.job.COR and bot:getMainLvl() >= QUICK_DRAW_LEVEL then
        for _, name in ipairs(CARDS) do
            local id = xi.item[name]
            if id and not seen[id] then
                seen[id] = true
                list[#list + 1] = { id = id, low = CARD_LOW, to = CARD_TO, what = 'card' }
            end
        end
    end

    toolCache[key] = { at = os.time(), list = list }
    return list
end

-- the real player in a bot's party (the party leader when that is a real player, else the first one), or nil
-- (alliances, 2026-12-13) across the alliance too: the player a member of party 2 or 3 follows (alliance.lua)
function L.realLeader(bot)
    if xi.alliance and type(xi.alliance.controllerOf) == 'function' then
        local okC, controller = pcall(xi.alliance.controllerOf, bot)
        if okC then
            -- as bots.lua realLeader: only a player it shares a party or an alliance with. A squadmate on its way to its
            -- owner, or at home after a fall, has none yet (it is on its own, and buys its supplies)
            local okA, alliance = pcall(bot.getAlliance, bot)
            for _, member in pairs(controller ~= nil and okA and alliance or {}) do
                if member:getID() == controller:getID() then
                    return controller
                end
            end

            return nil
        end
    end

    local function real(m)
        local okI, mid = pcall(function()
            return m:getID()
        end)

        return okI and mid and not ((type(BotIsBot) == 'function' and BotIsBot(mid)) or (mid >= 16000000 and mid < 16777216))
    end

    local okL, leader = pcall(function()
        return bot:getPartyLeader()
    end)

    if okL and leader and real(leader) then
        return leader
    end

    local ok, members = pcall(function()
        return bot:getParty()
    end)

    for _, m in ipairs((ok and members) or {}) do
        if real(m) then
            return m
        end
    end

    return nil
end

-- 'free' or 'stocked': how this bot gets its consumables. Free only in a real player's party, by that player's choice
-- (L.SUPPLY_VAR) or the world default; a bot on its own or with other bots always buys them (the bot economy stays).
function L.supplyMode(bot)
    local leader = L.realLeader(bot)
    if not leader then
        return 'stocked'
    end

    local ok, v = pcall(function()
        return leader:getCharVar(L.SUPPLY_VAR)
    end)

    v = ok and tonumber(v) or 0
    if v == 1 then
        return 'free'
    elseif v == 2 then
        return 'stocked'
    end

    return L.SUPPLY_DEFAULT == 'free' and 'free' or 'stocked'
end

-- one consumable: s = { feature, id, label, have, low, to, price, note, equip }. Stocked: below s.low it buys up to s.to,
-- as many as it can afford keeping KEEP_GIL. Free: below three quarters of s.to it gets the rest at no cost (not at every
-- missing tool: each addItem makes a new stack, and a top-up after every cast would fill the bag with small ones).
local function restockItem(bot, s, free)
    local mode = L.mode(s.feature)
    local below = free and math.floor(s.to * 3 / 4) or s.low
    if mode == 'off' or s.have >= below then
        return
    end

    local n = s.to - s.have
    if not free then
        -- (2026-12-03 review: steps of 10 bought nothing when it could afford fewer) as many as it can afford
        n = math.min(n, math.floor((bot:getGil() - KEEP_GIL) / s.price))
    end

    if n <= 0 then
        L.log(s.feature, string.format('%s has %d %s and cannot afford more (%d gil)', bot:getName(), s.have, s.label, bot:getGil()))
        return
    end

    if bot:getFreeSlotsCount() < 1 then
        return
    end

    if mode == 'on' then
        if not free then
            bot:delGil(n * s.price)
        end

        bot:addItem(s.id, n)
        if s.equip and bot:getEquipID(xi.slot.AMMO) == 0 then
            pcall(function()
                bot:equipItem(s.id, xi.inv.INVENTORY, xi.slot.AMMO)
            end)
        end
    end

    local verb = free and 'got' or 'bought'
    L.log(s.feature, string.format('%s %s %d %s for %d gil (had %d%s)', bot:getName(), mode == 'on' and verb or string.format('WOULD %s', verb), n,
        s.label, free and 0 or n * s.price, s.have, s.note or ''))
end

-- (Squadmates V2, 2026-12-12, the owner) a squad mate's body whose supplies are never used up (squad_recruit_kit.lua
-- K.freeSupplies, battleutils.cpp HasFreeSupplies): it needs no tools or cards in its bag, and one stack of ammunition
function L.neverSpends(bot)
    local ok, v = pcall(function()
        return bot:getLocalVar('SQUAD_FREE_SUPPLIES')
    end)

    return ok and (tonumber(v) or 0) ~= 0
end

-- Shihei, then the other tools of its job (restockItem each)
local function restockTools(bot, free)
    if L.neverSpends(bot) then
        return
    end

    local nin = ninLevel(bot)
    if L.mode('ninjatools') ~= 'off' and nin >= 12 then
        pcall(restockItem, bot, { feature = 'ninjatools', id = SHIHEI, label = 'Shihei', have = L.carriedCount(bot, SHIHEI), low = KEEP_STACK,
            to = BUY_TO, price = npcPrice(SHIHEI), note = string.format(', NIN Lv%d', nin) }, free)
    end

    if L.mode('jobtools') ~= 'off' then
        for _, t in ipairs(L.jobTools(bot)) do
            pcall(restockItem, bot, { feature = 'jobtools', id = t.id, label = string.format('x %s %d', t.what, t.id),
                have = L.carriedCount(bot, t.id), low = t.low, to = t.to, price = npcPrice(t.id) }, free)
        end
    end
end

-- ---- B21b: ammunition ------------------------------------------------------------------------------------------------
local okA, AMMO = pcall(require, 'modules/custom/lua/bots_ammo')
AMMO = (okA and type(AMMO) == 'table' and AMMO.ranged and AMMO.ammo) and AMMO or nil
local AMMO_LOW, AMMO_TO = 40, 99 -- restock below 40, up to a stack of 99
L.AMMO_WARN = 15                 -- (bots_live_jobtalk.lua warns the party below this)
local CARRY_AMMO = { xi.inv.INVENTORY, xi.inv.WARDROBE, xi.inv.WARDROBE_2, xi.inv.WARDROBE_3, xi.inv.WARDROBE_4,
    xi.inv.WARDROBE_5, xi.inv.WARDROBE_6, xi.inv.WARDROBE_7 }

-- the kind of ammo its ranged weapon shoots: skill, sub-skill; nil without one (or a throwing weapon)
function L.ammoKind(bot)
    if not AMMO then
        return nil
    end

    local ok, rid = pcall(function()
        return bot:getEquipID(xi.slot.RANGED)
    end)
    local r = ok and AMMO.ranged[tonumber(rid) or 0]
    if not r then
        return nil
    end

    return r[1], r[2]
end

-- (2026-12-03 play test) what a ranged weapon shoots: skill, sub - nil for anything else (an instrument, a throwing weapon)
function L.rangedKindOf(id)
    local r = AMMO and AMMO.ranged[tonumber(id) or 0]
    if r then
        return r[1], r[2]
    end

    return nil
end

-- shootable ammo (arrows, bolts, bullets): what a bow, crossbow or gun takes
function L.isAmmo(id)
    return AMMO ~= nil and AMMO.ammo[tonumber(id) or 0] ~= nil
end

-- (2026-12-03 play test: a Thief asked for arrows "as an upgrade") does it have a weapon this ammo fits - worn, carried or
-- stored? (checked a minute per bot and ammo kind)
local SHOOTER_STORES = { xi.inv.INVENTORY, xi.inv.WARDROBE, xi.inv.WARDROBE_2, xi.inv.WARDROBE_3, xi.inv.WARDROBE_4,
    xi.inv.WARDROBE_5, xi.inv.WARDROBE_6, xi.inv.WARDROBE_7, xi.inv.MOG_CASE, xi.inv.MOG_SAFE, xi.inv.MOG_SAFE_2,
    xi.inv.STORAGE, xi.inv.MOG_LOCKER, xi.inv.MOG_SATCHEL, xi.inv.MOG_SACK }
local shooterCache = {}
function L.canShoot(bot, id)
    local okW, skill, sub = pcall(L.ammoKind, bot)
    if okW and skill and L.ammoFits(id, skill, sub) then
        return true
    end

    local key = bot:getID()
    local c = shooterCache[key]
    if not c or os.time() - c.at >= 60 then
        c = { at = os.time(), kinds = {} }
        for _, store in ipairs(SHOOTER_STORES) do
            local ok, items = pcall(function()
                return bot:getItems(store)
            end)
            for _, it in ipairs((ok and items) or {}) do
                pcall(function()
                    local s, u = L.rangedKindOf(it:getID())
                    if s then
                        c.kinds[#c.kinds + 1] = { s, u }
                    end
                end)
            end
        end

        shooterCache[key] = c
    end

    for _, k in ipairs(c.kinds) do
        if L.ammoFits(id, k[1], k[2]) then
            return true
        end
    end

    return false
end

-- the server keeps ammo on only with a ranged weapon of its skill and (except archery) its sub-skill
function L.ammoFits(id, skill, sub)
    local a = AMMO and AMMO.ammo[id]
    return a ~= nil and a[1] == skill and (skill == 25 or a[2] == sub)
end

-- the ammo it carries for its ranged weapon (bag and wardrobes, worn included): count, skill, sub - or nil
function L.ammoCount(bot)
    local skill, sub = L.ammoKind(bot)
    if not skill then
        return nil
    end

    local n = 0
    for _, c in ipairs(CARRY_AMMO) do
        local ok, items = pcall(function()
            return bot:getItems(c)
        end)
        for _, it in ipairs((ok and items) or {}) do
            pcall(function()
                if L.ammoFits(it:getID(), skill, sub) then
                    n = n + (tonumber(it:getQuantity()) or 1)
                end
            end)
        end
    end

    return n, skill, sub
end

-- ---- supplies a bot keeps through a job change (2026-12-02, the user: a bot that changes jobs must not sell its
-- tools or ammo while ninja or ranger is a favorite) ---------------------------------------------------------------
-- Shihei: while it plays Ninja (main, or sub at 12+) or Ninja is a favorite. Ammo: while it fits the ranged weapon it
-- has on, and - with Ranger or Corsair its current job or a favorite - all of its ammo, whatever it fits (the user: ranged
-- jobs switch between bows and guns; ammo is bought or crafted, rebuying it burns gil, and it rarely piles up). The
-- sellers ask yes/no per item and may sell a whole stack, so there is no surplus cap. Both sell guards use this:
-- bots_live_fixes.lua GR.useful below and bots_live_keep.lua's GR.useful (which decides for anything the job lists
-- know, ammo included).
local RANGED_JOBS = { xi.job.RNG, xi.job.COR }

-- its current main job, or a favorite (bots_live_favorites.lua fav.rank; with favorites off: any job it levelled)
local function playsOrFavors(bot, job)
    local okM, main = pcall(function()
        return bot:getMainJob()
    end)
    if okM and main == job then
        return true
    end

    if L.fav and type(L.fav.rank) == 'function' then
        local ok, r = pcall(L.fav.rank, bot, job)
        return ok and (tonumber(r) or 0) > 0
    end

    return false
end

L.playsOrFavors = playsOrFavors

function L.keepsSupply(bot, id)
    if id == SHIHEI and L.neverSpends(bot) then
        return false -- (2026-12-12) what is left from before may go
    end

    if id == SHIHEI then
        return L.mode('ninjatools') == 'on' and (ninLevel(bot) >= 12 or playsOrFavors(bot, xi.job.NIN))
    end

    -- (2026-12-05) the other tools of its job (L.jobTools), while it plays the job
    if L.mode('jobtools') == 'on' and not L.neverSpends(bot) then
        for _, t in ipairs(L.jobTools(bot)) do
            if t.id == id then
                return true
            end
        end
    end

    if not (AMMO and AMMO.ammo[id]) or L.mode('ammo') ~= 'on' then
        return false
    end

    local okK, skill, sub = pcall(L.ammoKind, bot)
    if okK and skill and L.ammoFits(id, skill, sub) then
        return true
    end

    for _, job in ipairs(RANGED_JOBS) do
        if playsOrFavors(bot, job) then
            return true
        end
    end

    return false
end

-- (2026-12-02 review) how many it carries (bag and wardrobes): getItemCount also counts the Mog Safe and other storage
function L.carriedCount(bot, id)
    local n = 0
    for _, c in ipairs(CARRY_AMMO) do
        local ok, items = pcall(function()
            return bot:getItems(c)
        end)
        for _, it in ipairs((ok and items) or {}) do
            pcall(function()
                if it:getID() == id then
                    n = n + (tonumber(it:getQuantity()) or 1)
                end
            end)
        end
    end

    return n
end

-- the best ammo an NPC sells that fits and that it can wear now: id, price - or nil
local function npcPriceOf(id)
    local okP, prices = pcall(require, 'modules/custom/lua/bots_npc_prices')
    return okP and type(prices) == 'table' and prices[id] or nil
end

-- (2026-12-02 review) everyday ammo only: elemental arrows (81-140 gil a round) are left out, or a Lv45 ranger bought
-- a dozen of them instead of a stack of Silver Arrows (17)
L.AMMO_MAX_PRICE = L.AMMO_MAX_PRICE or 60

-- (2026-12-03 play test: a ranger asked to go shopping, then could buy only half a stack) what it is low on and what it
-- can afford: { what = 'shihei' | 'ammo', skill, sub, have, want, price, can (rounds or tools it can buy keeping
-- KEEP_GIL), gil (more gil it needs for the full stack, KEEP_GIL included - the restock keeps it - rounded up to 50) }
-- - nil when nothing is low
-- which: 'shihei' or 'ammo' (2026-12-03 review: the warning about arrows quoted the Shihei need) - nil: the first low
function L.supplyNeed(bot, which)
    -- (2026-12-05) with free supplies it needs no gil and no trip to town for them
    if L.supplyMode(bot) == 'free' then
        return nil
    end

    local function need(what, have, want, price, skill, sub)
        local spare = math.max(0, bot:getGil() - KEEP_GIL)
        local can = math.min(want, math.floor(spare / price))
        -- (2026-12-03 play test: with 100 gil it asked for 400, got it, and still could not buy: the restock keeps
        -- KEEP_GIL) what the stack costs plus what it lacks of KEEP_GIL
        local gil = math.max(0, want * price + KEEP_GIL - bot:getGil())
        return { what = what, have = have, want = want, price = price, can = can, gil = math.ceil(gil / 50) * 50, skill = skill, sub = sub }
    end

    if which ~= 'ammo' and L.mode('ninjatools') == 'on' and ninLevel(bot) >= 12 then
        local have = L.carriedCount(bot, SHIHEI)
        if have < KEEP_STACK then
            return need('shihei', have, BUY_TO - have, npcPrice(SHIHEI))
        end
    end

    -- (2026-12-15) not for its outfit's ammunition (L.kitAmmo): the kit issues it
    if which ~= 'shihei' and L.mode('ammo') == 'on' and L.kitAmmo(bot) == 0 then
        local have, skill, sub = L.ammoCount(bot)
        if have and have < AMMO_LOW then
            local id, price = L.bestAmmo(bot, skill, sub)
            if id and price then
                return need('ammo', have, AMMO_TO - have, price, skill, sub)
            end
        end
    end

    return nil
end

function L.bestAmmo(bot, skill, sub)
    local lvl = bot:getMainLvl()
    local best, bestLvl, bestPrice
    for id, a in pairs((AMMO and AMMO.ammo) or {}) do
        local price = npcPriceOf(id)
        if price and price <= L.AMMO_MAX_PRICE and L.ammoFits(id, skill, sub) and a[3] <= lvl then
            local okE, can = pcall(function()
                return bot:canEquipItem(id, true)
            end)
            if (not okE or can) and (not best or a[3] > bestLvl or (a[3] == bestLvl and price < bestPrice)) then
                best, bestLvl, bestPrice = id, a[3], price
            end
        end
    end

    return best, bestPrice
end

-- (2026-12-15, Discord Jaymz: a Thief with Acid Bolt chosen and locked wore Rusty Bolt) a squad mate's body whose outfit names
-- its ammunition: squad_recruit_kit.lua issues that stack and puts it on (local var SQUAD_AMMO_KIT = its item id). -> that id,
-- or 0: a free bot or a mate whose outfit has none, restocked as before
function L.kitAmmo(bot)
    local ok, v = pcall(function()
        return bot:getLocalVar('SQUAD_AMMO_KIT')
    end)

    return ok and (tonumber(v) or 0) or 0
end

-- ammo for its ranged weapon (restockItem): the best an NPC sells that fits, worn if its ammo slot is empty
local function restockAmmo(bot, free)
    if L.mode('ammo') == 'off' then
        return
    end

    -- (2026-12-15, Discord Jaymz) its outfit's ammunition (L.kitAmmo): nothing bought or given here; an empty slot gets only
    -- that one, from what it carries
    local kit = L.kitAmmo(bot)
    if kit ~= 0 then
        if L.mode('ammo') == 'on' and bot:getEquipID(xi.slot.AMMO) == 0 then
            for _, c in ipairs(CARRY_AMMO) do
                for _, it in ipairs(bot:getItems(c) or {}) do
                    if bot:getEquipID(xi.slot.AMMO) == 0 and it:getID() == kit then
                        bot:equipItem(kit, c, xi.slot.AMMO)
                    end
                end
            end
        end

        return
    end

    local have, skill, sub = L.ammoCount(bot)
    if not have then
        return
    end

    -- (2026-12-12) never used up: what it has is enough (its outfit's, as a rule); a second kind only filled its bag
    if have > 0 and L.neverSpends(bot) then
        if L.mode('ammo') == 'on' and bot:getEquipID(xi.slot.AMMO) == 0 then
            for _, c in ipairs(CARRY_AMMO) do
                for _, it in ipairs(bot:getItems(c) or {}) do
                    local id = it:getID()
                    if bot:getEquipID(xi.slot.AMMO) == 0 and L.ammoFits(id, skill, sub) and bot:canEquipItem(id, true) then
                        bot:equipItem(id, c, xi.slot.AMMO)
                    end
                end
            end
        end

        return
    end

    local id, price = L.bestAmmo(bot, skill, sub)
    if not id then
        if have < AMMO_LOW then
            L.log('ammo', string.format('%s has %d ammo and no NPC sells ammo for its ranged weapon at its level', bot:getName(), have))
        end

        return
    end

    -- (2026-12-03 review: steps of 12 bought nothing when it could afford 11) as many as it can afford, the count
    -- L.supplyNeed promised (restockItem)
    restockItem(bot, { feature = 'ammo', id = id, label = string.format('x ammo %d', id), have = have, low = AMMO_LOW, to = AMMO_TO,
        price = price, equip = true }, free)
end

-- (2026-12-05) free supplies in the field: a bot in a real player's party that chose them gets its consumables topped
-- up every L.SUPPLY_FIELD_EVERY seconds wherever it is, not only on a town visit (no ranged weapon is bought here).
-- Looked at every FIELD_SCAN seconds over the online bots, each bot at most every L.SUPPLY_FIELD_EVERY seconds.
local FIELD_SCAN = 15
local lastScan, nextTopUp = 0, {}

-- (2026-12-15) asks the recruit kit (squad_recruit_kit.lua) about a squad mate's body: false without it
local function kitSays(bot, what)
    local R = rawget(xi, 'recruits')
    local K = type(R) == 'table' and rawget(R, 'kit') or nil
    if type(K) ~= 'table' or type(K[what]) ~= 'function' then
        return false
    end

    local ok, yes = pcall(K[what], bot)
    return ok and yes == true
end
function L.fieldTopUp()
    if type(BotList) ~= 'function' or os.time() - lastScan < FIELD_SCAN then
        return
    end

    lastScan = os.time()
    for id, row in pairs(BotList() or {}) do
        if row.online and os.time() >= (nextTopUp[id] or 0) then
            nextTopUp[id] = os.time() + L.SUPPLY_FIELD_EVERY
            pcall(function()
                local bot = GetPlayerByID(id)
                -- (2026-12-15, the owner: mate inventory) not a squad mate's body with the "Supplies" perk off at world levels
                -- 1 and 2 (squad_recruit_kit.lua K.buysSupplies): nothing is free for it, whatever "!bots supplies" says. With
                -- the perk on, a map server whose supplies are not used up adds nothing here (L.neverSpends) and only puts
                -- its ammunition back on; an older one tops up its tools as before (they are used up)
                if bot and L.supplyMode(bot) == 'free' and not kitSays(bot, 'buysSupplies') then
                    pcall(restockTools, bot, true)
                    pcall(restockAmmo, bot, true)
                end
            end)
        end
    end
end

-- !bots supplies [job free|stocked|default]: how the bots in your party get their job consumables (L.SUPPLY_VAR)
function L.suppliesCommand(player, what, value)
    what = string.lower(what or '')
    value = string.lower(value or '')
    local channel = xi.msg.channel.SYSTEM_3
    local choice = { free = 1, stocked = 2, default = 0 }
    if what == 'job' and choice[value] then
        player:setCharVar(L.SUPPLY_VAR, choice[value])
    elseif what ~= '' then
        player:printToPlayer('[Bots] Usage: !bots supplies | !bots supplies job free | stocked | default', channel)
        return
    end

    local v = tonumber(player:getCharVar(L.SUPPLY_VAR)) or 0
    local mode = (v == 1 and 'free') or (v == 2 and 'stocked') or L.SUPPLY_DEFAULT
    local text = {
        free = 'the bots in your party get their job consumables (ninja tools, cards, ammo) for free, topped up in the field too.',
        stocked = 'the bots in your party buy their job consumables (ninja tools, cards, ammo) with their own gil, in town.',
    }
    player:printToPlayer(string.format('[Bots] Job supplies: %s%s: %s', mode, v == 0 and ' (world default)' or '', text[mode] or text.stocked), channel)
    player:printToPlayer('[Bots] Change it with !bots supplies job free | stocked | default. Bots outside your party always buy their own.', channel)
end

local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')
if
    okG and
    type(GR) == 'table' and
    type(GR.check) == 'function' and
    type(GR.useful) == 'function'
then
    local check = GR.check
    -- the supplies restock (Shihei, a ranged piece, ammo) on its own (2026-12-03 review): the gear check runs it first,
    -- and bots_live_inventory.lua runs it alone for party bots in town when only the supplies features are on
    -- opts.noRanged (2026-12-15): no ranged weapon is bought (a squad mate's body: bots_live_inventory.lua)
    local function restockSupplies(bot, opts)
        -- (2026-12-05) Shihei and the other job tools through one table (restockTools); free in a player's party when
        -- that player chose it (L.supplyMode)
        local free = L.supplyMode(bot) == 'free'
        pcall(restockTools, bot, free)

        local amode = (type(opts) == 'table' and opts.noRanged) and 'off' or L.mode('ammo')
        -- (2026-12-03, the user: will bards shop for instruments, rangers for bows?) upstream's shopping lists have no
        -- ranged slot (bots_gear_data.lua), so no bot ever bought a bow, gun or instrument. A Ranger, Corsair or Bard (the
        -- jobs the ranged slot is the tool of) buys the best ranged piece an NPC sells for its job and level when its slot
        -- is empty or it is a true upgrade (L.upgradeFor), within the value-for-money share (bots_live_market.lua
        -- BUY_SHARE_MIN/MAX); never a fishing rod. It is worn at once, so its ammo is bought next.
        if amode ~= 'off' then
            pcall(function()
                local job = bot:getMainJob()
                local INDEX = L.gearIndex
                if not INDEX or not (job == xi.job.RNG or job == xi.job.COR or job == xi.job.BRD) or type(L.upgradeFor) ~= 'function' then
                    return
                end

                local lvl = bot:getMainLvl()
                local best, bestScore, bestPrice
                for id, e in pairs(INDEX) do
                    local s = bit.band(e[2], 4) ~= 0 and e[6][job]
                    local price = s and s > 0 and e[1] <= lvl and e[7] ~= 1 and npcPriceOf(id)
                    if price and (not best or s > bestScore) and not (type(L.isRod) == 'function' and L.isRod(id)) then
                        local okE, can = pcall(function()
                            return bot:canEquipItem(id, true)
                        end)
                        if not okE or can then
                            best, bestScore, bestPrice = id, s, price
                        end
                    end
                end

                if not best or bot:hasItem(best) then
                    return
                end

                local okU, u = pcall(L.upgradeFor, bot, best, true)
                if not okU or not u then
                    return
                end

                local reserve = type(GR.reserve) == 'function' and GR.reserve(bot) or KEEP_GIL
                local spend = math.max(0, bot:getGil() - reserve)
                local share = math.min(L.BUY_SHARE_MAX or 0.75, (L.BUY_SHARE_MIN or 0.25) + 0.5 * (u.rel or 1))
                if bestPrice > spend * share then
                    L.log('ammo', string.format('%s would like ranged item %d (%d gil) but keeps its gil (%d spendable)', bot:getName(), best, bestPrice, spend))
                    return
                end

                if bot:getFreeSlotsCount() < 1 then
                    return
                end

                -- (2026-12-03 review: a Ranger with a bow and arrows bought a gun, the arrows came off and it had no room or
                -- gil left for bullets) a piece whose ammo clashes with the worn ammo: only with a slot and the gil for a
                -- dozen rounds of its own ammo too (bought right after)
                local skillN, subN = L.rangedKindOf(best)
                local wornAmmo = bot:getEquipID(xi.slot.AMMO)
                if skillN and wornAmmo ~= 0 and L.isAmmo(wornAmmo) and not L.ammoFits(wornAmmo, skillN, subN) then
                    local ammoId, ammoPrice = L.bestAmmo(bot, skillN, subN)
                    if not ammoId or bot:getFreeSlotsCount() < 2 or bot:getGil() - bestPrice < KEEP_GIL + 12 * ammoPrice then
                        return
                    end
                end

                if amode == 'on' then
                    bot:delGil(bestPrice)
                    bot:addItem(best, 1)
                    -- (2026-12-03 review: L.dress does nothing with keep off, and the bow stayed in the bag) put on here;
                    -- a clashing ammo stack comes off (its own ammo is bought next, in this same check)
                    pcall(function()
                        bot:equipItem(best, xi.inv.INVENTORY, xi.slot.RANGED)
                    end)
                end

                L.log('ammo', string.format('%s %s ranged item %d for %d gil (its %s slot was %s)', bot:getName(), amode == 'on' and 'bought' or 'WOULD buy', best,
                    bestPrice, 'ranged', bot:getEquipID(xi.slot.RANGED) == best and 'filled' or 'empty or weaker'))
            end)
        end

        -- ammo for its ranged weapon: a stack, then worn if its ammo slot is empty
        pcall(restockAmmo, bot, free)
    end

    L.restockSupplies = restockSupplies

    -- (2026-12-11) what a bot in a player's party buys before gear, when it is sent shopping or stands in a town: its
    -- supplies, then the scrolls and dice it is missing (bots_party.lua P.buyScrolls: until now only bots on their own
    -- bought them). Returns how many spells and rolls it learned.
    function L.buyEssentials(bot)
        pcall(restockSupplies, bot)
        local okP, P = pcall(require, 'modules/custom/lua/bots_party')
        if not okP or type(P) ~= 'table' or type(P.buyScrolls) ~= 'function' then
            return 0
        end

        local okB, n = pcall(P.buyScrolls, bot)
        n = okB and tonumber(n) or 0
        if n > 0 then
            L.log('scrolls', string.format('%s bought and learned %d spells or rolls', bot:getName(), n))
        end

        return n
    end

    L.extend(GR, 'check', 'fixes', function(check, bot, ...)
        pcall(restockSupplies, bot)
        return check(bot, ...)
    end)

    -- the gear budget keeps the gil for one restock of its supplies (Shihei, ammo). L.supplyReserve is that amount
    -- (bots_live_market.lua's Live reserve, which wraps this one, keeps at least it too)
    function L.supplyReserve(bot)
        local extra = 0
        pcall(function()
            -- (2026-12-03 review: watch must change nothing) only when the feature is on
            if L.mode('ninjatools') == 'on' and ninLevel(bot) >= 12 then
                extra = extra + BUY_TO * npcPrice(SHIHEI)
            end

            if L.mode('ammo') == 'on' then
                local skill, sub = L.ammoKind(bot)
                if skill then
                    -- (2026-12-02 review: "skill and L.bestAmmo(...)" kept only the id, so no ammo gil was kept back)
                    local _, price = L.bestAmmo(bot, skill, sub)
                    extra = extra + (price and AMMO_TO * price or 0)
                end
            end
        end)

        return extra
    end

    if type(GR.reserve) == 'function' then
        L.extend(GR, 'reserve', 'fixes', function(reserve, bot, ...)
            return reserve(bot, ...) + L.supplyReserve(bot)
        end)
    end

    -- never sell the tools it needs (bots_craft keeps() asks GR.useful for every item it might list)
    L.extend(GR, 'useful', 'fixes', function(useful, bot, id, ...)
        -- (its Shihei and ammo, through a job change while Ninja / Ranger / Corsair is a favorite: L.keepsSupply)
        local okS, keeps = pcall(L.keepsSupply, bot, id)
        if okS and keeps then
            return true
        end

        -- (2026-12-05) a Corsair die it will use to learn a roll (spells from scrolls on: bots_party.lua P.dieUse)
        local okD, die = pcall(function()
            return xi.bots.dieUse(bot, id)
        end)

        if okD and die then
            return true
        end

        return useful(bot, id, ...)
    end)
else
    L.log('ninjatools', 'bots_gear.lua not found or changed: ninja tools fix not installed')
end

L.ninLevel = ninLevel

-- (2026-12-02 economy review, the user: a bot on its own must not burn the supplies it is earning gil for) without a real
-- player in its party a bot keeps a reserve: it shoots only while it has more than AMMO_SOLO_RESERVE rounds, and casts
-- Utsusemi only with more than SHIHEI_SOLO_RESERVE Shihei. With a player it uses them freely (and says when it runs low).
L.AMMO_SOLO_RESERVE = L.AMMO_SOLO_RESERVE or 30
L.SHIHEI_SOLO_RESERVE = L.SHIHEI_SOLO_RESERVE or 20
local UTSUSEMI = { [338] = true, [339] = true, [340] = true }

local function onItsOwn(bot)
    local ok, members = pcall(function()
        return bot:getParty()
    end)
    for _, m in ipairs((ok and members) or {}) do
        local okI, mid = pcall(function()
            return m:getID()
        end)
        if okI and mid and not ((type(BotIsBot) == 'function' and BotIsBot(mid)) or (mid >= 16000000 and mid < 16777216)) then
            return false
        end
    end

    return true
end

L.onItsOwn = onItsOwn

-- (2026-12-02 play test: bots.cpp registers BotShoot / BotCast in its OnInit, after the modules load, so a check at load
-- never found them and the reserve was never in place) wrapped on the first bot tick that finds them, once
local function wrapShoot()
    local shoot = BotShoot
    BotShoot = function(id, ...)
        if L.mode('ammo') == 'on' then
            local okB, bot = pcall(GetPlayerByID, id)
            if okB and bot and onItsOwn(bot) then
                local okN, n = pcall(L.ammoCount, bot)
                if okN and n and n <= L.AMMO_SOLO_RESERVE then
                    return false
                end
            end
        end

        return shoot(id, ...)
    end
end

-- (2026-12-03 review) not installed: upstream's party AI (bots_party.lua) ignores BotCast's answer - a refused
-- Utsusemi was chosen again every 5 s and every lower rule (weapon skills, abilities) starved. Its spell check
-- (canCast) is local there, so the choice can't be steered from here. Kept for when upstream checks ninja tools.
local function wrapCast()
    local cast = BotCast
    BotCast = function(id, spellId, ...)
        if UTSUSEMI[tonumber(spellId) or 0] and L.mode('ninjatools') == 'on' then
            local okB, bot = pcall(GetPlayerByID, id)
            if okB and bot and onItsOwn(bot) then
                local okN, n = pcall(function()
                    return L.carriedCount(bot, SHIHEI)
                end)
                if okN and (tonumber(n) or 0) <= L.SHIHEI_SOLO_RESERVE then
                    return false
                end
            end
        end

        return cast(id, spellId, ...)
    end
end

local wrapped = { shoot = false, cast = false }
local function wrapBindings()
    if not wrapped.shoot and type(BotShoot) == 'function' then
        wrapShoot()
        wrapped.shoot = true
    end

    wrapped.cast = true -- (see wrapCast: not installed)
    if wrapped.shoot and not wrapped.said then
        wrapped.said = true
        L.log('fixes', 'supplies reserve on its own: in place (BotShoot; Utsusemi left to upstream)')
    end
end

L.wrapBindings = wrapBindings
wrapBindings()
if xi.bots and type(xi.bots.onTick) == 'function' then
    L.extend(xi.bots, 'onTick', 'fixes', function(onTick, ...)
        if not (wrapped.shoot and wrapped.cast) then
            pcall(wrapBindings)
        end

        pcall(L.fieldTopUp) -- (2026-12-05: free supplies for party bots, in the field)
        return onTick(...)
    end)
end
L.log('fixes', string.format('installed (crate %s, ninjatools %s, jobtools %s, ammo %s, supplies default %s)', L.mode('crate'), L.mode('ninjatools'),
    L.mode('jobtools'), L.mode('ammo'), L.SUPPLY_DEFAULT))
