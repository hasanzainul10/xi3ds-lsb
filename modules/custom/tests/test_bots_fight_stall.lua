-- (2026-12-11) bots_hunt.lua H.fightStall: a fight whose monster loses no HP for H.FIGHT_STALL s is given up (the 11:22
-- session: a flying Night_Bats nobody could walk to, 23 deaths in 70 minutes). Run on the real code, cut out of the file
-- (as test_bots_party_levels.lua does); the whole file is also compiled, which catches LuaJIT's 60-upvalue and 200-local
-- limits that H.think and the main chunk are at.
--   luajit test_bots_fight_stall.lua <server root>
local root = assert(arg[1], 'usage: test_bots_fight_stall.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt = HT.text(root)

-- every file compiles (upvalue and local limits included)
local okC, errC = HT.compiles(root)
check(okC ~= nil, 'bots_hunt.lua compiles', errC)

-- the fight turn asks it once the pull has landed
check(hunt:find('if not untouched and H.fightStall(bot, st, h, party, target, t) then', 1, true) ~= nil,
    'H.think calls H.fightStall for a landed pull')

local a = assert(hunt:find('H.FIGHT_STALL = ', 1, true), 'H.FIGHT_STALL not found')
local _, b = hunt:find('\nfunction H%.fightStall%(.-\nend\n', a)
assert(b, 'H.fightStall not found')
local load = assert((loadstring or load)('local H, claimed, BotAttackOff, BotStop, print = ...\n' .. hunt:sub(a, b),
    '=bots_hunt.lua fightStall'))

local function world()
    local w = { off = {}, stopped = {}, printed = {}, escapes = {} }
    w.H = {}
    w.claimed = {}
    load(w.H, w.claimed, function(id) w.off[#w.off + 1] = id end, function(id) w.stopped[#w.stopped + 1] = id end,
        function(s) w.printed[#w.printed + 1] = s end)
    w.H.noWayEscape = function(bot, st, h, why)
        w.escapes[#w.escapes + 1] = { moves = h.noWayMoves, why = why }
        return 'zoning'
    end
    return w
end

local function member(id, engaged)
    return {
        id = id, engaged = engaged,
        getID = function(self) return self.id end,
        getName = function(self) return 'Bot' .. self.id end,
        isEngaged = function(self) return self.engaged end,
    }
end

local function monster(id, hpp)
    return {
        id = id, hpp = hpp,
        getID = function(self) return self.id end,
        getHPP = function(self) return self.hpp end,
        getName = function() return 'Night_Bats' end,
        getMainLvl = function() return 13 end,
    }
end

-- 1. a fight that goes on losing HP is never given up
do
    local w = world()
    local party = { member(1, true), member(2, true), member(3, false) }
    local h, mob = { phase = 'fight', target = 900 }, monster(900, 90)
    local gaveUp = false
    for t = 0, 600, 5 do
        mob.hpp = math.max(1, 90 - math.floor(t / 10))
        gaveUp = gaveUp or w.H.fightStall(party[1], {}, h, party, mob, t)
    end
    check(not gaveUp, 'a fight that makes progress goes on')
    check(#w.escapes == 0, 'no escape for a fight that makes progress')
end

-- 2. the Night_Bats case: stuck at 49% from t=0, given up at FIGHT_STALL, not before
do
    local w = world()
    local party = { member(1, false), member(2, true), member(3, true) }
    local h, mob = { phase = 'fight', target = 900, fightAt = 0, pullPhase = 'back' }, monster(900, 49)
    w.claimed[900] = 1
    local at
    for t = 0, 300, 1 do
        if w.H.fightStall(party[1], {}, h, party, mob, t) then
            at = t
            break
        end
    end
    check(at == w.H.FIGHT_STALL, 'given up after exactly FIGHT_STALL s', at)
    check(#w.escapes == 1 and w.escapes[1].moves == 2, 'H.noWayEscape asked, straight to its last step (another zone)',
        w.escapes[1] and w.escapes[1].moves)
    check(w.escapes[1] and w.escapes[1].why:find('Night_Bats', 1, true) ~= nil, 'the reason names the monster')
    check(h.skip and h.skip[900] == at + 600, 'the monster is skipped for 10 minutes')
    check(w.claimed[900] == nil, 'its claim is let go')
    check(h.target == nil and h.phase == 'find' and h.fightAt == nil and h.pullPhase == nil, 'the fight state is cleared')
    check(#w.off == 2 and #w.stopped == 3, 'engaged members disengage, everyone stops', #w.off .. '/' .. #w.stopped)
    check(#w.printed == 1 and w.printed[1]:find("Bot1's party gives up its fight with Night_Bats Lv13", 1, true) ~= nil,
        'one log line for it', w.printed[1])
end

-- 3. a hit after a long stall starts the wait over; a new target starts it over too
do
    local w = world()
    local party = { member(1, true), member(2, true), member(3, true) }
    local h, mob = { phase = 'fight', target = 900 }, monster(900, 60)
    for t = 0, 100 do
        assert(not w.H.fightStall(party[1], {}, h, party, mob, t))
    end
    mob.hpp = 59
    local early = false
    for t = 101, 101 + w.H.FIGHT_STALL - 1 do
        early = early or w.H.fightStall(party[1], {}, h, party, mob, t)
    end
    check(not early, 'one more point of HP lost starts the wait over')
    local other = monster(901, 59)
    check(not w.H.fightStall(party[1], {}, h, party, other, 500), 'a new target starts the wait over')
    check(not w.H.fightStall(party[1], {}, h, party, other, 500 + w.H.FIGHT_STALL - 1), 'and is not given up early')
    check(w.H.fightStall(party[1], {}, h, party, other, 500 + w.H.FIGHT_STALL), 'but is at FIGHT_STALL')
end

-- 4. a monster that heals itself back up does not count as progress
do
    local w = world()
    local party = { member(1, true), member(2, true), member(3, true) }
    local h, mob = { phase = 'fight', target = 900 }, monster(900, 40)
    w.H.fightStall(party[1], {}, h, party, mob, 0)
    mob.hpp = 70
    w.H.fightStall(party[1], {}, h, party, mob, 60)
    mob.hpp = 45
    check(w.H.fightStall(party[1], {}, h, party, mob, w.H.FIGHT_STALL), 'healing back up and down again, never under its low: given up')
end

-- 5. a bot alone: the same give-up, its line without "'s party"
do
    local w = world()
    local solo = { member(7, true) }
    local h, mob = { phase = 'fight', target = 900 }, monster(900, 80)
    w.H.fightStall(solo[1], {}, h, solo, mob, 0)
    check(w.H.fightStall(solo[1], {}, h, solo, mob, w.H.FIGHT_STALL), 'a bot alone gives up too')
    check(w.printed[1] and w.printed[1]:find('Bot7 gives up its fight', 1, true) ~= nil, 'its line names the bot alone', w.printed[1])
end

-- 6. no percent sign in its line (the server's logger drops a printed line that has one: the 13:40 session lost all 66)
do
    local w = world()
    local party = { member(1, true), member(2, true) }
    local h, mob = { phase = 'fight', target = 900 }, monster(900, 87)
    w.H.fightStall(party[1], {}, h, party, mob, 0)
    w.H.fightStall(party[1], {}, h, party, mob, w.H.FIGHT_STALL)
    check(w.printed[1] and not w.printed[1]:find('%', 1, true), 'the give-up line has no percent sign', w.printed[1])
    check(w.printed[1] and w.printed[1]:find('still at 87 of 100', 1, true) ~= nil, 'it still says how much HP is left', w.printed[1])
end

-- 7. H.leaderFight (the 13:40 session: a leader that stays back to cast pulled, and its melee never joined in)
do
    local la = assert(hunt:find('\nfunction H%.leaderFight%(', 1), 'H.leaderFight not found')
    local _, lb = hunt:find('\nend\n', la)
    local mobs = {}
    local H2 = {}
    assert((loadstring or load)('local H, GetMobByID = ...\n' .. hunt:sub(la, lb), '=bots_hunt.lua leaderFight'))(H2,
        function(id) return mobs[id] end)
    local function mob(alive, onSomeone)
        return {
            isAlive = function() return alive end,
            getTarget = function() return onSomeone and {} or nil end,
        }
    end
    mobs[900] = mob(true, true)
    mobs[901] = mob(true, false)
    mobs[902] = mob(false, true)
    check(H2.leaderFight({ phase = 'fight', target = 900 }) == mobs[900], 'the pull landed: the members fight it')
    check(H2.leaderFight({ phase = 'fight', target = 901 }) == nil, 'not touched yet: the members wait')
    check(H2.leaderFight({ phase = 'fight', target = 902 }) == nil, 'dead: nothing to fight')
    check(H2.leaderFight({ phase = 'fight', target = 903 }) == nil, 'gone: nothing to fight')
    check(H2.leaderFight({ phase = 'rest', target = 900 }) == nil, 'the leader is not fighting: nothing')
    check(H2.leaderFight(nil) == nil and H2.leaderFight({ phase = 'fight' }) == nil, 'no leader state, no target: nothing')
    -- Use the actual member selection, including any validation before the camp check.
    local a = assert(hunt:find('        local target = mob or ', 1, true))
    local b = assert(hunt:find('        local camp = (lh and lh.camp)', a, true))
    local selectTarget = assert(loadstring(string.format([[
        local H, mob, leader, lh, partyFoe = ...
        %s
        return target
    ]], hunt:sub(a, b - 1))))
    local leader = { engaged = true, target = mobs[902] }
    function leader:isEngaged()
        return self.engaged
    end

    function leader:getTarget()
        return self.target
    end

    local fighting = { phase = 'fight', target = 900 }
    check(selectTarget(H2, nil, leader, fighting, nil) == mobs[900], 'dead prior target does not hide the landed pull')
    check(selectTarget(H2, nil, leader, nil, mobs[900]) == mobs[900], 'dead prior target does not hide the party attacker')
    check(selectTarget(H2, nil, leader, nil, nil) == nil, 'no live target')
    leader.target = mobs[901]
    check(selectTarget(H2, nil, leader, fighting, nil) == mobs[901], 'active target takes priority')
    check(selectTarget(H2, mobs[900], leader, nil, nil) == mobs[900], 'member defends itself first')
    leader.engaged = false
    check(selectTarget(H2, nil, leader, fighting, nil) == mobs[900], 'casting leader with a landed pull')

end

-- 8. H.pullWandered (the 15:22 session: 45 of 57 pull give-ups were a monster that walked off, counted as "no way")
check(hunt:find("local wandered = h.pullPhase == 'out' and H.pullWandered(bot, h, target)", 1, true) ~= nil,
    'the pull give-up asks H.pullWandered')
check(hunt:find('h.skip[h.target] = t + (wandered and H.WANDER_SKIP or 600)', 1, true) ~= nil,
    'a monster that wandered off is skipped for WANDER_SKIP s only')
check(hunt:find('h.pullMobAt, h.pullStartAt = best:getPos(), bot:getPos()', 1, true) ~= nil,
    'the pull remembers where the monster and the puller stood')
do
    local wa = assert(hunt:find('\nH%.WANDER_FAR = ', 1), 'H.WANDER_FAR not found')
    local _, wb = hunt:find('\nfunction H%.pullWandered%(.-\nend\n', wa)
    local H3 = {}
    assert((loadstring or load)('local H = ...\n' .. hunt:sub(wa, wb), '=bots_hunt.lua pullWandered'))(H3)
    local function at(x, z) return { getPos = function() return { x = x, y = 0, z = z } end } end
    local h = { pullMobAt = { x = 0, z = 54 }, pullStartAt = { x = 0, z = 0 } }
    check(H3.pullWandered(at(0, 5), h, at(0, 86)), 'the Stink_Bats case: picked at 54, now at 86, the puller walked: wandered off')
    check(not H3.pullWandered(at(0, 1), h, at(0, 86)), 'the puller did not move: not "wandered", a puller that cannot get out')
    check(not H3.pullWandered(at(0, 20), h, at(3, 58)), 'the monster is about where it was: no way to it, as before')
    check(not H3.pullWandered(at(0, 20), {}, at(0, 86)), 'nothing remembered (a monster on the party): as before')
end

print(string.format('%d passed, %d failed', passed, failed))
if failed > 0 then
    os.exit(1)
end
