-- The bots' bag tidying runs in slices (2026-12-27, krazy's FFXI-4001), run on the real code: the keep rule
-- (bots_live_keep.lua) answers as a plain count over the whole bag does, and asks once per piece and bag; the field pass
-- (bots_bag_upkeep.lua) stops at its time limit and goes on with the next bot a second later.
--   luajit test_bots_tidy_budget.lua <server root>
local root = assert(arg[1], 'usage: test_bots_tidy_budget.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

-- the text from `from` up to (not including) `to`
local function cut(text, from, to)
    local a = assert(text:find(from, 1, true), 'not found: ' .. from)
    local b = assert(text:find(to, a, true), 'not found: ' .. to)

    return text:sub(a, b - 1)
end

local clock, wall = 0, 1000
local realTime, realClock = os.time, os.clock
os.time = function()
    return wall
end

os.clock = function()
    return clock
end

-----------------------------------
-- the keep rule
-----------------------------------
local keepSrc = readAll(root .. '/modules/custom/lua/bots_live_keep.lua')
local INDEX = assert(loadfile(root .. '/modules/custom/lua/bots_gear_index.lua'))()
xi = { inv = {}, item = { GIL = 65535 } }
for i, name in ipairs({ 'INVENTORY', 'MOG_SAFE', 'MOG_CASE', 'WARDROBE', 'WARDROBE_2', 'WARDROBE_3', 'WARDROBE_4', 'WARDROBE_5',
    'WARDROBE_6', 'WARDROBE_7' }) do
    xi.inv[name] = i
end

local PAIR = { [11] = true, [12] = true, [13] = true, [14] = true }
local env = [[
local INDEX, JOBS, PAIR = ...
local bit = require('bit')
local L, VALUE, OUTGROWN, DATA = {}, {}, 20, {}
]]
local keep = assert(loadstring(env
    .. cut(keepSrc, 'local JOB_ID = {}', 'L.gearIndex = INDEX')
    .. cut(keepSrc, 'local function playable(bot)', "local logged = {}")
    .. cut(keepSrc, 'function L.levelingPiece', 'xi.botsGearUsefulAny')
    .. 'return { L = L, keepFor = keepFor, entriesFor = entriesFor }', '=keep'))
local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
keep = keep(INDEX, JOBS, PAIR)

GetReadOnlyItem = function(id)
    return { getReqLvl = function()
        return INDEX[id] and INDEX[id][1] or 0
    end }
end

local reads = 0
local function newBot(id, set, levels)
    return {
        getID = function() return id end,
        hasJob = function(_, job) return (levels[job] or 0) > 0 end,
        getJobLevel = function(_, job) return levels[job] or 0 end,
        getMainJob = function() return 1 end,
        getEquipID = function() return 0 end,
        getItems = function(_, container)
            reads = reads + 1
            local out = {}
            for itemId, n in pairs(container == xi.inv.INVENTORY and set or {}) do
                out[#out + 1] = { getID = function() return itemId end, getQuantity = function() return n end }
            end

            return out
        end,
    }
end

-- the rule in its plainest form: how many pieces are better, over the whole bag
local function isKept(set, job, id, fits)
    for _, mine in ipairs(keep.entriesFor(job, id)) do
        local better = 0
        for otherId, n in pairs(set) do
            for _, o in ipairs(otherId ~= id and keep.entriesFor(job, otherId) or {}) do
                if o.slot == mine.slot and fits(mine, o) and (o.score > mine.score or (o.score == mine.score and otherId < id)) then
                    better = better + n
                end
            end
        end

        if better < (PAIR[mine.slot] and 2 or 1) then
            return true
        end
    end

    return false
end

local ids = {}
for id in pairs(INDEX) do
    ids[#ids + 1] = id
end

table.sort(ids)
math.randomseed(1227)
local wrong, wrongAny, wrongAgain, asked = 0, 0, 0, 0
for n = 1, 12 do
    local set, levels = {}, {}
    for _ = 1, math.random(20, 160) do
        local id = ids[math.random(#ids)]
        set[id] = (set[id] or 0) + 1
    end

    for job = 1, 18 do
        levels[job] = math.random() < 0.4 and math.random(1, 75) or 0
    end

    local bot = newBot(n, set, levels)
    for id in pairs(set) do
        local want, any = false, false
        for job = 1, 18 do
            local lvl = levels[job]
            local function upTo(mine, o)
                return not o.dummy and o.level <= math.max(mine.level, lvl)
            end

            if lvl > 0 or job <= 6 then
                want = want or isKept(set, JOBS[job], id, upTo)
            end

            any = any or (lvl > 0 and isKept(set, JOBS[job], id, upTo)) or isKept(set, JOBS[job], id, function(mine, o)
                return math.ceil(math.max(o.level, 1) / 10) == math.ceil(math.max(mine.level, 1) / 10)
            end)
        end

        asked = asked + 1
        local job = keep.keepFor(bot, id)
        wrong = wrong + ((job ~= nil) ~= want and 1 or 0)
        wrongAny = wrongAny + (keep.L.usefulAnyJob(bot, id) ~= any and 1 or 0)
        wrongAgain = wrongAgain + ((keep.keepFor(bot, id) ~= job or keep.L.usefulAnyJob(bot, id) ~= any) and 1 or 0)
    end
end

check(asked > 500 and wrong == 0, string.format('the keep rule differs for %d of %d pieces', wrong, asked))
check(wrongAny == 0, string.format('the any-job rule differs for %d of %d pieces', wrongAny, asked))
check(wrongAgain == 0, 'the kept answer is the first answer')

-- a changed bag is seen when the bag is read again
do
    local set = { [ids[1]] = 1 }
    for _, id in ipairs(ids) do
        if keep.entriesFor('WAR', id)[1] then
            set = { [id] = 1 }
            break
        end
    end

    local id = next(set)
    local slot, best = keep.entriesFor('WAR', id)[1].slot, nil
    for _, other in ipairs(ids) do
        local e = keep.entriesFor('WAR', other)
        if #e == 1 and e[1].slot == slot and e[1].level <= 75 and not e[1].dummy and (not best or e[1].score > best.score) then
            best = { id = other, score = e[1].score }
        end
    end

    local bot = newBot(500, set, { 75 })
    bot.hasJob = function() return false end
    check(keep.keepFor(bot, id) ~= nil, 'its only piece is kept')
    set[best.id] = 2
    local before = reads
    check(keep.keepFor(bot, id) ~= nil and reads == before, 'within the same bag nothing is read again')
    wall = wall + 2
    keep.keepFor(bot, id)
    check(reads > before, 'two seconds later the bag is read again')
    local e = keep.entriesFor('WAR', id)
    if #e == 1 then
        check(keep.keepFor(bot, best.id) ~= nil, 'the better piece is kept')
    end
end

-----------------------------------
-- the field pass
-----------------------------------
local upkeep = assert(loadfile(string.format('%s/modules/custom/lua/bots_bag_upkeep.lua', root)))()
local visits, working, cost, mode = {}, {}, 0, 'on'
local active, calls, subject = false, 0, 0
local bot = {}
function GetSystemTime()
    return wall
end

function bot:isDead()
    return false
end

function GetPlayerByID(id)
    return bot
end

function BotList()
    local out = {}
    for id = 1, 10 do
        out[id] = { online = id ~= 10 }
    end

    return out
end

function BotWorkingOn(id)
    subject = id
    working[#working + 1] = id
end

function BotInventoryProgress(value)
    active = value
end

local live = {}
function live.mode(feature)
    return mode
end

function live.log(channel, message)
    check(channel == 'upkeep', 'isolated failure is attributed to upkeep')
end

function live.extend(tbl, key, name, wrapper)
    local original = tbl[key]
    tbl[key] = function(...)
        return wrapper(original, ...)
    end
end

xi.bots = {}
function xi.bots.onTick(n)
    calls = calls + 1
    check(not active and subject == 0, 'progress restored before the bot tick')
    return n
end

upkeep.install(live, { learnQueue = {} }, function(id)
    visits[#visits + 1] = id
    clock = clock + cost
    if id == 3 then
        error('a bot that fails')
    end
end)
local tick = xi.bots.onTick
check(tick(42) == 42 and calls == 1, 'the rest of the chain ran once and returned its result')
check(#visits == 2, 'quick bots are spread over five ticks')
for _ = 1, 4 do
    wall = wall + 1
    tick()
end

check(#visits == 9, 'the first pass reached all online bots')
tick()
check(#visits == 9, 'no new round within five seconds')

visits, working, cost, wall = {}, {}, 0.08, wall + 1
tick()
check(#visits == 1, 'one 80ms visit consumes the shared budget')
check(working[1] == visits[1] and working[#working] == 0, 'the bot is named and cleared')
for _ = 1, 8 do
    wall = wall + 1
    tick()
end

local seen = {}
for _, id in ipairs(visits) do
    seen[id] = (seen[id] or 0) + 1
end

check(#visits == 9 and seen[3] == 1 and seen[9] == 1 and not seen[10], 'no repeat, omission or offline visit')
visits, cost, wall = {}, 5, wall + 1
tick()
check(#visits == 1, 'a very slow bot runs alone')
mode = 'off'
tick()
mode, wall, cost = 'on', wall + 5, 0
visits = {}
for _ = 1, 5 do
    tick()
    wall = wall + 1
end

check(#visits == 9, 'switching off and back on starts a new round')

os.time, os.clock = realTime, realClock
print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
