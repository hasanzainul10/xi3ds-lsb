-- (2026-12-16, the store review) the plan store and the member settings keep what is the plan's and only that:
--   1. a release preset made a plan keeps the preset's jobs, and its set is filed under the preset's job
--   2. a member's own values leave a place with it (to its new place when it moves); a shared plan's place nobody sat in keeps
--      its values for whoever fills it
--   3. the first load of an older plan runs the plan's Rule Set; a member new to a place gets only what the place lacks
--   4. a job change that waits for a fight is not left waiting by a lost timer (a zone change)
--   5. a plan in use that cannot be kept is said to the player once, tried again when the cause can pass, and a plan too big
--      drops the settings of jobs its squadmates do not have
--   6. a squadmate whose character has another name than its card (the name was taken) is named by its character everywhere
--   7. the plan in use from before past the most plans is kept and said; rename of a plan that is not there names the word
-- The harness of test_alliance_members.lua (its set-up part is run first), then these scenarios.
--   luajit test_alliance_plans_fixstore.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_fixstore.lua <server root>')
local f = assert(io.open(root .. '/modules/custom/tests/test_alliance_members.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- %-+ the world:'), 'test_alliance_members.lua: its world section was not found')

local body = [==[
-- ---------------------------------------------------------------- the world: Mira's character is Miraa (her name was taken)
local NAMES = { [21000001] = 'Miraa', [21000002] = 'Paku' }
A.form = { find = function(_, word)
    local key = string.lower(tostring(word))
    for id, mateId in pairs(BODY) do
        for _, row in ipairs(T.squad) do
            if row.id == mateId and (string.lower(row.name) == key or string.lower(NAMES[id]) == key) then
                return { id = id, name = string.lower(NAMES[id]), show = NAMES[id], kind = 'recruit', alt = string.lower(row.name) }
            end
        end
    end

    return nil, string.format('Nobody here is called %s.', tostring(word))
end }

T.squad[1] = { id = 7, slot = 1, name = 'Mira', mjob = xi.job.WHM, sjob = xi.job.BLM,
               jobs = { [xi.job.WHM] = { level = 75 }, [xi.job.BLM] = { level = 60 }, [xi.job.RDM] = { level = 50 } } }
T.squad[2] = { id = 8, slot = 2, name = 'Paku', mjob = xi.job.BLM, sjob = 0, jobs = { [xi.job.BLM] = { level = 70 } } }
local player, c = T.world({ { id = 21000001, name = 'Miraa', job = 'WHM', sub = 'BLM', card = 7 },
                            { id = 21000002, name = 'Paku', job = 'BLM', card = 8 } })
local mira, paku = c.out[1], c.out[2]
for _, e in ipairs(c.out) do
    function e:getSubLvl() return 37 end
    function e:isEngaged() return self.engaged == true end
    function e:isDead() return false end
end

function player:getSubLvl() return 37 end

R.resolve = function(pl, id, job)
    local n = R.selectedNum(pl, id, job)
    for _, set in ipairs(SETS) do
        if set.num == n and xi.job[set.job] == job then
            return set
        end
    end

    return nil
end

local function run(...)
    player.lines = {}
    plans.command(player, { ... })
    return table.concat(player.lines, ' / ')
end

local function slotOf(name, plan)
    plan = plan or plans.working(player)
    local party, place = plans.slotOf(plan, name)
    return party and plan.slots[party][place] or nil
end

run('show')

-- ---------------------------------------------------------------- 1 and 6: a preset made a plan
package.loaded['modules/custom/lua/squad_presets'] = {
    find = function() return 1 end,
    name = function() return 'Raid' end,
    clean = function(t) return t end,
    members = function() return { { mate = T.squad[1], mjob = xi.job.RDM, sjob = xi.job.WHM, rs = -1 } } end,
}
run('preset', '1')
local raid = plans.saved(plans.readStore(), player:getID(), 'raid')
local slot = raid and raid.plan.slots[1][1] or {}
check(slot.job == 'RDM' and slot.sub == 'WHM', '(1) the preset\'s jobs are the plan\'s: RDM / WHM (Mira is WHM now)')
check(type(slot.gambits) == 'table' and slot.gambits.RDM == 'auto' and slot.gambits.WHM == nil, '(1) its set (its job rules) is filed under RDM')
check(slot.s == nil or slot.s.WHM == nil, '(1) no WHM settings taken into a slot for RDM')
check(slot.name == 'miraa', '(6) named by its character (Miraa), as the line-up names it, not by its card (Mira)')
run('load', 'raid', 'keep')
check(T.squad[1].mjob == xi.job.RDM and plans.ruleSetOf(player, mira, xi.job.RDM) == 'auto',
    '(1, 6) loaded: Mira on RDM, and the plan\'s choice is found for her character')
xi.squad.command(player, 'job', '1', 'WHM')
run('load', 'general', 'keep')

-- ---------------------------------------------------------------- 2: a place a member leaves
local plan = plans.working(player)
local before = slotOf('miraa')
before.getup, before.s = 'call', { WHM = { range = 6, attack = 2, pos = 1, rest = 80, wait = 9 } }
before.gambits = { WHM = { num = 3, hash = 5, job = 'WHM', name = 'Heals' } }
player.vars.SQUAD_RANGE_8 = 2
for i, name in ipairs(plan.lineup[1]) do
    if name == 'miraa' then
        table.remove(plan.lineup[1], i)
        break
    end
end

A.touch(player)
local emptied = nil
for _, s in pairs(plan.slots[1]) do
    emptied = s.name == nil and s or emptied
end

check(emptied == nil or (emptied.s == nil and emptied.getup == nil and emptied.gambits == nil), '(2) Mira left the line-up: her values left her place')
-- (a place of the plan's own for a Black Mage, then Paku lined up into it)
plan.slots[1][5] = { job = 'BLM', s = { BLM = { range = 6, rest = 30 } }, getup = 'safe' }
for i, name in ipairs(plan.lineup[1]) do
    if name == 'paku' then
        table.remove(plan.lineup[1], i)
        break
    end
end

A.touch(player)
plan.slots[1][5] = { job = 'BLM', s = { BLM = { range = 6, rest = 30 } }, getup = 'safe' }
table.insert(plan.lineup[1], 'paku')
A.touch(player)
local pk = slotOf('paku')
check(pk ~= nil and pk.s.BLM.range == 6 and pk.s.BLM.rest == 30 and pk.getup == 'safe' and pk.s.BLM.attack == 0,
    '(2) a place nobody sat in keeps its values for whoever fills it; what it lacks comes from the member')
-- moved to another party: its values come with it
pk.s.BLM.wait = 7
table.remove(plan.lineup[1], #plan.lineup[1])
plan.lineup[2][#plan.lineup[2] + 1] = 'paku'
A.touch(player)
local moved = slotOf('paku')
local _, partyNow = nil, plans.slotOf(plan, 'paku')
check(partyNow == 2 and moved.s.BLM.wait == 7 and moved.getup == 'safe', '(2) moved to pt2: its values came with it')
check(plan.slots[1][5] == nil or plan.slots[1][5].s == nil, '(2) and the place it left holds none of them')
-- a member that sat in a place leaves: the next one does not get its values
table.insert(plan.lineup[1], 'miraa')
A.touch(player)
local miraSlot = slotOf('miraa')
miraSlot.s.WHM.range, miraSlot.getup = 6, 'call'
for i, name in ipairs(plan.lineup[1]) do
    if name == 'miraa' then
        table.remove(plan.lineup[1], i)
    end
end

A.touch(player)
table.remove(plan.lineup[2], #plan.lineup[2])
table.insert(plan.lineup[1], 'paku')
A.touch(player)
check(slotOf('paku').getup ~= 'call' and (slotOf('paku').s.WHM == nil or slotOf('paku').s.WHM.range ~= 6),
    '(2) the next member seated in a place Mira left does not get her values')
table.insert(plan.lineup[1], 'miraa')
A.touch(player)

-- ---------------------------------------------------------------- 3: the first load of an older plan
SETS[#SETS + 1] = { num = 7, job = 'BLM', name = 'Other', id = 'u.4.77' }
player.vars[R.varName(8, xi.job.BLM)] = 7
local old = { name = 'oldraid', lineup = { { 'paku' }, {}, {} },
              slots = { { { name = 'paku', job = 'BLM', rs = { num = 5, hash = 5, job = 'BLM', name = 'Nukes' },
                            gambits = { WHM = { num = 3, hash = 5, job = 'WHM', name = 'Heals' } } } }, {}, {} } }
local st = plans.readStore()
st.entries[#st.entries + 1] = { owner = player:getID(), name = 'oldraid', saved = 1, plan = old }
plans.writeStore(st)
run('load', 'oldraid', 'keep')
check(R.choice(player, paku, 8, xi.job.BLM).num == 5, '(3) the older plan\'s Rule Set runs (5), not the member\'s own (7)')
local g = slotOf('paku').gambits
check(g.BLM.num == 5 and g.WHM ~= nil and g.WHM.num == 3, '(3) and the gambit it keeps for another job stays')
check(slotOf('paku').s ~= nil and slotOf('paku').s.BLM ~= nil, '(3) what it lacked (its settings for BLM) is filled from the member')
plans.flush(player)
local kept = plans.saved(plans.readStore(), player:getID(), 'oldraid')
check(kept.plan.slots[1][1].gambits.BLM.num == 5, '(3) the store holds the same')
run('load', 'general', 'keep')

-- ---------------------------------------------------------------- 4: a job change that waits for a fight, and a zone change
mira.engaged = true
player.lines = {}
xi.squad.command(player, 'job', '1', 'RDM')
check(T.said(player, 'changes jobs when this fight ends') ~= nil, '(4) in a fight: it waits')
T.timers = {} -- (a zone change: the player's timers are gone)
T.now = T.now + (S.WAIT_STALE or 10) + 1
player.lines = {}
plans.UI.members(player, { 'ui', 'members' })
local row = nil
for _, line in ipairs(player.lines) do
    row = line:find('^squadpanel:almb|1|%d|Miraa|') and line or row
end

check(row ~= nil and not row:match('|[^|]*f[^|]*$'), '(4) the lost wait no longer marks its row')
xi.squad.command(player, 'job', '1', 'WHM')
check(T.said(player, 'changes jobs when this fight ends') ~= nil, '(4) the next change in a fight waits again (it is not lost behind the old mark)')
mira.engaged = false
T.now = T.now + 3
T.runTimers()
check(S.waits ~= nil and not S.waits(player:getID(), 7), '(4) the fight ended: no wait left')
T.now = T.now + 1

-- ---------------------------------------------------------------- 5: a plan in use that cannot be kept
T.failWrite = plans.PATH
player.lines = {}
run('member', 'Miraa', 'range', 'far')
T.now = T.now + plans.KEEP_AFTER + 1
T.runTimers()
local told = 0
for _, line in ipairs(player.lines) do
    told = told + (line:find('is not kept just now', 1, true) and 1 or 0)
end

check(told == 1, '(5) the player is told once that the plan is not kept')
run('member', 'Miraa', 'range', 'near')
T.now = T.now + plans.KEEP_AFTER + 1
T.runTimers()
check(T.said(player, 'is not kept just now') == nil, '(5) not again for the same reason')
T.failWrite = nil
player.lines = {}
T.now = T.now + (plans.RETRY_S or 30)
T.runTimers()
local stored = plans.saved(plans.readStore(), player:getID(), 'general')
check(slotOf('miraa', stored.plan).s.WHM.range == 5 and T.said(player, 'is kept again') ~= nil,
    '(5) tried again by itself: kept, with the last change, and said')
-- too big: the settings of a job the member does not have go first, and the player is told which
local ms = slotOf('miraa')
ms.s.PLD, ms.proles.PLD = { range = 1, attack = 1, pos = 0, rest = 0, wait = -1 }, 'T'
local realProblem = plans.entryProblem
plans.entryProblem = function(entry)
    local s1 = entry.plan and entry.plan.slots and slotOf('miraa', entry.plan)
    if s1 ~= nil and s1.s ~= nil and s1.s.PLD ~= nil then
        return 'too many values'
    end

    return realProblem(entry)
end

player.lines = {}
A.touch(player)
T.now = T.now + plans.KEEP_AFTER + 1
T.runTimers()
plans.entryProblem = realProblem
stored = plans.saved(plans.readStore(), player:getID(), 'general')
check(slotOf('miraa').s.PLD == nil and slotOf('miraa', stored.plan).s.PLD == nil and slotOf('miraa').s.RDM ~= nil and
    T.said(player, 'no longer keeps the settings of jobs these members do not have: Miraa: PLD') ~= nil,
    '(5) too big: the PLD settings (no PLD level) are dropped and said, the RDM ones (a job it has) stay, and it is kept')

-- ---------------------------------------------------------------- 7: rename and the plan in use from before
run('rename', 'Two Words', 'new')
check(T.said(player, 'there is no plan called Two') ~= nil, '(7) rename of a word that is no plan name: it names the word')
st = plans.readStore()
for n = 1, plans.MAX_PLANS do
    st.entries[#st.entries + 1] = { owner = 9, name = string.format('p%d', n), saved = 1, plan = plans.empty() }
end

st.entries[#st.entries + 1] = { owner = 9, name = 'general', saved = 1, plan = plans.empty() }
local nine = T.entity({ id = 9, name = 'Ninth', job = 'WAR' })
local old9 = { owner = 9, name = plans.WORKING, saved = 1, plan = { lineup = { {}, {}, {} }, roles = { tanks = { 'x' } } } }
local back = plans.fromWorking(nine, st, old9)
check(back ~= nil and plans.saved(st, 9, 'inuse') ~= nil and T.said(nine, 'past the 20 plans there can be') ~= nil,
    '(7) the plan in use from before, past the most plans: kept as inuse, and the player is told')

-- the bot's sub job (xi.botJob.request with no sub: bot_job_request.lua api.check keeps it, or takes the old main)
T.done()
]==]

local chunk = assert(loadstring(base:sub(1, cut) .. body, 'test_alliance_plans_fixstore'))
chunk()
