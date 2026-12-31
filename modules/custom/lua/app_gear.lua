-----------------------------------
-- XIFO app: change gear from the phone (2026-12-15, Hurami: "in our app under the Me section it shows us and our squad
-- mates, could we make it so we could change our equipment in there, for the player character and squad mates").
--
-- The app changes nothing itself. The game writes down what each of your characters and their squad mates wear and
-- could wear (the SHEET); the launcher sends it to xiforever.com for the paired app; a change picked in the app comes
-- back as a WISH, and this file carries it out with the game's own checks:
--   * your character: player:equipItem / unequipItem (charutils::EquipItem: job, level, race, slot, two-handed ...),
--     only pieces you carry (inventory and wardrobes), as in the game;
--   * a squad mate: the !squad equip / unequip command itself (given gear, bag gear, era, race, Sub and covers rules).
-- A wish waits until that character is in the game: within a few seconds when you are logged in, else at your next
-- login (Hurami, 2026-12-15: right away if logged in; pieces you carry only).
--
-- Files (this world only, not in git; in this folder like the recruits' merits files):
--   app_gear_sheet.txt    written HERE whenever something changed. What the app shows.
--       V|1
--       C|<char id>|<name>|<time>|<last wish id done>
--       P|<char id>|<who>|<name>|<job id>|<level>                  who 0 = the character, else the squad mate's slot
--       W|<char id>|<who>|<equip slot>|<item id>                    what it wears now
--       O|<char id>|<who>|<equip slot>|<item id>,<item id>,...      what it could wear there, best first
--       I|<item id>|<level>|<name>                                  every item named above
--       D|<wish id>|<char id>|<who>|<equip slot>|<item id>|<1 done, 0 not>|<what happened>|<time>   the last results
--       E|<how many lines before this one>
--   app_gear_wishes.txt   written by the LAUNCHER only:
--       <wish id>|<char id>|<who>|<equip slot>|<item id, 0 = take it off>
--     Wish ids are the time in milliseconds and only grow; a character's wishes are carried out in their order.
--
-- Wiring: one init.txt line after custom/lua/squad.lua. Lua only (no rebuild).
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('app_gear')

xi = xi or {}
xi.appGear = xi.appGear or {}
local M = xi.appGear

M.SHEET_PATH  = M.SHEET_PATH or 'modules/custom/lua/app_gear_sheet.txt'
M.WISHES_PATH = M.WISHES_PATH or 'modules/custom/lua/app_gear_wishes.txt'
M.MAX_OPTIONS = 30    -- pieces listed for one slot (the hub takes at most 512 KB in one go)
M.KEEP_DONE   = 40    -- results kept in the sheet
M.STEP_EVERY  = 3     -- seconds between two refreshes (one character or one mate at a time)
M.WRITE_EVERY = 5     -- seconds at least between two writes of the sheet
M.WISH_EVERY  = 2     -- seconds between two looks at the wishes file
M.OPTS_KEEP   = 90    -- seconds a mate's pick lists are kept (see optsCache)
M.CARRIED     = { 0, 8, 10, 11, 12, 13, 14, 15, 16 } -- inventory and the eight wardrobes: what you can equip from

local SLOT_WORDS = { [0] = 'main', 'sub', 'range', 'ammo', 'head', 'body', 'hands', 'legs', 'feet', 'neck', 'waist',
    'ear1', 'ear2', 'ring1', 'ring2', 'back' }
local SLOT_NAMES = { [0] = 'Main', 'Sub', 'Range', 'Ammo', 'Head', 'Body', 'Hands', 'Legs', 'Feet', 'Neck', 'Waist',
    'Ear', 'Ear', 'Ring', 'Ring', 'Back' }
local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN',
    'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }

-- chars[charId] = { name, at, last, who = { [who] = { name, job, level, worn = { [slot] = id }, opts = { [slot] = { id } } } } }
local chars, items, done, loaded = {}, {}, {}, false
local online = {}                   -- [charId] = true: real players seen in the game (bots never)
local cursor = {}                   -- [charId] = the who refreshed last
local infoCache = {}                -- [itemId] = GetSquadItemInfo(itemId) (two database queries each: asked once)
-- (2026-12-15, R0 freeze check: Pochy's log had !squad gearlist about 224 times a minute) a mate's pick lists cost 16
-- gearlist runs on the main thread; they are kept for OPTS_KEEP seconds while the mate's job and level stay the same,
-- and asked again at once after a change from the app.
local optsCache = {}                -- ['charId:who'] = { job, level, at, opts }
local wishSize, wishes = -1, {}
local dirty, lastWrite, lastStep, lastWish = false, 0, 0, 0

-----------------------------------
-- small helpers
-----------------------------------
local function hasBit(mask, n)
    return math.floor((tonumber(mask) or 0) / (2 ^ n)) % 2 == 1
end

local function now()
    return os.time()
end

local function num(v)
    return string.format('%.0f', tonumber(v) or 0)  -- (wish ids are milliseconds: tostring would write 1.79e+12)
end

local function clean(text)
    return (string.gsub(tostring(text or ''), '[|\r\n]', ' '))
end

local function split(line)
    local parts = {}
    for p in string.gmatch(line .. '|', '([^|]*)|') do
        parts[#parts + 1] = p
    end

    return parts
end

local function info(itemId)
    if infoCache[itemId] == nil then
        local ok, i = pcall(GetSquadItemInfo, itemId)
        infoCache[itemId] = (ok and type(i) == 'table' and i.valid) and i or false
    end

    return infoCache[itemId] or nil
end

local function named(itemId)
    local i = info(itemId)
    if i then
        items[itemId] = { level = tonumber(i.level) or 0, name = tostring(i.name or itemId) }
    end

    return items[itemId]
end

local function pretty(itemId)
    local it = items[itemId] or named(itemId)
    local name = it and it.name or tostring(itemId)
    name = string.gsub(name, '_', ' ')
    return (string.gsub(name, '^%l', string.upper))
end

local function isReal(player)
    return player ~= nil and not (type(BotIsBot) == 'function' and BotIsBot(player:getID()))
end

local function charOf(charId, name)
    local c = chars[charId]
    if c == nil then
        c = { name = name or '', at = 0, last = 0, who = {} }
        chars[charId] = c
    end

    if name and name ~= '' then
        c.name = name
    end

    return c
end

-----------------------------------
-- the sheet
-----------------------------------
local function load()
    if loaded then
        return
    end

    loaded = true
    local f = io.open(M.SHEET_PATH, 'r')
    if not f then
        return
    end

    local text = f:read('*a') or ''
    f:close()
    for line in string.gmatch(text, '[^\r\n]+') do
        local p = split(line)
        local kind, id = p[1], tonumber(p[2])
        if kind == 'C' and id then
            local c = charOf(id, p[3])
            c.at, c.last = tonumber(p[4]) or 0, tonumber(p[5]) or 0
        elseif kind == 'P' and id and chars[id] then
            chars[id].who[tonumber(p[3]) or 0] = { name = p[4] or '', job = tonumber(p[5]) or 0, level = tonumber(p[6]) or 0, worn = {}, opts = {} }
        elseif (kind == 'W' or kind == 'O') and id and chars[id] then
            local w = chars[id].who[tonumber(p[3]) or -1]
            local slot = tonumber(p[4])
            if w and slot then
                if kind == 'W' then
                    w.worn[slot] = tonumber(p[5]) or 0
                else
                    local list = {}
                    for x in string.gmatch(p[5] or '', '%d+') do
                        list[#list + 1] = tonumber(x)
                    end

                    w.opts[slot] = list
                end
            end
        elseif kind == 'I' and id then
            items[id] = { level = tonumber(p[3]) or 0, name = p[4] or tostring(id) }
        elseif kind == 'D' and id then
            done[#done + 1] = { id = id, char = tonumber(p[3]) or 0, who = tonumber(p[4]) or 0, slot = tonumber(p[5]) or 0,
                item = tonumber(p[6]) or 0, ok = p[7] == '1', text = p[8] or '', at = tonumber(p[9]) or 0 }
        end
    end
end

M.sheetText = function()
    local lines, used = { 'V|1' }, {}
    local ids = {}
    for id in pairs(chars) do
        ids[#ids + 1] = id
    end

    table.sort(ids)
    for _, id in ipairs(ids) do
        local c = chars[id]
        lines[#lines + 1] = string.format('C|%d|%s|%d|%s', id, clean(c.name), c.at, num(c.last))
        local whos = {}
        for w in pairs(c.who) do
            whos[#whos + 1] = w
        end

        table.sort(whos)
        for _, w in ipairs(whos) do
            local x = c.who[w]
            lines[#lines + 1] = string.format('P|%d|%d|%s|%d|%d', id, w, clean(x.name), x.job or 0, x.level or 0)
            for s = 0, 15 do
                if (x.worn[s] or 0) ~= 0 then
                    lines[#lines + 1] = string.format('W|%d|%d|%d|%d', id, w, s, x.worn[s])
                    used[x.worn[s]] = true
                end
            end

            for s = 0, 15 do
                local list = x.opts[s]
                if list and #list > 0 then
                    local t = {}
                    for i, itemId in ipairs(list) do
                        t[i] = tostring(itemId)
                        used[itemId] = true
                    end

                    lines[#lines + 1] = string.format('O|%d|%d|%d|%s', id, w, s, table.concat(t, ','))
                end
            end
        end
    end

    for _, d in ipairs(done) do
        used[d.item] = d.item ~= 0 or nil
    end

    local itemIds = {}
    for itemId in pairs(used) do
        itemIds[#itemIds + 1] = itemId
    end

    table.sort(itemIds)
    for _, itemId in ipairs(itemIds) do
        local it = items[itemId] or named(itemId)
        if it then
            lines[#lines + 1] = string.format('I|%d|%d|%s', itemId, it.level, clean(it.name))
        end
    end

    for _, d in ipairs(done) do
        lines[#lines + 1] = string.format('D|%s|%d|%d|%d|%d|%d|%s|%d', num(d.id), d.char, d.who, d.slot, d.item, d.ok and 1 or 0,
            clean(d.text), d.at)
    end

    lines[#lines + 1] = 'E|' .. #lines
    return table.concat(lines, '\n') .. '\n'
end

local function save()
    local f = io.open(M.SHEET_PATH, 'w')
    if not f then
        return false
    end

    f:write(M.sheetText())
    f:close()
    dirty, lastWrite = false, now()
    return true
end

-----------------------------------
-- what a character or a mate wears and could wear
-----------------------------------
local function byLevel(list)
    table.sort(list, function(a, b)
        local x, y = items[a] or { level = 0, name = '' }, items[b] or { level = 0, name = '' }
        return x.level > y.level or (x.level == y.level and x.name < y.name)
    end)

    while #list > M.MAX_OPTIONS do
        table.remove(list)
    end

    return list
end

local function same(a, b)
    if #a ~= #b then
        return false
    end

    for i = 1, #a do
        if a[i] ~= b[i] then
            return false
        end
    end

    return true
end

-- -> { worn, opts } of the character itself: the pieces it carries that its main job can wear now
M.playerGear = function(player)
    local worn, opts, seen = {}, {}, {}
    for s = 0, 15 do
        local ok, id = pcall(function() return player:getEquipID(s) end)
        worn[s] = ok and tonumber(id) or 0
        if worn[s] ~= 0 then
            named(worn[s])
        end
    end

    for _, container in ipairs(M.CARRIED) do
        pcall(function()
            for _, item in ipairs(player:getItems(container) or {}) do
                local id = item:getID()
                if not seen[id] then
                    seen[id] = true
                    local i = info(id)
                    if i and player:canEquipItem(id, true) then
                        named(id)
                        for s = 0, 15 do
                            if hasBit(i.slot, s) then
                                opts[s] = opts[s] or {}
                                table.insert(opts[s], id)
                            end
                        end
                    end
                end
            end
        end)
    end

    for s, list in pairs(opts) do
        opts[s] = byLevel(list)
    end

    return worn, opts
end

-- Runs fn with every line the squad command says to player taken here (xi.squad.panelTake, squad.lua's say).
local function capture(player, fn)
    local lines = {}
    local before = xi.squad and xi.squad.panelTake
    xi.squad.panelTake = function(p, msg)
        if p ~= nil and p:getID() == player:getID() then
            lines[#lines + 1] = tostring(msg)
            return true
        end

        return type(before) == 'function' and before(p, msg) or false
    end

    local ok, err = pcall(fn)
    xi.squad.panelTake = before
    return ok, lines, err
end

local function squadOf(player)
    local ok, squad = pcall(GetSquad, player:getID())
    return ok and type(squad) == 'table' and squad or {}
end

local function mateOf(player, slot)
    for _, mate in ipairs(squadOf(player)) do
        if mate.slot == slot then
            return mate
        end
    end

    return nil
end

local function mateLevel(mate, player)
    if xi.squad and type(xi.squad.levelsFor) == 'function' then
        local ok, level = pcall(xi.squad.levelsFor, mate, nil, player)
        if ok and tonumber(level) then
            return tonumber(level)
        end
    end

    local j = mate.jobs and mate.jobs[mate.mjob]
    return j and j.level or 1
end

-- -> { worn, opts } of one squad mate: the !squad gearlist answer for each slot (the Squads menu's own list)
M.mateGear = function(player, mate)
    local worn, opts = {}, {}
    local now = (mate.equip and mate.equip[mate.mjob]) or {}
    for s = 0, 15 do
        worn[s] = tonumber(now[s]) or 0
        if worn[s] ~= 0 then
            named(worn[s])
        end
    end

    for s = 0, 15 do
        local _, lines = capture(player, function()
            xi.squad.command(player, 'gearlist', tostring(mate.slot), tostring(s))
        end)
        local list = {}
        for _, line in ipairs(lines) do
            local p = split(line)
            if p[1] == 'squadpanel:gl' and tonumber(p[3]) == s and tonumber(p[4]) then
                local id = tonumber(p[4])
                items[id] = { level = tonumber(p[5]) or 0, name = (p[6] ~= nil and p[6] ~= '') and p[6] or tostring(id) }
                if #list < M.MAX_OPTIONS then
                    list[#list + 1] = id
                end
            end
        end

        if #list > 0 then
            opts[s] = list
        end
    end

    return worn, opts
end

local function store(c, who, entry)
    local old = c.who[who]
    local changed = old == nil or old.name ~= entry.name or old.job ~= entry.job or old.level ~= entry.level
    for s = 0, 15 do
        if not changed then
            changed = (old.worn[s] or 0) ~= (entry.worn[s] or 0) or not same(old.opts[s] or {}, entry.opts[s] or {})
        end
    end

    c.who[who] = entry
    if changed then
        c.at = now()
        dirty = true
    end
end

-- One step: the character (who 0) or one of its mates
M.refresh = function(player, who, fresh)
    load()
    local c = charOf(player:getID(), player:getName())
    if who == 0 then
        local worn, opts = M.playerGear(player)
        store(c, 0, { name = player:getName(), job = player:getMainJob(), level = player:getMainLvl(), worn = worn, opts = opts })
        -- (a mate that is gone is dropped)
        local have = {}
        for _, mate in ipairs(squadOf(player)) do
            have[mate.slot] = true
        end

        for w in pairs(c.who) do
            if w ~= 0 and not have[w] then
                c.who[w] = nil
                dirty = true
            end
        end

        return
    end

    local mate = mateOf(player, who)
    if mate == nil or (xi.squad and type(xi.squad.mine) == 'function' and not xi.squad.mine(player, mate)) then
        if c.who[who] then
            c.who[who] = nil
            dirty = true
        end

        return
    end

    local key = tostring(player:getID()) .. ':' .. tostring(who)
    local job, level = tonumber(mate.mjob) or 0, mateLevel(mate, player)
    local kept = optsCache[key]
    local worn, opts
    if not fresh and kept and kept.job == job and kept.level == level and now() - kept.at < M.OPTS_KEEP then
        worn, opts = {}, kept.opts
        local nowEq = (mate.equip and mate.equip[mate.mjob]) or {}
        for s = 0, 15 do
            worn[s] = tonumber(nowEq[s]) or 0
            if worn[s] ~= 0 then
                named(worn[s])
            end
        end
    else
        worn, opts = M.mateGear(player, mate)
        optsCache[key] = { job = job, level = level, at = now(), opts = opts }
    end

    store(c, who, { name = tostring(mate.name or ''), job = job, level = level, worn = worn, opts = opts })
end

-----------------------------------
-- the wishes
-----------------------------------
local function readWishes()
    local f = io.open(M.WISHES_PATH, 'r')
    if not f then
        wishSize, wishes = -1, {}
        return wishes
    end

    local size = f:seek('end') or 0
    if size ~= wishSize then
        f:seek('set', 0)
        local text = f:read('*a') or ''
        wishSize, wishes = size, {}
        -- (only whole lines: a line the launcher is still writing has no line end yet, and is read the next time)
        for line in string.gmatch(text, '([^\r\n]*)\r?\n') do
            local p = split(line)
            local w = { id = tonumber(p[1]), char = tonumber(p[2]), who = tonumber(p[3]), slot = tonumber(p[4]), item = tonumber(p[5]) }
            if #p >= 5 and w.id and w.char and w.who and w.slot and w.item and w.slot >= 0 and w.slot <= 15 and w.item >= 0 then
                wishes[#wishes + 1] = w
            end
        end

        table.sort(wishes, function(a, b)
            return a.id < b.id
        end)
    end

    f:close()
    return wishes
end

M.readWishes = readWishes

local function carriedIn(player, itemId)
    for _, container in ipairs(M.CARRIED) do
        local found = false
        pcall(function()
            for _, item in ipairs(player:getItems(container) or {}) do
                if item:getID() == itemId then
                    found = true
                    break
                end
            end
        end)
        if found then
            return container
        end
    end

    return nil
end

-- -> done (true/false), what happened
M.carryForPlayer = function(player, slot, itemId)
    local where = SLOT_NAMES[slot]
    if itemId == 0 then
        if player:getEquipID(slot) == 0 then
            return true, string.format('Nothing to take off (%s).', where)
        end

        local was = player:getEquipID(slot)
        player:unequipItem(slot)
        if player:getEquipID(slot) == 0 then
            return true, string.format('You took off %s (%s).', pretty(was), where)
        end

        return false, string.format('The game did not take off %s (%s).', pretty(was), where)
    end

    local name = pretty(itemId)
    if player:getEquipID(slot) == itemId then
        return true, string.format('You already wear %s (%s).', name, where)
    end

    local i = info(itemId)
    if not i then
        return false, string.format('%s is not something to wear.', name)
    elseif not hasBit(i.slot, slot) then
        return false, string.format('%s does not go in the %s slot.', name, where)
    end

    local container = carriedIn(player, itemId)
    if container == nil then
        return false, string.format('%s is not in your inventory or wardrobes any more.', name)
    elseif not player:canEquipItem(itemId, true) then
        return false, string.format('You cannot wear %s as %s%d.', name, JOBS[player:getMainJob()] or '?', player:getMainLvl())
    end

    player:equipItem(itemId, container, slot)
    if player:getEquipID(slot) == itemId then
        return true, string.format('You now wear %s (%s).', name, where)
    end

    return false, string.format('The game did not put on %s (%s): it may clash with what you wear, like a two-handed weapon and a shield.', name, where)
end

M.carryForMate = function(player, who, slot, itemId)
    local mate = mateOf(player, who)
    if mate == nil then
        return false, 'That squad mate is gone.'
    end

    local words = itemId == 0 and { 'unequip', tostring(who), SLOT_WORDS[slot] }
        or { 'equip', tostring(who), tostring(itemId), SLOT_WORDS[slot] }
    local ok, lines, err = capture(player, function()
        xi.squad.command(player, words[1], words[2], words[3], words[4])
    end)
    local said = {}
    for _, line in ipairs(lines) do
        if string.sub(line, 1, 11) ~= 'squadpanel:' then
            said[#said + 1] = line
        end
    end

    local after = mateOf(player, who)
    local wears = after and tonumber(((after.equip or {})[after.mjob] or {})[slot]) or 0
    local success = ok and wears == itemId
    local text = #said > 0 and table.concat(said, ' ') or (success and 'Done.' or ('Not done' .. (err and (': ' .. tostring(err)) or '.')))
    if string.len(text) > 300 then
        text = string.sub(text, 1, 297) .. '...'
    end

    return success, text
end

-- Carries out this character's wishes that wait (they are logged in now)
M.carryWishes = function(player)
    load()
    local charId = player:getID()
    local c = charOf(charId, player:getName())
    local any = false
    for _, w in ipairs(readWishes()) do
        if w.char == charId and w.id > (c.last or 0) then
            local okC, success, text = pcall(function()
                if w.who == 0 then
                    return M.carryForPlayer(player, w.slot, w.item)
                end

                return M.carryForMate(player, w.who, w.slot, w.item)
            end)
            if not okC then
                success, text = false, 'The game could not do it: ' .. tostring(success)
            end

            c.last = w.id
            done[#done + 1] = { id = w.id, char = charId, who = w.who, slot = w.slot, item = w.item, ok = success and true or false,
                text = tostring(text or ''), at = now() }
            while #done > M.KEEP_DONE do
                table.remove(done, 1)
            end

            pcall(function()
                player:printToPlayer('(XIFO app) ' .. tostring(text or ''))
            end)
            pcall(M.refresh, player, w.who, true)
            dirty, any = true, true
        end
    end

    return any
end

-----------------------------------
-- the loop
-----------------------------------
local function whosOf(player)
    local list = { 0 }
    for _, mate in ipairs(squadOf(player)) do
        list[#list + 1] = mate.slot
    end

    table.sort(list)
    return list
end

M.tick = function()
    local t = now()
    load()
    local players = {}
    for charId in pairs(online) do
        local p = type(GetPlayerByID) == 'function' and GetPlayerByID(charId) or nil
        if p then
            players[#players + 1] = p
        else
            online[charId] = nil
            cursor[charId] = nil
        end
    end

    if t - lastWish >= M.WISH_EVERY then
        lastWish = t
        for _, p in ipairs(players) do
            pcall(M.carryWishes, p)
        end
    end

    if #players > 0 and t - lastStep >= M.STEP_EVERY then
        lastStep = t
        for _, p in ipairs(players) do
            local list = whosOf(p)
            local at = cursor[p:getID()]
            local nextWho = list[1]
            for i, w in ipairs(list) do
                if at ~= nil and w == at and list[i + 1] ~= nil then
                    nextWho = list[i + 1]
                end
            end

            cursor[p:getID()] = nextWho
            pcall(M.refresh, p, nextWho)
        end
    end

    if dirty and t - lastWrite >= M.WRITE_EVERY then
        save()
    end
end

M.online = online
M.chars = function() return chars end
M.results = function() return done end
M.reset = function()  -- (tests)
    chars, items, done, loaded, cursor, infoCache, optsCache = {}, {}, {}, false, {}, {}, {}
    wishSize, wishes, dirty, lastWrite, lastStep, lastWish = -1, {}, false, 0, 0, 0
    for k in pairs(online) do
        online[k] = nil
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if isReal(player) then
        online[player:getID()] = true
    end

    return result
end)

m:addOverride('xi.server.onTimeServerTick', function()
    super()
    local ok, err = pcall(M.tick)
    if not ok then
        print('[app_gear] ' .. tostring(err))
    end
end)

return m
