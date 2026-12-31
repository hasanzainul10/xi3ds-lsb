-- The 2026-12-04 Discord batch (C:\xifo-dev\reports\discord-reports-2026-12-04.md), the Lua side:
--   R1  a squad Paladin's Rampart counts its master's party (era override), no more "KO"
--   R4  !squad camp readyhp (the HP everyone needs before a pull; 0 = no wait) + a healer mate cures who the camp waits for
--   R5  !squad camp opener spell <name> [slot]: the spell a puller opens with
--   R11 bard walk retired: a squad bard moves by its Range setting and sings by its Gambits rules
-- Helpers are cut out of squad.lua and run on stand-ins; the rest is read from the sources.
--   luajit test_squad_batch_1204.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_batch_1204.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r\n', '\n')) end
local L = SERVER .. '/modules/custom/lua/'
local squad = readAll(L .. 'squad.lua')
local function cut(from, to)
    local a = assert(squad:find(from, 1, true), from)
    local b = assert(squad:find(to, a + 1, true), to)
    assert(loadstring(squad:sub(a, b - 1), from))()
end

xi = { objType = { PC = 1, TRUST = 2 }, animation = { HEALING = 33 } }

-- R4: ready HP
SQUAD_CAMPX = {}
CAMP_READY_HP = 60
cut('SQUAD_CAMPX.READY_HP = CAMP_READY_HP', '-- B1: the monsters fighting the party')
local vars = {}
local player = { getID = function() return 7 end, getCharVar = function(_, k) return vars[k] or 0 end }
check(SQUAD_CAMPX.readyHp(player) == 60, 'unset: 60% as before')
vars.SQUAD_CAMP_READY_HP = 1
check(SQUAD_CAMPX.readyHp(player) == 0, 'readyhp 0 (kept as 1): no HP wait')
vars.SQUAD_CAMP_READY_HP = 41
check(SQUAD_CAMPX.readyHp(player) == 40, 'readyhp 40 (kept as 41)')
vars.SQUAD_CAMP_READY_HP = 500
check(SQUAD_CAMPX.readyHp(player) == 100, 'never above 100')

-- the top-up asks the party-chat request path once per TOP_UP_EVERY seconds a person, never for someone resting
local asked = {}
SQUAD_REQ = { pre = function(_, text) asked[#asked + 1] = text return true end }
local function member(id, name, pc, resting)
    return {
        getID = function() return id end, isAlive = function() return true end,
        getAnimation = function() return resting and 33 or 0 end,
        getObjType = function() return pc and 1 or 2 end,
        getName = function() return name end, getPacketName = function() return name end,
    }
end
local c = {}
check(SQUAD_CAMPX.topUp(player, c, member(7, 'Me', true)) and asked[1] == 'cure me', 'you: "cure me"')
check(not SQUAD_CAMPX.topUp(player, c, member(7, 'Me', true)) and #asked == 1, 'not again within TOP_UP_EVERY seconds')
check(SQUAD_CAMPX.topUp(player, c, member(9, 'Kupipi', false)) and asked[2] == 'cure Kupipi', 'a mate by its name')
check(not SQUAD_CAMPX.topUp(player, c, member(11, 'Alt', true, true)) and #asked == 2, 'nobody who rests')
SQUAD_REQ = nil
check(not SQUAD_CAMPX.topUp(player, {}, member(12, 'X', true)), 'no request path loaded: nothing')

check(squad:find("or string.format(' (needs %d%%, !squad camp readyhp)', needHp)))", 1, true) ~= nil
    and squad:find("SQUAD_CAMPX.topUp(player, c, member) -- (2026-12-04) a healer mate cures them", 1, true) ~= nil
    and squad:find("SQUAD_CAMPX.topUp(player, c, trust) -- (2026-12-04) a healer mate cures it", 1, true) ~= nil
    and squad:find("elseif what == 'readyhp' then", 1, true) ~= nil,
    'the camp tick uses the setting, says it, and asks for the top-up; !squad camp readyhp')
check(not squad:find('< CAMP_READY_HP', 1, true), 'no HP check left on the fixed 60')

-- R5: the pull spell
local trusts = {}
function squadTrusts() return trusts end
cut('-- (2026-12-04, Discord Jaymz: "my BRD pulls with Foe Requiem")', '-- (F23, 2026-11-27)')
SquadSpellIdByName = function(name) return ({ foe_lullaby = 376, dia = 23, ['horde lullaby'] = 377 })[name] end
check(SQUAD_CAMPX.spellIdOf({ 'foe_lullaby' }) == 376, 'one word with underscores')
check(SQUAD_CAMPX.spellIdOf({ 'Foe', 'Lullaby' }) == 376, 'two words')
check(SQUAD_CAMPX.spellIdOf({ 'Dia' }) == 23, 'case does not matter')
check(SQUAD_CAMPX.spellIdOf({ 'nonsense' }) == nil, 'unknown: nil')
local words, who = SQUAD_CAMPX.openerSpellArgs({ 'foe', 'lullaby', '3' }, 5)
check(#words == 2 and who == 3, 'the trailing number is the slot')
words, who = SQUAD_CAMPX.openerSpellArgs({ 'dia' }, 5)
check(#words == 1 and who == 5, 'no slot: the puller')
local set = {}
local mateVars = {}
trusts = { { getLocalVar = function(_, k) return k == 'SQUAD_ID' and 3 or 0 end, setLocalVar = function(_, k, v) mateVars[k] = v end } }
local p2 = { setCharVar = function(_, k, v) set[k] = v end }
SQUAD_CAMPX.setOpenerSpell(p2, 3, 376)
check(set.SQUAD_PULLSPELL_3 == 376 and mateVars.SQUAD_PULL_SPELL == 376, 'kept per mate and put on the mate')
check(squad:find("trust:setLocalVar('SQUAD_PULL_SPELL', player:getCharVar('SQUAD_PULLSPELL_' .. trust:getLocalVar('SQUAD_ID')))", 1, true) ~= nil,
    'campApply puts it on the mate when the camp is set')
local cpp = readAll(SERVER .. '/src/map/ai/controllers/trust_controller.cpp')
check(cpp:find('PTrust->GetLocalVar("SQUAD_PULL_SPELL")', 1, true) ~= nil, 'campPullSpell tries it first (C++)')

-- (2026-12-05, servermenu 1.58) the menu's Ready HP and Opener spell lines
local many = {}
for i = 1, 40 do many[i] = { id = 300 + i, name = 'foe_requiem_vii_' .. i } end
local lines = SQUAD_CAMPX.pullSpellsLines(many)
local allShort, back = true, {}
for _, l in ipairs(lines) do
    allShort = allShort and #l <= 150
    for id in l:match('^squadpanel:pullspells|%d+/%d+|(.*)$'):gmatch('(%d+)=') do back[#back + 1] = tonumber(id) end
end
check(#lines > 1 and allShort, 'the spell list goes in parts of at most 150 bytes')
check(#back == 40 and back[1] == 301 and back[40] == 340, 'every spell in order, none lost between parts')
check(lines[1]:find('^squadpanel:pullspells|1/' .. #lines .. '|') ~= nil, 'parts are numbered n/total')
check(SQUAD_CAMPX.pullSpellsLines({})[1] == 'squadpanel:pullspells|0/0|', 'no spells: 0/0')
check(SQUAD_CAMPX.pullSpellsLines({ { id = 5, name = 'a|b;c=d' } })[1] == 'squadpanel:pullspells|1/1|5=a b c d', 'separators in a name are blanked')
camps = { [7] = { puller = 3 } }
vars.SQUAD_PULLSPELL_3 = 376
vars.SQUAD_CAMP_READY_HP = 41
check(SQUAD_CAMPX.pullSpellLine(player) == 'squadpanel:pullspell|376', 'pullspell: the puller\'s choice')
check(SQUAD_CAMPX.readyLine(player) == 'squadpanel:campreadyhp|40|1', 'campreadyhp: value and set by you')
vars.SQUAD_CAMP_READY_HP = nil
check(SQUAD_CAMPX.readyLine(player) == 'squadpanel:campreadyhp|60|0', 'campreadyhp: the default')
check(#SQUAD_CAMPX.pullSpellChoices(player) == 0, 'no xi_map function: an empty list')
SquadPullSpellChoices = function(t) return t == trusts[1] and { { id = 23, name = 'dia' } } or {} end
check(#SQUAD_CAMPX.pullSpellChoices(player) == 1, 'the puller that is out: its list')
SquadPullSpellChoices, camps = nil, nil
local capLine = 'squadpanel:cap2|campwait,avoidlinks,idlerest,withyou,readyhp,pullspell,puppet,cipher,food1,bags3,reward1'
check(#capLine <= 150 and squad:find(".. ',readyhp' .. (rawget(_G, 'SquadPullSpellChoices') ~= nil and ',pullspell' or '')", 1, true) ~= nil,
    'cap2 with every word stays under 150 bytes')
check(readAll(SERVER .. '/modules/custom/cpp/squad.cpp'):find('::lua.set_function("SquadPullSpellChoices"', 1, true) ~= nil, 'xi_map registers SquadPullSpellChoices')

-- R1: Rampart
local pld = readAll(SERVER .. '/modules/era/lua/globals/job_utils/paladin.lua')
check(pld:find('partyOf = player:getMaster()', 1, true) ~= nil and pld:find('pairs(party or { player })', 1, true) ~= nil,
    'Rampart counts the master\'s party for a trust and never runs pairs(nil)')

-- R11: bard walk retired
local walk = readAll(L .. 'squad_bard_walk.lua')
check(walk:find('W.retired = true', 1, true) ~= nil, 'bard walk is retired')
check(walk:find('if W.retired then', 1, true) ~= nil, 'ensure and the loop stop at once')
check(walk:find('range = 19,', 1, true) ~= nil, 'its settings stay (older tests read them)')

-- R2 / R3 / R7 / R9 / R10: the C++ side is there
local gc = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
check(gc:find('TpRuleReady(tick)', 1, true) ~= nil and gc:find('!tpRuleHold', 1, true) ~= nil, 'R3: a ready TP rule holds the weapon skill')
-- (unified gambits) the cast target moved unchanged from trust_controller.cpp into gambits_cast_policy.cpp
local castPolicy = readAll(SERVER .. '/src/map/ai/helpers/gambits_cast_policy.cpp') or ''
check(castPolicy:find('squad::spelltarget::ForEnemyOnly', 1, true) ~= nil, 'R2: an enemy-only spell goes to the enemy')
check(cpp:find('addWithPet(PMaster);', 1, true) ~= nil, 'R9: the pets are party members for Fight on')
check(cpp:find('sp::HoldsWhileHated(', 1, true) ~= nil, 'R10: a Behind mate holds still under hate')
local te = readAll(SERVER .. '/src/map/entities/trust_entity.cpp')
check(te:find('TrySquadHealingBreath()', 1, true) ~= nil, 'R7: the wyvern breathes when the dragoon finishes a spell')

-- (2026-12-05, Discord Jaymz) "takes physical / magic damage", the opposites of the immunity conditions
local gl = readAll(SERVER .. '/scripts/globals/gambits.lua')
local gh = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.h')
check(gl:find('PHYSICAL_TAKES     = 71', 1, true) and gl:find('MAGIC_TAKES        = 72', 1, true)
    and gh:find('PHYSICAL_TAKES     = 71', 1, true) and gh:find('MAGIC_TAKES        = 72', 1, true), 'the numbers 71 / 72 agree in Lua and C++')
check(gc:find('getMod(mod) > -10000', 1, true) ~= nil and gc:find('case G_CONDITION::PHYSICAL_TAKES:', 1, true) ~= nil,
    'the check: not fully immune (a party member always takes it)')
local rs = readAll(L .. 'squad_rulesets.lua')
check(rs:find("PHYSICAL_TAKES = 'none', MAGIC_TAKES = 'none',", 1, true) and rs:find("rawget(_G, 'SquadDmgTakeEngine')", 1, true)
    and rs:find("needs the updated map server (xi_map, 2026-12-05)", 1, true), 'Rule Sets know them, only with that map server')
local gs = readAll(L .. 'gambits_squad.lua')
check(gs:find('R.DMGTAKE_NAMES[name] and not (healerOk and R.dmgTakeReady', 1, true) ~= nil, 'the editor catalog lists them only then')
check(readAll(SERVER .. '/modules/custom/cpp/squad.cpp'):find('::lua.set_function("SquadDmgTakeEngine"', 1, true) ~= nil, 'xi_map registers the marker')

-- (2026-12-05, Discord, second batch) Aspir on the undead, AoE weapon skills on a lone monster, Genkai, pull levels "from",
-- the look after coming back into view
do
    local gc2 = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    check(gc2:find('xi::Immunity::Aspir', 1, true) and gc2:find('m_EcoSystem == xi::Ecosystem::Undead', 1, true)
        and gc2:find('aspirUndead ||', 1, true), 'arioch: "not immune to Aspir" is false on an undead monster')
    -- (the owner, option 1) never by itself: it would wake slept adds and take hate on a link
    local okFn = gc2:match('auto CGambitsContainer::AreaWeaponSkillOk%(.-\n}') or ''
    -- (2026-12-06, R16: the function also holds melee weapon skills back out of melee reach; the area test is now "isAoE() -> false")
    check(okFn:find('tp_skills.size() <= 1', 1, true)
        and (okFn:find('!PWeaponSkill->isAoE()', 1, true) or okFn:find('if (PWeaponSkill->isAoE())\n    {\n        return false;', 1, true))
        and okFn:find('return false;', 1, true)
        and not okFn:find('PartyFoes', 1, true), 'Jaymz: an area weapon skill is never chosen by itself (a picked one, alone in the list, always goes)')
    local openFn = gc2:match('auto CGambitsContainer::OpeningWeaponSkill%(.-\n}') or ''
    check(openFn:find('return std::nullopt;', 1, true) and not openFn:find('tp_skills.back()', 1, true), 'only area weapon skills: none, the TP is kept')
    check(not gc2:find('allowed.empty() ? xirand::GetRandomElement(tp_skills)', 1, true), 'Random opener: no area one as a fallback either')
    local _, nOk = gc2:gsub('AreaWeaponSkillOk%(skill, target%)', '')
    local _, nOpen = gc2:gsub('OpeningWeaponSkill%(target%)', '')
    check(nOk >= 4 and nOpen >= 2, 'the filter is used by the closers (Random, Highest, settings) and both opening picks: ' .. nOk .. '/' .. nOpen)
    check(not gc2:find('chosen_skill = tp_skills.back();', 1, true), 'the settings path no longer opens with the bare last one')

    local cpp2 = readAll(SERVER .. '/modules/custom/cpp/squad.cpp')
    check(cpp2:find('std::max<uint32>(std::clamp<uint32>(cap, 1, 99), startLevel)', 1, true) and cpp2:find('std::min<uint32>(exp, needed - 1)', 1, true),
        'Genkai: a mate is never lowered, and its exp waits one short of the next level')
    local sq2 = readAll(L .. 'squad.lua')
    check(sq2:find('master:getLevelCap()', 1, true) and sq2:find('AddSquadExp(squadId, mate:getMainJob(), gain, cap)', 1, true),
        'Genkai: the mates level up to your level cap')
    check(sq2:find("player:getCharVar('SQUAD_PULL_FROM') == 1", 1, true) and sq2:find("== 'from' and (fromWord == 'you'", 1, true)
        and sq2:find(",pullfrom", 1, true) and sq2:find('squadpanel:plvlfrom|', 1, true), 'notsensible: !squad camp levels from you / lowest, cap pullfrom, plvlfrom line')
    check(sq2:find("SQUAD_VIEW_FAR", 1, true) and sq2:find('{ 1500, 4000, 10000 }', 1, true), 'Tetsu: the look is sent again after a spawn and when a mate comes back into view')
    check(sq2:find("#line > 150 and (line:sub(1, 147) .. '...')", 1, true), 'the campwait line stays within 150 bytes')

    -- squadCampBase from the file, on stand-ins
    local src = sq2
    local a = assert(src:find('function squadCampBase%('))
    local b = assert(src:find('\nend\n', a)) + 4
    local env = setmetatable({ squadTrusts = function() return { { isAlive = function() return true end, getMainLvl = function() return 53 end,
        getPacketName = function() return 'Low' end } } end,
        SQUAD_CAMPX = { mates = function(_, trusts) return trusts end, nameOf = function(m) return m:getPacketName() end } }, { __index = _G })
    local chunk = assert((loadstring or load)(src:sub(a, b) .. '\nreturn squadCampBase'))
    if setfenv then setfenv(chunk, env) end
    local base = chunk()
    local vars = {}
    local pl = { getMainLvl = function() return 74 end, getName = function() return 'Me' end, getCharVar = function(_, k) return vars[k] or 0 end }
    local lv, who = base(pl)
    check(lv == 53 and who == 'Low', 'the default: from the lowest in the party (53, Low)')
    vars.SQUAD_PULL_FROM = 1
    lv, who = base(pl)
    check(lv == 74 and who == 'Me', 'from you: your own level (74)')
end

io.write(string.format('test_squad_batch_1204: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
