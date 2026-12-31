-- (Squadmates V2 step 3, 2026-12-11) the body: built from the record, exp paid into it, no copying back and forth,
-- control and perks asked by name, perks laid over in memory. The real v2/member.lua, v2/body.lua,
-- squad_recruits.lua and squad_recruit_kit.lua are loaded with stand-ins for the map server: the squad tables in
-- memory, an owner with char vars and a bot body with jobs, levels, exp and skills.
-- Twenty calls through stale settings must preserve experience, including deaths and raises.
--   luajit test_v2_body.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_body.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end

local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_v2_body_state.lua'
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
    b.changeJob = function(_, job) b.main = job end
    b.changesJob = function(_, job) b.sub = job end
    b.setLevel = function(_, level) b.jobs[b.main].level = level; b.played = nil; b.jobs[b.main].exp = NEEDED - 1 end
    -- as the binding: no argument reads the limit; a limit under its own level is the level it plays at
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

-- Use the fixture's default comforts even if PLAY wrote a local notice setting.
package.preload['modules/custom/lua/perks_config'] = function()
    return { preset = 'comforts', notice = false }
end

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

xi = { effect = { DEDICATION = 249, SIGNET = 253, SANCTION = 256 }, mod = { EXP_BONUS = 382 }, keyItem = { RHAPSODY_IN_WHITE = 2884 },
    recruits = { STATE_PATH = STATE }, squad = { MAX_SLOTS = 18, alliancesOn = function() return true end }, settings = { map = { EXP_RATE = 1 } }, objType = { TRUST = 4 }, skill = { HANDBELL = 3 } }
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

-- ------------------------------------------------------------ 1. control and perks (xi.v2.member)
local mateId, ownerId = M.cardOf(body)
check(mateId == 7 and ownerId == 21, 'a squad mate\'s body: its card (7) and owner (21)')
check(M.cardOf(stranger) == nil, 'a bot of nobody\'s: no card')
check(M.settingsId(body, owner) == 7, 'a body reads its card\'s settings (the card\'s id)')
check(M.settingsId(stranger, owner) == 16000030, 'another bot: its character id, as before')
local other = newOwner(22, 'Other')
check(M.settingsId(body, other) ~= 7, 'in another player\'s party: not the card (its settings are its owner\'s)')
check(M.control(body, 'gear') == 'owner' and M.control(body, 'away') == 'owner', 'a squad mate: its owner decides gear and where it is')
check(M.control(stranger, 'gear') == 'self' and M.control(stranger, 'away') == 'self', 'an invited bot decides for itself')
owner.vars['SQUAD_AUTOG_7'] = 1
check(M.control(body, 'gear') == 'self' and M.control(body, 'away') == 'owner', 'autonomy is a setting per squad mate (SQUAD_AUTOG_<id>)')
owner.vars['SQUAD_AUTOG_7'] = nil
for name in pairs(M.PERKS) do
    check(M.perk(body, name) == true and M.perk(stranger, name) == false, 'perk ' .. name .. ': on for a squad mate, off for an invited bot')
end
local nLogs = #logs
check(M.perk(body, 'flying') == false and M.control(body, 'pets') == 'self', 'a name not on a list: off / itself')
check(#logs == nLogs + 2 and M.perk(body, 'flying') == false and #logs == nLogs + 2, 'a name not on a list is told once in the log')
local count = 0
for _ in pairs(M.PERKS) do count = count + 1 end
check(count == 13 and M.PERKS.callBack == nil, 'the perk list is the design\'s 3.3 table (13 rows, without "takes no place in a battlefield": the owner, 2026-12-12, and without "Call back after a fall": the owner, 2026-12-20) and "Monsters don\'t notice it" (2026-12-11), the Curse in Beadeaux (2026-12-14)')

-- ------------------------------------------------------------ 2. settings: read from the card, leftovers go home once
owner.vars['SQUAD_RANGE_7'] = 2
owner.vars['SQUAD_RANGE_16000020'] = 5  -- (an older server's copy: the card wins)
owner.vars['SQUAD_POS_16000020'] = 3    -- (only on the character: moved to the card)
owner.vars['SQUAD_FOODU_4512'] = 1      -- (not a mate's)
local n = K.settingsHome(owner, 16000020, 7)
check(owner.vars['SQUAD_RANGE_7'] == 2 and owner.vars['SQUAD_POS_7'] == 3, 'leftovers: the card keeps its own, gets what it lacked')
check(owner.vars['SQUAD_RANGE_16000020'] == nil and owner.vars['SQUAD_POS_16000020'] == nil, 'nothing stays under the character id')
check(owner.vars['SQUAD_FOODU_4512'] == 1 and n == 3, 'other squad variables are left alone (' .. tostring(n) .. ' written)')
check(K.settingsHome(owner, 16000020, 7) == 0, 'a second time: nothing to do')
check(K.syncVars ~= nil, '(K.syncVars stays for an older caller, but the pass no longer calls it)')
local kitSrc = io.open(SERVER .. '/modules/custom/lua/squad_recruit_kit.lua'):read('*a')
local passBody = kitSrc:match('K%.pass = function.-\nend\n') or ''
check(passBody ~= '' and not passBody:find('syncVars', 1, true), 'the kit\'s pass copies no settings any more')

-- ------------------------------------------------------------ 3. exp into the record
local grants = {}
xi.squad.grantExp = function(master, mate, squadId, gain)
    grants[#grants + 1] = gain
    AddSquadExp(squadId, mate:getMainJob(), gain, math.min(75, master:getLevelCap()))
end
local calc = bodyModule.overrides['xi.experiencePoints.calculate']
check(type(calc) == 'function', 'v2/body.lua overrides xi.experiencePoints.calculate')
super = function(_, _, _) return { exp = 300, chainActive = true, chainWindow = 40 } end
local mob = { getLocalVar = function() return 0 end }
rowWrites = 0
local result = calc(body, mob, {})
check(result.exp == 0 and result.chainWindow == 40, 'the body gets 0 for the kill; the chain goes on')
check(grants[1] == 300 and jobs[7][5].exp == 550 and jobs[7][5].level == 30, 'the share is paid into the record (250 + 300)')
check(body.jobs[5].exp == 0, 'the character\'s exp is not touched')
result = calc(stranger, mob, {})
check(result.exp == 300 and #grants == 1, 'an invited bot keeps its share, by the game\'s rules')
xi.hardcore = { rateFor = function() return 2 end }
calc(body, { getLocalVar = function(_, k) return k == 'EXP_SHARE_PCT' and 50 or 0 end }, {})
check(grants[2] == 300 and jobs[7][5].exp == 850, 'the owner\'s rate (x2) and a module\'s cut (50%) as for a Classic mate')
xi.hardcore = nil
-- (2026-12-18, Discord Tetsu: level-up HP/MP) a level only its main job gained is put on while it fights, and fills
-- its HP and MP; another job's level (or new jobs) still waits for the end of the fight
body.hp, body.mp, body.maxHp, body.maxMp = 100, 20, 400, 150
body.getMaxHP = function() return body.maxHp end
body.getMaxMP = function() return body.maxMp end
body.setHP = function(_, v) body.hp = v end
body.setMP = function(_, v) body.mp = v end
body.engaged = true
calc(body, mob, {})
check(jobs[7][5].level == 31 and jobs[7][5].exp == 150 and body.jobs[5].level == 31 and body.main == 5,
    'a level in the record; the body takes it at once, mid-fight (31)')
check(body.hp == 400 and body.mp == 150, 'the level up fills its HP and MP')
body.engaged = false
check(R.rebuild(body) == false, 'built already: nothing to do')
owner:setCharVar('SQUAD_LOOK_7', 1)
check(not R.rebuild(body) and body:getLocalVar('SQUAD_CARD_MODEL') == 6 * 256 + 3,
    'a chosen look reaches an existing body even when jobs and levels are unchanged')
mates[7].race, mates[7].face = 8, 15
R.rebuild(body)
check(body:getLocalVar('SQUAD_CARD_MODEL') == 8 * 256 + 15, 'the current card wins over its original appearance')
mates[7].face = 16
R.rebuild(body)
check(body:getLocalVar('SQUAD_CARD_MODEL') == 0, 'a bad face cannot replace the character model')
mates[7].race, mates[7].face = 6, 3
owner:setCharVar('SQUAD_LOOK_7', 0)
R.rebuild(body)
check(body:getLocalVar('SQUAD_CARD_MODEL') == 0, 'a card without a chosen look keeps the original character')
do
    -- An existing V2 character can predate the roll or the one-time race choice.
    local race, face = 7, 14
    xi.hardcore = { randomSquadLook = function(player, mate)
        assert(player == owner and mate.id == 7)
        return race, face
    end }
    check(not R.rebuild(body) and body:getLocalVar('SQUAD_CARD_MODEL') == 7 * 256 + 14,
        'a rolled look reaches an existing body without a manual look flag')
    race, face = 8, 0
    R.rebuild(body)
    check(body:getLocalVar('SQUAD_CARD_MODEL') == 8 * 256, 'a later race pick keeps face zero')
    check(mates[7].race == 6 and mates[7].face == 3 and owner:getCharVar('SQUAD_LOOK_7') == 0,
        'a display refresh never edits the card or spends the manual pick')
    face = 16
    R.rebuild(body)
    check(body:getLocalVar('SQUAD_CARD_MODEL') == 0, 'an invalid roll clears the previous model')
    owner:setCharVar('SQUAD_LOOK_7', 1)
    R.rebuild(body)
    check(body:getLocalVar('SQUAD_CARD_MODEL') == 6 * 256 + 3, 'an invalid roll falls back to a confirmed look')
    race, face = 5, 0
    R.rebuild(body)
    check(body:getLocalVar('SQUAD_CARD_MODEL') == 5 * 256, 'a valid roll takes priority over a confirmed look')
    race, face = 5.5, 4
    R.rebuild(body)
    check(body:getLocalVar('SQUAD_CARD_MODEL') == 6 * 256 + 3, 'a fractional race cannot suppress the confirmed look')
    race, face = nil, nil
    R.rebuild(body)
    check(body:getLocalVar('SQUAD_CARD_MODEL') == 6 * 256 + 3, 'a normal confirmed look still applies without a roll')
    xi.hardcore.randomSquadLook = function() error('unavailable') end
    R.rebuild(body)
    check(body:getLocalVar('SQUAD_CARD_MODEL') == 6 * 256 + 3 and owner:getCharVar('SQUAD_LOOK_7') == 1 and
        mates[7].race == 6 and mates[7].face == 3, 'a failed roll lookup leaves the confirmed choice intact')
    owner:setCharVar('SQUAD_LOOK_7', 0)
    R.rebuild(body)
    check(body:getLocalVar('SQUAD_CARD_MODEL') == 0, 'a failed roll lookup keeps an unconfirmed body unchanged')
    xi.hardcore = nil
end
body.hp = 50
jobs[7][3] = { level = 16, exp = 0 }
jobs[7][5] = { level = 32, exp = 0 }
body.engaged = true
check(R.rebuild(body) == false and body.jobs[5].level == 31, 'another job\'s level changed too: waits while it fights')
body.engaged = false
check(R.rebuild(body) == true and body.jobs[5].level == 32 and body.jobs[3].level == 16 and body.main == 5 and body.hp == 400,
    'after the fight: built from the record, and filled')
jobs[7][3] = { level = 15, exp = 0 }
jobs[7][5] = { level = 31, exp = 150 }
body.hp = 50
R.rebuild(body)
check(body.jobs[5].level == 31 and body.jobs[3].level == 15 and body.hp == 50, 'a level down (the row) is no level up: no refill')
-- (Discord bug report) a body that levels under Level Sync stays at the synced level: setLevel alone put it at its new
-- level, above the sync, and the party's exp stopped until the sync was set again
body:levelRestriction(25)
check(body:getMainLvl() == 25, 'synced: it plays at 25')
jobs[7][5] = { level = 32, exp = 0 }
check(R.rebuild(body) == true and body.jobs[5].level == 32 and body:getMainLvl() == 25,
    'a level in the record while synced: its own level is 32, it still plays at 25')
check(R.rebuild(body) == false, 'synced and built: nothing more to do at the next pass')
body:levelRestriction(0)
check(body:getMainLvl() == 32, 'the sync ends: it plays at its own level (32)')
jobs[7][5] = { level = 31, exp = 150 }
R.rebuild(body)
body.jobs[5].level = 75
do -- (2026-12-13, Discord blitz) the chain: the game's own script, and the game's part of it (charutils) as a stand-in
    local old, was = super, { level = body.jobs[5].level, n = #grants, row = jobs[7][5] }
    body.jobs[5].level = 31
    local seen = {}
    local MULT, WINDOW = { 1.0, 1.2, 1.25, 1.3, 1.4, 1.5 }, { 350, 280, 210, 140, 70 }
    super = function(_, _, d)
        seen[#seen + 1] = d.chainActive and d.chainNumber or 0
        if d.weak then return { exp = 50, chainActive = false, chainWindow = 0 } end
        if not d.chainActive then return { exp = 100, chainActive = false, chainWindow = 350 } end
        return { exp = math.floor(100 * MULT[math.min(d.chainNumber + 1, 6)]), chainActive = true,
            chainWindow = WINDOW[math.min(d.chainNumber + 1, 5)] }
    end
    local game = {}
    local function kill(who, late, weak)
        local id = who:getID()
        local g = game[id] or { number = 0, active = false }
        game[id] = g
        local data = { chainNumber = g.number, chainActive = g.active and not late, weak = weak }
        local before = #grants
        local r = calc(who, mob, data)
        if r.chainWindow > 0 then
            g.active = true
            if not r.chainActive then g.number = 1 end
        end
        if r.exp > 0 and r.chainActive then g.number = g.number + 1 end
        return grants[before + 1] or r.exp, r.chainWindow, data
    end
    local got, windows = {}, {}
    for i = 1, 7 do got[i], windows[i] = kill(body) end
    check(table.concat(got, ' ') == '100 120 125 130 140 150 150', 'the body goes up the chain: ' .. table.concat(got, ' '))
    check(table.concat(windows, ' ') == '350 280 210 140 70 70 70', 'with the time limits of each step: ' .. table.concat(windows, ' '))
    local weak = kill(body, false, true)
    check(weak == 50 and kill(body) == 150, 'an easy monster in between does not break it')
    check(kill(body, true) == 100 and kill(body) == 120 and kill(body) == 125, 'too late: a new chain from the start')
    local _, _, sent = kill(body)
    check(sent.chainNumber == 1, 'the game\'s own data is not changed')
    got = {}
    for i = 1, 4 do got[i] = kill(stranger) end
    check(table.concat(got, ' ') == '100 120 125 130', 'an invited bot: by the game\'s count, as before')
    check(bodyModule ~= nil and #seen > 0, '(the calculation ran)')
    super = old
    while #grants > was.n do table.remove(grants) end
    jobs[7][5], body.jobs[5].level = { level = 31, exp = 150 }, was.level
end
local atTop = calc(body, mob, {})
check(atTop.exp == 300 and #grants == 3, 'at the top (the cap): the game\'s rules, for its own limit points')
-- A limit break stops levels below 75, but the squad row still fills to 1 TNL on kills and pages.
do
    local ownCap, level, row, n = owner.getLevelCap, body.jobs[5].level, jobs[7][5], #grants
    local bodyPaid = 0
    local addExp = body.addExp
    body.addExp = function(_, gain) bodyPaid = bodyPaid + gain end
    for _, cap in ipairs({ 50, 55, 60, 65, 70 }) do
        owner.getLevelCap = function() return cap end
        body.jobs[5].level, jobs[7][5] = cap, { level = cap, exp = 0 }
        local paid = calc(body, mob, {})
        check(paid.exp == 0 and jobs[7][5].exp == 300, string.format('kill fills the squad row at level %d', cap))
        B.page(owner, body, 7, 400)
        check(jobs[7][5].exp == 700 and bodyPaid == 0, string.format('page also fills the row only at %d', cap))
        calc(body, mob, {})
        local full = calc(body, mob, {})
        check(full.exp == 0 and jobs[7][5].level == cap and jobs[7][5].exp == NEEDED - 1,
            string.format('kills stop at 1 TNL without levelling or paying the body at %d', cap))
    end

    owner.getLevelCap = function() return 75 end
    calc(body, mob, {})
    check(jobs[7][5].level == 71 and jobs[7][5].exp == 299, 'after G5 the next kill uses the banked exp once')
    while #grants > n do table.remove(grants) end
    owner.getLevelCap, body.jobs[5].level, jobs[7][5], body.addExp = ownCap, level, row, addExp
end

-- (2026-12-18, Discord Albe, tealeah) a mate of 75 with an owner of 49: "Level: never above yours" has it play at 49,
-- under the owner's level cap (50). Its own job is at the top, so the kill is the game's: its limit points
do
    local ownCap, level, row, n = owner.getLevelCap, body.jobs[5].level, jobs[7][5], #grants
    owner.getLevelCap = function() return 50 end
    body.jobs[5].level, jobs[7][5] = 75, { level = 75, exp = 0 }
    body:levelRestriction(49)
    check(body:getMainLvl() == 49 and body:getJobLevel(5) == 75, '(a mate of 75 playing at 49)')
    local synced = calc(body, mob, {})
    check(synced.exp == 300 and #grants == n and jobs[7][5].exp == 0,
        'a mate of 75 playing at its owner\'s level keeps its share, for its limit points: nothing goes into a full record')
    body.jobs[5].level, jobs[7][5] = 40, { level = 40, exp = 0 }
    body:levelRestriction(30)
    owner.getLevelCap = function() return 75 end
    local growing = calc(body, mob, {})
    check(growing.exp == 0 and #grants == n + 1, 'a mate of 40 playing at 30 still pays its share into its record')
    while #grants > n do table.remove(grants) end
    body:levelRestriction(0)
    owner.getLevelCap, body.jobs[5].level, jobs[7][5] = ownCap, level, row
end
body.jobs[5].level = 31

-- ------------------------------------------------------------ 3b. the owner's exp bonuses (Discord Zathura, 2026-12-12)
do
    local keep = { super = super, owner = {}, body = {}, row = jobs[7][5], level = body.jobs[5].level }
    for k, v in pairs(owner) do keep.owner[k] = v end
    for k, v in pairs(body) do keep.body[k] = v end
    local cap, removed = 150, 0 -- (the owner's ring: +50%, 150 exp left in it)
    local ring = { getPower = function() return 50 end, getSubPower = function() return cap end, setSubPower = function(_, n) cap = n end }
    local has = { ring = true, signet = false, rhapsody = false, gear = 0, bodyGear = 0 }
    owner.getZoneID = function() return 100 end
    owner.getStatusEffect = function(_, id) return id == 249 and has.ring and ring or nil end
    owner.delStatusEffect = function() removed = removed + 1; has.ring = false; return true end
    owner.hasStatusEffect = function(_, id) return id == 253 and has.signet end
    owner.hasKeyItem = function(_, id) return id == 2884 and has.rhapsody end
    owner.getMod = function() return has.gear end
    body.getStatusEffect = function() return nil end
    body.hasStatusEffect = function() return false end
    body.hasKeyItem = function() return false end
    body.getMod = function() return has.bodyGear end
    -- the game's own calculation, its bonus part (scripts/globals/experience_points.lua)
    super = function(who, _, _)
        local exp, bonus = 300, 0
        local d = who:getStatusEffect(xi.effect.DEDICATION)
        if d then
            bonus = math.min(math.floor(exp * d:getPower() / 100), d:getSubPower())
            d:setSubPower(d:getSubPower() - bonus)
            if d:getSubPower() <= 0 then who:delStatusEffect(xi.effect.DEDICATION) end
        end
        local pct = who:getMod(xi.mod.EXP_BONUS) + (who:hasKeyItem(2884) and 30 or 0) + (who:hasStatusEffect(xi.effect.SIGNET) and 10 or 0)
        return { exp = exp + bonus + math.floor(exp * pct / 100) }
    end
    local here = { getLocalVar = function() return 0 end, getID = function() return 555 end, getZoneID = function() return 100 end }
    local function paid(mob2)
        jobs[7][5] = { level = 30, exp = 0 }
        body.jobs[5].level = 30
        grants = {}
        calc(body, mob2 or here, {})
        return grants[#grants]
    end
    check(paid() == 450 and cap == 150 and removed == 0, 'the owner\'s ring counts for the body (+50%), and nothing is taken from the ring: ' .. tostring(paid()))
    has.signet, has.rhapsody, has.gear = true, true, 10
    check(paid() == 600, 'Signet, a Rhapsody and exp gear of the owner as well: ' .. tostring(paid()))
    has.bodyGear = 25
    check(paid() == 645, 'its own gear is better: that one counts, not both: ' .. tostring(paid()))
    has.signet, has.rhapsody, has.gear, has.bodyGear = false, false, 0, 0
    -- the kill that ends the ring: the owner's own share is worked out first and takes the last of it
    local mine = calc(owner, here, {})
    check(mine.exp == 450 and has.ring == false and removed == 1, 'the owner\'s own share uses the ring up')
    check(paid() == 450, 'the body still has it on that kill')
    here.getID = function() return 556 end
    check(paid() == 300, 'the next kill: no ring, no bonus')
    -- (2026-12-13, Discord Leith Valkyrian) only 10 left in it: the body gets no more from it than its owner
    has.ring, cap = true, 10
    here.getID = function() return 557 end
    check(paid() == 310 and cap == 10, 'the body worked out first: the 10 that are left: ' .. tostring(paid()))
    mine = calc(owner, here, {})
    check(mine.exp == 310 and has.ring == false, 'the owner gets 10 as well')
    check(paid() == 310, 'the body worked out after its owner: the same 10: ' .. tostring(paid()))
    has.ring = true
    here.getZoneID = function() return 101 end
    owner.getZoneID = function() return 102 end
    check(paid() == 300, 'the owner in another area: its own bonuses only')
    super = keep.super
    for k in pairs(owner) do if keep.owner[k] == nil then owner[k] = nil end end
    for k, v in pairs(keep.owner) do owner[k] = v end
    for k in pairs(body) do if keep.body[k] == nil then body[k] = nil end end
    for k, v in pairs(keep.body) do body[k] = v end
    jobs[7][5], body.jobs[5].level = keep.row, keep.level
    check(calc(body, mob, {}).exp == 0, 'a stand-in without those answers: the share is paid as before')
    jobs[7][5] = { level = 31, exp = 150 }
end

-- ------------------------------------------------------------ 4. a fall: charged to the record, never a level; a Raise gives back
BotJobExp = function(id, job) return id == 16000020 and body.jobs[job].exp or -1 end
jobs[7][5] = { level = 31, exp = 150 }
body.jobs[5].exp = 150
local r = {}
-- the game takes 200 at the fall: the character goes down to 30 (exp 950); the record pays 150 and keeps its level
body.dead = true
body.vars.expLost = 200
body.jobs[5] = { level = 30, exp = 950 }
r.fell = { zone = 100, x = 0, z = 0 }
R.chargeFall(body, e, r)
check(jobs[7][5].level == 31 and jobs[7][5].exp == 0, 'the fall costs the record its exp (150), never a level')
check(R.rebuild(body) == false and body.jobs[5].level == 30, 'not built while it lies fallen')
-- a Raise gives back 100 of the 200 on the character (950 -> 1050: level 31, exp 50)
body.dead = false
body.vars.expLost = 0
body.jobs[5] = { level = 31, exp = 50 }
R.returnFall(body, e, r.fell.charge)
check(jobs[7][5].level == 31 and jobs[7][5].exp == 100, 'the Raise gives the record back what came back (100), at most what was taken')
body.jobs[5] = { level = 30, exp = 0 }
check(R.rebuild(body) == true and body.jobs[5].level == 31, 'up again: the body is the record\'s level again')

-- ------------------------------------------------------------ 5. perks in memory, never written
dbWrites.levelCap, dbWrites.skill = 0, 0
serverVars[R.SKILLS_VAR] = 1
owner.getLevelCap = function() return 75 end
R.sync(body, owner, e)
R.maxSkills(body)
check(memCap[16000020] == 75 and dbWrites.levelCap == 0, 'the owner\'s level cap is laid over in memory, not written')
check(memSkill['16000020:1'] == 31 * 3 * 10 and dbWrites.skill == 0, 'max skills in memory, not written')
-- (2026-12-13, Discord blitz) the weapon skill list is built again after a raise, once, and not when nothing was raised
local rebuilt, skillsThen = 0, nil
body.recalculateSkillsTable = function() rebuilt = rebuilt + 1; skillsThen = memSkill['16000020:3'] end
memSkill = {}
R.maxSkills(body)
check(rebuilt == 1 and skillsThen == 31 * 3 * 10, 'skills raised: the weapon skills are built again once, after the last raise')
check(body:getLocalVar('SQUAD_WSP_REV') == 1, 'and its Gambits read the new list at once')
local ownSkill = body.getCharSkillLevel
body.getCharSkillLevel = function() return 31 * 3 * 10 end
R.maxSkills(body)
check(rebuilt == 1, 'skills at their caps already: nothing built again')
body.getCharSkillLevel = ownSkill

-- (2026-12-13, Discord Altair) what it steals goes to its owner: "Gil and drops" on, one party, one area
-- (alliances, 2026-12-13) "one party" is asked as the owner's alliance: outside one, getAlliance is the party
do
    local perk, seen, zone, members = M.perk, GetPlayerByID, owner.getZoneID, owner.getAlliance
    local on, together = true, true
    M.perk = function(_, name) return name ~= 'noShare' or on end
    GetPlayerByID = function(id) return id == owner:getID() and owner or nil end
    owner.getZoneID = function() return 100 end
    owner.getAlliance = function() return together and { owner, body } or { owner } end
    check(R.lootOwner(body) == owner, 'stolen: to the owner')
    on = false
    check(R.lootOwner(body) == nil, 'stolen, "Gil and drops" off: its own')
    on, together = true, false
    check(R.lootOwner(body) == nil, 'stolen, not in the owner\'s party: its own')
    together = true
    owner.getZoneID = function() return 101 end
    check(R.lootOwner(body) == nil, 'stolen, the owner in another area: its own')
    owner.getZoneID = function() return 100 end
    check(R.lootOwner({ getID = function() return 16000030 end }) == nil, 'stolen by a bot that is nobody\'s: its own')
    GetPlayerByID = function() return nil end
    check(R.lootOwner(body) == nil, 'stolen, the owner offline: its own')
    M.perk, GetPlayerByID, owner.getZoneID, owner.getAlliance = perk, seen, zone, members
end
V2BodyEngine = nil
R.sync(body, owner, e)
R.maxSkills(body)
check(dbWrites.levelCap == 1 and dbWrites.skill > 0, 'an older map server (no v2_body.cpp): written, as before')
V2BodyEngine = function() return 1 end
serverVars[R.SKILLS_VAR] = nil

-- 6. Twenty V2 calls preserve the saved record. Include old XP and exercise a stale addon on every call.
local function total(level, exp) return level * NEEDED + exp end
local ledger = total(jobs[7][5].level, jobs[7][5].exp)
owner.vars['SQUAD_RS_7_5'] = 4
owner.vars['SQUAD_POS_7'] = 3
local settingsBefore = {}
for k, v in pairs(owner.vars) do settingsBefore[k] = v end
owner.vars[R.BODY_VAR] = 1
settingsBefore[R.BODY_VAR] = 1
e.out = 0
for round = 1, 20 do
    local want = (round % 2 == 1) and 'classic' or 'new'
    check(not R.setBodyMode(owner, want) and R.newBodies(owner), 'legacy command cannot change V2 in round ' .. round)
    if round % 6 == 1 then
        AddSquadExp(7, 5, 400, 75)
        ledger = ledger + 400
    end
    e.out = 1
    body.jobs[5] = { level = 20, exp = 0 } -- (whatever the character held: the row decides)
    R.rebuild(body)
    check(body.jobs[5].level == jobs[7][5].level, 'round ' .. round .. ': the body is built at the record\'s level')
    calc(body, mob, {})
    ledger = ledger + 300
    if round % 4 == 0 then -- a fall, then a Raise that gives back half
        local j = jobs[7][5]
        local lost = math.min(120, j.exp)
        body.dead, body.vars.expLost = true, 120
        body.jobs[5] = { level = j.level, exp = 500 }
        local rr = { fell = { zone = 100, x = 0, z = 0 } }
        R.chargeFall(body, e, rr)
        body.dead, body.vars.expLost = false, 0
        body.jobs[5] = { level = j.level, exp = 560 }
        R.returnFall(body, e, rr.fell.charge)
        ledger = ledger - lost + math.min(60, lost)
    end
    e.out = 0
end
check(total(jobs[7][5].level, jobs[7][5].exp) == ledger, 'the record is the ledger after twenty V2 calls: ' ..
    total(jobs[7][5].level, jobs[7][5].exp) .. ' = ' .. ledger)
check(jobs[7][3].level == 15 and jobs[7][3].exp == 0, 'the support job\'s row is untouched')
local same = true
for k, v in pairs(settingsBefore) do if owner.vars[k] ~= v then same = false end end
for k in pairs(owner.vars) do if k ~= R.BODY_VAR and settingsBefore[k] == nil then same = false end end
check(same, 'every setting is as it was')
local underBody = false
for k in pairs(owner.vars) do if k:find('16000020', 1, true) then underBody = true end end
check(not underBody, 'nothing was copied under the character id')
check(dbWrites.levelCap == 1, 'no level cap written during the rounds (the one write was the older-server case)')

-- Exercise the appearance handoff for 5 + 6 + 6 characters. The controller
-- has only the first five in its party. Other members are in the alliance.
do
    local controller = newOwner(31, 'Tester')
    local parties, alliance, sent = { { controller }, {}, {} }, { controller }, {}
    local state = R.loadState()
    local party = load('modules/custom/lua/bots_party.lua')
    function controller:getParty()
        return parties[1]
    end
    function controller:getAlliance()
        return alliance
    end
    for slot = 1, 17 do
        local card, id = 200 + slot, 16000200 + slot
        local group = math.floor(slot / 6) + 1
        local mate = newBody(id, 'Ally', 1, 0, { [1] = 30 })
        function mate:getParty()
            return parties[group]
        end
        parties[group][#parties[group] + 1] = mate
        alliance[#alliance + 1] = mate
        mates[card] = { charid = 31, slot = slot, name = 'Ally', mjob = 1, sjob = 0, race = 1, face = 0 }
        jobs[card] = { [1] = { level = 30, exp = 0 } }
        state[id] = { owner = 31, mate = card, out = 1, built = 1, off = 0 }
    end
    xi.hardcore = { randomSquadLook = function(player, card)
        assert(player == controller)
        return 2 + card.slot % 7, card.slot % 16
    end }
    xi.squad.lookOf = function(player, member, card)
        assert(player == controller and card == member:getID() - 16000000)
        return card % 2 == 0 and { [5] = 12345 } or {}
    end
    SquadBodyLook = function(member, looks)
        sent[member:getID()] = { model = member:getLocalVar('SQUAD_CARD_MODEL'), looks = looks }
    end
    for _, mode in ipairs({ 'rolled', 'manual' }) do
        if mode == 'manual' then
            xi.hardcore = nil
        end
        sent = {}
        for slot = 1, 17 do
            local member, card = alliance[slot + 1], 200 + slot
            if mode == 'manual' then
                controller:setCharVar('SQUAD_LOOK_' .. card, 1)
                mates[card].race, mates[card].face = 2 + slot % 7, slot % 16
                member:setLocalVar('SQUAD_CARD_MODEL', 0)
            end
            R.rebuild(member)
            party.setLook(member, {})
            local call = sent[member:getID()]
            check(call and call.model == (2 + slot % 7) * 256 + slot % 16 and call.looks and
                call.looks[5] == (slot % 2 == 0 and 12345 or nil), mode .. ' appearance for alliance slot ' .. slot)
        end
    end
end

for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end
io.write(string.format('test_v2_body: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
