-- Randomized round 4 (2026-11-24): weighted / levelled drops, NM window, RNG / COR kit, milestones, Fated monsters,
-- random squad. Run from a folder holding hardcore.lua and the harness (see hardcore_test.lua).
dofile('hardcore_harness.lua')
bit = bit or require('bit')
xi.job = { WAR = 1, SMN = 15, PUP = 18 }
xi.magic = { spell = { CARBUNCLE = 296 } }; xi.petType = { AUTOMATON = 2 }; xi.item = { HARLEQUIN_FRAME = 8224, HARLEQUIN_HEAD = 8193, ANIMATOR = 17859 }
xi.mod = { HPP = 2, ATTP = 23 }
HardcoreSetJobs = function(id, mask) players[id].unlocked = mask; return true end
HardcoreCanSwap = function(id) return id >= 1000 and id < 3000 end
HardcoreLootPool = function(zone) return { 1001, 1002 } end
HardcoreNMPool = function() return { 1900 } end
HardcoreLootTable = function(zone)
    return { { id = 1001, w = 500, lvl = 0 }, { id = 1002, w = 10, lvl = 0 }, { id = 1010, w = 300, lvl = 12 },
             { id = 1050, w = 300, lvl = 60 }, { id = 1003, w = 1, lvl = 8 } }
end
HardcoreNMTable = function()
    return { { id = 2010, w = 100, lvl = 10, nm = 12 }, { id = 2011, w = 100, lvl = 14, nm = 15 },
             { id = 2070, w = 100, lvl = 70, nm = 72 }, { id = 2071, w = 100, lvl = 70, nm = 74 } }
end
HardcoreStarterPool = function() local t = { twoHanded = {} }; for s = 0, 15 do t[s] = {} end; return t end
dofile('hardcore.lua')
applyAll()
local H = xi.hardcore
local function check(c, msg) if not c then error('FAIL: ' .. msg, 2) end; print('ok  ' .. msg) end

-- weighted drops keep how rare things are
math.randomseed(7)
local mob = { isNM = function() return false end, getZoneID = function() return 100 end, getMainLvl = function() return 10 end }
local counts = {}
for _ = 1, 4000 do local id = H.randomLoot(nil, mob, 1999); counts[id] = (counts[id] or 0) + 1 end
check(counts[1050] == nil, 'a level 60 item never drops from a level 10 monster')
check((counts[1001] or 0) > (counts[1002] or 0) * 10, 'a common item stays far more common than a rare one (' .. tostring(counts[1001]) .. ' vs ' .. tostring(counts[1002]) .. ')')
check((counts[1010] or 0) > 0 and (counts[1003] or 0) < 60, 'level 12 fits a level 10 monster; a 1-in-1000 item stays rare (' .. tostring(counts[1003]) .. ')')
local high = { isNM = function() return false end, getZoneID = function() return 100 end, getMainLvl = function() return 62 end }
local c60 = 0; for _ = 1, 200 do if H.randomLoot(nil, high, 1999) == 1050 then c60 = c60 + 1 end end
check(c60 > 0, 'a level 62 monster can drop the level 60 item')
-- NM window
local nm = { isNM = function() return true end, getZoneID = function() return 100 end, getMainLvl = function() return 13 end }
local bad = 0; for _ = 1, 500 do local id = H.randomLoot(nil, nm, 2999); if id == 2070 or id == 2071 then bad = bad + 1 end end
check(bad == 0, 'a level 13 NM never gives what level 72 NMs give')
local nm40 = { isNM = function() return true end, getZoneID = function() return 100 end, getMainLvl = function() return 40 end }
local any = H.randomLoot(nil, nm40, 2999); check(any ~= 2999, 'an NM with nobody near its level still gets something (wider window)')
check(H.randomLoot(nil, mob, 4096) == 4096, 'a crystal stays')
-- without the new tables (an older xi_map): the flat pools
local keepT, keepN = HardcoreLootTable, HardcoreNMTable
HardcoreLootTable, HardcoreNMTable = nil, nil
local mob2 = { isNM = function() return false end, getZoneID = function() return 200 end, getMainLvl = function() return 10 end }
local flat = H.randomLoot(nil, mob2, 1001); check(flat == 1002, 'an older xi_map: the flat area pool as before')
HardcoreLootTable, HardcoreNMTable = keepT, keepN

-- RNG / COR kit
local r = newPlayer(9, 'Randall'); r.bag, r.worn, r.gil = {}, {}, 0
function r:getRace() return 3 end
function r:getMainLvl() return self.jobs[self.mjob] end
function r:addItem(id, n) self.bag[#self.bag + 1] = { id, n or 1 }; return true end
function r:equipItem(id, c, slot) self.worn[slot] = id end
H.starterGear(r, 11)
check(r.worn[2] == 17152 and r.worn[3] == 17318 and r.bag[#r.bag][2] == 99, 'a Ranger gets a Shortbow and 99 Wooden Arrows, worn')
r.worn = {}; r.bag = {}
H.starterGear(r, 17)
check(r.worn[2] == nil and r.worn[3] == 17343 and r.bag[1][1] == 19221, 'a Corsair gets 99 Bronze Bullets worn and a Firefly in the bag (level 5)')
-- (2026-12-11, Discord: a Randomized Puppetmaster started without an Animator)
do
    -- the job comes with one (jobKit): the starting set wears it in the ranged slot and never adds a second
    r.worn = {}; r.bag = {}; r.items = { [17859] = true }
    H.starterGear(r, 18)
    local animators = 0
    for _, e in ipairs(r.bag) do if e[1] == 17859 then animators = animators + 1 end end
    check(r.worn[2] == 17859 and r.worn[3] == nil and animators == 0, 'a Puppetmaster wears the Animator its job came with, no second one')
    -- without one (it was lost before the starting set): it gets one, worn
    r.worn = {}; r.bag = {}; r.items = {}
    H.starterGear(r, 18)
    check(r.worn[2] == 17859 and r.bag[1][1] == 17859, 'a Puppetmaster without an Animator gets one in the starting set, worn')
    r.items = {}

    -- at a log in: a Randomized Puppetmaster without an Animator gets one in its bag (characters rolled before the fix)
    local pp = newPlayer(171, 'Puppet'); pp.vars['[HC]Mode'] = 4; pp.vars['[HC]Jobs'] = bit.lshift(1, 18)
    pp.vars['[HC]Looks'] = 1; pp.vars['[HC]Kit'] = 1; pp.mjob = 18; pp.unlocked = bit.bor(0x7E, bit.lshift(1, 18))
    function pp:hasJob(j) return bit.band(self.unlocked, bit.lshift(1, j)) ~= 0 end
    function pp:changeJob(j) self.mjob = j end
    function pp:addItem(id) self.items[id] = true; return true end
    H.randomLogin(pp)
    check(pp.items[17859] == true, 'a Randomized Puppetmaster without an Animator gets one at log in')
    local said = #pp.msgs
    H.randomLogin(pp)
    check(#pp.msgs == said, '... once: with one in its bags nothing more is given or said')
    local wp = newPlayer(172, 'Warrior'); wp.vars['[HC]Mode'] = 4; wp.vars['[HC]Jobs'] = bit.lshift(1, 1)
    wp.vars['[HC]Looks'] = 1; wp.vars['[HC]Kit'] = 1; wp.unlocked = bit.bor(0x7E, bit.lshift(1, 1))
    function wp:hasJob(j) return bit.band(self.unlocked, bit.lshift(1, j)) ~= 0 end
    function wp:changeJob(j) self.mjob = j end
    function wp:addItem(id) self.items[id] = true; return true end
    H.randomLogin(wp)
    check(wp.items[17859] == nil, 'a Randomized character without Puppetmaster gets none')
end
-- (2026-12-11, Jun.exe, Velderen: 0 MP) the Cassie Earring (turns 50 MP into HP) is never in the starting set
do
    local keepPool = HardcoreStarterPool
    HardcoreStarterPool = function() local t = { twoHanded = {} }; for s = 0, 15 do t[s] = {} end; t[11] = { 13402 }; t[12] = { 13402, 13313 }; return t end
    for _ = 1, 40 do
        r.worn = {}; r.bag = {}
        local given = H.starterGear(r, 3)
        check(r.worn[11] == nil and r.worn[12] == 13313 and #given == 1, 'no Cassie Earring in the starting set; the other earring is still given')
        if r.worn[11] ~= nil or r.worn[12] ~= 13313 then break end
    end
    HardcoreStarterPool = keepPool
end

-- Fated monsters
local listeners = {}
local function newMob(name, isNM)
    local m = { name = name, vars = {}, mods = {}, size = 0, hp = 100, maxhp = 100, nm = isNM, listeners = {} }
    function m:isMob() return true end
    function m:isNM() return self.nm end
    function m:isAlive() return true end
    function m:getLocalVar(k) return self.vars[k] or 0 end
    function m:setLocalVar(k, v) self.vars[k] = v end
    function m:getPacketName() return self.name end
    function m:renameEntity(n) self.name = n end
    function m:addMod(k, v) self.mods[k] = (self.mods[k] or 0) + v end
    function m:delMod(k, v) self.mods[k] = (self.mods[k] or 0) - v end
    function m:updateHealth() self.maxhp = 100 * (100 + (self.mods[xi.mod.HPP] or 0)) / 100 end
    function m:getMaxHP() return self.maxhp end
    function m:setHP(v) self.hp = v end
    function m:setModelSize(s) self.size = s end
    function m:getMainLvl() return 10 end
    function m:getZoneID() return 100 end
    function m:addListener(ev, id, fn) self.listeners[id] = fn end
    function m:removeListener(id) self.listeners[id] = nil end
    return m
end
local treasure = {}
local p = newPlayer(10, 'Fatey'); p.vars['[HC]Mode'] = 4
function p:addListener(ev, id, fn) listeners[id] = fn end
function p:removeListener(id) listeners[id] = nil end
function p:addTreasure(id, from) treasure[#treasure + 1] = H.randomTreasure(self, from, id) end
function p:getMainLvl() return 10 end
H.watchFate(p)
check(listeners.HC_FATE_ENGAGE ~= nil, 'a Randomized character watches its fights')
H.FATED_CHANCE = 100
local rabbit = newMob('Wild Rabbit', false)
listeners.HC_FATE_ENGAGE(p, rabbit)
check(rabbit.name == 'Fated Wild Rabbit' and rabbit.size == 3 and rabbit.hp == 150, 'Fated: renamed, largest size, half again its HP')
check(rabbit.mods[xi.mod.ATTP] == 15, 'Fated: hits 15% harder')
area = {}
rabbit.listeners.HC_FATED_DEATH(rabbit, p)
check(#treasure == 1 and treasure[1] ~= nil, 'a Fated monster leaves a jackpot: ' .. tostring(treasure[1]))
local jp = treasure[1]
check(jp ~= 1050 and jp ~= 2070 and jp ~= 2071, 'the jackpot fits its level')
check(rabbit.name == 'Wild Rabbit' and rabbit.size == 0 and (rabbit.mods[xi.mod.HPP] or 0) == 0, 'a normal monster again afterwards')
check(#area == 1 and area[1]:find('Fate smiles on Fatey'), 'the jackpot is announced')
local king = newMob('Leaping Lizzy', true); listeners.HC_FATE_ENGAGE(p, king)
check(king.name == 'Leaping Lizzy', 'an NM is never Fated')
p.battlefield = {}; local bf = newMob('Bee', false); listeners.HC_FATE_ENGAGE(p, bf); p.battlefield = nil
check(bf.name == 'Bee', 'no Fated monsters in a battlefield')
local plain = newPlayer(11, 'Plain'); local seen = newMob('Crab', false)
H.maybeFated(plain, seen)  -- (a regular character's listener is never added; the mode check in the listener guards it too)
H.FATED_CHANCE = 0; local miss = newMob('Bat', false); listeners.HC_FATE_ENGAGE(p, miss)
check(miss.name == 'Bat', 'at 0% nothing is Fated')
local despawned = newMob('Hare', false); H.FATED_CHANCE = 100; listeners.HC_FATE_ENGAGE(p, despawned)
despawned.listeners.HC_FATED_DESPAWN(despawned)
check(despawned.name == 'Hare' and despawned.size == 0, 'a Fated monster that despawns is normal again')

-- random squad
local mates = { { id = 501, slot = 1, name = 'Bob', mjob = 1, sjob = 2, race = 1, face = 0, jobs = { [1] = { level = 1 } } },
                { id = 502, slot = 2, name = 'Ann', mjob = 3, sjob = 0, race = 2, face = 1, jobs = {} } }
local saved = {}
GetSquad = function() return mates end
SaveSquadMate = function(cid, slot, m) saved[#saved + 1] = { slot, m.mjob, m.sjob } end
-- (2026-12-02, the user) a Randomized character always has the random squad: no switch needed
check(p:getCharVar('[HC]RSquad') == 0 and H.randomSquadOn(p), 'random squad always on for a Randomized character, no switch set')
local look = H.randomSquadPrepare(p, mates[1])
local mask1 = p:getCharVar('[HC]RSJobs501')
check(look and look.race >= 1 and look.race <= 8 and look.face >= 0 and look.face <= 15 and look.size >= 1 and look.size <= 3, 'a mate gets its own rolled looks')
check(bit.band(mask1, bit.lshift(1, mates[1].mjob)) ~= 0, 'and is on its rolled job')
check(mates[1].sjob == 0 or bit.band(p:getCharVar('[HC]RSJobs501'), bit.lshift(1, mates[1].sjob)) ~= 0, 'a support job only from its rolled jobs')
local look2 = H.randomSquadPrepare(p, mates[1]); check(look2.race == look.race and look2.face == look.face, 'the looks stay the same each call')
local other
for j = 1, 18 do if bit.band(p:getCharVar('[HC]RSJobs501'), bit.lshift(1, j)) == 0 then other = j; break end end
check(not H.randomSquadJobAllowed(p, mates[1], other), 'a job fate did not give is refused')
H.randomSquadLevel(p, 501, 18, 'Bob')
local n2 = 0; for j = 1, 18 do if bit.band(p:getCharVar('[HC]RSJobs501'), bit.lshift(1, j)) ~= 0 then n2 = n2 + 1 end end
check(n2 == 2, 'a second rolled job at 18')
H.randomSquadLevel(p, 501, 70, 'Bob'); H.randomSquadLevel(p, 501, 75, 'Bob')
local n4 = 0; for j = 1, 18 do if bit.band(p:getCharVar('[HC]RSJobs501'), bit.lshift(1, j)) ~= 0 then n4 = n4 + 1 end end
check(n4 == 4, 'four rolled jobs in all, never more, never a repeat')
-- (2026-11-27) the Squads menu's list: the rolled jobs in job order, and nothing while the random squad is off
local listed = H.randomSquadJobs(p, mates[1])
local inOrder, allRolled = #listed == 4, true
for i, job in ipairs(listed) do
    if bit.band(p:getCharVar('[HC]RSJobs501'), bit.lshift(1, job)) == 0 then allRolled = false end
    if i > 1 and listed[i - 1] >= job then inOrder = false end
end
check(inOrder and allRolled, 'randomSquadJobs: the four rolled jobs, in job order')
check(H.randomSquadJobs(p, nil) == nil, 'randomSquadJobs: no mate, nothing')
H.randomSquadPrepare(p, mates[2])
check(p:getCharVar('[HC]RSJobs502') ~= 0 and p:getCharVar('[HC]RSJobs502') ~= nil, 'every mate rolls for itself')
-- (2026-12-04) squad mates roll PUP like any job again (it was blocked 2026-11-29); a PUP roll is kept
local PUPBIT = bit.lshift(1, 18)
local anyPup = false
for id = 601, 700 do
    p:setCharVar('[HC]RSJobs' .. id, 0)
    local m = { id = id, slot = 1, name = 'T' .. id, mjob = 1, sjob = 0, jobs = {} }
    H.randomSquadJobs(p, m)
    H.randomSquadLevel(p, id, 75, 'T')
    if bit.band(p:getCharVar('[HC]RSJobs' .. id), PUPBIT) ~= 0 then anyPup = true end
end
check(anyPup, 'squad mates can roll PUP again (100 mates rolled to 75)')
local pupMask = bit.bor(PUPBIT, bit.lshift(1, 1))
p:setCharVar('[HC]RSJobs502', pupMask); p:setCharVar('[HC]RSFirst502', 18)
H.randomSquadJobs(p, mates[2])
check(p:getCharVar('[HC]RSJobs502') == pupMask and p:getCharVar('[HC]RSFirst502') == 18, 'a mate that rolled PUP keeps it')
local kept = p:getCharVar('[HC]RSJobs501')
H.randomSquadCommand(p, 'off')
check(H.randomSquadOn(p) and H.randomSquadJobs(p, mates[1]) ~= nil and p:getCharVar('[HC]RSJobs501') == kept, 'off is refused: still on, the rolls kept')
-- (2026-12-02, Hasuko, Ricc) a mate that lost its rolls (new id) but has real levels keeps the jobs it leveled
local lost = { id = 801, slot = 3, name = 'Gregor', mjob = 12, sjob = 0, jobs = { [12] = { level = 10, exp = 300 }, [1] = { level = 7 }, [9] = { level = 1 } } }
p:setCharVar('[HC]RSJobs801', 0)
H.randomSquadPrepare(p, lost)
local lm = p:getCharVar('[HC]RSJobs801')
check(lm == bit.bor(bit.lshift(1, 12), bit.lshift(1, 1)) and lost.mjob == 12, 'a leveled mate with no rolls keeps SAM 10 and WAR 7 (not a fresh level 1 job), stays SAM')
check(p:getCharVar('[HC]RSFirst801') == 12 and p:getCharVar('[HC]RSGrants801') == 0, 'its first job is the one it is on; the extra job (best level 10, below 18) does not use up a grant')
-- (2026-12-03, Hasuko) grants never count more than the milestones the best job reached
local hi = { id = 806, slot = 8, name = 'Hi', mjob = 1, sjob = 0, jobs = { [1] = { level = 40 }, [5] = { level = 3 } } }
p:setCharVar('[HC]RSJobs806', 0); H.randomSquadJobs(p, hi)
check(p:getCharVar('[HC]RSGrants806') == 1, 'WAR 40 + WHM 3: one grant counted (18 and 33 reached, only one extra job)')
local many = { id = 807, slot = 9, name = 'Many', mjob = 1, sjob = 0, jobs = { [1] = { level = 20 }, [5] = { level = 3 }, [6] = { level = 2 }, [7] = { level = 2 } } }
p:setCharVar('[HC]RSJobs807', 0); H.randomSquadJobs(p, many)
check(p:getCharVar('[HC]RSGrants807') == 1, 'WAR 20 + three small jobs: only the level 18 grant counted (33 and 65 still to come)')
local fresh = { id = 802, slot = 4, name = 'Newbie', mjob = 1, sjob = 0, jobs = { [1] = { level = 1 } } }
p:setCharVar('[HC]RSJobs802', 0); H.randomSquadPrepare(p, fresh)
local fm, fn = p:getCharVar('[HC]RSJobs802'), 0; for j = 1, 18 do if bit.band(fm, bit.lshift(1, j)) ~= 0 then fn = fn + 1 end end
check(fn == 1, 'a brand new level 1 mate still rolls a job')
-- !squad random repair: the bogus level 1 roll goes, the leveled jobs come back, the mate goes back onto its best job
local broken = { id = 803, slot = 5, name = 'Wilma', mjob = 14, sjob = 3, jobs = { [14] = { level = 1 }, [3] = { level = 1 }, [1] = { level = 20, exp = 50 }, [12] = { level = 12 } } }
local both = { id = 804, slot = 6, name = 'Okay', mjob = 5, sjob = 0, jobs = { [5] = { level = 9 } } }
p:setCharVar('[HC]RSJobs803', bit.bor(bit.lshift(1, 14), bit.lshift(1, 3)))
p:setCharVar('[HC]RSJobs804', bit.lshift(1, 5))
local saveMates = mates
mates = { broken, both, { id = 805, slot = 7, name = 'Zero', mjob = 2, sjob = 0, jobs = {} } }
p:setCharVar('[HC]RSJobs805', bit.lshift(1, 2))
local nfix = H.randomSquadRepair(p)
check(p:getCharVar('[HC]RSJobs803') == bit.bor(bit.lshift(1, 1), bit.lshift(1, 12)) and broken.mjob == 1 and broken.sjob == 0, 'repair: WAR 20 and SAM 12 back, the level 1 DRG / WHM rolls gone, on WAR')
check(p:getCharVar('[HC]RSJobs804') == bit.lshift(1, 5) and p:getCharVar('[HC]RSJobs805') == bit.lshift(1, 2), 'repair: a right mate and a mate with no levels are left as they are')
check(nfix == 1, 'repair counts the one mate it changed')
mates = saveMates
-- (2026-12-03, Hasuko) !squad random race <mate> <race>: once per mate, the race and gender; face and size stay
local lk = newPlayer(31, 'Picker'); lk.vars['[HC]Mode'] = 4
mates = { { id = 901, slot = 1, name = 'Gregor', race = 1, face = 0, mjob = 1, sjob = 0, jobs = {} },
          { id = 902, slot = 2, name = 'Lyra', race = 1, face = 0, mjob = 1, sjob = 0, jobs = {} } }
lk.vars['[HC]RSLook901'] = 7 * 1000 + 30 + 1; lk.vars['[HC]RSJobs901'] = 2
check(H.raceFromWords('Galka') == 8 and H.raceFromWords('hume  F') == 2 and H.raceFromWords('taru') == 5 and H.raceFromWords('orc') == nil, 'race words')
check(H.randomSquadPickRace(lk, 'gregor', 'galka') and lk:getCharVar('[HC]RSLook901') == 8 * 1000 + 30 + 1, 'Gregor is a Galka now, face and size kept')
local r, f = H.randomSquadLook(lk, mates[1]); check(r == 8 and f == 3, 'randomSquadLook gives the rolled race and face (for the summon line and sheet)')
check(not H.randomSquadPickRace(lk, 'Gregor', 'mithra') and lk:getCharVar('[HC]RSLook901') == 8031, 'only once per mate')
check(H.randomSquadPickRace(lk, '2', 'elvaan f') and math.floor(lk:getCharVar('[HC]RSLook902') / 1000) == 4, 'another mate (by slot) still has its own one time; a mate without rolled looks gets them first')
check(not H.randomSquadPickRace(lk, 'Nobody', 'galka') and not H.randomSquadPickRace(lk, 'Lyra', 'dragon'), 'unknown mate or race: nothing changes')
H.randomSquadCommand(lk, 'race', 'Gregor', 'hume', 'm')
local plain = newPlayer(33, 'Plain'); plain.vars['[HC]Mode'] = 1
check(H.randomSquadLook(plain, mates[1]) == nil, 'not Randomized: no rolled looks to show')
mates = saveMates
local iron = newPlayer(12, 'Irony'); iron.vars['[HC]Mode'] = 1
H.randomSquadCommand(iron, 'on'); check(iron:getCharVar('[HC]RSquad') == 0, 'only Randomized characters have a random squad')
-- (2026-11-24) the first roll: every mate a different race (then a different race and gender)
local RACE_OF = { 1, 1, 2, 2, 3, 3, 4, 5 }
for trial = 1, 20 do
    local rp = newPlayer(100 + trial, 'Racer' .. trial); rp.vars['[HC]Mode'] = 4
    local six = {}
    for i = 1, 6 do six[i] = { id = 600 + i, slot = i, name = 'M' .. i, mjob = 1, sjob = 0, race = 1, face = 0, jobs = {} } end
    GetSquad = function() return six end
    H.randomSquadSwitch(rp, true) -- (the first log in runs this: rolls and fills)
    local races, models = {}, {}
    for i = 1, 6 do
        local m = math.floor(rp:getCharVar('[HC]RSLook' .. (600 + i)) / 1000)
        models[m] = (models[m] or 0) + 1
        if i <= 5 then races[RACE_OF[m]] = (races[RACE_OF[m]] or 0) + 1 end
    end
    for _, c in pairs(races) do assert(c == 1, 'two of the first five mates share a race') end
    for _, c in pairs(models) do assert(c == 1, 'two mates share a race and gender') end
end
check(true, 'first roll: the first five mates are five different races, a sixth a different race and gender (20 squads)')
-- (2026-11-29) turning the random squad on fills every free squad slot with a new level 1 mate; mates already there stay
do
    xi.squad = xi.squad or {}; xi.squad.MAX_SLOTS = 18
    local roster = { { id = 801, slot = 3, name = 'Kept', mjob = 5, sjob = 0, race = 1, face = 0, jobs = {} } }
    local nextId, levels = 900, {}
    GetSquad = function() return roster end
    SaveSquadMate = function(cid, slot, m)
        for _, r in ipairs(roster) do if r.slot == slot then r.mjob, r.sjob = m.mjob, m.sjob; return r.id end end
        nextId = nextId + 1
        roster[#roster + 1] = { id = nextId, slot = slot, name = m.name, mjob = m.mjob, sjob = m.sjob, race = 1, face = 0, jobs = {} }
        return nextId
    end
    SetSquadJob = function(id, job, level) levels[id] = { job, level } end
    local fp = newPlayer(150, 'Fillme'); fp.vars['[HC]Mode'] = 4
    H.randomSquadSwitch(fp, true)
    local slots, names = {}, {}
    for _, r in ipairs(roster) do slots[r.slot] = true; names[r.name] = true end
    local n = 0; for _ in pairs(names) do n = n + 1 end
    check(#roster == 18 and n == 18, 'random squad on: all 18 slots filled, every name different')
    for s = 1, 18 do assert(slots[s], 'slot ' .. s .. ' empty') end
    check(roster[1].name == 'Kept' and roster[1].slot == 3, 'the mate already there is kept in its slot')
    local lv1 = true; for id, v in pairs(levels) do if v[2] ~= 1 then lv1 = false end end
    check(lv1, 'the new mates start at level 1')
    local fits = true
    for _, r in ipairs(roster) do
        if r.id ~= 801 then
            local model = math.floor((fp.vars['[HC]RSLook' .. r.id] or 0) / 1000)
            if model < 1 or model > 8 then fits = false end
            if (model == 5 or model == 6) and not r.name:lower():match('^(%a%a?%a?)%1') then fits = false end
            if model == 8 and r.name:match('^[A-Z][a-z]+$') == nil then fits = false end
        end
    end
    check(fits, 'each new mate has its looks rolled and a name to fit its race')
    local tr = H.mateNameFor(5); check(tr:lower():match('^(%a%a?%a?)%1') ~= nil, 'a Tarutaru name is made of a doubled sound (' .. tr .. ')')
    local before = #roster; H.randomSquadSwitch(fp, true)
    check(#roster == before, 'turning it on again with a full squad makes no more')
    -- (2026-11-29, the user: "they all have to be a different job for their first spawn") each mate's first job differs
    local firsts = {}
    local differ = true
    for _, r in ipairs(roster) do
        local f = fp.vars['[HC]RSFirst' .. r.id] or 0
        if f == 0 then
            local mask = fp.vars['[HC]RSJobs' .. r.id] or 0
            for j = 1, 18 do if bit.band(mask, bit.lshift(1, j)) ~= 0 then f = j; break end end
        end
        if f == 0 or firsts[f] then differ = false end
        firsts[f] = true
    end
    check(differ, 'every mate in the filled squad starts on a different job')
    check((fp.vars['[HC]RSFilled'] or 0) == 3, 'the squad is marked filled (it is not made again at log in)')
    -- a new Randomized character that chose the random squad, with no mates yet: its first log in fills the squad
    roster = {}
    GetSquad = function() return roster end
    local lp = newPlayer(151, 'Freshling'); lp.vars['[HC]Mode'] = 4; lp.vars['[HC]RSquad'] = 1
    xi.player.onGameIn(lp, true, false)
    runTimers()
    check(#roster == 18 and (lp.vars['[HC]RSFilled'] or 0) == 3, 'first log in with the random squad on: 18 new mates')
    local again = #roster
    roster = {}
    xi.player.onGameIn(lp, false, false); runTimers()
    check(#roster == 0, 'later log ins do not make mates again')
    -- (2026-12-14, Hurami) a character filled before the top-up (Filled 1) with free slots: its next log in fills them, once
    roster = {}
    for i = 1, 3 do roster[i] = { id = 700 + i, slot = i, name = 'Old' .. i, race = 1, face = 0, mjob = 1, sjob = 0 } end
    local op = newPlayer(152, 'Oldtimer'); op.vars['[HC]Mode'] = 4; op.vars['[HC]RSFilled'] = 1
    xi.player.onGameIn(op, false, false); runTimers()
    check(#roster == 18 and (op.vars['[HC]RSFilled'] or 0) == 3, 'one-time top-up: 3 mates become 18 at the next log in')
    check(roster[1].name == 'Old1' and roster[3].name == 'Old3', 'the mates it had are kept')
    table.remove(roster, 18)
    xi.player.onGameIn(op, false, false); runTimers()
    check(#roster == 17, 'the top-up happens once: a mate let go later is not made again')
    -- a squad that the earlier top-up (Filled 2) left at 9: the next log in fills the other 9
    roster = {}
    for i = 1, 9 do roster[i] = { id = 720 + i, slot = i, name = 'Nine' .. i, race = 1, face = 0, mjob = 1, sjob = 0 } end
    local np = newPlayer(154, 'Niner'); np.vars['[HC]Mode'] = 4; np.vars['[HC]RSFilled'] = 2
    xi.player.onGameIn(np, false, false); runTimers()
    check(#roster == 18 and (np.vars['[HC]RSFilled'] or 0) == 3, 'a squad of 9 from before gets slots 10-18 filled once')
    local zp = newPlayer(153, 'Zoner'); zp.vars['[HC]Mode'] = 4; zp.vars['[HC]RSFilled'] = 1
    roster = {}
    xi.player.onGameIn(zp, false, true); runTimers()
    check(#roster == 0 and (zp.vars['[HC]RSFilled'] or 0) == 1, 'not when changing areas')
    roster = {}
    SetSquadJob = nil
end
-- (2026-12-03, Hasuko: "the game still thinks they're base Hume Ms"; the launcher showed it too) a Randomized mate's
-- rolled race and face are also kept in its own squad_mate row (H.randomSquadKeepLook), which everything else reads
do
    local rows, writes = {}, {}                      -- the squad_mate table (id -> row), and the ids written
    local function put(id, slot, name, race, face, mjob)
        rows[id] = { id = id, slot = slot, name = name, race = race, face = face, nation = 0, mjob = mjob or 1, sjob = 0, template = 0 }
    end
    local function copy(r)
        return { id = r.id, slot = r.slot, name = r.name, race = r.race, face = r.face, nation = r.nation, mjob = r.mjob, sjob = r.sjob,
                 template = r.template, jobs = {} }
    end
    local nextId = 990
    GetSquad = function()
        local out = {}
        for _, r in pairs(rows) do out[#out + 1] = copy(r) end
        table.sort(out, function(a, b) return a.slot < b.slot end)
        return out
    end
    SaveSquadMate = function(cid, slot, m)
        for id, r in pairs(rows) do
            if r.slot == slot then
                r.name, r.race, r.face, r.mjob, r.sjob = m.name, m.race, m.face, m.mjob, m.sjob
                writes[#writes + 1] = id
                return id
            end
        end
        nextId = nextId + 1
        put(nextId, slot, m.name, m.race, m.face, m.mjob)
        writes[#writes + 1] = nextId
        return nextId
    end
    SetSquadJob = function() end
    local function mateById(id) for _, mm in ipairs(GetSquad()) do if mm.id == id then return mm end end end

    local kp = newPlayer(160, 'Keeper'); kp.vars['[HC]Mode'] = 4; kp.vars['[HC]RSFilled'] = 3
    put(951, 1, 'Dhima', 1, 0); kp.vars['[HC]RSLook951'] = 7 * 1000 + 14 * 10 + 1; kp.vars['[HC]RSJobs951'] = 2
    put(952, 2, 'Newcomer', 1, 0)                                                    -- not rolled yet
    put(953, 3, 'Faurel', 3, 5); kp.vars['[HC]RSLook953'] = 3 * 1000 + 5 * 10 + 2    -- its row is right already
    put(954, 4, 'Broken', 1, 0); kp.vars['[HC]RSLook954'] = 2 * 1000 + 99 * 10 + 1   -- a damaged roll (face 99)
    check(H.randomSquadKeepLooks(kp) == 1 and rows[951].race == 7 and rows[951].face == 14, 'log in: a rolled Mithra is a Mithra in her row too (was the placeholder Hume male)')
    check(#writes == 1 and writes[1] == 951, 'only the row that was wrong is written')
    check(rows[952].race == 1 and rows[952].face == 0 and rows[954].race == 1, 'a mate with no roll yet, or a damaged roll, is left alone')
    check(H.randomSquadKeepLooks(kp) == 0 and #writes == 1, 'the next log in writes nothing')

    -- through the log in itself, and not when changing areas
    rows[951].race, rows[951].face = 1, 0
    xi.player.onGameIn(kp, false, true); runTimers()
    check(rows[951].race == 1, 'changing areas does not look at the rows')
    xi.player.onGameIn(kp, false, false); runTimers()
    check(rows[951].race == 7 and rows[951].face == 14, 'a log in does')

    -- at a call: a mate that rolls its looks now has them in its row and in the copy the call goes on with
    local called = mateById(952)
    local fate = H.randomSquadPrepare(kp, called)
    check(fate.race >= 1 and fate.race <= 8 and rows[952].race == fate.race and rows[952].face == fate.face, 'called for the first time: its new looks are in its row')
    check(called.race == fate.race and called.face == fate.face, 'and in the copy the call uses (gear and greetings read the race from it)')
    local before = #writes
    H.randomSquadPrepare(kp, mateById(952))
    check(#writes == before, 'calling it again writes nothing')

    -- an older copy of a mate (a call a few seconds after the squad was read): the row's newer jobs are not put back
    put(955, 5, 'Stale', 1, 0, 1); kp.vars['[HC]RSLook955'] = 8 * 1000 + 3 * 10 + 2; kp.vars['[HC]RSJobs955'] = bit.bor(2, bit.lshift(1, 6))
    local old = mateById(955)                        -- read while it was a Warrior
    rows[955].mjob = 6                               -- (changed to Thief since)
    check(H.randomSquadKeepLook(kp, old) == true and rows[955].race == 8 and rows[955].face == 3, 'an older copy still gets the looks into the row')
    check(rows[955].mjob == 6, 'and the row keeps the job it has now, not the copy\'s old one')
    check(old.race == 8 and old.face == 3, 'the older copy is brought up to date as well')
    local older = copy(rows[955]); older.race, older.face = 1, 0
    before = #writes
    check(H.randomSquadKeepLook(kp, older) == false and #writes == before and older.race == 8, 'a copy that is merely old: the row is right, nothing is written')

    -- the one-time race pick
    check(H.randomSquadPickRace(kp, 'Dhima', 'galka') and rows[951].race == 8 and rows[951].face == 14, '!squad random race: the row follows the pick, the face stays')

    -- a new squad made by Fate: the rows carry the rolled looks from the start
    rows, writes = {}, {}
    local np = newPlayer(161, 'Fresh'); np.vars['[HC]Mode'] = 4
    xi.squad = xi.squad or {}; xi.squad.MAX_SLOTS = 18
    check(H.fillRandomSquad(np) == 18, 'Fate fills a new squad')
    local same, n = true, 0
    for id, r in pairs(rows) do
        n = n + 1
        local look = np.vars['[HC]RSLook' .. id] or 0
        if r.race ~= math.floor(look / 1000) or r.face ~= math.floor(look / 10) % 100 or r.race < 1 or r.race > 8 or r.face > 15 then same = false end
        if look % 10 < 1 or look % 10 > 3 then same = false end
    end
    check(n == 18 and same, 'each new mate\'s row has the race and face that were rolled for it (no placeholder)')
    before = #writes
    check(H.randomSquadKeepLooks(np) == 0 and #writes == before, 'so there is nothing left to put right at log in')

    -- not a Randomized character: rolls that came with a restored squad are ignored, as the game ignores them
    rows, writes = {}, {}
    local ip = newPlayer(162, 'Ironside'); ip.vars['[HC]Mode'] = 1
    put(961, 1, 'Mine', 4, 9); ip.vars['[HC]RSLook961'] = 7 * 1000 + 14 * 10 + 1
    check(H.randomSquadKeepLooks(ip) == 0 and H.randomSquadKeepLook(ip, mateById(961)) == false and rows[961].race == 4 and rows[961].face == 9 and #writes == 0,
        'an Iron character\'s mates keep their own looks')
    SetSquadJob = nil
end
print('ROUND4 PASSED')
