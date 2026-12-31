-- !squad attack for bot bodies (Squadmates V2 and invited bots), run on the real code: the bot tick's choice of what to fight
-- and xi.bots.orderedTarget are cut out of bots.lua (as test_bots_rest_rules.lua does).
-- (2026-12-11, Discord: petrified by one monster, the player targeted a second and said !squad attack; the squad stayed on the
-- first.) The order only counted while the player was not fighting. Now it comes first and holds until its monster is dead
-- or !squad stop, also while the player fights something else; then the bots take the player's own target again.
--   luajit test_bots_attack_order.lua <server root>
local root = assert(arg[1], 'usage: test_bots_attack_order.lua <server root>')
local passed = 0
local failed = 0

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

-- the text from the first match of `from` to the end of the first match of `to` after it
local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')

    return text:sub(a, b)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

local zoneId = 100
local later = 2147483647 -- (an order looked at just now: far from stale)
local mobs = {}
local function newMob(targid, x, z)
    local m = { targid = targid, alive = true, pos = { x = x, y = 0, z = z } }
    m.getID = function()
        return 0x1000000 + zoneId * 4096 + targid
    end

    m.isAlive = function()
        return m.alive
    end

    m.getTargID = function()
        return targid
    end

    m.getUntargetable = function()
        return m.untargetable == true
    end

    m.getObjType = function()
        return 2
    end

    m.getPos = function()
        return m.pos
    end

    m.getZoneID = function()
        return zoneId
    end

    m.getTarget = function()
        return m.fights
    end

    m.getLocalVar = function(_, k)
        return k == 'ALLY_SLEPT' and (m.slept or 0) or 0
    end

    m.hasStatusEffect = function(_, effect)
        return m.asleep == true and effect == 1
    end

    m.getCE = function()
        return 0
    end

    m.getVE = function()
        return 0
    end

    mobs[m.getID()] = m
    return m
end

local leader = { vars = {}, engaged = false, target = nil }
leader.getLocalVar = function(_, k)
    return leader.vars[k] or 0
end

leader.setLocalVar = function(_, k, v)
    leader.vars[k] = v
end

leader.getCharVar = function()
    return 0
end

leader.getZoneID = function()
    return zoneId
end

leader.isAlive = function()
    return true
end

leader.isEngaged = function()
    return leader.engaged
end

leader.getTarget = function()
    return leader.target
end

leader.checkDistance = function(_, mob)
    return math.sqrt(mob.pos.x ^ 2 + mob.pos.z ^ 2)
end

local said = {}
local bot = {}
bot.getID = function()
    return 21000001
end

bot.getGambitsEnabled = function()
    return true
end

bot.isEngaged = function()
    return false
end

bot.vars = {}
bot.getZoneID = function()
    return zoneId
end

bot.setLocalVar = function(_, k, v)
    bot.vars[k] = v
end

-- the parts of bots.lua the cut code uses, as stand-ins
GetMobByID = function(id)
    return mobs[id]
end

CAMP_FIGHT = 20
nearCamp = function(c, ent, range)
    local p = ent:getPos()
    return (p.x - c.x) ^ 2 + (p.z - c.z) ^ 2 <= range * range
end

local campPick = nil
campTarget = function()
    return campPick
end

xi = { objType = { MOB = 2 }, bots = {}, effect = { SLEEP_I = 1, SLEEP_II = 2, LULLABY = 3 }, v2 = { party = { alliancesOn = function() return true end } } }
-- (2026-12-15) what members say in party chat (an order that ends because it cannot be carried out says why)
xi.bots.answer = function(_, _, text)
    said[#said + 1] = text
end

xi.bots.fightOnTarget = function()
    return nil
end

local defending = false
xi.bots.defends = function()
    return defending
end

local src = readAll(root .. '/modules/custom/lua/bots.lua')
assert(loadstring(src:match('(xi%.bots%.mobByTargid = function.-\nend\n)'), '=bots.lua mobByTargid'))() -- (2026-12-23) the lookup by targid
compile(cut(src, 'xi%.bots%.ORDER_LEASH, xi%.bots%.ORDER_STALE', '\nend\n', 'orderedTarget'), 'bots.lua orderedTarget')()
compile(cut(src, 'xi%.bots%.orderProblem = function', '\nend\n', 'orderProblem'), 'bots.lua orderProblem')()
compile(cut(src, 'xi%.bots%.planned = function', '\n%-%- %(alliances, 2026%-12%-13, soak: "attack <t>" in party chat', 'plans: stop and the end of an attack'), 'bots.lua stop')()
compile(cut(src, 'xi%.bots%.memberOrder = function', '\nend\n', 'memberOrder'), 'bots.lua memberOrder')()
compile(cut(src, 'xi%.bots%.killFirst = function', '\nend\n', 'killFirst'), 'bots.lua killFirst')()
compile(cut(src, 'xi%.bots%.awakeFoe = function', '\nend\n', 'awakeFoe'), 'bots.lua awakeFoe')()
compile(cut(src, 'xi%.bots%.assists = function', '\nend\n', 'assists'), 'bots.lua assists')() -- (2026-12-14: Assist on, no alliance)
local pick = cut(src, '        local target = xi%.bots%.orderedTarget%(leader%)',
    '\n        %-%- %(2026%-12%-06, parity audit%) the squad\'s skillchain wait', 'the tick\'s choice')
pick = pick:gsub('\n        %-%- %(2026%-12%-06, parity audit%) the squad\'s skillchain wait$', '')
local choose = compile(string.format('return function(bot, leader, camp, st)\n%s\n        return target\nend', pick),
    'bots.lua tick choice')()

local lizard1 = newMob(10, 5, 0)
local lizard2 = newMob(11, 8, 3)
local function order(mob)
    leader.vars.SQUAD_ATTACK_TARGET = mob.targid
    leader.vars.SQUAD_ATTACK_ZONE = zoneId
    leader.vars.SQUAD_ATTACK_SEEN = later
end

-- the old case still works: you are not fighting, the order is the target
order(lizard1)
check(choose(bot, leader, nil, {}) == lizard1, '1. not fighting yourself: the bots take the ordered monster')

-- the report: you fight lizard 1 (petrified, so you cannot switch), and order lizard 2
leader.engaged, leader.target = true, lizard1
order(lizard2)
check(choose(bot, leader, nil, {}) == lizard2, '2. fighting lizard 1 yourself, the order on lizard 2 comes first')

-- the order holds while you switch your own target, and past the old 15 s staleness while it is looked at
leader.target = newMob(12, 3, 3)
check(choose(bot, leader, nil, {}) == lizard2, '3. you switch your own target: the order still holds')
check(choose(bot, leader, nil, {}) == lizard2 and leader.vars.SQUAD_ATTACK_SEEN ~= later,
    '4. each look renews the order, so it does not go stale while the bots are on it')

-- dead: back to your own target, and the order is gone
lizard2.alive = false
check(choose(bot, leader, nil, {}) == leader.target and leader.vars.SQUAD_ATTACK_TARGET == 0,
    '5. the ordered monster dies: back to your own target, the order is over')

-- !squad stop (squad.lua sets the target to 0): your own target
order(lizard1)
leader.vars.SQUAD_ATTACK_TARGET = 0
check(choose(bot, leader, nil, {}) == leader.target, '6. !squad stop: your own target again')

-- no order, not fighting: nothing
leader.engaged, leader.target = false, nil
check(choose(bot, leader, nil, {}) == nil, '7. no order and you are not fighting: nothing to fight')

-- at a camp: the order within the camp's reach comes first; one out of reach leaves the camp's own pick
local camp = { x = 0, z = 0 }
campPick = lizard1
lizard2.alive = true
order(lizard2)
check(choose(bot, leader, camp, {}) == lizard2, '8. at a camp: an order within its reach comes before the camp\'s pick')
local far = newMob(13, 40, 0)
order(far)
check(choose(bot, leader, camp, {}) == lizard1, '9. at a camp: an order out of its reach leaves the camp\'s pick')

-- (alliances, 2026-12-13, soak) "attack <t>" in party chat: the order stands on the member it reached (st.order), whatever
-- you do yourself, until the monster is dead, "stop" (bots.lua clears st.order) or you are out of its reach
campPick = nil
leader.vars.SQUAD_ATTACK_TARGET = 0
leader.engaged, leader.target = false, nil
lizard1.alive, lizard2.alive = true, true
local st = { order = lizard2.getID() }
bot.vars.SQUAD_ORDER_TARGET = lizard2.targid
check(choose(bot, leader, nil, st) == lizard2, '10. party chat attack: the member fights the ordered monster though you do not fight')
leader.engaged, leader.target = true, lizard1
check(choose(bot, leader, nil, st) == lizard2, '11. party chat attack: it holds while you fight another monster')
defending = true
check(choose(bot, leader, nil, { order = lizard2.getID() }) == lizard1, '11b. (2026-12-14) with Defend the party on, you engaging another monster ends it')
defending = false
check(choose(bot, leader, nil, {}) == lizard1, '12. a member the line did not reach takes your own target')
order(lizard1)
check(choose(bot, leader, nil, st) == lizard2, '13. the member\'s own order comes before your !squad attack')
leader.vars.SQUAD_ATTACK_TARGET = 0
lizard2.alive = false
check(choose(bot, leader, nil, st) == lizard1 and st.order == nil and bot.vars.SQUAD_ORDER_TARGET == 0,
    '14. the ordered monster dies: the order is over, your own target again')
st.order = far.getID()
check(choose(bot, leader, nil, st) == far and st.order == far.getID(), '15. a monster within 60 yalms of you: the order stands')
far.pos.x = 70
st.order = far.getID()
check(choose(bot, leader, nil, st) == lizard1 and st.order == nil, '16. more than 60 yalms from you: the order is over')
check(#said == 1 and said[1] == 'that one is 70 yalms from you, orders reach 60, so we stop.', '16b. and one member says why: ' .. tostring(said[1]))
far.pos.x = 10
far.untargetable = true
leader.vars.ORDER_DROP_SAID = 0 -- (a new attack order clears it: bots.lua partyOrder)
st.order = far.getID()
check(choose(bot, leader, nil, st) == lizard1 and st.order == nil, '16c. a monster nobody can target now (a Phuabo under the ground): the order is over')
check(#said == 2 and said[2] == 'that one cannot be targeted now, so we stop.', '16d. and that is said too: ' .. tostring(said[2]))
far.untargetable = false

-- (alliances, 2026-12-13, soak) the kill order: a member that fights takes its first monster, once that monster fights
-- somebody; an attack order comes before it
local killFirst = nil
xi.alliance = { killTarget = function()
    return killFirst
end }
far.pos.x = 40
lizard1.alive, lizard2.alive = true, true
leader.engaged, leader.target = true, lizard1
killFirst = lizard2
lizard2.fights = nil
check(choose(bot, leader, nil, {}) == lizard1, '17. kill order on a monster that fights nobody yet: your own target')
lizard2.fights = leader
check(choose(bot, leader, nil, {}) == lizard2, '18. kill order: the member takes its first monster, not your own target')
leader.engaged, leader.target = false, nil
check(choose(bot, leader, nil, {}) == nil, '19. kill order alone starts no fight: you do not fight, nothing to defend')
leader.engaged, leader.target = true, lizard1
order(far)
check(choose(bot, leader, nil, {}) == far, '20. !squad attack comes before the kill order (a one-off)')
leader.vars.SQUAD_ATTACK_TARGET = 0
check(choose(bot, leader, nil, { order = lizard1.getID() }) == lizard1, '21. so does "attack" in party chat')
campPick = lizard1
far.fights = leader
killFirst = far
check(choose(bot, leader, camp, {}) == lizard1, '22. at a camp: a kill target out of the camp\'s reach is left alone')
killFirst = lizard2
check(choose(bot, leader, camp, {}) == lizard2, '23. at a camp: a kill target within its reach comes first')
killFirst = nil
check(choose(bot, leader, camp, {}) == lizard1, '24. no kill order: the camp\'s pick, as before')

-- (alliances, 2026-12-14, soak) a member that defends the party leaves a monster the sleepers put to sleep for an awake
-- one another member fights; your own target, an order and the kill order say which monster, asleep or not
campPick = nil
leader.vars.SQUAD_ATTACK_TARGET = 0
leader.engaged, leader.target = false, nil
local other = { getID = function()
    return 77
end, isEngaged = function()
    return true
end }
other.getTarget = function()
    return lizard1
end

bot.getID = function()
    return 1
end

leader.getAlliance = function()
    return { bot, other }
end

lizard2.slept, lizard2.asleep, lizard2.fights = 77, true, leader
xi.bots.fightOnTarget = function()
    return lizard2
end

check(choose(bot, leader, nil, {}) == lizard1, '25. defending: a monster asleep under the sleep duty is left for the awake one another member fights')
lizard1.slept, lizard1.asleep = 77, true
check(choose(bot, leader, nil, {}) == lizard2, '26. every monster sleeps: it takes the one it was given')
lizard1.asleep = false
lizard2.slept = 0
check(choose(bot, leader, nil, {}) == lizard2, '27. asleep, but not under the sleep duty: as before')
lizard2.slept = 77
leader.engaged, leader.target = true, lizard2
check(choose(bot, leader, nil, {}) == lizard2, '28. you fight the sleeping monster yourself: they follow you')
leader.engaged, leader.target = false, nil
check(choose(bot, leader, nil, { order = lizard2.getID() }) == lizard2, '29. an attack order on a sleeping monster stands')
killFirst = lizard2
check(choose(bot, leader, nil, {}) == lizard2, '30. so does the kill order')
killFirst = nil
xi.bots.fightOnTarget = function()
    return nil
end

-- (review B1) an "attack <t>" order ends with the member's death: after a Raise it must not run to a monster that came back
-- with the same id. The death block of the bot's brain is cut out of bots.lua and run on a fallen member
do
    local died = cut(src, '\n    if bot:isDead%(%) and bot:getHP%(%) <= 0 and not st%.diedNoted then', '\n        st%.diedNoted = nil\n    end\n', 'the death block')
    local onDeath = compile(string.format('return function(bot, st)\n%s\nend', died), 'bots.lua death block')()
    local deathLines = 0
    xi.bots.deathLine = function()
        deathLines = deathLines + 1
    end

    diary = function()
    end

    local fallen = { vars = {}, dead = false, hp = 100 }
    fallen.isDead = function()
        return fallen.dead
    end

    fallen.getHP = function()
        return fallen.hp
    end

    fallen.getZone = function()
        return nil
    end

    fallen.getZoneID = function()
        return zoneId
    end

    fallen.setLocalVar = function(_, k, v)
        fallen.vars[k] = v
    end

    local st = { order = lizard1.getID() }
    fallen.vars.SQUAD_ORDER_TARGET = lizard1.getTargID()
    onDeath(fallen, st)
    check(st.order == lizard1.getID() and fallen.vars.SQUAD_ORDER_TARGET == lizard1.getTargID(), '31. (review B1) alive: the order stands')
    fallen.dead, fallen.hp = true, 0
    onDeath(fallen, st)
    check(st.order == nil and fallen.vars.SQUAD_ORDER_TARGET == 0 and deathLines == 1, '32. (review B1) killed: the order ends with it')
    lizard1.alive = true
    fallen.dead, fallen.hp = false, 100
    onDeath(fallen, st)
    check(xi.bots.memberOrder(fallen, st, leader) == nil, '33. (review B1) raised, the monster back with the same id: no order to run to')
    st = { order = lizard1.getID(), diedNoted = nil }
    fallen.dead, fallen.hp = true, 50 -- (changing areas: isDead with HP left is no death)
    onDeath(fallen, st)
    check(st.order == lizard1.getID(), '34. (review B1) a change of area is no death: the order stands (memberOrder ends it by the area)')
    xi.v2.party.alliancesOn = function()
        return false
    end
    st = { order = lizard1.getID() }
    fallen.dead, fallen.hp = true, 0
    onDeath(fallen, st)
    check(st.order == lizard1.getID(), '35. (review B1) alliances off: nothing changes (the release sets no order)')
    xi.v2.party.alliancesOn = function()
        return true
    end
end

-- (2026-12-23, Discord Hasuko "Squad no longer responds to squad attack": Horro's slimes in South Gustaberg) a monster made while
-- the server runs: targid 0x700 to 0x8FF, its id 0x100 further on. The order was looked up without that: from 0x800 on it was
-- dropped at the members' next turn (they drew their weapons and put them away), and "Defend the party" missed the monster too
do
    local realLookup, ids = GetMobByID, {}
    -- zoneutils.cpp GetEntity: from the id to the targid; instance.cpp reads the targid from the low 12 bits
    GetMobByID = function(id, instance)
        local low = id % 4096
        if instance ~= nil then
            return instance[low]
        end

        return ids[low >= 0x800 and low % 0x800 + 0x700 or low]
    end

    local function made(targid)
        local mob = newMob(targid, 5, 0)
        mob.getID = function()
            return 0x1000000 + zoneId * 4096 + targid + 0x100
        end

        ids[targid] = mob
        return mob
    end

    leader.engaged, leader.target = false, nil
    campPick = nil
    for _, targid in ipairs({ 0x700, 0x7FF, 0x800, 0x802, 0x8FF }) do
        local slime = made(targid)
        order(slime)
        check(choose(bot, leader, nil, {}) == slime and leader.vars.SQUAD_ATTACK_TARGET == targid,
            string.format('36. an order on a monster made while the server runs holds (targid 0x%X)', targid))
    end

    -- 0x802 looked up without the 0x100 is 0x702: never that other one
    local other = made(0x702)
    order(ids[0x802])
    check(choose(bot, leader, nil, {}) == ids[0x802] and choose(bot, leader, nil, {}) ~= other, '37. and not another monster 0x100 before it')

    ids[lizard1.targid] = lizard1
    order(lizard1)
    check(choose(bot, leader, nil, {}) == lizard1, '38. a monster of the area itself: as before')
    check(xi.bots.mobByTargid(leader, 0) == nil and xi.bots.mobByTargid(leader, nil) == nil, '39. no targid: no monster')

    local inside = { [0x20] = made(0x710), [0x802] = made(0x711) }
    leader.getInstance = function()
        return inside
    end

    check(xi.bots.mobByTargid(leader, 0x20) == inside[0x20] and xi.bots.mobByTargid(leader, 0x802) == inside[0x802],
        '40. in an instance: looked up there, by the targid itself')
    inside[0x802].getZoneID = function()
        return zoneId - 1
    end

    check(xi.bots.mobByTargid(leader, 0x802) == nil, '41. its instance is set but it is still in the area before it: no monster of the instance')
    leader.getInstance = nil
    leader.vars.SQUAD_ATTACK_TARGET = 0
    GetMobByID = realLookup
end

io.write(string.format('test_bots_attack_order: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
