-- (Squadmates V2 step 5, 2026-12-11) perks as world options (design 3.3): the presets "Squadmate comforts" and "Normal
-- rules" from the launcher (perks_config.lua), a GM's own setting per perk, and what each perk does when it is OFF:
-- a squad mate's body then plays by the normal rules, as an invited bot. The real v2/member.lua, squad_recruits.lua and
-- squad_recruit_kit.lua with the stand-ins of test_v2_body.lua.
--   luajit test_v2_perks.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_perks.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end

local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_v2_perks_state.lua'
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end

local NEEDED = 1000 -- exp for every next level, to keep the sums simple

-- the squad tables
local mates, jobs = {}, {}
function GetSquad(charid)
    local out = {}
    for id, m in pairs(mates) do
        if m.charid == charid then
            local j = {}
            for job, info in pairs(jobs[id] or {}) do j[job] = { level = info.level, exp = info.exp } end
            out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race, face = m.face, mjob = m.mjob, sjob = m.sjob, jobs = j }
        end
    end
    return out
end
local rowWrites = 0
function SetSquadJob(id, job, level, exp)
    rowWrites = rowWrites + 1
    jobs[id] = jobs[id] or {}
    jobs[id][job] = { level = level, exp = exp }
end
function GetSquadExpNeeded() return NEEDED end
-- squad.cpp AddSquadExp: exp into the row's job, levels at NEEDED, held at the cap
function AddSquadExp(id, job, gain, cap)
    local j = jobs[id][job]
    local gained = 0
    j.exp = j.exp + gain
    while j.exp >= NEEDED do
        if j.level >= cap then j.exp = NEEDED - 1; break end
        j.exp = j.exp - NEEDED
        j.level = j.level + 1
        gained = gained + 1
    end
    return { level = j.level, exp = j.exp, gained = gained }
end

local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
BotIsBot = function() return true end
BotList = function() return {} end
BotJoinParty = function() return true end
BotLogin = function() return true end
BotLogout = function() return true end

-- what a perk gives, laid over in memory (v2_body.cpp)
local memCap, memSkill = {}, {}
V2BodyEngine = function() return 1 end
V2BodyLevelCap = function(id, cap) memCap[id] = cap; return true end
V2BodySkill = function(id, skill, amount) memSkill[id .. ':' .. skill] = amount; return true end

-- the owner
local players = {}
local function newOwner(id, name)
    local vars = {}
    local o = {
        vars = vars,
        getID = function() return id end,
        getName = function() return name end,
        getCharVar = function(_, k) return vars[k] or 0 end,
        setCharVar = function(_, k, v) vars[k] = (v ~= 0) and v or nil end,
        getCharVarsWithPrefix = function(_, prefix)
            local out = {}
            for k, v in pairs(vars) do
                if k:sub(1, #prefix) == prefix then out[k] = v end
            end
            return out
        end,
        getLevelCap = function() return 75 end,
        getPartyWithTrusts = function() return {} end,
        printToPlayer = function() end,
        getLocalVar = function() return 0 end,
        setLocalVar = function() end,
    }
    players[id] = o
    return o
end

-- a bot body: its character's jobs in memory; setLevel as the GM command (exp one short of the next level)
local dbWrites = { levelCap = 0, skill = 0 }
local function newBody(id, name, main, sub, levels)
    local b = { jobs = {}, vars = {}, locals = {}, main = main, sub = sub, engaged = false, dead = false }
    for job, level in pairs(levels) do b.jobs[job] = { level = level, exp = 0 } end
    b.getID = function() return id end
    b.getName = function() return name end
    b.getPacketName = function() return name end
    b.getObjType = function() return 1 end
    b.getMainJob = function() return b.main end
    b.getSubJob = function() return b.sub end
    b.getMainLvl = function() return b.played or (b.jobs[b.main] or { level = 1 }).level end
    b.getSubLvl = function() return b.sub ~= 0 and math.floor(((b.jobs[b.sub] or { level = 1 }).level) / 2) or 0 end
    b.getJobLevel = function(_, job) return (b.jobs[job] or { level = 0 }).level end
    b.unlockJob = function(_, job) if job ~= 0 then b.jobs[job] = b.jobs[job] or { level = 1, exp = 0 } end end
    function b:getPet()
        return self.pet
    end

    function b:despawnPet()
        self.releasedBy = self.main
        self.pet = nil
    end

    b.changeJob = function(_, job) b.main = job end
    b.changesJob = function(_, job) b.sub = job end
    b.setLevel = function(_, level) b.jobs[b.main].level = level; b.played = nil; b.jobs[b.main].exp = NEEDED - 1 end
    -- as the binding: no argument reads the limit; a limit under its own level is the level it plays at
    b.hasStatusEffect = function() return false end
    b.updateHealth = function() end
    b.levelRestriction = function(_, n)
        if n == nil then return b.restrict or 0 end
        local own = (b.jobs[b.main] or { level = 1 }).level
        b.restrict = (n ~= 0) and n or nil
        b.played = (n ~= 0 and n < own) and n or nil
        return n
    end
    b.delExp = function(_, n) b.jobs[b.main].exp = math.max(0, b.jobs[b.main].exp - n) end
    b.getCharVar = function(_, k) return b.vars[k] or 0 end
    b.setCharVar = function(_, k, v) b.vars[k] = (v ~= 0) and v or nil end
    b.getLocalVar = function(_, k) return b.locals[k] or 0 end
    b.setLocalVar = function(_, k, v) b.locals[k] = v end
    b.isEngaged = function() return b.engaged end
    b.isDead = function() return b.dead end
    b.isAlive = function() return not b.dead end
    b.getZoneID = function() return 100 end
    b.getPos = function() return { x = 0, y = 0, z = 0 } end
    b.hasSpell = function() return true end
    b.getLevelCap = function() return 50 end
    b.setLevelCap = function() dbWrites.levelCap = dbWrites.levelCap + 1 end
    b.setSkillLevel = function() dbWrites.skill = dbWrites.skill + 1 end
    b.getCharSkillLevel = function() return 0 end
    b.getMaxSkillLevel = function(_, level) return level * 3 end
    b.hasLearnedWeaponskill = function() return true end
    return b
end
BotJobExp = nil -- set per case

package.preload['modules/module_utils'] = function()
    local overrides = {}
    Module = { new = function(_, name)
        return setmetatable({ name = name, overrides = overrides }, { __index = function(_, k)
            if k == 'addOverride' then
                return function(self, path, fn) overrides[path] = fn end
            end
            return function() end
        end })
    end }
    return true
end

xi = { recruits = { STATE_PATH = STATE }, squad = { MAX_SLOTS = 18, alliancesOn = function() return true end }, settings = { map = { EXP_RATE = 1 } }, objType = { TRUST = 4 }, skill = { HANDBELL = 3 } }
local function load(rel)
    local chunk = assert(loadfile(SERVER .. '/' .. rel))
    return chunk()
end
load('modules/custom/lua/squad_recruits.lua')
load('modules/custom/lua/squad_recruit_kit.lua')
package.path = SERVER .. '/?.lua;' .. package.path -- (require('modules/custom/v2/...') from the V2 files)
local bodyModule = load('modules/custom/v2/body.lua')
local R, K, M, B = xi.recruits, xi.recruits.kit, xi.v2.member, xi.v2.body
check(type(M) == 'table' and type(B) == 'table' and type(R.rebuild) == 'function' and type(K.settingsHome) == 'function',
    'the V2 pieces are there: xi.v2.member, xi.v2.body, R.rebuild, K.settingsHome')
M.OVERRIDE_KEEP_S = 0 -- (step 5b: a GM's settings are kept 10 s; these cases change them directly. Section 12 tests the keeping)

-- the world: an owner, a squad mate (id 7, slot 2) and its body (bot 16000020), a bot that is nobody's (16000030)
local owner = newOwner(21, 'Wildthing')
GetPlayerByID = function(id) return players[id] end
mates[7] = { charid = 21, slot = 2, name = 'Zelda', race = 6, face = 3, mjob = 5, sjob = 3 }
jobs[7] = { [5] = { level = 30, exp = 250 }, [3] = { level = 15, exp = 0 } }
local body = newBody(16000020, 'Zelda', 5, 3, { [5] = 30, [3] = 15 })
local stranger = newBody(16000030, 'Ayame', 1, 0, { [1] = 40 })
local st = R.loadState()
local e = { owner = 21, at = 1, out = 1, name = 'Zelda', mj = 5, ml = 30, sj = 3, sl = 7, ws = {}, mate = 7, built = 1, off = 0,
    snap = '', rec = 1, mn = 'Zelda', lk = 6 * 256 + 3 }
st[16000020] = e
SetServerVariable = function(k, v) serverVars[k] = v end
xi.zoneType, xi.zoneMisc = { CITY = 1 }, { MOGMENU = 32 }
local told = {}
owner.printToPlayer = function(_, s) told[#told + 1] = s end
local function toldAbout(word)
    for _, s in ipairs(told) do
        if s:find(word, 1, true) then return true end
    end
    return false
end

local function preset(name)
    package.preload[M.CONFIG_PATH] = function() return name and { preset = name } or nil end
    package.loaded[M.CONFIG_PATH] = nil
    return M.reload()
end

-- ------------------------------------------------------------ 1. the presets and a GM's own setting
check(preset(nil) == 'comforts', 'no launcher config: "Squadmate comforts" (the suggested default)')
for name in pairs(M.PERKS) do
    check(M.perk(body, name) == true and M.perk(stranger, name) == false, 'comforts: ' .. name .. ' on for a squad mate, never for an invited bot')
end
check(preset('normal') == 'normal', 'the launcher\'s "Normal rules"')
local on = 0
for name in pairs(M.PERKS) do
    if M.perk(body, name) then on = on + 1 end
end
check(on == 1 and M.perk(body, 'sharedGear') == true, 'Normal rules: every perk off for a squad mate too, but the squad\'s gear')
check(preset('nonsense') == 'comforts', 'a preset the server does not know: comforts')
preset('normal')
serverVars[M.PERK_VAR .. 'supplies'] = 1
check(M.perk(body, 'supplies') == true and M.perk(body, 'spells') == false, 'a GM\'s own setting wins over the preset (supplies on)')
local line = R.perksLine()
check(line.preset == 'mixed' and line.base == 'normal' and line.on == 'supplies,sharedGear', 'the menu line: mixed, from Normal rules, supplies on (and the squad\'s gear)')
serverVars[M.PERK_VAR .. 'supplies'] = 0
check(R.perksLine().preset == 'normal' and R.perksLine().on == 'sharedGear', 'back to the preset: only the squad\'s gear')
owner.getGMLevel = function() return 0 end
R.command(owner, 'perk', 'spells', 'on')
check(serverVars[M.PERK_VAR .. 'spells'] == nil and toldAbout('Only a GM'), 'only a GM sets a perk apart')
owner.getGMLevel = function() return 1 end
R.command(owner, 'perk', 'SPELLS', 'on')
check(serverVars[M.PERK_VAR .. 'spells'] == 1 and M.perk(body, 'spells') == true, 'a GM: !recruit perk spells on')
R.command(owner, 'perk', 'spells', 'preset')
check(serverVars[M.PERK_VAR .. 'spells'] == 0 and M.perk(body, 'spells') == false, '!recruit perk spells preset: back to Normal rules')
told = {}
R.command(owner, 'perks')
check(toldAbout('all off') and toldAbout('spells off'), '!recruit perks tells the launcher\'s choice and each perk')

-- ------------------------------------------------------------ 1b. (2026-12-14) the launcher's switch per perk
local function config(cfg)
    package.preload[M.CONFIG_PATH] = function() return cfg end
    package.loaded[M.CONFIG_PATH] = nil
    return M.reload()
end

local SWITCHED = { 'supplies', 'spells', 'maxSkills', 'keepLevel', 'fastRest', 'noShare', 'ownerMerits',
    'ownerProgress', 'jobAnywhere', 'levelLimit', 'noAfflictor' }
local function switches(value, but)
    local t = {}
    for _, name in ipairs(SWITCHED) do t[name] = value end
    if but then t[but] = not value end
    return t
end

check(not M.perPerk(), 'an older launcher (a preset alone): no switch per perk')
for _, one in ipairs(SWITCHED) do
    for _, value in ipairs({ true, false }) do
        check(config({ preset = 'comforts', notice = false, perks = switches(value, one) }) == 'chosen' and M.perPerk(), one .. ': chosen one by one')
        for _, name in ipairs(SWITCHED) do
            check(M.perk(body, name) == (name == one and not value or name ~= one and value), one .. ' alone ' .. tostring(not value) .. ': ' .. name)
            check(M.perk(stranger, name) == false, 'never for an invited bot')
        end
        check(M.perk(body, 'sharedGear') and M.perk(body, 'unseen'), 'the squad\'s gear and "unseen" have their own choices')
    end
end
check(config({ preset = 'comforts', notice = true, perks = switches(true) }) == 'comforts' and not M.perk(body, 'unseen'), 'all on, monsters notice them: only unseen off')
check(config({ preset = 'normal', notice = false, perks = switches(false) }) == 'normal' and M.perk(body, 'unseen') and not M.perk(body, 'spells'),
    'all off, monsters do not notice them')
check(config({ preset = 'normal', perks = {} }) == 'comforts' and M.perk(body, 'spells'), 'a perk the launcher does not name is on')
-- (2026-12-20, the owner) "Call back after a fall" retired: a launcher that still writes callBack changes nothing
local old = switches(true)
old.callBack = false
check(config({ preset = 'comforts', perks = old }) == 'comforts' and R.perksLine().on:find('callBack', 1, true) == nil,
    'retired: a saved callBack = false is ignored (all on stays "comforts", the menu line names no callBack)')
for _, name in ipairs(R.PERK_ORDER) do
    check(name ~= 'callBack', 'retired: callBack is not in the menu\'s perk order')
end
told = {}
R.command(owner, 'perk', 'callBack', 'off')
check(not toldAbout('The perk callBack') and toldAbout('Perks in this world'), 'retired: !recruit perk callBack off sets nothing (the perks are listed instead)')

-- the line for the menu: whole names, inside a chat line's 150 bytes
local sentLines = {}
local function perkLine()
    sentLines = {}
    owner.printToPlayer = function(_, s) sentLines[#sentLines + 1] = s end
    pcall(R.panel, owner)
    owner.printToPlayer = function(_, s) told[#told + 1] = s end
    for _, s in ipairs(sentLines) do
        if s:find('squadpanel:recperks|', 1, true) then return s end
    end
    return ''
end
for _, one in ipairs(SWITCHED) do
    config({ preset = 'comforts', perks = switches(true, one) })
    local l = perkLine()
    local on = ',' .. (l:match('recperks|mixed|(.*)$') or '') .. ','
    local whole = not on:find(',' .. one .. ',', 1, true)
    for _, name in ipairs(SWITCHED) do
        whole = whole and (name == one or on:find(',' .. name .. ',', 1, true) ~= nil)
    end
    check(#l > 0 and #l < 150 and whole, 'the menu line without ' .. one .. ': ' .. #l .. ' bytes, ' .. l)
end

-- a GM's own setting: in memory, until the next PLAY
config({ preset = 'comforts', perks = switches(true, 'spells') })
serverVars[M.PERK_VAR .. 'spells'], serverVars[M.PERK_VAR .. 'supplies'] = 1, 2
check(not M.perk(body, 'spells') and M.perk(body, 'supplies'), 'what a GM once set in the world no longer goes before the launcher\'s switch')
told = {}
R.command(owner, 'perk', 'spells', 'on')
check(M.perk(body, 'spells') and toldAbout('until the next PLAY') and serverVars[M.PERK_VAR .. 'spells'] == 1, 'a GM sets one, and is told how long it holds')
R.command(owner, 'perk', 'supplies', 'off')
check(not M.perk(body, 'supplies') and R.perksLine().preset == 'mixed', 'off too')
R.command(owner, 'perk', 'supplies', 'preset')
check(M.perk(body, 'supplies'), 'back to the launcher\'s choice')
config({ preset = 'comforts', perks = switches(true, 'spells') }) -- (the next PLAY)
check(not M.perk(body, 'spells'), 'the next PLAY: the launcher\'s switch again')
serverVars[M.PERK_VAR .. 'spells'], serverVars[M.PERK_VAR .. 'supplies'] = 0, 0
preset('normal')

-- (2026-12-14, alliances) the entry waivers: perks of the same presets, for every AI member (M.waived, not M.perk)
check(not toldAbout('allianceStory'), 'alliances off: !recruit perks lists no entry waiver')
check(M.waived('allianceStory') and M.waived('allianceLimbusKeys') and not M.waived('allianceFree'),
    'Normal rules: story access and the Limbus key items waived, a member pays and waits')
preset(nil)
check(M.waived('allianceStory') and M.waived('allianceLimbusKeys') and M.waived('allianceFree'), 'Squadmate comforts: all three waived')
check(M.perk(body, 'allianceStory') == false and M.PERKS.allianceStory == nil, 'not a body perk: M.perk does not know it')
check(R.perksLine().on:find('alliance', 1, true) == nil, 'the menu\'s perks line is unchanged')
check(M.waived('nonsense') == false and logs[#logs]:find('not on the waiver list', 1, true) ~= nil, 'an unknown waiver: not waived, logged')
preset('normal')
R.command(owner, 'perk', 'allianceStory', 'off')
check(serverVars[M.PERK_VAR .. 'allianceStory'] == nil, 'alliances off: !recruit perk does not know the waivers')
xi.alliance = {}
R.command(owner, 'perk', 'ALLIANCESTORY', 'off')
check(serverVars[M.PERK_VAR .. 'allianceStory'] == 2 and not M.waived('allianceStory'), 'alliances on, a GM: !recruit perk allianceStory off')
R.command(owner, 'perk', 'allianceFree', 'on')
check(M.waived('allianceFree'), 'a GM: allianceFree on under Normal rules')
told = {}
R.command(owner, 'perks')
check(toldAbout('allianceStory off*') and toldAbout('allianceLimbusKeys ON') and toldAbout('allianceFree ON*'), '!recruit perks lists the waivers with alliances on')
R.command(owner, 'perk', 'allianceStory', 'preset')
R.command(owner, 'perk', 'allianceFree', 'preset')
check(M.waived('allianceStory') and not M.waived('allianceFree'), 'back to the preset')
xi.alliance = nil

-- ------------------------------------------------------------ 2. "Levels when it falls" off: exp lost, levels too
BotJobExp = function(id, job) return id == 16000020 and body.jobs[job].exp or -1 end
jobs[7][5] = { level = 31, exp = 150 }
body.jobs[5] = { level = 30, exp = 850 } -- (the game took 300: down a level, 850 of 1000)
body.dead, body.vars.expLost = true, 300
local r = { fell = { zone = 100, x = 0, z = 0 } }
R.chargeFall(body, e, r)
check(jobs[7][5].level == 30 and jobs[7][5].exp == 850, 'off: the record loses the level too (31/150 - 300 = 30/850), as the character')
check(R.rebuild(body) == false, '(not built while it lies fallen)')
body.dead, body.vars.expLost = false, 0
body.jobs[5] = { level = 31, exp = 120 } -- (a Raise gave back 270: up again)
R.returnFall(body, e, r.fell.charge)
check(jobs[7][5].level == 31 and jobs[7][5].exp == 120, 'a Raise gives back what came back, up a level again (31/120)')
jobs[7][5] = { level = 1, exp = 40 }
body.jobs[5] = { level = 1, exp = 0 }
body.vars.expLost = 100
r = { fell = { zone = 100, x = 0, z = 0 } }
R.chargeFall(body, e, r)
check(jobs[7][5].level == 1 and jobs[7][5].exp == 0, 'never below level 1')
serverVars[M.PERK_VAR .. 'keepLevel'] = 1
jobs[7][5] = { level = 31, exp = 150 }
body.vars.expLost = 300
r = { fell = { zone = 100, x = 0, z = 0 } }
R.chargeFall(body, e, r)
check(jobs[7][5].level == 31 and jobs[7][5].exp == 0, 'on: its exp, never a level (as test_v2_body)')
-- (2026-12-19, Discord Euthice) the game asks before it puts a body down a level (charutils DelExperiencePoints)
check(M.keepsLevel(body) == true, 'on: the game keeps the body\'s level at a fall')
check(M.keepsLevel(stranger) == false, 'on: an invited bot loses its level as a player does')
check(M.keepsLevel(nil) == false, 'no character: the game\'s own rule')
serverVars[M.PERK_VAR .. 'keepLevel'] = 0
check(M.keepsLevel(body) == false, 'off: the game puts the body down a level, as the release does')
body.vars.expLost = 0
body.jobs[5] = { level = 31, exp = 0 }

-- ------------------------------------------------------------ 3. after a fall: its trip back (2026-12-19, travel time)
-- (perk on or off, a body at its Home Point is on its way while its trip runs; bots.lua's zone follow brings it)
players[16000020] = body
body.vars['[Bot]BackAt'] = os.time() + 300
check(R.onItsWay(16000020) == true, 'at its Home Point, its trip running: on its way')
body.vars['[Bot]BackAt'] = 0
check(R.onItsWay(16000020) == false, 'no trip: not on its way')
players[16000020] = nil
-- (round 7) a change of area is no fall: isDead() reads true while it zones (status Disappear), its HP is not 0
do
    local fellKey = string.format('SQUAD_FELL_%d', e.mate)
    local rr = {}
    owner.vars[fellKey] = nil
    body.dead, body.getHP = true, function() return 900 end
    local bodyZone, ownerZone = body.getZoneID, owner.getZoneID
    body.getZoneID, owner.getZoneID = function() return 230 end, function() return 100 end -- (not in its owner's area: no line)
    R.noteFall(body, owner, e, rr)
    check(owner.vars[fellKey] == nil and rr.fell == nil, '(round 7) zoning (isDead true, HP above 0): no fall noted')
    local charge = R.chargeFall
    R.chargeFall = function() end
    body.getHP = function() return 0 end
    R.noteFall(body, owner, e, rr)
    check(owner.vars[fellKey] == nil and rr.fell ~= nil, '(round 7) at 0 HP: the fall is noted (2026-12-19: its trip starts as it heads home)')
    local oldPos = body.getPos
    local at = body:getPos()
    body.dead = false
    body.getHP = function() return 900 end
    body.getPos = function() return { x = at.x, y = (at.y or 0) + 30, z = at.z } end
    owner.vars[fellKey] = os.time() -- (its trip home began)
    R.noteFall(body, owner, e, rr)
    check(owner.vars[fellKey] ~= nil, 'returning on a different floor is not a Raise at the fall site')
    body.getPos = oldPos
    rr.fell = { zone = body:getZoneID(), x = at.x, y = at.y, z = at.z }
    R.noteFall(body, owner, e, rr)
    check(owner.vars[fellKey] == nil, '... up again where it fell: a Raise, its trip is over')
    R.chargeFall = charge
    owner.vars[fellKey], body.dead, body.getHP = nil, false, nil
    body.getZoneID, owner.getZoneID = bodyZone, ownerZone
end

-- ------------------------------------------------------------ 3b. a fallen body called back (Discord bug report 2026-12-11)
local homepoints = {}
BotHomepoint = function(id) homepoints[#homepoints + 1] = id end
body.dead = true
body.vars['[Bot]BackAt'] = nil
body.getHP = function() return 0 end
-- (2026-12-20, the owner) the perk "Call back after a fall" is retired: a GM's old setting for it, or the preset, changes nothing
serverVars[M.PERK_VAR .. 'callBack'] = 2
local before = os.time()
check(R.riseOnCall(body, owner, e) == true and homepoints[1] == body:getID(), '(2026-12-19) called while it lies fallen: it rises at its Home Point at once, no wait before a call')
check(body.vars['[Bot]BackAt'] >= before + 300 and body.vars['[Bot]BackAt'] <= os.time() + 300 and body.vars['[Bot]HomeTrip'] == 1,
    '... and its trip back starts now: it arrives after the call/death timer (5 minutes)')
check(M.PERKS.callBack == nil and not M.perk(body, 'callBack') and M.preset() == 'normal', '(2026-12-20) "callBack" is no perk any more: an old GM setting "off" and Normal rules still release it')
serverVars[M.PERK_VAR .. 'callBack'] = nil
body.getHP = function() return 1000 end
check(R.riseOnCall(body, owner, e) == false and #homepoints == 1, '(review) not at 0 HP (it changes areas): nothing')
body.dead, body.getHP = false, nil
check(R.riseOnCall(body, owner, e) == false and #homepoints == 1, 'alive: nothing (a call never heals a living body)')
owner.vars['SQUAD_FELL_' .. e.mate] = nil
BotHomepoint = nil

-- ------------------------------------------------------------ 4. "Gil and drops" off: it keeps its share
local passes, takes = {}, {}
BotPass = function(id, slot) passes[#passes + 1] = slot end
-- (2026-12-11, Discord bug report) bots.cpp BotOwnerTakes: the owner lots once everyone else passed (its own rules in C++)
BotOwnerTakes = function(playerId, slot) takes[#takes + 1] = { playerId, slot }; return true end
body.gil = 500
body.getGil = function() return body.gil end
body.delGil = function(_, n) body.gil = body.gil - n; return true end
body.getTreasurePool = function() return { getItems = function() return { { id = 4096, slotId = 0 } } end } end
owner.gil = 0
owner.getGil = function() return owner.gil end
owner.addGil = function(_, n) owner.gil = owner.gil + n end
local rr = { }
check(R.handOver(16000020, body, owner, rr, 300) == false and #passes == 0 and body.gil == 500 and owner.gil == 0,
    'off: nothing passed, its gil kept (the world\'s loot option, as any bot)')
check(#takes == 0, 'off: nobody lots for you (the pool works as for any party)')
serverVars[M.PERK_VAR .. 'noShare'] = 1
check(R.handOver(16000020, body, owner, rr, 300) == true and #passes == 1 and owner.gil == 200 and body.gil == 300,
    'on: it passes its drops and hands you its gil (200 since the last look)')
check(#takes == 1 and takes[1][1] == owner:getID() and takes[1][2] == 0,
    'on: after its pass, you take the item when everyone else passed (BotOwnerTakes, your id and the slot)')
-- (2026-12-18, Discord Jaymz) a Rare you already hold can never be yours: it lots on it itself instead of passing
do
    local lots, oldFlag, oldItem = {}, xi.itemFlag, GetReadOnlyItem
    xi.itemFlag = { RARE = 0x8000 }
    GetReadOnlyItem = function(id) return { getFlag = function() return id == 13000 and 0x8000 or 0 end } end
    BotLot = function(id, slot) lots[#lots + 1] = slot; return true, '' end
    owner.hasItem = function(_, id) return id == 13000 end
    body.getTreasurePool = function() return { getItems = function()
        return { { id = 4096, slotId = 0 }, { id = 13000, slotId = 1 } }
    end } end
    passes, takes = {}, {}
    R.handOver(16000020, body, owner, rr, 300)
    check(#lots == 1 and lots[1] == 1 and #passes == 1 and passes[1] == 0, 'on: a Rare you hold: it lots (slot 1); the rest it passes (slot 0)')
    BotLot = function() return false, 'already acted' end
    passes = {}
    R.handOver(16000020, body, owner, rr, 300)
    check(#passes == 1 and passes[1] == 0, 'next look: its lot stands (no pass that would take it back)')
    BotLot = function() return false, 'rare held' end
    passes = {}
    R.handOver(16000020, body, owner, rr, 300)
    check(#passes == 2, 'it holds that Rare too: it passes, as before')
    owner.hasItem = function() return false end
    passes = {}
    R.handOver(16000020, body, owner, rr, 300)
    check(#passes == 2, 'a Rare you do not hold: it passes, as before (yours to take)')
    BotLot, owner.hasItem, xi.itemFlag, GetReadOnlyItem = nil, nil, oldFlag, oldItem
    body.getTreasurePool = function() return { getItems = function() return { { id = 4096, slotId = 0 } } end } end
end
BotOwnerTakes = nil
serverVars[M.PERK_VAR .. 'noShare'] = 0

-- ------------------------------------------------------------ 5. "Limit breaks, weapon skills" off: nothing borrowed
local gone = {}
body.delLearnedWeaponskill = function(_, w) gone[#gone + 1] = w end
body.addLearnedWeaponskill = function() error('borrowed with the perk off') end
e.ws = { 3, 9 }
memCap[16000020] = nil
R.sync(body, owner, e)
check(#gone == 2 and #e.ws == 0 and memCap[16000020] == nil, 'off: what it borrowed goes back, no level cap laid over')

-- ------------------------------------------------------------ 6. "Spells" and "Skills" off
local added = {}
body.hasSpell = function() return false end
body.addSpell = function(_, id) added[#added + 1] = id end
GetSquadUnlocks = function() return { [60000 + 23] = true } end
package.loaded['modules/custom/lua/bots_party'] = { learn = function() end } -- (what a bot player learns: bots_party.lua's own tests)
GetSpell = function() return { getLevel = function() return 1 end } end
memSkill = {}
jobs[7][5] = { level = 32, exp = 0 }
check(R.rebuild(body) == true and body.jobs[5].level == 32, '(a new level from the record)')
check(#added == 0, 'Spells off: not the scroll its squad learned (it learns as a bot player)')
check(next(memSkill) == nil, 'Skills off: not raised to the cap')
serverVars[M.PERK_VAR .. 'spells'], serverVars[M.PERK_VAR .. 'maxSkills'] = 1, 1
jobs[7][5] = { level = 33, exp = 0 }
-- A party synced to this recruit keeps its old cap until SquadSyncLevelled.
-- The shared scroll becomes usable at the new level on this very pass.
local oldSync = SquadSyncLevelled
body:levelRestriction(32)
GetSpell = function() return { getLevel = function(_, job) return job == 5 and 33 or 255 end } end
SquadSyncLevelled = function(member, _, level) member:levelRestriction(level) end
R.rebuild(body)
check(body:getMainLvl() == 33 and added[1] == 23, 'newly usable shared scroll reaches the synced level-up')
body:levelRestriction(0)
SquadSyncLevelled = oldSync
GetSpell = function() return { getLevel = function() return 1 end } end
check(added[1] == 23 and next(memSkill) ~= nil, 'on: the squad\'s scroll, and the caps in memory')
serverVars[M.PERK_VAR .. 'spells'], serverVars[M.PERK_VAR .. 'maxSkills'] = 0, 0

-- ------------------------------------------------------------ 7. "Changing jobs" off: in a town
local town = false
body.getZone = function() return { getTypeMask = function() return 0 end } end
body.canUseMisc = function() return town end
mates[7].mjob = 3
told = {}
R.rebuild(body)
check(body.main == 5 and toldAbout('next time it is in a town'), 'off, in the field: its job change waits for a town (told once)')
jobs[7][5] = { level = 34, exp = 0 }
R.rebuild(body)
check(body.main == 5 and body.jobs[5].level == 34, 'meanwhile the job it is on follows its record (34)')
town = true
R.rebuild(body)
check(body.main == 3, 'in a town: the job change is made')
mates[7].mjob, town = 5, false
serverVars[M.PERK_VAR .. 'jobAnywhere'] = 1
R.rebuild(body)
check(body.main == 5, 'on: anywhere')
serverVars[M.PERK_VAR .. 'jobAnywhere'] = 0

-- A town-only change does not take away the current job's pet in the field.
local DRG, RDM = 14, 5
mates[7].mjob, town = DRG, true
jobs[7][DRG] = { level = 34, exp = 0 }
R.rebuild(body)
local wyvern = {}
body.pet = wyvern
mates[7].mjob, town = RDM, false
R.rebuild(body)
check(body.main == DRG and body:getPet() == wyvern, 'pending town change keeps the wyvern')
town = true
R.rebuild(body)
check(body.main == RDM and body:getPet() == nil and body.releasedBy == DRG, 'town change releases the wyvern')
town = false

-- ------------------------------------------------------------ 8. "Gear" and "Supplies" off
check(K.sharedGear(body) == true and K.sharedGear(stranger) == false, 'Normal rules: the squad\'s outfit is issued (Yenkei), not to an invited bot')
serverVars[M.PERK_VAR .. 'sharedGear'] = 2
M.forget()
check(K.sharedGear(body) == false, 'a GM turned Gear off: nothing issued, it wears what it carries')
serverVars[M.PERK_VAR .. 'sharedGear'] = 0
M.forget()
check(M.perk(body, 'supplies') == false, 'Supplies off: the bots\' own supply rules (squad_recruit_kit.lua L.supplyMode)')

-- ------------------------------------------------------------ 9. (step 5b) "Level: never above yours"
xi.effect = { LEVEL_RESTRICTION = 143, LEVEL_SYNC = 269, HEALING = 2, DISEASE = 31, PLAGUE = 32, CURSE_II = 20 }
local effects, restricted = {}, {}
body.hasStatusEffect = function(_, id) return effects[id] == true end
body.levelRestriction = function(_, n)
    if n == nil then
        return body.restrict or 0
    end

    restricted[#restricted + 1] = n
    body.restrict = (n ~= 0) and n or nil
end
body.getMainLvl = function()
    local own = (body.jobs[body.main] or { level = 1 }).level
    return (body.restrict and body.restrict < own) and body.restrict or own
end
local healthAt -- the level its Max HP and Max MP were last worked out at (levelRestriction does not do that)
body.updateHealth = function() healthAt = body:getMainLvl() end
owner.level = 30
owner.getMainLvl = function() return owner.level end
body.jobs[5].level = 40
local lr = {}
check(R.levelLimit(body, owner, lr) == false and #restricted == 0, 'off (Normal rules): above its owner, it plays at its own level')
serverVars[M.PERK_VAR .. 'levelLimit'] = 1
told = {}
check(R.levelLimit(body, owner, lr) == true and restricted[1] == 30 and body:getMainLvl() == 30 and lr.lvlCap == 30,
    'on: at its owner\'s level (40 -> 30), in memory (levelRestriction)')
check(healthAt == 30, '... and with the HP and MP of that level')
check(toldAbout('plays at your level (30)'), '... and its owner is told once')
check(R.levelLimit(body, owner, lr) == false and #restricted == 1, 'laid already: nothing more at the next pass')
body.restrict = nil -- (a change of area: built at its own level again)
check(R.levelLimit(body, owner, lr) == true and restricted[2] == 30, 'after a change of area it is laid again')
owner.level = 45
check(R.levelLimit(body, owner, lr) == true and restricted[3] == 0 and body:getMainLvl() == 40 and lr.lvlCap == nil,
    'its owner went past it: its own level again (the limit taken off)')
check(healthAt == 40, '... and its own HP and MP')
check(R.levelLimit(body, owner, lr) == false and #restricted == 3, 'not above its owner: nothing to do')
owner.level = 30
R.levelLimit(body, owner, lr)
effects[xi.effect.LEVEL_SYNC] = true
check(R.levelLimit(body, owner, lr) == false and #restricted == 4 and lr.lvlCap == nil, 'Level Sync on it: the game\'s, never touched')
effects[xi.effect.LEVEL_SYNC] = nil
serverVars[M.PERK_VAR .. 'levelLimit'] = 0
body.restrict = 30
lr.lvlCap = 30
check(R.levelLimit(body, owner, lr) == true and restricted[#restricted] == 0 and lr.lvlCap == nil, 'the perk off: ours is taken off')
check(R.levelLimit(stranger, owner, {}) == false, 'an invited bot: never')
do
    local priorAdded, priorSpell = added, GetSpell
    serverVars[M.PERK_VAR .. 'spells'], serverVars[M.PERK_VAR .. 'levelLimit'] = 1, 1
    GetSpell = function() return { getLevel = function(_, job) return job == 5 and 31 or 255 end } end
    added, owner.level = {}, 30
    local state = {}
    R.levelLimit(body, owner, state, e)
    check(#added == 0, 'lowering the cap grants no shared spell above it')
    owner.level = 31
    R.levelLimit(body, owner, state, e)
    check(added[1] == 23, 'an owner level gain unlocks the matching shared scroll without a job rebuild')
    R.levelLimit(body, owner, state, e)
    check(#added == 1, 'an unchanged cap does not refresh the spell book again')
    serverVars[M.PERK_VAR .. 'spells'] = 0
    owner.level = 32
    R.levelLimit(body, owner, state, e)
    check(#added == 1, 'an owner level gain respects disabled spell sharing')
    serverVars[M.PERK_VAR .. 'spells'], serverVars[M.PERK_VAR .. 'levelLimit'] = 1, 0
    R.levelLimit(body, owner, state, e)
    check(#added == 2, 'removing the level limit refreshes the shared scrolls')
    serverVars[M.PERK_VAR .. 'spells'] = 0
    owner.level, added, GetSpell = 30, priorAdded, priorSpell
end
-- A returning character may briefly have a higher job level than its card.
-- The restriction must still apply, but its login level is not the recruit's.
do
    local prior = xi.alliance
    local card = { id = 7, mjob = 5, jobs = { [5] = { level = 55 } } }
    local cache = { [21] = { card } }
    local notice = {}
    xi.alliance = { notice = function(_, key) notice[#notice + 1] = key end }
    owner.level, body.jobs[5].level, body.restrict = 66, 75, nil
    serverVars[M.PERK_VAR .. 'levelLimit'] = 1
    local state = {}
    check(R.levelLimit(body, owner, state, e, cache) and body:getMainLvl() == 66, 'cap protects a high login body')
    check(#notice == 0, 'level 55 card must not be announced as playing at 66')
    body.jobs[5].level = 55
    check(R.levelLimit(body, owner, state, e, cache) and body:getMainLvl() == 55 and #notice == 0, 'after the card applies it stays at 55')
    body.jobs[5].level, card.jobs[5].level = 75, 75
    check(R.levelLimit(body, owner, state, e, cache) and #notice == 1 and notice[1] == 'lvlcap:66', 'an actual 75 to 66 cap is announced once')
    check(not R.levelLimit(body, owner, state, e, cache) and #notice == 1, 'no second notice')
    xi.alliance = nil
    told = {}
    card.jobs[5].level, body.restrict = 53, nil
    R.levelLimit(body, owner, {}, e, cache)
    check(not toldAbout('plays at your level (66)'), 'the single recruit fallback also respects a level 53 card')
    xi.alliance, owner.level, body.restrict = prior, 30, nil
    serverVars[M.PERK_VAR .. 'levelLimit'] = 0
end
body.jobs[5].level = 34

-- ------------------------------------------------------------ 10. (step 5b) "Merits: yours replace its own"
local laid = {}
V2BodyMerits = function(id, ownerId)
    local was = laid[id] or 0
    laid[id] = (ownerId ~= 0) and ownerId or nil
    return was ~= ownerId
end
local mr = {}
check(R.ownerMerits(16000020, body, owner, mr) == false and laid[16000020] == nil, 'off: its own merits')
serverVars[M.PERK_VAR .. 'ownerMerits'] = 1
check(R.ownerMerits(16000020, body, owner, mr) == true and laid[16000020] == 21 and mr.meritsOf == 21, 'on: its owner\'s count (V2BodyMerits)')
serverVars[M.PERK_VAR .. 'ownerMerits'] = 0
check(R.ownerMerits(16000020, body, owner, mr) == true and laid[16000020] == nil and mr.meritsOf == nil, 'off again: its own')
check(R.ownerMerits(16000030, stranger, owner, {}) == false and laid[16000030] == nil, 'an invited bot: never')
-- dismissed: the next pass gives it its own merits back before anything else
serverVars[M.PERK_VAR .. 'ownerMerits'] = 1
local runMr = { meritsOf = 21 }
laid[16000020] = 21
R.ownerMerits(16000020, nil, nil, runMr)
check(laid[16000020] == nil and runMr.meritsOf == nil, 'dismissed, released or offline: its own merits again')
serverVars[M.PERK_VAR .. 'ownerMerits'] = 0

-- ------------------------------------------------------------ 11. (step 5b) "Resting: fast"
_G.super = function(target, effect) -- the game's (or the era's) healing tick
    local tick = effect:getTickCount()
    if tick > 1 then
        target.hp = math.min(target.maxHP, target.hp + 10 + (tick - 2))
        target.mp = math.min(target.maxMP, target.mp + 12 + (tick - 2))
    end
end
local restModule = load('modules/custom/v2/rest.lua')
local tickFn = restModule and restModule.overrides and restModule.overrides['xi.effects.healing.onEffectTick']
check(type(tickFn) == 'function', 'v2/rest.lua overrides the healing tick')
xi.mod = { HPHEAL = 1, MPHEAL = 2, CLEAR_MIND = 3 }
for _, who in ipairs({ body, stranger }) do
    who.hp, who.mp, who.maxHP, who.maxMP = 100, 50, 1000, 400
    who.getHP = function() return who.hp end
    who.getMP = function() return who.mp end
    who.getMaxHP = function() return who.maxHP end
    who.getMaxMP = function() return who.maxMP end
    who.getMod = function() return 0 end
    who.addHPLeaveSleeping = function(_, n) who.hp = math.min(who.maxHP, who.hp + n) end
    who.addMP = function(_, n) who.mp = math.min(who.maxMP, who.mp + n) end
    who.hasStatusEffect = function(_, id) return id == xi.effect.HEALING end
end
local function tickOf(n) return { getTickCount = function() return n end } end
tickFn(body, tickOf(1))
check(body.hp == 100 and body.mp == 50, 'off: as a player, nothing at the first tick')
tickFn(body, tickOf(3))
check(body.hp == 111 and body.mp == 63, 'off: the game\'s amounts (+11 HP, +13 MP at tick 3)')
serverVars[M.PERK_VAR .. 'fastRest'] = 1
body.hp, body.mp = 100, 50
tickFn(body, tickOf(1))
check(body.hp == 200 and body.mp == 90, 'on: the first tick heals too, a squad mate\'s 10% (100 HP, 40 MP)')
tickFn(body, tickOf(3))
check(body.hp == 302 and body.mp == 132, 'on, tick 3: 10% plus 2 for the ticks before (102 HP, 42 MP), the game\'s part included')
stranger.hp, stranger.mp = 100, 50
tickFn(stranger, tickOf(3))
check(stranger.hp == 111 and stranger.mp == 63, 'an invited bot or a player: the game\'s amounts only')
body.hasStatusEffect = function(_, id) return id == xi.effect.HEALING or id == xi.effect.DISEASE end
local hpWas = body.hp
tickFn(body, tickOf(4))
check(body.hp == hpWas + 12, 'diseased: nothing added to the game\'s tick')
body.hasStatusEffect = function() return false end
hpWas = body.hp
tickFn(body, tickOf(5))
check(body.hp == hpWas + 13, 'its rest stopped in that tick (an avatar out): nothing added')
serverVars[M.PERK_VAR .. 'fastRest'] = 0

-- ------------------------------------------------------------ 12. (step 5b, performance) a GM's settings are kept 10 s
local reads = 0
GetServerVariable = function(k) reads = reads + 1; return serverVars[k] or 0 end
M.OVERRIDE_KEEP_S = 10
M.forget()
for _ = 1, 50 do
    M.perk(body, 'supplies')
end

check(reads == 1, 'fifty questions for one perk: one read from the database (' .. reads .. ')')
owner.getGMLevel = function() return 1 end
R.command(owner, 'perk', 'supplies', 'on')
check(M.perk(body, 'supplies') == true and reads == 2, '!recruit perk: forgotten at once, the change counts at the next question')
R.command(owner, 'perk', 'supplies', 'preset')
M.OVERRIDE_KEEP_S = 0
GetServerVariable = function(k) return serverVars[k] or 0 end

-- ------------------------------------------------------------ 13. (step 5b) a call is timed; the pass can be measured
logs = {}
local cr = { calledAt = 1000, loginT = 1000, builtT = 1002 }
R.callDone('Zelda', cr, 1002)
check(logs[1] == '[recruits] Zelda called: logged in after 0 s, built after 2 s, in your party after 2 s', 'the call in the log: ' .. tostring(logs[1]))
check(cr.calledAt == nil and R.calls[#R.calls].joined == 2, '... and kept for !recruit perf')
check(R.TICK_BUSY == 1 and R.SETTLE_S == 2, 'a call: a pass every second, 2 s after the log in (design 9.1: under 3 s)')
told = {}
owner.getGMLevel = function() return 0 end
R.command(owner, 'perf', 'on')
check(R.perf.on ~= true and toldAbout('Only a GM'), 'only a GM measures the pass')
owner.getGMLevel = function() return 1 end
R.command(owner, 'perf', 'on')
check(R.perf.on == true, '!recruit perf on')
R.tick(os.time() + 1)
check(R.perf.passes >= 1 and R.perfLine():find('passes in', 1, true) ~= nil, 'a pass measured: ' .. R.perfLine())
told = {}
R.command(owner, 'perf')
check(toldAbout('Zelda: logged in after 0 s') and toldAbout('The pass:'), '!recruit perf: the last calls and the pass')
R.command(owner, 'perf', 'off')
check(R.perf.on == false, '!recruit perf off')

-- ------------------------------------------------------------ 13b. (2026-12-14, Discord Jaymz) the Curse in Beadeaux
do
    local cursed, over = 0, nil
    local preload, module, super0 = package.preload['modules/module_utils'], Module, super
    package.preload['modules/module_utils'] = function() return true end
    Module = { new = function() return { addOverride = function(_, name, fn) over = { name, fn } end } end }
    super = function() cursed = cursed + 1 end
    assert(loadfile(SERVER .. '/modules/custom/late/beadeaux_squad_curse.lua'))()
    check(over[1] == 'xi.zones.Beadeaux.Zone.onTriggerAreaEnter', 'the Curse: the area\'s own handler')
    preset(nil)
    over[2](body, {})
    check(cursed == 0, 'Squadmate comforts: a squad mate is spared')
    over[2](stranger, {})
    over[2](owner, {})
    check(cursed == 2, 'an invited bot and you are cursed as before')
    preset('normal')
    over[2](body, {})
    check(cursed == 3, 'Normal rules: the squad mate too')
    preset(nil)
    package.preload['modules/module_utils'], Module, super = preload, module, super0
end

-- ------------------------------------------------------------ 14. (2026-12-11, Discord) "Monsters don't notice it"
-- players want squad mates that monsters ignore, as trusts were: a perk of Squadmate comforts. The recruit pass keeps the
-- map server's list (V2BodyUnseen, v2_body.cpp; mob_controller.cpp CanAggroTarget skips those characters)
local unseenSet, noShareSet = {}, {}
V2BodyNoShare = function(id, on)
    noShareSet[id] = on
    return true
end
V2BodyUnseen = function(id, on)
    unseenSet[id] = on
    return true
end

check(M.PERKS.unseen == true and R.PERK_ORDER[#R.PERK_ORDER] == 'unseen', 'the perk is on the list and in the menu line')
preset(nil)
check(M.perk(body, 'unseen') == true and M.perk(stranger, 'unseen') == false, 'comforts: on for a squad mate, never for an invited bot')
local realBotList = BotList
local online = true
BotList = function()
    return { [16000020] = { online = online } }
end

players[16000020] = body
local clock = 2000000000 -- (after every pass above)
R.tick(clock)
check(unseenSet[16000020] == true, 'comforts: a called body is not noticed by monsters')
preset('normal')
clock = clock + 100
R.tick(clock)
check(unseenSet[16000020] == false, 'Normal rules: monsters notice it as any player')
preset(nil)
clock = clock + 100
R.tick(clock)
check(unseenSet[16000020] == true, 'back on Squadmate comforts: not noticed again')
-- BotList counts zoning as online even while GetPlayerByID returns nil.
do
    local function pass(label, want)
        clock = clock + 100
        R.tick(clock)
        check(unseenSet[16000020] == want, label)
    end

    players[16000020] = nil
    pass('unseen survives a missing character during zoning', true)
    check(noShareSet[16000020] == true, 'the loot flag also survives zoning with the perk active')
    config({ preset = 'comforts', notice = false, perks = switches(true, 'noShare') })
    pass('disabling only the loot flag leaves unseen in place', true)
    check(noShareSet[16000020] == false, 'changing loot rules during transit clears the cached pass')
    preset(nil)
    pass('unseen stays on through a second transit pass', true)
    check(noShareSet[16000020] == false, 'the missing character does not acquire a fresh loot flag')
    players[16000020] = body
    pass('unseen still on when the character returns', true)
    check(noShareSet[16000020] == true, 'a returning character picks up its loot setting')
    players[16000020] = nil
    config({ preset = 'comforts', notice = true, perks = switches(true) })
    pass('monsters notice switch clears unseen during transit', false)
    config({ preset = 'comforts', notice = false, perks = switches(true) })
    pass('a missing character does not acquire a new unseen flag', false)
    players[16000020] = body
    pass('called body reacquires unseen on its return', true)
    players[16000020] = nil
    e.out = 0
    pass('dismissal during transit removes unseen', false)
    e.out = 1
    players[16000020] = body
    pass('recall restores unseen', true)
    players[16000020] = nil
    online = false
    pass('truly offline removes unseen', false)
    online = true
    players[16000020] = body
    preset(nil)
    pass('called body after login gets unseen', true)
end

e.out = 0
clock = clock + 100
R.tick(clock)
check(unseenSet[16000020] == false, 'dismissed: noticed again')
-- BotLogin zones in synchronously. The recruit is already a possible
-- aggro target before the next pass through BotList.
do
    local oldLogin, oldPlace, oldPace = BotLogin, BotPlace, xi.v2.pace
    local id, attempts, allow = 16000020, 0, false
    local oldPos, oldZone = owner.getPos, owner.getZoneID
    owner.getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end
    owner.getZoneID = function() return 100 end -- (a log in asks whether its saved place is in its owner's area)
    xi.v2.pace = { beside = function() return 1, 0, 1 end }
    BotPlace = function() return true end
    BotLogin = function(who)
        assert(who == id)
        attempts = attempts + 1
        if allow then players[id], online = body, true end
        return allow
    end
    players[id], online, e.out = nil, false, 1
    clock = clock + 100
    R.tick(clock)
    check(attempts == 1 and not unseenSet[id] and not noShareSet[id], 'a failed login grants no perks')
    allow, clock = true, clock + 100
    R.tick(clock)
    check(attempts == 2 and online, 'the second login returns a character on this pass')
    check(unseenSet[id], 'the first visible frame already has aggro protection')
    check(noShareSet[id], 'the first visible frame already has the correct pool flag')
    owner.getPos, owner.getZoneID = oldPos, oldZone
    BotLogin, BotPlace, xi.v2.pace = oldLogin, oldPlace, oldPace
end
e.out = 1
BotList = realBotList
players[16000020] = nil

-- ------------------------------------------------------------ 15. (2026-12-15, Discord Jaymz) dismissed while it lay dead
do
    local homes, online = {}, false
    BotHomepoint = function(id) homes[#homes + 1] = id end
    BotList = function() return { [16000020] = { online = online } } end
    owner.vars['SQUAD_FELL_' .. e.mate] = 0 -- (2026-12-19: no fall waiting, call_timer.lua)
    body.vars['[Bot]BackAt'] = nil -- (no trip running from section 3b)
    e.out = 0
    R.call(owner, tostring(16000020), true) -- (2026-12-20, review: the player's own call, timed)
    online, players[16000020], body.dead = true, body, true
    local hpBefore = body.getHP
    body.getHP = function() return 0 end -- (a fall is at 0 HP: alliances' noteFall, round 7)
    owner.vars['SQUAD_FELL_' .. e.mate] = 0
    clock = clock + 100
    R.tick(clock)
    check(homes[1] == 16000020, 'called, it logged in dead: it rises at its Home Point')
    check((owner.vars['SQUAD_FELL_' .. e.mate] or 0) > 0 and (body.vars['[Bot]BackAt'] or 0) > os.time(),
        '... and travels back from there: one trip, starting as it heads home (2026-12-19)')
    homes = {}
    clock = clock + 100
    R.tick(clock)
    check(#homes == 0, 'still down at the next look: it is not sent home twice')
    body.dead, e.out, body.getHP = false, 1, hpBefore
    BotList, players[16000020], BotHomepoint = realBotList, nil, nil
end

-- ------------------------------------------------------------ 16. (2026-12-20, the owner's live test) how long, once
-- a call in the field: one line how long it travels (call_timer.lua T.tellOnWay); the member says it in its party once it
-- is there (T.sayOnWay); a second call tells the player again, the member does not repeat itself
do
    local said = {}
    local realChat = BotChat
    BotChat = function(id, kind, text) said[#said + 1] = text return true end
    BotList = function() return { [16000020] = { online = false } } end
    local offlineVars = {}
    GetCharVar = function(id, k) return (offlineVars[id] or {})[k] or 0 end
    SetCharVar = function(id, k, v) offlineVars[id] = offlineVars[id] or {} offlineVars[id][k] = v end
    body.vars['[Bot]BackAt'] = nil
    e.out = 0
    xi.callTimer.forgetTold()
    told = {}
    -- (2026-12-20, the #170 soak: the old count looked only at the "is on the way" line) every line the player read
    local function onWay()
        return #told, told[#told], table.concat(told, ' | ')
    end

    R.call(owner, tostring(16000020), true)
    local n, last, all = onWay()
    check(n == 1 and last == '[Recruit] Zelda is on the way: about 5 min.' and #said == 0,
        'a call in the field: one line how long, the party line waits for it to join: ' .. all)
    check(xi.callTimer.saysOnWay(16000020) == true, '... it is to say it once it is with you')
    told = {}
    clock = clock + 1
    e.out = 0
    R.call(owner, tostring(16000020), true)
    n, last, all = onWay()
    check(n == 1 and last == '[Recruit] Zelda is on the way: about 5 min.' and #said == 0, 'called again: told again, nothing said twice: ' .. all)
    told = {}
    clock = clock + 1
    e.out = 0
    R.call(owner, tostring(16000020), true, true)
    n, last, all = onWay()
    check(n == 1 and last == '[Recruit] Zelda is on the way: about 5 min.',
        '(#180) the squad\'s own Call (quiet) still tells how long its trip takes, its one line: ' .. all)
    body.vars['[Bot]BackAt'], e.out = nil, 1

    -- (#170 soak) called while offline in your own area: it walks over, no trip. "is on the way." when it is called, and its
    -- join a moment later (the recruits' pass) says nothing more: one line, not two
    local zoneWas, partyWas, leaderWas, inPartyWas = owner.getZoneID, owner.getParty, owner.getPartyLeader, body.getPartyLeader
    owner.getZoneID = function() return 100 end
    owner.getParty = function() return { owner } end
    owner.getAlliance = function() return { owner } end
    owner.getPartyLeader = function() return nil end
    body.getPartyLeader = function() return nil end
    local joined = 0
    local joinWas = BotJoinParty
    BotJoinParty = function() joined = joined + 1 return true end
    xi.callTimer.forgetTold()
    told, e.out, body.vars['[Bot]BackAt'] = {}, 0, nil
    clock = clock + 400
    BotList = function() return { [16000020] = { online = false, zone = 100 } } end
    R.call(owner, tostring(16000020), true)
    BotList = function() return { [16000020] = { online = true, zone = 100 } } end
    players[16000020] = body
    for _ = 1, 3 do
        clock = clock + 1
        R.tick(clock)
    end

    n, last, all = onWay()
    check(joined >= 1 and n == 1 and last == '[Recruit] Zelda is on the way.' and #said == 0,
        string.format('(#170 soak) called while offline in your area: one line, its join says nothing more (%d joins): %s', joined, all))
    told, joined = {}, 0
    xi.callTimer.forgetTold() -- (T.TOLD_S later: this file keeps the real os.time)
    clock = clock + 1
    R.tick(clock)
    check(joined >= 1 and #told == 0, string.format("a join long after the call: \"joined your party.\" goes to the log only (#180, a routine line) (%d joins): %s", joined, table.concat(told, " | ")))
    xi.callTimer.forgetTold()
    told, e.out, body.vars['[Bot]BackAt'] = {}, 0, nil
    clock = clock + 400
    BotList = function() return { [16000020] = { online = false, zone = 100 } } end
    R.call(owner, tostring(16000020), true, true)
    check(#told == 0 and e.out == 1, '(#180) the squad\'s own Call (quiet) of one that comes now (your area, no trip): the log only: ' .. table.concat(told, ' | '))
    BotJoinParty, players[16000020] = joinWas, nil
    owner.getZoneID, owner.getParty, owner.getAlliance, owner.getPartyLeader, body.getPartyLeader = zoneWas, partyWas, nil, leaderWas, inPartyWas
    body.vars['[Bot]BackAt'], e.out = nil, 1
    BotList, BotChat, GetCharVar, SetCharVar = realBotList, realChat, nil, nil
    xi.callTimer.forgetTold()
end

-- A bot released with its card deleted has no further recruit tick to clear the
-- engine's id-based flags, including when it disappears during zoning.
preset(nil)
do
    local id = 16000020
    players[id], e.out, e.rec, e.ws = body, 1, 1, {}
    DeleteSquadMate = function(charId, slot)
        assert(charId == owner:getID() and slot == 2)
        mates[7] = nil
    end
    BotList = function() return { [id] = { online = true } } end
    R.tick(clock + 100)
    check(unseenSet[id] and noShareSet[id], 'before release both switches are on')
    players[id] = nil
    check(R.release(owner, tostring(id)) and st[id] == nil and not mates[7], 'release forgets the row')
    check(unseenSet[id] == false, 'a free bot may be detected again without another recruit tick')
    check(noShareSet[id] == false, 'a free bot may win drops again without another recruit tick')
end
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end
io.write(string.format('test_v2_perks: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
