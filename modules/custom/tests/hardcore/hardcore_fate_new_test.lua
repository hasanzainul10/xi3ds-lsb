-- Randomized: a New squadmate gets the new job its level has earned (2026-12-18, Discord Decimus: "squads are not
-- getting their new jobs ... on New"). Run from a folder holding hardcore.lua and the harness (see hardcore_test.lua).
dofile('hardcore_harness.lua')
bit = bit or require('bit')
xi.job = { WAR = 1, SMN = 15, PUP = 18 }
xi.magic = { spell = { CARBUNCLE = 296 } }; xi.petType = { AUTOMATON = 2 }; xi.item = { HARLEQUIN_FRAME = 8224, HARLEQUIN_HEAD = 8193, ANIMATOR = 17859 }
xi.mod = { HPP = 2, ATTP = 23 }
HardcoreSetJobs = function(id, mask) players[id].unlocked = mask; return true end
HardcoreCanSwap = function() return false end
HardcoreStarterPool = function() local t = { twoHanded = {} }; for s = 0, 15 do t[s] = {} end; return t end

-- squad_recruits.lua's part, as it is loaded before this file: it takes the call of a New squadmate
local calls = {}
local rebuilt = 0
xi.recruits = { callMate = function(player, mate, timed)
    calls[#calls + 1] = { id = mate.id, mjob = mate.mjob, grants = player:getCharVar('[HC]RSGrants' .. mate.id) }
    return true
end,
    ownerOf = function(id) return id == 9001 and 301 or (id == 9002 and 302 or 0) end,
    rebuild = function(bot) rebuilt = rebuilt + 1; return 'built' end }
local plainCall, plainRebuild = xi.recruits.callMate, xi.recruits.rebuild

dofile('hardcore.lua')
applyAll()
local H = xi.hardcore
local passed = 0
local function check(c, msg) if not c then error('FAIL: ' .. msg, 2) end; passed = passed + 1; print('ok  ' .. msg) end
local function jobsOf(p, id) local n = 0; for j = 1, 18 do if bit.band(p:getCharVar('[HC]RSJobs' .. id), bit.lshift(1, j)) ~= 0 then n = n + 1 end end; return n end
local function firstJobOf(p, id) for j = 1, 18 do if bit.band(p:getCharVar('[HC]RSJobs' .. id), bit.lshift(1, j)) ~= 0 then return j end end end

local rows = {}
local function row(id, slot, name, mjob, level)
    rows[id] = { id = id, slot = slot, name = name, race = 1, face = 0, nation = 0, mjob = mjob, sjob = 0, template = 0, level = level }
end
GetSquad = function()
    local out = {}
    for _, r in pairs(rows) do
        out[#out + 1] = { id = r.id, slot = r.slot, name = r.name, race = r.race, face = r.face, nation = 0, mjob = r.mjob, sjob = r.sjob, template = 0,
                          jobs = { [r.mjob] = { level = r.level } } }
    end
    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end
SaveSquadMate = function(cid, slot, m) for _, r in pairs(rows) do if r.slot == slot then r.mjob, r.sjob, r.race, r.face = m.mjob, m.sjob, m.race, m.face end end; return 1 end
SetSquadJob = function() end
local function mateById(id) for _, m in ipairs(GetSquad()) do if m.id == id then return m end end end

check(xi.recruits.callMate ~= plainCall and xi.recruits.callMate == H.fatedCallMate, 'the recruits module\'s call passes this file first, from the load')
check(H.fateOnRecruitCalls() == false and xi.recruits.callMate == H.fatedCallMate, 'asked again: nothing is put around it twice')

-- Decimus's case: a Randomized character with a New squadmate at 36 that has only its first job
local p = newPlayer(301, 'Fated'); p.vars['[HC]Mode'] = 4; p.vars['[HC]RSFilled'] = 3
row(701, 1, 'Mira', 3, 36); p.vars['[HC]RSJobs701'] = bit.lshift(1, 3); p.vars['[HC]RSLook701'] = 1001
row(702, 2, 'Low', 5, 12);  p.vars['[HC]RSJobs702'] = bit.lshift(1, 5); p.vars['[HC]RSLook702'] = 2001
row(703, 3, 'Top', 7, 70);  p.vars['[HC]RSJobs703'] = bit.lshift(1, 7); p.vars['[HC]RSLook703'] = 3001
check(jobsOf(p, 701) == 1, 'before: the level 36 mate has one job')
check(xi.recruits.callMate(p, mateById(701), false) == true and #calls == 1, 'its call still reaches the recruits module, with its answer')
check(jobsOf(p, 701) == 3 and p:getCharVar('[HC]RSGrants701') == 2, 'called as a New squadmate at 36: the jobs of 18 and 33 are given (three in all)')
check(calls[1].grants == 2, 'and they were given before the recruits module called it')
local told = 0; for _, t in ipairs(p.msgs) do if t:find('Fate has a new path for Mira', 1, true) then told = told + 1 end end
check(told == 2, 'the player is told of each (' .. told .. ')')
xi.recruits.callMate(p, mateById(701), false)
check(jobsOf(p, 701) == 3, 'calling it again gives nothing more')

-- at log in, every mate once
check(jobsOf(p, 702) == 1 and jobsOf(p, 703) == 1, 'the other two have not been called')
xi.player.onGameIn(p, false, false); runTimers(); runTimers()
check(jobsOf(p, 703) == 4 and p:getCharVar('[HC]RSGrants703') == 3, 'log in: the level 70 mate gets the jobs of 18, 33 and 65')
check(jobsOf(p, 702) == 1 and p:getCharVar('[HC]RSGrants702') == 0, 'the level 12 mate gets none')
check(H.randomSquadCatchUp(p) == 0, 'the next look gives nothing')
rows[702].level = 18
check(H.randomSquadCatchUp(p) == 1 and jobsOf(p, 702) == 2, 'once it is 18, one')

-- a change of area looks too
rows[702].level = 33
xi.player.onGameIn(p, false, true); runTimers(); runTimers()
check(jobsOf(p, 702) == 3, 'a change of area: the job of 33')

-- the recruits module looks at a squadmate's character after its exp was paid: its owner's mates are looked at then
rows[702].level = 65
local bot = { getID = function() return 9001 end }
check(xi.recruits.rebuild ~= plainRebuild and xi.recruits.rebuild(bot) == 'built' and rebuilt == 1, 'the recruits module\'s look still happens, with its answer')
check(jobsOf(p, 702) == 4, 'a squadmate that reached 65 in play gets its job without a call or a log in')
rows[703].level = 75; p.vars['[HC]RSGrants703'] = 2; p.vars['[HC]RSJobs703'] = bit.bor(bit.lshift(1, 7), bit.lshift(1, 8), bit.lshift(1, 9))
xi.recruits.rebuild(bot)
check(jobsOf(p, 703) == 3, 'not looked at again within half a minute')
p.locals['HC_RS_LOOKED'] = os.time() - 31
xi.recruits.rebuild(bot)
check(jobsOf(p, 703) == 4, 'and again after it')
check(xi.recruits.rebuild({ getID = function() return 9002 end }) == 'built' and players[302] == nil, 'a squadmate of a character that is not here: only the module\'s own look')

-- a mate fate has not rolled yet is left to its first call
row(704, 4, 'Unrolled', 1, 40)
check(H.randomSquadCatchUp(p) == 0 and p:getCharVar('[HC]RSJobs704') == 0, 'log in leaves a mate with no roll alone')

-- a New squadmate standing on a job fate did not give is moved onto its first fated job before it is called
row(705, 5, 'Stray', 9, 5); p.vars['[HC]RSJobs705'] = bit.lshift(1, 2); p.vars['[HC]RSLook705'] = 4001
calls = {}
xi.recruits.callMate(p, mateById(705), false)
check(calls[1].mjob == 2 and rows[705].mjob == 2, 'a New squadmate is called on its fated job, as a Classic one is')

-- everyone else: nothing changes
local reg = newPlayer(302, 'Plain')
row(711, 1, 'Reg', 4, 40)
calls = {}
check(xi.recruits.callMate(reg, mateById(711), false) == true and #calls == 1 and calls[1].mjob == 4, 'a regular character\'s call goes straight on')
check(reg:getCharVar('[HC]RSJobs711') == 0 and H.randomSquadCatchUp(reg) == 0, 'and nothing is rolled for it')
local iron = newPlayer(303, 'Irony'); iron.vars['[HC]Mode'] = 1
xi.recruits.callMate(iron, mateById(711), false)
check(iron:getCharVar('[HC]RSJobs711') == 0, 'nor for an Iron character')

-- squad_recruits.lua loaded again: the next Randomized log in puts the call back
xi.recruits.callMate, xi.recruits.rebuild = plainCall, plainRebuild
xi.player.onGameIn(p, false, false); runTimers(); runTimers()
check(xi.recruits.callMate ~= plainCall and xi.recruits.rebuild ~= plainRebuild, 'after the recruits file was loaded again, a log in puts both back')
-- a world without the recruits module
xi.recruits = nil
check(H.fateOnRecruitCalls() == false, 'no recruits module: nothing to do, no error')

print(string.format('hardcore_fate_new_test: %d passed, 0 failed', passed))
