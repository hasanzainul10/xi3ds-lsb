-- luajit modules/custom/tests/test_alliance_venture_jobs.lua <server root>
-- Real plan store, member settings and Venture checks. All characters and files are in memory.
local root = assert(arg[1])
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, A, check = T.plans, T.A, T.check
local player = T.world({})
local markers, commands, looks = {}, 0, 0
player.getCharVarsWithPrefix = function(_, prefix)
    assert(prefix == 'SQUAD_VJOB_')
    for key, value in pairs(markers) do
        player.vars[key] = value
    end
    return markers
end
package.preload['modules/custom/lua/kit_paths'] = function() return { kit = 'memory/' } end
package.preload['modules/custom/lua/squad_jobs'] = function()
    return dofile(root .. '/modules/custom/lua/squad_jobs.lua')
end
local S = dofile(root .. '/modules/custom/lua/alliance_members.lua')
local V = dofile(root .. '/modules/custom/lua/squad_ventures.lua')
xi.recruits = { lookNow = function() looks = looks + 1 end }
A.form = { find = function(_, word)
    for _, mate in ipairs(T.squad) do
        if string.lower(mate.name) == string.lower(word) then
            return { kind = 'mate', mate = mate, name = string.lower(mate.name), show = mate.name }
        end
    end
end }
xi.squad.command = function(p, action, slot, value)
    local mate = assert(T.squad[tonumber(slot)])
    commands = commands + 1
    if action == 'job' then
        mate.mjob = assert(xi.job[value])
        if mate.sjob == mate.mjob then
            mate.sjob = 0
        end
    else
        assert(action == 'sub')
        mate.sjob = value == 'none' and 0 or assert(xi.job[value])
    end
    S.changed(p, mate, action)
end

local original, desired = {}, {}
local function makePlan(name)
    local plan = plans.empty()
    plan.name = name
    for i = 1, 12 do
        local party, place = i <= 6 and 2 or 3, (i - 1) % 6 + 1
        local mateName = string.format('Mate%s', string.char(64 + i))
        local job, sub = i % 2 == 0 and 'WAR' or 'WHM', i % 2 == 0 and 'NIN' or 'BLM'
        original[i] = { job, sub }
        desired[i] = place == 1 and { 'BRD', 'WHM' } or { 'BLM', 'RDM' }
        T.squad[i] = { id = 60 + i, name = mateName, slot = i, mjob = xi.job[job], sjob = xi.job[sub] }
        plan.lineup[party][place] = string.lower(mateName)
        plan.slots[party][place] = { name = string.lower(mateName), job = job, sub = sub,
            s = { [job] = { range = 1 }, [desired[i][1]] = { range = 3, sub = 'WAR' } } }
    end
    return plan
end

local function edit(i, job, sub)
    local mate = T.squad[i]
    mate.mjob, mate.sjob = xi.job[job], xi.job[sub] or 0
    markers[string.format('SQUAD_VJOB_%d', mate.id)] = mate.mjob * 32 + mate.sjob
end

local function verify(where, want)
    local plan = plans.working(player)
    for i, pair in ipairs(want) do
        local mate = T.squad[i]
        local slot = plan.slots[i <= 6 and 2 or 3][(i - 1) % 6 + 1]
        check(mate.mjob == xi.job[pair[1]] and mate.sjob == (xi.job[pair[2]] or 0) and
            slot.job == pair[1] and slot.sub == pair[2], string.format('%s: %s card and plan', where, mate.name))
    end
end

local function restart()
    A.records, T.timers = {}, {}
    for _, key in ipairs({ 'unwritten', 'written', 'pointed', 'looked', 'restored', 'incoming', 'unread' }) do
        plans[key] = {}
    end
    player:getCharVarsWithPrefix('SQUAD_VJOB_')
    T.overrides['xi.player.onGameIn'](player, false, false)
end

plans.use(player, makePlan('original'), 'plan new')
plans.use(player, makePlan('active'), 'plan new')
for i, pair in ipairs(desired) do
    edit(i, pair[1], pair[2])
end
-- The player stays in the same zone. An old report returns XP to the original
-- departure job, even when this mate's main and support jobs have since changed.
local paid, receipts, input = 0, 0, 'first|Leader|0|camp|2:100:1|60'
local realOpen = io.open
io.open = function(path, mode)
    assert(path:match('^memory/ventures/'))
    if path == 'memory/ventures/in.txt' then
        return { lines = function() return string.gmatch(input, '[^%c]+') end, close = function() end }
    elseif mode == 'a' then
        return { write = function() receipts = receipts + 1 end, close = function() end }
    end
end
AddSquadExp = function(id, job, amount)
    check(id == 62 and job == xi.job.WAR and amount == 100, 'experience goes to the departure job')
    paid = paid + 1
    return { gained = 0 }
end
local function tick()
    V.look(player, T.squad, function() error('no trusts') end, function() end)
end

tick()
verify('while playing', desired)
check(player.vars.SQUAD_RANGE_61 == 3 and player.vars.SQUAD_RANGE_62 == 3, 'per-job settings switch')
check(looks == 12 and commands == 0, 'one refresh per mate, no write back to cards')
tick()
check(looks == 12 and paid == 1 and receipts == 1, 'second poll is idempotent')
plans.flush(player)
restart()
verify('restart', desired)
check(plans.working(player).slots[2][1].s.WHM.sub == 'BLM', 'old support retained')
plans.command(player, { 'load', 'original', 'members' })
verify('explicit load', original)
tick()
verify('old markers after explicit load', original)
-- A new change arrived after shutdown. Test sub only and no sub as well.
edit(1, 'WHM', 'RDM')
edit(2, 'BLM', 'none')
local before = commands
restart()
local overnight = { unpack(original) }
overnight[1], overnight[2] = { 'WHM', 'RDM' }, { 'BLM' }
verify('changed before login', overnight)
check(commands == before, 'login did not rewrite an app choice')
-- Unmarked differences still follow the saved plan when it is restored.
T.squad[1].sjob = xi.job.WAR
T.squad[2].mjob = xi.job.PLD
markers.SQUAD_VJOB_62, player.vars.SQUAD_VJOB_62 = nil, nil
restart()
verify('absent and mismatched markers', overnight)
T.plansOn = false
edit(1, 'BRD', 'WHM')
tick()
check(plans.working(player).slots[2][1].job == 'WHM', 'Classic squad untouched')
T.plansOn = true
local normalFind = A.form.find
T.squad[1].name = 'CardName'
A.form.find = function(p, name)
    if string.lower(name) == 'cardname' or string.lower(name) == 'matea' then
        return { kind = 'mate', mate = T.squad[1], name = 'matea', show = 'MateA' }
    end

    return normalFind(p, name)
end
tick()
check(plans.working(player).slots[2][1].job == 'BRD', 'V2 body alias resolves to the correct card')
-- Fail the first card once. The next card should still be saved immediately.
local applyValues = S.applyValues
S.applyValues = function(p, rec, slot)
    if rec.id == 61 then
        S.applyValues = applyValues
        error('one-shot member failure')
    end

    return applyValues(p, rec, slot)
end
edit(1, 'WHM', 'BLM')
edit(2, 'BRD', 'WHM')
tick()
local active = plans.working(player)
check(active.slots[2][1].job == 'BRD' and active.slots[2][1].sub == 'WHM', 'failed pair stays retryable')
check(active.slots[2][2].job == 'BRD', 'other member still updated')
plans.flush(player)
local saved = plans.saved(plans.readStore(), player:getID(), active.name).plan
check(saved.slots[2][1].job == 'BRD' and saved.slots[2][2].job == 'BRD', 'only successful edit is persisted')
tick()
plans.flush(player)
saved = plans.saved(plans.readStore(), player:getID(), active.name).plan
check(saved.slots[2][1].job == 'WHM' and saved.slots[2][1].sub == 'BLM', 'retry persists the first card')
local touch = A.touch
A.touch = function()
    A.touch = touch
    error('one-shot plan failure')
end
edit(1, 'BLM', 'RDM')
edit(2, 'WAR', 'NIN')
tick()
check(active.slots[2][1].job == 'WHM' and active.slots[2][2].job == 'BRD', 'failed plan touch restores both pairs')
tick()
plans.flush(player)
saved = plans.saved(plans.readStore(), player:getID(), active.name).plan
check(saved.slots[2][1].job == 'BLM' and saved.slots[2][2].job == 'WAR', 'retry persists the whole batch')
input = 'second|Leader|0|camp|2:100:1|60'
player.getCharVarsWithPrefix = function() error('unavailable') end
tick()
check(paid == 2 and receipts == 2, 'reward still delivered when marker read fails')
io.open = realOpen
T.done()
