-- (2026-12-27, the owner: the four optional jobs on the bots out in the world, behind the same two switches, without
-- breaking today's bots) Dancer 19, Scholar 20, Geomancer 21, Rune Fencer 22.
--   switch off: no bot counts them as jobs still to unlock, none is unlocked, a free bot on one goes to its best era job
--   switch on:  they can be unlocked, a Geomancer gets its Matre Bell, the roles and the gear lists know them
--   the era's 18 jobs: their gear lists and index scores are the same tables as without the optional jobs' file
--   luajit test_bots_optional_jobs.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_optional_jobs.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path
local passed, failed = 0, 0
local function check(c, l, d)
    if c then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', l, d ~= nil and ('  -- ' .. tostring(d)) or '', '\n')
    end
end

bit = bit or require('bit')
xi = { settings = { main = { ENABLE_SCH_DNC = 0, ENABLE_GEO_RUN = 0 } }, job = {} }
local said = {}
BotChat = function(id, kind, text) said[#said + 1] = text end
local realPrint = print
print = function() end

local function switches(schDnc, geoRun)
    xi.settings.main.ENABLE_SCH_DNC, xi.settings.main.ENABLE_GEO_RUN = schDnc, geoRun
end

local function newBot(main, levels, unlocked)
    local b = { main = main, sub = 0, levels = levels or {}, unlocked = unlocked or {}, vars = {}, items = {} }
    function b:getName() return 'Testbot' end
    function b:getID() return 77 end
    function b:getMainJob() return self.main end
    function b:getSubJob() return self.sub end
    function b:getMainLvl() return self.levels[self.main] or 1 end
    function b:getJobLevel(j) return self.levels[j] or 0 end
    function b:hasJob(j) return self.unlocked[j] == true end
    function b:unlockJob(j) self.unlocked[j] = true end
    function b:changeJob(j) self.main = j end
    function b:changesJob(j) self.sub = j end
    function b:getCharVar(k) return self.vars[k] or 0 end
    function b:setCharVar(k, v) self.vars[k] = v end
    function b:getLevelCap() return 75 end
    function b:hasItem(i) return self.items[i] == true end
    function b:addItem(i) self.items[i] = true; return true end
    return b
end

local ALL12 = {}
for j = 7, 18 do
    ALL12[j] = true
end

local function veteran()
    local unlocked = {}
    for j in pairs(ALL12) do
        unlocked[j] = true
    end

    local b = newBot(7, { [7] = 60, [1] = 30 }, unlocked)
    b.vars['[Bot]SubOK'] = 1
    b.vars['[Bot]Sub'] = 1
    return b
end

local J = dofile(ROOT .. '/modules/custom/lua/bots_jobs.lua')

-- ---------------------------------------------------------------- which jobs exist for a bot
switches(0, 0)
for job = 1, 18 do
    check(J.open(job), 'an era job is always open: ' .. job)
end

for job = 19, 22 do
    check(not J.open(job), 'both switches off: job ' .. job .. ' is closed')
end

check(not J.open(0) and not J.open(23) and not J.open(nil), 'no job outside 1-22')
check(#J.advancedOpen() == 12, 'both off: the era\'s twelve advanced jobs', #J.advancedOpen())
switches(1, 0)
check(J.open(19) and J.open(20) and not J.open(21) and not J.open(22), 'Scholar and Dancer on: 19 and 20')
check(#J.advancedOpen() == 14, 'Scholar and Dancer on: fourteen', #J.advancedOpen())
switches(0, 1)
check(not J.open(19) and not J.open(20) and J.open(21) and J.open(22), 'Geomancer and Rune Fencer on: 21 and 22')
switches(1, 1)
check(#J.advancedOpen() == 16, 'both on: sixteen', #J.advancedOpen())

-- ---------------------------------------------------------------- switch off: today's bots as today
switches(0, 0)
do
    local b = veteran()
    check(J.next(b) == nil, 'off: a bot with all twelve advanced jobs has no job quest to do', J.next(b))
    for _ = 1, 200 do
        check(J.unlockAdvanced(veteran(), 'hunter') == nil, 'off: nothing left to unlock for it')
    end

    local fresh = newBot(1, { [1] = 40 }, {})
    fresh.vars['[Bot]SubOK'] = 1
    fresh.vars['[Bot]Sub'] = 2
    fresh.levels[2] = 20
    local seen = {}
    for _ = 1, 600 do
        local c = newBot(1, { [1] = 40, [2] = 20 }, {})
        local name = J.unlockAdvanced(c, 'crafter')
        seen[name] = true
        check(not (c.unlocked[19] or c.unlocked[20] or c.unlocked[21] or c.unlocked[22]), 'off: no optional job is unlocked')
    end

    check(not (seen.DNC or seen.SCH or seen.GEO or seen.RUN), 'off: no optional job is named')
    local n = 0
    for _ in pairs(seen) do
        n = n + 1
    end

    check(n == 12, 'off: all twelve era jobs still come up', n)
end

-- ---------------------------------------------------------------- switch on
switches(1, 1)
do
    local b = veteran()
    check(J.next(b) == 'jobquest', 'on: a bot with all twelve has four more to unlock', J.next(b))
    local seen = {}
    for _ = 1, 400 do
        local c = veteran()
        local name = J.unlockAdvanced(c, 'crafter')
        seen[name] = true
        if name == 'GEO' then
            check(c.items[21460] == true, 'a new Geomancer gets the Matre Bell')
        else
            check(c.items[21460] == nil, 'no bell for another job')
        end
    end

    check(seen.DNC and seen.SCH and seen.GEO and seen.RUN, 'on: all four can be unlocked')
    local done = veteran()
    for j = 19, 22 do
        done.unlocked[j] = true
    end

    check(J.next(done) == nil, 'on: with all sixteen nothing is left')
    check(J.unlockGift(done, 21) == true and J.unlockGift(done, 21) == false, 'the bell once: never a second one')
    check(J.jobName(19) == 'DNC' and J.jobName(22) == 'RUN', 'the jobs have their names')
end

switches(1, 0)
do
    local seen = {}
    for _ = 1, 400 do
        seen[J.unlockAdvanced(veteran(), 'crafter')] = true
    end

    check(seen.DNC and seen.SCH and not seen.GEO and not seen.RUN, 'only Scholar and Dancer on: only those two')
end

-- ---------------------------------------------------------------- a bot on a closed job
switches(0, 0)
do
    local b = newBot(20, { [20] = 45, [3] = 37, [4] = 20, [1] = 5 }, { [20] = true })
    b.sub = 4
    local moved = J.leaveClosedJob(b)
    check(moved == 3 and b.main == 3, 'a Scholar bot with the switch off goes to its best era job (White Mage 37)', b.main)
    check(b.sub == 4, '... its Black Mage support job stays', b.sub)
    check(b.levels[20] == 45, '... and its Scholar levels are kept')
    check(J.leaveClosedJob(b) == nil, '... once: nothing more to do')

    local c = newBot(3, { [3] = 50, [20] = 25, [4] = 10 }, { [20] = true })
    c.sub = 20
    c.vars['[Bot]Sub'] = 20
    J.leaveClosedJob(c)
    check(c.main == 3 and c.sub ~= 20, 'a closed job as support job comes off', c.sub)
    check(c.vars['[Bot]Sub'] == 0, '... and it is no longer the support job it wants')

    local d = newBot(22, { [22] = 30 }, { [22] = true })
    d.vars['[Bot]Main'] = 22
    J.leaveClosedJob(d)
    check(d.main >= 1 and d.main <= 6 and d.vars['[Bot]Main'] == 0, 'a bot with no era levels at all lands on a starting job', d.main)

    local e = newBot(7, { [7] = 60 }, { [7] = true })
    check(J.leaveClosedJob(e) == nil and e.main == 7, 'a bot on an era job is left alone')
end

switches(1, 1)
do
    local b = newBot(20, { [20] = 45, [3] = 37 }, { [20] = true })
    check(J.leaveClosedJob(b) == nil and b.main == 20, 'with the switch on a Scholar bot stays a Scholar')
end

-- (2026-12-27) the Lua error when a bot on a job without a name finished its support job
do
    switches(0, 0)
    local b = newBot(3, { [3] = 20 }, {})
    b.vars['[Bot]Main'] = 23
    local ok = pcall(J.backToMain, b)
    check(ok, 'backToMain says its line for any job number')
end

-- ---------------------------------------------------------------- roles
do
    P = nil
    local src = assert(io.open(ROOT .. '/modules/custom/lua/bots_hunt_data.lua')):read('*a')
    check(src:find("TANK_JOBS     = { PLD = 1, NIN = 1, RUN = 1, WAR = 2 }", 1, true) ~= nil, 'a Rune Fencer tanks in the first rank')
    check(src:find("HEAL_JOBS     = { WHM = 1, RDM = 2, SCH = 2 }", 1, true) ~= nil, 'a Scholar heals in the rank of a Red Mage')
    check(src:find("'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }", 1, true) ~= nil, 'the hunt code has the four names (not "WAR")')
    local invite = assert(io.open(ROOT .. '/modules/custom/lua/bots_invite.lua')):read('*a')
    check(invite:find("RUN = 'tank', SCH = 'healer', GEO = 'support'", 1, true) ~= nil, 'a player on the four jobs seeking a party has its role')
end

-- ---------------------------------------------------------------- gear: the era's tables are not changed
do
    local function flat(v, out)
        local t = type(v)
        if t ~= 'table' then
            out[#out + 1] = tostring(v)
            return
        end

        local keys = {}
        for k in pairs(v) do
            keys[#keys + 1] = k
        end

        table.sort(keys, function(a, b)
            return tostring(a) < tostring(b)
        end)
        out[#out + 1] = '{'
        for _, k in ipairs(keys) do
            out[#out + 1] = tostring(k) .. '='
            flat(v[k], out)
        end

        out[#out + 1] = '}'
    end

    local ERA = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
    local data = require('modules/custom/lua/bots_gear_data')
    local index = require('modules/custom/lua/bots_gear_index')
    local before = {}
    for _, job in ipairs(ERA) do
        flat(data[job], before)
    end

    local rows, eraScores = 0, {}
    for id, row in pairs(index) do
        rows = rows + 1
        local sum = 0
        for job = 1, 18 do
            sum = sum + (row[6][job] or 0)
        end

        eraScores[id] = sum
    end

    check(data.DNC == nil and data.RUN == nil, 'the era\'s gear lists have no optional job')
    local M = require('modules/custom/lua/bots_gear_more')
    check(M.lists == 4, 'four job lists were laid over', M.lists)
    check(M.scores > 8000, 'index scores were laid over', M.scores)
    local after = {}
    for _, job in ipairs(ERA) do
        flat(data[job], after)
    end

    check(table.concat(before, ' ') == table.concat(after, ' '), 'the 18 era jobs\' gear lists are unchanged')
    local rowsAfter, same = 0, true
    for id, row in pairs(index) do
        rowsAfter = rowsAfter + 1
        local sum = 0
        for job = 1, 18 do
            sum = sum + (row[6][job] or 0)
        end

        same = same and sum == eraScores[id]
    end

    check(rowsAfter == rows, 'no row was added to the gear index', rowsAfter - rows)
    check(same, 'no era job\'s score in the gear index changed')
    for _, job in ipairs({ 'DNC', 'SCH', 'GEO', 'RUN' }) do
        local lists = data[job]
        check(type(lists) == 'table' and type(lists[0]) == 'table' and #lists[0] >= 10, job .. ' has weapons to buy', lists and lists[0] and #lists[0])
        for _, level in ipairs({ 30, 50, 75 }) do
            local weapon, body = false, false
            for _, e in ipairs(lists[0] or {}) do
                weapon = weapon or e[2] <= level
            end

            for _, e in ipairs(lists[5] or {}) do
                body = body or e[2] <= level
            end

            check(weapon and body, string.format('%s finds a weapon and a body piece at level %d', job, level))
        end
    end

    check(data.RUN[1] == nil or #data.RUN[1] == 0, 'a Rune Fencer buys no shield')
    check(data.DNC[1] == nil or #data.DNC[1] == 0, 'a Dancer buys nothing for the off hand')
    local scored = { [19] = 0, [20] = 0, [21] = 0, [22] = 0 }
    for _, row in pairs(index) do
        for job = 19, 22 do
            if row[6][job] then
                scored[job] = scored[job] + 1
            end
        end
    end

    for job = 19, 22 do
        check(scored[job] > 2000, 'job ' .. job .. ' has scores in the gear index', scored[job])
    end
end

print = realPrint
print(string.format('bots optional jobs: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
