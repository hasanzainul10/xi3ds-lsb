-----------------------------------
-- The Linkshell Concierges hold a pearl of every bot linkshell (XI: Forever Offline, 2026-12-17, the user: "make it so
-- any bot linkshell that are on the server have a pearl in it"; with LINK_CONCIERGE_AGE_REQ = 0 in settings, so a new
-- character can list its own linkshell at once instead of after 45 days).
--
-- The three concierges (Bastok Mines, Northern San d'Oria, Windurst Walls) each keep 16 listings, and the bot players
-- keep up to 16 linkshells of their own (bots_ls.lua: founded, joined and broken up over time). Whenever a concierge is
-- talked to, its list is brought up to date first:
--   * every bot linkshell there is now gets a listing in a free place (owner 0: no player owns it);
--   * the listing of a bot linkshell that broke up is taken away;
--   * a listing a player made is never touched, and a player who lists a linkshell when all 16 places are taken still
--     gets the oldest one's place, as always (the bot linkshell comes back when a place is free).
-- Taking a pearl there is the concierge's own way (one pearl a day, until midnight Japan time, as in the game). When the
-- pearl is a bot linkshell's, the linkshell is told you joined, exactly as when a member sends you one after a /tell:
-- its members answer you in linkshell chat, welcome you, and the shell never breaks up while you are in it.
--
-- Nothing here makes a linkshell, and with no bot linkshells (bot players never switched on) nothing is listed.
-- Loaded from custom/late. Lua only: a server restart is enough.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/linkshell_concierge')
-----------------------------------
local m = Module:new('xifo_bot_linkshells_concierge')

xi = xi or {}
xi.botShellListings = xi.botShellListings or {}
local X = xi.botShellListings

X.MAX_SHELLS = 16   -- bots_ls.lua MAX_SLOTS
X.PLACES     = 16   -- listings per concierge (places 0..15)
X.GOAL       = 10   -- "members wanted", the most the form allows: each pearl taken lowers it, a listing at 0 is removed
X.OWNER      = 0    -- owner_char_id of a bot linkshell's listing
X.LANGUAGE   = 2    -- English
X.ALL_DAYS   = 0x7F
X.PEARL      = 3    -- the item kind shown: a linkpearl

local EPOCH = 1009843200 -- (the concierge counts its days from Jan 1st 2002)

local function var(key, i)
    return GetServerVariable('[Bots]' .. key .. i) or 0
end

-- the bot linkshells there are now, without making any: { [linkshell id] = { slot, kind, count, gen, born } }
X.shells = function()
    local out = {}
    for i = 1, X.MAX_SHELLS do
        local id = var('LS', i)
        if id ~= 0 then
            out[id] = { slot = i, kind = var('LSType', i), count = var('LSCount', i), gen = var('LSGen', i), born = var('LSBorn', i) }
        end
    end

    return out
end

-- how busy it is, the form's three steps: 1-6 members, 7-18, 19 and more
X.tier = function(count)
    if count >= 19 then
        return 2
    elseif count >= 7 then
        return 1
    end

    return 0
end

X.listing = function(id, shell, postedDate)
    local posted = postedDate
    if not posted or posted == 0 then
        local born = (shell.born or 0) * 86400 - EPOCH           -- (the day it was founded)
        local today = GetSystemTime() - EPOCH
        posted = (born > 0 and born <= today) and born or today
    end

    return
    {
        linkshellid     = id,
        ownerCharId     = X.OWNER,
        groupKey        = 0,
        flag            = X.PEARL,
        lang            = X.LANGUAGE,
        membersGoal     = X.GOAL,
        activeTier      = X.tier(shell.count or 0),
        characteristics = 0,
        tz              = 0,
        days            = X.ALL_DAYS,
        times           = 0,
        postedDate      = posted,
    }
end

-- brings one concierge's list up to date. Returns how many listings were written and how many were taken away.
X.sync = function(zoneId)
    local shells  = X.shells()
    local rows    = LoadLinkshellConciergeSlots(zoneId)
    local taken   = {}
    local listed  = {}
    local written = 0
    local removed = 0

    for _, row in ipairs(rows) do
        if row.ownerCharId == X.OWNER and not shells[row.linkshellid] then
            DeleteLinkshellConciergeSlot(zoneId, row.slotIndex)  -- (the linkshell broke up)
            removed = removed + 1
        else
            taken[row.slotIndex] = true
            listed[row.linkshellid] = row
        end
    end

    local ids = {}
    for id in pairs(shells) do
        ids[#ids + 1] = id
    end

    table.sort(ids, function(a, b)
        return shells[a].slot < shells[b].slot
    end)

    for _, id in ipairs(ids) do
        local shell = shells[id]
        local row   = listed[id]
        if not row then
            for place = 0, X.PLACES - 1 do
                if not taken[place] then
                    SetLinkshellConciergeSlot(zoneId, place, X.listing(id, shell))
                    taken[place] = true
                    written = written + 1
                    break
                end
            end
        elseif row.ownerCharId == X.OWNER and (row.membersGoal ~= X.GOAL or row.activeTier ~= X.tier(shell.count or 0)) then
            -- (a pearl was taken, or it grew or shrank: the same place and date, filled up again)
            SetLinkshellConciergeSlot(zoneId, row.slotIndex, X.listing(id, shell, row.postedDate))
            written = written + 1
        end
    end

    return written, removed
end

-- you took a pearl of this linkshell from a concierge: if it is a bot linkshell, you are a member now
-- (the same marks bots_ls.lua LS.askedPearl sets when a member sends you a pearl). True when it was one.
X.joined = function(player, linkshellId)
    local shell = X.shells()[linkshellId]
    if not shell then
        return false
    end

    player:setCharVar('[Bots]LS', shell.slot)
    player:setCharVar('[Bots]LSGen', shell.gen)
    player:setCharVar('[Bots]LSNew', 1) -- (your first words in the shell get a welcome)
    SetServerVariable('[Bots]LSPlayer' .. shell.slot, 1) -- (you are a member: it never breaks up)

    local ok, LS = pcall(require, 'modules/custom/lua/bots_ls')
    if ok and type(LS) == 'table' and xi.bots ~= nil then
        pcall(function()
            local known = LS.list()[shell.slot]
            if known then
                known.player = true
            end

            LS.fill(shell.slot, 8) -- (never an empty linkshell)
        end)
    end

    print(string.format('[bots] %s took a pearl of bot linkshell %d (slot %d) from a Linkshell Concierge', player:getName(), linkshellId, shell.slot))

    return true
end

m:addOverride('xi.linkshellConcierge.onTrigger', function(player, npc)
    local ok, problem = pcall(function()
        X.sync(npc:getZoneID())
    end)
    if not ok then
        print('[bots] the Linkshell Concierge list could not be brought up to date: ' .. tostring(problem))
    end

    super(player, npc)
end)

-- which linkshell is picked comes in two halves before the pearl is asked for (opcodes 5 and 6, then 7): kept here as
-- the concierge's own script keeps them, to know afterwards which pearl was handed over
local picks = {} -- [player id] = { low, high }

m:addOverride('xi.linkshellConcierge.onEventUpdate', function(player, csid, option, npc)
    local op, before, pick
    if csid == 6100 then
        op = bit.band(option, 0xFF)
        local id = player:getID()
        pick = picks[id] or {}
        picks[id] = pick
        if op == 5 then
            pick.low = bit.rshift(option, 8)
        elseif op == 6 then
            pick.high = bit.rshift(option, 8)
        elseif op == 7 then
            before = player:getCharVar('[concierge]pearlReceived')
        end
    end

    super(player, csid, option, npc)

    if op == 7 then
        if before == 0 and player:getCharVar('[concierge]pearlReceived') ~= 0 then
            local key = bit.bor(pick.low or 0, bit.lshift(pick.high or 0, 16))
            local ok, problem = pcall(X.joined, player, key)
            if not ok then
                print('[bots] a concierge pearl could not be counted as joining: ' .. tostring(problem))
            end
        end

        picks[player:getID()] = nil
    end
end)

return m
