-- (2026-12-05, party brain stage 4) bots_chain.lua: skillchains (open / close / hold), magic bursts, a fight that goes
-- badly, 2-hours. Uses the server's own skillchain table (core_skillchain_data.lua).
--   luajit test_bots_chain.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_chain.lua <server root>')
local passed, failed = 0, 0
local function check(c, l, d) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, d ~= nil and ('  -- ' .. tostring(d)) or '', '\n') end end

xi = {}
for _, f in ipairs({ 'core_skillchain', 'core_skillchain_data' }) do
    package.preload['modules/custom/lua/' .. f] = function() return dofile(ROOT .. '/modules/custom/lua/' .. f .. '.lua') end
end
local C = dofile(ROOT .. '/modules/custom/lua/bots_chain.lua')

local FAST_BLADE, BURNING_BLADE, RAGING_AXE, SMASH_AXE = 32, 33, 64, 65
local LIQ, DET, IMP, FUSION = 3, 6, 8, 11

local nextId = 0
local function bot(t)
    nextId = nextId + 1
    local b = { id = nextId, tp = t.tp or 0, job = t.job or 1, hp = t.hp or 100, mp = t.mp or 100, alive = true, recast = t.recast }
    function b:getID() return self.id end
    function b:getTP() return self.tp end
    function b:getMainJob() return self.job end
    function b:getHPP() return self.hp end
    function b:getMPP() return self.mp end
    function b:getMaxMP() return 100 end
    function b:isAlive() return self.alive end
    function b:hasRecast() return self.recast == true end
    return b
end

-- a monster with (or without) a SKILLCHAIN effect: tier 0 = open with props, else the skillchain id
local function mob(sc)
    local m = { hp = 100 }
    function m:getHPP() return self.hp end
    function m:getStatusEffect(id)
        if id ~= 799 or not self.sc then return nil end
        local e = self.sc
        return { getTier = function() return e.tier end, getPower = function() return e.power end,
                 getTimeRemaining = function() return e.left * 1000 end, getDuration = function() return (e.dur or 10) * 1000 end,
                 getStartTime = function() return e.start or 1 end }
    end
    m.sc = sc
    return m
end
local function open(props, age) return { tier = 0, power = props[1] + (props[2] or 0) * 16 + (props[3] or 0) * 256, left = 10 - age, dur = 10 } end

local T = 1000
local sword = C.wsOptions({ FAST_BLADE, BURNING_BLADE })
local axe = C.wsOptions({ RAGING_AXE })
check(#sword == 2 and #axe == 1, 'weapon skills with their properties from the server\'s data')

-- 1. alone (no partner in the party): its usual weapon skill at 1000 TP
local a = bot({ tp = 1000 })
local ws, how = C.decide(a, mob(), {}, {}, sword, BURNING_BLADE, {}, false, false, T)
check(ws == BURNING_BLADE and how == 'alone', 'no partner: its usual weapon skill')
check(C.decide(bot({ tp = 900 }), mob(), {}, {}, sword, BURNING_BLADE, {}, false, false, T) == nil, 'under 1000 TP: nothing')

-- 2. a partner with TP: it opens with the weapon skill that chains best (Burning Blade -> Raging Axe = Fusion)
local partner = bot({ tp = 1200 })
local lh = {}
local formed
ws, how, formed = C.decide(a, mob(), {}, lh, sword, FAST_BLADE, { { bot = partner, ws = axe } }, true, false, T)
check(ws == BURNING_BLADE and how == 'open' and formed == FUSION, 'a partner with TP: it opens with Burning Blade (Fusion with Raging Axe)', ws)

-- 3. a partner without TP yet: it holds; then alone after 25 s, or at 2500 TP
local h = {}
check(C.decide(a, mob(), h, {}, sword, FAST_BLADE, {}, true, false, T) == nil, 'the partner has no TP yet: it holds its TP')
check(C.decide(a, mob(), h, {}, sword, FAST_BLADE, {}, true, false, T + 10) == nil, '... still after 10 s')
ws, how = C.decide(a, mob(), h, {}, sword, FAST_BLADE, {}, true, false, T + 26)
check(ws == FAST_BLADE and how == 'alone', '... alone after 25 s')
local rich = bot({ tp = 2600 })
ws = C.decide(rich, mob(), {}, {}, sword, FAST_BLADE, {}, true, false, T)
check(ws == FAST_BLADE, '... alone at 2500 TP')

-- 4. the fight goes badly: no holding
ws, how = C.decide(a, mob(), {}, {}, sword, FAST_BLADE, {}, true, true, T)
check(ws == FAST_BLADE and how == 'alone', 'the fight goes badly: its weapon skill at once')

-- 5. something open (Liquefaction): too early at 1 s, closed at 4 s with Raging Axe (Fusion)
local c = bot({ tp = 1000 })
check(C.decide(c, mob(open({ LIQ }, 1)), {}, {}, axe, RAGING_AXE, {}, true, false, T) == nil, 'open 1 s ago: too early to close')
ws, how, formed = C.decide(c, mob(open({ LIQ }, 4)), {}, {}, axe, RAGING_AXE, {}, true, false, T)
check(ws == RAGING_AXE and how == 'close' and formed == FUSION, 'open 4 s ago: Raging Axe closes Fusion', formed)
check(C.decide(c, mob(open({ LIQ }, 9.5)), {}, {}, axe, RAGING_AXE, {}, false, false, T) == RAGING_AXE, 'the window nearly shut: no close (alone)')

-- 6. open, and it cannot close it: it waits while a partner might
local d = bot({ tp = 1000 })
check(C.decide(d, mob(open({ DET }, 4)), {}, {}, C.wsOptions({ SMASH_AXE }), SMASH_AXE, { { bot = partner, ws = sword } }, true, false, T) == nil,
    'open, it cannot close, a partner has TP: it waits')

-- 7. one weapon skill at a time
local lock = {}
C.used(partner, lock, T)
check(C.decide(a, mob(), {}, lock, sword, FAST_BLADE, {}, false, false, T + 1) == nil, 'a member\'s weapon skill is landing: wait')
check(C.decide(a, mob(), {}, lock, sword, FAST_BLADE, {}, false, false, T + 3) == FAST_BLADE, '... free again after 2 s')

-- 8. magic bursts: Fusion formed, 8 s left -> fire/light; once per skillchain; not with 3 s left
local m8 = mob({ tier = 2, power = FUSION, left = 8, dur = 9, start = 77 })
local mh = {}
local el, key = C.burst(m8, mh)
check(el and el[1] == 'fire' and el[2] == 'light', 'Fusion: burst fire / light', el and table.concat(el, '/'))
mh.mbKey = key
check(C.burst(m8, mh) == nil, '... once per skillchain')
check(C.burst(mob({ tier = 2, power = FUSION, left = 3, dur = 9, start = 78 }), {}) == nil, '... not with 3 s left')
check(C.burst(mob(open({ LIQ }, 4)), {}) == nil, 'only opened (no skillchain yet): no burst')
local names = C.nukesFor({ 'fire', 'ice' })
check(names[1] == 'fire_iv' and names[2] == 'blizzard_iv' and names[#names] == 'blizzard', 'the nukes to try: best tier first', table.concat(names, ','))

-- 9. a fight that goes badly
local function m(hp, job) local b = bot({ hp = hp, job = job or 1 }) return b end
local tgt = mob(); tgt.hp = 80
check(not C.badFight({ m(90), m(80), m(70, 3) }, { tgt }, 0, tgt, 3), 'one monster, everyone fine: not bad')
local dead = m(0); dead.alive = false
check(not C.badFight({ m(90), dead, m(70, 3) }, { tgt }, 0, tgt, 3), 'a member down, the rest fine: not bad yet')
check(C.badFight({ m(30), dead, m(70, 3) }, { tgt }, 0, tgt, 3), 'a member down and another under 35%: bad')
check(not C.badFight({ m(90), m(70, 3) }, { tgt }, 0, tgt, 3), 'a member away (running back from its Home Point): not bad')
check(not C.badFight({ m(30) }, { tgt }, 0, tgt, 1), 'alone at 30% HP: not yet')
check(C.badFight({ m(20) }, { tgt }, 0, tgt, 1), 'alone at 20% HP, the monster at 80%: bad')
local weak = mob(); weak.hp = 40
check(not C.badFight({ m(20) }, { weak }, 0, weak, 1), 'alone at 20% HP, the monster at 40%: not bad (it wins)')
check(C.badFight({ m(30), m(20), m(70, 3) }, { tgt }, 0, tgt, 3), 'two members under 35%: bad')
local whmDry = m(70, 3); whmDry.mp = 5
check(C.badFight({ m(30), m(80), whmDry }, { tgt }, 0, tgt, 3), 'healer out of MP and someone low: bad')
check(not C.badFight({ m(90), m(80), m(70, 3) }, { tgt, mob(), mob() }, 0, tgt, 3), 'two adds awake, the target fresh, nobody hurt: not bad yet')
check(C.badFight({ m(30), m(80), m(70, 3) }, { tgt, mob(), mob() }, 0, tgt, 3), 'two adds awake, the target fresh, someone under 35%: bad')
check(not C.badFight({ m(30), m(80), m(70, 3) }, { tgt, mob(), mob() }, 2, tgt, 3), '... asleep: not bad')
check(not C.badFight({ m(90), m(80), m(70, 3) }, { tgt, mob() }, 0, tgt, 3), 'the Lisalienrine case (two goblins, nobody hit): not bad')

-- 10. 2-hours
local war = bot({ job = 1 })
local st = {}
check(C.twoHour(war, st, false, 0, T) == nil, '2-hour: not when the fight goes well')
check(C.twoHour(war, st, true, 0, T) == 16, 'a Warrior: Mighty Strikes when it goes badly')
C.twoHourUsed(st, T)
check(C.twoHour(war, st, true, 0, T + 60) == nil, '... not again for 2 hours')
local whm = bot({ job = 3 })
check(C.twoHour(whm, {}, true, 1, T) == nil and C.twoHour(whm, {}, true, 2, T) == 18, 'a White Mage: Benediction with 2+ members low')
check(C.twoHour(bot({ job = 7, hp = 80 }), {}, true, 0, T) == nil and C.twoHour(bot({ job = 7, hp = 30 }), {}, true, 0, T) == 22,
    'a Paladin: Invincible when it is low itself')
check(C.twoHour(bot({ job = 4, mp = 5 }), {}, true, 0, T) == 19, 'a Black Mage: Manafont (out of MP is fine)')
check(C.twoHour(bot({ job = 1, recast = true }), {}, true, 0, T) == nil, 'the server says it is not back yet: no')
check(C.twoHour(bot({ job = 13 }), {}, true, 0, T) == nil, 'a Ninja never (Mijin Gakure kills it)')

-- 11. tactics: Divine Seal, Provoke by the tank, Defender, Convert; recasts; support jobs
local function jb(job, lvl, sub, slvl, hp, mp)
    local b = bot({ job = job, hp = hp or 100, mp = mp or 100 })
    b.lvl, b.sjob, b.slvl = lvl, sub or 0, slvl or 0
    function b:getMainLvl() return self.lvl end
    function b:getSubJob() return self.sjob end
    function b:getSubLvl() return self.slvl end
    return b
end
local th = {}
check(C.tactic(jb(3, 20), th, { low = 1 }, T) == 74, 'a WHM 20: Divine Seal when a member is under 35%')
check(C.tactic(jb(3, 20), th, { low = 1 }, T + 60) == nil, '... not again within its 10 minutes')
check(C.tactic(jb(3, 12), {}, { low = 1 }, T) == nil, 'a WHM 12 has no Divine Seal yet (15)')
check(C.tactic(jb(3, 20), {}, { low = 0 }, T) == nil, '... nobody low: no Divine Seal')
check(C.tactic(jb(7, 30, 1, 15), {}, { isTank = true, onOther = true }, T) == 35, 'a PLD/WAR tank: Provoke when the monster is on someone else')
check(C.tactic(jb(7, 30, 1, 15), {}, { isTank = false, onOther = true }, T) == nil, '... not when it is not the tank')
check(C.tactic(jb(1, 30, 0, 0, 40), {}, { isTank = true }, T) == 33, 'a WAR tank at 40% HP: Defender')
check(C.tactic(jb(5, 40, 0, 0, 90, 10), {}, {}, T) == 83, 'a RDM 40 out of MP, HP fine: Convert')
check(C.tactic(jb(4, 20), {}, { bad = true }, T) == 75, 'a BLM when it goes badly: Elemental Seal')

io.write(string.format('%d passed, %d failed\n', passed, failed))
if failed > 0 then os.exit(1) end
