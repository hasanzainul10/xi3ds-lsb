-- The 2026-12-06 Discord batch (C:\xifo-dev\reports\discord-reports-2026-12-06.md; the owner's choices of 2026-12-06):
--   R1  J.analyse: a rule the mate cannot use at its level adds nothing (songs, rolls, SA/TA, Spirit Link) - blitz
--   R2  a /NIN casts no Kurayami / Hojo (shadows stay); Monomi before pulls stays (owner: no switch)
--   R4  a Bard fights like any melee (no 6-yalm stance, auto-attack stays on); Melee off -> 15 yalms
--   R5  Role tank / healer counts as that party role when none is chosen
--   R6  Others MP: !squad camp othersmp, the campothersmp line, cap othersmp
--   R8  HP_MISSING against the real max HP (GetMaxHP)
--   R9  a camp left from before a crash is paused at login
--   R13 a deleted set is no longer chosen; the editor is told the set the next call really uses
--   S4  best nuke for weakness: elemental nukes from the weakest up, Banish only for WHM / PLD, no Drain
--   S6  every mate that can dual wield gets a second weapon (not PLD, not Role tank)
--   S7  no Flash in the White Mage's job rules
--   R15 a squad mate's ability check runs on a copy (Third Eye under Seigan no longer halves the global recast)
--   R16 out of melee reach, a mate with ranged weapon skills only uses those (no Gust Slash from a gun spot)
--   R19 under a Level Sync, Dual Wield at the synced levels: no second weapon without it (a shield, or empty) - blitz
-- squad_jobs.lua runs on stand-ins; the rest is read from the sources.
--   luajit test_squad_discord_1206.lua <server folder>
function squadAutoAnimatorFits() return true end -- (squad.lua: a Puppetmaster's animator; not tested here)
local SERVER = assert(arg[1], 'usage: test_squad_discord_1206.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r\n', '\n')) end
local function has(text, needle) return text:find(needle, 1, true) ~= nil end
local L = SERVER .. '/modules/custom/lua/'
local squad   = readAll(L .. 'squad.lua')
local gsq     = readAll(L .. 'gambits_squad.lua')
local gambC   = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
local spellC  = readAll(SERVER .. '/src/map/mob_spell_container.cpp')

-- R1 ------------------------------------------------------------------------------------------------------------------
xi = { magic = { spellFamily = { VALOR_MINUET = 101, MARCH = 102 }, spell = {} }, ja = { CHAOS_ROLL = 98 } }
SquadJobExpansionEngine = function() end
local J = dofile(L .. 'squad_jobs.lua')

local E = J.levelEligible
check(E({ conds = { { 'LVL_LT', 29, of = 'SELF' } } }, 28) and not E({ conds = { { 'LVL_LT', 29, of = 'SELF' } } }, 29),
    'a Self "Lv < 29" rule: usable at 28, not at 29')
check(not E({ conds = { { 'LVL_GTE', 50, of = 'SELF' } } }, 49) and E({ conds = { { 'LVL_GTE', 50, of = 'SELF' } } }, 50), 'Self Lv >= 50')
check(not E({ level = 40 }, 39) and E({ level = 40 }, 40), 'the rule\'s own Level')
check(E({ conds = { { 'LVL_LT', 29 } } }, 60), 'a level condition of the target (not Self) is left to the engine')
check(not E({ target = 'SELF', conds = { { 'LVL_LT', 29 } } }, 60), 'a Self rule\'s own-target level condition is the mate\'s')
check(E({ conds = { { 'HPP_LT', 50 }, { 'LVL_LT', 29, of = 'SELF', orPrev = true } } }, 60),
    'Or group: another alternative may be true, so the rule stays')
check(not E({ conds = { { 'LVL_LT', 20, of = 'SELF' }, { 'LVL_LT', 29, of = 'SELF', orPrev = true } } }, 60),
    'Or group of two false level conditions: left out')
check(not E({ conds = { { 'HPP_LT', 50 }, { 'LVL_LT', 29, of = 'SELF' } } }, 60), 'And: one false level condition is enough')
check(E({ cond = { 'LVL_LT', 29, of = 'SELF' } }, 20) and not E({ cond = { 'LVL_LT', 29, of = 'SELF' } }, 40), 'old shape (cond / cond2)')

local function mob(level)
    local vars = {}
    return { getID = function() return 900 + level end, getMainLvl = function() return level end,
             setLocalVar = function(_, k, v) vars[k] = v end, getLocalVar = function(_, k) return vars[k] or 0 end, vars = vars }
end
-- blitz's set: rule 7 "Melee or Tank + Self Lv < 29 -> Minuet", rule 11 "Ranged -> Minuet"
local blitz = {
    { on = true, target = 'MELEE', include = { 'TANK' }, conds = { { 'LVL_LT', 29, of = 'SELF' } }, action = { 'family', 'VALOR_MINUET' } },
    { on = true, target = 'RANGED', action = { 'family', 'VALOR_MINUET' } },
    { on = true, target = 'SELF', level = 30, action = { 'ja', 'SNEAK_ATTACK' } },
    { on = true, target = 'SELF', level = 50, action = { 'ja', 'SPIRIT_LINK' } },
}
local m28 = mob(28)
J.analyse(m28, blitz)
local e28 = J.songs[m28:getID()].fam[101]
check(#e28.filters == 1 and e28.roles[4] == true, 'level 28: Minuet for melee/tank (rule 7) and ranged (rule 11)')
check(m28.vars.SQUAD_SATA_MANAGED == 0 and not J.uses[m28:getID()].SPIRIT_LINK, 'level 28: SA (30) and Spirit Link (50) rules add nothing')
local m55 = mob(55)
J.analyse(m55, blitz)
local e55 = J.songs[m55:getID()].fam[101]
check(#e55.filters == 0 and e55.roles[4] == true and not e55.all, 'level 55: Minuet only for ranged (rule 7 cannot fire)')
check(m55.vars.SQUAD_SATA_MANAGED == 1 and J.uses[m55:getID()].SPIRIT_LINK, 'level 55: SA managed, Spirit Link used by the set')
local cor = { { on = true, target = 'MELEE', conds = { { 'LVL_LT', 20, of = 'SELF' } }, action = { 'ja', 'CHAOS_ROLL' } } }
local c40 = mob(40)
J.analyse(c40, cor)
check(J.rolls[c40:getID()] == nil and c40.vars.SQUAD_ROLL_ROLES == 0, 'COR: a roll rule it is past (Lv < 20 at 40) limits no roll')
check(has(readAll(L .. 'squad_jobs.lua'), 'J.levelEligible(rule, level) then'), 'J.analyse checks each rule once')

-- R5 ------------------------------------------------------------------------------------------------------------------
check(J.behaviourRoleValue(0, 'tank', 1) == J.roleValue(1 + 2), 'a WAR with Role tank: Tank and Melee')
check(J.behaviourRoleValue(0, 'tank', 7) == 1, 'a PLD with Role tank: Tank (as by job)')
check(J.behaviourRoleValue(0, 'healer', 5) == J.roleValue(4 + 16), 'a RDM with Role healer: Mage and Healer')
check(J.behaviourRoleValue(3, 'tank', 1) == 3, 'a party role chosen with !squad partyrole wins')
check(J.behaviourRoleValue(0, 'auto', 1) == 0 and J.behaviourRoleValue(0, nil, 1) == 0, 'other Roles: by job, as before')
-- (owner, 2026-12-08) the Squad Role is gone: the spawn passes 'auto', so only the party role of Gambits counts
check(has(squad, "applyRoles(mob, 'auto')"), 'the spawn passes no Squad Role any more (party roles only)')

-- R2 ------------------------------------------------------------------------------------------------------------------
-- (owner, 2026-12-07, the sweep) the built-in job lists are gone: these are rows of the Stock sets now
local stockSets = readAll(SERVER .. '/modules/custom/lua/squad_default_sets.lua')
-- (alliances) the Stock Alliance sets after `sets` are copies of the Stock sets: only the party Stock sets are counted
stockSets = stockSets:sub(1, (stockSets:find('\n    alliance = {', 1, true)) or #stockSets)
local nin = stockSets:sub(assert(stockSets:find('NIN = {', 1, true)), assert(stockSets:find('DRG = {', 1, true)))
local _, kurayamiRows = stockSets:gsub("action = { 'family', 'KURAYAMI' }", '')
check(has(nin, "action = { 'family', 'KURAYAMI' }") and kurayamiRows == 1, 'Kurayami only in the Stock Ninja')
check(has(stockSets:sub(assert(stockSets:find('WAR = {', 1, true)), assert(stockSets:find('MNK = {', 1, true))), "action = { 'family', 'UTSUSEMI' }"), 'Utsusemi stays for a /NIN (a row of the other Stock sets)')
check(has(squad, "puller:setLocalVar('SQUAD_MONOMI_AT', now + 20)"), 'Monomi before pulls stays (the owner: no switch)')

-- R4 ------------------------------------------------------------------------------------------------------------------
local brd = squad:sub(assert(squad:find('jobs[jobIds.BRD] =', 1, true)), assert(squad:find('-- Ranger: Sharpshot 20', 1, true)))
check(not has(brd, 'setAutoAttackEnabled(false)') and not has(brd, 'setMobMod(xi.mobMod.TRUST_DISTANCE'), 'the Bard: no 6-yalm stance, auto-attack stays on')
-- (owner, 2026-12-07) Melee off is gone, and Auto-attack off never moves a mate: Range alone decides where it stands
check(not has(squad, 'mob:setMobMod(xi.mobMod.TRUST_DISTANCE, SQUAD_MELEE_OFF_YALMS)'), 'no stand-back at 15 yalms at the call any more (Range alone decides the distance)')

-- R6 ------------------------------------------------------------------------------------------------------------------
check(has(squad, "function SQUAD_CAMPX.othersMp(player)") and has(squad, "player:getCharVar('SQUAD_CAMP_OTHERS_MP')"), 'Others MP stored as value + 1')
check(has(squad, "    return SQUAD_CAMPX.othersMp(player)\nend"), 'mpNeed: the mates that are not healers need Others MP')
check(has(squad, "elseif what == 'othersmp' then") and has(squad, "player:setCharVar('SQUAD_CAMP_OTHERS_MP', math.floor(n) + 1)"), 'the command')
check(has(squad, "'squadpanel:campothersmp|%d|%d'") and has(squad, ".. ',othersmp'"), 'the menu line and the cap word')
check(has(squad, "', Healer MP' or ', Others MP'"), 'the wait line names which setting it waits for')
-- the cap2 line with every word stays inside a game chat line (150 bytes)
local cap2 = 'squadpanel:cap2|campwait,avoidlinks,idlerest,withyou,readyhp,pullspell,pullfrom,othersmp,puppet,cipher,food1,bags3,reward1'
check(#cap2 <= 150, 'cap2 with every word: ' .. #cap2 .. ' bytes')
-- othersMp itself, cut out of squad.lua
SQUAD_CAMPX = {}
local cutFrom = assert(squad:find('function SQUAD_CAMPX.othersMp(player)', 1, true))
local cutTo = assert(squad:find('\nend\n', cutFrom, true))
local chunk = 'local CAMP_READY_MP = 30\n' .. squad:sub(cutFrom, cutTo + 4)
assert(loadstring(chunk, 'othersMp'))()
local function pl(v) return { getCharVar = function() return v end } end
check(SQUAD_CAMPX.othersMp(pl(0)) == 30 and SQUAD_CAMPX.othersMp(pl(1)) == 0 and SQUAD_CAMPX.othersMp(pl(51)) == 50, 'unset 30, 0 = no wait, 50')

-- R8 ------------------------------------------------------------------------------------------------------------------
check(has(gambC, '(triggerTarget->GetMaxHP() - triggerTarget->health.hp) >= (int32)predicate.condition_arg') and
    not has(gambC, 'health.maxhp - triggerTarget->health.hp'), 'HP_MISSING uses GetMaxHP')

-- R9 ------------------------------------------------------------------------------------------------------------------
check(has(squad, "local leftCamp = not zoning and camps[player:getID()] or nil") and has(squad, 'leftCamp.paused = true'),
    'a camp from before is paused at login (not when zoning)')

-- R13 -----------------------------------------------------------------------------------------------------------------
check(has(gsq, 'function G.clearChoicesOf(player, set)') and has(gsq, 'G.clearChoicesOf(player, before)'), 'delete clears the choices')
check(has(gsq, 'chosen = (okR and type(selSet) == \'table\') and selSet.num or 0'), 'the mates answer reports the set the call uses')
-- G.clearChoicesOf on stand-ins
do
    local R = { JOB_IDS = { WHM = 3 }, VAR_PREFIX = 'RS_', HASH_PREFIX = 'RSH_' }
    R.varName = function(m, j) return 'RS_' .. m .. '_' .. j end
    R.hashVarName = function(m, j) return 'RSH_' .. m .. '_' .. j end
    R.idHash = function(id) return #id * 7 end
    R.selectedNum = function(p, m, j) return p.vars[R.varName(m, j)] or 0 end
    R.select = function(p, m, j, set) p.vars[R.varName(m, j)] = 0; p.vars[R.hashVarName(m, j)] = 0 end
    local a = gsq:find('function G.clearChoicesOf(player, set)', 1, true)
    local b = gsq:find('\nend\n', a, true)
    local G = {}
    local env = setmetatable({ G = G, rulesets = function() return R end,
        squadOf = function() return { { id = 1 }, { id = 2 }, { id = 3 } } end }, { __index = _G })
    local f = assert(loadstring(gsq:sub(a, b + 4), 'clear'))
    setfenv(f, env)()
    local p = { vars = { RS_1_3 = 4, RSH_1_3 = 35, RS_2_3 = 4, RSH_2_3 = 99, RS_3_3 = 4, RSH_3_3 = 0 } }
    p.getCharVar = function(self, k) return self.vars[k] or 0 end
    local n = G.clearChoicesOf(p, { num = 4, id = 'abcde', job = 'WHM' })
    check(n == 2 and p.vars.RS_1_3 == 0 and p.vars.RS_3_3 == 0 and p.vars.RS_2_3 == 4,
        'the deleted set\'s choices are cleared (its id, or no id stored); another set with that number stays')
end

-- S4 ------------------------------------------------------------------------------------------------------------------
check(has(spellC, 'std::ranges::stable_sort(order') and has(spellC, 'SPELLFAMILY_THUNDER, SPELLFAMILY_WATER, SPELLFAMILY_BANISH, SPELLFAMILY_NONE'),
    'the elements from the weakest up; dark has no nuke family')
-- (unified gambits) the list's owner: a mob, or a character the gambit engine runs (m_PMob is null for a character)
check(has(spellC, 'const auto divineMain = m_POwner->GetMJob() == xi::Job::WHM || m_POwner->GetMJob() == xi::Job::PLD;') and
    has(spellC, '(families[index] == SPELLFAMILY_BANISH && !divineMain)'), 'Banish only for a WHM / PLD main job')
check(not has(spellC, 'GetBestAvailable(SPELLFAMILY_DRAIN)'), 'no Drain as a nuke')
-- the same choice in Lua: ranks (lower = weaker), known families -> the family cast
local function pick(ranks, known, divine)
    local fam = { 'FIRE', 'BLIZZARD', 'AERO', 'STONE', 'THUNDER', 'WATER', 'BANISH', false }
    local order = { 1, 2, 3, 4, 5, 6, 7, 8 }
    table.sort(order, function(a, b) if ranks[a] ~= ranks[b] then return ranks[a] < ranks[b] end return a < b end)
    for _, i in ipairs(order) do
        if fam[i] and (fam[i] ~= 'BANISH' or divine) and known[fam[i]] then return fam[i] end
    end
end
local all = { FIRE = true, BLIZZARD = true, AERO = true, STONE = true, THUNDER = true, WATER = true, BANISH = true }
check(pick({ 0, 0, 0, 0, 0, 0, -3, 0 }, all, false) == 'FIRE', 'BLM/WHM vs light weakness: no Banish (ties: Fire first)')
check(pick({ 0, 0, 0, 0, 0, 0, -3, 0 }, all, true) == 'BANISH', 'WHM main vs light weakness: Banish')
check(pick({ 0, 0, 0, 0, -2, -1, 0, 0 }, { FIRE = true, WATER = true }, false) == 'WATER', 'no Thunder yet: the next weakest, Water')

-- S6 / S7 -------------------------------------------------------------------------------------------------------------
-- (Gambits-only plan, N9) the party role Tank, not the Squads menu Role (which is gone)
check(has(squad, "elseif job ~= xi.job.PLD and not SQUAD_SWITCHES.partyTank(player, mate.id, job)\n            and canDual() then"),
    'a second weapon for every mate that can dual wield (not PLD, not the party role Tank)')
check(not has(squad, 'elseif job == 13 and lvl >= 10 then'), 'not only a Ninja main job')
local whm = stockSets:sub(assert(stockSets:find('WHM = {', 1, true)), assert(stockSets:find('BLM = {', 1, true)))
check(not has(whm, "'FLASH'"), 'no Flash in the Stock White Mage')
check(has(stockSets:sub(assert(stockSets:find('PLD = {', 1, true)), assert(stockSets:find('DRK = {', 1, true))), "action = { 'spell', 'FLASH' }"), 'the Paladin keeps Flash')

-- R11 (blitz's Option 1) ----------------------------------------------------------------------------------------------
-- the real squadAutoEquip, cut out of squad.lua and run on stand-ins (as test_squad_covered_slots.lua)
do
    local a = assert(squad:find('function squadAutoEquip(player, mate, sync)', 1, true), 'squadAutoEquip takes sync')
    local b = assert(squad:find("-- (2026-11-19, from Jon Tanta's Squad Update) once a second", a, true))
    ITEMS, UNLOCKS, LOCKS, SET = {}, {}, 0, {}
    function hasBit(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end
    function levelsFor() return 75 end
    function GetSquadUnlocks() return UNLOCKS end
    function GetSquadItemInfo(id) return ITEMS[id] end
    function squadAllGear() return false end
    function squadGearLocks() return LOCKS end
    function squadWeaponType() return 0, 0 end
    function squadSubConflict() return nil end
    function squadCanDualWield() return false end
    function squadRaceFits() return true end
    function squadGearIsRare() return false end
    function SetSquadEquip(_, _, slot, item) SET[slot] = item end
    function decodeBehavior() return 'auto' end
    PARTY_TANK = false
    SQUAD_SWITCHES = { partyTank = function() return PARTY_TANK end }
    SQUAD_TWO_HANDED = { [4] = true, [10] = true }
    SQUAD_SHELVED_GEAR, SQUAD_GEAR_SCORE, SQUAD_RARE = {}, nil, {}
    xi.squad, xi.job = {}, { PLD = 7 }
    assert(loadstring(squad:sub(a, b - 1), 'squadAutoEquip'))()
    local MAIN, BODY, HEAD = 1, 2 ^ 5, 2 ^ 4
    local function item(level, slot, skill) return { valid = true, level = level, jobs = 0xFFFFFF, slot = slot, skill = skill or 0 } end
    local function syncRun(items, saved, level, locks)
        ITEMS, UNLOCKS, LOCKS, SET, SQUAD_ITEM_INFO = items, {}, locks or 0, {}, {}
        for id in pairs(items) do UNLOCKS[id] = true end
        local mate = { id = 1, mjob = 12, equip = { [12] = saved } }
        local before = {}
        for k, v in pairs(saved) do before[k] = v end
        local out, n = squadAutoEquip({ getID = function() return 1 end, getCharVar = function() return 0 end }, mate,
            { level = level, equip = saved })
        local same = true
        for k, v in pairs(before) do same = same and saved[k] == v end
        return out, n, same and next(SET) == nil
    end
    -- a level 75 Samurai with a mythic Great Katana (75) and a level 70 body, synced to 30
    local items = { [900] = item(75, MAIN, 10), [901] = item(25, MAIN, 10), [902] = item(28, MAIN, 3),
                    [910] = item(70, BODY), [911] = item(20, BODY), [920] = item(10, HEAD), [921] = item(29, HEAD) }
    local out, n, untouched = syncRun(items, { [0] = 900, [5] = 910, [4] = 920 }, 30)
    check(out[0] == 901, 'synced to 30: the mythic gives way to the best Great Katana at 30 (same kind first), got ' .. tostring(out[0]))
    check(out[5] == 911, 'the level 70 body gives way to the best body at 30')
    check(out[4] == 920, 'a piece at or below the level stays (the level 10 hat, not the better 29 one)')
    check(n == 2 and untouched, 'two pieces swapped; the saved gear and the database are untouched')
    -- no Great Katana at 30: the best weapon of any kind
    out = syncRun({ [900] = item(75, MAIN, 10), [902] = item(28, MAIN, 3) }, { [0] = 900 }, 30)
    check(out[0] == 902, 'no weapon of that kind at 30: the best of any kind')
    -- nothing at 30: the weapon stays (never unarmed)
    out = syncRun({ [900] = item(75, MAIN, 10) }, { [0] = 900 }, 30)
    check(out == nil, 'nothing at all at 30: no sync outfit, the spawn keeps the gear as before')
    out = syncRun({ [900] = item(75, MAIN, 10), [911] = item(20, BODY) }, { [0] = 900, [5] = 911 }, 30)
    check(out[0] == 900 and out[5] == 911, 'no weapon at 30: the weapon stays (never unarmed)')
    -- an empty slot stays empty; a locked piece above the level is still swapped
    out = syncRun(items, { [0] = 901, [5] = 910 }, 30, 2 ^ 5)
    check(out[4] == nil and out[5] == 911, 'an empty slot stays empty; a locked body above the level is swapped for this call')
    -- not synced: auto-equip as always (writes)
    ITEMS, UNLOCKS, LOCKS, SET, SQUAD_ITEM_INFO = items, { [911] = true, [910] = true }, 0, {}, {}
    local mate = { id = 1, mjob = 12, equip = { [12] = {} } }
    squadAutoEquip({ getID = function() return 1 end, getCharVar = function() return 0 end }, mate)
    check(SET[5] == 910 and mate.equip[12][5] == 910, 'without sync: auto-equip saves the best (level 75) body, as before')

    -- R19 (blitz): Dual Wield at the synced levels (sync.dual). squadCanDualWield (the unsynced levels) says false here,
    -- so a second weapon can only come from sync.dual.
    local SUB, RANGED, AMMO = 2, 4, 8
    local function syncJob(job, its, saved, level, dual)
        ITEMS, UNLOCKS, LOCKS, SET, SQUAD_ITEM_INFO = its, {}, 0, {}, {}
        for id in pairs(its) do UNLOCKS[id] = true end
        local before = {}
        for k, v in pairs(saved) do before[k] = v end
        local m = { id = 1, mjob = job, equip = { [job] = saved } }
        local o = squadAutoEquip({ getID = function() return 1 end, getCharVar = function() return 0 end }, m,
            { level = level, equip = saved, dual = dual })
        local same = true
        for k, v in pairs(before) do same = same and saved[k] == v end
        return o, same and next(SET) == nil
    end
    local shield = { valid = true, level = 10, jobs = 0xFFFFFF, slot = SUB, skill = 0, shield = 1 }
    local axes = { [700] = item(19, MAIN + SUB, 5), [701] = item(18, MAIN + SUB, 5), [710] = shield }
    -- WAR/NIN 20/10 synced to 19/9: both axes are at the level, but there is no Dual Wield
    local o, kept = syncJob(1, axes, { [0] = 700, [1] = 701 }, 19, false)
    check(o[0] == 700 and o[1] == 710, 'R19: WAR/NIN at 19/9 (no Dual Wield): Main keeps its axe, Sub gets a shield, got ' .. tostring(o[1]))
    check(kept, 'R19: the saved axes and the database are untouched (both axes come back after the sync)')
    o = syncJob(1, { [700] = item(19, MAIN + SUB, 5), [701] = item(18, MAIN + SUB, 5) }, { [0] = 700, [1] = 701 }, 19, false)
    check(o[0] == 700 and o[1] == nil, 'R19: no shield to wear: Sub is left empty (not a second axe the final check drops)')
    o = syncJob(1, axes, { [0] = 700, [1] = 701 }, 19, true)
    check(o[1] == 701, 'R19: with Dual Wield at the synced levels (/NIN 10+) the second axe stays')

    -- NIN 10 synced to 9 (no Dual Wield) / kept at 10 with a Sub axe above the level
    o = syncJob(13, { [700] = item(19, MAIN + SUB, 5), [702] = item(9, MAIN + SUB, 5), [711] = { valid = true, level = 5, jobs = 0xFFFFFF, slot = SUB, skill = 0, shield = 1 } }, { [0] = 702, [1] = 700 }, 9, false)
    check(o[0] == 702 and o[1] == 711, 'R19: a Ninja synced to 9 takes a shield in Sub')
    o = syncJob(13, { [700] = item(19, MAIN + SUB, 5), [702] = item(9, MAIN + SUB, 5), [703] = item(8, MAIN + SUB, 5), [710] = shield },
        { [0] = 702, [1] = 700 }, 10, true)
    check((o[1] == 702 or o[1] == 703) and o[1] ~= nil, 'R19: a Ninja at 10 with a Sub axe above the level gets another weapon (sync.dual, not the unsynced levels)')
    -- a throwing weapon in Ranged: arrows above the level come off instead of staying without a bow
    o = syncJob(11, { [720] = item(75, RANGED, 25), [721] = item(60, AMMO, 25), [722] = item(20, RANGED, 27) },
        { [2] = 720, [3] = 721 }, 30, false)
    check(o[2] == 722 and o[3] == nil, 'R19: Ranged swapped for a throwing weapon: the arrows come off')
end
check(has(squad, "pcall(squadAutoEquip, player, mate,\n            { level = main, equip = wearNow, dual = squadCanDualWield(mate.mjob, main, sub, subLevel) })") and
    has(squad, 'wearNow, squadLookFitsSub(savedLooks, wearNow), main, synced,'), 'the spawn uses the sync outfit under a Level Sync')

-- R15: the ability check on a copy, its recast handed to the ability state's own copy
do
    local tc = readAll(SERVER .. '/src/map/ai/controllers/trust_controller.cpp')
    check(has(tc, 'CAbility     checked(*PAbility);') and has(tc, 'luautils::OnAbilityCheck(POwner, PTarget, &checked, &PMsgTarget)'),
        'R15: onAbilityCheck runs on a copy')
    check(not has(tc, 'luautils::OnAbilityCheck(POwner, PTarget, PAbility, &PMsgTarget)'), 'R15: never on the global ability')
    check(has(tc, 'PState->GetAbility()->setRecastTime(*checkedRecast);') and has(tc, '#include "ai/states/ability_state.h"'),
        'R15: the checked recast goes to the state\'s copy (Seigan + 2H: 30 s for this use)')
    local sam = readAll(SERVER .. '/scripts/globals/job_utils/samurai.lua')
    check(has(sam, 'ability:setRecast(ability:getRecast() / 2)'), 'R15: checkThirdEye still halves (now on the copy)')
end

-- R16: out of melee reach, melee weapon skills give way to ranged ones
do
    local gc = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    local body = gc:match('auto CGambitsContainer::AreaWeaponSkillOk%(.-\n}\n') or ''
    check(has(body, 'tp_skills.size() <= 1'), 'R16: a weapon skill the player picked (alone in the list) is always allowed')
    check(has(body, 'if (PWeaponSkill->isAoE())\n    {\n        return false;'), 'R16: area weapon skills still held back (2026-12-05)')
    check(has(body, 'xi::SkillType::Archery || type == xi::SkillType::Marksmanship || type == xi::SkillType::Throwing'),
        'R16: archery, marksmanship and throwing count as ranged')
    check(has(body, '<= 3.0f + POwner->modelHitboxSize + target->modelHitboxSize'), 'R16: in melee reach (3 + hitboxes) nothing changes')
    check(has(body, 'return !listHasRanged;'), 'R16: a melee weapon skill out of reach only when the list has a ranged one')
    -- every place that picks a weapon skill asks AreaWeaponSkillOk
    local _, uses = gc:gsub('AreaWeaponSkillOk%(', '')
    check(uses >= 5, 'R16: the opener, random, closers and the settings closer all ask it (' .. uses .. ')')
    local ws = readAll(SERVER .. '/data/weapon_skills.yaml')
    check(ws:find('gust_slash:.-range:%s+14') ~= nil, 'R16: Gust Slash reaches 14 yalms (why the range check let it through)')
end

-- R17: "Best Enspell for its weakness" casts only in a fight and only when that element's Enspell is not on
do
    local gc = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    -- (unified gambits) the owner is a battle entity and the spell list comes from the engine's host
    local fn = gc:match('auto EnspellForWeakness%(CBattleEntity%* POwner, CMobSpellContainer%* spells%) %-> Maybe<SpellID>\n{.-\n}\n') or ''
    check(fn ~= '', 'R17: EnspellForWeakness exists')
    check(has(fn, 'if (PEnemy == nullptr') and has(fn, 'return std::nullopt;'), 'R17: no enemy (between fights): no Enspell, no null read')
    check(has(fn, 'HasStatusEffect({ kEnspell[element], kEnspellII[element] })'), 'R17: that element\'s Enspell (I or II) on: nothing')
    check(has(fn, 'SpellID::Enfire_II') and has(fn, 'xi::StatusEffect::EnwaterIi'), 'R17: the II tier counts too')
    local _, direct = gc:gsub('EnSpellAgainstTargetWeakness%(', '')
    local _, viaHelper = gc:gsub('EnspellForWeakness%(POwner, Spells%(%)%)', '')
    -- (2026-12-16) the helper picks by squad_enspell_pick.h and no longer asks the engine's one pick
    check(direct == 0 and viaHelper == 2, 'R17: both places (choice and cast) go through the helper (' .. direct .. ', ' .. viaHelper .. ')')
    local msc = readAll(SERVER .. '/src/map/mob_spell_container.cpp')
    local en = msc:match('auto CMobSpellContainer::EnSpellAgainstTargetWeakness%(.-%-> Maybe<SpellID>\n{.-getMod') or ''
    check(has(en, 'if (PTarget == nullptr)'), 'R17: EnSpellAgainstTargetWeakness itself checks for no target')
    -- the order the helper relies on: spells Enfire..Enwater 100-105 / 312-317, effects 94-99 / 277-282
    local sh = readAll(SERVER .. '/src/map/spell.h')
    check(sh:find('Enfire%s+= 100,') and sh:find('Enwater%s+= 105,') and sh:find('Enfire_II%s+= 312,') and sh:find('Enwater_II%s+= 317,'),
        'R17: spell ids in element order')
    local eff = readAll(SERVER .. '/scripts/enum/effect.codegen.lua')
    check(eff:find('ENFIRE%s+= 94,') and eff:find('ENWATER%s+= 99,') and eff:find('ENFIRE_II%s+= 277,') and eff:find('ENWATER_II%s+= 282,'),
        'R17: effect ids in the same order')
end

-- r65 (the owner, 2026-12-06): "Enemy is not" an ecosystem (NOT_ENEMY_ECOSYSTEM = 74), Healer as a role filter
do
    local hdr = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.h')
    local glua = readAll(SERVER .. '/scripts/globals/gambits.lua')
    check(hdr:find('NOT_ENEMY_ECOSYSTEM%s+= 74,') and glua:find('NOT_ENEMY_ECOSYSTEM%s+= 74,'), 'r65: NOT_ENEMY_ECOSYSTEM = 74 in the C++ and the Lua enum')
    local maxTarget = 0
    for v in (hdr:match('enum class G_TARGET : uint16\n{(.-)};') or ''):gmatch('= (%d+),') do maxTarget = math.max(maxTarget, tonumber(v)) end
    check(maxTarget > 0 and maxTarget < 64, 'r65: every G_TARGET id is below 64 (bits 6 and 7 carry Healer): max ' .. maxTarget)
    local gc = readAll(SERVER .. '/src/map/ai/helpers/gambits_container.cpp')
    check(has(gc, 'case G_CONDITION::ENEMY_ECOSYSTEM:') and has(gc, 'case G_CONDITION::NOT_ENEMY_ECOSYSTEM:'), 'r65: the engine judges both ecosystem conditions')
    check(has(gc, 'if (raw > 0x3F)') and has(gc, 'raw & 0x3F') and has(gc, '((raw & 0x40) != 0 ? 16 : 0)') and has(gc, '((raw & 0x80) != 0 ? 16 : 0)'),
        'r65: AddGambit reads Healer include (bit 6) / exclude (bit 7)')
    check(has(gc, 'for (uint8 bit = 1; bit <= 16;'), 'r65: the role loop includes the Healer bit 16')
    local sq = readAll(SERVER .. '/modules/custom/cpp/squad.cpp')
    check(has(sq, '"SquadNotEcoEngine"'), 'r65: xi_map registers the marker SquadNotEcoEngine')
    -- bots_party.lua splitTarget (the Lua twin of AddGambit), run from its source
    local bp = readAll(L .. 'bots_party.lua')
    local src = bp:match('(local function splitTarget%(target%).-\nend\n)')
    check(src ~= nil, 'r65: bots_party.lua has splitTarget')
    local split = src and assert(loadstring(src .. 'return splitTarget'))()
    if split then
        local t, i, e = split(5 + 128)
        check(t == 5 and i == 0 and e == 16, 'r65: Melee, exclude Healer -> 5, 0, 16')
        t, i, e = split(4 + 4 * 256 + 64)
        check(t == 4 and i == 4 + 16 and e == 0, 'r65: Tank, include Mage + Healer -> 4, 20, 0')
        t, i, e = split(16 + 1 * 4096)
        check(t == 16 and i == 0 and e == 1, 'r65: Healer, exclude Tank -> 16, 0, 1')
        t, i, e = split(5 + 2 * 4096)
        check(t == 5 and i == 0 and e == 2, 'r65: an old filter (no Healer) is read as before')
    end
    check(has(bp, 'local ROLE_BIT = { 1, 2, 4, 8, 16 }') or bp:find('ROLE_BIT = {%s*1,%s*2,%s*4,%s*8,%s*16'), 'r65: bots_party knows the Healer bit')
end

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
