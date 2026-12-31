-- (2026-12-24, Discord koaka_koala, "Squadmates pull when your MP is below the threshold %": a Red Mage ticked Healer in the
-- Gambits editor's Party roles, Healer MP at 30%, and the puller went on pulling while they sat at 20% MP) For the camp's
-- Healer MP a person (you, your second character) counted as a healer only as a White Mage, unless plans were on: the
-- party role Healer, which makes a MATE a healer for the same setting (SQUAD_CAMPX.healers), was not read for a person.
-- Now the role decides for a person as it does for a mate: a White Mage is a healer by its job until another role is
-- chosen, and anyone given the role Healer is one. Run on the real code: SQUAD_CAMPX.personHealerNeed and
-- personHealerShort are cut out of squad.lua, and the real squad_jobs.lua answers J.inRole.
--   luajit test_camp_person_healer.lua <server root>     (from the server root: squad_jobs.lua is required by its path)
local root = assert(arg[1], 'usage: test_camp_person_healer.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from, 1, true), name .. ': start not found')
    local b = assert(text:find(to, a + 1, true), name .. ': end not found')
    return text:sub(a, b - 1)
end

local src = readAll(root .. '/modules/custom/lua/squad.lua')
local code = cut(src, 'function SQUAD_CAMPX.personHealerNeed(player, member)', 'function SQUAD_CAMPX.healerSet(player, trusts)', 'personHealerNeed')

-- ---------------------------------------------------------------- the world
local WHM, RDM, WAR, PC, TRUST = 3, 5, 1, 1, 8
local plans = false
local bots = {}
xi = { job = { WHM = WHM }, objType = { PC = PC }, squad = { plansOn = function() return plans end } }
BotIsBot = function(id) return bots[id] == true end
SQUAD_CAMPX = {}
local function percentOf(entity, get, max)
    local m = entity[max](entity)
    return m > 0 and math.floor(entity[get](entity) * 100 / m) or 0
end

local realJ = dofile(root .. '/modules/custom/lua/squad_jobs.lua')
check(type(realJ) == 'table' and type(realJ.inRole) == 'function', 'squad_jobs.lua loads and has J.inRole')
package.loaded['modules/custom/lua/squad_jobs'] = realJ

local env = setmetatable({ percentOf = percentOf }, { __index = _G })
local chunk = assert((loadstring or load)(code, '=personHealerNeed'))
setfenv(chunk, env)
chunk()

local nextId = 100
local function person(name, job, role, mp, maxMp, kind)
    nextId = nextId + 1
    local id = nextId
    return {
        getID = function() return id end, getName = function() return name end, getObjType = function() return kind or PC end,
        getMainJob = function() return job end, getLocalVar = function(_, key) return key == 'SQUAD_ROLE' and (role or 0) or 0 end,
        getMP = function() return mp or 0 end, getMaxMP = function() return maxMp == nil and 100 or maxMp end, isAlive = function() return true end,
    }
end

local party = {}
local function leader(healerMp)
    local p = person('Lead', WAR, 0, 0, 0)
    p.getCharVar = function(_, key) return key == 'SQUAD_PULL_HEALER_MP' and healerMp or 0 end
    p.getPartyWithTrusts = function() return party end
    return p
end

local need = SQUAD_CAMPX.personHealerNeed
local lead = leader(30)

-- ---------------------------------------------------------------- 1. without plans
plans = false
check(need(lead, person('Koaka', RDM, 5, 20)) == 30, 'no plans: a Red Mage given the role Healer is a healer for Healer MP (the report)')
check(need(lead, person('Koaka', RDM, 0, 20)) == nil, 'no plans: a Red Mage with no role is not')
check(need(lead, person('Koaka', RDM, 3, 20)) == nil, 'no plans: a Red Mage given the role mage is not')
check(need(lead, person('Koaka', RDM, 16 + 4 + 16, 20)) == 30, 'no plans: several roles with Healer among them (mage + healer) count')
check(need(lead, person('Mira', WHM, 0, 20)) == 30, 'no plans: a White Mage is one by its job, as before')
check(need(lead, person('Mira', WHM, 2, 20)) == nil, 'no plans: a White Mage given another role only is not (the rule a mate has)')

-- ---------------------------------------------------------------- 2. with plans: as before
plans = true
check(need(lead, person('Koaka', RDM, 5, 20)) == 30, 'plans: the role Healer counts, as before')
check(need(lead, person('Koaka', RDM, 0, 20)) == nil, 'plans: no role, not a White Mage: no')
check(need(lead, person('Mira', WHM, 0, 20)) == 30, 'plans: a White Mage by its job')
plans = false

-- ---------------------------------------------------------------- 3. who is never asked
check(need(leader(0), person('Koaka', RDM, 5, 20)) == nil, 'Healer MP not set (0): nobody')
check(need(lead, person('Mate', WHM, 5, 20, 100, TRUST)) == nil, 'a Trust is not a person (the mates have their own check)')
local bot = person('Botty', WHM, 5, 20)
bots[bot:getID()] = true
check(need(lead, bot) == nil, 'a bot player keeps its own rule')
check(need(lead, person('Koaka', RDM, 5, 0, 0)) == nil, 'someone without MP is not waited for')
check(need(leader(250), person('Koaka', RDM, 5, 20)) == 100, 'the need is never above 100')

-- ---------------------------------------------------------------- 4. the camp finds the short healer
party = { person('Tank', WAR, 0, 0, 0), person('Koaka', RDM, 5, 20) }
local name, mp, want = SQUAD_CAMPX.personHealerShort(lead)
check(name == 'Koaka' and mp == 20 and want == 30, 'the camp waits for the Red Mage healer at 20% of 30%')
party = { person('Tank', WAR, 0, 0, 0), person('Koaka', RDM, 5, 45) }
check(SQUAD_CAMPX.personHealerShort(lead) == nil, '... and no longer once they are at 45%')
party = { person('Tank', WAR, 0, 0, 0), person('Koaka', RDM, 0, 20) }
check(SQUAD_CAMPX.personHealerShort(lead) == nil, 'without the role the camp does not wait for a Red Mage (Others MP is for mates)')

-- ---------------------------------------------------------------- 5. squad_jobs.lua missing: the job rule
package.loaded['modules/custom/lua/squad_jobs'] = nil
package.preload['modules/custom/lua/squad_jobs'] = function() error('gone') end
check(need(lead, person('Mira', WHM, 0, 20)) == 30 and need(lead, person('Koaka', RDM, 5, 20)) == nil,
    'squad_jobs.lua cannot be loaded: a White Mage by its job, nobody else (no error)')
package.preload['modules/custom/lua/squad_jobs'] = nil

-- ---------------------------------------------------------------- 6. the list in "!squad camp healermp" names them right
check(src:find("names[#names + 1] = member:getName() .. (member:getMainJob() == xi.job.WHM and ' (White Mage)' or ' (Healer)')", 1, true) ~= nil,
    '!squad camp healermp lists a person as (White Mage) or (Healer)')

io.write(string.format('test_camp_person_healer: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
