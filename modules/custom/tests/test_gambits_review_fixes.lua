-- (2026-12-26) the Lua parts of the Gambits review: "Sneak + Trick Attack, then WS" with conditions while alliances are off, a gear
-- set's new name only in its owner's Rule Sets, the revision without the modes' gear, Erase only on what it can remove, whose
-- merits "Check" counts. The real squad.lua and squad_rulesets.lua on the stand-ins of test_squad_rule_notes.lua (its first section).
--   luajit test_gambits_review_fixes.lua <server folder>
local here = (arg[0] or ''):match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_rule_notes.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ 1%. a Stock set') or base:find('\n%-%- %-+ 1%. a Stock set'), 'test_squad_rule_notes.lua: the first section was not found')
local body = [==[
-- ---------------------------------------------------------------- 1. SATA with conditions, alliances off
local ALLY = false
xi.squad.alliancesOn = function() return ALLY end
SquadJaReadyEngine = function() return 1 end
local function kinds(conds)
    local rows = R.expandRules({ { id = 'r1', on = true, target = 'SELF', conds = conds, action = { 'sata', 'BEST' } } })
    local t = entity(xi.objType.TRUST, { id = 302, level = 75, job = xi.job.THF, name = 'Mate' })
    t.master = owner
    local out = {}
    for _, row in ipairs(rows) do
        if R.gateMarks(t, row, {}) ~= false then
            out[#out + 1] = tostring(row.action[2])
        end
    end
    return #rows, #out
end
for _, on in ipairs({ false, true }) do
    ALLY = on
    local label = on and 'alliances on' or 'alliances off'
    for n, conds in ipairs({ { { 'TP_GTE', 1000 } }, { { 'TP_GTE', 1000 }, { 'HPP_GTE', 50 } }, { { 'TP_GTE', 1000 }, { 'JA_READY', 'SNEAK_ATTACK' } },
                             { { 'TP_GTE', 1000 }, { 'HPP_GTE', 50 }, { 'MPP_GTE', 0 } } }) do
        local rows, kept = kinds(conds)
        check(rows == 3 and kept == 3, string.format('%s, case %d: all three rows are kept (%d of %d)', label, n, kept, rows))
    end
end
ALLY = false
local five = {}
for i = 1, 5 do five[i] = { 'HPP_LT', 40 + i } end
local t = entity(xi.objType.TRUST, { id = 303, level = 75, job = xi.job.WAR, name = 'Mate' })
check(R.gateMarks(t, { id = 'r', on = true, target = 'SELF', conds = five, action = { 'ja', 'BERSERK' } }, {}) == false, 'a saved rule with five conditions is still left out while alliances are off')

-- ---------------------------------------------------------------- 2. the store: new names and revisions
local St = dofile(LUA .. '/squad_rulesets_store.lua')
local files = {}
St.recover = function() end
St.readRaw = function() return files.raw end
St.write = function(raw) files.raw = raw files.writes = (files.writes or 0) + 1 return true end
local function set(num, own, job)
    return { num = num, id = 's' .. num, name = 'Set ' .. num, job = job or 'WHM', owner = own, gear = { fight = 'TP' }, rules = { { id = 'r1', gs = 'tp', gss = 'TP' } } }
end
files.raw = { sets = { set(1, 4), set(2, 999), set(3, nil), set(4, 4, 'RDM') } }
check(St.renameGearSet('WHM', 'TP', 'Melee', 4) == 3, 'three places of the owner\'s set are changed')
local s = files.raw.sets
check(s[1].gear.fight == 'Melee' and s[1].rules[1].gs == 'Melee' and s[1].rules[1].gss == 'Melee', 'its own set follows')
check(s[2].gear.fight == 'TP' and s[2].rules[1].gs == 'tp', 'another character\'s set does not')
check(s[3].gear.fight == 'TP' and s[4].gear.fight == 'TP', 'nor one without an owner, nor another job\'s')
check(St.renameGearSet('WHM', 'Melee', 'X') == 0, 'no character: nothing is changed')
local asked
package.loaded['modules/custom/lua/squad_rulesets_store'] = { renameGearSet = function(...) asked = { ... } return 1 end }
local okName, errName = pcall(R.renameGearSet, owner, xi.job.WHM, 'A', 'B')
check(okName and asked ~= nil and asked[4] == 4, 'squad_rulesets.lua hands on who renamed it - ' .. tostring(errName))

local a, b = set(1, 4), set(1, 4)
b.gear = { idle = 'Cloak' }
check(St.rev(a) == St.rev(b), 'the modes\' gear is not in the revision')
b.gear = nil
check(St.rev(a) == St.rev(b), '... nor is having none')
check(a.gear.fight == 'TP', 'asking for it changes nothing in the set')
b.rules[1].gs = 'other'
check(St.rev(a) ~= St.rev(b), 'a rule\'s change is')

-- ---------------------------------------------------------------- 3. Erase
local S = dofile(LUA .. '/squad_smart.lua')
local flag = xi.effectFlag.ERASABLE
local function target(effects)
    return { getID = function() return 9 end, hasStatusEffect = function() return false end,
        hasStatusEffectByFlag = function() return #effects > 0 end,
        getStatusEffect = function() return nil end,
        getStatusEffects = function()
            local list = {}
            for i, ms in ipairs(effects) do list[i] = { hasEffectFlag = function(_, fl) return fl == flag end, getDuration = function() return ms end } end
            return list
        end }
end
local caster = entity(xi.objType.PC, { level = 75 })
local other
for i, ail in ipairs(S.AILMENTS or {}) do if ail.erasable then other = 2 ^ (i - 1) end end
if other ~= nil then
    check(#S.cleanse(caster, target({ 60000 }), other) == 1, 'an ailment that ends: Erase')
    check(#S.cleanse(caster, target({ 0 }), other) == 0, 'one without a duration: not Erase, again and again')
    check(#S.cleanse(caster, target({ 0, 60000 }), other) == 1, 'both: Erase')
    check(#S.cleanse(caster, target({}), other) == 0, 'none: nothing')
else
    check(false, 'squad_smart.lua has its list of ailments (S.AILMENTS)')
end

-- ---------------------------------------------------------------- 4. Check: whose merits
local G = dofile(LUA .. '/gambits_squad.lua')
local mateBody = entity(xi.objType.TRUST, { id = 500, level = 75, job = xi.job.WAR, name = 'Mira' })
mateBody:setLocalVar('SQUAD_ID', 7)
owner.getPartyWithTrusts = function() return { mateBody } end
GetSquad = function() return { { slot = 1, id = 7, name = 'Mira', mjob = xi.job.WAR, sjob = 0, jobs = {} } } end
local seen
local realR = package.loaded['modules/custom/lua/squad_rulesets']
local fake = setmetatable({ load = function() return { byNum = { [3] = { num = 3, rules = {} } }, sets = {} } end,
    usableRules = function(_, m) seen = m.owner return {}, {} end }, { __index = realR })
package.loaded['modules/custom/lua/squad_rulesets'] = fake
package.loaded['modules/custom/lua/squad_ability_rules'] = { meritHolder = function(_, who) return who end }
pcall(G.handle, owner, 'chk 1 1 3')
check(seen == mateBody, 'the check counts the merits the build of its rules counts - ' .. tostring(seen) .. ' ' .. tostring(owner.printed[#owner.printed]))

realPrint(string.format('test_gambits_review_fixes: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]
local chunk = assert((loadstring or load)(base:sub(1, cut) .. '\n' .. body, '@test_gambits_review_fixes.lua'))
chunk(...)
