-----------------------------------
-- Bot players: "Live" progression (handoff L1). Listed in modules/init.txt after the bot modules; restart the map server.
--
-- Live = the launcher's "Bots grow while you are away" set to off (bots_growth pace 'off'): bots progress only by
-- really playing while the world runs. This file is the shared switch the other bots_live_* files ask, plus:
--   * the one-time head start is skipped under Live (it set levels, limit breaks, skills, jobs and ~100 quests even
--     with growth off: bots_growth.lua G.headStart).
-- Each feature has a mode:
--   'off'   : do nothing (upstream behaviour)
--   'watch' : change nothing, but log what it would do ("WOULD ...") - for diagnosing a feature
--   'on'    : change behaviour. headstart, market, startgil and the held quests act only under Live; keep, crate,
--             ninjatools, jobtalk and the AF job check are fixes and features for every growth setting.
-- Every decision is logged as "[bots-live] <feature>: ..." in map-server.log (grep "bots-live").
-----------------------------------
xi = xi or {}
if xi.botsLive then
    return xi.botsLive -- (loaded once; the module loader and require may both run this file)
end

local L = {}
xi.botsLive = L

-- (2026-12-05 integration review) an earlier handoff (v0.4.8) had these files copied into modules/custom/late, which
-- loads every file and loads it last; a launcher update never deletes files. Such a copy would load a second time
-- over the listed modules. Say so loudly in the log: those files must be deleted.
for _, name in ipairs({ 'bot_job_request', 'bots_live', 'bots_live_favorites', 'bots_live_fixes', 'bots_live_inventory',
    'bots_live_jobtalk', 'bots_live_keep', 'bots_live_loot', 'bots_live_market', 'bots_live_quests', 'bots_live_quests_data',
    'bots_live_turnins' }) do
    local path = string.format('modules/custom/late/%s.lua', name)
    local f = io.open(path, 'r')
    if f then
        f:close()
        print(string.format('[bots-live] ERROR: an old copy %s loads over the bot-live module of that name: delete it', path))
    end
end

-- ---- configuration -------------------------------------------------------------------------------------------
-- Shipped 'on': what was soaked and played (2026-12-01 to 12-05). Set a feature to 'off' to go back to upstream's
-- behaviour for it, or to 'watch' to log what it would do without changing anything (to diagnose a problem).
L.FEATURES = {
    headstart  = 'on',        -- L1: skip the one-time head start under Live
    quests     = 'on',        -- L2: AF job check (any setting); hold back gated quests (Live only) (bots_live_quests.lua)
    keep       = 'on',        -- L3: keep gear for the jobs it plays (with favorites on: its current job and favorites), fixes B19 (bots_live_keep.lua) - any setting
    crate      = 'on',        -- L7: wait for the treasure pool after a bot-only battlefield win, B22 (bots_live_fixes.lua)
    ninjatools = 'on',        -- L7: NIN bots keep a stack of Shihei, B21 (bots_live_fixes.lua)
    ammo       = 'on',        -- L7: bots with a bow, crossbow or gun keep a stack of ammo that fits it (bots_live_fixes.lua)
    jobtools   = 'on',        -- (2026-12-05) a few of each other ninja tool it can use and a Corsair's Quick Draw cards (bots_live_fixes.lua)
    market     = 'on',        -- L4: buy gear from real AH listings or NPC shops, never conjured (bots_live_market.lua) - Live only
    startgil   = 'on',        -- L5: no free starting gil for new bots (bots_live_market.lua) - Live only
    favorites  = 'on',        -- D1: favorite jobs (1-4 by personality, friends may add up to 8); keep, lotting and what it plays follow them (bots_live_favorites.lua) - any setting
    jobtalk    = 'on',        -- L8: job talk by tell or party chat, trips to town, shopping (bots_live_jobtalk.lua) - any setting
    inventory  = 'on',        -- L10: keep bag room: stack (upstream bots_stack.lua), gear to wardrobes, sell surplus in town (bots_live_inventory.lua; moves need C3) - any setting
    loot       = 'on',        -- C2: bots lot (a real player always wins; bot-only pools pay out at once) (bots_live_loot.lua; needs the C++) - any setting
    turnins    = 'on',        -- economy: keep the items its nation's repeatable town quests pay for, and turn them in (bots_live_turnins.lua) - any setting
}
-- -----------------------------------------------------------------------------------------------------------------

local growthOk, growth = pcall(require, 'modules/custom/lua/bots_growth')
if not growthOk or type(growth) ~= 'table' then
    growth = nil
end

function L.pace()
    if growth and type(growth.pace) == 'function' then
        local ok, p = pcall(growth.pace)
        if ok and p then
            return p
        end
    end

    return 'realistic' -- (unknown: assume the upstream default, never enforce)
end

-- true when the server runs bots under Live (growth off)
function L.live()
    return L.pace() == 'off'
end

function L.mode(feature)
    return L.FEATURES[feature] or 'off'
end

-- true when this feature should change behaviour now
function L.enforce(feature)
    return L.mode(feature) == 'on' and L.live()
end

-- true when this feature should only log what it would do
function L.watching(feature)
    return L.mode(feature) == 'watch' and L.live()
end

function L.log(feature, text)
    print(string.format('[bots-live] %s: %s', feature, text))
end

-- (2026-12-02 test plan) timing probe: how long the loot tick and the inventory tidy take, logged every PERF_EVERY s as
-- "[bots-live] perf: ..." (count, average, worst, total). Runs fn in pcall and returns pcall's results.
L.PERF_EVERY = L.PERF_EVERY or 600
local perf, perfAt = {}, os.time()
function L.timed(name, fn, ...)
    local t0 = os.clock()
    local r = { pcall(fn, ...) }
    local dt = (os.clock() - t0) * 1000
    local p = perf[name] or { n = 0, sum = 0, max = 0 }
    p.n, p.sum, p.max = p.n + 1, p.sum + dt, math.max(p.max, dt)
    perf[name] = p
    if os.time() - perfAt >= L.PERF_EVERY then
        local parts = {}
        for k, v in pairs(perf) do
            parts[#parts + 1] = string.format('%s n=%d avg=%.2fms max=%.1fms total=%.0fms', k, v.n, v.sum / math.max(1, v.n), v.max, v.sum)
        end

        table.sort(parts)
        L.log('perf', string.format('last %d s: %s', os.time() - perfAt, table.concat(parts, '; ')))
        perf, perfAt = {}, os.time()
    end

    return unpack(r)
end

-- (review 4) co-op (modules/custom/late/coop.lua): a visiting guest may change a bot's jobs or favorites like anyone
-- else; the host is told. The host is found among the bot's friends (the host's characters), the guest's party and
-- the bot's zone: every real player there who isn't a guest gets a system line.
function L.guestNotice(asker, bot, text)
    if not (xi.coop and type(xi.coop.isGuest) == 'function') then
        return 0
    end

    if type(asker) == 'string' then
        asker = GetPlayerByName(asker)
    end

    if not asker or not xi.coop.isGuest(asker) then
        return 0
    end

    local told, seen = 0, { [asker:getID()] = true }
    local function tell(p)
        if not p or seen[p:getID()] then
            return
        end

        seen[p:getID()] = true
        local isBot = type(BotIsBot) == 'function' and BotIsBot(p:getID())
        if not isBot and p:getObjType() == xi.objType.PC and not xi.coop.isGuest(p) then
            p:printToPlayer(string.format('[BotJob] %s (asked by %s, a guest)', text, asker:getName()), xi.msg.channel.SYSTEM_3)
            told = told + 1
        end
    end

    if type(BotFriendList) == 'function' then
        local ok, rows = pcall(BotFriendList)
        for _, r in ipairs((ok and rows) or {}) do
            if r.bot == bot:getID() and r.mutual and r.name then
                pcall(tell, GetPlayerByName(r.name))
            end
        end
    end

    for _, p in ipairs(asker:getParty() or {}) do
        pcall(tell, p)
    end

    local okZ, here = pcall(function()
        return bot:getZone():getPlayers()
    end)
    for _, p in ipairs((okZ and here) or {}) do
        pcall(tell, p)
    end

    return told
end

local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
function L.jobName(bot)
    local ok, j = pcall(function()
        return bot:getMainJob()
    end)

    return ok and JOBS[j] or nil
end

-- ---- changes to upstream's bot functions, in one place (2026-12-04) --------------------------------------------
-- L.extend(GR, 'check', 'fixes', fn): fn(nextFn, ...) does its part and calls nextFn(...) for the rest. Each upstream
-- function gets one wrapper, whatever the number of parts; the parts run in L.ORDER (first = runs first), not in file
-- load order, and the chain is built once per change, not per call. L.extensions() lists them.
-- (The order is the one the stacked wrappers had: the module loaded last ran first.)
L.ORDER = L.ORDER or {
    'turnins', 'quests', 'market', 'loot', 'keep', 'jobtalk.supply', 'jobtalk', 'inventory', 'fixes', 'favorites',
    'headstart',
}
L.extended = L.extended or {} -- [table] = { [key] = { original, parts, chain } }

local function rank(name)
    for i, n in ipairs(L.ORDER) do
        if n == name then
            return i
        end
    end

    return #L.ORDER + 1
end

-- (review 2026-12-04) a part that fails is logged (once in 10 minutes per part) and skipped: the rest of the chain and
-- upstream's function still run, once. An error in upstream's own function passes through unchanged.
local failedAt = {}
local function pack(...)
    return { n = select('#', ...), ... }
end

local function guard(name, part, after)
    return function(...)
        local state, res = 0, nil -- 0: upstream's function not called yet, 1: running, 2: done (res: what it returned)
        local function nextOnce(...)
            state = 1
            res = pack(after(...))
            state = 2
            return unpack(res, 1, res.n)
        end

        local r = pack(pcall(part, nextOnce, ...))
        if r[1] then
            return unpack(r, 2, r.n)
        end

        if state == 1 then
            error(r[2], 0)
        end

        if os.time() - (failedAt[name] or 0) >= 600 then
            failedAt[name] = os.time()
            print(string.format('[bots-live] %s: error, skipped (upstream behavior kept): %s', name, tostring(r[2])))
        end

        if state == 2 then
            return unpack(res, 1, res.n)
        end

        return after(...)
    end
end

function L.extend(tbl, key, name, fn)
    if type(tbl) ~= 'table' or type(tbl[key]) ~= 'function' then
        return false
    end

    L.extended[tbl] = L.extended[tbl] or {}
    local ext = L.extended[tbl][key]
    if not ext then
        ext = { parts = {} }
        ext.wrapper = function(...)
            return ext.chain(...)
        end
        L.extended[tbl][key] = ext
    end

    -- (review 2026-12-04) another module replaced the function since (not through L.extend): the parts wrap the new one
    if tbl[key] ~= ext.wrapper then
        ext.original = tbl[key]
        tbl[key] = ext.wrapper
    end

    for i, p in ipairs(ext.parts) do
        if p.name == name then
            table.remove(ext.parts, i) -- (a module loaded twice replaces its part)
            break
        end
    end

    ext.parts[#ext.parts + 1] = { name = name, fn = fn }
    table.sort(ext.parts, function(a, b)
        if rank(a.name) ~= rank(b.name) then
            return rank(a.name) < rank(b.name)
        end

        return a.name < b.name
    end)

    local nextFn = ext.original
    for i = #ext.parts, 1, -1 do
        nextFn = guard(ext.parts[i].name, ext.parts[i].fn, nextFn)
    end

    ext.chain = nextFn
    return true
end

-- { 'GR.check: inventory, fixes, market', ... } (names given by the caller of L.extend)
function L.extensions(names)
    local out = {}
    for tbl, keys in pairs(L.extended) do
        for key, ext in pairs(keys) do
            local list = {}
            for _, p in ipairs(ext.parts) do
                list[#list + 1] = p.name
            end

            out[#out + 1] = string.format('%s.%s: %s', (names and names[tbl]) or '?', key, table.concat(list, ', '))
        end
    end

    table.sort(out)
    return out
end

-- ---- L1: head start ----------------------------------------------------------------------------------------
if growth and type(growth.headStart) == 'function' then
    local said = {} -- (one line per bot per session; review 2026-12-01: it logged every bot at every login)
    L.extend(growth, 'headStart', 'headstart', function(headStart, bot, ...)
        -- only a bot that would really get it (upstream's own first check: it had its head start already)
        local due = bot and bot:getCharVar('[Bot]HeadStart') ~= 1
        if due and L.enforce('headstart') then
            if not said[bot:getID()] then
                said[bot:getID()] = true
                L.log('headstart', string.format('skipped for %s (Live)', bot:getName()))
            end

            -- (review 4) the launcher's head-start switch is written for one PLAY only and is armed inside the skipped
            -- function (bots_growth.lua headStartLimit): arm it here as that does, so switching growth to realistic or
            -- fast later still gives the head start ([Bot]HeadStart is left unset for that)
            pcall(function()
                if GetServerVariable('[Bots]HeadStartArmed') == 0 then
                    package.loaded['modules/custom/lua/bots_config'] = nil
                    local c = require('modules/custom/lua/bots_config')
                    if type(c) == 'table' and c.head_start == true then
                        SetServerVariable('[Bots]HeadStartArmed', 1)
                        L.log('headstart', 'the launcher\'s head start is kept for later (it applies once growth is not off)')
                    end
                end
            end)

            return
        elseif due and L.watching('headstart') and not said[bot:getID()] then
            said[bot:getID()] = true
            L.log('headstart', string.format('WOULD skip for %s (watch)', bot:getName()))
        end

        return headStart(bot, ...)
    end)
end

do
    local parts = {}
    for _, k in ipairs({ 'headstart', 'quests', 'keep', 'crate', 'ninjatools', 'ammo', 'market', 'startgil', 'favorites',
        'jobtalk', 'inventory', 'loot', 'turnins' }) do
        parts[#parts + 1] = string.format('%s=%s', k, L.mode(k))
    end

    L.log('loaded', string.format('growth pace %s, Live %s, features: %s', L.pace(), tostring(L.live()), table.concat(parts, ' ')))
end

return L
