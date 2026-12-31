-----------------------------------
-- New Year, phase 2: the New Year's Gift, the children and the Hoary Spire (XI: Forever Offline seasonal event)
-----------------------------------
-- Retail's mini-quest from 2007 on (BG Wiki, New Year 2007, 2008 and 2013 guides), while the New Year runs
-- (new_year.lua):
--  1. A lucky creature family (new_year_creatures.lua) sometimes gives you a New Year's Gift.
--  2. Trade it to a child: Jeanparmand (Northern San d'Oria), Bunta (Bastok Markets) or Pyru-Copyru (Port Windurst).
--     "Something from my pocket" gets you a Battledore (a level 1 club for every job); once you have one, the
--     child gives you a firework instead. The other answers use the gift up and the child just thanks you, as in
--     retail.
--  3. Wear the Battledore and talk to Dilauriome on the upper deck of the Windurst-Jeuno airship. Trade him a sheet of
--     Bast Parchment and two jars of Black Ink, still wearing it, for the Hoary Spire (a wall painting, Rare).
-- Outside the New Year these NPCs say and do what they always do.
--
-- Left out: using a New Year's Gift yourself. Retail gave a small effect that depended on the language written on it
-- (the English one gave fishing support), and the other two were not recorded well enough to copy.
--
-- How it hooks in: like starlight_smilebringers.lua, a wrapper around InteractionGlobal.onTrigger / onTrade answers
-- these four NPCs first (by id) while the event runs and hands everything else on untouched.
--
-- NOT FROM RETAIL CAPTURES: the dialogue is our own text in the chat log, and the choice uses the server's menu
-- window instead of the retail cutscene. Check it in game.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/npc_util')

local m = Module:new('new_year_gifts')

xi = xi or {}
xi.newYear = xi.newYear or {}
local N = xi.newYear
local G = {}
N.gifts = G

G.ITEM =
{
    GIFTS          = { 4176, 4177, 4178 }, -- New Year's Gift (three kinds)
    BATTLEDORE     = 18846,
    HOARY_SPIRE    = 192,
    BAST_PARCHMENT = 1134,
    BLACK_INK      = 929,
    FIREWORKS      = { 4215, 4216, 4217, 4169, 4168 }, -- Popstar, Brilliant Snow, Sparkling Hand, Little Comet, Twinkle Shower
}

-- the children (npc id = zone data) and Dilauriome
G.CHILDREN =
{
    [17723672] = { name = 'Jeanparmand', zone = 231 }, -- Northern San d'Oria
    [17739969] = { name = 'Bunta',       zone = 235 }, -- Bastok Markets
    [17760469] = { name = 'Pyru-Copyru', zone = 240 }, -- Port Windurst
}
G.DILAURIOME = 17698837 -- Windurst-Jeuno Airship (zone 225)

local MAIN_SLOT = (xi.slot and xi.slot.MAIN) or 0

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

local function inInventory(player, id)
    local ok, has = pcall(function()
        return player:hasItem(id, 0)
    end)
    return ok and has
end

local function giftIn(trade)
    for _, id in ipairs(G.ITEM.GIFTS) do
        if trade:getItemQty(id) > 0 then
            return id
        end
    end

    return nil
end

local function onlyItems(trade, wanted)
    -- wanted = { [itemId] = qty }: the trade holds exactly these and nothing else
    local count = 0
    for id, qty in pairs(wanted) do
        if trade:getItemQty(id) ~= qty then
            return false
        end

        count = count + 1
    end

    return trade:getSlotCount() == count and trade:getGil() == 0
end

local function wearingBattledore(player)
    local ok, id = pcall(function()
        return player:getEquipID(MAIN_SLOT)
    end)
    return ok and id == G.ITEM.BATTLEDORE
end

-----------------------------------
-- the children
-----------------------------------
G.childTrigger = function(player, npc)
    local child = G.CHILDREN[npc:getID()]
    say(player, child.name, 'Happy New Year! Did the lucky animals give you anything? Grown-ups always have New Year\'s presents for kids, you know.')
    return true
end

-- what the menu answer does (split out so the test can call it)
G.answer = function(player, child, giftId, choice)
    if choice == 'not_now' then
        say(player, child.name, 'Aww...')
        return
    end

    if not inInventory(player, giftId) then
        say(player, child.name, 'Huh? Where did the present go?')
        return
    end

    if choice == 'pocket' then
        local have = hasItem(player, G.ITEM.BATTLEDORE)
        local prize = have and G.ITEM.FIREWORKS[math.random(1, #G.ITEM.FIREWORKS)] or G.ITEM.BATTLEDORE
        player:delItem(giftId, 1)
        if npcUtil.giveItem(player, prize) then
            if have then
                say(player, child.name, 'You already have a battledore? Then take this! Light it at midnight!')
            else
                say(player, child.name, 'Something from your pocket for something from mine! It\'s my battledore. Show it to the man with the paintings on the airship to Windurst, he loves them!')
            end
        else
            -- no room: give the present back
            npcUtil.giveItem(player, giftId)
            say(player, child.name, 'Your bag is too full to carry anything! Come back when it isn\'t.')
        end
    elseif choice == 'happy' then
        player:delItem(giftId, 1)
        say(player, child.name, 'For me? Thank you! Happy New Year!')
    end
end

G.childTrade = function(player, npc, trade)
    local child = G.CHILDREN[npc:getID()]
    local giftId = giftIn(trade)
    if not giftId then
        return false
    end

    -- nothing is taken by the trade itself: the answer below takes the present
    player:customMenu({
        title   = string.format('Give %s the New Year\'s Gift?', child.name),
        options =
        {
            {
                'Something from my pocket.',
                function(p)
                    G.answer(p, child, giftId, 'pocket')
                end,
            },
            {
                'Happy New Year! It\'s yours.',
                function(p)
                    G.answer(p, child, giftId, 'happy')
                end,
            },
            {
                'Not now.',
                function(p)
                    G.answer(p, child, giftId, 'not_now')
                end,
            },
        },
    })
    return true
end

-----------------------------------
-- Dilauriome and the Hoary Spire
-----------------------------------
local DILAURIOME = 'Dilauriome'

G.dilauriomeTrigger = function(player, npc)
    if not wearingBattledore(player) then
        return false -- his usual lines
    end

    if hasItem(player, G.ITEM.HOARY_SPIRE) then
        say(player, DILAURIOME, 'A fine battledore! I see my Hoary Spire already hangs in your Mog House. Happy New Year!')
    else
        say(player, DILAURIOME, 'Is that a battledore? A child of the nations gave it to you? Wonderful! Bring me a sheet of Bast Parchment and two jars of Black Ink, and I will paint you something for the New Year.')
    end

    return true
end

G.dilauriomeTrade = function(player, npc, trade)
    local wanted = { [G.ITEM.BAST_PARCHMENT] = 1, [G.ITEM.BLACK_INK] = 2 }
    if trade:getItemQty(G.ITEM.BAST_PARCHMENT) == 0 and trade:getItemQty(G.ITEM.BLACK_INK) == 0 then
        return false
    end

    if not wearingBattledore(player) then
        say(player, DILAURIOME, 'Parchment and ink? What would I paint, and for whom? You do not look like someone with a New Year\'s story to tell.')
        return true
    end

    if not onlyItems(trade, wanted) then
        say(player, DILAURIOME, 'One sheet of Bast Parchment and two jars of Black Ink, nothing more and nothing less.')
        return true
    end

    if hasItem(player, G.ITEM.HOARY_SPIRE) then
        say(player, DILAURIOME, 'You already have my Hoary Spire. One is all a wall needs!')
        return true
    end

    trade:confirmItem(G.ITEM.BAST_PARCHMENT, 1)
    trade:confirmItem(G.ITEM.BLACK_INK, 2)
    player:confirmTrade()
    if npcUtil.giveItem(player, G.ITEM.HOARY_SPIRE) then
        say(player, DILAURIOME, 'There! The Hoary Spire, white with the year\'s first snow. Hang it somewhere it can catch the light.')
    else
        -- no room: the materials come back
        npcUtil.giveItem(player, { { G.ITEM.BAST_PARCHMENT, 1 }, { G.ITEM.BLACK_INK, 2 } })
        say(player, DILAURIOME, 'Make some room in your bag first, and I will paint it.')
    end

    return true
end

-----------------------------------
-- the wrapper
-----------------------------------
G.handleTrigger = function(player, npc)
    if not active() or not player or not npc then
        return false
    end

    local id = npc:getID()
    if G.CHILDREN[id] then
        return G.childTrigger(player, npc)
    elseif id == G.DILAURIOME then
        return G.dilauriomeTrigger(player, npc)
    end

    return false
end

G.handleTrade = function(player, npc, trade)
    if not active() or not player or not npc or not trade then
        return false
    end

    local id = npc:getID()
    if G.CHILDREN[id] then
        return G.childTrade(player, npc, trade)
    elseif id == G.DILAURIOME then
        return G.dilauriomeTrade(player, npc, trade)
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

G.wrapInteraction = function()
    if type(InteractionGlobal) ~= 'table' or InteractionGlobal.newYearWrapped then
        return
    end

    local originalTrigger = InteractionGlobal.onTrigger
    local originalTrade   = InteractionGlobal.onTrade

    InteractionGlobal.onTrigger = function(player, npc, fallbackFn)
        if run(G.handleTrigger, player, npc) then
            return 0
        end

        return originalTrigger(player, npc, fallbackFn)
    end

    InteractionGlobal.onTrade = function(player, npc, trade, fallbackFn)
        if run(G.handleTrade, player, npc, trade) then
            return
        end

        return originalTrade(player, npc, trade, fallbackFn)
    end

    InteractionGlobal.newYearWrapped = true
end

m:addOverride('xi.server.onServerStart', function()
    super()
    G.wrapInteraction()
end)

return m
