-- (2026-12-09) bots_gambit_roles.lua: a bot party's party roles and its few rule changes, on the real Stock sets
-- (squad_default_sets.lua) and the real role values (squad_jobs.lua).
--   luajit test_bots_gambit_roles.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_gambit_roles.lua <server root>')
local LUA = ROOT .. '/modules/custom/lua/'
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

-- the stand-ins: bots, the rule build, the Stock sets
local bots = {}
function BotIsBot(id) return bots[id] == true end
local stockData = dofile(LUA .. 'squad_default_sets.lua')
local function copy(t)
    if type(t) ~= 'table' then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = copy(v) end
    return o
end
local R = {}
function R.stockSet(job)
    local e = stockData.sets[job]
    return e and { id = 'stock.' .. job, rules = copy(e.rules) } or nil
end
local seenRules
local GM = {}
function GM.install(member, leader)
    member:setLocalVar('SQUAD_ROLE', 0) -- (the build sets the role from the leader's squad settings: none for a bot)
    leader:setLocalVar('SQUAD_ROLE', 0) -- (squad_jobs.lua applyRoles: the leader's own too)
    seenRules = R.stockSet(member.jobName).rules
    return true
end
package.preload['modules/custom/lua/squad_rulesets'] = function() return R end
package.preload['modules/custom/lua/gambits_member'] = function() return GM end
package.preload['modules/custom/lua/squad_jobs'] = function() return dofile(LUA .. 'squad_jobs.lua') end
local printed = {}
print = function(s) printed[#printed + 1] = s end

local B = dofile(LUA .. 'bots_gambit_roles.lua')
local J = require('modules/custom/lua/squad_jobs')

local JOB = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, NIN = 13 }
local E = {}; E.__index = E
local function char(id, name, job, lvl, bot)
    local c = setmetatable({ id = id, name = name, jobName = job, job = JOB[job], lvl = lvl, vars = {}, alive = true }, E)
    if bot ~= false then bots[id] = true end
    return c
end
function E:getID() return self.id end
function E:getName() return self.name end
function E:getMainJob() return self.job end
function E:getMainLvl() return self.lvl end
function E:isAlive() return self.alive end
function E:getParty() return self.party end
function E:getAlliance() return self.alliance or self.party end
function E:getLocalVar(k) return self.vars[k] or 0 end
function E:setLocalVar(k, v) self.vars[k] = v end

local function find(rules, ja)
    for i, r in ipairs(rules) do
        if type(r.action) == 'table' and r.action[2] == ja then return i, r end
    end
end
local function has(r, name)
    for _, c in ipairs(r.conds or { r.cond, r.cond2 }) do
        if c and c[1] == name then return true end
    end
    return false
end

-- 1. the Stock Warrior: Berserk not as the tank, Defender after its Provoke rules
local war = R.stockSet('WAR').rules
local done = B.adjust(war, JOB.WAR)
local _, bz = find(war, 'BERSERK')
check(bz and has(bz, 'NOT_IN_ROLE_TANK') and has(bz, 'NOT_STATUS'), '1. Warrior: Berserk keeps "not Berserk" and gets "not the tank"')
local di, def = find(war, 'DEFENDER')
local _, lastProv = nil, 0
for i, r in ipairs(war) do if r.action[2] == 'PROVOKE' then lastProv = i end end
check(def and di == lastProv + 1 and has(def, 'IN_ROLE_TANK') and has(def, 'NOT_STATUS'), '1. Warrior: Defender as the tank, right after Provoke', di)
check(find(war, 'CURE') == nil, '1. Warrior: no cure rule added (its set has none)')
check(table.concat(done, ', '):find('Berserk not as the tank', 1, true) ~= nil, '1. the changes are named', table.concat(done, ', '))

-- 2. the Stock Red Mage: the healer's cure below 75% before its own (below 50%)
local rdm = R.stockSet('RDM').rules
B.adjust(rdm, JOB.RDM)
local ci, cure = find(rdm, 'CURE')
check(cure and cure.id == 'bot1' and has(cure, 'IN_ROLE_HEALER') and cure.conds[1][2] == 75 and cure.target == 'PARTY', '2. Red Mage: "as the healer, cure below 75%" first', cure and cure.id)
check(rdm[ci + 1].cond and rdm[ci + 1].cond[2] == 50, '2. Red Mage: its own "below 50%" right after')
local allOoc, nCure = true, 0
for _, r in ipairs(rdm) do
    if r.action[2] == 'CURE' then nCure = nCure + 1; allOoc = allOoc and r.ooc == true end
end
check(nCure >= 2 and allOoc, '2. Red Mage: every HP cure also while it stands back (ooc)', nCure)
check(find(rdm, 'DEFENDER') == nil, '2. Red Mage: no Defender rule (it is never the tank)')

-- 3. the Stock White Mage cures below 75% already: no second cure rule
local whm = R.stockSet('WHM').rules
local n0 = #whm
local wdone = table.concat(B.adjust(whm, JOB.WHM), ', ')
local extra = 0
for _, r in ipairs(whm) do if r.id == 'bot1' then extra = extra + 1 end end
check(extra == 0 and #whm == n0, '3. White Mage: no rule added (no healer rule, no Defender)', #whm - n0)
local hpOoc, sleepOoc = 0, false
for _, r in ipairs(whm) do
    if r.action[2] == 'CURE' then
        if r.cond and r.cond[1] == 'HPP_LT' then hpOoc = hpOoc + (r.ooc == true and 1 or 0) end
        if r.conds and r.conds[1][1] == 'STATUS' then sleepOoc = r.ooc == true end
    end
end
check(hpOoc == 2 and not sleepOoc, '3. White Mage: its 2 HP cures run while it stands back; the sleep cure as it was', hpOoc)
check(wdone:find('HP cures also while it stands back', 1, true) and not wdone:find('Defender', 1, true), '3. White Mage: the changes named', wdone)
local wdef = table.concat(B.adjust(R.stockSet('WAR').rules, JOB.WAR), ', ')
check(wdef:find('Defender as the tank (Warrior Lv25+)', 1, true) and not wdef:find('HP cures', 1, true), '3. Warrior: Defender named, no cure change', wdef)

-- 4. the Stock Thief: Steal and Mug wait 60 s
local thf = R.stockSet('THF').rules
B.adjust(thf, JOB.THF)
local _, st = find(thf, 'STEAL')
local _, mug = find(thf, 'MUG')
check(st and st.retry == 60 and mug and mug.retry == 60, '4. Thief: Steal and Mug every 60 s at most')

-- 5. the party roles
local pld = char(1, 'Pally', 'PLD', 13)
local w16 = char(2, 'Warry', 'WAR', 16)
local r15 = char(3, 'Reddy', 'RDM', 15)
local r14 = char(4, 'Redder', 'RDM', 14)
local thief = char(5, 'Thiefy', 'THF', 15)
local party = { pld, w16, r15, r14, thief }
check(B.roleIn(pld, party) == 'tank' and B.roleIn(w16, party) == nil, '5. a Paladin tanks before a higher Warrior')
check(B.roleIn(r15, party) == 'healer' and B.roleIn(r14, party) == nil, '5. no White Mage: the highest Red Mage heals')
local whmBot = char(6, 'Whitey', 'WHM', 14)
check(B.roleIn(r15, { pld, w16, r15, whmBot }) == nil, '5. with a White Mage, the Red Mage is no healer')
check(B.roleIn(w16, { w16, r15, thief }) == 'tank', '5. no Paladin or Ninja: the Warrior tanks')
check(B.roleIn(w16, { w16 }) == nil, '5. alone: by job')
check(B.roleValue(J, JOB.WAR, 'tank') == 19 and J.inRole({ getLocalVar = function() return 19 end, getMainJob = function() return 1 end }, 1),
    '5. a Warrior tank: tank + melee (19)', B.roleValue(J, JOB.WAR, 'tank'))
check(B.roleValue(J, JOB.RDM, 'healer') == 36, '5. a Red Mage healer: mage + healer (36)', B.roleValue(J, JOB.RDM, 'healer'))
check(B.roleValue(J, JOB.THF, nil) == 0, '5. no role: 0 (by job)')

-- 6. the rule build of a bot in a bot party: the changed set and its role; of a bot in your party: as it is
for _, c in ipairs(party) do c.party = party end
GM.install(w16, w16) -- (the plain build, before any wrap)
check(not has(select(2, find(seenRules, 'BERSERK')), 'NOT_IN_ROLE_TANK'), '6. before the hook: the Stock set as it is')
B.hook({})
GM.install(pld, pld)
check(find(seenRules, 'DEFENDER') ~= nil and pld.vars.SQUAD_ROLE == 1, '6. a bot party\'s Paladin: the changed set, role tank (1, as by its job)', pld.vars.SQUAD_ROLE)
GM.install(r15, pld)
check(r15.vars.SQUAD_ROLE == 36 and select(2, find(seenRules, 'CURE')).id == 'bot1', '6. its Red Mage: healer, the 75% cure')
check(printed[#printed]:find('Reddy: a bot party, its healer; Stock set; bot rule changes:', 1, true) ~= nil, '6. a [gambits] line says it', printed[#printed])
check(pld.vars.SQUAD_ROLE == 1, '6. the leader (the tank) keeps its role after another member\'s build (2026-12-10)', pld.vars.SQUAD_ROLE)
local pct = false
for _, l in ipairs(printed) do pct = pct or l:find('%', 1, true) ~= nil end
check(not pct, '6. no percent sign in a printed line (the server log would drop it)')
local me = char(99, 'Player', 'WHM', 20, false)
local mine = { me, w16 }
w16.party, me.party = mine, mine
GM.install(w16, me)
check(not has(select(2, find(seenRules, 'BERSERK')), 'NOT_IN_ROLE_TANK') and find(seenRules, 'DEFENDER') == nil and w16.vars.SQUAD_ROLE == 0,
    '6. a bot in your party: the Stock set as it is, no role set here')
GM.install(me, me)
check(me.vars.SQUAD_ROLE == 0 and find(seenRules, 'DEFENDER') == nil, '6. you (!gambits): as it is')

-- 7. the role follows the party between two builds (P.engineDrives)
local P = { engineDrives = function() return true end }
B.hook(P)
w16.party = { w16, r15, thief }; r15.party = w16.party; thief.party = w16.party
w16.vars.SQUAD_ROLE = 0
P.engineDrives(w16, w16)
check(w16.vars.SQUAD_ROLE == 19, '7. the Paladin left: the Warrior becomes the tank', w16.vars.SQUAD_ROLE)
w16.party = { w16, pld, r15 }
P.engineDrives(w16, w16)
check(w16.vars.SQUAD_ROLE == 19, '7. within 10 s: not looked at again')

-- (2026-12-18, the owner's alliance test) parties 2 and 3 of a player's alliance hold only bots and squadmate bodies, but are
-- not bot parties: no Gambit Library, no new roles; a party of bots in an alliance of bots still is one
do
    local you = char(9001, 'You', 'WAR', 75, false)
    local a2 = char(9002, 'Allyninja', 'NIN', 75)
    local b2 = char(9003, 'Allywhite', 'WHM', 75)
    local p2 = { a2, b2 }
    a2.party, b2.party = p2, p2
    local all = { you, a2, b2 }
    a2.alliance, b2.alliance = all, all
    check(B.botOnlyParty(a2) == nil, 'alliance: party 2 of a player\'s alliance is not a bot party')
    a2.alliance, b2.alliance = p2, p2
    check(B.botOnlyParty(a2) ~= nil, 'alliance: the same bots with no player in their alliance are a bot party')
    a2.alliance, b2.alliance = nil, nil
end

io.write(string.format('%d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
