-----------------------------------
-- (2026-12-26, Discord Dragus "Puller walks past close mobs to pull another") the puller comes home with its monster and two links. The
-- links stood nearer the camp and get there first: the tank took one of them, and kept it when the player went for the pulled one.
-- Run on campTarget and planTarget, cut out of bots.lua, with the stand-ins of test_alliance_plain_fights.lua (its set-up part).
--   luajit test_v2_camp_links.lua <server root> [another bots.lua, to compare with]
-----------------------------------
local root = assert(arg[1], 'usage: test_v2_camp_links.lua <server root> [bots.lua]')
local f = assert(io.open(root .. '/modules/custom/tests/test_alliance_plain_fights.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
base = base:sub(1, assert(base:find('\nlocal crab, orc, bat = ', 1, true), 'the set-up part was not found'))
if arg[2] then
    base = base:gsub("readAll%(root %.%. '/modules/custom/lua/bots%.lua'%)", function() return string.format('readAll(%q)', arg[2]) end)
end

local body = [==[
local red, yellow, other = monster('Red Crawler', 18), monster('Yellow Crawler', 8), monster('Beetle', 12)
local puller = F.character(21000003, 'Pully', 6, true)
local pullerHp = 100
puller.getGambitsEnabled = function() return true end
puller.getNotorietyList = function() return hate[puller] or {} end
puller.getHPP = function() return pullerHp end
for _, m in ipairs({ red, yellow, other }) do
    m.isEngaged = function() return m.target ~= nil end
end
states[puller:getID()] = { mode = 'follow' }
F.party(me, oriel, mira, puller)
xi.bots.campTank = function(e) return e == oriel end
xi.v2.member.isCampPuller = assert(loadfile(root .. '/modules/custom/v2/member.lua'))().isCampPuller
me.hasClaim = function(_, m) return m == red end

for _, withPlans in ipairs({ false, true }) do
    local how = withPlans and ' (plans)' or ''
    -- the pull on its way in: red 18 yalms out, its link 8 yalms from camp, both after the puller
    local function pull()
        plans = withPlans
        fresh()
        pullerHp = 100
        F.put(puller, 6, 0)
        F.put(red, 18, 0)
        F.put(yellow, 8, 0)
        F.put(other, 12, 0)
        red.alive, yellow.alive, other.alive = true, true, true
        red.target, yellow.target, other.target = puller, puller, nil
        onParty, hate = { red, yellow }, { [puller] = { red, yellow } }
        F.clock = F.clock + 100
        camp = { zone = 100, x = 0, y = 0, z = 0, fight = 20, state = 'pulling', targetEnt = red, pullStart = F.clock, pullerBot = puller:getID() }
    end

    pull()
    check(fights(oriel) == nil, 'the link is first at camp: the tank leaves it' .. how)
    check(fights(mira) == nil, 'and so do the others' .. how)
    F.clock = F.clock + 2
    F.put(red, 9, 0)
    F.put(yellow, 3, 0)
    check(fights(oriel) == red, 'the pulled one has come in, the link is nearer: the tank takes the pulled one' .. how)
    engage(oriel, red)
    camp.state, me.vars.SQUAD_CAMP_FOCUS = 'fighting', red:getTargID()
    check(fights(oriel) == red and fights(mira) == red, 'the puller is home: everyone on the pulled one' .. how)
    engage(oriel, nil)
    red.alive, red.target, me.vars.SQUAD_CAMP_FOCUS = false, nil, nil
    onParty = { yellow }
    F.clock = F.clock + 6
    check(fights(oriel) == yellow, 'it is dead: then the link' .. how)

    pull()
    yellow.target, hate = mira, { [puller] = { red }, [mira] = { yellow } }
    check(fights(oriel) == yellow, 'a link on the healer is taken at once' .. how)

    pull()
    red.target, yellow.target, hate = mira, mira, { [mira] = { red, yellow } }
    check(fights(oriel) == yellow, 'both turn on the healer: she is not the puller, defend at once' .. how)

    pull()
    camp.pullerBot, camp.puller, puller.vars.SQUAD_ID = nil, 7, 7
    check(fights(oriel) == nil, 'a Classic puller also waits for the incoming target' .. how)
    red.target, yellow.target, hate = mira, mira, { [mira] = { red, yellow } }
    check(fights(oriel) == yellow, 'a Classic pull turning on the healer needs help immediately' .. how)
    puller.vars.SQUAD_ID = nil

    pull()
    engage(mira, yellow)
    check(fights(oriel) == nil, 'another member targeting a link does not make the tank abandon the incoming pull' .. how)
    F.put(red, 9, 0)
    check(fights(oriel) == red, 'the incoming target is still first when it reaches camp' .. how)

    pull()
    engage(oriel, yellow)
    check(fights(mira) == nil, 'party assist respects the waiting link' .. how)

    -- A caster at a forward mark can see both enemies before either
    -- reaches the puller's camp. Its mark does not move that camp.
    pull()
    local outside = camp
    camp = { zone = 100, x = 12, y = 0, z = 0, fight = 20, pullCamp = outside }
    states[mira:getID()].markCamp = camp
    check(fights(mira) == nil, 'the marked caster waits for arrival at the real camp' .. how)
    check(not xi.bots.fightOnTarget(oriel, me, camp, true), 'defense at the forward mark also waits' .. how)
    engage(puller, red)
    check(fights(mira) == nil, 'the puller swinging does not trigger alliance assist from the mark' .. how)
    engage(puller, nil)
    F.put(red, 9, 0)
    check(fights(mira) == red, 'the marked caster joins on arrival at the real camp' .. how)
    check(xi.bots.fightOnTarget(oriel, me, camp, true) == red, 'defense takes the arrived pull before the link' .. how)

    pull()
    other.target = mira
    onParty, hate = { red, yellow, other }, { [puller] = { red, yellow }, [mira] = { other } }
    check(xi.bots.fightOnTarget(oriel, me, camp, true) == other, 'waiting for a link preserves defense against a separate attacker' .. how)

    pull()
    other.target = mira
    onParty, hate = { red, yellow, other }, { [puller] = { red, yellow }, [mira] = { other } }
    check(fights(oriel) == other, 'the link waits, another monster on the healer does not' .. how)

    pull()
    pullerHp = 30
    check(fights(oriel) == yellow, 'the puller is badly hurt: help at once' .. how)

    pull()
    check(fights(oriel) == nil, '(it waits)' .. how)
    F.clock = F.clock + 9
    check(fights(oriel) == yellow, 'the pulled one never comes: after 8 seconds the link is taken' .. how)

    pull()
    engage(me, yellow)
    check(fights(oriel) == yellow, 'you go for the link yourself: so does the party' .. how)
    engage(me, nil)

    pull()
    camp.state, camp.targetEnt = 'idle', nil
    check(fights(oriel) == yellow, 'no pull on its way: as before' .. how)

    pull()
    red.target = nil
    onParty, hate = { yellow }, { [puller] = { yellow } }
    check(fights(oriel) == yellow, 'the puller has not reached its monster and brings something else: as before' .. how)
end

F.finish('test_v2_camp_links')
]==]
assert((loadstring or load)(base .. body, '=test_v2_camp_links'))()
