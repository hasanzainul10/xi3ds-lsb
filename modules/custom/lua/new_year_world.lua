-----------------------------------
-- New Year, phase 5: the world joins in (XI: Forever Offline seasonal event)
-----------------------------------
-- While the New Year runs (new_year.lua):
--  * Town chatter: a quarter of what the town crowds say in the nations and Jeuno is about the New Year
--    (crowds_chat.lua asks xi.newYear.chatLine / chatPair, as it asks the Doll Festival).
--  * The chat AIs are told it is the New Year (festival_now.txt, as the Doll Festival does; cleared again only if
--    the New Year wrote it).
--  * Squad mates notice: once a Vana'diel day, in a town or a field where the family walks, one of your squad mates
--    says something about it in party chat (the squad chat AI answers it when that is on, else a written line).
--  * Bot players: now and then a bot player in a field where the family walks, or in a nation town, says something
--    about the New Year. (Bots are not sent after the families: their own routines steer where they go.)
--    (2026-12-23, Discord Hasuko: "DonQuixote : trading crystals to the Horse family, free buffs") never a squad mate:
--    a New squad mate is a character too (a bot to the game), so it said the bot players' lines, in a voice that is not
--    its own, while its own line above looked for Trusts and never came. A squad mate speaks as a squad mate only.
--  * New Year's Day package: the first time you log in during each New Year, the Mog House Management Union sends
--    fireworks to your delivery box (and a Galette des Rois with the later years' prizes on). Bot players get none.
--
-- NOT FROM RETAIL CAPTURES: all the text (new_year_lines.lua) and the package are ours.
-----------------------------------
require('modules/module_utils')

local m     = Module:new('new_year_world')
local LINES = require('modules/custom/lua/new_year_lines')

xi = xi or {}
xi.newYear = xi.newYear or {}
local N = xi.newYear
local W = {}
N.world = W

W.LINES       = LINES
W.CHAT_SHARE  = 0.25
W.BOT_TICK    = 150   -- seconds between bot chatter rounds
W.BOT_CHANCE  = 0.04  -- per bot in a New Year zone, each round
W.AI_WAIT_MS  = 8000
W.NOTICE_AT   = { 6000, 25000 } -- ms after you arrive: a squad mate's look at the New Year (the second for one that comes late)
W.NOW_FILE    = 'modules/custom/lua/festival_now.txt'
W.NOW_MARK    = 'It is the New Year in Vana\'diel'
W.PACKAGE     =
{
    { 4215, 3 }, -- Popstar
    { 4216, 3 }, -- Brilliant Snow
    { 5875, 1, later = true }, -- Galette des Rois
}
W.FROM        = 'M.H.M.U.'

local TOWNS = { [230] = true, [231] = true, [232] = true, [234] = true, [235] = true, [236] = true,
                [238] = true, [239] = true, [240] = true, [241] = true,
                [243] = true, [244] = true, [245] = true, [246] = true } -- the nations and Jeuno
local BOT_TOWNS = { [230] = true, [231] = true, [234] = true, [235] = true, [238] = true, [241] = true }

local state = { botTick = 0 }
W.state = state

-----------------------------------
-- small helpers
-----------------------------------
local function channel(name, fallback)
    return (xi.msg and xi.msg.channel and xi.msg.channel[name]) or fallback
end

local SYS   = channel('SYSTEM_3', 29)
local PARTY = channel('PARTY', 4)

local function pick(list)
    return list[math.random(1, #list)]
end

local function active()
    return N.state ~= nil and N.state.active == true
end

local function isBot(entity)
    return BotIsBot ~= nil and entity ~= nil and BotIsBot(entity:getID()) == true
end

-- a squad mate's character (New squad mates): xi.v2.member.cardOf, the one place that knows (modules/custom/v2/member.lua)
local function isMateBody(entity)
    local v2 = rawget(xi, 'v2')
    local member = type(v2) == 'table' and v2.member or nil
    if type(member) ~= 'table' or type(member.cardOf) ~= 'function' then
        return false
    end

    local ok, mateId = pcall(member.cardOf, entity)
    return ok and mateId ~= nil
end
W.isMateBody = isMateBody

local function animal()
    return N.animal and N.animal() or { name = 'Sheep', key = 'sheep', family = { 'Fortune Ram' } }
end

local function vars(extra)
    local a = animal()
    local v = { animal = a.name, leader = a.family[1] }
    for k, x in pairs(extra or {}) do
        v[k] = x
    end

    return v
end

local function fill(text, v)
    return (tostring(text or ''):gsub('{(%w+)}', function(k)
        local x = v and v[k]
        return x ~= nil and tostring(x) or '{' .. k .. '}'
    end))
end

W.fill = fill

-- a zone where this year's family walks (phase 1)
local function familyZone(zoneId)
    local C = N.creatures
    return C ~= nil and C.state ~= nil and C.state.shown ~= nil and C.state.shown[zoneId] ~= nil
end

-----------------------------------
-- town chatter (crowds_chat.lua)
-----------------------------------
N.chatLine = function(zoneId)
    if not active() or not TOWNS[zoneId] or math.random() >= W.CHAT_SHARE then
        return nil
    end

    return fill(pick(LINES.say), vars())
end

N.chatPair = function(zoneId)
    if not active() or not TOWNS[zoneId] or math.random() >= W.CHAT_SHARE then
        return nil
    end

    local p = pick(LINES.pairs)
    local v = vars()
    return fill(p[1], v), fill(p[2], v)
end

-----------------------------------
-- the chat AIs (festival_now.txt)
-----------------------------------
W.writeNow = function(on)
    if on then
        local handle = io.open(W.NOW_FILE, 'w')
        if handle then
            handle:write(fill(LINES.now, vars()) .. '\n')
            handle:close()
        end

        return
    end

    -- off: clear it only if the New Year wrote it (the Doll Festival shares the file)
    local handle = io.open(W.NOW_FILE, 'r')
    if not handle then
        return
    end

    local text = handle:read('*a') or ''
    handle:close()
    if text:sub(1, #W.NOW_MARK) == W.NOW_MARK then
        local out = io.open(W.NOW_FILE, 'w')
        if out then
            out:close()
        end
    end
end

-----------------------------------
-- squad mates
-----------------------------------
local SQUAD_CHAT_DIR = (function()
    local ok, paths = pcall(require, 'modules/custom/lua/kit_paths')
    if ok and type(paths) == 'table' and type(paths.kit) == 'string' and paths.kit ~= '' then
        return paths.kit .. 'squad-chat/'
    end

    return 'C:/FFXISOLO/squad-chat/'
end)()
W.SQUAD_CHAT_DIR = SQUAD_CHAT_DIR

local function sidecarOffset()
    local handle = io.open(SQUAD_CHAT_DIR .. 'state.json', 'r')
    if not handle then
        return -1
    end

    local text = handle:read('*a') or ''
    handle:close()
    return tonumber(text:match('"in_offset"%s*:%s*(%d+)')) or -1
end

-- the names of the squad mates that are out with this player, as the squad (and its chat AI) knows them: a Classic mate
-- (a Trust with a squad id) and, (2026-12-23) a New one, out as its character (squad_recruits.lua R.matesOut)
local function squadMates(player)
    local mates = {}
    local ok, party = pcall(function()
        return player:getPartyWithTrusts()
    end)
    for _, e in ipairs(ok and party or {}) do
        if e:getID() ~= player:getID() and e:getLocalVar('SQUAD_ID') ~= 0 then
            table.insert(mates, e:getPacketName())
        end
    end

    local recruits = rawget(xi, 'recruits')
    if type(recruits) == 'table' and type(recruits.matesOut) == 'function' then
        local okR, out = pcall(recruits.matesOut, player)
        for _, name in ipairs((okR and type(out) == 'table') and out or {}) do
            table.insert(mates, name)
        end
    end

    return mates
end
W.squadMates = squadMates

local function clean(text)
    return (tostring(text or ''):gsub('[\t\r\n|]', ' '))
end

W.mateNotice = function(player)
    local zoneId = player:getZoneID()
    if not active() or not (TOWNS[zoneId] or familyZone(zoneId)) then
        return false
    end

    local today = VanadielUniqueDay()
    if player:getCharVar('[NewYear]MateDay') == today then
        return false
    end

    local mates = squadMates(player)
    if #mates == 0 then
        return false
    end

    player:setCharVar('[NewYear]MateDay', today)
    local name = pick(mates)
    local line = fill(pick(LINES.mate), vars({ name = player:getName() }))
    local a = animal()
    local moment = string.format('It is the New Year, the Year of the %s, and the lucky %s family is out in the fields', a.name, a.name)

    if player:getCharVar('SQUAD_CHAT_OFF') ~= 1 then
        local handle = io.open(SQUAD_CHAT_DIR .. 'in.txt', 'a')
        if handle then
            handle:write(string.format('LOVEEV\t%s\t%s\t%s\t%s\n', clean(name), clean(moment), clean(line), 'a squad mate'))
            local mark = handle:seek('end')
            handle:close()
            player:timer(W.AI_WAIT_MS, function(p)
                if sidecarOffset() < mark then
                    p:printToPlayer(line, PARTY, name)
                end
            end)
            return true
        end
    end

    player:printToPlayer(line, PARTY, name)
    return true
end

-----------------------------------
-- bot players
-----------------------------------
W.botTick = function(now)
    if not active() or BotChat == nil then
        return 0
    end

    now = now or os.time()
    if now - state.botTick < W.BOT_TICK then
        return 0
    end

    state.botTick = now
    local said = 0
    local zones = {}
    for zoneId in pairs(BOT_TOWNS) do
        zones[zoneId] = 'town'
    end

    local C = N.creatures
    for zoneId in pairs((C and C.state and C.state.shown) or {}) do
        zones[zoneId] = 'field'
    end

    for zoneId, kind in pairs(zones) do
        local zone = GetZone(zoneId)
        local ok, players = pcall(function()
            return zone and zone:getPlayers() or {}
        end)
        for _, p in pairs(ok and players or {}) do
            if isBot(p) and not isMateBody(p) and math.random() < W.BOT_CHANCE then
                local line = fill(pick(kind == 'town' and LINES.botTown or LINES.botField), vars())
                pcall(BotChat, p:getID(), 0, line)
                said = said + 1
            end
        end
    end

    return said
end

-----------------------------------
-- the New Year's Day package
-----------------------------------
local function send(player, itemId, qty)
    if SendItemToDeliveryBox == nil then
        return false
    end

    local ok, code = pcall(SendItemToDeliveryBox, player:getName(), itemId, qty, W.FROM)
    return ok and tonumber(code) == 0
end

W.deliver = function(player)
    if not active() or isBot(player) then
        return false
    end

    local year = N.eventYear and N.eventYear() or 0
    if player:getCharVar('[NewYear]Box') == year then
        return false
    end

    local sent = false
    for _, it in ipairs(W.PACKAGE) do
        if N.LATER ~= false or not it.later then
            if send(player, it[1], it[2]) then
                sent = true
            end
        end
    end

    if sent then
        player:setCharVar('[NewYear]Box', year)
        player:printToPlayer(LINES.boxNote, SYS)
    end

    return sent
end

-----------------------------------
-- hooks
-----------------------------------
if N.onChange then
    N.onChange(function(on)
        W.writeNow(on)
    end)
end

m:addOverride('xi.server.onTimeServerTick', function()
    super()
    pcall(W.botTick)
end)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)
    if not active() or isBot(player) then
        return
    end

    if not zoning then
        pcall(W.deliver, player)
    end

    -- (2026-12-23) a New squad mate comes into the area a few seconds after you do: a second look for it. Once a
    -- Vana'diel day either way (W.mateNotice keeps the day)
    for _, wait in ipairs(W.NOTICE_AT) do
        player:timer(wait, function(p)
            pcall(W.mateNotice, p)
        end)
    end
end)

return m
