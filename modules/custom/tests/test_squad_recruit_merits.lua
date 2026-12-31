-- A squad mate's merits brought to its record (squad_recruit_merits.lua M.carry) without holding the map server up.
-- Every raise or lower saves the whole merit table, so hundreds of them in one tick froze the server until its watchdog
-- ended it (FFXI-4001). This is a stand-in for the server: the rules of merit.cpp (RaiseMerit, LowerMerit, the log in with
-- map.FULL_MERITS and map.MERIT_CAPS_EXPANDED, SaveMeritPoints), the real merit data, and a clock that counts what each
-- save costs. No server, no database.
--   luajit test_squad_recruit_merits.lua <server>/modules/custom/lua <server>/data/merits.yaml <server>/modules/era/data/merits.yaml
-- With SIM_REPORT = true (a global) it only plays the two reported cases and returns what happened.
local LUA, BASE_YAML, ERA_YAML = arg[1], arg[2], arg[3]
assert(LUA and BASE_YAML and ERA_YAML, 'usage: test_squad_recruit_merits.lua <lua folder> merits.yaml era/merits.yaml')

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local out = print
print = function() end

-----------------------------------
-- the merit data
-----------------------------------
local function parse(path)
    local d = { costs = {}, cats = {} }
    local cat, merit
    for line in io.lines(path) do
        line = string.gsub(line, '%s+#.*$', '')
        local cname, list = string.match(line, '^    ([%w_]+):%s+%[([%d, ]+)%]')
        local pad, key, value = string.match(line, '^( +)([%w_]+):%s*(.-)%s*$')
        if cname then
            d.costs[cname] = {}
            for n in string.gmatch(list, '%d+') do table.insert(d.costs[cname], tonumber(n)) end
        elseif pad and #pad == 4 and key ~= 'enum' then
            cat = { merits = {} }
            d.cats[key], merit = cat, nil
        elseif pad and #pad == 6 and cat and key ~= 'merits' then
            cat[key] = tonumber(value) or value
        elseif pad and #pad == 8 and cat then
            merit = {}
            cat.merits[key] = merit
        elseif pad and #pad == 10 and merit then
            merit[key] = tonumber(value) or value
        end
    end
    return d
end

local function build(base, over)
    local costs, list, groups = {}, {}, {}
    for _, d in ipairs({ base, over }) do for k, v in pairs(d.costs) do costs[k] = v end end
    for cname, c in pairs(base.cats) do
        if c.id then
            local o = over.cats[cname] or { merits = {} }
            groups[c.id] = o.max_upgrades or c.max_upgrades or 0
            local names = {}
            for k in pairs(c.merits) do names[k] = true end
            for k in pairs(o.merits) do names[k] = true end
            for k in pairs(names) do
                local m = {}
                for _, s in ipairs({ c.merits[k] or {}, o.merits[k] or {} }) do for a, b in pairs(s) do m[a] = b end end
                local cost = costs[m.upgrade_cost]
                if m.id and cost then
                    list[m.id] = { id = m.id, name = string.upper(k), costs = cost, max = m.max_upgrades or #cost, group = c.id }
                end
            end
        end
    end
    return list, groups
end

local baseData, eraData = parse(BASE_YAML), parse(ERA_YAML)
local ERA, ERA_GROUP = build(baseData, eraData)
local LATER, LATER_GROUP = build(baseData, { costs = {}, cats = {} })
local total = 0
xi = { merit = { MAX_MERIT = 0x44 }, settings = { map = { FULL_MERITS = 0, MERIT_CAPS_EXPANDED = 0, MAX_MERIT_POINTS = 30 } } }
for id, m in pairs(ERA) do xi.merit[m.name], total = id, total + 1 end
assert(total > 250, 'the merit data was read')
local MAP = xi.settings.map

-----------------------------------
-- the server
-----------------------------------
local WATCHDOG = 15
local S = { clock = 0, cost = 0.02, dead = false, queries = 0, tickAt = 0 }
os.clock = function() return S.clock end

local function spendTime()
    S.clock = S.clock + S.cost
    if S.clock - S.tickAt >= WATCHDOG then S.dead = true end -- (it is ended there: nothing after this is saved)
end

-- a character: db = what the database has; login() makes the one in the world
local function character(id, upgrades, points)
    local C = { id = id, db = {}, dbPoints = points or 0, hp = 500, mp = 200, fight = false, vars = {} }
    for k, v in pairs(upgrades or {}) do C.db[k] = v end

    function C.login()
        C.m, C.vars, C.points = {}, {}, C.dbPoints
        for mid, d in pairs(ERA) do
            local e = { max = d.max, costs = d.costs, group = d.group }
            local later = LATER[mid]
            if MAP.MERIT_CAPS_EXPANDED ~= 0 and e.max > 0 and later and later.max > e.max then e.max, e.costs = later.max, later.costs end
            e.count = math.min(C.db[mid] or 0, e.max)
            if MAP.FULL_MERITS ~= 0 then e.count = e.max end
            C.m[mid] = e
        end
    end

    local function groupMax(g)
        local n = ERA_GROUP[g]
        if n > 0 and MAP.MERIT_CAPS_EXPANDED ~= 0 then n = math.max(n, LATER_GROUP[g] or 0) end
        return n
    end

    local bot = {}
    C.bot = bot
    function bot:getID() return id end
    function bot:getHP() return C.hp end
    function bot:getMP() return C.mp end
    function bot:setHP(v) C.hp = v end
    function bot:setMP(v) C.mp = v end
    function bot:isEngaged() return C.fight end
    function bot:getMainJob() return 3 end
    function bot:getMainLvl() return 75 end
    function bot:getJobLevel() return 75 end
    function bot:getMerit() return 0 end
    function bot:getLocalVar(k) return C.vars[k] or 0 end
    function bot:setLocalVar(k, v) C.vars[k] = v end
    function bot:getMeritCount() return C.points end
    function bot:setMerits(n) C.points = math.min(n, MAP.MAX_MERIT_POINTS) end
    function bot:getMeritUpgrade(mid)
        local e = C.m[mid]
        return e and { count = e.count, max = e.max, next = e.costs[math.min(e.count, math.max(e.max, 1) - 1) + 1] or 0 } or nil
    end
    function bot:raiseMerit(mid, lower)
        local e = C.m[mid]
        if not e then return -1 end
        local before = e.count
        if lower == true then
            e.count = math.max(0, e.count - 1)
        else
            local used = 0
            for _, x in pairs(C.m) do if x.group == e.group then used = used + x.count end end
            local cost = e.max > 0 and e.costs[math.min(e.count, e.max - 1) + 1] or 0
            if C.points >= cost and e.count < e.max and (MAP.FULL_MERITS ~= 0 or used < groupMax(e.group)) then
                C.points, e.count = C.points - cost, e.count + 1
            end
        end
        if e.count == before then return e.count end
        spendTime()
        C.steps = (C.steps or 0) + 1
        S.queries = S.queries + total
        if not S.dead then
            C.db, C.dbPoints = {}, C.points
            for k, x in pairs(C.m) do if x.count > 0 then C.db[k] = x.count end end
        end
        C.hp, C.mp = 1000, 1000 -- (raiseMerit fills both)
        return e.count
    end
    C.login()
    return C
end

local function newOwner(id)
    local o = { vars = {}, writes = 0 }
    function o:getID() return id or 1 end
    function o:getMainLvl() return 75 end
    function o:getCharVar(k) return o.vars[k] or 0 end
    function o:setCharVar(k, v) if not S.dead then o.vars[k], o.writes = v, o.writes + 1 end end
    function o:getCharVarsWithPrefix(p)
        local t = {}
        for k, v in pairs(o.vars) do if string.sub(k, 1, #p) == p then t[k] = v end end
        return t
    end
    return o
end

local function writeRecord(owner, mate, upgrades, points)
    owner.vars['SQUAD_RMS_' .. mate], owner.vars['SQUAD_RMP_' .. mate] = 1, points
    for k, v in pairs(upgrades) do owner.vars[string.format('SQUAD_RM_%d_%d', mate, k)] = v end
end

local function sameRecord(owner, mate, upgrades, points)
    local n = 0
    for k, v in pairs(owner:getCharVarsWithPrefix('SQUAD_RM_' .. mate .. '_')) do
        if v ~= 0 then
            n = n + 1
            if upgrades[tonumber(string.match(k, '_(%d+)$'))] ~= v then return false end
        end
    end
    for _ in pairs(upgrades) do n = n - 1 end
    return n == 0 and owner.vars['SQUAD_RMP_' .. mate] == points
end

local function counts(C)
    local n, t = 0, {}
    for k, e in pairs(C.m) do if e.count > 0 then t[k], n = e.count, n + e.count end end
    return n, t
end

local function same(a, b)
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k, v in pairs(b) do if a[k] ~= v then return false end end
    return true
end

-- a server start: the module's own memory is new
local M
local now = 1000
local function boot()
    require = function() end
    xi.recruits = {}
    dofile(LUA .. '/squad_recruit_merits.lua')
    M = xi.recruits.merits
    M.SHEET_PATH, M.WISHES_PATH = 'no-such-folder/sheet.txt', 'no-such-folder/wishes.txt'
    S.dead = false
end

-- passes as squad_recruits.lua makes them: every 5 seconds, every second while one is busy. mates = { { C, owner, mate } }
local function play(mates, seconds, each)
    local r = { longest = 0, seconds = 0, crashed = false, ticks = 0 }
    local start = now
    while now - start < seconds do
        S.tickAt = S.clock
        local busy = false
        if each then each(now - start) end
        for _, x in ipairs(mates) do
            local ok, err = pcall(M.pass, x[1].id, x[1].bot, x[2], { mate = x[3], owner = x[2]:getID(), built = 1, name = 'Mate' }, now, false)
            assert(ok, err)
            if M.busy and M.busy(x[1].id) then busy = true end
        end
        r.ticks, r.longest = r.ticks + 1, math.max(r.longest, S.clock - S.tickAt)
        r.seconds = now - start
        if S.dead then r.crashed = true return r end
        local all = true
        for _, x in ipairs(mates) do if x[1].vars[M.IN_VAR] ~= 1 then all = false end end
        if all and not r.doneAt then r.doneAt = now - start end
        now = now + (busy and 1 or 5)
    end
    return r
end

-----------------------------------
-- the two reported cases
-----------------------------------
local EARNED = { [0x40] = 5, [0x8A] = 3, [0x108] = 4 } -- HP, MND, a magic skill: what a mate had really bought
local FULLREC = {}
for id, m in pairs(ERA) do if m.max > 0 then FULLREC[id] = m.max end end

local function settings(full, expanded) MAP.FULL_MERITS, MAP.MERIT_CAPS_EXPANDED = full, expanded end

-- A (Kluze): Full merits turned on after the record was made. Three log ins.
local function caseA(cost)
    S.cost = cost
    settings(1, 1)
    local owner = newOwner()
    writeRecord(owner, 7, EARNED, 12)
    local C, runs = character(500, EARNED, 12), {}
    for i = 1, 3 do
        boot() C.login()
        local s0 = C.steps or 0
        local over = counts(C)
        runs[i] = play({ { C, owner, 7 } }, 600)
        runs[i].over, runs[i].steps = over, (C.steps or 0) - s0
    end
    return runs, C, owner
end

-- A2: the same mate, after Full merits was turned off (the old code had saved the maxed merits on it)
local function caseA2(cost)
    S.cost = cost
    settings(0, 1)
    local owner = newOwner()
    writeRecord(owner, 7, EARNED, 12)
    local db = {}
    settings(1, 1)
    local full = character(501, EARNED, 12)
    local _, t = counts(full)
    for k, v in pairs(t) do db[k] = v end
    settings(0, 1)
    local C, runs = character(500, db, 12), {}
    for i = 1, 6 do
        boot() C.login()
        local s0, over = C.steps or 0, counts(C)
        runs[i] = play({ { C, owner, 7 } }, 3600)
        runs[i].over, runs[i].steps, runs[i].left = over, (C.steps or 0) - s0, counts(C)
        if not runs[i].crashed then break end
    end
    return runs, C, owner
end

-- B (Harley): Full merits off, new characters with no merits, records with every merit in them; n mates called
local function caseB(cost, n)
    S.cost = cost
    settings(0, 0)
    local owner, mates, runs = newOwner(), {}, {}
    for i = 1, n do
        writeRecord(owner, i, FULLREC, 4)
        mates[i] = { character(600 + i, {}, 0), owner, i }
    end
    for i = 1, 6 do
        boot()
        local s0 = 0
        for _, x in ipairs(mates) do x[1].login() s0 = s0 + (x[1].steps or 0) end
        runs[i] = play(mates, 3600)
        local s1 = 0
        for _, x in ipairs(mates) do s1 = s1 + (x[1].steps or 0) end
        runs[i].steps = s1 - s0
        if not runs[i].crashed then break end
    end
    return runs, mates, owner
end

-- C: Expanded merit caps switched on for five mates who were at the era's limits, their records holding every merit
local function caseC(cost)
    S.cost = 0
    settings(0, 0)
    local owner, mates, runs = newOwner(), {}, {}
    for i = 1, 5 do
        writeRecord(owner, i, FULLREC, 4)
        mates[i] = { character(800 + i, {}, 0), owner, i }
    end
    boot()
    play(mates, 3600) -- (they are played with for a while: at the era's limits)
    local before = counts(mates[1][1])
    S.cost = cost
    for _, x in ipairs(mates) do x[1].login() end
    boot()
    local s0 = mates[1][1].steps
    local calm = play(mates, 60) -- (called again, nothing switched: no work)
    calm.steps = mates[1][1].steps - s0
    settings(0, 1)
    for i = 1, 12 do
        boot()
        local a, b = 0, 0
        for _, x in ipairs(mates) do x[1].login() a = a + x[1].steps end
        runs[i] = play(mates, 7200)
        for _, x in ipairs(mates) do b = b + x[1].steps end
        runs[i].steps = b - a
        if not runs[i].crashed then break end
    end
    return runs, mates, owner, calm, before
end

if SIM_REPORT then
    local function show(label, runs)
        for i, r in ipairs(runs) do
            out(string.format('  %-24s log in %d: %-8s longest tick %6.2f s, %4d merit steps%s', label, i, r.crashed and 'CRASH' or 'ok',
                r.longest, r.steps, (not r.crashed and r.doneAt) and string.format(', merits right after %d s', r.doneAt) or ''))
        end
    end
    for _, ms in ipairs(SIM_COSTS or { 10, 24, 40, 60 }) do
        out(string.format('one merit step = %d ms', ms))
        show('A  Full merits on', (caseA(ms / 1000)))
        show('A2 turned off again', (caseA2(ms / 1000)))
        show('B  1 new mate', (caseB(ms / 1000, 1)))
        show('B  5 new mates', (caseB(ms / 1000, 5)))
        show('C  Expanded switched on', (caseC(ms / 1000)))
    end
    return
end

for _, cost in ipairs({ 0.01, 0.03, 0.06 }) do
    local at = string.format(' (%d ms a step)', cost * 1000)
    local runs, C, owner = caseA(cost)
    for i, r in ipairs(runs) do check(not r.crashed and r.longest < 0.5, 'Full merits on, log in ' .. i .. ': no freeze' .. at) end
    check(C.steps == nil, 'Full merits on: its merits are left alone' .. at)
    check(sameRecord(owner, 7, EARNED, 12), 'Full merits on: its record is unchanged' .. at)

    runs, C, owner = caseA2(cost)
    check(#runs == 1 and not runs[1].crashed and runs[1].longest < 0.5, 'maxed merits lowered with no freeze' .. at)
    local _, t = counts(C)
    check(runs[1].doneAt ~= nil and same(t, EARNED), 'maxed merits: exactly the record at the end' .. at)
    check(C.points == 12 and sameRecord(owner, 7, EARNED, 12), 'maxed merits: points and record unchanged' .. at)

    local mates
    runs, mates, owner = caseB(cost, 5)
    check(#runs == 1 and not runs[1].crashed and runs[1].longest < 0.5, 'five new mates raised with no freeze' .. at)
    check(runs[1].doneAt ~= nil, 'five new mates: finished' .. at)
    for i, x in ipairs(mates) do
        local used = {}
        for _, e in pairs(x[1].m) do used[e.group] = (used[e.group] or 0) + e.count end
        local ok = true
        for g, n in pairs(used) do if n > ERA_GROUP[g] then ok = false end end
        check(ok and counts(x[1]) > 100, 'new mate ' .. i .. ': raised as far as the group limits allow' .. at)
        check(x[1].points == 4 and sameRecord(owner, i, FULLREC, 4), 'new mate ' .. i .. ': points and the whole record kept' .. at)
    end
end

for _, cost in ipairs({ 0.01, 0.03, 0.06, 0.3 }) do
    local at = string.format(' (%d ms a step)', cost * 1000)
    local runs, mates, owner, calm, before = caseC(cost)
    check(calm.steps == 0 and not calm.crashed, 'Expanded caps off, called again: no work' .. at)
    check(#runs == 1 and not runs[1].crashed and runs[1].longest <= 0.15 + cost + 0.001, 'Expanded caps switched on: no freeze' .. at)
    check(runs[1].doneAt ~= nil and counts(mates[1][1]) > before, 'Expanded caps switched on: raised to the new limits' .. at)
    for i = 1, 5 do check(sameRecord(owner, i, FULLREC, 4) and mates[i][1].points == 4, 'Expanded caps switched on: record and points of mate ' .. i .. at) end
end

-----------------------------------
-- the rest of what a mate goes through
-----------------------------------
S.cost = 0.03
settings(0, 0)
local WANT = { [0x40] = 8, [0x8A] = 5, [0xC0] = 4 }

do -- a fight: nothing moves while it lasts, then it goes on
    boot()
    local owner, C = newOwner(), character(700, {}, 0)
    writeRecord(owner, 1, WANT, 9)
    C.fight = true
    play({ { C, owner, 1 } }, 30)
    check(C.steps == nil, 'in a fight: nothing is changed')
    check(not (M.busy and M.busy(700)), 'in a fight: no extra passes')
    C.fight, C.hp = false, 0
    play({ { C, owner, 1 } }, 30)
    check(C.steps == nil and C.hp == 0, 'knocked out: nothing is changed, it is not raised from the dead')
    C.hp = 321
    local r = play({ { C, owner, 1 } }, 120)
    local _, t = counts(C)
    check(same(t, WANT) and r.doneAt ~= nil, 'after the fight: its record')
    check(C.hp == 321 and C.mp == 200, 'its HP and MP are not filled by it')
end

do -- a point earned half way is kept; the half-way state is never recorded; no spending meanwhile
    boot()
    local owner, C = newOwner(), character(701, {}, 0)
    writeRecord(owner, 1, FULLREC, 3)
    local sawBusy, spoiled = false, false
    play({ { C, owner, 1 } }, 1200, function(sec)
        if sec == 5 then
            C.points = C.points + 1
            local made, _, why = M.spend(C.bot, 0x40, 1, false)
            sawBusy = made == 0 and why == 'setting'
        end
        for k, v in pairs(FULLREC) do if owner.vars['SQUAD_RM_1_' .. k] ~= v then spoiled = true end end
    end)
    check(sawBusy, 'a raise asked for half way is told to wait')
    check(not spoiled, 'the half-way state is never written to the record')
    check(owner.vars.SQUAD_RMP_1 == 4 and C.points == 4, 'a merit point earned half way is kept (' .. tostring(owner.vars.SQUAD_RMP_1) .. ')')
end

do -- a point earned in a fight half way, then it logs out
    boot()
    local owner, C = newOwner(), character(707, {}, 0)
    writeRecord(owner, 1, FULLREC, 3)
    play({ { C, owner, 1 } }, 3)
    C.fight, C.points = true, C.points + 1
    play({ { C, owner, 1 } }, 5)
    C.fight = false
    C.login()
    local r = play({ { C, owner, 1 } }, 1200)
    check(r.doneAt ~= nil and owner.vars.SQUAD_RMP_1 == 4 and C.points == 4, 'a point earned in a fight half way is kept over a log out')
end

do -- a restart half way
    boot()
    local owner, C = newOwner(), character(702, {}, 0)
    writeRecord(owner, 1, FULLREC, 3)
    play({ { C, owner, 1 } }, 5)
    local half = counts(C)
    boot() C.login()
    local r = play({ { C, owner, 1 } }, 1200)
    check(half > 0 and r.doneAt ~= nil and counts(C) > half, 'a restart half way: it goes on and finishes')
    check(C.points == 3 and sameRecord(owner, 1, FULLREC, 3), 'a restart half way: points and record right')
end

do -- after it is done: earning and spending are recorded as before
    boot()
    local owner, C = newOwner(), character(703, WANT, 9)
    writeRecord(owner, 1, WANT, 9)
    play({ { C, owner, 1 } }, 10)
    check(C.steps == nil, 'already right: no merit step at all')
    C.points = C.points + 2
    local made = M.spend(C.bot, 0x8C, 1, false) -- (attributes are full at 5 in the era: refused)
    check(made == 0, 'the group limit still holds')
    made = M.spend(C.bot, 0xC2, 1, false)
    check(made == 1, 'a merit can be bought once its merits are right')
    play({ { C, owner, 1 } }, 40)
    check(owner.vars.SQUAD_RM_1_194 == 1 and owner.vars.SQUAD_RMP_1 == 10, 'what it earned and bought is added to the record')
end

do -- the first record
    boot()
    local owner, C = newOwner(), character(704, EARNED, 6)
    play({ { C, owner, 1 } }, 10)
    check(sameRecord(owner, 1, EARNED, 6), 'the first record is what its character has')
    settings(1, 0)
    boot()
    owner, C = newOwner(), character(705, EARNED, 6)
    play({ { C, owner, 1 } }, 10)
    check(owner.vars.SQUAD_RMS_1 == nil, 'Full merits on: no first record is made from maxed merits')
    settings(0, 0) -- (switched off while it is in the world: it is still maxed until its next log in)
    play({ { C, owner, 1 } }, 60)
    check(owner.vars.SQUAD_RMS_1 == nil, 'Full merits just off: still none')
    C.login()
    play({ { C, owner, 1 } }, 10)
    check(sameRecord(owner, 1, EARNED, 6), 'its next log in: the first record is what it really bought')
end

do -- Full merits on: points still count, spending is refused
    settings(1, 0)
    boot()
    local owner, C = newOwner(), character(706, EARNED, 0)
    writeRecord(owner, 1, EARNED, 6)
    play({ { C, owner, 1 } }, 10)
    check(C.points == 6, 'Full merits on: its points are its record\'s')
    C.points = 8
    play({ { C, owner, 1 } }, 10)
    check(owner.vars.SQUAD_RMP_1 == 8, 'Full merits on: a point earned is added to the record')
    local made, _, why = M.spend(C.bot, 0x40, 1, true)
    check(made == 0 and why == 'full' and C.steps == nil, 'Full merits on: nothing is bought or lowered')
    settings(0, 0)
    C.login()
    play({ { C, owner, 1 } }, 60)
    local _, t = counts(C)
    check(same(t, EARNED) and C.points == 8, 'Full merits off again: what it bought, and every point it earned')
end

io.write(string.format('\ntest_squad_recruit_merits: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
