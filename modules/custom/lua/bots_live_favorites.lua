-----------------------------------
-- Bot players: favorite jobs (handoff D1, the job plan). Loads after bots_live.lua (modules/init.txt).
-- Mode: bots_live.lua L.FEATURES.favorites ('off' / 'watch' / 'on'). Any growth setting.
--
-- Each bot has 1-4 favorite jobs, its focus first. They decide what it keeps (bots_live_keep.lua: gear for its current
-- job and its favorites, no longer for every job it ever levelled) and how strongly it lots on gear
-- (bots_live_loot.lua: its current job first, then its focus, then its other favorites).
--   * Which, at first (fav.seed): its focus is its highest-level job (its current one on a tie), and every other job it
--     has levelled past 1 joins, best first, so no job's gear stops being kept; a new bot starts with its current job
--     alone.
--   * How many it adds by itself later: from its personality (bots_craft.lua style): crafters, gatherers and merchants
--     1-2, hunters 2-3, all-rounders 3-4 (fixed per bot, one more at level 50 and 75).
--   * Slowly changing: once a week, a bot whose favorites a player never set takes its current main job into them if
--     it has levelled it past its last favorite (at most one change a week).
--   * A friend can change them (bots_live_jobtalk.lua by tell or party chat, or !botjob <Name> fav ...); after that
--     they change only when a friend asks. A friend may add more than its personality would (up to MAX, 8).
--   * They decide what it plays (wraps bots_jobs.lua, the town plan bots.lua runs; a player's job hold always wins):
--     its sub job is a favorite when one is levelled for it; now and then it plays another favorite for a while (one
--     that fell ROTATE_BEHIND levels behind its focus, at most every ROTATE_GAP), until it is within ROTATE_UNTIL levels
--     or ROTATE_FOR has passed, then goes back to its focus; a newly unlocked advanced job joins its favorites only if it
--     fits them and there is room (no more random switches to it). Shopping follows the job it is on.
-- 'watch' computes and logs the favorites but the keep and loot rules ignore them (today's rules); 'on' uses them.
-- Stored in char vars: [BotFav]n, [BotFav]1-8 (job ids), [BotFav]Set (1 = a player chose them), [BotFav]At (week),
-- [BotFav]Rot / RotAt / RotSub (a session on another favorite).
-----------------------------------
local L = require('modules/custom/lua/bots_live')
if L.fav then
    return
end

L.FEATURES.favorites = L.FEATURES.favorites or 'on'

local NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP',
                'DNC', 'SCH', 'GEO', 'RUN' } -- (2026-12-27) .. and the optional jobs, counted only while their switch is on (jobOpen)
-- is this job open in this world? (bots_jobs.lua J.open: the era's 18 always, an optional job with its switch)
local function jobOpen(job)
    if job <= 18 then
        return true
    end

    local okB, botJobs = pcall(require, 'modules/custom/lua/bots_jobs')
    return okB and type(botJobs) == 'table' and type(botJobs.open) == 'function' and botJobs.open(job) == true
end
-- which jobs fit together (a job can be in several groups); a bot's other favorites come from its focus's groups first
local FAMILY = {
    { xi.job.WHM, xi.job.BLM, xi.job.RDM, xi.job.SMN, xi.job.BRD, 20, 21 },  -- mages: WHM BLM RDM SMN BRD, and SCH GEO
    -- (2026-12-03: no bot had Ranger as main job - its only family was the ranged one, which no starting job is in, so
    -- 53 Ranger unlocks never joined a bot's favorites) Ranger is a physical damage dealer too (RNG/WAR, THF/RNG)
    { xi.job.WAR, xi.job.MNK, xi.job.DRK, xi.job.SAM, xi.job.DRG, xi.job.THF, xi.job.RNG, 19, 22 }, -- melee: WAR MNK DRK SAM DRG THF RNG, and DNC RUN
    { xi.job.PLD, xi.job.NIN, xi.job.WAR, 22 },     -- tanks: PLD NIN WAR, and RUN
    { xi.job.BLU, xi.job.DRG, xi.job.NIN, xi.job.THF, xi.job.RDM }, -- blue mage: BLU DRG NIN THF RDM
    { xi.job.PUP, xi.job.NIN, xi.job.BLU, xi.job.DRG, xi.job.MNK }, -- puppetmaster: PUP NIN BLU DRG MNK
    { xi.job.RNG, xi.job.COR, xi.job.NIN, xi.job.SAM },   -- ranged: RNG COR NIN SAM
    { xi.job.BST, xi.job.SMN, xi.job.PUP, xi.job.DRG },    -- pets: BST SMN PUP DRG
    { xi.job.BRD, xi.job.COR, xi.job.RDM, xi.job.WHM, 19, 21 }, -- support: BRD COR RDM WHM, and DNC GEO
}
local SIZE = { crafter = { 1, 2 }, gatherer = { 1, 2 }, merchant = { 1, 2 }, hunter = { 2, 3 }, allround = { 3, 4 } }
local WEEK = 7 * 24 * 3600
local MAX = 8 -- (a friend may add favorites beyond its personality's number, up to this)
L.FAV = L.FAV or { ROTATE_BEHIND = 10, ROTATE_UNTIL = 5, ROTATE_GAP = 3 * 24 * 3600, ROTATE_FOR = 2 * 24 * 3600 }
local R = L.FAV
-- (2026-12-03, the user: advanced jobs were popular in the era; at level 30+ no bot played one) advanced jobs as a real
-- path: a new one may become its focus at once (ADOPT_ADVENTUROUS for hunters and all-rounders, ADOPT_OTHER for the
-- rest), and a favorite levelled up to its focus may take over (ADOPT_CAUGHT_UP). Unlocks are weighted by how often the
-- era's players played each job (ADV_WEIGHT).
R.ADOPT_ADVENTUROUS = R.ADOPT_ADVENTUROUS or 0.5
R.ADOPT_OTHER = R.ADOPT_OTHER or 0.2
R.ADOPT_CAUGHT_UP = R.ADOPT_CAUGHT_UP or 0.5
R.ADV_WEIGHT = R.ADV_WEIGHT or { NIN = 10, PLD = 9, SAM = 9, BRD = 9, RNG = 8, DRG = 7, SMN = 7, COR = 6, DRK = 6, BLU = 5, BST = 4, PUP = 4 }
-- (2026-12-27, the owner: a low weight, as Puppetmaster) the optional jobs, drawn only while their switch is on
R.OPT_WEIGHT = R.OPT_WEIGHT or { DNC = 4, SCH = 4, GEO = 4, RUN = 4 }
local ADVANCED = {}
for name in pairs(R.ADV_WEIGHT) do
    ADVANCED[name] = true
end

for name in pairs(R.OPT_WEIGHT) do
    ADVANCED[name] = true
end

local fav = {}
local okBorn, BORN = pcall(require, 'modules/custom/lua/bots_born') -- (2026-12-16) a renamed bot's birth name: what it is made of
L.fav = fav
fav.NAMES = NAMES

local function var(bot, k)
    local ok, v = pcall(function()
        return bot:getCharVar(k)
    end)

    return (ok and tonumber(v)) or 0
end

local function setVar(bot, k, v)
    pcall(function()
        bot:setCharVar(k, v)
    end)
end

-- the jobs it has, with levels: { { job = id, level = n }, ... }, best first
local function levelled(bot)
    local out = {}
    for id = 1, #NAMES do
        local ok, lvl = pcall(function()
            return bot:getJobLevel(id)
        end)

        lvl = (ok and tonumber(lvl)) or 0
        if lvl > 0 and jobOpen(id) then
            out[#out + 1] = { job = id, level = lvl }
        end
    end

    table.sort(out, function(a, b)
        if a.level ~= b.level then
            return a.level > b.level
        end

        return a.job < b.job
    end)

    return out
end

local function levelOf(bot, job)
    local ok, lvl = pcall(function()
        return bot:getJobLevel(job)
    end)

    return (ok and tonumber(lvl)) or 0
end

local function fits(a, b)
    for _, g in ipairs(FAMILY) do
        local hasA, hasB = false, false
        for _, j in ipairs(g) do
            hasA = hasA or j == a
            hasB = hasB or j == b
        end

        if hasA and hasB then
            return true
        end
    end

    return false
end

-- how many favorites this bot wants: its personality picks the range, its name the number; it grows by one when its
-- best job reaches GROW[1] and again at GROW[2] (a veteran has room for more jobs)
local GROW = { 50, 75 }
function fav.size(bot)
    local style = 'allround'
    local okC, C = pcall(require, 'modules/custom/lua/bots_craft')
    if okC and type(C) == 'table' and type(C.personality) == 'function' then
        local ok, p = pcall(C.personality, bot)
        if ok and type(p) == 'table' and SIZE[p.style] then
            style = p.style
        end
    end

    local range = SIZE[style]
    local h = 0
    for c in tostring(okBorn and BORN.of(bot) or bot:getName()):gmatch('.') do
        h = (h * 31 + c:byte()) % 1000003
    end

    local top = 0
    for _, e in ipairs(levelled(bot)) do
        top = math.max(top, e.level)
    end

    local grow = 0
    for _, lvl in ipairs(GROW) do
        if top >= lvl then
            grow = grow + 1
        end
    end

    return math.min(MAX, range[1] + h % (range[2] - range[1] + 1) + grow)
end

-- a fresh set of favorites (2026-12-02, the user: a release must not reshape anyone's bots): its focus is its
-- highest-level job (its current one on a tie), and every other job it has levelled past 1 is a favorite too, best
-- first, up to MAX, so the gear of every job it has worked on is kept. Every basic job starts at level 1, so a job
-- still at 1 was never played and is left out; a bot with none past 1 starts with its current job alone. Its
-- personality's number (fav.size) only limits what it adds by itself later.
local SEED_VERSION = 2
function fav.seed(bot)
    local main = bot:getMainJob()
    local jobs = {}
    for _, e in ipairs(levelled(bot)) do
        if e.level > 1 then
            jobs[#jobs + 1] = e
        end
    end

    if #jobs == 0 then
        return { main }
    end

    -- (levelled() sorts by level; on a tie for the top its current job comes first)
    local top = jobs[1].level
    if levelOf(bot, main) == top then
        for k, e in ipairs(jobs) do
            if e.job == main then
                table.remove(jobs, k)
                table.insert(jobs, 1, e)
                break
            end
        end
    end

    local out = {}
    for _, e in ipairs(jobs) do
        if #out < MAX then
            out[#out + 1] = e.job
        end
    end

    return out
end

local function write(bot, list, set)
    for k = 1, MAX do
        setVar(bot, string.format('[BotFav]%d', k), list[k] or 0)
    end

    setVar(bot, '[BotFav]n', #list)
    if set ~= nil then
        setVar(bot, '[BotFav]Set', set and 1 or 0)
    end
end

local function read(bot)
    local out = {}
    for k = 1, math.min(var(bot, '[BotFav]n'), MAX) do
        local j = var(bot, string.format('[BotFav]%d', k))
        if j >= 1 and j <= #NAMES and jobOpen(j) then -- (a favorite whose switch is off waits, it is not dropped)
            out[#out + 1] = j
        end
    end

    return out
end

-- a player holds its job (bot_job_request.lua): its own job choices wait
local function held(bot)
    local api = xi.botJob
    if type(api) == 'table' and type(api.isHeld) == 'function' then
        local ok, yes = pcall(api.isHeld, bot)
        return ok and yes
    end

    return false
end

-- once a week, unless a player chose them: the job it has been playing joins its favorites while there is room. Bots
-- only ever add favorites, never drop or replace one (a dropped favorite would make its gear sellable); a friend can
-- drop one. Not while it levels a sub job, plays another favorite for a while, or a player holds its job: that week's
-- check waits until it plays its own choice again.
local function evolve(bot, list)
    if var(bot, '[BotFav]Set') == 1 then
        return list
    end

    local week = math.floor(os.time() / WEEK)
    if var(bot, '[BotFav]At') == week then
        return list
    end

    if var(bot, '[Bot]Main') ~= 0 or var(bot, '[BotFav]Rot') ~= 0 or held(bot) then
        return list
    end

    setVar(bot, '[BotFav]At', week)

    local main = bot:getMainJob()
    for _, j in ipairs(list) do
        if j == main then
            return list
        end
    end

    if #list >= fav.size(bot) or levelOf(bot, main) == 0 then
        return list
    end

    local out = { unpack(list) }
    out[#out + 1] = main
    write(bot, out)
    L.log('favorites', string.format('%s: %s joins its favorites (it has been playing it): %s', bot:getName(), NAMES[main], fav.text(out)))
    return out
end

-- (2026-12-03, no Ranger bots) once per bot: the advanced jobs it unlocked before a family fitted them (Ranger) join its
-- favorites now, as a new unlock does: when they fit its focus and there is room; never a list a player chose
local function catchUp(bot, list)
    if var(bot, '[BotFav]Adv') >= 1 or var(bot, '[BotFav]Set') == 1 or not list[1] then
        return list
    end

    setVar(bot, '[BotFav]Adv', 1)
    local have, out, added = {}, { unpack(list) }, {}
    for _, j in ipairs(list) do
        have[j] = true
    end

    for _, j in ipairs({ xi.job.PLD, xi.job.DRK, xi.job.BST, xi.job.BRD, xi.job.RNG, xi.job.SAM, xi.job.NIN, xi.job.DRG,
        xi.job.SMN, xi.job.BLU, xi.job.COR, xi.job.PUP }) do
        if #out < fav.size(bot) and not have[j] and levelOf(bot, j) > 0 and fits(list[1], j) then
            out[#out + 1] = j
            added[#added + 1] = NAMES[j]
        end
    end

    if #added == 0 then
        return list
    end

    write(bot, out)
    L.log('favorites', string.format('%s: %s join its favorites (unlocked before): %s', bot:getName(), table.concat(added, ', '), fav.text(out)))
    return out
end

-- its favorites, focus first (created the first time it is asked)
function fav.get(bot)
    local list = read(bot)
    -- (2026-12-02) a list the first rule picked by itself (not a friend's) is picked again once with this rule: the
    -- first rule could add jobs never played and leave out ones that were
    local reseed = #list > 0 and var(bot, '[BotFav]Set') ~= 1 and var(bot, '[BotFav]V') < SEED_VERSION
    if #list == 0 or reseed then
        local before = #list > 0 and fav.text(list) or nil
        list = fav.seed(bot)
        if #list > 0 then
            write(bot, list, false)
            setVar(bot, '[BotFav]V', SEED_VERSION)
            setVar(bot, '[BotFav]At', math.floor(os.time() / WEEK))
            -- (2026-12-02 head-start test: 141 bots left their focus the moment their favorites were picked) the first
            -- stretch on another favorite waits the usual gap too
            setVar(bot, '[BotFav]RotAt', os.time())
            L.log('favorites', string.format('%s: favorites %s (every job it has levelled, the highest as its focus)%s', bot:getName(),
                fav.text(list), before and string.format('; was %s', before) or ''))
        end

        return catchUp(bot, list)
    end

    return evolve(bot, catchUp(bot, list))
end

-- set by a player (bots_live_jobtalk / !botjob), after the bot's confirmation
function fav.set(bot, list, by)
    local out, seen = {}, {}
    for _, j in ipairs(list) do
        if not seen[j] and #out < MAX then
            out[#out + 1] = j
            seen[j] = true
        end
    end

    write(bot, out, true)
    setVar(bot, '[BotFav]V', SEED_VERSION)
    setVar(bot, '[BotFav]Go', out[1] ~= bot:getMainJob() and 1 or 0) -- (it changes to a new focus at its next town visit)
    L.log('favorites', string.format('%s: favorites now %s (asked by %s)', bot:getName(), fav.text(out), tostring(by)))
    if type(L.guestNotice) == 'function' then
        pcall(L.guestNotice, by, bot, string.format('%s\'s favorite jobs are now %s', bot:getName(), fav.text(out)))
    end
    return out
end

-- how much a job matters to this bot: 3 its current main job, 2 its focus, 1 another favorite, 0 none.
-- In 'watch' or 'off' every job it can play counts as 1 (today's rule), its current job 3.
function fav.rank(bot, job)
    if job == bot:getMainJob() then
        return 3
    end

    if L.mode('favorites') ~= 'on' then
        return levelOf(bot, job) > 0 and 1 or 0
    end

    for i, j in ipairs(fav.get(bot)) do
        if j == job then
            return i == 1 and 2 or 1
        end
    end

    return 0
end

-- the jobs whose gear it keeps: its current main job and its favorites (in 'on'); nil = today's rule (every job)
function fav.keepJobs(bot)
    if L.mode('favorites') ~= 'on' then
        return nil
    end

    local out, seen = {}, {}
    for _, j in ipairs({ bot:getMainJob(), unpack(fav.get(bot)) }) do
        if not seen[j] then
            out[#out + 1] = j
            seen[j] = true
        end
    end

    return out
end

function fav.text(list)
    local parts = {}
    for i, j in ipairs(list) do
        parts[#parts + 1] = string.format('%s%s', string.lower(NAMES[j] or '?'), i == 1 and ' (focus)' or '')
    end

    return #parts > 0 and table.concat(parts, ', ') or 'none'
end

-- a proposed change: op 'add' / 'drop' / 'focus'; returns the new list, the job that would drop off (or nil), or nil
-- and why ('same' / 'notlevelled' / 'last')
function fav.propose(bot, op, job)
    local list = fav.get(bot)
    local out = {}
    local present = false
    for _, j in ipairs(list) do
        present = present or j == job
    end

    if op ~= 'drop' and levelOf(bot, job) == 0 then
        return nil, 'notlevelled'
    end

    if op == 'drop' then
        if not present then
            return nil, 'same'
        end

        if #list == 1 then
            return nil, 'last'
        end

        for _, j in ipairs(list) do
            if j ~= job then
                out[#out + 1] = j
            end
        end

        return out, nil
    elseif op == 'focus' then
        if list[1] == job then
            return nil, 'same'
        end

        out[1] = job
        for _, j in ipairs(list) do
            if j ~= job then
                out[#out + 1] = j
            end
        end
    else -- add
        if present then
            return nil, 'same'
        end

        -- (2026-12-02, the user) at the most it keeps up with, nothing makes way: the player drops one first
        if #list >= MAX then
            return nil, 'full'
        end

        out = { unpack(list) }
        out[#out + 1] = job
        return out, nil
    end

    if #out > MAX then
        return nil, 'full'
    end

    return out, nil
end

-- ---- what it plays: wraps bots_jobs.lua (D1: the job plan drives job choices) -----------------------------------
local function regear(bot)
    local okG, GR = pcall(require, 'modules/custom/lua/bots_gear')
    if okG and type(GR) == 'table' and type(GR.check) == 'function' then
        pcall(GR.check, bot, true)
    end
end

local function diary(bot, text)
    if xi.bots and type(xi.bots.diary) == 'function' then
        pcall(xi.bots.diary, bot, text, false)
    end
end

-- its sub job to level: a favorite when one fits (bots_jobs.lua reads [Bot]Sub)
local function preferSub(bot, list)
    local cur = var(bot, '[Bot]Sub')
    for _, j in ipairs(list) do
        if j == cur then
            return
        end
    end

    for i, j in ipairs(list) do
        if i > 1 and fits(list[1], j) and levelOf(bot, j) > 0 then
            setVar(bot, '[Bot]Sub', j)
            L.log('favorites', string.format('%s will level %s as its sub job (a favorite)', bot:getName(), NAMES[j]))
            return
        end
    end
end

local function changeTo(bot, main, sub)
    -- (review) as bot_job_request.lua does: changesJob does not set the sub job level, changeJob does (from the current
    -- sub). So: no sub, the main, the sub, the main once more.
    pcall(function()
        bot:changesJob(0)
        bot:changeJob(main)
        if sub and sub ~= 0 and sub ~= main then
            bot:changesJob(sub)
            bot:changeJob(main)
        end
    end)

    regear(bot)
end

-- a session on another favorite: start one, or end it. True while it is on one (its own plans wait meanwhile).
function fav.rotate(bot)
    local list = fav.get(bot)
    local focus = list[1]
    if not focus or var(bot, '[Bot]Main') ~= 0 then
        return false -- (none, or it is levelling its sub job: bots_jobs.lua's own plan)
    end

    -- a focus a friend chose: played from its next town visit (once; after that its own plans decide again)
    if var(bot, '[BotFav]Go') == 1 and var(bot, '[BotFav]Rot') == 0 then
        local INV = xi.botsInventory
        local okT, town = pcall(function()
            return type(INV) == 'table' and type(INV.inTown) == 'function' and INV.inTown(bot)
        end)
        if okT and town then
            setVar(bot, '[BotFav]Go', 0)
            if bot:getMainJob() ~= focus then
                local okS, sub = pcall(function()
                    return bot:getSubJob()
                end)
                changeTo(bot, focus, (okS and sub ~= focus) and sub or 0)
                L.log('favorites', string.format('%s changes to %s, the focus a friend chose', bot:getName(), NAMES[focus]))
                diary(bot, string.format('changed to %s, the job a friend asked it to focus on', NAMES[focus]))
                return true
            end
        end
    end

    local on = var(bot, '[BotFav]Rot')
    if on ~= 0 then
        local done = levelOf(bot, on) >= levelOf(bot, focus) - R.ROTATE_UNTIL or os.time() - var(bot, '[BotFav]RotAt') >= R.ROTATE_FOR
        if bot:getMainJob() ~= on then
            setVar(bot, '[BotFav]Rot', 0) -- (a player or a quest changed it meanwhile: the session is over)
            return false
        end

        if not done then
            return true
        end

        -- (2026-12-03) an advanced favorite levelled up to its focus may become its new main job: it stays on it
        if
            levelOf(bot, on) >= levelOf(bot, focus) - R.ROTATE_UNTIL and
            ADVANCED[NAMES[on] or ''] and
            var(bot, '[BotFav]Set') ~= 1 and
            math.random() < R.ADOPT_CAUGHT_UP
        then
            local out = { on }
            for _, j in ipairs(list) do
                if j ~= on then
                    out[#out + 1] = j
                end
            end

            write(bot, out)
            setVar(bot, '[BotFav]Rot', 0)
            setVar(bot, '[BotFav]RotAt', os.time())
            L.log('favorites', string.format('%s makes %s its focus (caught up with %s): %s', bot:getName(), NAMES[on], NAMES[focus], fav.text(out)))
            diary(bot, string.format('decided %s is its main job now', NAMES[on]))
            return false
        end

        -- (its sub job from before the session; with none, the job it just played: never WHM/WHM)
        local backSub = var(bot, '[BotFav]RotSub')
        changeTo(bot, focus, (backSub ~= 0 and backSub ~= focus) and backSub or on)
        setVar(bot, '[BotFav]Rot', 0)
        L.log('favorites', string.format('%s goes back to its focus %s after a stretch on %s', bot:getName(), NAMES[focus], NAMES[on]))
        diary(bot, string.format('went back to %s after playing %s for a while', NAMES[focus], NAMES[on]))
        return false
    end

    if
        bot:getMainJob() ~= focus or
        os.time() - var(bot, '[BotFav]RotAt') < R.ROTATE_GAP
    then
        return false
    end

    -- the favorite furthest behind its focus, if far enough behind
    local pickJob, gap = nil, R.ROTATE_BEHIND - 1
    for i, j in ipairs(list) do
        local behind = levelOf(bot, focus) - levelOf(bot, j)
        if i > 1 and levelOf(bot, j) > 0 and behind > gap then
            pickJob, gap = j, behind
        end
    end

    if not pickJob then
        return false
    end

    local okS, sub = pcall(function()
        return bot:getSubJob()
    end)

    setVar(bot, '[BotFav]RotSub', okS and sub or 0)
    setVar(bot, '[BotFav]Rot', pickJob)
    setVar(bot, '[BotFav]RotAt', os.time())
    local newSub = focus -- (its focus as the sub, unless it had another one; 0 = none)
    if okS and sub ~= 0 and sub ~= pickJob then
        newSub = sub
    end

    changeTo(bot, pickJob, newSub)
    L.log('favorites', string.format('%s plays its favorite %s for a while (%d levels behind %s)', bot:getName(), NAMES[pickJob], gap, NAMES[focus]))
    diary(bot, string.format('switched to %s for a while, one of its favorite jobs', NAMES[pickJob]))
    return true
end

-- (2026-12-02 head-start test: 116 of 183 bots had their favorites picked a moment before the head start raised their
-- levels, through the tidy that runs before it) after upstream's head start gives a bot its history, a list it picked by
-- itself (never a friend's) is picked again from its new levels
do
    local okGr, growth = pcall(require, 'modules/custom/lua/bots_growth')
    if okGr and type(growth) == 'table' and type(growth.headStart) == 'function' then
        L.extend(growth, 'headStart', 'favorites', function(headStart, bot, ...)
            local r = { headStart(bot, ...) }
            pcall(function()
                if r[1] and L.mode('favorites') ~= 'off' and var(bot, '[BotFav]Set') ~= 1 and var(bot, '[BotFav]n') > 0 then
                    local before = fav.text(read(bot))
                    local list = fav.seed(bot)
                    write(bot, list, false)
                    setVar(bot, '[BotFav]RotAt', os.time())
                    L.log('favorites', string.format('%s: favorites %s after its head start (was %s)', bot:getName(), fav.text(list), before))
                end
            end)

            return unpack(r)
        end)
    end
end

local okJ, jobs = pcall(require, 'modules/custom/lua/bots_jobs')
if
    okJ and
    type(jobs) == 'table' and
    type(jobs.next) == 'function' and
    not jobs._favWrapped
then
    jobs._favWrapped = true
    L.extend(jobs, 'next', 'favorites', function(nextPlan, bot, ...)
        if L.mode('favorites') == 'on' and not held(bot) then
            local okR, busy = pcall(function()
                preferSub(bot, fav.get(bot))
                return fav.rotate(bot)
            end)

            if okR and busy then
                return nil -- (on a favorite session: its other job plans wait)
            end
        end

        return nextPlan(bot, ...)
    end)

    -- a new advanced job: no random switch; it joins the favorites if it fits them and there is room
    if type(jobs.unlockAdvanced) == 'function' then
        local unlock = jobs.unlockAdvanced
        jobs.unlockAdvanced = function(bot, style, ...)
            if L.mode('favorites') ~= 'on' then
                return unlock(bot, style, ...)
            end

            -- (2026-12-03) upstream's unlock (bots_jobs.lua J.unlockAdvanced) with the job weighted by the era's play
            -- (R.ADV_WEIGHT) instead of uniform, and no random switch of its own (adoption is decided below)
            local realMain = bot:getMainJob()
            pcall(function()
                realMain = type(jobs.realMain) == 'function' and jobs.realMain(bot) or realMain
            end)
            local options, total = {}, 0
            for i, n in ipairs(NAMES) do
                local w = R.ADV_WEIGHT[n] or (i > 18 and jobOpen(i) and R.OPT_WEIGHT[n]) or 0
                local okH, has = pcall(function()
                    return bot:hasJob(i)
                end)
                local toau = n == 'BLU' or n == 'COR' or n == 'PUP'
                if w > 0 and not (okH and has) and (not toau or bot:getJobLevel(realMain) >= 30) then
                    options[#options + 1] = { i, w }
                    total = total + w
                end
            end

            bot:setCharVar('[Bot]JobQuestAt', os.time())
            if #options == 0 then
                return nil
            end

            local roll, job = math.random() * total, options[#options][1]
            for _, o in ipairs(options) do
                roll = roll - o[2]
                if roll <= 0 then
                    job = o[1]
                    break
                end
            end

            local name = NAMES[job]
            pcall(function()
                bot:unlockJob(job)
            end)
            if type(jobs.unlockGift) == 'function' then
                pcall(jobs.unlockGift, bot, job) -- (a Geomancer's Matre Bell)
            end

            print(string.format('[bots] %s unlocked %s', bot:getName(), name))
            if type(BotChat) == 'function' and math.random() < 0.6 then
                local said = { 'got ' .. name .. '!', name .. ' unlocked, so happy', 'finally ' .. name }
                pcall(BotChat, bot:getID(), 0, said[math.random(1, #said)])
            end

            -- adopt it: its new main job, started from level 1 (its old focus stays a favorite, its gear kept)
            local adventurous = style == 'hunter' or style == 'allround'
            -- (2026-12-03 review) never with 8 favorites already: adopting would drop one (and make its gear sellable)
            if
                var(bot, '[BotFav]Set') ~= 1 and
                var(bot, '[Bot]Main') == 0 and
                not held(bot) and
                #fav.get(bot) < MAX and
                math.random() < (adventurous and R.ADOPT_ADVENTUROUS or R.ADOPT_OTHER)
            then
                local out = { job }
                for _, j in ipairs(fav.get(bot)) do
                    if j ~= job and #out < MAX then
                        out[#out + 1] = j
                    end
                end

                write(bot, out)
                setVar(bot, '[BotFav]Rot', 0)
                setVar(bot, '[BotFav]RotAt', os.time())
                local okS, sub = pcall(function()
                    return bot:getSubJob()
                end)
                changeTo(bot, job, (okS and sub ~= job) and sub or 0)
                L.log('favorites', string.format('%s takes up %s as its new main job: %s', bot:getName(), name, fav.text(out)))
                diary(bot, string.format('started over as a %s', name))
                return name
            end

            if var(bot, '[BotFav]Set') ~= 1 then
                local list = fav.get(bot)
                if #list < fav.size(bot) and list[1] and fits(list[1], job) then
                    list[#list + 1] = job
                    write(bot, list)
                    L.log('favorites', string.format('%s: its new job %s joins its favorites', bot:getName(), name))
                end
            end

            return name
        end
    end
else
    L.log('favorites', 'bots_jobs.lua not found or changed: favorites do not choose its jobs')
end

L.log('favorites', string.format('installed (mode %s)', L.mode('favorites')))
return fav
