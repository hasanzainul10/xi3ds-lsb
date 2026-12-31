-- A member that fights one monster and is sent at another one (its leader changes target, an attack order, two parties on two
-- targets): it must end up fighting the second. The fight part of the bots' turn is cut out of bots.lua and run second by second
-- against the rules of the map server: an attack is refused from 30 yalms on and for a moment after a fight
-- (player_controller.cpp), and a stunned character's is not accepted at all.
--   luajit test_bots_attack_switch.lua <server root>
local root = assert(arg[1], 'usage: test_bots_attack_switch.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

local f = assert(io.open(string.format('%s/modules/custom/lua/bots.lua', root), 'rb'))
local src = f:read('*a'):gsub('\r\n', '\n')
f:close()
local function cut(from, to)
    local a = assert(src:find(from, 1, true), from)
    local b = assert(src:find(to, a, true), to)
    return src:sub(a, b - 1)
end

-- ---------------------------------------------------------------- the game
local clock = 1000
os.time = function()
    return clock
end

local WALK = 5 -- yalms a second
local world, foesOn = {}, {}
local function between(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

local function entity(id, x, z)
    local e = { id = id, x = x, z = z, alive = true, vars = {}, sent = 0, broke = 0, lockedUntil = 0 }
    function e:getID() return self.id end
    function e:isAlive() return self.alive end
    function e:isEngaged() return self.target ~= nil end
    function e:getTarget() return self.target end
    function e:getPos() return { x = self.x, y = 0, z = self.z, rot = 0 } end
    function e:checkDistance(other) return between(self, other) end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:getGambitsEnabled() return true end
    function e:getMainJob() return self.job or 1 end
    function e:hasPreventActionEffect() return self.stunned == true end
    function e:lookAt() end
    world[id] = e
    return e
end

function BotHeal() end
function BotFoesOn(id) return foesOn[id] or 0 end
function BotIsMoving(id)
    local e = world[id]
    return e.go ~= nil or (e.follow ~= nil and between(e, e.follow) > e.stopAt + 0.1)
end
function BotStop(id) world[id].go, world[id].follow = nil, nil end
function BotFollow(id, target, distance)
    world[id].follow, world[id].stopAt, world[id].go = target, distance, nil
end

function BotMoveTo(id, x, _, z)
    world[id].go, world[id].follow = { x = x, z = z }, nil
    return true
end

-- the packet (false: not accepted), then what CPlayerController::Engage makes of it
function BotAttack(id, target)
    local bot = world[id]
    bot.sent = bot.sent + 1
    if bot.stunned then
        return false
    end

    bot.broke = bot.broke + (bot.casting and 1 or 0)
    if between(bot, target) < 30 and clock >= bot.lockedUntil then
        bot.target = target
    end

    return true
end

local function second()
    clock = clock + 1
    for _, e in pairs(world) do
        if e.target ~= nil and not e.target.alive then
            e.target, e.lockedUntil = nil, clock + 2
        end

        local to = e.go or e.follow
        local want = e.go and 0 or e.stopAt or 0
        local d = to ~= nil and between(e, to) or 0
        if to ~= nil and d > want and not e.stunned and not e.casting then
            local step = math.min(WALK, d - want)
            e.x, e.z = e.x + (to.x - e.x) / d * step, e.z + (to.z - e.z) / d * step
        elseif e.go ~= nil then
            e.go = nil
        end
    end
end

-- ---------------------------------------------------------------- the bots' code
bit = bit or require('bit')
local nothing = function() return false end
xi = { bots = { isCasting = function(bot) return bot.casting == true end, steppingIn = nothing, behindTankTurn = nothing, behindTurn = nothing, thiefTurn = nothing, stuckTurn = nothing,
                flankTurn = nothing, campTankTurn = nothing, standBy = function() return nil end, planned = nothing },
       v2 = { party = { alliancesOn = nothing } } }
if src:find('xi.bots.ENGAGE_REACH = ', 1, true) then
    assert(loadstring(cut('xi.bots.ENGAGE_REACH = ', '\n-- Thief bots ')))()
end

assert(loadstring(cut('xi.bots.CASTER =', '\nxi.bots.casterTurn = ')))()
assert(loadstring(cut('xi.bots.casterTurn = function', '\n-- Where one that stays back stands')))()
assert(loadstring(cut('xi.bots.backTurn = function', '\n-- (2026-11-30, Discord SprinklesAK) a bot that died')))()
local turn = assert(loadstring(string.format('return function(bot, id, st, leader, target, camp, partyPlay, MELEE_STOP)\n%s\nend',
    cut('            local back = partyPlay and partyPlay.stayBack(bot)', '            -- a pet job in your party'))))()

local leader = entity(1, 0, 0)
local nextId = 100
-- a member that fights monster a; b: the monster it is sent at, so far away
local function scene(kind, far)
    nextId = nextId + 10
    local bot, a, b = entity(nextId, 0, 0), entity(nextId + 1, 2, 0), entity(nextId + 2, far, 0)
    bot.job = kind == 'back' and 4 or 1
    bot.target = a
    return bot, { attacking = a.id }, a, b
end

local function play(bot, st, target, seconds, each)
    local kind = { ENGINE = true, stayBack = function() return bot.job == 4 end }
    for n = 1, seconds do
        local foe = target
        if each ~= nil then
            foe = each(n) or target
        end

        if foe.alive then
            turn(bot, bot.id, st, leader, foe, nil, kind, 1.5)
        end

        second()
    end
end

for _, kind in ipairs({ 'melee', 'back' }) do
    -- out of reach
    local bot, st, a, b = scene(kind, 45)
    play(bot, st, b, 15)
    check(bot.target == b, string.format('%s: the second monster is 45 yalms away: it walks there and fights it', kind))
    check(between(bot, b) < (kind == 'back' and 22 or 3), string.format('%s: ... and stands in its place there, not between the two (%.0f yalms)', kind, between(bot, b)))
    check(bot.sent <= 3, string.format('%s: ... with few attacks sent (%d)', kind, bot.sent))
    local sent = bot.sent
    play(bot, st, b, 60)
    check(bot.sent == sent, string.format('%s: ... and none once it fights it', kind))

    -- the first monster is after it all the while
    bot, st, a, b = scene(kind, 45)
    foesOn[bot.id] = 1
    play(bot, st, b, 20)
    check(bot.target == b, string.format('%s: the first monster is on it: it goes all the same', kind))
    foesOn[bot.id] = nil

    -- the first monster dies on the way
    bot, st, a, b = scene(kind, 45)
    play(bot, st, b, 3)
    a.alive = false
    play(bot, st, b, 15)
    check(bot.target == b, string.format('%s: the first monster dies on the way: it fights the second', kind))

    -- locked: the fight before has just ended
    bot, st, a, b = scene(kind, 10)
    bot.target, bot.lockedUntil = nil, clock + 10
    play(bot, st, b, 16)
    check(bot.target == b and bot.sent <= 6, string.format('%s: refused right after a fight: sent again, not every second (%d)', kind, bot.sent))

    -- the order is taken back on the way
    bot, st, a, b = scene(kind, 45)
    play(bot, st, b, 3)
    play(bot, st, a, 12)
    check(bot.target == a and st.attacking == a.id, string.format('%s: the order is taken back: it fights the first one on', kind))

    -- stunned, casting
    bot, st, a, b = scene(kind, 10)
    bot.stunned = true
    play(bot, st, b, 10)
    check(bot.sent == 0 and st.attacking == a.id, string.format('%s: stunned: nothing is sent (%d)', kind, bot.sent))
    bot.stunned = false
    play(bot, st, b, 2)
    check(bot.target == b, string.format('%s: ... and at once when it is over', kind))
    bot, st, a, b = scene(kind, 10)
    bot.casting = true
    play(bot, st, b, 4)
    bot.casting = false
    play(bot, st, b, 2)
    check(bot.broke == 0 and bot.target == b, string.format('%s: no spell is broken off for it', kind))

    -- its target changes every second
    bot, st, a, b = scene(kind, 10)
    play(bot, st, a, 30, function(n)
        return n % 2 == 0 and a or b
    end)
    check(bot.sent <= 21, string.format('%s: two targets in turn: it does not turn to and fro every second (%d attacks in 30 s)', kind, bot.sent))

    -- two parties on two targets, 50 yalms apart
    local one, st1, a1, b1 = scene(kind, 50)
    local two, st2 = scene(kind, 50)
    two.target, st2.attacking = a1, a1.id
    local wrong = 0
    for _ = 1, 60 do
        play(one, st1, a1, 1)
        play(two, st2, b1, 1)
        wrong = wrong + ((one.target ~= a1) and 1 or 0)
    end

    check(wrong == 0 and two.target == b1, string.format('%s: two parties on two targets: each fights its own', kind))
end

-- (2026-12-17, soak) no walkable way to the place of a caster: it goes nearer, as those up close do, until its spells reach
do
    BotCombatMoveTo = function(id)
        world[id].go, world[id].follow = nil, nil
        world[id].refused = (world[id].refused or 0) + 1
        return false
    end

    for _, squad in ipairs({ false, true }) do
        local reach = squad and 24 or 19
        local bot, st, _, b = scene('back', 45)
        bot.playsBySquadRules = function() return squad end
        play(bot, st, b, 15)
        local d = between(bot, b)
        check(bot.target == b and d <= reach and d > reach - 6, string.format('no way to its place: it goes nearer and fights the second monster from where its spells reach (%.0f of %d yalms)', d, reach))
        local x, z, sent = bot.x, bot.z, bot.sent
        play(bot, st, b, 60)
        check(bot.x == x and bot.z == z and bot.sent == sent and bot.follow == nil, 'no way to its place: ... and stands there, no walking back and forth')

        -- already within reach
        bot, st, _, b = scene('back', reach - 1)
        bot.playsBySquadRules = function() return squad end
        play(bot, st, b, 20)
        check(bot.x == 0 and bot.z == 0 and bot.target == b, string.format('no way to its place, %d yalms away: it stays and fights it', reach - 1))
    end

    -- it changes monsters on the way, and one that a spell holds up on the way
    local bot, st, a, b = scene('back', 45)
    play(bot, st, b, 3)
    play(bot, st, a, 10)
    check(bot.target == a and bot.follow == nil, 'sent back on the way: it ends its walk')
    bot, st, _, b = scene('back', 45)
    play(bot, st, b, 3)
    bot.casting = true
    play(bot, st, b, 2)
    check(bot.follow == nil, 'it casts on the way: it stands still for that')
    bot.casting = false
    play(bot, st, b, 12)
    check(bot.target == b, '... and goes on')

    -- (review) the way is free and a spell stops it on the way: no refusal, it goes on to its place
    local refuse = BotCombatMoveTo
    BotCombatMoveTo = BotMoveTo
    bot, st, _, b = scene('back', 32)
    local follows, followBefore = 0, BotFollow
    BotFollow = function(...)
        follows = follows + 1
        return followBefore(...)
    end

    play(bot, st, b, 1)
    bot.casting = true
    play(bot, st, b, 3)
    bot.casting = false
    play(bot, st, b, 12)
    check(follows == 0 and math.abs(between(bot, b) - 15) < 0.5, string.format('a spell on a free way: then on to its place (%.0f yalms, %d follows)', between(bot, b), follows))
    BotCombatMoveTo, BotFollow = refuse, followBefore

    -- held by a mark, a position or Stand back: it stays where that keeps it
    bot, st, _, b = scene('back', 45)
    rawset(xi, 'alliance', { marks = { turn = function() return true end } })
    play(bot, st, b, 15)
    check(bot.x == 0 and bot.follow == nil and bot.refused == nil, 'held by a mark: it does not go')
    rawset(xi, 'alliance', nil)
    BotCombatMoveTo = nil
end

print(string.format('test_bots_attack_switch: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
