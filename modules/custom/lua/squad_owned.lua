-----------------------------------
-- Squads menu, asking the server less (2026-12-05). From VirtualReality's "squad gear lab" (#suggestions, thread
-- "Squads Menu: Gear lists in an instant, and a much lighter Profile window"), taken in whole with his kind permission
-- to take it; his write-up has the measurements. Thanks, VirtualReality!
--
-- 1. Item details from memory: squad.cpp's GetSquadItemInfo (three queries per item, run for every given piece at
--    every gear-slot click: 16,000 queries for a 5,400-piece squad) is wrapped and its answers kept while the server
--    runs, filled at server start from GetSquadGearPool (three queries per job). Every caller gets the same answer.
-- 2. The owned set for the Squads menu (!squadown): the ids the squad owns, once, as ranges with a stamp; the menu
--    builds any slot's list from the game client's own item data and asks again only when the stamp changes (no cut
--    at 150 pieces, nothing sent per click).
-- 3. The stat sheet kept (!squadown sheet / live): the part of a mate's sheet that does not move is sent once with a
--    stamp, then one live line (HP, MP, TP, stats, exp) carrying the stamp. The menu side is servermenu's squadkeep.lua.
--
-- The server still checks every piece that is put on (squad.lua: equip and lockstyle refuse what was not given).
--
-- The lines, as in his write-up:
-- 2. The owned set for the client (!squadown).
--    Sends the ids the squad owns as id ranges, once, with a stamp (count + checksum). An add-on that keeps the set
--    can build any mate's list for any slot from the game client's own item data, without asking again until the
--    stamp changes. Lines (the squadgearlab add-on reads and hides them):
--      squadown:r|<id or first-last>,<...>                           (as many lines as needed)
--      squadown:k|<race mask>|<ids>      pieces only some races wear (mod 276: bit 0 Hume male ... bit 7 Galka), among
--                                        the owned and the era pieces; the server's own rule, so the add-on need not guess
--      squadown:m|<mate slot>|<race>     each mate's race (0 = none chosen = a Hume male)
--      squadown:end|<count>|<checksum>|<mode>|<server milliseconds>|<era count>|<era checksum>   mode: given | all | bags
--    "Squad gets all gear" adds every piece of this world's era a job can wear (squad.lua squadPoolSlotFits: the job
--    pools, squadGearEraFits, not shelved). That set is the same for every player of the world, so it is sent the
--    same way, on its own, with its own stamp (!squadown era):
--      squadown:e|<id or first-last>,<...>
--      squadown:eend|<count>|<checksum>|<server milliseconds>
--      squadown:fix|<1 or 0>|<kept>|<from pools>|<asked from the database>|<answered from memory>
--
-- 3. The stat sheet, kept (!squadown sheet, !squadown live).
--    The Profile window asks for the whole sheet every 5 seconds: 125 to 184 lines, of which three (HP, MP, TP) can
--    change. Here the stock "!squad sheet" runs as it is, but its lines are caught instead of sent, and split:
--      squadown:s|<a sheet line that does not move>      jobs, worn gear, locks, lockstyle, Cipher looks, spells...
--      squadown:send|<mate slot>|<count>|<stamp>         the stamp is a checksum of those lines
--      squadown:v|<mate slot>|<stamp>|<count>|HP=900/1000;MP=...;TP=...;STR=...;exp=...   everything that moves, one line
--      squadown:serr|<mate slot>|<why>                   the sheet could not be read
--    An add-on asks for the sheet once, keeps it, and then asks only for the live line; that line carries the stamp,
--    so the add-on knows when to ask for the sheet again (a piece put on, a look, a job, a level, a scroll, a call).
--
--   !squadown            the owned set, the race lines, the mates, then the end line
--   !squadown sheet <mate slot>   the kept part of that mate's sheet
--   !squadown live <mate slot>    the live line
--   !squadown stamp      the mates and the end line only
--   !squadown era        the era set
--   !squadown stats      the fix line
--   !squadown off | on   (GM characters only) experiment 1 off (every lookup goes to the database, as without this
--                        file) or on again, for the whole world
--      squadown:note|<text>   said when the server did not do what was asked
-----------------------------------
require('modules/module_utils')

local m = Module:new('squad_owned')

SQUAD_GEARLAB = SQUAD_GEARLAB or {}
local L = SQUAD_GEARLAB

L.LINE = 120            -- characters of ranges on one line
L.SPELL_KEY = 60000     -- squad_unlock ids from here on are learned spells, not things (squad.lua SQUAD_SPELL_KEY)
L.JOBS = 22
if L.on == nil then
    L.on = true
end

L.cache = L.cache or {}
L.pooled = L.pooled or {}       -- [itemId] = true for what came out of a job pool (what "Squad gets all gear" chooses from)
if L.warmed and next(L.pooled) == nil then
    L.warmed, L.cache, L.era = false, {}, nil      -- (kept by an earlier version of this file: read the pools again)
end
L.stats = L.stats or { pool = 0, raw = 0, hits = 0, kept = 0, warmMs = 0 }

local function hasBit(mask, n)
    return math.floor((tonumber(mask) or 0) / 2 ^ n) % 2 == 1
end

-- a weapon out of a pool: its subskill is not in the pool, so it is read from the database when somebody asks
local lazySubskill =
{
    __index = function(t, k)
        if k ~= 'subskill' then
            return nil
        end

        local value = 0
        local id = rawget(t, '__id')
        if id ~= nil and L.raw ~= nil then
            local ok, got = pcall(L.raw, id)
            if ok and type(got) == 'table' then
                value = tonumber(got.subskill) or 0
            end
        end

        rawset(t, 'subskill', value)
        return value
    end,
}

-- once: everything a job can wear, from every job's pool (level 99 and below, no item-level gear)
-- The 3DS's lite server (XI_LITE) has no room for all of it, so it asks for each piece when it is needed.
function L.warm()
    if L.warmed or rawget(_G, 'XI_LITE') or type(GetSquadGearPool) ~= 'function' then
        return
    end

    L.warmed = true
    local started = os.clock()
    for job = 1, L.JOBS do
        local ok, pool = pcall(GetSquadGearPool, job, 99)
        if ok and type(pool) == 'table' then
            for itemId, info in pairs(pool) do
                if L.cache[itemId] == nil and type(info) == 'table' then
                    if (tonumber(info.slot) or 0) % 16 == 0 then
                        info.subskill = 0               -- not a weapon, shield, ranged weapon or ammunition
                    else
                        info.__id = itemId
                        setmetatable(info, lazySubskill)
                    end

                    L.cache[itemId] = info
                    L.pooled[itemId] = true
                    L.stats.pool = L.stats.pool + 1
                    L.stats.kept = L.stats.kept + 1
                end
            end
        end
    end

    L.stats.warmMs = math.floor((os.clock() - started) * 1000 + 0.5)
    print(string.format('[squad_owned] %d pieces kept from the job pools in %d ms', L.stats.pool, L.stats.warmMs))
end

function L.info(itemId)
    if not L.on or L.raw == nil then
        return L.raw(itemId)
    end

    local kept = L.cache[itemId]
    if kept ~= nil then
        L.stats.hits = L.stats.hits + 1
        return kept
    end

    L.warm()
    kept = L.cache[itemId]
    if kept ~= nil then
        L.stats.hits = L.stats.hits + 1
        return kept
    end

    local info = L.raw(itemId)      -- (an error goes to the caller, as before; nothing is kept then)
    L.stats.raw = L.stats.raw + 1
    if type(info) == 'table' and type(itemId) == 'number' then
        L.cache[itemId] = info
        L.stats.kept = L.stats.kept + 1
    end

    return info
end

-- puts the wrapper in place; true once it is. The map server's function is kept in L.raw, and stays there when this
-- file is run again (the engine's file watcher), so the wrapper never wraps itself.
function L.install()
    if L.raw == nil then
        if type(GetSquadItemInfo) ~= 'function' then
            return false
        end

        L.raw = GetSquadItemInfo
    end

    if not L.installed then
        L.installed = true
        GetSquadItemInfo = function(itemId)
            return SQUAD_GEARLAB.info(itemId)
        end
    end

    L.warm()
    return true
end

function L.remove()
    if L.installed and L.raw ~= nil then
        GetSquadItemInfo = L.raw
        L.installed = false
    end
end

-----------------------------------
-- !squadown
-----------------------------------
function L.ownedIds(player)
    local ids = {}
    if type(GetSquadUnlocks) == 'function' then
        for itemId in pairs(GetSquadUnlocks(player:getID()) or {}) do
            if type(itemId) == 'number' and itemId < L.SPELL_KEY then
                ids[#ids + 1] = itemId
            end
        end
    end

    table.sort(ids)
    return ids
end

-- (the add-on works the same sum out to check what it received)
function L.checksum(ids)
    local a, b = 1, 0
    for _, id in ipairs(ids) do
        a = (a + id) % 65521
        b = (b + a) % 65521
    end

    return b * 65536 + a
end

-- "Squad gets all gear": the pieces of this world's era, whatever the job. Worked out once; the era does not change
-- while the server runs.
function L.eraSet()
    if L.era == nil then
        L.warm()
        local shelved = rawget(_G, 'SQUAD_SHELVED_GEAR') or {}
        local fits = rawget(_G, 'squadGearEraFits')
        local ids = {}
        for itemId in pairs(L.pooled) do
            local ok, yes = true, true
            if type(fits) == 'function' then
                ok, yes = pcall(fits, itemId)
            end

            if ok and yes and not shelved[itemId] then
                ids[#ids + 1] = itemId
            end
        end

        table.sort(ids)
        L.era = { ids = ids, sum = L.checksum(ids) }
    end

    return L.era
end

-- pieces only some races wear, among these ids: { [mask] = { ids } }
function L.raceMap(lists)
    local byMask, seen = {}, {}
    local key = (xi and xi.mod and xi.mod.EQUIPMENT_ONLY_RACE) or 276
    for _, ids in ipairs(lists) do
        for _, itemId in ipairs(ids) do
            if not seen[itemId] then
                seen[itemId] = true
                local ok, info = pcall(GetSquadItemInfo, itemId)
                local mods = ok and type(info) == 'table' and info.mods or nil
                local only = type(mods) == 'table' and tonumber(mods[key]) or 0
                if only and only > 0 then
                    byMask[only] = byMask[only] or {}
                    table.insert(byMask[only], itemId)
                end
            end
        end
    end

    return byMask
end

function L.rangeLines(ids)
    local words = {}
    local first, last = nil, nil
    local function close()
        if first ~= nil then
            words[#words + 1] = first == last and tostring(first) or (first .. '-' .. last)
        end
    end

    for _, id in ipairs(ids) do
        if last ~= nil and id == last + 1 then
            last = id
        else
            close()
            first, last = id, id
        end
    end

    close()

    local lines, cur = {}, ''
    for _, word in ipairs(words) do
        if cur ~= '' and #cur + 1 + #word > L.LINE then
            lines[#lines + 1] = cur
            cur = word
        else
            cur = cur == '' and word or (cur .. ',' .. word)
        end
    end

    if cur ~= '' then
        lines[#lines + 1] = cur
    end

    return lines
end

function L.mode(player)
    local squad = xi and xi.squad or nil
    if squad and squad.bagGear and type(squad.bagGear.on) == 'function' then
        local ok, on = pcall(squad.bagGear.on, player)
        if ok and on then
            return 'bags'
        end
    end

    if type(squadAllGear) == 'function' then
        local ok, on = pcall(squadAllGear)
        if ok and on then
            return 'all'
        end
    end

    return 'given'
end

function L.fixLine()
    return string.format('squadown:fix|%d|%d|%d|%d|%d', (L.on and L.installed) and 1 or 0, L.stats.kept, L.stats.pool,
        L.stats.raw, L.stats.hits)
end

-----------------------------------
-- the stat sheet, caught
-----------------------------------
L.LIVE = { vital = true, stat = true, combat = true, haste = true, exp = true }
L.DROP = { slot = true, ['end'] = true }

-- runs the stock "!squad sheet <slot>" for this player and returns its lines instead of sending them: the command gets
-- a stand-in for the player that passes every call on to the real one, except printToPlayer
function L.sheetLines(player, slot)
    local cmd = xi.commands and xi.commands.squad
    if cmd == nil or type(cmd.onTrigger) ~= 'function' then
        return nil, 'the !squad command was not found'
    end

    local lines = {}
    local standIn = setmetatable({}, {
        __index = function(_, key)
            if key == 'printToPlayer' then
                return function(_, msg)
                    lines[#lines + 1] = tostring(msg)
                end
            end

            local value = player[key]
            if type(value) == 'function' then
                return function(_, ...)
                    return value(player, ...)
                end
            end

            return value
        end,
    })

    local ok, err = pcall(cmd.onTrigger, standIn, 'sheet', tostring(slot))
    if not ok then
        return nil, tostring(err)
    end

    return lines
end

-- { kept = { lines that do not move }, live = { { kind, fields... } }, stamp }
function L.sheetParts(lines)
    local kept, live = {}, {}
    for _, line in ipairs(lines) do
        local body = line:match('^squadsheet:(.*)$')
        if body ~= nil then
            local kind = body:match('^([%a]+)') or ''
            if L.LIVE[kind] then
                live[#live + 1] = body
            elseif not L.DROP[kind] then
                kept[#kept + 1] = body
            end
        end
    end

    local a, b = 1, 0
    for _, line in ipairs(kept) do
        for i = 1, #line do
            a = (a + line:byte(i)) % 65521
            b = (b + a) % 65521
        end

        a = (a + 10) % 65521
        b = (b + a) % 65521
    end

    return { kept = kept, live = live, stamp = b * 65536 + a }
end

-- vital|HP|900|1000 -> HP=900/1000   stat|STR|50 -> STR=50   haste|gear|1000 -> haste gear=1000   exp|BRD|53|100|9000 -> exp=BRD/53/100/9000
function L.liveLine(live)
    local words = {}
    for _, body in ipairs(live) do
        local f = {}
        for part in (body .. '|'):gmatch('(.-)|') do
            f[#f + 1] = part
        end

        local name, from = f[2] or '?', 3
        if f[1] == 'haste' then
            name = 'haste ' .. name
        elseif f[1] == 'exp' then
            name, from = 'exp', 2
        end

        words[#words + 1] = name .. '=' .. table.concat(f, '/', from)
    end

    return table.concat(words, ';')
end

local command = {}

command.cmdprops =
{
    permission = 0,
    parameters = 'ss',
}

command.onTrigger = function(player, what, arg)
    what = what and string.lower(what) or ''
    L.install()

    if what == 'sheet' or what == 'live' then
        local slot = tonumber(arg or '') or 0
        local lines, why = L.sheetLines(player, slot)
        if lines == nil or #lines < 3 then
            player:printToPlayer(string.format('squadown:serr|%d|%s', slot, tostring(why or (lines and lines[1]) or 'no sheet'):gsub('|', '/')))
            return
        end

        local parts = L.sheetParts(lines)
        if what == 'sheet' then
            for _, line in ipairs(parts.kept) do
                player:printToPlayer('squadown:s|' .. line)
            end

            player:printToPlayer(string.format('squadown:send|%d|%d|%d', slot, #parts.kept, parts.stamp))
        else
            player:printToPlayer(string.format('squadown:v|%d|%d|%d|%s', slot, parts.stamp, #parts.kept, L.liveLine(parts.live)))
        end

        return
    end

    if what == 'off' or what == 'on' then
        -- for the whole world, so only a GM character may switch it (a test switch: on a hosted world a guest could
        -- otherwise send every player's item lookups back to the database)
        local okG, gm = pcall(function()
            return player:getGMLevel()
        end)
        if okG and (tonumber(gm) or 0) > 0 then
            L.on = (what == 'on')
        else
            player:printToPlayer('squadown:note|Only a GM character can switch the server item lookups. Nothing was changed.')
        end

        player:printToPlayer(L.fixLine())
        return
    elseif what == 'stats' then
        player:printToPlayer(L.fixLine())
        return
    end

    local started = os.clock()
    local function ms()
        return math.floor((os.clock() - started) * 1000 + 0.5)
    end

    if what == 'era' then
        local era = L.eraSet()
        for _, line in ipairs(L.rangeLines(era.ids)) do
            player:printToPlayer('squadown:e|' .. line)
        end

        player:printToPlayer(string.format('squadown:eend|%d|%d|%d', #era.ids, era.sum, ms()))
        return
    end

    local ids = L.ownedIds(player)
    local era = L.eraSet()
    if what ~= 'stamp' then
        for _, line in ipairs(L.rangeLines(ids)) do
            player:printToPlayer('squadown:r|' .. line)
        end

        local masks = {}
        local byMask = L.raceMap({ ids, era.ids })
        for mask in pairs(byMask) do
            masks[#masks + 1] = mask
        end

        table.sort(masks)
        for _, mask in ipairs(masks) do
            table.sort(byMask[mask])
            for _, line in ipairs(L.rangeLines(byMask[mask])) do
                player:printToPlayer(string.format('squadown:k|%d|%s', mask, line))
            end
        end
    end

    if type(GetSquad) == 'function' then
        local ok, squad = pcall(GetSquad, player:getID())
        for _, mate in ipairs(ok and type(squad) == 'table' and squad or {}) do
            player:printToPlayer(string.format('squadown:m|%d|%d', tonumber(mate.slot) or 0, tonumber(mate.race) or 0))
        end
    end

    player:printToPlayer(string.format('squadown:end|%d|%d|%s|%d|%d|%d', #ids, L.checksum(ids), L.mode(player), ms(),
        #era.ids, era.sum))
end

xi.module.registerCommand('squadown', command)

-- when the engine's file watcher runs this file again, the command above is only staged: put it into the published
-- one in place, so a change here is live without a server restart
if xi.commands ~= nil and type(xi.commands.squadown) == 'table' and xi.commands.squadown ~= command then
    for key, value in pairs(command) do
        xi.commands.squadown[key] = value
    end
end

-- (when the map server's functions are not there yet at load, the first !squadown puts the wrapper in place)
pcall(L.install)

-- (2026-12-05, from his "Limits of the prototype": the item memory is filled at first use, it belongs at server start)
m:addOverride('xi.server.onServerStart', function()
    super()
    local ok, err = pcall(L.install)
    if not ok then
        print('[squad_owned] ' .. tostring(err))
    end
end)

return m
