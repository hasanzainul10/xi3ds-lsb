-- Position-free Sneak Attack / Trick Attack for squad thieves (main.SQUAD_POSITION_FREE_ABILITIES), the Lua side:
-- squad_jobs.lua J.thiefManaged (a Rule Set uses SA/TA) and squad.lua squadThiefTick (no such Rule Set). With the
-- setting on the thief no longer moves for SA/TA (SQUAD_FLANK 0) and is ready from melee reach, whatever side it is on;
-- with it off (or absent) everything is as before. The real functions run with stand-in entities; no server, no database.
-- The C++ half (who receives Trick Attack, Cover) is tested in src/test/tests/squad_position_free_tests.cpp.
--   luajit test_squad_position_free.lua <server>/modules/custom/lua
--   Lua 5.4: lua test_squad_position_free.lua <server>/modules/custom/lua
local LUA_DIR = assert(arg[1], 'usage: test_squad_position_free.lua <server>/modules/custom/lua')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function section(n) io.write('\n== ', n, '\n') end
local loadChunk = loadstring or load

xi = { effect = { SNEAK_ATTACK = 65, TRICK_ATTACK = 87 }, recast = { ABILITY = 1 }, jobAbility = { SNEAK_ATTACK = 44, TRICK_ATTACK = 76 } }
local function setting(v) xi.settings = { main = { SQUAD_POSITION_FREE_ABILITIES = v } } end
local SA, TA = 44, 76

local J = dofile(LUA_DIR .. '/squad_jobs.lua')
check(J.SA == SA and J.TA == TA, 'squad_jobs: SA 44, TA 76')

-- squadThiefTick from squad.lua itself (a global there; jobIds is a squad.lua local, given here)
do
    local f = assert(io.open(LUA_DIR .. '/squad.lua', 'rb'))
    local src = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local a = assert(src:find('\nfunction squadThiefTick%(mob%)'))
    local b = assert(src:find('\nend\n', a, true))
    assert(loadChunk('local jobIds = { THF = 6 }\n' .. src:sub(a + 1, b + 4), '=squad.lua squadThiefTick'))()
end
package.loaded['modules/custom/lua/squad_jobs'] = J

local function ent(o)
    o = o or {}
    local e = { vars = {}, id = o.id or 1, job = o.job or 6, lvl = o.lvl or 75, tp = o.tp or 0, effects = {}, alive = true,
                dist = o.dist or {}, behind = o.behind or false, target = o.target, master = o.master, recast = {} }
    function e:getID() return self.id end
    function e:getLocalVar(k) return self.vars[k] or 0 end
    function e:setLocalVar(k, v) self.vars[k] = v end
    function e:getMainJob() return self.job end
    function e:getMainLvl() return self.lvl end
    function e:getSubJob() return 0 end
    function e:getSubLvl() return 0 end
    function e:isEngaged() return self.target ~= nil end
    function e:getTP() return self.tp end
    function e:hasStatusEffect(id) return self.effects[id] == true end
    function e:getTarget() return self.target end
    function e:isAlive() return self.alive end
    function e:isBehind() return self.behind end
    function e:checkDistance(other) return self.dist[other:getID()] or 1 end
    function e:getMaster() return self.master end
    if o.reach then function e:getMeleeRange() return o.reach end end
    function e:hasRecast(_, id) return self.recast[id] == true end
    return e
end

local used = {}
SquadUseAbility = function(_, mate, id) used[#used + 1] = { mate:getID(), id } end
local master = ent({ id = 1, job = 1 })

-- ================================================================= J.thiefManaged (the Rule Set decides when)
section('Rule Set path (J.thiefManaged): position-free')
do
    setting(1)
    local now = 1000
    local tank = ent({ id = 2, job = 7 })
    local enemy = ent({ id = 50, target = tank })
    local thf = ent({ id = 3 })
    thf.dist[50] = 2 -- (in melee reach, in FRONT of the enemy: not behind)
    local function ask(id, at) thf:setLocalVar('SQUAD_SATA_REQ', id); thf:setLocalVar('SQUAD_SATA_REQ_AT', at or now); thf:setLocalVar('SQUAD_SATA_TGT', 0) end

    -- A V2 character uses recast IDs. An ability ID can be another job's recast.
    xi.objType = { PC = 1, TRUST = 16 }
    GetAbility = function(id)
        return { getRecastID = function() return id == TA and 66 or 64 end }
    end
    for _, pair in ipairs({ { TA, 66 }, { SA, 64 } }) do
        local ability, recast = pair[1], pair[2]
        thf.getObjType = function() return xi.objType.PC end
        thf.recast[ability] = true
        ask(ability)
        J.thiefManaged(thf, 75, enemy, now)
        check(thf:getLocalVar('SQUAD_SATA_READY') == ability, 'unrelated recast must not veto JA ' .. ability)
        thf.recast[ability], thf.recast[recast] = nil, true
        ask(ability)
        J.thiefManaged(thf, 75, enemy, now)
        check(thf:getLocalVar('SQUAD_SATA_REQ') == 0, 'true character recast blocks JA ' .. ability)
        thf.getObjType = function() return xi.objType.TRUST end
        ask(ability)
        J.thiefManaged(thf, 75, enemy, now)
        check(thf:getLocalVar('SQUAD_SATA_READY') == ability, 'trust ignores character recast ' .. recast)
        thf.recast[ability], thf.recast[recast] = true, nil
        ask(ability)
        J.thiefManaged(thf, 75, enemy, now)
        check(thf:getLocalVar('SQUAD_SATA_REQ') == 0, 'trust uses JA ID for recast ' .. ability)
        thf.recast[ability] = nil
    end
    thf.getObjType, GetAbility = nil, nil
    xi.objType = nil

    ask(J.SA)
    check(J.thiefManaged(thf, 75, enemy, now) == 0 and thf:getLocalVar('SQUAD_SATA_READY') == J.SA,
          'SA asked for, in front of the enemy within 4: ready at once, no flank')
    ask(J.SA)
    thf.dist[50] = 6
    check(J.thiefManaged(thf, 75, enemy, now) == 0 and thf:getLocalVar('SQUAD_SATA_READY') == 0 and thf:getLocalVar('SQUAD_SATA_REQ') == J.SA,
          'SA asked for, 6 yalms away: not ready yet (it closes in as any melee does), still no flank, the request stays')
    thf.dist[50] = 2
    enemy.target = thf
    ask(J.SA)
    check(J.thiefManaged(thf, 75, enemy, now) == 0 and thf:getLocalVar('SQUAD_SATA_READY') == J.SA,
          'SA while the thief has the enemy\'s attention: still ready (before: cancelled, no getting behind it)')
    enemy.target = tank
    ask(J.SA)
    J.thiefManaged(thf, 14, enemy, now)
    check(thf:getLocalVar('SQUAD_SATA_REQ') == 0 and thf:getLocalVar('SQUAD_SATA_READY') == 0, 'level 14: SA cancelled (level rule unchanged)')
    thf:setLocalVar('SQUAD_SATA_BLOCK', 0)

    ask(J.TA)
    check(J.thiefManaged(thf, 75, enemy, now) == 0 and thf:getLocalVar('SQUAD_SATA_READY') == J.TA,
          'TA asked for, within 4 of the enemy, the tank anywhere: ready, no flank behind the tank')
    enemy.target = thf
    ask(J.TA)
    check(J.thiefManaged(thf, 75, enemy, now) == 0 and thf:getLocalVar('SQUAD_SATA_READY') == J.TA,
          'TA while the thief has the enemy\'s attention: ready (the engine gives the enmity to the tank)')
    enemy.target = nil
    ask(J.TA)
    J.thiefManaged(thf, 75, enemy, now)
    check(thf:getLocalVar('SQUAD_SATA_REQ') == 0 and thf:getLocalVar('SQUAD_SATA_BLOCK') > 0, 'TA when the enemy fights nobody: cancelled (no receiver)')
    thf:setLocalVar('SQUAD_SATA_BLOCK', 0)
    enemy.target = tank
    ask(J.TA)
    J.thiefManaged(thf, 29, enemy, now)
    check(thf:getLocalVar('SQUAD_SATA_REQ') == 0, 'level 29: TA cancelled (level rule unchanged)')
    thf:setLocalVar('SQUAD_SATA_BLOCK', 0)

    thf.effects[xi.effect.SNEAK_ATTACK] = true
    check(J.thiefManaged(thf, 75, enemy, now) == 0, 'SA on: no place behind to keep (flank 0)')
    thf.effects[xi.effect.SNEAK_ATTACK] = nil
    thf.effects[xi.effect.TRICK_ATTACK] = true
    check(J.thiefManaged(thf, 75, enemy, now) == 0, 'TA on: no place behind the tank to keep (flank 0)')
    thf.effects[xi.effect.TRICK_ATTACK] = nil
end

section('Rule Set path: a large monster (2026-12-14, Greater Manticore: hitbox 3.2, a character stands at 4.0)')
do
    setting(1)
    local now = 1500
    local enemy = ent({ id = 50, target = ent({ id = 2, job = 7 }) })
    local thf = ent({ id = 3, reach = 5.2 })
    local function ready(id, dist)
        thf.dist[50] = dist
        thf:setLocalVar('SQUAD_SATA_REQ', id); thf:setLocalVar('SQUAD_SATA_REQ_AT', now); thf:setLocalVar('SQUAD_SATA_TGT', 0)
        J.thiefManaged(thf, 75, enemy, now)
        return thf:getLocalVar('SQUAD_SATA_READY')
    end
    check(ready(J.SA, 4) == J.SA and ready(J.TA, 4) == J.TA, 'at 4.0, its swing reaches: ready')
    check(ready(J.SA, 5.2) == J.SA and ready(J.SA, 5.3) == 0, 'as far as the swing, no further')
    thf = ent({ id = 3, reach = 3.2 })
    check(ready(J.SA, 3.9) == J.SA and ready(J.SA, 4) == 0, 'a small monster: below 4, as before')
end

section('Rule Set path (J.thiefManaged): setting off = the positions, as before')
for _, v in ipairs({ 0, false }) do
    if v == false then xi.settings = nil else setting(v) end
    local label = v == false and '(no setting) ' or '(off) '
    local now = 2000
    local tank = ent({ id = 2, job = 7 })
    local enemy = ent({ id = 50, target = tank })
    local thf = ent({ id = 3 })
    thf.dist[50] = 2
    thf:setLocalVar('SQUAD_SATA_REQ', J.SA); thf:setLocalVar('SQUAD_SATA_REQ_AT', now)
    check(J.thiefManaged(thf, 75, enemy, now) == 1 and thf:getLocalVar('SQUAD_SATA_READY') == 0, label .. 'SA in front: flank 1, not ready')
    thf.behind = true
    J.thiefManaged(thf, 75, enemy, now)
    check(thf:getLocalVar('SQUAD_SATA_READY') == J.SA, label .. 'SA behind within 4: ready')
    thf:setLocalVar('SQUAD_SATA_REQ', J.TA); thf:setLocalVar('SQUAD_SATA_REQ_AT', now); thf:setLocalVar('SQUAD_SATA_TGT', 0)
    check(J.thiefManaged(thf, 75, enemy, now) == 2 and thf:getLocalVar('SQUAD_SATA_READY') == 0, label .. 'TA away from the tank: flank 2, not ready')
end

-- ================================================================= squadThiefTick (no Rule Set with SA/TA)
section('Default path (squadThiefTick): position-free')
do
    setting(1)
    local tank = ent({ id = 2, job = 7 })
    local enemy = ent({ id = 60, target = tank })
    local function thief(lvl)
        local t = ent({ id = 30, lvl = lvl or 75, master = master, target = enemy })
        t.dist[60] = 2
        return t
    end
    local function flank(t) return t:getLocalVar('SQUAD_FLANK') end

    used = {}
    local t = thief()
    squadThiefTick(t)
    check(#used == 1 and used[1][2] == SA and flank(t) == 0, 'SA ready, in front within 4: Sneak Attack used at once, no flank')
    used = {}
    t.effects[xi.effect.SNEAK_ATTACK], t.recast[SA] = true, true
    t.vars.SQUAD_THF_T = 0
    squadThiefTick(t)
    check(#used == 1 and used[1][2] == TA and flank(t) == 0, 'SA on, TA ready: Trick Attack follows (SATA), no flank')
    used = {}
    t.effects[xi.effect.TRICK_ATTACK] = true
    t.vars.SQUAD_THF_T = 0
    squadThiefTick(t)
    check(#used == 0 and flank(t) == 0, 'both on: nothing more until the hit uses them')
    used = {}
    t = thief()
    t.dist[60] = 6
    squadThiefTick(t)
    check(#used == 0 and flank(t) == 0, '6 yalms away: nothing yet, and no flank')
    t = thief()
    squadThiefTick(t)
    t.vars.SQUAD_THF_T = os.time()
    used = {}
    squadThiefTick(t)
    check(#used == 0, 'tried less than 3 s ago: no second attempt (unchanged throttle)')
    used = {}
    t = thief(25)
    t.recast[SA] = true
    squadThiefTick(t)
    check(#used == 0, 'level 25, SA on recast: no Trick Attack below 30')
    used = {}
    enemy.target = nil
    t = thief(75)
    t.recast[SA] = true
    squadThiefTick(t)
    check(#used == 0, 'the enemy fights nobody: no Trick Attack (no receiver)')
    enemy.target = t
    squadThiefTick(t)
    check(#used == 1 and used[1][2] == TA, 'the enemy fights the thief: Trick Attack (its enmity goes to the tank by role)')
    enemy.target = tank
    used = {}
    t = thief(14)
    squadThiefTick(t)
    check(#used == 0 and flank(t) == 0, 'level 14: nothing (no Sneak Attack below 15)')
end

section('Default path (squadThiefTick): setting off = the positions, as before')
do
    setting(0)
    local tank = ent({ id = 2, job = 7 })
    local enemy = ent({ id = 60, target = tank })
    local t = ent({ id = 30, master = master, target = enemy })
    t.dist[60] = 2
    used = {}
    squadThiefTick(t)
    check(#used == 0 and t:getLocalVar('SQUAD_FLANK') == 1, 'SA ready, in front: flank 1 (move behind), not used yet')
    t.behind = true
    squadThiefTick(t)
    check(#used == 1 and used[1][2] == SA, 'behind within 4: Sneak Attack used')
end

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
