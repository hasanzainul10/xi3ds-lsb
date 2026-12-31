-- Your squad fights on when you fall (2026-12-12, the owner: "I ran in, died, my mates stopped fighting"), run on the real code:
-- xi.bots.orderedTarget, xi.bots.fightOnTarget and the bot tick's choice of what to fight are cut out of bots.lua.
--   luajit test_bots_fight_on_fallen.lua <server root>
local root = assert(arg[1], 'usage: test_bots_fight_on_fallen.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local f = assert(io.open(root .. '/modules/custom/lua/bots.lua', 'rb'))
local src = f:read('*a'):gsub('\r\n', '\n')
f:close()

local function cut(from, to, name)
    local a = assert(src:find(from, 1, true), name .. ': start not found')
    local b = assert(src:find(to, a, true), name .. ': end not found')
    return src:sub(a, b - 1)
end

local zone = 139
local mobs, onParty = {}, {}
local function distance(a, b)
    return math.sqrt((a.pos.x - b.pos.x) ^ 2 + (a.pos.z - b.pos.z) ^ 2)
end

local function being(x)
    local e = { pos = { x = x, y = 0, z = 0 }, alive = true, engaged = false, vars = {}, chars = {} }
    e.getID = function() return 7 end
    e.setCharVar = function(_, k, v) e.chars[k] = v end
    e.getPos = function() return e.pos end
    e.isAlive = function() return e.alive end
    e.isEngaged = function() return e.engaged end
    e.getTarget = function() return e.target end
    e.checkDistance = function(_, o) return distance(e, o) end
    e.getZoneID = function() return zone end
    e.getLocalVar = function(_, k) return e.vars[k] or 0 end
    e.setLocalVar = function(_, k, v) e.vars[k] = v end
    e.getCharVar = function(_, k) return e.chars[k] or 0 end
    e.getGambitsEnabled = function() return true end
    e.getPartyWithTrusts = function() return { e } end
    return e
end

local function mob(targid, x)
    local m = being(x)
    m.targid = targid
    m.getID = function() return 0x1000000 + zone * 4096 + targid end
    m.getObjType = function() return 2 end
    m.getCE = function() return 1 end
    m.getVE = function() return 1 end
    mobs[m:getID()] = m
    return m
end

GetMobByID = function(id) return mobs[id] end
-- the game's list (CTrustController::PartyFoes): living monsters on the party within the radius of the point, nearest first
SquadPartyFoes = function(_, x, _, z, radius)
    local n, best, bestD = 0, nil, nil
    for _, m in ipairs(onParty) do
        local d = math.sqrt((m.pos.x - x) ^ 2 + (m.pos.z - z) ^ 2)
        if m.alive and d <= radius then
            n = n + 1
            if bestD == nil or d < bestD then
                best, bestD = m, d
            end
        end
    end

    return n, best and 'foe' or '', best and best.targid or 0
end

CAMP_FIGHT = 20
nearCamp = function() return true end
campTarget = function() return nil end
local card = { nil, nil } -- (the mate's card and its owner: xi.v2.member.cardOf)
xi = { objType = { MOB = 2 }, bots = {}, squad = {}, v2 = { member = { cardOf = function() return card[1], card[2] end }, party = { alliancesOn = function() return false end } } }
assert(loadstring(src:match('(xi%.bots%.mobByTargid = function.-\nend\n)'), '=bots.lua mobByTargid'))() -- (2026-12-23) the lookup by targid
assert(loadstring(cut('xi.bots.ORDER_LEASH, xi.bots.ORDER_STALE', '-- (2026-12-06, parity audit gap 5) its gambit engine holds', 'the two choices')))()
assert(loadstring(cut('xi.bots.campTank = function', '\n-- true: this turn the tank', 'the tank')))()
xi.bots.state = function() return nil end
local pick = cut('        local target = xi.bots.orderedTarget(leader)', '        -- (2026-12-06, parity audit) the squad\'s skillchain wait', 'the tick')
local choose = assert(loadstring('return function(bot, leader, camp, st)\n' .. pick .. '\nreturn target\nend'))()

local fly, hound, idle = mob(10, 5), mob(11, 8), mob(12, 4)
local you, mate = being(0), being(3)
local function reset()
    you, mate = being(0), being(3)
    for _, m in ipairs({ fly, hound, idle }) do
        m.alive = true
    end

    fly.pos.x, hound.pos.x = 5, 8
    onParty = { fly, hound }
end

local function now()
    return choose(mate, you, nil, {})
end

reset()
you.engaged, you.target = true, hound
check(now() == hound, '1. you fight: your own target')
mate.engaged, mate.target = true, hound
you.engaged, you.target, you.alive = false, nil, false
check(now() == hound, '2. you fall: it keeps the monster it fights (with "Fight on" off)')
hound.alive, mate.engaged, mate.target = false, false, nil
check(now() == fly, '3. that one dies: the next monster on the party')
onParty = {}
check(now() == nil, '4. nothing is on the party any more: it stops, and leaves the monster nobody touched')

reset()
you.alive = false
check(now() == fly, '5. you fell before it had engaged: it takes the monster on the party')
you.vars.SQUAD_FIGHT_ON_HOLD = os.time() + 30
check(now() == nil, '6. !squad stop still calls it off')

reset()
you.alive = false
mate.pos.x, fly.pos.x, hound.pos.x = 35, 38, 41
mate.engaged, mate.target = true, hound
check(now() == hound, '7. the fight went 40 yalms from where you lie: counted from the mate')

reset()
you.alive = false
you.vars.SQUAD_ATTACK_TARGET, you.vars.SQUAD_ATTACK_ZONE, you.vars.SQUAD_ATTACK_SEEN = hound.targid, zone, os.time()
check(now() == hound, '8. your !squad attack order holds when you fall')
hound.alive = false
check(now() == fly, '9. the ordered monster dies: the next on the party')

reset()
mate.engaged, mate.target = true, hound
check(now() == nil, '10. an invited bot, you alive, weapon away, never turned on: it stops, as before')
you.chars.SQUAD_FIGHT_ON = 1
check(now() == hound, '11. alive with "Fight on" on: as before')
hound.pos.x, mate.pos.x = 40, 38
check(now() == fly, '12. alive: still counted from you')

-- "Defend the party" (2026-12-12, Discord "Allow Squadmates to be defensive")
reset()
card = { 3, 7 }
check(now() == fly, '13. your squad mate, never chosen: it defends the party')
you.chars.SQUAD_FIGHT_OFF = 1
check(now() == nil, '14. turned off: it does not')
you.alive = false
check(now() == fly, '15. turned off, but you have fallen: it fights on')
you.alive, you.chars.SQUAD_FIGHT_OFF = true, nil
you.vars.SQUAD_FIGHT_ON_HOLD = os.time() + 30
check(now() == nil, '16. on from the start, and !squad stop calls it off')
you.vars.SQUAD_FIGHT_ON_HOLD = 0
mate.vars.SQUAD_FIGHT_ON_HOLD = os.time() + 30
check(now() == nil, '16b. "stop" in party chat calls it off too')
mate.vars.SQUAD_FIGHT_ON_HOLD = 0
onParty = {}
check(now() == nil, '17. on from the start: a monster nobody touched is left alone')
onParty = { fly }
card = { 3, 8 }
check(now() == nil, '18. another player\'s squad mate does not follow your setting')

-- the command and the menu's answer, cut out of squad.lua
local g = assert(io.open(root .. '/modules/custom/lua/squad.lua', 'rb'))
src = g:read('*a'):gsub('\r\n', '\n')
g:close()
assert(loadstring(cut('xi.squad.defendOn = function(player)', '\nend\n', 'defendOn') .. '\nend'))()
local said = ''
local command = assert(loadstring('local say, action, player, arg1 = ...\n' ..
    cut('    if action == \'defend\' or action == \'fighton\' then', '    if action == \'attack\' or action == \'stop\' then', 'the command')))
local function type_(action, arg)
    command(function(_, line) said = line end, action, you, arg)
end

local new = true
xi.recruits = { newBodies = function() return new end }
you = being(0)
check(xi.squad.defendOn(you) == true, '19. characters as squad mates: on from the start')
type_('defend', 'off')
check(xi.squad.defendOn(you) == false and you.chars.SQUAD_FIGHT_OFF == 1, '20. !squad defend off stays off')
type_('defend', nil)
check(said:find('Now: off', 1, true) ~= nil, '21. it says so')
type_('fighton', 'on')
check(xi.squad.defendOn(you) == true and you.chars.SQUAD_FIGHT_ON == 1 and you.chars.SQUAD_FIGHT_OFF == 0, '22. the older word works')
new, you = false, being(0)
check(xi.squad.defendOn(you) == false, '23. Classic: off from the start, as before')
type_('fighton', 'on')
check(xi.squad.defendOn(you) == true, '24. Classic: turned on')
type_('fighton', 'off')
check(xi.squad.defendOn(you) == false and you.chars.SQUAD_FIGHT_ON == 0, '25. Classic: off is 0 for trust_controller.cpp')

io.write(string.format('test_bots_fight_on_fallen: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
