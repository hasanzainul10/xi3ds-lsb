-----------------------------------
-- Alliances, kiting (2026-12-15, play test on a test server): while a member kites a monster, every other member the player
-- controls leaves it alone. The bot tick's choice of what to fight is cut out of bots.lua (as test_bots_attack_order.lua
-- does) and run with the real alliance.lua and alliance_marks.lua: auto-assist, "defend the party", an attack order and the
-- kill order never give the kited monster to another member; one that fights it lets go for another monster the group
-- fights, or stops. The player's own word (an attack or kill order on it: M.release) and a fallen kiter end the kite. The
-- Kiting gate waits until the kiter has the monster. With alliances switched off the choice is the release's.
--   luajit test_alliance_kite_others.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_kite_others.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M

local WAR, WHM, THF, PLD = 1, 3, 6, 7
local me = F.character(1, 'Sprinkles', WAR, false)
local oriel = F.character(21000001, 'Oriel', PLD, true)
local koten = F.character(21000002, 'Koten', THF, true)
local mira = F.character(21000003, 'Mira', WHM, true)
F.party(me, oriel, koten, mira)
for _, e in ipairs({ oriel, koten, mira }) do
    e.getGambitsEnabled = function()
        return true
    end
end

local states = { [oriel:getID()] = { mode = 'follow' }, [koten:getID()] = { mode = 'follow' }, [mira:getID()] = { mode = 'follow' } }
xi.bots.state = function(id)
    return states[id]
end

-- the switch (squad.lua's xi.v2.party.alliancesOn, read by bots.lua)
local on = true
xi.v2 = rawget(xi, 'v2') or {}
xi.v2.party = { alliancesOn = function()
    return on
end }
xi.effect.SLEEP_I, xi.effect.SLEEP_II, xi.effect.LULLABY = 2, 19, 193

-----------------------------------
-- the tick's choice, cut out of bots.lua
-----------------------------------
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')

    return text:sub(a, b)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

CAMP_FIGHT = 20
nearCamp = function()
    return true
end

campTarget = function()
    return nil
end

local defendPick = nil
xi.bots.fightOnTarget = function()
    return defendPick
end

xi.bots.defends = function()
    return false
end

local src = readAll(root .. '/modules/custom/lua/bots.lua')
compile(cut(src, 'xi%.bots%.ORDER_LEASH, xi%.bots%.ORDER_STALE', '\nend\n', 'orderedTarget'), 'bots.lua orderedTarget')()
compile(cut(src, 'xi%.bots%.orderProblem = function', '\nend\n', 'orderProblem'), 'bots.lua orderProblem')()
compile(cut(src, 'xi%.bots%.planned = function', '\n%-%- %(alliances, 2026%-12%-13, soak: "attack <t>" in party chat', 'plans: stop and the end of an attack'), 'bots.lua stop')()
compile(cut(src, 'xi%.bots%.memberOrder = function', '\nend\n', 'memberOrder'), 'bots.lua memberOrder')()
compile(cut(src, 'xi%.bots%.killFirst = function', '\nend\n', 'killFirst'), 'bots.lua killFirst')()
compile(cut(src, 'xi%.bots%.awakeFoe = function', '\nend\n', 'awakeFoe'), 'bots.lua awakeFoe')()
compile(cut(src, 'xi%.bots%.assists = function', '\nend\n', 'assists'), 'bots.lua assists')()
local pick = cut(src, '        local target = xi%.bots%.orderedTarget%(leader%)',
    '\n        %-%- %(2026%-12%-06, parity audit%) the squad\'s skillchain wait', 'the tick\'s choice')
pick = pick:gsub('\n        %-%- %(2026%-12%-06, parity audit%) the squad\'s skillchain wait$', '')
check(pick:find('leaveAlone', 1, true) ~= nil, 'the cut holds the kited-monster check')
local choose = compile(string.format('return function(bot, leader, camp, st)\n%s\n        return target\nend', pick),
    'bots.lua tick choice')()

-----------------------------------
-- the scene: a route, the monster to kite and another one
-----------------------------------
F.put(me, 0, 0)
M.command(me, 'mark', 'alpha')
F.put(me, 40, 0)
M.command(me, 'mark', 'beta')
F.put(me, 40, 40)
M.command(me, 'mark', 'gamma')
M.command(me, 'route', 'loop', 'alpha', 'beta', 'gamma')
F.put(me, 10, 10)
local shark = F.monster(17000001, 'Shark')
local crab = F.monster(17000002, 'Crab')
F.put(shark, 12, 12)
F.put(crab, 5, 15)
shark.target, crab.target = oriel, mira
for _, e in ipairs({ oriel, koten, mira }) do
    F.put(e, 11, 11)
end

me.engaged, me.target = true, shark
check(choose(oriel, me, nil, {}) == shark, 'before the kite: Oriel assists you on the Shark')

local answer = M.CALLS.kite(me, { koten }, { 'loop', target = shark }, { { name = 'koten' } })
check(answer == 'taking it first, then kiting it on loop', 'the kite call says it takes it first, then runs: ' .. tostring(answer))
check(A.kitedBy(me, shark:getID()) == koten:getID() and A.kitedBy(me, crab:getID()) == nil, 'A.kitedBy names the kiter')

-----------------------------------
-- the others leave it alone
-----------------------------------
oriel.engaged, oriel.target = true, shark
check(choose(oriel, me, nil, {}) == nil, 'auto-assist: you fight the Shark, Koten kites it: Oriel lets go (nothing else is fought)')
mira.engaged, mira.target = true, crab
check(choose(oriel, me, nil, {}) == crab, 'and takes another monster the group fights (the Crab, on Mira)')
check(choose(koten, me, nil, {}) == shark, 'the kiter itself keeps the Shark')

-- defend the party
me.engaged, me.target = false, nil
defendPick = shark
check(choose(oriel, me, nil, {}) == crab, 'defend the party picks the Shark: the Crab instead')
mira.engaged, mira.target = false, nil
check(choose(oriel, me, nil, {}) == nil, 'nobody fights anything else: it stops')
defendPick = nil

-- an attack order from before the kite: the kite is the later word
mira.engaged, mira.target = true, crab
check(choose(oriel, me, nil, { order = shark:getID() }) == crab, 'an attack order on the Shark given before the kite: the Crab')

-- the kill order passes over the kited monster: ALLY_KILL too, so the engine sends no damage spell there
A.setKill(me, shark)
check(A.killTarget(me) == nil and oriel.vars.ALLY_KILL == 0, 'kill order on the kited Shark: no kill target while it is kited (ALLY_KILL 0)')
A.setKill(me, crab, 'last')
check(A.killTarget(me) == crab and oriel.vars.ALLY_KILL == crab:getID() and mira.vars.ALLY_KILL == crab:getID(), 'the next of the order counts')
me.engaged, me.target = true, shark
check(choose(oriel, me, nil, {}) == crab, 'you fight the Shark: the members take the kill target')
me.engaged, me.target = false, nil
A.clearKill(me)

-- a monster beyond the leash is no replacement
F.put(crab, 80, 0)
check(choose(oriel, me, nil, { order = shark:getID() }) == nil, 'another monster beyond the 60 yalm leash: it stops instead')
F.put(crab, 5, 15)

-- switched off: the release's choice (alliance.lua never loads then; here the check in bots.lua is what is off)
on = false
me.engaged, me.target = true, shark
check(choose(oriel, me, nil, {}) == shark, 'alliances switched off: as the release, it assists you on the Shark')
on = true
check(choose(oriel, me, nil, {}) == crab, 'on again: the Crab')

-----------------------------------
-- the Kiting gate by phase
-----------------------------------
check((koten.vars.ALLY_GATES or 0) == 0, 'the kiter has not taken the Shark: no Kiting gate (its swings and nukes draw it)')
local st = states[koten:getID()]
F.put(koten, 12, 10)
shark.target = koten
F.said = {}
M.begin(koten, st, me)
M.run(koten, st, me)
check(koten.vars.ALLY_GATES == A.GATE.KITE and F.heard('I have it, running it on loop'), 'the Shark is on it: the gate holds its damage, and it says it has it')
check((oriel.vars.ALLY_GATES or 0) == 0, 'nobody else is gated')

-----------------------------------
-- the player's word, and a fallen kiter, end the kite
-----------------------------------
check(M.release(me, crab) == false and A.call(koten, 'kite') ~= nil, 'an order on another monster ends nothing')
check(M.release(me, shark) == true and A.call(koten, 'kite') == nil and (koten.vars.ALLY_GATES or 0) == 0, 'an attack or kill order on the Shark ends the kite')
check(choose(oriel, me, nil, {}) == shark, 'and the members may fight it again')

M.CALLS.kite(me, { koten }, { 'loop', target = shark }, { { name = 'koten' } })
check(choose(oriel, me, nil, {}) == crab, 'kited again: left alone')
koten.alive = false
F.said = {}
M.begin(koten, st, me)
check(A.call(koten, 'kite') == nil and F.heard('kite broken'), 'the kiter falls: the kite ends ("kite broken")')
check(choose(oriel, me, nil, {}) == shark, 'and the others may fight it again')
koten.alive = true

F.finish('test_alliance_kite_others')
