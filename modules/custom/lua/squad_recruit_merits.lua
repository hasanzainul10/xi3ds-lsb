-----------------------------------
-- Recruits, merits (plan: claude/PLAN-recruits-and-bot-alliance-2026-12-10.md, build order step 5).
-- A recruit is a real character, so it earns limit points and merit points as a player does, and its merits are its
-- own (they start at zero). It has no game window of its own, so its owner spends its points for it:
--
--   !recruit merits <Name>                    its merit points and where they are spent
--   !recruit merits <Name> <group>            one group: hp, attributes, combat, magic, others, job1, job2
--   !recruit merit <Name> <merit> [n]         raise a merit (n times, at most 15 in one go)
--   !recruit merit <Name> <merit> down [n]    lower it (the points are not given back, as with the game's own menu)
--   (a last word "panel" also answers with the Squads menu's lines, squadpanel:recm|... recmi|... recmend|...)
--
-- The server's own checks decide every raise (merit points, the merit's maximum, its group's limit): this file only
-- asks player:raiseMerit (lua_base_entity.cpp, 2026-12-07, the same call !merits uses). The recruit must be in the
-- world (called) and not in a fight.
--
-- Exp or limit points (decided 2026-12-10): a recruit follows its owner's switch. While the owner is level 75 or more
-- on its job (so it can use the switch), the recruit is put on the owner's choice at each pass. Needs BotMeritMode
-- (bots.cpp, the recruits rebuild batch); without it a recruit earns limit points once its exp is full, as any player.
-- (2026-12-15) While the owner is below 75, a recruit whose own job is 75 or more is put on limit points.
--
-- The launcher and the app (the game may be closed, the recruit away):
--   * the SHEET: squad_recruit_merits_sheet.txt, written here whenever something changed. What they show.
--       R|<bot id>|<owner id>|<name>|<JOB>|<level>|<merit points>|<the most>|<limit points or -1>|<mode 0/1/-1>|<last wish>|<time>
--       M|<bot id>|<merit id>|<group>|<NAME>|<upgrades>|<maximum>|<cost of the next>
--       D|<wish id>|<bot id>|<merit id>|<result>|<upgrades after>|<time>          (the last results)
--       E|<how many lines before this one>
--   * the WISHES: squad_recruit_merits_wishes.txt, which only THEY write (they add lines, never change one):
--       <wish id>|<bot id>|<owner id>|<merit id>|<+n or -n>
--     A wish is carried out here the next time the recruit is in the world, in the order of the ids, with the same
--     checks as the command. Wish ids only grow (the launcher uses the time in milliseconds).
-- Both files belong to this world only and are not in git.
--
-- Wiring: one init.txt line after custom/lua/squad_recruits.lua; squad_recruits.lua calls xi.recruits.merits.pass (for
-- each recruit that is in the world) and xi.recruits.merits.command (!recruit merits | merit). Lua only.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = {} -- (a plain table: this file overrides nothing, and a Module:new with no overrides logs "No overrides declared" as an error at every server start)

xi = xi or {}
xi.recruits = xi.recruits or {}
local R = xi.recruits
R.merits = R.merits or {}
local M = R.merits

M.SHEET_PATH  = M.SHEET_PATH or 'modules/custom/lua/squad_recruit_merits_sheet.txt'
M.WISHES_PATH = M.WISHES_PATH or 'modules/custom/lua/squad_recruit_merits_wishes.txt'
M.MAX_STEP    = 15  -- upgrades one command or wish may ask for
M.KEEP_DONE   = 40  -- results kept in the sheet
M.READ_EVERY  = 30  -- seconds between two readings of a recruit's merits for the sheet
M.GROUPS      = { 'hp', 'attributes', 'combat', 'magic', 'others', 'job1', 'job2' }
M.GROUP_NAMES = { hp = 'HP and MP', attributes = 'Attributes', combat = 'Combat skills', magic = 'Magic skills',
    others = 'Others', job1 = 'Job, group 1', job2 = 'Job, group 2' }

-- sheets[botId] = { owner, name, job, level, points, most, limit, mode, last, at, merits = { { id, cat, name, count, max, next } } }
local sheets, done, loaded, readAt = {}, {}, false, {}
local wishSize, wishes = -1, {}

local function tell(player, text)
    if type(R.tell) == 'function' then
        R.tell(player, text)
    else
        pcall(player.printToPlayer, player, '[Recruit] ' .. text)
    end
end

local function pretty(name)
    return (string.gsub(string.lower(tostring(name)), '_', ' '))
end

-----------------------------------
-- the merits this world has, by id (xi.merit), and the groups a job sees
-----------------------------------
local catalog = nil
local function merits()
    if catalog == nil then
        catalog = {}
        for name, id in pairs(type(xi.merit) == 'table' and xi.merit or {}) do
            if type(id) == 'number' and type(name) == 'string' then
                catalog[#catalog + 1] = { id = id, name = name, cat = math.floor(id / 64) }
            end
        end

        table.sort(catalog, function(a, b)
            return a.id < b.id
        end)
    end

    return catalog
end

-- merit ids are grouped in 64s: 1 HP/MP, 2 attributes, 3 combat skills, 4 magic skills, 5 others, then one group per
-- job (Warrior 6 ... Scholar 25; Geomancer 27, Rune Fencer 28), and from 32 on each job's second group (33 past Scholar)
M.groupOf = function(cat, job)
    if cat >= 1 and cat <= 5 then
        return M.GROUPS[cat]
    end

    job = tonumber(job) or 0
    if job >= 1 then
        if cat == (job <= 20 and 5 + job or 6 + job) then
            return 'job1'
        elseif cat == (job <= 20 and 31 + job or 32 + job) then
            return 'job2'
        end
    end

    return nil
end

-- the merit a word names: its id, an exact name, a name with _SKILL / _MAGIC_SKILL, or the only name that holds it
M.find = function(word)
    local id = tonumber(word)
    word = string.upper((string.gsub(tostring(word or ''), '[%s%-]+', '_')))
    if word == '' then
        return nil
    end

    local alias = { HP = 'MAX_HP', MP = 'MAX_MP' }
    word = alias[word] or word
    local hits = {}
    for _, it in ipairs(merits()) do
        if it.id == id or it.name == word or it.name == word .. '_SKILL' or it.name == word .. '_MAGIC_SKILL' then
            return it
        elseif string.find(it.name, word, 1, true) then
            hits[#hits + 1] = it
        end
    end

    if #hits == 1 then
        return hits[1]
    end

    return nil, hits
end

-----------------------------------
-- a recruit's sheet, read from its character
-----------------------------------
local function mostPoints(bot)
    local base = 30
    pcall(function()
        base = tonumber(xi.settings.map.MAX_MERIT_POINTS) or base
    end)

    local ok, extra = pcall(bot.getMerit, bot, xi.merit.MAX_MERIT)
    return base + ((ok and tonumber(extra)) or 0)
end

local function read(id, bot, e)
    local job = bot:getMainJob()
    local s = { owner = e.owner, name = e.name, job = job, level = bot:getMainLvl(), points = tonumber(bot:getMeritCount()) or 0,
        most = mostPoints(bot), limit = -1, mode = -1, merits = {},
        jobName = type(R.jobName) == 'function' and R.jobName(job) or tostring(job) }
    if type(BotLimitPoints) == 'function' then
        s.limit = tonumber(BotLimitPoints(id)) or -1
    end

    if type(BotMeritMode) == 'function' then
        s.mode = BotMeritMode(id) and 1 or 0
    end

    for _, it in ipairs(merits()) do
        local ok, u = pcall(bot.getMeritUpgrade, bot, it.id)
        if ok and type(u) == 'table' then
            local count = tonumber(u.count) or 0
            -- its common groups, its job's two groups, and whatever it has bought on another job
            if count > 0 or M.groupOf(it.cat, job) ~= nil then
                s.merits[#s.merits + 1] = { id = it.id, cat = it.cat, name = it.name, count = count,
                    max = tonumber(u.max) or 0, next = tonumber(u.next) or 0 }
            end
        end
    end

    return s
end

-- its lines without the time: the R line, then its M lines
local function sheetText(id, s)
    local out = { string.format('R|%d|%d|%s|%s|%d|%d|%d|%d|%d|%.0f', id, s.owner, s.name, s.jobName, s.level, s.points, s.most,
        s.limit, s.mode, s.last or 0) }
    for _, it in ipairs(s.merits) do
        out[#out + 1] = string.format('M|%d|%d|%d|%s|%d|%d|%d', id, it.id, it.cat, it.name, it.count, it.max, it.next)
    end

    return out
end

-----------------------------------
-- the two files
-----------------------------------
local function split(line)
    local parts = {}
    for part in string.gmatch(line .. '|', '([^|]*)|') do
        parts[#parts + 1] = part
    end

    return parts
end

-- our own sheet, so that a recruit that is away keeps its lines (and its last wish) over a restart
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
        local id = tonumber(p[2])
        if p[1] == 'R' and id and #p >= 12 then
            sheets[id] = { owner = tonumber(p[3]) or 0, name = p[4], jobName = p[5], level = tonumber(p[6]) or 0,
                points = tonumber(p[7]) or 0, most = tonumber(p[8]) or 0, limit = tonumber(p[9]) or -1,
                mode = tonumber(p[10]) or -1, last = tonumber(p[11]) or 0, at = tonumber(p[12]) or 0, merits = {} }
        elseif p[1] == 'M' and id and sheets[id] and #p >= 8 then
            local ms = sheets[id].merits
            ms[#ms + 1] = { id = tonumber(p[3]) or 0, cat = tonumber(p[4]) or 0, name = p[5], count = tonumber(p[6]) or 0,
                max = tonumber(p[7]) or 0, next = tonumber(p[8]) or 0 }
        elseif p[1] == 'D' and #p >= 7 then
            done[#done + 1] = line
        end
    end
end

local function save()
    local ids = {}
    for id in pairs(sheets) do
        ids[#ids + 1] = id
    end

    table.sort(ids)
    local lines = {}
    for _, id in ipairs(ids) do
        local s = sheets[id]
        local block = sheetText(id, s)
        block[1] = block[1] .. '|' .. string.format('%d', s.at or 0) -- (the time is the last field of the R line)
        for _, line in ipairs(block) do
            lines[#lines + 1] = line
        end
    end

    while #done > M.KEEP_DONE do
        table.remove(done, 1)
    end

    for _, line in ipairs(done) do
        lines[#lines + 1] = line
    end

    lines[#lines + 1] = 'E|' .. #lines
    local f = io.open(M.SHEET_PATH, 'w')
    if not f then
        return false
    end

    f:write(table.concat(lines, '\n') .. '\n')
    f:close()
    return true
end

-- the wishes file is read again only when it grew or shrank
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
        for line in string.gmatch(text, '[^\r\n]+') do
            local p = split(line)
            local w = { id = tonumber(p[1]), bot = tonumber(p[2]), owner = tonumber(p[3]), merit = tonumber(p[4]), delta = tonumber(p[5]) }
            if #p >= 5 and w.id and w.bot and w.owner and w.merit and w.delta and w.delta ~= 0 and w.delta == math.floor(w.delta) then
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

-----------------------------------
-- spending
-----------------------------------
-- -> how many upgrades were made (0-n), the upgrade count afterwards, and why it stopped (nil = all were made)
M.spend = function(bot, meritId, n, lower)
    local okU, before = pcall(bot.getMeritUpgrade, bot, meritId)
    if not okU or type(before) ~= 'table' then
        return 0, 0, 'nomerit'
    end

    if type(bot.raiseMerit) ~= 'function' then
        return 0, tonumber(before.count) or 0, 'nobuild'
    end

    local okE, engaged = pcall(bot.isEngaged, bot)
    if okE and engaged then
        return 0, tonumber(before.count) or 0, 'fight'
    end

    -- (its merits are not its own now: a change would be saved with every merit at its maximum, or be undone)
    local okI, id = pcall(bot.getID, bot)
    if M.fullMerits() then
        return 0, tonumber(before.count) or 0, 'full'
    elseif okI and M.setting(id) then
        return 0, tonumber(before.count) or 0, 'setting'
    end

    local made, count = 0, tonumber(before.count) or 0
    for _ = 1, math.max(1, math.min(tonumber(n) or 1, M.MAX_STEP)) do
        local ok, now = pcall(bot.raiseMerit, bot, meritId, lower and true or nil)
        now = ok and tonumber(now) or nil
        if now == nil or now < 0 or now == count then
            break -- (the server said no: no points, at its maximum or zero, or its group is full)
        end

        made, count = made + 1, now
    end

    local why = nil
    if made < math.max(1, math.min(tonumber(n) or 1, M.MAX_STEP)) then
        why = lower and 'floor' or 'refused'
    end

    return made, count, why
end

-----------------------------------
-- the merits in the record (2026-12-10, the owner: "merits shouldn't change based on the world, those should be
-- attached to the recruit")
-----------------------------------
-- An enlisted squad mate's merits are kept on its OWNER, in variables named for the mate, so they are part of the
-- record: the passport carries a mate's variables to another world and back (launcher_passport.py MATE_VAR), and a
-- squad backup holds them.
--   SQUAD_RMS_<mate id> = 1                       there is a record
--   SQUAD_RMP_<mate id> = merit points not spent
--   SQUAD_RM_<mate id>_<merit id> = upgrades of that merit
-- In each world the mate's character is brought to the record when it logs in. After that, what changes on the
-- character (a point earned, a merit raised or lowered) is ADDED to the record. Added, not copied: a world whose
-- merit limits are lower cannot hold everything, and what it cannot hold stays in the record.
-- Not in the record: limit points (the exp toward the next merit point; the server has no call that sets them), and
-- a recruited bot player's merits (it is a character of one world).
M.IN_VAR     = '[RM]in' -- a recruit's local variable: 1 = it was brought to the record since it logged in
M.CARRY_EVERY = 30      -- seconds between two full looks at a character whose merit points did not change
-- (2026-12-22, Discord Kluze: FFXI-4001 at every log in) Each raise or lower saves the whole merit table (about 300
-- queries, some 25 ms). Done in one go, a mate far from its record held the map server up until its watchdog ended it.
-- So it is done a little at a time: all mates together get this much of one second.
M.WORK_VAR   = '[RM]at'   -- a recruit's local variable: 1 = bringing it to the record began since it logged in
M.FULL_VAR   = '[RM]full' -- ... 1 = it was in the world with Full merits on since it logged in (its merits are not its own)
M.MATCH_MAX  = 15         -- raises and lowers in one second, at most
M.MATCH_S    = 0.15       -- seconds of work in one second, at most (the one that passes it is finished)

local matching = {} -- [bot id] = what is left to do until its character is as the record says (begin, bring)
local base, lookedAt = {}, {} -- [bot id] = its character when the record was last brought in line: { points, m = { [merit id] = n } }

-- the launcher's "Full merits" (map.FULL_MERITS)
M.fullMerits = function()
    local ok, v = pcall(function() return xi.settings.map.FULL_MERITS end)
    return ok and (v == true or (tonumber(v) or 0) ~= 0)
end

local function snapshot(bot)
    local snap = { points = tonumber(bot:getMeritCount()) or 0, m = {} }
    for _, it in ipairs(merits()) do
        local ok, u = pcall(bot.getMeritUpgrade, bot, it.id)
        if ok and type(u) == 'table' and (tonumber(u.count) or 0) > 0 then
            snap.m[it.id] = tonumber(u.count)
        end
    end

    return snap
end

-- the record: { points, m } | nil (there is none yet) | false (it could not be read: nothing is concluded)
local function recordOf(owner, mate)
    local okS, has = pcall(owner.getCharVar, owner, 'SQUAD_RMS_' .. mate)
    if not okS then
        return false
    end

    if has ~= 1 then
        return nil
    end

    local okV, vars = pcall(owner.getCharVarsWithPrefix, owner, 'SQUAD_RM_' .. mate .. '_')
    if not okV or type(vars) ~= 'table' then
        return false
    end

    local rec = { points = tonumber(owner:getCharVar('SQUAD_RMP_' .. mate)) or 0, m = {} }
    for name, value in pairs(vars) do
        -- (the names are checked whole: a prefix search also finds mate 310 when asked for mate 31)
        local id, merit = string.match(tostring(name), '^SQUAD_RM_(%d+)_(%d+)$')
        if tonumber(id) == mate and (tonumber(value) or 0) > 0 then
            rec.m[tonumber(merit)] = tonumber(value)
        end
    end

    return rec
end

local function add(owner, name, delta)
    if delta ~= 0 then
        owner:setCharVar(name, math.max(0, (tonumber(owner:getCharVar(name)) or 0) + delta))
    end
end

-- its character brought to the record, a little at each pass: down first (that gives its groups room), then up. A merit
-- this world will not raise that far stays where the world allows; the record is not touched. What is left to do is kept
-- in matching[bot id]. True when it is done.
local budget = { t = nil, n = 0, s = 0 } -- what all mates together used of this second

local wishWait = {} -- [bot id] = a whole launcher or app wish is waiting for the next second

local function resetBudget(t)
    if budget.t ~= t then
        budget.t, budget.n, budget.s = t, 0, 0
    end
end

local function begin(bot, owner, mate, rec)
    local have, st = snapshot(bot).m, { owner = owner:getID(), mate = mate, points = math.max(0, math.min(250, rec.points)), todo = {} }
    for merit, n in pairs(have) do
        if n > (rec.m[merit] or 0) then
            st.todo[#st.todo + 1] = { merit = merit, count = n, want = rec.m[merit] or 0, lower = true }
        end
    end

    for merit, want in pairs(rec.m) do
        if want > (have[merit] or 0) then
            st.todo[#st.todo + 1] = { merit = merit, count = have[merit] or 0, want = want, lower = false }
        end
    end

    table.sort(st.todo, function(a, b)
        if a.lower ~= b.lower then
            return a.lower
        end

        return a.merit < b.merit
    end)
    st.at = 1
    pcall(bot.setMerits, bot, st.points)
    st.points = tonumber(bot:getMeritCount()) or st.points
    return st
end

-- a merit point it earned since the last pass goes to the record now (in a fight too: it may log out before the rest)
local function earned(bot, owner, st)
    local points = tonumber(bot:getMeritCount()) or st.points
    add(owner, 'SQUAD_RMP_' .. st.mate, points - st.points)
    st.points = points
end

local function bring(bot, owner, st, t)
    earned(bot, owner, st)
    resetBudget(t)

    local okH, hp, mp = pcall(function() return bot:getHP(), bot:getMP() end)
    local raised, changed = false, false
    while st.todo[st.at] ~= nil and budget.n < M.MATCH_MAX and budget.s < M.MATCH_S do
        local w, c0 = st.todo[st.at], os.clock()
        if not w.lower then
            pcall(bot.setMerits, bot, 250) -- (a raise costs merit points; what it really has is set below)
            raised = true
        end

        local ok, now = pcall(bot.raiseMerit, bot, w.merit, w.lower or nil)
        now = ok and tonumber(now) or nil
        if now == nil or now < 0 or (w.lower and now >= w.count) or (not w.lower and now <= w.count) then
            st.at = st.at + 1 -- (the server said no: its maximum, or its group is full. Not asked again.)
        else
            w.count, changed = now, true
            budget.n = budget.n + 1
            if w.count == w.want then
                st.at = st.at + 1
            end
        end

        budget.s = budget.s + math.max(0, os.clock() - c0)
    end

    if raised then
        pcall(bot.setMerits, bot, st.points)
    end

    if changed and okH then -- (a raise fills its HP and MP: over many passes that would be free healing)
        pcall(bot.setHP, bot, hp)
        pcall(bot.setMP, bot, mp)
    end

    return st.todo[st.at] == nil
end

-- still being brought to its record
M.setting = function(id)
    return matching[id] ~= nil
end

-- ... and not waiting for a fight to end: squad_recruits.lua looks again in a second
M.busy = function(id)
    return wishWait[id] == true or (matching[id] ~= nil and not matching[id].wait)
end

-- Full merits on: every merit is at its maximum in memory only, so neither its merits nor the record's are touched.
-- Only its merit points are kept in line. (It stays so until its next log in, when its merits are its own again.)
local function carryPoints(id, bot, owner, mate)
    local okL, seen = pcall(bot.getLocalVar, bot, M.FULL_VAR)
    if not okL then
        return
    end

    if seen ~= 1 or base[id] == nil or not base[id].full then
        local rec = recordOf(owner, mate)
        if rec == false then
            return
        end

        if rec ~= nil and type(bot.setMerits) == 'function' then
            pcall(bot.setMerits, bot, math.max(0, math.min(250, rec.points)))
        end

        base[id] = { points = tonumber(bot:getMeritCount()) or 0, m = {}, full = true, record = rec ~= nil }
        matching[id] = nil
        pcall(bot.setLocalVar, bot, M.FULL_VAR, 1)
        pcall(bot.setLocalVar, bot, M.IN_VAR, 0)
        return
    end

    local points = tonumber(bot:getMeritCount()) or base[id].points
    if base[id].record then
        add(owner, 'SQUAD_RMP_' .. mate, points - base[id].points)
    end

    base[id].points = points
end

-- each pass. True when its character was changed (its sheet is read again).
M.carry = function(id, bot, owner, e, t)
    local mate = tonumber(e.mate) or 0
    if mate == 0 or e.off == 1 or e.built ~= 1 or type(owner.getCharVarsWithPrefix) ~= 'function' or
        type(bot.getLocalVar) ~= 'function' then
        return false
    end

    t = t or os.time()
    local okL, inNow = pcall(bot.getLocalVar, bot, M.IN_VAR)
    if not okL then
        return false
    end

    local okF, full = pcall(bot.getLocalVar, bot, M.FULL_VAR)
    if M.fullMerits() or (okF and full == 1) then
        carryPoints(id, bot, owner, mate)
        return false
    end

    if inNow ~= 1 or base[id] == nil or base[id].full then
        local okE, engaged = pcall(bot.isEngaged, bot)
        local okD, hp = pcall(bot.getHP, bot)
        if (okE and engaged) or (okD and (tonumber(hp) or 1) <= 0) then
            local st = matching[id]
            local okW, begun = pcall(bot.getLocalVar, bot, M.WORK_VAR)
            if st ~= nil then
                st.wait = true
                if okW and begun == 1 and st.owner == owner:getID() and st.mate == mate then
                    earned(bot, owner, st)
                end
            end

            return false -- (a raise fills its HP and MP: never in a fight, nor while it is knocked out)
        end

        local rec = recordOf(owner, mate)
        if rec == false then
            return false
        end

        if rec ~= nil then
            if type(bot.setMerits) ~= 'function' or type(bot.raiseMerit) ~= 'function' then
                return false -- (this map server cannot set merits: the character and the record are both left alone)
            end

            local okW, begun = pcall(bot.getLocalVar, bot, M.WORK_VAR)
            local st = matching[id]
            if st == nil or not okW or begun ~= 1 or st.owner ~= owner:getID() or st.mate ~= mate then
                st = begin(bot, owner, mate, rec)
                matching[id] = st
                pcall(bot.setLocalVar, bot, M.WORK_VAR, 1)
            end

            st.wait = nil
            if not bring(bot, owner, st, t) then
                return false -- (the rest at the next passes; its merits are not recorded until it is done)
            end
        end

        matching[id] = nil

        base[id], lookedAt[id] = snapshot(bot), t
        if rec == nil then
            -- the first time: the record is what its character has
            owner:setCharVar('SQUAD_RMP_' .. mate, base[id].points)
            for merit, n in pairs(base[id].m) do
                owner:setCharVar(string.format('SQUAD_RM_%d_%d', mate, merit), n)
            end

            owner:setCharVar('SQUAD_RMS_' .. mate, 1)
        end

        pcall(bot.setLocalVar, bot, M.IN_VAR, 1)
        return rec ~= nil
    end

    -- what changed on its character since the last look is added to the record (every change moves its merit points)
    local was = base[id]
    if (tonumber(bot:getMeritCount()) or 0) == was.points and t - (lookedAt[id] or 0) < M.CARRY_EVERY then
        return false
    end

    local now = snapshot(bot)
    add(owner, 'SQUAD_RMP_' .. mate, now.points - was.points)
    for merit, n in pairs(now.m) do
        add(owner, string.format('SQUAD_RM_%d_%d', mate, merit), n - (was.m[merit] or 0))
    end

    for merit, n in pairs(was.m) do
        if now.m[merit] == nil then
            add(owner, string.format('SQUAD_RM_%d_%d', mate, merit), -n)
        end
    end

    base[id], lookedAt[id] = now, t
    return false
end

-- its sheet read again from its character. True when it is not what the file has.
local function refresh(id, bot, e, t)
    t = t or os.time()
    local old = sheets[id]
    local s = read(id, bot, e)
    -- (first seen: wishes made before now are not for this stay as a recruit; wish ids are times in milliseconds)
    s.last = old and old.last or t * 1000
    readAt[id] = t
    local text = table.concat(sheetText(id, s), '\n')
    if old == nil or old.text ~= text then
        s.text, s.at = text, t
        sheets[id] = s
        return true
    end

    return false
end

-- each pass, for a recruit that is in the world with its owner (squad_recruits.lua step). inParty: it is in the party.
M.pass = function(id, bot, owner, e, t, inParty)
    load()
    t = t or os.time()

    -- exp or limit points: the owner's choice, while the owner can make one
    if inParty and type(BotMeritMode) == 'function' and owner:getMainLvl() >= 75 then
        local want = BotMeritMode(owner:getID()) and true or false
        if (BotMeritMode(id) and true or false) ~= want then
            BotMeritMode(id, want)
        end
    elseif inParty and type(BotMeritMode) == 'function' then
        -- (2026-12-15, Discord Albe: "level 49 with 4 level 75 squad members, they do not gain limit points"; Hurami:
        -- fix it) an owner below 75 has no switch to follow. A mate whose own job is 75 or more plays at its owner's
        -- level (levelLimit, like Level Sync) and can't level any further, so it earns limit points, as a 75 under
        -- Level Sync does; the exp it would get is of no use to it. Back on the owner's choice once the owner is 75.
        local okL, own = pcall(function() return bot:getJobLevel(bot:getMainJob()) end)
        if okL and (tonumber(own) or 0) >= 75 and not BotMeritMode(id) then
            BotMeritMode(id, true)
        end
    end

    -- an enlisted mate's merits are its record's (M.carry): first its character to the record, then the wishes
    local okC, brought = pcall(M.carry, id, bot, owner, e, t)
    if not okC then
        print('[recruits] merits record: ' .. tostring(brought))
    elseif brought then
        readAt[id] = 0 -- (its sheet is read again below)
    end

    -- wishes from the launcher and the app, in the order they were made
    local dirty = false
    if sheets[id] == nil then
        dirty = refresh(id, bot, e, t)
    end

    resetBudget(t)
    wishWait[id] = nil
    local last, wished = sheets[id].last or 0, false
    for _, w in ipairs(readWishes()) do
        if w.bot == id and w.id > last then
            local result, count = 'notyours', 0
            if w.owner == e.owner then
                -- A wish has one result and one receipt. Leave it pending until it can run in full.
                local steps = math.min(M.MAX_STEP, math.abs(w.delta))
                if budget.n + steps > M.MATCH_MAX or budget.s >= M.MATCH_S then
                    wishWait[id] = true
                    break
                end

                local started = os.clock()
                local made, now, why = M.spend(bot, w.merit, steps, w.delta < 0)
                budget.s = budget.s + math.max(0, os.clock() - started)
                budget.n = budget.n + math.max(1, made)
                if why == 'fight' or why == 'setting' then
                    break -- (it waits for the fight to end, or for its merits to be as its record says; nothing is marked)
                elseif why == 'full' then
                    why = 'refused' -- (the launcher and the app know this word)
                end

                count = now
                result = (made == math.abs(w.delta) and 'ok') or (made > 0 and 'part') or (why or 'refused')
            end

            last, wished = w.id, true
            done[#done + 1] = string.format('D|%.0f|%d|%d|%s|%d|%d', w.id, id, w.merit, result, count, t)
        end
    end

    if wished then
        sheets[id].last = last
        sheets[id].text = nil -- (written again below, with what the wishes changed)
    end

    -- A job change replaces both job groups. Publish the current rows on
    -- this pass, keeping the usual interval for unchanged recruits.
    local sheet = sheets[id]
    if
        wished or
        t - (readAt[id] or 0) >= M.READ_EVERY or
        sheet.job ~= bot:getMainJob() or
        sheet.level ~= bot:getMainLvl()
    then
        if refresh(id, bot, e, t) then
            dirty = true
        end
    end

    if dirty then
        save()
    end

    return dirty
end

-- released for good: its lines go
M.forget = function(id)
    load()
    readAt[id] = nil
    base[id], lookedAt[id], matching[id], wishWait[id] = nil, nil, nil, nil
    if sheets[id] ~= nil then
        sheets[id] = nil
        save()
    end
end

-----------------------------------
-- the commands
-----------------------------------
local function online(player, id, e)
    local bot = GetPlayerByID(id)
    if not bot then
        tell(player, string.format('%s is away: its merits can be set while it is with you (!recruit call %s).', e.name, e.name))
        return nil
    end

    return bot
end

local function summary(player, id, e, bot)
    local s = read(id, bot, e)
    local groups, spent = {}, 0
    for _, it in ipairs(s.merits) do
        if it.count > 0 then
            local g = M.groupOf(it.cat, s.job) or 'other jobs'
            groups[g] = (groups[g] or 0) + it.count
            spent = spent + it.count
        end
    end

    tell(player, string.format('%s: %d merit point%s (the most it can hold: %d)%s%s', e.name, s.points, s.points == 1 and '' or 's', s.most,
        s.limit >= 0 and string.format(', %d of 10000 limit points', s.limit) or '',
        s.mode == 1 and ', earning limit points' or (s.mode == 0 and s.level >= 75 and ', earning exp' or '')))
    if s.level < 75 then
        tell(player, string.format('It earns limit points from level 75 (it is %d).', s.level))
    end

    if spent == 0 then
        tell(player, 'No merits bought yet.')
    else
        local parts = {}
        for _, g in ipairs({ 'hp', 'attributes', 'combat', 'magic', 'others', 'job1', 'job2', 'other jobs' }) do
            if groups[g] then
                parts[#parts + 1] = string.format('%s %d', M.GROUP_NAMES[g] or g, groups[g])
            end
        end

        tell(player, 'Upgrades bought: ' .. table.concat(parts, ', ') .. '.')
    end

    tell(player, string.format('!recruit merits %s <hp|attributes|combat|magic|others|job1|job2>   !recruit merit %s <merit> [n]   ... <merit> down [n]', e.name, e.name))
end

local function group(player, e, bot, id, word)
    local s = read(id, bot, e)
    local shown = 0
    tell(player, string.format('%s, %s (%d merit point%s):', e.name, M.GROUP_NAMES[word], s.points, s.points == 1 and '' or 's'))
    for _, it in ipairs(s.merits) do
        if M.groupOf(it.cat, s.job) == word then
            shown = shown + 1
            tell(player, string.format('  %s %d/%d%s', pretty(it.name), it.count, it.max,
                it.count < it.max and string.format(' (next: %d)', it.next) or ''))
        end
    end

    if shown == 0 then
        tell(player, '  (none in this world for its job)')
    end
end

local REASONS = {
    nomerit = 'this world has no such merit',
    nobuild = 'this map server cannot raise merits from a command (it needs a rebuild)',
    fight   = 'it is in a fight',
    setting = 'its merits are still being set from its record, try again in a few minutes',
    full    = 'Full merits is on, so every merit is at its maximum already',
    refused = 'not enough merit points, the merit is at its maximum, or its group is full',
    floor   = 'it has no upgrade left to lower',
}

-- the Squads menu's lines for one recruit
M.panel = function(player, id, e, bot)
    if not bot then
        player:printToPlayer(string.format('squadpanel:recm|%d|%s|0|0|-1|-1|-|0|0', id, e.name))
        player:printToPlayer(string.format('squadpanel:recmend|%d|0', id))
        return
    end

    local s = read(id, bot, e)
    player:printToPlayer(string.format('squadpanel:recm|%d|%s|%d|%d|%d|%d|%s|%d|1', id, e.name, s.points, s.most, s.limit, s.mode,
        type(R.jobName) == 'function' and R.jobName(s.job) or tostring(s.job), s.level))
    local n = 0
    for _, it in ipairs(s.merits) do
        local g = M.groupOf(it.cat, s.job)
        if g ~= nil then
            n = n + 1
            player:printToPlayer(string.format('squadpanel:recmi|%d|%d|%s|%s|%d|%d|%d', id, it.id, g, it.name, it.count, it.max, it.next))
        end
    end

    player:printToPlayer(string.format('squadpanel:recmend|%d|%d', id, n))
end

-- !recruit merits <Name> [group] | !recruit merit <Name> <merit> [down] [n]   (words: after the action)
M.command = function(player, action, words)
    load()
    local panel = false
    local args = {}
    for _, w in ipairs(words or {}) do
        if w ~= nil and tostring(w) ~= '' then
            if string.lower(tostring(w)) == 'panel' then
                panel = true
            else
                args[#args + 1] = tostring(w)
            end
        end
    end

    local id, e
    if type(R.find) == 'function' and args[1] ~= nil then
        id, e = R.find(player, args[1])
    end

    if not id then
        tell(player, args[1] == nil and 'Usage: !recruit merits <Name>   !recruit merit <Name> <merit> [n]   !recruit merit <Name> <merit> down [n]'
            or string.format((type(R.plansOn) == 'function' and R.plansOn(player)) and 'You have no recruited squadmate called %s.' or 'You have no recruit called %s.', args[1]))
        return false
    end

    local bot
    if panel then
        bot = GetPlayerByID(id) -- (the menu shows "away" itself: no chat line)
    else
        bot = online(player, id, e)
    end

    local changed = false
    if bot and action == 'merit' then
        local it, hits = M.find(args[2])
        local lower = string.lower(args[3] or '') == 'down'
        local n = tonumber(lower and args[4] or args[3]) or 1
        if it == nil then
            if hits and #hits > 1 then
                local names = {}
                for i = 1, math.min(#hits, 8) do
                    names[#names + 1] = pretty(hits[i].name)
                end

                tell(player, string.format('Which merit? %s%s', table.concat(names, ', '), #hits > 8 and ' ...' or ''))
            else
                tell(player, string.format('No merit called %s. !recruit merits %s <group> lists them.', tostring(args[2] or '?'), e.name))
            end
        else
            local made, count, why = M.spend(bot, it.id, n, lower)
            if made > 0 then
                changed = true
                local left = tonumber(bot:getMeritCount()) or 0
                tell(player, string.format('%s: %s is now %d%s. %d merit point%s left.', e.name, pretty(it.name), count,
                    lower and ' (lowered; the points are not given back)' or '', left, left == 1 and '' or 's'))
            end

            if why ~= nil then
                tell(player, string.format('%s: %s %s: %s.', e.name, pretty(it.name),
                    made > 0 and 'stopped there' or (lower and 'was not lowered' or 'was not raised'), REASONS[why] or why))
            end
        end
    elseif bot and not panel then
        local word = string.lower(args[2] or '')
        if M.GROUP_NAMES[word] then
            group(player, e, bot, id, word)
        else
            summary(player, id, e, bot)
        end
    end

    if bot and changed and refresh(id, bot, e, os.time()) then
        save()
    end

    if panel then
        M.panel(player, id, e, bot)
    end

    return changed
end

return m
