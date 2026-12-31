-- Randomized and the optional jobs (2026-12-27, Hurami: "include randomized and hardcore modes (if switched on in the
-- launcher)"): Dancer, Scholar, Geomancer and Rune Fencer are rolled while their switch is on, never while it is off,
-- and a rolled one whose switch went off stays rolled but cannot be played here.
-- Run from a folder holding hardcore.lua, the harness and modules/custom/lua/squad_optional_jobs.lua (see run.sh), or:
--   luajit hardcore_optional_jobs_test.lua   with package.path reaching the server folder
dofile('hardcore_harness.lua')
bit = bit or require('bit')
xi.job = { WAR = 1, SMN = 15, PUP = 18, DNC = 19, SCH = 20, GEO = 21, RUN = 22 }
xi.magic = { spell = { CARBUNCLE = 296 } }; xi.petType = { AUTOMATON = 2 }
xi.item = { HARLEQUIN_FRAME = 8224, HARLEQUIN_HEAD = 8193, ANIMATOR = 17859, MATRE_BELL = 21460 }
xi.mod = { HPP = 2, ATTP = 23 }
HardcoreSetJobs = function(id, mask) players[id].unlocked = mask; return true end
HardcoreStarterPool = function() local t = { twoHanded = {} }; for s = 0, 15 do t[s] = {} end; return t end
dofile('hardcore.lua')
applyAll()
local H = xi.hardcore
local count = 0
local function check(c, msg) if not c then error('FAIL: ' .. msg, 2) end; count = count + 1 end
local function switches(schDnc, geoRun) xi.settings.main.ENABLE_SCH_DNC = schDnc; xi.settings.main.ENABLE_GEO_RUN = geoRun end
local function bitOf(job) return bit.lshift(1, job) end
local function has(mask, job) return bit.band(mask, bitOf(job)) ~= 0 end

local nextId = 500
local function fresh(jobs, mjob)
    nextId = nextId + 1
    local p = newPlayer(nextId, 'Rando' .. nextId)
    p.vars['[HC]Mode'] = 4; p.vars['[HC]Looks'] = 1; p.vars['[HC]Kit'] = 1
    p.vars['[HC]Jobs'] = jobs or 0
    p.mjob = mjob or 1
    p.unlocked = bit.bor(0x7E, jobs or 0)
    function p:hasJob(j) return bit.band(self.unlocked, bitOf(j)) ~= 0 end
    function p:unlockJob(j) self.unlocked = bit.bor(self.unlocked, bitOf(j)) end
    function p:changeJob(j) self.mjob = j end
    function p:addItem(id) self.items[id] = true; return true end
    function p:addSpell() end
    function p:setPetName() end
    function p:unlockAttachment() end
    function p:addGil() end
    function p:getRace() return 1 end
    function p:getMainLvl() return self.jobs[self.mjob] end
    return p
end

check(type(H.rollable) == 'function' and type(H.playable) == 'function', 'the file knows which jobs can be rolled')

-- the helper itself
switches(0, 0)
for job = 1, 18 do check(H.rollable(job), 'an era job is always rolled: ' .. job) end
for job = 19, 22 do check(not H.rollable(job), 'both switches off: job ' .. job .. ' is not rolled') end
switches(1, 0)
check(H.rollable(19) and H.rollable(20) and not H.rollable(21) and not H.rollable(22), 'Scholar and Dancer on: 19 and 20 only')
switches(0, 1)
check(not H.rollable(19) and not H.rollable(20) and H.rollable(21) and H.rollable(22), 'Geomancer and Rune Fencer on: 21 and 22 only')

-- first jobs: 600 new characters per setting
local function firstJobs(n)
    local seen = {}
    for _ = 1, n do
        local p = fresh(0)
        H.randomLogin(p)
        local job = p.mjob
        check(has(p.vars['[HC]Jobs'], job) and p:hasJob(job), 'the first job is rolled, unlocked and played')
        seen[job] = (seen[job] or 0) + 1
    end

    return seen
end

math.randomseed(11)
switches(0, 0)
local seen = firstJobs(600)
check(not (seen[19] or seen[20] or seen[21] or seen[22]), 'switches off: nobody starts on one of the four jobs')
switches(1, 0)
seen = firstJobs(600)
check(seen[19] and seen[20] and not seen[21] and not seen[22], 'Scholar and Dancer on: both are rolled, the other pair never')
switches(1, 1)
seen = firstJobs(900)
for job = 1, 22 do check((seen[job] or 0) > 0, 'both on: job ' .. job .. ' is rolled') end

-- a Geomancer comes with its bell
switches(1, 1)
local geo
for _ = 1, 400 do
    local p = fresh(0); H.randomLogin(p)
    if p.mjob == 21 then geo = p; break end
end
check(geo ~= nil and geo.items[21460] == true, 'a rolled Geomancer gets the Matre Bell')

-- new jobs at 18, 33 and 65 follow the switches
switches(0, 0)
for _ = 1, 200 do
    local p = fresh(bitOf(1), 1); p.jobs[1] = 70
    H.randomGrants(p)
    local mask = p.vars['[HC]Jobs']
    check(not (has(mask, 19) or has(mask, 20) or has(mask, 21) or has(mask, 22)), 'switches off: no new job is one of the four')
end
switches(1, 1)
local got = false
for _ = 1, 200 do
    local p = fresh(bitOf(1), 1); p.jobs[1] = 70
    H.randomGrants(p)
    local mask = p.vars['[HC]Jobs']
    got = got or has(mask, 19) or has(mask, 20) or has(mask, 21) or has(mask, 22)
end
check(got, 'switches on: a new job can be one of the four')

-- a rolled Scholar and the switch goes off
do
    switches(0, 0)
    local p = fresh(bit.bor(bitOf(1), bitOf(20)), 20)
    local said = #p.msgs
    H.randomLogin(p)
    check(p.mjob == 1, 'on Scholar with the switch off: onto its other rolled job')
    check(p.vars['[HC]Jobs'] == bit.bor(bitOf(1), bitOf(20)), '... and Scholar stays among its rolled jobs')
    check(#p.msgs == said, '... nothing more is rolled or said')
    switches(1, 0)
    p.mjob = 20
    H.randomLogin(p)
    check(p.mjob == 20, 'the switch on again: Scholar can be played')
end

-- only optional jobs rolled and the switch goes off: one more era job, kept, once
do
    switches(0, 0)
    local p = fresh(bitOf(20), 20)
    H.randomLogin(p)
    local mask = p.vars['[HC]Jobs']
    local extra = bit.band(mask, bit.bnot(bitOf(20)))
    check(has(mask, 20) and extra ~= 0 and p.mjob >= 1 and p.mjob <= 18 and has(mask, p.mjob), 'only Scholar rolled, switch off: one era job more, played')
    H.randomLogin(p)
    check(p.vars['[HC]Jobs'] == mask, '... once: the next login rolls nothing')
    switches(1, 0)
    H.randomLogin(p)
    check(p.vars['[HC]Jobs'] == mask, '... and with the switch on both stay')
end

-- squad mates: the same
do
    GetSquad = function() return {} end
    switches(0, 0)
    local p = fresh(bitOf(1), 1)
    local seenMate = {}
    for id = 1, 300 do
        local jobs = H.randomSquadJobs(p, { id = 9000 + id, name = 'Mate', mjob = 1 })
        seenMate[jobs[1]] = true
        check(#jobs == 1, 'a new mate rolls one job')
    end
    check(not (seenMate[19] or seenMate[20] or seenMate[21] or seenMate[22]), 'switches off: no mate rolls one of the four')
    switches(1, 1)
    seenMate = {}
    for id = 1, 600 do
        local jobs = H.randomSquadJobs(p, { id = 20000 + id, name = 'Mate', mjob = 1 })
        seenMate[jobs[1]] = true
    end
    check(seenMate[19] and seenMate[20] and seenMate[21] and seenMate[22], 'switches on: mates roll all four')

    -- a mate that rolled Rune Fencer, then the switch goes off
    switches(0, 0)
    local mate = { id = 31000, name = 'Runa', mjob = 22 }
    p.vars['[HC]RSJobs31000'] = bit.bor(bitOf(22), bitOf(3))
    p.vars['[HC]RSLook31000'] = 1011
    check(not H.randomSquadJobAllowed(p, mate, 22) and H.randomSquadJobAllowed(p, mate, 3), 'switch off: the mate may be its White Mage, not its Rune Fencer')
    check(p.vars['[HC]RSJobs31000'] == bit.bor(bitOf(22), bitOf(3)), '... and its rolls are kept')
    local only = { id = 31001, name = 'Solo', mjob = 22 }
    p.vars['[HC]RSJobs31001'] = bitOf(22)
    p.vars['[HC]RSLook31001'] = 1011
    local jobs = H.randomSquadJobs(p, only)
    check(#jobs == 1 and jobs[1] <= 18 and has(p.vars['[HC]RSJobs31001'], 22), 'a mate with only Rune Fencer rolled: one era job more, Rune Fencer kept')
    switches(0, 1)
    check(H.randomSquadJobAllowed(p, mate, 22), 'the switch on again: the mate may be a Rune Fencer')
end

print('hardcore optional jobs: ' .. count .. ' checks passed')
