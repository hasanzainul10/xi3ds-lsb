-- Squad ability rules (2026-11-29, Art-Machine: "Frequent R0 suddenly"): a squad mate never uses Call Beast or Bestial
-- Loyalty, as main or as sub job; every other Beastmaster ability keeps its old answer. No server, no database.
--   luajit test_squad_call_beast_rules.lua <server>/modules/custom/lua <server>/scripts/enum/job_ability.lua
local LUA, JA_ENUM = arg[1], arg[2]
assert(LUA and JA_ENUM, 'usage: test_squad_call_beast_rules.lua <lua folder> job_ability.lua')

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function has(text, needle) return tostring(text):find(needle, 1, true) ~= nil end

local LOG = {}
print = function(...) local p = {} for i = 1, select('#', ...) do p[#p + 1] = tostring((select(i, ...))) end LOG[#LOG + 1] = table.concat(p, '\t') end

xi = { objType = { PC = 1, TRUST = 2 } }
dofile(JA_ENUM)
package.preload['modules/custom/lua/squad_ja_jobs_data'] = function() return dofile(LUA .. '/squad_ja_jobs_data.lua') end
local A = dofile(LUA .. '/squad_ability_rules.lua')

local BST, WAR = 9, 1
local function mate(job, level, subJob, subLevel) return { job = job, level = level, subJob = subJob or 0, subLevel = subLevel or 0 } end

-- refused, as main job and as sub job, at any level
for _, case in ipairs({ { mate(BST, 75), 'BST 75' }, { mate(BST, 23), 'BST 23' }, { mate(WAR, 75, BST, 37), 'WAR/BST' } }) do
    for _, ja in ipairs({ 'CALL_BEAST', 'BESTIAL_LOYALTY' }) do
        local why = A.reason(case[1], xi.jobAbility[ja], ja)
        check(why ~= nil and has(why, 'jug pet'), case[2] .. ' ' .. ja .. ' is refused with the jug pet reason (got ' .. tostring(why) .. ')')
    end
end

-- the other Beastmaster abilities are unchanged
check(A.reason(mate(BST, 75), xi.jobAbility.REWARD, 'REWARD') == nil, 'BST 75 Reward allowed')
check(A.reason(mate(BST, 75), xi.jobAbility.CHARM, 'CHARM') == nil, 'BST 75 Charm allowed')
check(A.reason(mate(BST, 75), xi.jobAbility.FAMILIAR, 'FAMILIAR') == nil, 'BST 75 Familiar (two-hour) allowed as main')
check(A.reason(mate(BST, 10), xi.jobAbility.REWARD, 'REWARD') ~= nil, 'BST 10 Reward still needs level 12')
-- other jobs unchanged
check(A.reason(mate(WAR, 75), xi.jobAbility.BERSERK, 'BERSERK') == nil, 'WAR 75 Berserk allowed')

-- allowGambit: only a player's squad mate is checked; a bot's profile (no player owner) is not
local function mob(job, level, masterType)
    local master = { getObjType = function() return masterType end }
    return { getMaster = function() return master end, getMainJob = function() return job end, getMainLvl = function() return level end,
             getSubJob = function() return 0 end, getSubLvl = function() return 0 end }
end
check(A.allowGambit(mob(BST, 75, xi.objType.PC), xi.jobAbility.CALL_BEAST) == false, 'allowGambit: a squad mate never gets Call Beast')
check(A.allowGambit(mob(BST, 75, xi.objType.PC), xi.jobAbility.REWARD) == true, 'allowGambit: a squad mate keeps Reward')
check(A.allowGambit(mob(BST, 75, xi.objType.TRUST), xi.jobAbility.CALL_BEAST) == true, 'allowGambit: no player owner, not checked (unchanged)')
local refusedLine = false
for _, line in ipairs(LOG) do
    if has(line, 'Ability rules: left out') and has(line, 'jug pet') then refusedLine = true end
end
check(refusedLine, 'the refusal is printed with its reason')

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
