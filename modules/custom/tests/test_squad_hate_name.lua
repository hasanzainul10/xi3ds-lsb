-- (2026-12-13) HATE_LT / HATE_GTE, ENEMY_NAMED / NOT_ENEMY_NAMED, ENEMY_MOVE: what a Rule Set takes and what squad.lua hands the
-- engine. The real squad.lua and squad_rulesets.lua on the stand-ins of test_squad_rule_notes.lua (its first section).
--   luajit test_squad_hate_name.lua <server folder>
local here = (arg[0] or ''):match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_rule_notes.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ 1%. a Stock set') or base:find('\n%-%- %-+ 1%. a Stock set'), 'test_squad_rule_notes.lua: the first section was not found')
local body = [==[
-- the numbers of squad_enemy_name.h HashName (squad_enemy_name_tests.cpp has the same ones)
check(R.nameHash('MA') == 9179, 'the engine\'s number for a name')
check(R.nameHash('SELHTEUS') == R.nameHash(R.plainName("Selh'teus")), 'plain first')
check(R.nameHash("Selh'teus") == nil and R.nameHash('') == nil and R.nameHash(nil) == nil and R.nameHash('123') == nil, 'only a plain name with a letter')

local function problems(cond)
    local list = R.setProblems({ format = R.SET_FORMAT, version = R.VERSION, id = 'x', name = 'X', job = 'MNK', num = 1, rules = { { target = 'SELF', cond = cond, action = { 'ja', 'DODGE' } } } })
    return table.concat(list or {}, ' / ')
end
check(problems({ 'HATE_LT', 80 }):find('needs the updated map server', 1, true) ~= nil, 'an older map server: refused with the reason - ' .. problems({ 'HATE_LT', 80 }))
SquadHateNameEngine = function() return 1 end
for _, c in ipairs({ { 'HATE_LT', 80 }, { 'HATE_GTE', 100 }, { 'ENEMY_NAMED', 'MAAT' }, { 'NOT_ENEMY_NAMED', 'GOBLIN_THUG' }, { 'ENEMY_MOVE', 'HUNDRED_FISTS' } }) do
    check(problems(c) == '', c[1] .. ' is taken - ' .. problems(c))
end
for _, c in ipairs({ { 'HATE_LT', 0 }, { 'HATE_GTE', 101 }, { 'ENEMY_NAMED' }, { 'ENEMY_NAMED', 'Maat' }, { 'ENEMY_MOVE', 12 }, { 'HATE_LT', 80, of = 'ENEMY' } }) do
    check(problems(c) ~= '', c[1] .. ' ' .. tostring(c[2]) .. ' is refused')
end

-- into the engine
local set = { name = 'x', job = 'MNK', num = 3, rules = {
    { target = 'SELF', cond = { 'ENEMY_MOVE', 'HUNDRED_FISTS' }, action = { 'ja', 'DODGE' } },
    { target = 'SELF', conds = { { 'ENEMY_NAMED', 'MAAT' }, { 'HATE_GTE', 80 } }, action = { 'ja', 'FOCUS' } },
} }
local t = entity(xi.objType.TRUST, { id = 301, level = 75, job = xi.job.MNK, name = 'Mate' })
t.master = owner
t:setLocalVar('SQUAD_ID', 7)
local saved = R.forMob
R.forMob = function()
    return { num = 3, name = set.name, job = set.job, total = #set.rules, rules = R.usableRules(set, { job = xi.job.MNK, level = 75, subJob = 0, subLevel = 0, owner = owner }) }
end
local ok, err = pcall(H.squadSpawn, t)
R.forMob = saved
check(ok, 'squadSpawn runs - ' .. tostring(err))
check(#t.gambits == 2, 'both rules went in - ' .. #t.gambits)
local seen = {}
local function walk(v) if type(v) == 'table' then if type(v[1]) == 'number' and v[2] ~= nil and type(v[2]) == 'number' then seen[v[1] .. '=' .. v[2]] = true end for _, x in pairs(v) do walk(x) end end end
for _, g in ipairs(t.gambits) do walk(g.condition) end
check(seen[ai.c.ENEMY_MOVE .. '=' .. R.nameHash('HUNDRED_FISTS')], 'the move as its number')
check(seen[ai.c.ENEMY_NAMED .. '=' .. R.nameHash('MAAT')] and seen[ai.c.HATE_GTE .. '=80'], 'the monster as its number, the hate as it is')
check(ai.c.HATE_LT == 86 and ai.c.HATE_GTE == 87 and ai.c.ENEMY_NAMED == 88 and ai.c.NOT_ENEMY_NAMED == 89 and ai.c.ENEMY_MOVE == 90, 'the numbers of G_CONDITION')

realPrint(string.format('%d checks passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]
local chunk = assert((loadstring or load)(base:sub(1, cut) .. '\n' .. body, '@test_squad_hate_name.lua'))
chunk(...)
