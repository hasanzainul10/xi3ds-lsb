-----------------------------------
-- (2026-12-17, the "plain meaning" audit) What Stop, Join fights, Defend the party, an attack and the camp's Fight radius say is what
-- the members do, for a player who uses plans. Run on the tick's choice, the stop, the end of an attack and the camp's target, cut
-- out of bots.lua, on the real alliance.lua and alliance_marks.lua (alliance_marks_fixture.lua). Each check is a player's sentence.
-- The last part: the same without plans is the release's way.
--   luajit test_alliance_plain_fights.lua <server root>
-----------------------------------
local root = assert(arg[1], 'usage: test_alliance_plain_fights.lua <server root>')
local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
local check, A, M = F.check, F.A, F.M

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local src = readAll(root .. '/modules/custom/lua/bots.lua')
local function part(from, to)
    local a = assert(src:find(from, 1, true), 'not found: ' .. from)
    local b = assert(src:find(to, a + 1, true), 'not found: ' .. to)
    return src:sub(a, b - 1)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

local states, camp, plans = {}, nil, true
xi.v2 = { party = { alliancesOn = function() return true end, campInfo = function() return camp end }, member = { cardOf = function() return nil end } }
xi.bots.state = function(id) return states[id] end
xi.alliance.calls =
{
    plansFor = function() return plans end,
    ENGAGE = { default = 20 },
    planValue = function(bot, _, key) return plans and A.call(bot, key) or nil end,
    value = function() return nil end,
}

local code = table.concat({
    part('local CAMP_FIGHT = 20', '-- what to fight at camp'),
    part('xi.bots.ORDER_LEASH, xi.bots.ORDER_STALE', '-- (2026-12-06, parity audit gap 5) its gambit engine holds'),
    part('local function campTarget(', '-- its own spot around the camp'),
    part('xi.bots.campTank = function', '-- true: this turn the tank'),
    part('xi.bots.CHOICE = 5', '-- (alliances, 2026-12-14, soak: with sleep rows'),
    part('xi.bots.raiseWait = function', '-- a member of the player\'s party (a character or a squad mate) by id'),
    part('xi.bots.stayOrFollow = function', '-- (2026-12-14, the owner: each "pt2 stay"'),
    'return function(bot, leader, camp, st)\n',
    part('        local target = xi.bots.orderedTarget(leader)', '        -- (2026-12-06, parity audit) the squad\'s skillchain wait'),
    '\n        return target\nend',
})
assert(loadstring(src:match('(xi%.bots%.mobByTargid = function.-\nend\n)'), '=bots.lua mobByTargid'))() -- (2026-12-23) the lookup by targid
local choose = compile(code, 'bots.lua what it fights')()

-- you; Oriel (PLD), Mira (WHM, stays back)
local me = F.character(1, 'Player', 1, false)
local oriel, mira = F.character(21000001, 'Oriel', 7, true), F.character(21000002, 'Mira', 3, true)
for _, e in ipairs({ oriel, mira }) do
    e.getGambitsEnabled = function() return true end
    states[e:getID()] = { mode = 'follow' }
end

me.getYPos = function() return 0 end
F.party(me, oriel, mira)
A.register(me, oriel, 1)
A.register(me, mira, 1)
A.ensure(me)
local onParty, hate = {}, {}
for _, e in ipairs({ me, oriel, mira }) do
    e.getNotorietyList = function() return hate[e] or {} end
end

SquadPartyFoes = function(_, x, _, z, radius)
    local n, best, bestD = 0, nil, nil
    for _, foe in ipairs(onParty) do
        local d = (foe.x - x) ^ 2 + (foe.z - z) ^ 2
        if foe.alive and d <= radius * radius then
            n = n + 1
            if bestD == nil or d < bestD then
                best, bestD = foe, d
            end
        end
    end

    return n, best ~= nil and best:getName() or '', best ~= nil and best:getTargID() or 0
end

local count = 0
local function monster(name, x)
    count = count + 1
    local mob = F.monster(0x1000000 + 100 * 4096 + count, name)
    local targid = count
    mob.touched = 0
    mob.getTargID = function() return targid end
    mob.getCE = function() return mob.touched end
    mob.getVE = function() return 0 end
    F.put(mob, x, 0)
    return mob
end

local function engage(e, mob)
    e.engaged, e.target = mob ~= nil, mob
end

local function fights(e)
    local st = states[e:getID()]
    local target = choose(e, me, camp, st)
    return target ~= nil and target.alive and xi.bots.fightsNow(st, target) and target or nil
end

local function bothFight(mob)
    return fights(oriel) == mob and fights(mira) == mob
end

-- the party chat words, as bots.lua's partyOrder gives them to each member
local function stop()
    for _, e in ipairs({ oriel, mira }) do
        local st = states[e:getID()]
        st.order = nil
        xi.bots.stopMember(me, e, st)
    end
end

local function attack(mob, who)
    for _, e in ipairs(who or { oriel, mira }) do
        local st = states[e:getID()]
        st.order, st.stopped = mob:getID(), nil
    end
end

-- !squad attack, as squad.lua writes it (the three values without plans, or for Classic mates) and bots.lua's squadOrder gives it
local function squadAttack(mob, classic)
    if classic or not plans then
        me.vars.SQUAD_ATTACK_TARGET, me.vars.SQUAD_ATTACK_ZONE, me.vars.SQUAD_ATTACK_SEEN = mob:getTargID(), 100, F.clock
    end

    xi.bots.newSquadAttack(me, mob)
end

local function fresh()
    engage(me, nil)
    engage(oriel, nil)
    engage(mira, nil)
    me.alive, me.vars, camp, onParty, hate = true, {}, nil, {}, {}
    for _, e in ipairs({ oriel, mira }) do
        states[e:getID()] = { mode = 'follow' }
        F.put(e, 0, 0)
        for _, key in ipairs({ 'engage', 'defend', 'assist', 'to', 'engagedist' }) do
            A.clearCall(me, { e }, key)
        end
    end

    A.setCall(me, { oriel, mira }, 'engage', 1)
    A.setCall(me, { oriel, mira }, 'defend', 'on')
end

local crab, orc, bat = monster('Crab', 5), monster('Orc', 8), monster('Bat', 10)

-----------------------------------
-- (2026-12-17, soak of round 2) two monsters on the party, an order that ended: one choice, kept for some seconds
-----------------------------------
fresh()
crab.target, orc.target = oriel, oriel
onParty = { crab, orc }
check(bothFight(crab), 'two on the party: the nearest')
F.put(crab, 9, 0)
check(bothFight(crab), 'the other one is nearer now: they keep their choice')
F.clock = F.clock + 2
F.put(crab, 5, 0)
F.put(orc, 2, 0)
check(bothFight(crab), '... two seconds later too')
F.clock = F.clock + 6
check(bothFight(orc), 'nobody fights it yet after some seconds: they look again')
orc.alive = false
check(bothFight(crab), 'it dies: the other one at once')
orc.alive = true
F.put(orc, 8, 0)
-- one of them slept by the group, and awake again
fresh()
crab.target, orc.target = oriel, me
onParty = { crab, orc }
check(bothFight(crab), '(the crab)')
xi.effect.SLEEP_I, xi.effect.SLEEP_II, xi.effect.LULLABY = xi.effect.SLEEP_I or 2, xi.effect.SLEEP_II or 19, xi.effect.LULLABY or 193
crab.vars.ALLY_SLEPT, crab.effects[xi.effect.SLEEP_I] = 1, true
engage(me, nil)
engage(oriel, crab)
engage(mira, orc)
check(fights(oriel) == orc, 'the sleepers put it to sleep: the one another member fights, at once')
engage(oriel, nil)
engage(mira, nil)
crab.vars.ALLY_SLEPT, crab.effects[xi.effect.SLEEP_I] = nil, nil
check(fights(oriel) == orc, 'it wakes: no jump back')
engage(me, crab)
check(fights(oriel) == crab, 'I engage one: mine, at once')

-- A PLD assigned Tank finishes the pull. No-one has engaged a new foe.
-- The nearer Soldier Crawler is asleep, without an alliance duty mark.
do
    fresh()
    local down = monster('Fallen', 2)
    local asleep = monster('Soldier_Crawler', 4)
    local awake = monster('Soldier_Crawler', 8)
    down.alive = false
    engage(oriel, down)
    asleep.target, awake.target = me, me
    onParty, hate[me] = { asleep, awake }, { asleep, awake }
    oriel.vars.SQUAD_ROLE = 1
    local prior = me.hasClaim
    me.hasClaim = function(_, other) return other == awake end
    asleep.effects[xi.effect.SLEEP_I] = true
    check(fights(oriel) == awake, 'PLD after kill selects the awake claimed crawler before the owner draws')
    engage(oriel, asleep)
    states[oriel:getID()].pick = nil
    check(fights(oriel) == awake, 'PLD leaves a sleeping crawler already selected')
    attack(asleep, { oriel })
    check(fights(oriel) == asleep, 'explicit attack order retains its named crawler')
    me.hasClaim, oriel.vars.SQUAD_ROLE = prior, 0
    fresh()
end
crab.target, orc.target = nil, nil

-----------------------------------
-- Stop
-----------------------------------
fresh()
engage(me, crab)
onParty = { crab }
check(bothFight(crab), 'Join "when I engage": I fight, they fight')
stop()
F.clock = F.clock + 5
check(bothFight(nil), 'Stop: they stay out while I fight on (they were back after a second)')
F.clock = F.clock + 600
check(bothFight(nil), 'Stop: ten minutes later too, though Defend the party is on (it held 30 seconds)')
onParty = { crab, orc }
orc.target = mira
check(bothFight(nil), 'Stop: nor do they take one that attacks a member')
attack(orc)
check(bothFight(orc), 'an attack order ends the stop')
fresh()
engage(me, crab)
stop()
check(bothFight(nil), 'Stop again')
engage(me, nil)
check(bothFight(nil), 'I put my weapon away: still stopped')
engage(me, crab)
check(bothFight(crab), 'I engage again: they join, as Join says')
fresh()
stop()
check(bothFight(nil), 'Stop with my weapon away')
engage(me, crab)
check(bothFight(crab), 'and I engage: they join')
fresh()
engage(me, crab)
stop()
fights(oriel)
F.zone.id = 101
for _, e in ipairs({ me, oriel, mira, crab }) do
    e.zone = 101
end

check(fights(oriel) == crab, 'another area: the stop of the last one is over')
F.zone.id = 100
for _, e in ipairs({ me, oriel, mira, crab }) do
    e.zone = 100
end

fresh()
engage(me, crab)
stop()
camp = { x = 0, z = 0, zone = 100, fight = 20 }
onParty = { crab }
check(bothFight(nil), 'Stop at a camp: the camp does not send them back either')
xi.bots.endStop(me)
check(bothFight(crab), 'the camp\'s Start (or a pull I order) ends the stop')

-----------------------------------
-- Join fights: one row, three values
-----------------------------------
local function joins(value, who)
    A.setCall(me, who or { oriel, mira }, 'assist', value == 'order' and 'off' or 'on')
    A.setCall(me, who or { oriel, mira }, 'defend', value == 'defend' and 'on' or 'off')
end

local function attacks(mob, member)
    mob.target = member
    onParty[#onParty + 1] = mob
    hate[member] = hate[member] or {}
    table.insert(hate[member], mob)
end

-- with me, or if attacked
fresh()
crab.target, orc.target = nil, nil
engage(me, crab)
check(bothFight(crab), '"With me, or if attacked": I engage, they join')
engage(me, nil)
check(bothFight(nil), '... I put my weapon away and nothing attacks: nothing')
attacks(orc, mira)
check(bothFight(orc), '... the Orc attacks Mira while I fight nothing: they fight it')
engage(me, crab)
check(bothFight(crab), '... I fight the Crab as well: mine first')

-- with me only
fresh()
joins('me')
attacks(orc, mira)
check(bothFight(nil), '"With me only": the Orc on Mira is ignored, I can run on with a train')
engage(me, crab)
check(bothFight(crab), '... I engage: they join')
engage(oriel, orc)
check(fights(oriel) == crab, '... and leave what they were on for mine')
engage(oriel, nil)
engage(me, nil)
check(bothFight(nil), '... I stop: they stop')
me.alive = false
check(bothFight(orc), '... I have fallen: they fight what is on the party, I cannot engage now')

-- on my order
fresh()
joins('order')
attacks(orc, mira)
engage(me, crab)
check(bothFight(nil), '"On my order": neither mine nor the one on Mira')
A.setKill(me, crab, 1)
check(bothFight(nil), '... a primary target starts nothing either')
A.clearKill(me)
me.alive = false
engage(me, nil)
check(bothFight(nil), '... nor when I have fallen')
me.alive = true
attack(orc)
check(bothFight(orc), '... an attack order does')

-- a party of its own value, the same at a camp and at a mark
fresh()
joins('order', { mira })
engage(me, crab)
check(fights(oriel) == crab and fights(mira) == nil, 'each member by its own value')
camp = { x = 0, z = 0, zone = 100, fight = 20 }
check(fights(oriel) == crab and fights(mira) == nil, '... at a camp too')
joins('me')
engage(me, nil)
attacks(orc, mira)
me.vars.SQUAD_CAMP_FOCUS = orc:getTargID()
me.vars.SQUAD_ATTACK_TARGET, me.vars.SQUAD_ATTACK_ZONE, me.vars.SQUAD_ATTACK_SEEN = orc:getTargID(), 100, F.clock -- (written for a Classic mate)
check(bothFight(nil), '"With me only" at a camp: what the puller brings waits until I engage')
joins('defend')
check(bothFight(orc), '"With me, or if attacked" at a camp: they take what the puller brings')
camp = nil

-----------------------------------
-- Engage distance: the furthest they go, from their mark, the camp, else me
-----------------------------------
fresh()
F.put(me, 0, 0)
F.put(crab, 25, 0)
crab.target = nil
engage(me, crab)
check(bothFight(nil), 'Engage distance 20: my monster 25 yalms from me waits until it is nearer')
A.setCall(me, { oriel }, 'engagedist', 30)
check(fights(oriel) == crab and fights(mira) == nil, '... Oriel, with 30, goes')
attack(crab)
check(bothFight(crab), '... an attack order goes further')
fresh()
F.put(crab, 5, 0)
F.put(orc, 45, 0)
F.put(mira, 12, 0)
attacks(orc, mira)
check(bothFight(orc), 'one that shoots from 45 at Mira, who stands within the distance, is fought')
F.put(mira, 40, 0)
check(bothFight(nil), '... not when she stands 40 yalms off herself')
F.put(mira, 0, 0)
F.put(orc, 15, 0)
check(fights(oriel) == orc, '(it is within 20)')
engage(oriel, orc)
F.put(orc, 33, 0)
F.put(mira, 33, 0)
check(fights(oriel) == orc, 'the one it fights is fought until it is dead, also when it goes further')
F.put(orc, 65, 0)
check(fights(oriel) == nil, '... within the 60 yalms orders reach')
engage(oriel, nil)
-- a mark: from the mark, not from me, and one number
F.put(orc, 8, 0)
F.put(mira, 0, 0)
fresh()
F.put(me, 50, 0)
F.put(crab, 45, 0)
engage(me, crab)
local st = states[oriel:getID()]
st.markCamp = { x = 0, z = 0, fight = 8 }
check(choose(oriel, me, st.markCamp, st) == nil, 'at a mark: my fight 45 yalms from the mark is not theirs (it was up to 60)')
F.put(crab, 18, 0)
check(choose(oriel, me, st.markCamp, st) == crab, '... 18 yalms from it is')
F.put(me, 0, 0)
F.put(crab, 5, 0)
-- one the puller is bringing
fresh()
camp = { x = 0, z = 0, zone = 100, fight = 20, state = 'pulling', targetEnt = orc }
F.put(orc, 15, 0)
attacks(orc, oriel)
check(fights(mira) == nil, 'a monster being pulled is left alone until it is at the camp')
F.put(orc, 8, 0)
check(fights(mira) == orc, '... then they take it')

-----------------------------------
-- an attack order
-----------------------------------
fresh()
attack(orc)
check(bothFight(orc), 'Attack: they fight it while I fight nothing')
engage(me, crab)
check(bothFight(orc), '... I engage another monster: they stay on it until it is dead')
engage(me, bat)
check(bothFight(orc), '... and another')
attack(crab, { oriel })
check(fights(mira) == orc and fights(oriel) == crab, '"Oriel attack" another: each on its own')
orc.alive = false
check(fights(mira) == bat and states[mira:getID()].order == nil, 'it is dead: back to Join fights, which means mine now')
orc.alive = true
attack(orc)
xi.bots.stayOrFollow(oriel, states[oriel:getID()], 'follow')
check(fights(oriel) == bat and fights(mira) == orc, 'Follow ends it for the one who follows')
F.put(orc, 70, 0)
check(fights(mira) == bat, 'out of reach (60): over')
F.put(orc, 8, 0)

-- !squad attack
fresh()
squadAttack(orc)
check(bothFight(orc), '!squad attack: the same order')
engage(me, crab)
check(bothFight(orc), '... with the same end')
states[oriel:getID()].order = nil
xi.bots.stopMember(me, oriel, states[oriel:getID()])
check(fights(oriel) == nil and fights(mira) == orc, 'Oriel stop: Mira fights on')
states[oriel:getID()].stopped = nil
check(fights(oriel) == crab, 'the stop taken back (its x in In force): not to the old target, to mine')
squadAttack(orc)
check(bothFight(orc), 'a new !squad attack on the same monster: both')
-- (review) it is the same order as "attack" in party chat, ended by the same things
for _, e in ipairs({ oriel, mira }) do
    xi.bots.stayOrFollow(e, states[e:getID()], 'follow')
end

check(bothFight(crab), '!squad attack, then Follow: over, mine counts again')
squadAttack(orc)
attack(crab)
check(bothFight(crab), '!squad attack, then Attack on another: the new one')
crab.alive = false
engage(me, nil)
check(bothFight(nil), '... it is dead: not back to the first')
crab.alive = true
squadAttack(orc, true)
for _, e in ipairs({ oriel, mira }) do
    xi.bots.stayOrFollow(e, states[e:getID()], 'follow')
end

check(bothFight(nil), 'with a Classic mate out (he reads your order himself): Follow ends it for the others too')

-- beyond the camp
fresh()
camp = { x = 0, z = 0, zone = 100, fight = 10 }
F.put(orc, 45, 0)
attack(orc)
check(bothFight(orc), 'Attack with a camp on: they go for it 45 yalms away')
orc.alive = false
check(bothFight(nil), '... it is dead: the camp has them again')
orc.alive = true
F.put(orc, 8, 0)

-----------------------------------
-- I have fallen far from them
-----------------------------------
fresh()
me.alive = false
F.put(mira, 30, 0)
F.put(oriel, 30, 0)
F.put(orc, 32, 0)
attacks(orc, mira)
check(bothFight(orc), 'I lie 30 yalms away: the Engage distance counts from themselves, they fight the Orc on Mira')
me.alive = true
check(bothFight(nil), '... I stand there again: it counts from me')
F.put(orc, 8, 0)

-----------------------------------
-- how long a fallen member waits
-----------------------------------
fresh()
xi.alliance.calls.RAISE_WAIT = { default = 3 }
check(xi.bots.raiseWait(oriel, me) == 180, 'no row: 3 minutes for a Raise, also when nobody near can cast one')
A.setCall(me, { oriel }, 'raisewait', 10)
check(xi.bots.raiseWait(oriel, me) == 600 and xi.bots.raiseWait(mira, me) == 180, 'Wait for Raise 10 for Oriel: ten minutes')
-- (2026-12-20, the owner) "Don't wait": 0 minutes stays 0, not the default
A.setCall(me, { oriel }, 'raisewait', 0)
check(xi.bots.raiseWait(oriel, me) == 0, 'Wait for Raise 0 for Oriel: no wait (kept as 0, not the default)')
check(src:find('local wait = leader and (xi.bots.raiseWait(bot, leader) or (', 1, true) ~= nil, '(the dead branch takes it with "or": a 0 stands)')
A.setCall(me, { oriel }, 'raisewait', 10)
local coming = false
SquadRaiseComing = function(member) return member == oriel and coming end
check(not xi.bots.raiseNear(oriel, me, false), 'no Raise in sight: its time runs')
check(xi.bots.raiseNear(oriel, me, true), 'a Raise is offered: it does not go to its Home Point')
coming = true
check(xi.bots.raiseNear(oriel, me, false) and not xi.bots.raiseNear(mira, me, false), 'nor while one is being cast on it')
check(src:find('if xi.bots.raiseNear(bot, leader, okR and offered, st) then\n            wait = math.huge', 1, true) ~= nil, '(asked before it goes)')

-----------------------------------
-- (2026-12-22, Discord tealeah_ / FalconX51 "WHM casting Dia on adds") the party on one monster, and on yours when you engage it
-----------------------------------
local bram = F.character(21000003, 'Bram', 1, true)
bram.getGambitsEnabled = function() return true end
bram.getNotorietyList = function() return hate[bram] or {} end
states[bram:getID()] = { mode = 'follow' }
F.party(me, oriel, mira, bram)
A.register(me, bram, 1)
A.setCall(me, { bram }, 'engage', 1)
A.setCall(me, { bram }, 'defend', 'on')
local function adds()
    fresh()
    states[bram:getID()] = { mode = 'follow' }
    engage(bram, nil)
    oriel.vars.SQUAD_ROLE = 1 -- (the Tank)
    F.put(crab, 5, 0)
    F.put(orc, 8, 0)
    F.put(bat, 10, 0)
    for _, mob in ipairs({ crab, orc, bat }) do
        mob.alive = true
        attacks(mob, oriel)
    end
end

adds()
engage(bram, bat)
check(fights(mira) == bat, 'three on the party, Bram fights the Bat: Mira too, not the nearest')
check(fights(oriel) == crab, '... the Tank takes the nearest')
adds()
engage(oriel, orc)
engage(bram, bat)
check(fights(mira) == bat, 'the Tank on one, Bram on another: Mira goes with Bram')
adds()
engage(oriel, orc)
check(fights(mira) == orc, 'only the Tank fights: Mira fights with the Tank')
adds()
states[bram:getID()].order = bat:getID()
engage(bram, bat)
check(fights(mira) == crab, 'Bram has his own order: Mira does not follow it')
adds()
states[bram:getID()].markHold = true
engage(bram, bat)
check(fights(mira) == crab, 'Bram holds a place of his own: nor there')
adds()
states[mira:getID()].markHold = true
engage(bram, bat)
check(fights(mira) == crab, 'Mira holds a place of her own: the nearest')
adds()
F.put(bat, 40, 0)
engage(bram, bat)
check(fights(mira) == crab, 'the one Bram fights is beyond the Engage distance: not that one')

adds()
engage(oriel, orc)
engage(mira, crab)
engage(bram, crab)
check(fights(mira) == crab, 'I fight nothing: Mira keeps hers')
engage(me, bat)
check(fights(mira) == bat and fights(bram) == bat, 'I engage the Bat: they leave theirs for mine')
check(fights(oriel) == orc, '... the Tank keeps its own')
states[mira:getID()].markHold = true
check(fights(mira) == crab, '... and so does one that holds a place of its own')
states[mira:getID()].markHold = nil
F.put(bat, 40, 0)
check(fights(mira) == crab, '... mine is beyond the Engage distance: they stay')
F.put(bat, 10, 0)
bat.vars.ALLY_SLEPT, bat.effects[xi.effect.SLEEP_I] = 1, true
check(fights(mira) == crab, 'the group put mine to sleep: nobody leaves an awake one to wake it')
bat.vars.ALLY_SLEPT, bat.effects[xi.effect.SLEEP_I] = nil, nil
camp = { x = 0, z = 0, zone = 100, fight = 20 }
check(fights(mira) == bat and fights(oriel) == orc, 'the same at a camp')
camp = nil
oriel.vars.SQUAD_ROLE = nil
engage(bram, nil)
for _, mob in ipairs({ crab, orc, bat }) do
    mob.target = nil
end

F.party(me, oriel, mira)

-----------------------------------
-- without plans: the release's way
-----------------------------------
plans = false
-- (2026-12-19, Discord Jaymz) a Raise on its way holds it without plans too; the rest is in test_discord_1219.lua
check(xi.bots.raiseNear(oriel, me, false), 'no plans: not to the Home Point under a Raise being cast')
coming = false
check(not xi.bots.raiseNear(oriel, me, false), 'no plans, no Raise: the Home Point as in the release')
check(xi.bots.raiseWait(oriel, me) == nil, 'no plans: the times of the release (180 and 30 seconds)')
fresh()
F.put(orc, 8, 0)
F.put(mira, 0, 0)
engage(me, crab)
for _, e in ipairs({ oriel, mira }) do
    check(not xi.bots.stopMember(me, e, states[e:getID()]), 'no plans: the stop is the 30 seconds of the release')
end

check(bothFight(crab), 'no plans: back on my target')
attack(orc)
check(bothFight(orc), 'no plans: an attack stands while I fight another monster')
states[oriel:getID()].order, states[mira:getID()].order = nil, nil
camp = { x = 0, z = 0, zone = 100, fight = 5 }
squadAttack(orc)
check(bothFight(crab), 'no plans: !squad attack at a camp only within its reach')

F.finish('test_alliance_plain_fights')
