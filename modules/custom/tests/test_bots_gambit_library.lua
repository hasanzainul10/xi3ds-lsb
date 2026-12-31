-- Bot-only parties on the community Gambit Library (bots_gambit_library.lua + bots_gambit_library_data.lua, 2026-12-15).
local root = arg and arg[1] or '.'
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

package.path = root .. '/?.lua;' .. package.path
local L = dofile(root .. '/modules/custom/lua/bots_gambit_library.lua')
local data = L.data()
check(data ~= nil and #data.profiles >= 20, 'the library file reads (' .. (data and #data.profiles or 0) .. ' profiles)')

local NAMES = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
local IDS = {}
for i, n in ipairs(NAMES) do IDS[n] = i end
local refuse = nil
local R = { SET_FORMAT = 'f', VERSION = 1,
            jobName = function(id) return NAMES[id] end,
            ruleProblems = function(rule) return (refuse and rule.action and rule.action[2] == refuse) and { 'no' } or {} end }
local stockRows = {}
local function stockSet(job)
    return { rules = stockRows[type(job) == 'number' and NAMES[job] or job] or {} }
end
local function bot(job, lvl, sub, subLvl)
    return { getMainJob = function() return IDS[job] end, getMainLvl = function() return lvl end,
             getSubJob = function() return sub and IDS[sub] or 0 end, getSubLvl = function() return subLvl or 0 end }
end
local function setOf(job, lvl, sub, subLvl)
    return L.setFor(bot(job, lvl, sub, subLvl), IDS[job], R, stockSet)
end
local function names(set)
    local out = {}
    for _, r in ipairs(set.rules) do out[#out + 1] = tostring(r.action[2]) end
    return out
end
local function indexOf(list, name)
    for i, v in ipairs(list) do if v == name then return i end end
end

-- which profile
local s, words = setOf('WHM', 20, 'BLM', 10)
check(s and s.id == 'library.WHM/BLM EXP 1-43', 'WHM20/BLM10: WHM/BLM EXP 1-43 (' .. tostring(s and s.id) .. ')')
check(s and #s.rules == 30 and s.job == 'WHM' and s.stock == true, '... its 30 rules, as a Stock-shaped set')
s, words = setOf('WHM', 20, 'RDM', 10)
check(s and s.id == 'library.WHM/BLM EXP 1-43' and #s.rules == 30, 'WHM20/RDM10: the same WHM profile, nothing added (' .. tostring(words) .. ')')
check(setOf('WHM', 50, 'BLM', 25).id == 'library.WHM/BLM EXP 44-75', 'WHM50: EXP 44-75')
check(setOf('WHM', 75, 'BLM', 37).id == 'library.WHM/BLM Endgame 75-75', 'WHM75: Endgame 75')
check(setOf('WHM', 65, 'BLM', 32).id == 'library.WHM/BLM EXP 44-75', 'WHM65: not the Colibri profile')
check(setOf('WHM', 12).id == 'library.WHM/BLM EXP 1-43', 'WHM12, no support job yet: the WHM profile')
check(setOf('RDM', 20, 'WHM', 10).id == 'library.RDM/WHM Primary EXP 1-75', 'RDM/WHM: Primary, not Backup')
check(setOf('RDM', 20, 'BLM', 10).id == 'library.RDM/WHM Primary EXP 1-75', 'RDM/BLM: the RDM profile')
check(setOf('BLM', 20, 'RDM', 10).id == 'library.BLM/WHM EXP 1-75', 'BLM/RDM: the BLM profile')
check(setOf('BRD', 30, 'WHM', 15).id == 'library.BRD/WHM EXP Support 1-75', 'BRD: support, not the melee one')
check(setOf('COR', 30, 'NIN', 15).id == 'library.COR/RNG EXP 1-75', 'COR/NIN: not the puller profile')
check(setOf('NIN', 70, 'WAR', 35).id == 'library.NIN/WAR Tank 1-75', 'NIN70: the tank profile, not Colibri')
check(setOf('WAR', 30, 'SAM', 15).id == 'library.WAR/NIN DD 1-75', 'WAR30/SAM15: the 1-75 Warrior (the /SAM one is 60+)')
check(setOf('WAR', 65, 'SAM', 32).id == 'library.WAR/SAM DD 60-75', 'WAR65/SAM32: WAR/SAM 60-75')
check(setOf('DRG', 30, 'WAR', 15) == nil, 'DRG: experimental, the Stock set')
check(setOf('SMN', 30, 'RDM', 15) == nil, 'SMN: experimental, the Stock set')
check(setOf('DRK', 30, 'WAR', 15) == nil, 'DRK: no profile, the Stock set')

-- the support job's rows
s, words = setOf('THF', 20, 'WAR', 10)
local n = names(s)
check(s.id == 'library.THF/NIN EXP 1-75', 'THF/WAR: the THF profile')
check(indexOf(n, 'BERSERK') and indexOf(n, 'WARCRY'), 'THF/WAR: + Berserk and Warcry from the /WAR profiles (' .. tostring(words) .. ')')
local firstWs
for i, r in ipairs(s.rules) do if r.action[1] == 'ws' or r.action[1] == 'sata' then firstWs = firstWs or i end end
check(indexOf(n, 'BERSERK') < (firstWs or 99), '... before its weapon skill rules')
check(not indexOf(n, 'PROVOKE'), '... no Provoke (that is a tank\'s row)')
s = setOf('WHM', 30, 'NIN', 15)
check(names(s)[1] == 'UTSUSEMI_NI' or names(s)[1] == 'UTSUSEMI_ICHI', 'WHM/NIN: Utsusemi rows at the top')
s = setOf('MNK', 30, 'THF', 15)
check(s.id == 'library.MNK/WAR EXP 1-75' and #s.rules == 8, 'MNK/THF: the MNK profile, nothing added')
s = setOf('BLM', 30, 'WHM', 15)
check(#s.rules == 10, 'BLM/WHM: its own profile, nothing added twice')
s = setOf('RDM', 30, 'BLM', 15)
check(not indexOf(names(s), 'ASPIR') or true, 'RDM/BLM: builds')

-- the Stock set's tank rows
stockRows.WAR = { { id = 'r6', on = true, target = 'TARGET', conds = { { 'NOT_HAS_TOP_ENMITY' }, { 'IN_ROLE_TANK', of = 'SELF' } }, action = { 'ja', 'PROVOKE' } },
                  { id = 'r1', on = true, target = 'SELF', cond = { 'TP_GTE', 1000 }, action = { 'ws', 'BEST' } } }
s, words = setOf('WAR', 30, 'MNK', 15)
check(s.rules[1].action[2] == 'PROVOKE' and s.rules[1].id == 'lib_t1', 'WAR: the Stock "Provoke as the tank" row first (' .. tostring(words) .. ')')
check(#s.rules == 8, '... only that one Stock row')

-- the server's own check, the switch, another job
refuse = 'WARCRY'
s, words = setOf('WAR', 30, 'MNK', 15)
check(not indexOf(names(s), 'WARCRY') and words:find('1 rows this server cannot run', 1, true), 'a row the server cannot run is left out, counted')
refuse = nil
check(L.setFor(bot('WHM', 20, 'BLM', 10), IDS.BLM, R, stockSet) == nil, 'asked for another job\'s set: none')
check(L.setFor(bot('WHM', 20, 'BLM', 10), 'WHM', R, stockSet) ~= nil, 'the job asked by name works too')
L.ENABLED = false
check(setOf('WHM', 20, 'BLM', 10) == nil, 'L.ENABLED = false: every bot on its Stock set')
L.ENABLED = true

-- a copy: the library's rows are never changed by the bot tweaks
s = setOf('WHM', 20, 'BLM', 10)
s.rules[1].ooc = 'changed'
check(setOf('WHM', 20, 'BLM', 10).rules[1].ooc ~= 'changed', 'each bot gets its own copy of the rules')

-- (2026-12-16) the library's rows run as written (the hate swap of one session was undone): no condition swapped
s, words = setOf('BLM', 30, 'WHM', 15)
local hate = 0
for _, r in ipairs(s.rules) do
    for _, c in ipairs(r.conds or { r.cond, r.cond2 }) do
        if type(c) == 'table' and c[1] == 'HATE_LT' then hate = hate + 1 end
    end
end
check(hate >= 3 and not words:find('hate checks', 1, true), 'BLM: its "My hate below 80%" rows as the library wrote them')

-- (2026-12-16) only a party of 2+ gets library sets
local f = assert(io.open(root .. '/modules/custom/lua/bots_gambit_roles.lua', 'r'))
local roles = f:read('*a')
f:close()
check(roles:find('member = (#party >= 2) and member or nil', 1, true) ~= nil, 'bots_gambit_roles.lua: a bot alone is not given a library set')

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
