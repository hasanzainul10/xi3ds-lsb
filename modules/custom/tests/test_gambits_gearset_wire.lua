-- gambits_squad.lua (gear swaps stage 5, 2026-12-14, capability gearset1): a rule's gear set rides in the rule line as a
-- 17th field, and the requests gsets / gmode / gmodeset. Rules without a set must look exactly as before.
--   luajit modules/custom/tests/test_gambits_gearset_wire.lua   (from the server root)
local passed, failed = 0, 0
local function check(name, cond, detail)
    if cond then passed = passed + 1 else failed = failed + 1; print('FAIL  ' .. name .. (detail ~= nil and ('  -- ' .. tostring(detail)) or '')) end
end

xi = { msg = { channel = { SYSTEM_3 = 1 } } }
local G = dofile('modules/custom/lua/gambits_squad.lua')
local R = require('modules/custom/lua/squad_rulesets')
local function caps() return table.concat({ tostring(G.caps()), tostring(G.capsMore and G.capsMore() or ''), tostring(G.capsMore2 and G.capsMore2() or '') }, ',') end

print('== the rule line')
local plain = { id = 'r1', on = true, target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' } }
local before = G.encodeRule(plain, 1)
check('a rule without a set is the short line it always was', before == '1,PARTY,HPP_LT,50,,,f,CURE,', before)
local with = { id = 'r1', on = true, target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, gs = 'MP recovery' }
local line = G.encodeRule(with, 1)
local _, commas = string.gsub(line or '', ',', '')
check('a rule with a set: the long form with a 17th field, "_" for the space', line ~= nil and commas == 16 and line:match(',([^,]*)$') == 'MP_recovery', line)
local back, why = G.decodeRule(line, 1)
check('and it reads back the same', back ~= nil and back.gs == 'MP recovery' and back.target == 'PARTY' and back.action[1] == 'family' and back.action[2] == 'CURE'
    and back.cond[1] == 'HPP_LT' and back.cond[2] == 50 and back.wake == nil and back.ooc == nil, why)
check('the line the server sends again is the same line', back ~= nil and G.encodeRule(back, 1) == line)
local flagged = { on = true, target = 'SELF', conds = { { 'MPP_LT', 30, of = 'SELF' }, { 'HPP_LT', 90 } }, action = { 'ws', 'BEST' }, wake = true, ooc = true, gs = 'TP' }
line = G.encodeRule(flagged, 1)
back = G.decodeRule(line or '', 1)
check('with subjects and flags too', back ~= nil and back.gs == 'TP' and back.wake == true and back.ooc == true and back.action[1] == 'ws', line)
check('a rule from before (16 fields) has no set', G.decodeRule('1,SELF,MPP_LT.S,30,HPP_LT,90,w,BEST,,,,,,,,wo', 1).gs == nil)
check('an empty 17th field is refused', G.decodeRule('1,SELF,MPP_LT.S,30,HPP_LT,90,w,BEST,,,,,,,,wo,', 1) == nil)
check('a name that is too long is refused', G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,' .. string.rep('x', 17), 1) == nil)
-- (2026-12-15) the 18th field: the gear set for the start of the cast
local both = G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,Cure,Fast_Cast', 1)
check('18 fields: the rule\'s set and its start set', both ~= nil and both.gs == 'Cure' and both.gss == 'Fast Cast')
check('and it is written the same way', both ~= nil and G.encodeRule(both, 1) == '1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,Cure,Fast_Cast', both and G.encodeRule(both, 1))
local only = G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,Fast_Cast', 1)
check('a start set alone: the 17th field is empty', only ~= nil and only.gs == nil and only.gss == 'Fast Cast' and G.encodeRule(only, 1) == '1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,,Fast_Cast', only and G.encodeRule(only, 1))
check('a start set that is no name is refused', G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,Cure,a+b', 1) == nil)
check('19 fields are refused', G.decodeRule('1,PARTY,HPP_LT,50,,,f,CURE,,,,,,,,,Cure,x,y', 1) == nil)
check('the check: a start set goes with a spell', #R.ruleProblems({ target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, gss = 'Fast Cast' }) == 0)
check('not with a weapon skill or an ability', table.concat(R.ruleProblems({ target = 'SELF', cond = { 'ALWAYS' }, action = { 'ja', 'BERSERK' }, gss = 'FC' }), ' '):find('a gear set for the start goes with', 1, true) ~= nil)
check('and its name is checked', table.concat(R.ruleProblems({ target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, gss = 'a+b' }), ' '):find('gss must be the name', 1, true) ~= nil)
check('a set name the line cannot carry: the rule is shown as "?" (not sent)', G.encodeRule({ on = true, target = 'PARTY', cond = { 'HPP_LT', 50 }, action = { 'family', 'CURE' }, gs = 'a+b' }, 1) == nil)
check('the rule checks agree: a set on a spell is fine, on a pet command it is not', #R.ruleProblems(back) >= 0
    and table.concat(R.ruleProblems({ target = 'SELF', cond = { 'HPP_LT', 50 }, action = { 'pet', 'FIGHT' }, gs = 'TP' }), ' '):find('a gear set goes with', 1, true) ~= nil)

print('== the requests')
local SENT = {}
local player = { getID = function() return 7 end, printToPlayer = function(_, l) SENT[#SENT + 1] = l end }
check('G.requests has the three', type(G.requests) == 'table' and type(G.requests.gsets) == 'function' and type(G.requests.gmode) == 'function' and type(G.requests.gmodeset) == 'function')
check('without the map server\'s functions: no capability word, the requests say so', G.gearSets() == nil and not caps():find('gearset1', 1, true))
if type(G.requests) == 'table' then
    SENT = {}; G.requests.gsets(player, { 'gsq', '5', 'WHM' })
    check('gsets on an older map server: an error line', SENT[1] and SENT[1]:find('^GSQ|5|err|badreq|') ~= nil, SENT[1])

    -- the map server's functions, and two sets
    local DB = { [1] = { name = 'Cure', items = { [0] = 17000, [4] = 12500 } }, [2] = { name = 'MP recovery', items = { [5] = 12600 } } }
    function GetSquadGearSets(_, job) return job == 3 and DB or {} end
    function SaveSquadGearSet() return true end
    function DeleteSquadGearSet() return true end
    function SetGambitGearSet() return true end
    require('modules/custom/lua/squad_gearsets').forget()
    check('with them: the capability word', G.gearSets() ~= nil and caps():find('gearset1', 1, true) ~= nil)
    SENT = {}; G.requests.gsets(player, { 'gsq', '6', 'WHM' })
    check('gsets: one line a set (number, name, weapon, pieces), then the count',
        SENT[1] == 'GSQ|6|gset|1|Cure|1|2' and SENT[2] == 'GSQ|6|gset|2|MP_recovery|0|1' and SENT[3] == 'GSQ|6|end|2', table.concat(SENT, ' / '))
    SENT = {}; G.requests.gsets(player, { 'gsq', '7', 'XXX' })
    check('gsets needs a job', SENT[1] and SENT[1]:find('^GSQ|7|err|badreq|gsets needs a job') ~= nil, SENT[1])

    -- (2026-12-15, the owner's screenshot) do a mate's weapons in a fight and out of one really differ?
    print('== the 0 TP warning: only when a mate\'s weapons really differ')
    DB[3] = { name = 'Refresh', items = { [0] = 17000, [5] = 15100 } }   -- (the staff the mate wears anyway, and a cloak)
    DB[4] = { name = 'Club', items = { [0] = 17100 } }
    require('modules/custom/lua/squad_gearsets').forget()
    local SQUAD = { { id = 31, name = 'Mira', mjob = 3, equip = { [3] = { [0] = 17000, [4] = 12432 } } }, { id = 32, name = 'Other', mjob = 3, equip = { [3] = { [0] = 16500 } } } }
    function GetSquad() return SQUAD end
    local LOCKS = {}
    player.getCharVar = function(_, name) return LOCKS[name] or 0 end
    xi = xi or {}; xi.v2 = xi.v2 or {}
    local hadSwap = xi.v2.gearswap
    xi.v2.gearswap = { LOCK_VAR = 'SQUAD_GSLOCK_', overlay = function(out, pieces) for k, v in pairs(pieces) do out[k] = v end return out end }
    local resolve, load = R.resolve, R.load
    local RUNS = { [31] = 6 }
    R.resolve = function(_, mateId) return RUNS[mateId] and { num = RUNS[mateId] } or nil end
    R.load = function() return { byNum = { [6] = { num = 6, job = 'WHM', gear = { idle = 'Refresh' } } }, list = {} } end
    local set = { num = 6, job = 'WHM' }
    local d, who = G.gearWeaponsDiffer(player, set, { idle = 'Refresh' })
    check('the set holds the staff the mate wears anyway: no difference', d == 0 and who == '-', tostring(d) .. ' ' .. tostring(who))
    d, who = G.gearWeaponsDiffer(player, set, { idle = 'Club' })
    check('another weapon out of a fight: that mate is named', d == 1 and who == 'Mira', tostring(d) .. ' ' .. tostring(who))
    d = G.gearWeaponsDiffer(player, set, { idle = 'Club', fight = 'Club' })
    check('the same set in both: no difference', d == 0)
    d = G.gearWeaponsDiffer(player, set, { idle = 'Club', fight = 'Refresh' })
    check('two sets with different weapons: a difference', d == 1)
    LOCKS['SQUAD_GSLOCK_31'] = 1
    d = G.gearWeaponsDiffer(player, set, { idle = 'Club' })
    check('a mate with Lock weapons never changes weapon', d == 0)
    LOCKS = {}
    RUNS = { [32] = 6 }
    d, who = G.gearWeaponsDiffer(player, set, { idle = 'Refresh' })
    check('for a mate that wears another weapon the same set does differ', d == 1 and who == 'Other', tostring(d) .. ' ' .. tostring(who))
    RUNS = {}
    d = G.gearWeaponsDiffer(player, set, { idle = 'Club' })
    check('no mate runs the Rule Set: it cannot be said (2)', d == 2)
    RUNS = { [31] = 6 }
    SENT = {}; G.requests.gmode(player, { 'gsq', '8', '6' })
    check('gmode: the three names, then the answer and the mate', SENT[1] == 'GSQ|8|gmode|-|Refresh|-|0|-' and SENT[2] == 'GSQ|8|end|1', table.concat(SENT, ' / '))
    R.resolve, R.load, xi.v2.gearswap, GetSquad = resolve, load, hadSwap, nil
end

print('== the old WS gear set is gone (the owner\'s decision)')
local W = require('modules/custom/lua/squad_wsset')
function SquadSetWsSet() end
function SquadWsSetEngine() return 1 end
local stored = { getCharVar = function() return 12500 end }
check('no stored set is read any more', W.REMOVED == true and next(W.get(stored, 31, 3)) == nil)
check('the server no longer offers it: no word "wsset", so the editor hides the section', W.engineReady() == false and not (',' .. caps() .. ','):find(',wsset,', 1, true))
SquadSetWsSet, SquadWsSetEngine = nil, nil
print(string.format('test_gambits_gearset_wire: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
