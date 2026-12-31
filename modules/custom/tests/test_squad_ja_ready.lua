-- (2026-12-16, Discord mark devlin) JA_READY: "Sneak Attack is ready". What a Rule Set takes, what squad.lua hands the engine,
-- and the SATA rule written out with it (squad_rulesets.lua R.expandRules: "ready, or its effect is on" on every row). The real
-- squad.lua and squad_rulesets.lua on the stand-ins of test_squad_rule_notes.lua (its first section).
--   luajit test_squad_ja_ready.lua <server folder>
local here = (arg[0] or ''):match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_rule_notes.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ 1%. a Stock set') or base:find('\n%-%- %-+ 1%. a Stock set'), 'test_squad_rule_notes.lua: the first section was not found')
local body = [==[
xi.jobAbility = xi.jobAbility or {}
xi.jobAbility.SNEAK_ATTACK, xi.jobAbility.TRICK_ATTACK, xi.jobAbility.BERSERK = xi.jobAbility.SNEAK_ATTACK or 64, xi.jobAbility.TRICK_ATTACK or 66, xi.jobAbility.BERSERK or 15

local function problems(rule, job)
    local list = R.setProblems({ format = R.SET_FORMAT, version = R.VERSION, id = 'x', name = 'X', job = job or 'WAR', num = 1, rules = { rule } })
    return table.concat(list or {}, ' / ')
end

local berserk = { target = 'SELF', cond = { 'JA_READY', 'BERSERK' }, action = { 'ja', 'BERSERK' } }
check(problems(berserk):find('needs the updated map server (xi_map, 2026-12-16)', 1, true) ~= nil, 'an older map server: refused with the reason - ' .. problems(berserk))
SquadJaReadyEngine = function() return 1 end
check(R.jaReadyReady(), 'the marker is seen')
check(problems(berserk) == '', 'JA_READY BERSERK is taken - ' .. problems(berserk))
check(problems({ target = 'SELF', cond = { 'JA_READY' }, action = { 'ja', 'BERSERK' } }) ~= '', 'JA_READY without an ability is refused')
check(problems({ target = 'SELF', cond = { 'JA_READY', 'BERSERK', of = 'ENEMY' }, action = { 'ja', 'BERSERK' } }) ~= '', 'JA_READY takes no subject')
check(R.CONDITIONS.JA_READY == 'ja' and R.SUBJECTLESS.JA_READY == true, 'a job ability argument, no subject (as JA_ON_COOLDOWN)')
check(ai.c.JA_READY == 91, 'the number of G_CONDITION (gambits_container.h) - ' .. tostring(ai.c.JA_READY))

-- the SATA rule: "Sneak Attack is ready" holds the rule; after the use, its effect being on holds it (an "or")
local sata = { target = 'SELF', conds = { { 'TP_GTE', 1000 }, { 'JA_READY', 'SNEAK_ATTACK' } }, action = { 'sata', 'BEST' } }
local rows = R.expandRules({ sata })
check(#rows == 3, 'three rows - ' .. #rows)
for i, row in ipairs(rows) do
    local found = false
    for j, c in ipairs(row.conds) do
        if c[1] == 'JA_READY' and c[2] == 'SNEAK_ATTACK' then
            local nxt = row.conds[j + 1]
            found = nxt ~= nil and nxt[1] == 'STATUS' and nxt[2] == 'SNEAK_ATTACK' and nxt.orPrev == true
        end
    end
    check(found, 'row ' .. i .. ' (' .. tostring(row.action[2]) .. '): "Sneak Attack ready, or Sneak Attack on"')
end
local other = R.expandRules({ { target = 'SELF', conds = { { 'TP_GTE', 1000 }, { 'JA_READY', 'BERSERK' } }, action = { 'sata', 'BEST' } } })
local extra = 0
for _, row in ipairs(other) do
    for _, c in ipairs(row.conds) do
        extra = extra + ((c[1] == 'STATUS' and c.orPrev) and 1 or 0)
    end
end
check(extra == 0, 'another ability: nothing added')
check(R.expandRules({ berserk })[1] == berserk, 'a rule that is not SATA: as it is')

-- into the engine: the ability as its id
local set = { name = 'x', job = 'WAR', num = 3, rules = { berserk } }
local t = entity(xi.objType.TRUST, { id = 302, level = 75, job = xi.job.WAR, name = 'Mate' })
t.master = owner
t:setLocalVar('SQUAD_ID', 7)
local saved = R.forMob
R.forMob = function()
    return { num = 3, name = set.name, job = set.job, total = #set.rules, rules = R.usableRules(set, { job = xi.job.WAR, level = 75, subJob = 0, subLevel = 0, owner = owner }) }
end
local ok, err = pcall(H.squadSpawn, t)
R.forMob = saved
check(ok, 'squadSpawn runs - ' .. tostring(err))
local seen = {}
local function walk(v) if type(v) == 'table' then if type(v[1]) == 'number' and type(v[2]) == 'number' then seen[v[1] .. '=' .. v[2]] = true end for _, x in pairs(v) do walk(x) end end end
for _, g in ipairs(t.gambits or {}) do walk(g.condition) end
check(seen[ai.c.JA_READY .. '=' .. xi.jobAbility.BERSERK], 'JA_READY with the ability\'s id')

realPrint(string.format('%d checks passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]
local chunk = assert((loadstring or load)(base:sub(1, cut) .. '\n' .. body, '@test_squad_ja_ready.lua'))
chunk(...)
