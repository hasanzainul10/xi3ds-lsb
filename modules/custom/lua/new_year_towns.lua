-----------------------------------
-- New Year, phase 4: the towns (XI: Forever Offline seasonal event)
-----------------------------------
-- While the New Year runs (new_year.lua):
--  * The New Year stall: the card moogle in Northern San d'Oria, Bastok Mines and Windurst Waters
--    (new_year_cards.lua) also sells old New Year and Starlight goods, as retail's event stalls did (prices from
--    the Starlight 2010 stall: fireworks, Kadomatsu and the Snowman furnishings at 10,000 gil; the Snowman Cap
--    with the later years' prizes).
--  * Ake and Ome (Northern San d'Oria, Port Bastok, Port Windurst; retail's New Year mandragoras since 2003) wish you
--    a happy New Year and give you an Ake-Ome Spirit once a New Year (retail 2014 on). It is a keepsake here: in
--    retail it unlocks the New Year Mandragora in Monstrosity, which this server's era leaves off.
--  * Chacharoon (Ru'Lude Gardens, retail 2018 on): trade him 1 to 100,000 gil for a New Year's Pouch with that much
--    in it, signed with your name. You can't open your own pouch, but your other characters can (send it by the
--    delivery box): the gil goes to whoever opens it. Phase 6, with the later years' prizes (retail 2024 on): a pouch
--    of 5,000 gil or more also brings a Special Gobbiedial Key, and 10,000 or more a Silver A.M.A.N. Voucher, one of
--    each an Earth day (the PC's date).
--  * Year of the Ox: the buffalo sometimes give one of the three Blazing Buffaloes cowbells (retail 2021). Bring all
--    three to Macchi Gazlitah (Ru'Lude Gardens) for the Buffalo mount.
--  * Year of the Horse: the Gleeful Alicorn very rarely gives the Alicorn mount (retail 2026).
--  The mounts follow the launcher's Mounts switch (mounts.lua) and are earned once.
--
-- Phase 6 (new_year_extras.lua) adds the Snake's tokens and the town decorations (!newyear peek).
--
-- NOT FROM RETAIL CAPTURES: the text (our own, in the chat log), the cowbell and Alicorn odds, and the stall's later
-- prices. Check them in game.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/npc_util')

local m = Module:new('new_year_towns')

xi = xi or {}
xi.newYear = xi.newYear or {}
local N = xi.newYear
local T = {}
N.towns = T

T.ITEM =
{
    AKE_OME_SPIRIT = 8736,
    POUCH          = 6536,
    COWBELLS       = { 4091, 4092, 4093 }, -- Blazing Buffaloes' Cowbell Alpha, Beta, Gamma
    SP_KEY         = 8973, -- Special Gobbiedial Key (phase 6)
    SILVER_VOUCHER = 9277, -- Silver A.M.A.N. Voucher (phase 6)
}

-- the stall: { item, price, later = after 2008 }
T.STOCK =
{
    { 4215, 440 },  -- Popstar
    { 4216, 252 },  -- Brilliant Snow
    { 4217, 252 },  -- Sparkling Hand
    { 4218, 672 },  -- Air Rider
    { 4167, 231 },  -- Cracker
    { 4168, 275 },  -- Twinkle Shower
    { 4169, 275 },  -- Little Comet
    { 87, 10000 },  -- Kadomatsu
    { 176, 10000 }, -- Snowman Knight
    { 177, 10000 }, -- Snowman Miner
    { 178, 10000 }, -- Snowman Mage
    { 10875, 5000, later = true }, -- Snowman Cap
}

T.AKE_OME =
{
    [17723674] = 'Ake', [17723675] = 'Ome', -- Northern San d'Oria
    [17744059] = 'Ake', [17744060] = 'Ome', -- Port Bastok
    [17760470] = 'Ake', [17760471] = 'Ome', -- Port Windurst
}
T.CHACHAROON = 17772785 -- Ru'Lude Gardens
T.MACCHI     = 17772598 -- Ru'Lude Gardens

T.POUCH_MIN = 1
T.POUCH_MAX = 100000

-- phase 6 (retail 2024 on, with the later years' prizes): one key and one voucher an Earth day (the PC's date);
-- a trade of 10,000 gil or more brings the voucher, 5,000 or more the key (two trades a day get both)
T.KEY_MIN     = 5000
T.VOUCHER_MIN = 10000

T.COWBELL_CHANCE = 0.08  -- an Ox family trade
T.ALICORN_CHANCE = 0.01  -- a Gleeful Alicorn trade
T.MOUNT_BUFFALO  = 29
T.MOUNT_ALICORN  = 38

-----------------------------------
-- small helpers
-----------------------------------
local function channel(name, fallback)
    return (xi.msg and xi.msg.channel and xi.msg.channel[name]) or fallback
end

local SAY = channel('NS_SAY', 13)
local SYS = channel('SYSTEM_3', 29)

local function say(player, who, text)
    player:printToPlayer(text, SAY, who)
end

local function tell(player, text)
    player:printToPlayer(text, SYS)
end

local function active()
    return N.state ~= nil and N.state.active == true
end

local function hasItem(player, id)
    local ok, has = pcall(function()
        return player:hasItem(id)
    end)
    return ok and has
end

local function animalKey()
    return N.animal and N.animal().key or nil
end

local function earnMount(player, source, mount, why)
    local M = xi.xifoMounts
    if M and type(M.earn) == 'function' then
        local ok, got = pcall(M.earn, player, source, mount, why)
        return ok and got
    end

    return false
end

-----------------------------------
-- the stall
-----------------------------------
T.stock = function()
    local out = {}
    for _, s in ipairs(T.STOCK) do
        if N.LATER ~= false or not s.later then
            table.insert(out, { s[1], s[2] })
        end
    end

    return out
end

T.openStall = function(player)
    if xi.shop and xi.shop.general then
        xi.shop.general(player, T.stock())
    end
end

-- the card moogle's talk (new_year_cards.lua asks this first): the stall or the cards
T.moogleMenu = function(player, npc, cardsTalk)
    player:customMenu({
        title   = 'Kupo! Happy New Year!',
        options =
        {
            {
                'Browse the New Year stall.',
                function(p)
                    T.openStall(p)
                end,
            },
            {
                'Ask about the Lucky Gods cards.',
                function(p)
                    cardsTalk(p, npc)
                end,
            },
        },
    })
end

-----------------------------------
-- Ake and Ome
-----------------------------------
T.akeOmeTrigger = function(player, npc)
    local name = T.AKE_OME[npc:getID()]
    local year = N.eventYear and N.eventYear() or 0
    if name == 'Ake' then
        say(player, name, 'Akemashite...')
    else
        say(player, name, '...omedetou! Happy New Year!')
    end

    if player:getCharVar('[NewYear]AkeOme') == year then
        return true
    end

    if npcUtil.giveItem(player, T.ITEM.AKE_OME_SPIRIT) then
        player:setCharVar('[NewYear]AkeOme', year)
        tell(player, 'A little of the mandragoras\' New Year cheer goes with you.')
    end

    return true
end

-----------------------------------
-- Chacharoon and the New Year's Pouch
-----------------------------------
local function pouchExdata(amount)
    return { [0] = amount % 256, [1] = math.floor(amount / 256) % 256, [2] = math.floor(amount / 65536) % 256, [3] = math.floor(amount / 16777216) % 256 }
end

T.pouchExdata = pouchExdata

T.pouchAmount = function(raw)
    raw = raw or {}
    return (raw[0] or 0) + (raw[1] or 0) * 256 + (raw[2] or 0) * 65536 + (raw[3] or 0) * 16777216
end

T.chacharoonTrigger = function(player, npc)
    say(player, 'Chacharoon', 'Happy New Year, nya! Trade me gil, anything from 1 to 100,000, and I\'ll wrap it in a New Year\'s Pouch with your name on it. A pouch is for giving: send it to someone else to open!')
    return true
end

-- phase 6: the daily key or voucher on top of the pouch (the gil all goes in the pouch)
local function earthDay()
    return tonumber(os.date('%Y%m%d')) or 0
end

T.chacharoonBonus = function(player, gil)
    if N.LATER == false then
        return nil
    end

    local today = earthDay()
    local pick = nil
    if gil >= T.VOUCHER_MIN and player:getCharVar('[NewYear]ChaVoucher') ~= today then
        pick = { T.ITEM.SILVER_VOUCHER, '[NewYear]ChaVoucher', 'a Silver A.M.A.N. Voucher' }
    elseif gil >= T.KEY_MIN and player:getCharVar('[NewYear]ChaKey') ~= today then
        pick = { T.ITEM.SP_KEY, '[NewYear]ChaKey', 'a Special Gobbiedial Key' }
    end

    if not pick then
        return nil
    end

    if npcUtil.giveItem(player, pick[1]) then
        player:setCharVar(pick[2], today)
        say(player, 'Chacharoon', string.format('And for such a generous pouch, %s, nya! One a day, so come back tomorrow.', pick[3]))
        return pick[1]
    end

    return nil
end

T.chacharoonTrade = function(player, npc, trade)
    local gil = trade:getGil()
    if gil <= 0 or trade:getSlotCount() ~= 1 then
        say(player, 'Chacharoon', 'Gil only, nya! That\'s what goes in a New Year\'s Pouch.')
        return true
    end

    if gil < T.POUCH_MIN or gil > T.POUCH_MAX then
        say(player, 'Chacharoon', 'Between 1 and 100,000 gil, nya. A pouch can\'t hold more than that!')
        return true
    end

    if not player:tradeComplete() then
        return true
    end

    local ok, item = pcall(function()
        return player:addItem({ id = T.ITEM.POUCH, signature = player:getName(), exdata = pouchExdata(gil) })
    end)
    if ok and item then
        say(player, 'Chacharoon', string.format('One New Year\'s Pouch with %d gil inside, signed by you. Happy New Year, nya!', gil))
        T.chacharoonBonus(player, gil)
    else
        player:addGil(gil)
        say(player, 'Chacharoon', 'Your bag is too full for a pouch, nya. Here\'s your gil back.')
    end

    return true
end

-----------------------------------
-- Macchi Gazlitah and the cowbells (Year of the Ox)
-----------------------------------
T.macchiTrade = function(player, npc, trade)
    if animalKey() ~= 'ox' then
        return false
    end

    local any = false
    for _, id in ipairs(T.ITEM.COWBELLS) do
        if trade:getItemQty(id) > 0 then
            any = true
        end
    end

    if not any then
        return false -- her usual trades
    end

    for _, id in ipairs(T.ITEM.COWBELLS) do
        if trade:getItemQty(id) ~= 1 then
            say(player, 'Macchi Gazlitah', 'One cowbell is a clank, two is a clatter. Bring me all three of the Blazing Buffaloes\' cowbells!')
            return true
        end
    end

    if xi.xifoMounts and xi.xifoMounts.has and xi.xifoMounts.has(player, T.MOUNT_BUFFALO) then
        say(player, 'Macchi Gazlitah', 'You already ride with the herd! Keep the bells as a memento.')
        return true
    end

    for _, id in ipairs(T.ITEM.COWBELLS) do
        trade:confirmItem(id, 1)
    end

    player:confirmTrade()
    say(player, 'Macchi Gazlitah', 'All three bells! The Blazing Buffaloes will follow that sound anywhere. One of them is yours.')
    earnMount(player, 'NewYearBuffalo', T.MOUNT_BUFFALO, 'the New Year of the Ox')
    return true
end

-----------------------------------
-- extra gifts from the creature families (new_year_creatures.lua calls these after an item trade)
-----------------------------------
T.creatureHook = function(player, npc, key)
    if key == 'ox' and math.random() < T.COWBELL_CHANCE then
        for _, id in ipairs(T.ITEM.COWBELLS) do
            if not hasItem(player, id) then
                if npcUtil.giveItem(player, id) then
                    tell(player, 'A cowbell falls from the buffalo\'s collar! Macchi Gazlitah in Ru\'Lude Gardens collects them.')
                    return true
                end

                return false
            end
        end
    elseif key == 'horse' and npc:getPacketName() == 'Gleeful Alicorn' and math.random() < T.ALICORN_CHANCE then
        if earnMount(player, 'NewYearAlicorn', T.MOUNT_ALICORN, 'the New Year of the Horse') then
            return true
        end
    end

    return false
end

N.creatureHooks = N.creatureHooks or {}
table.insert(N.creatureHooks, T.creatureHook)

-----------------------------------
-- the wrapper
-----------------------------------
T.handleTrigger = function(player, npc)
    if not active() or not player or not npc then
        return false
    end

    local id = npc:getID()
    if T.AKE_OME[id] then
        return T.akeOmeTrigger(player, npc)
    elseif id == T.CHACHAROON then
        return T.chacharoonTrigger(player, npc)
    end

    return false
end

T.handleTrade = function(player, npc, trade)
    if not active() or not player or not npc or not trade then
        return false
    end

    local id = npc:getID()
    if id == T.CHACHAROON then
        return T.chacharoonTrade(player, npc, trade)
    elseif id == T.MACCHI then
        return T.macchiTrade(player, npc, trade)
    end

    return false
end

local function run(fn, ...)
    local ok, handled = pcall(fn, ...)
    if not ok then
        print('[new_year] ' .. tostring(handled))
        return false
    end

    return handled == true
end

T.wrapInteraction = function()
    if type(InteractionGlobal) ~= 'table' or InteractionGlobal.newYearTownsWrapped then
        return
    end

    local originalTrigger = InteractionGlobal.onTrigger
    local originalTrade   = InteractionGlobal.onTrade

    InteractionGlobal.onTrigger = function(player, npc, fallbackFn)
        if run(T.handleTrigger, player, npc) then
            return 0
        end

        return originalTrigger(player, npc, fallbackFn)
    end

    InteractionGlobal.onTrade = function(player, npc, trade, fallbackFn)
        if run(T.handleTrade, player, npc, trade) then
            return
        end

        return originalTrade(player, npc, trade, fallbackFn)
    end

    InteractionGlobal.newYearTownsWrapped = true
end

m:addOverride('xi.server.onServerStart', function()
    super()
    T.wrapInteraction()
end)

return m
