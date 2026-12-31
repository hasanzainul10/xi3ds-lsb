-- (2026-12-16) squad_rulesets.lua R.load keeps the last read store while the file and what the checks read stay the same: every
-- call gives what a fresh read (R.loadFresh) gives, across an edit by hand, a save, the alliances switch, an engine function and a
-- module reloaded, and a caller that changes what it got changes nothing for the next one. The file is a real one in a folder of
-- its own (given as the second argument), as the server reads it.
--   luajit test_squad_rulesets_cache.lua <server root> <empty scratch folder>
local ROOT = assert(arg[1], 'usage: test_squad_rulesets_cache.lua <server root> <scratch folder>')
local TMP = assert(arg[2], 'usage: test_squad_rulesets_cache.lua <server root> <scratch folder>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local realPrint = print
print = function() end

local ALLY = false
xi = { squad = { alliancesOn = function() return ALLY end } }
package.path = string.format('%s/?.lua;%s/?.lua;%s', TMP, ROOT, package.path)
local R = assert(loadfile(ROOT .. '/modules/custom/lua/squad_rulesets.lua'))()
check(type(R.load) == 'function' and type(R.loadFresh) == 'function', 'squad_rulesets.lua loads')

local DIR = TMP .. '/modules/custom/lua'
local FILE = DIR .. '/squad_rulesets_data.lua'
local function write(text)
    local f = assert(io.open(FILE, 'wb'), 'the scratch folder needs modules/custom/lua: ' .. FILE)
    f:write(text)
    f:close()
end

local function set(num, job, extra)
    return string.format("{ format = 'xifo-ruleset', version = %d, num = %d, id = 'test.%d', name = 'Set %d', job = '%s', rules = { { id = 'r1', on = true, target = 'PARTY', "
        .. "cond = { 'HPP_LT', 50 }, action = { 'spell', 'CURE' }%s } } }", extra and 2 or 1, num, num, num, job, extra or '')
end

-- a set whose rule has five conditions: the release's limit is four, alliances switched on allow eight
local FIVE_CONDS = "{ format = 'xifo-ruleset', version = 2, num = 4, id = 'test.4', name = 'Set 4', job = 'RDM', rules = { { id = 'r1', on = true, "
    .. "target = 'PARTY', conds = { { 'HPP_LT', 50 }, { 'HPP_LT', 60 }, { 'HPP_LT', 70 }, { 'HPP_LT', 80 }, { 'HPP_LT', 90 } }, action = { 'spell', 'CURE' } } } }"

local function file(...)
    return string.format("return { format = 'xifo-ruleset-store', version = 1, sets = { %s } }", table.concat({ ... }, ', '))
end

-- the same result, value by value (tables compared by what they hold)
local function same(a, b, seen)
    if type(a) ~= 'table' or type(b) ~= 'table' then
        return a == b
    end

    seen = seen or {}
    if seen[a] == b then
        return true
    end

    seen[a] = b
    for k, v in pairs(a) do
        if not same(v, b[k], seen) then
            return false
        end
    end

    for k in pairs(b) do
        if a[k] == nil then
            return false
        end
    end

    return true
end

local function agree(label)
    local cached = R.load()
    local fresh = R.loadFresh()
    check(same(cached, fresh), label)
    return cached
end

write(file(set(1, 'WHM'), set(2, 'BLM'), "{ num = 'broken' }"))
local first = agree('a file with two sets and a broken one: cached and fresh are the same')
check(#first.list == 2 and #first.problems == 1, 'two sets read, one problem')
local reads, realFresh = 0, R.loadFresh
R.loadFresh = function() reads = reads + 1; return realFresh() end
R.load()
R.load()
R.loadFresh = realFresh
check(reads == 0, 'asked twice more with nothing changed: the file is not compiled and checked again')
check(R.loaded ~= nil, 'and the result is kept')
local again = agree('asked again: the same')
check(first ~= again and first.list[1] ~= again.list[1], 'each call gets its own copy')
again.list[1].name = 'changed by a caller'
again.byNum[1] = nil
agree('a caller that changed its copy changes nothing for the next call')
local copy = R.load()
check(copy.byNum[1] == copy.list[1] and copy.byId['test.1'] == copy.list[1], 'in a copy, byNum, byId and list share their sets as in a fresh read')

write(file(set(1, 'WHM'), set(3, 'BLM'), "{ num = 'broken' }"))
check(R.load().byNum[3] ~= nil and R.load().byNum[2] == nil, 'an edit by hand of the same length: read again')
agree('and the same as a fresh read')
write(file(set(1, 'WHM'), set(3, 'BLM'), FIVE_CONDS))
agree('a set added (as a save of the editor writes the file)')
SquadAllianceEngine = function() end -- (the map server reads rows of alliances: then the switch decides)
agree('the alliances engine appeared: the same')
ALLY = true
agree('the alliances switch turned: the checks that read it agree')
ALLY = false
agree('and back')
SquadAllianceEngine = nil
SquadTestEngine = function() end
agree('an engine function appeared: the same')
SquadTestEngine = nil
package.loaded['modules/custom/lua/squad_ability_rules'] = { reloaded = true }
agree('a module the checks use reloaded: the same')
package.loaded['modules/custom/lua/squad_ability_rules'] = nil
-- (review 2026-12-16) what the checks read beyond the file: each change below makes the next call read the file again, and every
-- answer is what a fresh read gives
local function readsAfter(change)
    R.load()
    change()
    local reads, realFresh = 0, R.loadFresh
    R.loadFresh = function() reads = reads + 1; return realFresh() end
    local got = R.load()
    R.loadFresh = realFresh
    return reads, got
end

write(file(set(1, 'WHM'), "{ format = 'xifo-ruleset', version = 1, num = 7, id = 'test.7', name = 'Set 7', job = 'WHM', rules = { { id = 'r1', on = true, "
    .. "target = 'SELF', cond = { 'HPP_LT', 50 }, action = { 'item', 'NOT_AN_ITEM_NAME' } } } }"))
check(readsAfter(function() xi.v2 = { items = { idOf = function() return 5 end, why = function() return 'held' end, WHY_TEXT = { held = 'is held' } } } end) == 1,
    'the V2 item module appears (it was not there): read again')
agree('and the same as a fresh read')
check(readsAfter(function() xi.v2.items.why = function() return 'other' end end) == 1, 'a function of it replaced (a reload keeps its table): read again')
agree('and the same as a fresh read')
check(readsAfter(function() xi.v2.ammo = { ruleProblem = function() return nil end } end) == 1, 'the ammunition module appears: read again')
check(readsAfter(function() xi.v2.ammo.ruleProblem = function() return 'changed' end end) == 1, 'a function of it replaced: read again')
xi.effect = { SLEEP_I = 2 }
check(readsAfter(function() xi.effect.POISON = 3 end) == 1, 'an enum table gets a name: read again')
check(readsAfter(function() xi.effect = { SLEEP_I = 2, POISON = 3 } end) == 1, 'an enum table replaced by another: read again')
check(readsAfter(function() end) == 0, 'nothing changed: not read again')
agree('and the same as a fresh read')
-- the file changes while it is read (a save between the two reads): that result is not kept
do
    local realFresh = R.loadFresh
    R.loadFresh = function()
        local got = realFresh()
        write(file(set(1, 'WHM'), set(8, 'BLM')))
        return got
    end
    write(file(set(1, 'WHM')))
    R.loaded = nil
    R.load()
    R.loadFresh = realFresh
    check(R.loaded == nil, 'the file changed during the read: nothing kept')
    check(R.load().byNum[8] ~= nil, 'the next call reads the new file')
    agree('and the same as a fresh read')
end

os.remove(FILE)
check(next(R.load().byNum) == nil and R.loaded == nil and same(R.load(), R.loadFresh()), 'no file: no sets, nothing kept')
package.preload[R.DATA_MODULE] = function() return { format = 'xifo-ruleset-store', version = 1, sets = {} } end
check(R.load() ~= nil and R.loaded == nil, 'a preloaded module (the tests): read each time, nothing kept')
package.preload[R.DATA_MODULE] = nil

-- (2026-12-16, the owner with wildthing) a rule that names the sleep adds switch that is gone (the built-in tactic sleepadds) is
-- read without it while alliances are on: "only while on" sleepadds runs by its own conditions (and any other tactic it names);
-- "only while off" sleepadds is switched off; the owner is told once which rules changed, and the file is written back once
-- through the store's writer. (final review C, D) With alliances off nothing is converted or written: the rule stays a row of
-- alliances, held, as before
local function rule(id, extra)
    return string.format("{ id = '%s', on = true, target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'spell', 'CURE' }%s }", id, extra)
end
local SLEEPY = string.format("return { format = 'xifo-ruleset-store', version = 1, sets = { { format = 'xifo-ruleset', version = 2, num = 9, id = 'own.9', "
    .. "name = 'My RDM', job = 'RDM', owner = 77, rules = { %s, %s, %s, %s } } } }", rule('r1', ", tactics = { 'sleepadds' }"),
    rule('r2', ", notTactics = { 'sleepadds' }"), rule('r3', ", tactics = { 'sleepadds', 'air' }"), rule('r4', ", notTactics = { 'sleepadds', 'air' }"))
local function fileNow()
    local f = assert(io.open(FILE, 'rb'))
    local text = f:read('*a')
    f:close()
    return text
end

write(SLEEPY)
R.sleepNotes, R.sleepNoted = {}, {}
SquadAllianceEngine, ALLY = function() end, false -- (a map server that has alliances, switched off)
local offStore = R.load()
local offSet = offStore.byNum[9]
check(offSet ~= nil and offSet.rules[1].tactics ~= nil and offSet.rules[1].tactics[1] == 'sleepadds' and offSet.rules[2].on == true and
    R.heldRow(offSet.rules[1]) and R.heldRow(offSet.rules[2]), 'alliances off: nothing converted, the sleepadds rows stay rows of alliances, held (as before)')
check(fileNow() == SLEEPY and next(R.sleepNotes) == nil, 'alliances off: the file is not written, nobody is told')

ALLY = true -- (alliances switched on: a rule may name a tactic)
local mineStore = R.load()
local mine = mineStore.byNum[9]
check(#mineStore.problems == 0, 'the set reads: ' .. table.concat(mineStore.problems, ' || '))
check(mine ~= nil and mine.rules[1].tactics == nil and mine.rules[1].on == true, 'sleepadds in "only while on": taken off, the rule runs by its conditions')
check(mine ~= nil and mine.rules[2].notTactics == nil and mine.rules[2].on == false, 'sleepadds in "only while off": taken off and the rule switched off')
check(mine ~= nil and mine.rules[3].tactics ~= nil and #mine.rules[3].tactics == 1 and mine.rules[3].tactics[1] == 'air' and mine.rules[3].on == true,
    'another tactic beside it stays: the rule still waits for air')
check(mine ~= nil and mine.rules[4].notTactics ~= nil and mine.rules[4].notTactics[1] == 'air' and mine.rules[4].on == false,
    '"only while off" sleepadds and air: switched off, air kept')
local notes = R.sleepNotes[77] or {}
check(#notes == 4 and notes[1] == 'My RDM: rule 1 no longer waits for Sleep adds: it runs by its own conditions' and
    notes[2] == 'My RDM: rule 2 switched off: it ran only while Sleep adds was off; turn it on again if you want it' and
    notes[3] == 'My RDM: rule 3 no longer waits for Sleep adds; it still waits for air' and
    notes[4] == 'My RDM: rule 4 switched off: it ran only while Sleep adds was off; turn it on again if you want it',
    'the owner is told which rules changed and how: ' .. table.concat(notes, ' / '))
check(not fileNow():find('sleepadds', 1, true) and fileNow() ~= SLEEPY, 'written back once: the file no longer names sleepadds')
local okSt, St = pcall(require, 'modules/custom/lua/squad_rulesets_store')
check(okSt and type(St) == 'table' and type(St.serialize) == 'function', 'the store\'s writer loads')
local again = R.load().byNum[9]
check(again ~= nil and same(again.rules, mine.rules) and #(R.sleepNotes[77] or {}) == 4, 'read again: the same rules, nothing more to tell')
if okSt and type(St) == 'table' then
    local raw = St.readRaw(FILE)
    check(raw ~= nil and St.rev(St.findByNum(raw, 9)) == St.rev(again), 'the revision the Gambits window reads is the file\'s (a save from it is not refused)')
end

local line = R.takeSleepNote(77)
check(line ~= nil and line:find('Sleep adds is no switch now. Your Rule Sets changed: My RDM: rule 1', 1, true) == 1 and R.takeSleepNote(77) == nil and R.sleepNotes[77] == nil,
    'the owner\'s line is taken once, then forgotten')
-- (a server restart: nothing is told again, the file no longer names the switch)
R.sleepNotes, R.sleepNoted, R.loaded = {}, {}, nil
R.load()
check(next(R.sleepNotes) == nil, 'after a restart: nothing to tell again')

SquadAllianceEngine, ALLY = nil, false

print = realPrint
print(string.format('test_squad_rulesets_cache: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
