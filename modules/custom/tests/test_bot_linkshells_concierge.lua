-- The Linkshell Concierges hold a pearl of every bot linkshell (custom/late/bot_linkshells_concierge.lua).
-- Stand-ins for the server; run with the kit's dev/coop-tests/run_lua.py:
--   python run_lua.py modules/custom/tests/test_bot_linkshells_concierge.lua <server folder>
local root = (arg and arg[1]) or '.'
local checks, failed = 0, 0
local function check(ok, what)
    checks = checks + 1
    if not ok then
        failed = failed + 1
        print('FAILED: ' .. what)
    end
end

-- the server ---------------------------------------------------------------------
bit = bit or require('bit')
local serverVars, clock = {}, 1009843200 + 400 * 86400
function GetServerVariable(k) return serverVars[k] or 0 end
function SetServerVariable(k, v) serverVars[k] = v end
function GetSystemTime() return clock end

local tables = {}       -- [zone] = { [place] = row }
local broken = {}       -- [linkshell id] = true: hidden from the list, as the server's query does
function LoadLinkshellConciergeSlots(zone)
    local out = {}
    for place = 0, 15 do
        local r = tables[zone] and tables[zone][place]
        if r and not broken[r.linkshellid] then
            local copy = {}
            for k, v in pairs(r) do copy[k] = v end
            copy.slotIndex = place
            out[#out + 1] = copy
        end
    end
    return out
end
function SetLinkshellConciergeSlot(zone, place, data)
    tables[zone] = tables[zone] or {}
    local copy = {}
    for k, v in pairs(data) do copy[k] = v end
    tables[zone][place] = copy
end
function DeleteLinkshellConciergeSlot(zone, place)
    if tables[zone] then tables[zone][place] = nil end
end

xi = { linkshellConcierge = {}, bots = {} }
local calls = {}
local granted = true
xi.linkshellConcierge.onTrigger = function(player, npc) calls[#calls + 1] = 'trigger ' .. #LoadLinkshellConciergeSlots(npc:getZoneID()) end
xi.linkshellConcierge.onEventUpdate = function(player, csid, option, npc)
    if csid == 6100 and bit.band(option, 0xFF) == 7 and granted and player.vars['[concierge]pearlReceived'] == nil then
        player.vars['[concierge]pearlReceived'] = 1
    end
end

local overrides = {}
Module = { new = function(_, name)
    return { addOverride = function(_, path, fn) overrides[path] = fn end }
end }
local filled = {}
local shellList = {}
package.loaded['modules/module_utils'] = true
package.loaded['scripts/globals/linkshell_concierge'] = xi.linkshellConcierge
package.loaded['modules/custom/lua/bots_ls'] = {
    list = function() return shellList end,
    fill = function(i, n) filled[#filled + 1] = i .. ':' .. n end,
}

local chunk = assert(loadfile(root .. '/modules/custom/late/bot_linkshells_concierge.lua'))
-- `super` is what the module system gives an override: here, the function it replaces
local function install()
    for path, fn in pairs(overrides) do
        local name = path:match('([%w_]+)$')
        local old = xi.linkshellConcierge[name]
        local env = setmetatable({ super = old }, { __index = _G })
        setfenv(fn, env)
        xi.linkshellConcierge[name] = fn
    end
end
chunk()
install()
local X = xi.botShellListings

local function shell(i, id, kind, count, gen, born)
    serverVars['[Bots]LS' .. i], serverVars['[Bots]LSType' .. i] = id, kind
    serverVars['[Bots]LSCount' .. i], serverVars['[Bots]LSGen' .. i], serverVars['[Bots]LSBorn' .. i] = count, gen, born
    shellList[i] = { id = id, player = false }
end
local function npcIn(zone) return { getZoneID = function() return zone end } end
local function newPlayer(id)
    local p = { vars = {} }
    p.getID = function() return id end
    p.getName = function() return 'Tester' end
    p.getCharVar = function(_, k) return p.vars[k] or 0 end
    p.setCharVar = function(_, k, v) p.vars[k] = v end
    return p
end
local function count(zone)
    local n = 0
    for _ in pairs(tables[zone] or {}) do n = n + 1 end
    return n
end
local function find(zone, id)
    for place, r in pairs(tables[zone] or {}) do
        if r.linkshellid == id then return r, place end
    end
end

-- no bot linkshells: nothing is listed, nothing is made --------------------------------
local player = newPlayer(7)
xi.linkshellConcierge.onTrigger(player, npcIn(234))
check(count(234) == 0, 'with no bot linkshells nothing is listed')
check(calls[1] == 'trigger 0', 'the concierge itself still runs')

-- five shells: all listed, in every town that is asked ---------------------------------
local day = math.floor(clock / 86400)
shell(1, 5001, 1, 8, 1, day - 30)
shell(2, 5002, 2, 20, 1, day - 30)
shell(3, 5003, 1, 3, 1, day - 2)
shell(4, 5004, 3, 8, 1, day)
shell(9, 5009, 4, 12, 2, day - 1)
xi.linkshellConcierge.onTrigger(player, npcIn(234))
check(count(234) == 5, 'every bot linkshell is listed (5): ' .. count(234))
check(calls[2] == 'trigger 5', 'the list is up to date before the concierge shows it: ' .. tostring(calls[2]))
local r = find(234, 5002)
check(r and r.ownerCharId == 0 and r.membersGoal == 10 and r.activeTier == 2 and r.flag == 3 and r.lang == 2, 'a listing as written')
check(find(234, 5001).activeTier == 1 and find(234, 5003).activeTier == 0, 'how busy it is follows its members')
check(find(234, 5001).postedDate == (day - 30) * 86400 - 1009843200, 'posted on the day it was founded')
check(count(235) == 0, 'another town is filled when someone asks there')
xi.linkshellConcierge.onTrigger(player, npcIn(235))
check(count(235) == 5, 'and then it has them too')

-- asking again changes nothing ---------------------------------------------------------
local w, d = X.sync(234)
check(w == 0 and d == 0, 'a second look writes nothing: ' .. w .. ' ' .. d)

-- a pearl was taken (the goal went down): filled up again, same place and date ---------
local row, place = find(234, 5003)
local posted = row.postedDate
row.membersGoal = 9
w = X.sync(234)
local again, place2 = find(234, 5003)
check(w == 1 and again.membersGoal == 10 and place2 == place and again.postedDate == posted, 'a listing a pearl was taken from is filled up again')

-- a shell breaks up: its listing goes; a new one in its slot is listed ------------------
serverVars['[Bots]LS3'] = 0
w, d = X.sync(234)
check(d == 1 and not find(234, 5003) and count(234) == 4, 'a broken-up linkshell is taken off the list')
shell(3, 5033, 2, 5, 2, day)
X.sync(234)
check(find(234, 5033) ~= nil and count(234) == 5, 'the next linkshell in that slot is listed')

-- a player's own listings are never touched --------------------------------------------
SetLinkshellConciergeSlot(234, 15, { linkshellid = 9000, ownerCharId = 42, membersGoal = 3, activeTier = 0, postedDate = 5 })
SetLinkshellConciergeSlot(234, 14, { linkshellid = 5004, ownerCharId = 42, membersGoal = 2, activeTier = 0, postedDate = 6 })
local _, botPlace = find(234, 5004)
tables[234][botPlace == 14 and 99 or botPlace] = nil      -- (the bot's own listing of 5004 gone: the player listed that shell)
w, d = X.sync(234)
check(tables[234][15].ownerCharId == 42 and tables[234][15].membersGoal == 3, 'a player listing stays as it is')
check(tables[234][14].ownerCharId == 42 and tables[234][14].membersGoal == 2, 'a bot linkshell a player listed stays the player\'s listing')
check(d == 0, 'no player listing is taken away')

-- a full list: nothing is pushed out ----------------------------------------------------
tables[236] = {}
for placeNo = 0, 15 do
    SetLinkshellConciergeSlot(236, placeNo, { linkshellid = 8000 + placeNo, ownerCharId = 100 + placeNo, membersGoal = 5, activeTier = 0, postedDate = 9 })
end
w, d = X.sync(236)
check(w == 0 and d == 0 and count(236) == 16, 'with all 16 places taken by players nothing is written')
tables[236][4] = nil
w = X.sync(236)
check(w == 1 and tables[236][4].ownerCharId == 0, 'a place that comes free is used')

-- sixteen shells fill a concierge --------------------------------------------------------
for i = 1, 16 do shell(i, 6000 + i, 1, 8, 1, day) end
tables[237] = nil
X.sync(237)
check(count(237) == 16, 'sixteen bot linkshells, sixteen listings: ' .. count(237))

-- a hidden (broken) row in a place does not stop a listing -------------------------------
tables[238] = {}
SetLinkshellConciergeSlot(238, 0, { linkshellid = 7777, ownerCharId = 55, membersGoal = 5, postedDate = 9 })
broken[7777] = true
X.sync(238)
check(tables[238][0].linkshellid == 6001, 'a place held by a broken linkshell is used')

-- taking a pearl of a bot linkshell: you are a member -----------------------------------
local npc = npcIn(234)
local key = 6009
xi.linkshellConcierge.onEventUpdate(player, 6100, bit.bor(5, bit.lshift(bit.band(key, 0xFFFF), 8)), npc)
xi.linkshellConcierge.onEventUpdate(player, 6100, bit.bor(6, bit.lshift(bit.rshift(key, 16), 8)), npc)
xi.linkshellConcierge.onEventUpdate(player, 6100, 7, npc)
check(player.vars['[Bots]LS'] == 9 and player.vars['[Bots]LSGen'] == 1 and player.vars['[Bots]LSNew'] == 1, 'the pearl makes you a member of that shell')
check(serverVars['[Bots]LSPlayer9'] == 1 and shellList[9].player == true, 'and the shell knows a player is in it')
check(filled[1] == '9:8', 'the shell is filled up as when a member sends a pearl')

-- a second pearl the same day is refused by the concierge: nothing changes ----------------
key = 6002
xi.linkshellConcierge.onEventUpdate(player, 6100, bit.bor(5, bit.lshift(key, 8)), npc)
xi.linkshellConcierge.onEventUpdate(player, 6100, bit.bor(6, 0), npc)
xi.linkshellConcierge.onEventUpdate(player, 6100, 7, npc)
check(player.vars['[Bots]LS'] == 9 and serverVars['[Bots]LSPlayer2'] == nil, 'a refused pearl joins nothing')

-- a pearl of a player's linkshell: not a bot shell -----------------------------------------
local other = newPlayer(8)
key = 9000
xi.linkshellConcierge.onEventUpdate(other, 6100, bit.bor(5, bit.lshift(key, 8)), npc)
xi.linkshellConcierge.onEventUpdate(other, 6100, bit.bor(6, 0), npc)
xi.linkshellConcierge.onEventUpdate(other, 6100, 7, npc)
check(other.vars['[concierge]pearlReceived'] == 1 and other.vars['[Bots]LS'] == nil, 'a player linkshell\'s pearl sets no bot marks')

-- a pearl the concierge could not give (full bag) ------------------------------------------
granted = false
local third = newPlayer(9)
xi.linkshellConcierge.onEventUpdate(third, 6100, bit.bor(5, bit.lshift(6001, 8)), npc)
xi.linkshellConcierge.onEventUpdate(third, 6100, 7, npc)
check(third.vars['[Bots]LS'] == nil, 'no pearl, no joining')

-- another event is passed on untouched -------------------------------------------------------
xi.linkshellConcierge.onEventUpdate(third, 12, 7, npc)
check(third.vars['[Bots]LS'] == nil, 'another event is left alone')

print(string.format('%d checks, %d failed', checks, failed))
os.exit(failed == 0 and 0 or 1)
