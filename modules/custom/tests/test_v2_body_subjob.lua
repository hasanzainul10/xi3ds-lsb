-- (2026-12-14) A New squadmate's support job has its level from the moment its body is built: a PLD75/WAR came out
-- "75/0" without Provoke until it logged in again. The body below follows the map server's bindings
-- (lua_base_entity.cpp): changeJob, setLevel and levelRestriction set the support level by the game's rule
-- (battle_entity.cpp SetSLevel, map.SUBJOB_RATIO 1: half the main level, never above the support job's own level),
-- changesJob sets the support job only. Abilities are built from the levels of the moment, as charutils
-- BuildingCharAbilityTable does. The real squad_recruits.lua, v2/member.lua and v2/body.lua are loaded.
--   luajit test_v2_body_subjob.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_body_subjob.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end

local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_v2_body_subjob_state.lua'
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end

local NEEDED = 1000
local WAR, RDM, THF, PLD = 1, 5, 6, 7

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
function SetSquadJob(id, job, level, exp)
    jobs[id] = jobs[id] or {}
    jobs[id][job] = { level = level, exp = exp }
end
function GetSquadExpNeeded() return NEEDED end

GetServerVariable = function() return 0 end
BotIsBot = function() return true end
BotList = function() return {} end
BotJoinParty = function() return true end
BotLogin = function() return true end
BotLogout = function() return true end
V2BodyEngine = function() return 1 end
V2BodyLevelCap = function() return true end
V2BodySkill = function() return true end

local players = {}
local owner = {
    vars = {},
    getID = function() return 21 end,
    getName = function() return 'Wildthing' end,
    getLevelCap = function() return 75 end,
    getPartyWithTrusts = function() return {} end,
    printToPlayer = function() end,
    getLocalVar = function() return 0 end,
    setLocalVar = function() end,
}
owner.getCharVar = function(_, k) return owner.vars[k] or 0 end
owner.setCharVar = function(_, k, v) owner.vars[k] = (v ~= 0) and v or nil end
owner.getCharVarsWithPrefix = function() return {} end
players[21] = owner
GetPlayerByID = function(id) return players[id] end

-- a bot body as the map server keeps it: each job's own level, the played main and support levels, its abilities
local function newBody(id, name)
    local b = { jobs = { [WAR] = 1 }, exp = {}, vars = {}, main = WAR, sub = 0, mlvl = 1, slvl = 0, restrict = 0, abilities = {} }
    -- battle_entity.cpp SetSLevel, ratio 1
    local function setSLevel(raw)
        local half = math.floor(b.mlvl / 2)
        if raw > half then
            b.slvl = (b.mlvl == 1) and 1 or half
        else
            b.slvl = raw
        end
    end
    -- charutils BuildingCharAbilityTable: Provoke is WAR's at level 5, as main or support job
    local function buildAbilities()
        b.abilities = {}
        if (b.main == WAR and b.mlvl >= 5) or (b.sub == WAR and b.slvl >= 5) then
            b.abilities.provoke = true
        end
    end
    b.getID = function() return id end
    b.getName = function() return name end
    b.getPacketName = function() return name end
    b.getObjType = function() return 1 end
    b.getMainJob = function() return b.main end
    b.getSubJob = function() return b.sub end
    b.getMainLvl = function() return b.mlvl end
    b.getSubLvl = function() return b.slvl end
    b.getJobLevel = function(_, job) return b.jobs[job] or 0 end
    -- (unlockJob: job 0 is the support job bit, and the binding then gives WAR level 1)
    b.unlockJob = function(_, job)
        local j = (job == 0) and WAR or job
        if (b.jobs[j] or 0) == 0 then
            b.jobs[j] = 1
        end
    end
    function b:getPet()
        return self.pet
    end

    function b:despawnPet()
        self.releasedBy = self.main
        self.pet = nil
    end

    b.changeJob = function(_, job)
        b.main = job
        if (b.jobs[job] or 0) > 0 then
            b.mlvl = b.jobs[job]
            setSLevel(b.jobs[b.sub] or 0)
        end
        b.updateHealth() -- (changeJob does, and fills them)
        b.hp, b.mp = b.maxHp, b.maxMp
        buildAbilities()
    end
    b.changesJob = function(_, job)
        b.sub = job -- (no SetSLevel: CLuaBaseEntity::changesJob)
        buildAbilities()
    end
    -- charutils CalculateStats gives health.maxhp; GetMaxHP is health.modhp, which UpdateHealth alone sets (battle_entity.cpp)
    b.updateHealth = function()
        b.maxHp, b.maxMp = b.mlvl * 15, b.mlvl * 5
        b.hp, b.mp = math.min(b.hp or 0, b.maxHp), math.min(b.mp or 0, b.maxMp)
    end
    b.getMaxHP = function() return b.maxHp end
    b.getMaxMP = function() return b.maxMp end
    b.setHP = function(_, n) b.hp = math.min(n, b.maxHp) end
    b.setMP = function(_, n) b.mp = math.min(n, b.maxMp) end
    b.setLevel = function(_, level)
        b.mlvl = level
        b.jobs[b.main] = level
        setSLevel(b.jobs[b.sub] or 0)
        b.exp[b.main] = NEEDED - 1
        b.updateHealth() -- (setLevel does, levelRestriction does not)
        b.hp, b.mp = b.maxHp, b.maxMp
        buildAbilities()
    end
    b.levelRestriction = function(_, n)
        if n == nil then
            return b.restrict
        end
        b.restrict = n
        local own = b.jobs[b.main] or 0
        local level = (n ~= 0 and n < own) and n or own
        if level ~= b.mlvl then
            b.mlvl = level
            setSLevel(b.jobs[b.sub] or 0)
            buildAbilities()
        end
        return n
    end
    b.delExp = function(_, n) b.exp[b.main] = math.max(0, (b.exp[b.main] or 0) - n) end
    b.getCharVar = function(_, k) return b.vars[k] or 0 end
    b.setCharVar = function(_, k, v) b.vars[k] = (v ~= 0) and v or nil end
    b.getLocalVar = function() return 0 end
    b.setLocalVar = function() end
    b.isEngaged = function() return false end
    b.isDead = function() return false end
    b.isAlive = function() return true end
    b.getZoneID = function() return 100 end
    b.getPos = function() return { x = 0, y = 0, z = 0 } end
    b.hasSpell = function() return true end
    b.getLevelCap = function() return 75 end
    b.setLevelCap = function() end
    b.setSkillLevel = function() end
    b.getCharSkillLevel = function() return 0 end
    b.getMaxSkillLevel = function(_, level) return level * 3 end
    b.hasLearnedWeaponskill = function() return true end
    return b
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
    recruits = { STATE_PATH = STATE }, squad = { MAX_SLOTS = 18 }, settings = { map = { EXP_RATE = 1 } }, objType = { TRUST = 4 }, skill = { HANDBELL = 3 } }
local function load(rel)
    local chunk = assert(loadfile(SERVER .. '/' .. rel))
    return chunk()
end
load('modules/custom/lua/squad_recruits.lua')
load('modules/custom/lua/squad_recruit_kit.lua')
package.path = SERVER .. '/?.lua;' .. package.path
load('modules/custom/v2/body.lua')
local R = xi.recruits
-- (2026-12-19) a job change waits for a town (jobsWait); the checks below stand in one
R.inTown = function() return true end
check(type(R.applyJobs) == 'function' and type(R.rebuild) == 'function', 'squad_recruits.lua gives R.applyJobs and R.rebuild')

-- a squad mate PLD75 / WAR (WAR 40 of its own), and the bot body it gets: a fresh WAR1 with no support job
mates[7] = { charid = 21, slot = 2, name = 'Zelda', race = 6, face = 3, mjob = PLD, sjob = WAR }
jobs[7] = { [PLD] = { level = 75, exp = 0 }, [WAR] = { level = 40, exp = 0 }, [RDM] = { level = 30, exp = 0 } }
local body = newBody(16000020, 'Zelda')
local st = R.loadState()
local e = { owner = 21, at = 1, out = 1, name = 'Zelda', mj = PLD, ml = 75, sj = WAR, sl = 37, ws = {}, mate = 7, built = 1, off = 0,
    snap = '', rec = 1, mn = 'Zelda', lk = 6 * 256 + 3 }
st[16000020] = e

-- 1. the build
R.applyJobs(body, GetSquad(21)[1], true)
check(body.main == PLD and body.mlvl == 75 and body.sub == WAR,
    string.format('built: PLD75 with WAR (%d/%d/%d)', body.main, body.mlvl, body.sub))
check(body.slvl == 37, string.format('built: its support job is level 37 at once, not at its next log in (%d)', body.slvl))
check(body.abilities.provoke == true, 'built: Provoke is there at once')

-- 2. !squad sub: RDM (30 of its own, under half of 75), then a job the row has no level in, then none
mates[7].sjob = RDM
check(R.rebuild(body) == true and body.sub == RDM and body.slvl == 30,
    string.format('!squad sub RDM: RDM30, its own level under half the main (%d)', body.slvl))
check(body.abilities.provoke == nil and body.main == PLD and body.mlvl == 75, 'no Provoke without WAR; still PLD75')
mates[7].sjob = THF
R.rebuild(body)
check(body.sub == THF and body.slvl == 1, string.format('!squad sub THF, no level in the row: THF1 (%d)', body.slvl))
mates[7].sjob = 0
R.rebuild(body)
check(body.sub == 0 and body.slvl == 0, string.format('!squad sub none: no support job, level 0 (%d)', body.slvl))
mates[7].sjob = WAR
R.rebuild(body)
check(body.sub == WAR and body.slvl == 37 and body.abilities.provoke == true, 'back to WAR: WAR37 and Provoke')

-- 3. a level up in the row
jobs[7][PLD].level = 76
check(R.rebuild(body) == true and body.mlvl == 76 and body.slvl == 38, string.format('level 76: WAR38 (%d)', body.slvl))

-- 4. a support job change under Level Sync (a limit of 30): it plays PLD30/RDM15, and the limit stays
body:levelRestriction(30)
check(body.mlvl == 30 and body.slvl == 15, 'synced to 30: PLD30/WAR15')
mates[7].sjob = RDM
R.rebuild(body)
check(body.sub == RDM and body.mlvl == 30 and body.slvl == 15 and body.restrict == 30,
    string.format('!squad sub RDM while synced to 30: PLD30/RDM15 (%d/%d)', body.mlvl, body.slvl))
check(body.maxHp == 450 and body.hp == 450 and body.maxMp == 150, string.format('... with the HP and MP of level 30 (%d/%d)', body.hp, body.maxHp))

-- 5. (2026-12-23, Discord Hasuko) a level up under Level Sync: HP and MP stay those of the synced level
body:levelRestriction(30)
body.updateHealth() -- (as the Level Sync effect does)
body.hp, body.mp = 100, 20
jobs[7][PLD].level = 77
check(R.rebuild(body) == true and body.jobs[PLD] == 77 and body.mlvl == 30, 'a level up while synced to 30: 77 of its own, plays at 30')
check(body.maxHp == 450 and body.hp == 450 and body.maxMp == 150 and body.mp == 150,
    string.format('synced to 30: filled to the HP and MP of level 30 (%d/%d, %d/%d)', body.hp, body.maxHp, body.mp, body.maxMp))
-- a main job whose level on the character is the row's already, under the sync: at the synced level too
mates[7].mjob = WAR
R.rebuild(body)
check(body.main == WAR and body.jobs[WAR] == 40 and body.mlvl == 30 and body.maxHp == 450 and body.hp == 450,
    string.format('!squad job WAR (40) while synced to 30: plays at 30 (%d, %d/%d)', body.mlvl, body.hp, body.maxHp))
mates[7].mjob = PLD
R.rebuild(body)
-- the party is synced to this squadmate: the sync follows its new level (party.cpp RefreshSync: level and stats, no UpdateHealth)
body:levelRestriction(77)
body.updateHealth()
SquadSyncLevelled = function(who, _, level)
    who:levelRestriction(level)
end
jobs[7][PLD].level = 78
R.rebuild(body)
check(body.mlvl == 78 and body.maxHp == 78 * 15 and body.hp == 78 * 15,
    string.format('the sync target levels up: HP and MP of its new level (%d, %d/%d)', body.mlvl, body.hp, body.maxHp))
SquadSyncLevelled = nil
body:levelRestriction(0)
body.updateHealth()
jobs[7][PLD].level = 79
R.rebuild(body)
check(body.mlvl == 79 and body.hp == 79 * 15 and body.mp == 79 * 5, 'a level up without a sync: filled at its new level, as before')

-- A live Dragoon keeps its pet until the new main job actually takes effect.
local DRG, NIN = 14, 13
mates[7].mjob = DRG
jobs[7][DRG] = { level = 60, exp = 0 }
R.rebuild(body)
local wyvern = {}
body.pet = wyvern
mates[7].sjob = WAR
R.rebuild(body)
check(body.main == DRG and body.sub == WAR and body:getPet() == wyvern, 'support change keeps the wyvern')
jobs[7][DRG].level = 61
R.rebuild(body)
check(body.jobs[DRG] == 61 and body:getPet() == wyvern, 'level refresh keeps the wyvern')
mates[7].mjob = NIN
jobs[7][NIN] = { level = 50, exp = 0 }
local engaged = true
body.isEngaged = function()
    return engaged
end
check(not R.rebuild(body) and body.main == DRG and body:getPet() == wyvern, 'pending change in combat keeps the wyvern')
engaged = false
R.rebuild(body)
check(body.main == NIN and body:getPet() == nil and body.releasedBy == DRG, 'release before building Ninja')
mates[7].mjob, mates[7].sjob = WAR, NIN
R.rebuild(body)
check(body.main == WAR and body:getPet() == nil and body.releasedBy == DRG, 'Warrior does not inherit the wyvern')

for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end
io.write(string.format('test_v2_body_subjob: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
