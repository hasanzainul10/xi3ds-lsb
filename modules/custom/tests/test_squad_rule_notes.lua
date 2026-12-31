-- What each rule of a member is doing now (2026-12-13): squad_rule_notes.lua, how squad.lua tells it which engine rule is
-- which row, and its short lines for the Gambits editor. The real squad.lua, squad_rulesets.lua and squad_default_sets.lua run
-- on stand-ins (as in test_squad_stock_sets.lua); the engine's own notes come from a stand-in getGambitReports.
--
--   luajit test_squad_rule_notes.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_rule_notes.lua <server folder>')
local LUA = SERVER .. '/modules/custom/lua'
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r\n', '\n')) end
local function has(text, needle) return text:find(needle, 1, true) ~= nil end

local realPrint, LOG = print, {}
print = function(...)
    local parts = {}
    for i = 1, select('#', ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    LOG[#LOG + 1] = table.concat(parts, '\t')
end

-- ---------------------------------------------------------------- the server bits squad.lua needs, with its real names
dofile(SERVER .. '/scripts/globals/gambits.lua')
xi = { module = { registerCommand = function() end }, objType = { PC = 1, TRUST = 2, MOB = 3 },
       animation = { NONE = 0, ATTACK = 1, HEALING = 33 }, settings = { map = { EXP_RATE = 1 }, main = {} } }
setmetatable(xi, { __index = function(t, k) local v = setmetatable({}, { __index = function() return 0 end }) rawset(t, k, v) return v end })
dofile(SERVER .. '/scripts/enum/effect.codegen.lua')
dofile(SERVER .. '/scripts/enum/mob_mod.codegen.lua')
dofile(SERVER .. '/scripts/enum/magic.lua')
dofile(SERVER .. '/scripts/enum/job_ability.codegen.lua')
-- (2026-12-11) the Phoenix update moved enums into generated files (xi.magic.spellFamily, xi.magic.spell ...): every
-- scripts/enum/*.codegen.lua is loaded, so the rule build finds them (before, squadSpawn stopped at squad.lua's spellFamily)
do
    local dir = (SERVER .. '/scripts/enum'):gsub('/', package.config:sub(1, 1))
    local listing = io.popen(package.config:sub(1, 1) == '\\' and ('dir /b "' .. dir .. '\\*.codegen.lua" 2>nul') or ('ls -1 "' .. dir .. '" 2>/dev/null'))
    for name in listing:lines() do
        if name:match('%.codegen%.lua$') then
            local chunk = loadfile(SERVER .. '/scripts/enum/' .. name)
            if chunk then
                pcall(chunk)
            end
        end
    end

    listing:close()
end
xi.trust = { movementType = { NO_MOVE = -1, NON_COMBAT = -2, MELEE = 0, MID_RANGE = 6, LONG_RANGE = 12 } }
xi.ecosystem = { DRAGON = 9, UNDEAD = 18, ARCANA = 3 }
xi.immunity = setmetatable({}, { __index = function(_, k) return type(k) == 'string' and 1 or nil end })
xi.job = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BST = 9, BRD = 10, RNG = 11, SAM = 12, NIN = 13,
           DRG = 14, SMN = 15, BLU = 16, COR = 17, PUP = 18 }
for _, e in ipairs({ 'SquadCondSubjectEngine', 'SquadEcosystemEngine', 'SquadNotEcoEngine', 'SquadHealerEngine', 'SquadRoleCondEngine',
                     'SquadRoleNotEngine', 'SquadLogicEngine', 'SquadRoleFilterEngine', 'SquadCorEngine', 'SquadPactEngine',
                     'SquadItemEngine', 'SquadAlsoOocEngine', 'SquadStatusTierEngine', 'SquadJobExpansionEngine',
                     'SquadDmgTakeEngine', 'SquadFeedbackEngine', 'SquadPartyCountHp', 'SquadGambitsBatchEngine',
                     'SquadWsRuleEngine', 'SquadRuleNoteEngine', 'SquadSataStackEngine', 'SquadPetRuleEngine', 'SquadWsOnlyRulesEngine', 'SquadFallenEngine' }) do
    _G[e] = function() return 1 end
end
SquadOwnerMerit = function() return 0 end
GetSystemTime = os.time
GetAbility = function(id) return { id = id } end
Module = { new = function() return { addOverride = function() end } end }
package.preload['modules/module_utils'] = function() return true end
for _, name in ipairs({ 'squad_starter_gear', 'squad_rulesets', 'squad_ability_rules', 'squad_ja_jobs_data', 'squad_jobs',
                        'squad_default_sets', 'squad_summoner', 'squad_rule_notes' }) do
    package.preload['modules/custom/lua/' .. name] = function() return dofile(LUA .. '/' .. name .. '.lua') end
end
package.preload['modules/custom/lua/squad_rulesets_data'] = function() error("module 'modules/custom/lua/squad_rulesets_data' not found") end
GetSquad = function() return {} end
SetSquadEquip, UnlockSquadItem = function() end, function() end
GetSquadItemInfo = function() return { valid = false } end
BuildStarterGear = function() return {} end
GetSquadUnlocks = function() return {} end

__SQUAD_TEST = {}
assert(loadfile(LUA .. '/squad.lua'))()
local H = assert(__SQUAD_TEST.hooks, 'squad.lua without test hooks')
local R = require('modules/custom/lua/squad_rulesets')
local J = require('modules/custom/lua/squad_jobs')
local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }

local function entity(kind, opts)
    local e = { kind = kind, vars = {}, cv = {}, level = opts.level or 1, id = opts.id or 100, printed = {}, mobMods = {}, gambits = {}, mods = {} }
    function e:getObjType() return self.kind end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getCharVar(k) return self.cv[k] or 0 end
    function e:setCharVar(k, v) self.cv[k] = v end
    function e:getMainLvl() return self.level end
    function e:getMainJob() return opts.job or 1 end
    function e:getSubJob() return opts.sub or 0 end
    function e:getSubLvl() return opts.subLevel or 0 end
    function e:getID() return self.id end
    function e:getName() return opts.name or 'Tester' end
    function e:getPacketName() return opts.name or 'Tester' end
    function e:getMaster() return self.master end
    function e:printToPlayer(text) self.printed[#self.printed + 1] = text end
    function e:isAlive() return true end
    function e:getMobMod(id) return self.mobMods[id] or 0 end
    function e:setMobMod(id, v) if id ~= nil then self.mobMods[id] = v end end
    function e:addMod(id, v) self.mods[#self.mods + 1] = { id, v } end
    function e:addGambit(target, condition, action, retry)
        local id = 'g' .. self.id .. '-' .. (#self.gambits + 1)
        self.gambits[#self.gambits + 1] = { id = id, target = target, condition = condition, action = action, retry = retry }
        return id
    end
    function e:setAutoAttackEnabled(on) self.autoAttack = on end
    function e:getPartyWithTrusts() return {} end
    return setmetatable(e, { __index = function() return function() return 0 end end })
end
local owner = entity(xi.objType.PC, { level = 75, id = 4, name = 'Owner' })
local function call(job, level, sub, subLevel, mateId)
    local t = entity(xi.objType.TRUST, { level = level, job = xi.job[job], sub = sub and xi.job[sub] or 0, subLevel = subLevel or 0, name = 'Mate' })
    t.master = owner
    t:setLocalVar('SQUAD_ID', mateId or 7)
    local okSpawn, err = pcall(H.squadSpawn, t)
    check(okSpawn, job .. ' ' .. level .. ': squadSpawn runs - ' .. tostring(err))
    return t
end
local N = assert(xi.squad.ruleNotes, 'squad.lua did not load squad_rule_notes.lua')
check(N == require('modules/custom/lua/squad_rule_notes'), 'squad.lua keeps the module')
check(N.ready() == true, 'the map server has the notes')

-- what the engine would answer: by the index the rule was put in with
local function reports(t, byIndex)
    function t:getGambitReports()
        local out = {}
        for i, g in ipairs(self.gambits) do
            local r = { id = g.id, reason = 0, detail = 0, wait = 0 }
            for k, v in pairs(byIndex[i] or {}) do r[k] = v end
            out[#out + 1] = r
        end

        return out
    end
end

-- ---------------------------------------------------------------- 1. a Stock set: every row has its place
do
    local war = call('WAR', 75)
    reports(war, { [1] = { reason = 7, group = 0, checked = 1 }, [2] = { reason = 1, used = 3, target = 'Mandragora', checked = 0 } })
    local now = N.read(war)
    local stock = R.stockSet('WAR')
    check(now ~= nil and now.total == #stock.rules and #now.rows == #stock.rules, 'one entry per row of the whole Stock set, the rows left out too')
    check(now.looked == 0, 'seconds since the engine looked: the freshest rule')
    local left, used = 0, nil
    for _, e in ipairs(now.rows) do
        if e.state == N.LEFT_OUT then left = left + 1 end
        if e.used then used = e end
    end
    check(left + #war.gambits == now.total, 'a Warrior without a sub job: the rows it cannot use are "left out", every other one was put in')
    check(used and used.used == 3 and used.target == 'Mandragora' and used.state == 1, 'the row used: when and on whom')
    check(now.rows[2].state == 7 and now.rows[2].arg == 1, 'a condition that does not hold: which one - ' .. tostring(now.rows[2].arg))
end

-- ---------------------------------------------------------------- 2. rows, "or" groups and Sneak + Trick Attack + weapon skill
local function install(id, set, opts)
    local t = entity(xi.objType.TRUST, { id = id, level = 75, job = opts.job, sub = opts.sub, subLevel = 37, name = 'Mate' })
    t.master = owner
    t:setLocalVar('SQUAD_ID', 7)
    local saved = R.forMob
    R.forMob = function()
        local usable = R.usableRules(set, { job = opts.job, level = 75, subJob = opts.sub or 0, subLevel = 37, owner = owner })
        return { num = 3, name = set.name, job = set.job, total = #set.rules, rules = usable }
    end
    local ok, err = pcall(H.squadSpawn, t)
    R.forMob = saved
    check(ok, 'squadSpawn runs - ' .. tostring(err))
    return t
end
local SET = { name = 'x', job = 'THF', num = 3, rules = {
    { target = 'SELF', cond = { 'ALWAYS' }, action = { 'ja', 'BENEDICTION' } },                                   -- 1: not a Thief's
    { target = 'SELF', conds = { { 'HPP_LT', 50 }, { 'MPP_LT', 20, orPrev = true }, { 'TP_GTE', 500 } }, action = { 'ja', 'FLEE' }, retry = 20 }, -- 2
    { on = false, target = 'SELF', cond = { 'ALWAYS' }, action = { 'ja', 'HIDE' } },                               -- 3: off
    { target = 'TARGET', cond = { 'TP_GTE', 1000, of = 'SELF' }, action = { 'sata', 'BEST' } },                   -- 4: three engine rules
    { target = 'TARGET', cond = { 'ALWAYS' }, action = { 'ja', 'STEAL' } },                                        -- 5
} }
do
    local t = install(201, SET, { job = xi.job.THF })
    local first = t.gambits[1]
    check(#t.gambits == 5, 'Flee, the three of Sneak + Trick Attack, Steal - ' .. #t.gambits)
    check(first and first.action[3] == xi.jobAbility.FLEE, 'the first one put in is row 2')
    reports(t, { [1] = { reason = 7, group = 1 },
                 [2] = { reason = 1, used = 40, target = 'Crab' }, [3] = { reason = 10, detail = 2, used = 12, target = 'Crab' }, [4] = { reason = 9, detail = 3 },
                 [5] = { reason = 11, detail = 2 } })
    local rows = N.read(t).rows
    check(rows[1].state == N.LEFT_OUT, 'row 1 (Benediction on a Thief): left out')
    check(rows[2].state == 7 and rows[2].arg == 3, 'row 2: the second part of "(HP or MP) and TP" is its THIRD condition - ' .. tostring(rows[2].arg))
    check(rows[3].state == N.LEFT_OUT, 'row 3 is off: not put in (the editor shows nothing for a rule that is off)')
    check(rows[4].state == 9 and rows[4].arg == N.DETAIL.TP, 'row 4: the state is the weapon skill\'s, not the abilities\'')
    check(rows[4].used == 12 and rows[4].target == 'Crab', 'row 4: last used is the latest of the three')
    check(rows[5].state == N.REFUSED and rows[5].arg == N.DETAIL.RECAST, 'row 5: still recharging is said before "waits its turn"')
    reports(t, { [1] = { reason = 7, group = 0, wait = 14, used = 6, target = 'Mate' } })
    rows = N.read(t).rows
    check(rows[2].state == N.WAIT and rows[2].arg == 14 and rows[2].used == 6, 'the rule\'s own wait is said first, with the seconds left')
    reports(t, { [1] = { reason = 7, group = 5 } })
    check(N.read(t).rows[2].arg == 0, 'a part without a number of its own: no condition named')

    local again = dofile(LUA .. '/squad_rule_notes.lua')
    check(again.read(t) ~= nil and #again.read(t).rows == 5, 'the file loaded again (!squad reload): the members out are still known')

    -- the same member called again with the Stock set or with nothing
    N.start(t, nil)
    check(N.read(t) == nil, 'a member whose set is gone: nothing known')
    local savedEngine = SquadRuleNoteEngine
    SquadRuleNoteEngine = nil
    local old = install(202, SET, { job = xi.job.THF })
    check(#old.gambits == 5 and N.read(old) == nil and N.ready() == false, 'an older map server: the rules go in as before, nothing is read')
    SquadRuleNoteEngine = savedEngine
end

-- ---------------------------------------------------------------- 3. the lines for the editor
do
    check(N.entry({ row = 3, state = 6, arg = 0 }) == '3:6', 'a plain entry')
    check(N.entry({ row = 3, state = 7, arg = 2 }) == '3:7:2', 'with its argument')
    check(N.entry({ row = 3, state = 1, arg = 0, used = 12.9, target = 'Crab_King' }) == '3:1:0:12:Crab King', 'used: seconds and name')
    check(N.entry({ row = 3, state = 1, arg = 0, used = 5e9, target = 'A;b:c|d,e%' }) == '3:1:0:9999:Abcde', 'the separators never get into a name')
    local rows = {}
    for i = 1, 32 do rows[i] = { row = i, state = 10, arg = 2, used = 9999, target = 'Twenty Four Letters Long' } end
    local lines, n = N.lines(rows, 125), 0
    for _, line in ipairs(lines) do
        check(#line <= 125, 'a line fits - ' .. #line)
        for _ in line:gmatch('[^;]+') do n = n + 1 end
    end
    check(n == 32 and #lines <= 11, '32 rules with everything: all there, ' .. #lines .. ' lines')
    for i = 1, 32 do rows[i] = { row = i, state = 7, arg = 1 } end
    check(#N.lines(rows, 125) == 2, '32 rules that wait for a condition: 2 lines - ' .. #N.lines(rows, 125))
end

realPrint(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
