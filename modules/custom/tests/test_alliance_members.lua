-- (2026-12-16, the plan menu: Plan > Members) a member's jobs, gambit, Range, Attack, Position, Rest in fights, Wait, party
-- roles and its own After a Raise exception are kept in the plan in use per member and per main job (alliance_members.lua):
-- the setter "!squad plan member" and the release's words reach the same store; a job change swaps to that job's values;
-- making, loading a plan and the log in apply them; the gambit a member runs is the plan's for its job, always in force; a
-- bot player has the same row (Attack, its jobs asked through !botjob's request); the almb lines fit a chat line and are pushed
-- only after the menu asked for the members; a share's sets for every job survive an import.
-- The real alliance_plans.lua, alliance_members.lua and squad_jobs.lua with stand-ins (alliance_plans_prelude.lua); the release
-- words are played by a stand-in of squad.lua's branches (test_alliance_members_words.lua runs the real ones).
--   luajit test_alliance_members.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_members.lua <server root>')
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, check, A = T.plans, T.check, T.A
print = function() end

xi.objType.TRUST = 2
xi.squad.MEMBER_ID_ME, xi.squad.MEMBER_SLOT_ME = 2000000000, 99
package.preload['modules/custom/lua/squad_jobs'] = function()
    return dofile(root .. '/modules/custom/lua/squad_jobs.lua')
end

local J = require('modules/custom/lua/squad_jobs')

-- ---------------------------------------------------------------- Rule Sets (the choice per member and job; R.choice asks the plan)
local SETS = { { num = 3, job = 'WHM', name = 'Heals', id = 'u.4.3' }, { num = 5, job = 'BLM', name = 'Nukes', id = 'u.4.5' },
               { num = 6, job = 'WHM', name = 'Heals two', id = 'u.4.6' } }
local R = { ALLIANCE_NUM = -1 }
R.load = function()
    local byNum = {}
    for _, set in ipairs(SETS) do
        byNum[set.num] = set
    end

    return { list = SETS, byNum = byNum, problems = {} }
end

R.varName = function(id, job) return string.format('SQUAD_RS_%d_%d', id, job) end
R.hashVarName = function(id, job) return string.format('SQUAD_RSH_%d_%d', id, job) end
R.idHash = function(id) return #id end
R.selectedNum = function(player, id, job) return player:getCharVar(R.varName(id, job)) end
R.select = function(player, id, job, set)
    local num = set == nil and 0 or (type(set) == 'table' and set.num or set)
    player:setCharVar(R.varName(id, job), num)
end

R.findChosen = function(num, _, jobId)
    for _, set in ipairs(SETS) do
        if set.num == num and xi.job[set.job] == jobId then
            return set
        end
    end

    return nil
end

R.choice = function(master, member, mateId, jobId)
    local ref = member ~= nil and plans.ruleSetOf(master, member, jobId) or nil
    if ref == 'alliance' then
        return { num = R.ALLIANCE_NUM, hash = 0, kind = 'alliance', plan = true }
    elseif type(ref) == 'table' then
        return { num = ref.num, hash = ref.hash, kind = 'stock', plan = true }
    elseif ref == 'auto' then
        return { num = 0, hash = 0, kind = 'stock', plan = true }
    end

    return { num = R.selectedNum(master, mateId, jobId), hash = 0, kind = 'stock' }
end

package.preload['modules/custom/lua/squad_rulesets'] = function() return R end
package.preload['modules/custom/lua/gambits_member'] = function()
    return { memberId = function(member) return member.card or member:getID() end }
end

-- ---------------------------------------------------------------- the squad: two New squadmates (card 7 Mira, card 8 Paku) and a bot
local PID = 4
local BODY = { [21000001] = 7, [21000002] = 8 }  -- body id -> card id
local BOTS = { [21000050] = { name = 'Kelin' }, [21000051] = { name = 'Abcdefghijklmno' } }
xi.v2 = { member = { cardOf = function(e)
    local id = type(e) == 'number' and e or e:getID()
    return BODY[id], BODY[id] and PID or nil
end } }

local LOOKS = {}
xi.recruits =
{
    mateOf = function(id) return BODY[id] end,
    ownerOf = function(id) return BODY[id] and PID or nil end,
    lookNow = function(_, mate) LOOKS[#LOOKS + 1] = mate.id end,
}

local function bodies()
    local out = {}
    for _, e in ipairs(A.records[PID] and A.records[PID].out or {}) do
        out[e:getID()] = e
    end

    return out
end

BotIsOnline = function(id) return bodies()[id] ~= nil end
GetPlayerByID = function(id) return bodies()[id] end
-- (alliance_form.lua F.find: a recruit's body by its name, a squad row by its name, any bot player)
A.form = { find = function(_, word)
    local key = string.lower(tostring(word))
    for id, mateId in pairs(BODY) do
        for _, row in ipairs(T.squad) do
            if row.id == mateId and string.lower(row.name) == key then
                return { id = id, name = key, show = row.name, kind = 'recruit', alt = key }
            end
        end
    end

    for id, bot in pairs(BOTS) do
        if string.lower(bot.name) == key then
            return { id = id, name = key, show = bot.name, kind = 'bot' }
        end
    end

    return nil, string.format('Nobody here is called %s.', tostring(word))
end }

local REQUESTS = {}
xi.botJob =
{
    parseJob = function(text) return xi.job[string.upper(tostring(text))] end,
    request = function(player, bot, main, sub)
        REQUESTS[#REQUESTS + 1] = { bot = bot:getName(), main = main, sub = sub }
        if main == xi.job.PLD then
            return false, 'locked', { 'Kelin has not levelled Paladin.' }
        end

        return true, 'queued', { 'Kelin will change when it is next in a town.' }
    end,
}

-- ---------------------------------------------------------------- the release words: squad.lua's branches as they store, then tell
local S -- (alliance_members.lua, loaded below)
local function mateBy(player, word)
    for _, row in ipairs(T.squad) do
        if tostring(row.slot) == tostring(word) then
            return row
        end
    end

    for _, e in ipairs(A.all(player)) do
        if tostring(e:getID()) == tostring(word) and BotIsBot(e:getID()) and BODY[e:getID()] == nil then
            return { id = e:getID(), slot = e:getID(), name = e:getName(), mjob = e:getMainJob(), bot = true, entity = e }
        end
    end

    return nil
end

local SAID = {}
local function say(player, text)
    SAID[#SAID + 1] = text
    if not (xi.squad.panelTake ~= nil and xi.squad.panelTake(player, text)) then
        player:printToPlayer(text)
    end
end

local CHOICE = { range = { auto = 0, melee = 1, close = 4, near = 5, mid = 2, long = 6, far = 3 }, autoattack = { auto = 0, on = 1, off = 2 },
                 position = { normal = 0, behind = 1, ta = 2, withyou = 3, tank = 4, front = 5, side = 6 } }
local VAR = { range = 'SQUAD_RANGE_%d', autoattack = 'SQUAD_AUTOATK_%d', position = 'SQUAD_POS_%d', restfight = 'SQUAD_RESTFIGHT_%d' }
local FIELD = { range = 'range', autoattack = 'attack', position = 'pos', restfight = 'rest' }
xi.squad.command = function(player, action, a1, a2)
    if action == 'getup' then
        local rec = S.find(player, a1)
        local own = ({ squad = 0, call = 1, now = 2, safe = 3 })[a2]
        if rec == nil or own == nil then
            say(player, 'usage getup')
            return
        end

        player:setCharVar(string.format(S.GETUP, rec.id), own)
        say(player, string.format('%s gets up %s.', rec.shown, a2))
        S.changed(player, rec, 'getup')
        return
    end

    local mate = mateBy(player, a1)
    if mate == nil then
        say(player, 'No squad mate in that slot.')
        return
    end

    if (action == 'autoattack' or action == 'position') and xi.squad.plansOn(player) then
        say(player, S[action == 'position' and 'position' or 'attack'](player, mate, a2)) -- (as squad.lua does with plans)
        return
    end

    if action == 'ruleset' then
        local ref = a2 == 'off' and 'auto' or a2
        local num = tonumber(a2)
        if num ~= nil then
            local set = R.load().byNum[num]
            if set == nil or xi.job[set.job] ~= mate.mjob then
                say(player, 'There is no usable Rule Set with that number.')
                return
            end

            ref = { num = set.num, hash = R.idHash(set.id), job = set.job, name = set.name }
        end

        R.select(player, mate.id, mate.mjob, num or (a2 == 'alliance' and -1 or 0))
        plans.handChoice(player, mate.name, ref, mate.mjob)
        say(player, string.format('%s now follows %s.', mate.name, tostring(a2)))
        S.changed(player, mate, 'gambit')
    elseif CHOICE[action] ~= nil or action == 'restfight' then
        local v = CHOICE[action] and CHOICE[action][a2] or (a2 == 'off' and 0 or tonumber(a2))
        if v == nil then
            say(player, string.format('!squad %s <slot> ...', action))
            return
        end

        player:setCharVar(string.format(VAR[action], mate.id), v)
        say(player, string.format('%s: %s %s.', mate.name, action, a2))
        S.changed(player, mate, FIELD[action])
    elseif action == 'delay' then
        if a2 == 'job' then
            player:setCharVar(string.format('SQUAD_DELAY_%d', mate.id), 0)
            player:setCharVar(string.format('SQUAD_DELAYSET_%d', mate.id), 0)
        else
            player:setCharVar(string.format('SQUAD_DELAY_%d', mate.id), tonumber(a2))
            player:setCharVar(string.format('SQUAD_DELAYSET_%d', mate.id), 1)
        end

        S.changed(player, mate, 'wait')
    elseif action == 'job' and not mate.bot then
        local job = xi.job[a2]
        J.swapJobSettings(player, mate.id, mate.mjob, job)
        mate.mjob = job
        if mate.sjob == job then
            mate.sjob = 0 -- (as the release: a support job that is the new main job is dropped)
        end

        say(player, string.format('Squad: %s changed to %s.', mate.name, a2))
        S.changed(player, mate, 'job')
    elseif action == 'sub' and not mate.bot then
        mate.sjob = a2 == 'none' and 0 or xi.job[a2]
        S.changed(player, mate, 'sub')
    else
        say(player, 'usage')
    end
end

local chunk = assert(loadfile(root .. '/modules/custom/lua/alliance_members.lua'))
chunk()
S = assert(xi.alliance.memberSettings, 'alliance_members.lua did not set xi.alliance.memberSettings')
check(type(S.changed) == 'function' and type(S.capture) == 'function' and type(S.apply) == 'function' and plans.UI.members == S.ui,
    'the seams are filled: capture, apply, ui members')

-- ---------------------------------------------------------------- the world: Mira (WHM/BLM) and Paku (BLM) out as New squadmates, Kelin a bot
T.squad[1] = { id = 7, slot = 1, name = 'Mira', mjob = xi.job.WHM, sjob = xi.job.BLM,
               jobs = { [xi.job.WHM] = { level = 75 }, [xi.job.BLM] = { level = 60 }, [xi.job.RDM] = { level = 50 } } }
T.squad[2] = { id = 8, slot = 2, name = 'Paku', mjob = xi.job.BLM, sjob = 0, jobs = { [xi.job.BLM] = { level = 70 } } }
local player, c = T.world({ { id = 21000001, name = 'Mira', job = 'WHM', sub = 'BLM', card = 7 },
                            { id = 21000002, name = 'Paku', job = 'BLM', card = 8 },
                            { id = 21000050, name = 'Kelin', job = 'WAR', sub = 'NIN' } })
local mira, paku, kelin = c.out[1], c.out[2], c.out[3]
for _, e in ipairs(c.out) do
    function e:getSubLvl() return 37 end
    function e:isEngaged() return self.engaged == true end
    function e:isDead() return false end
end

function player:getSubLvl() return 37 end

-- what the player had before plans: Mira's range mid, wait 2 s, rest 40, party role healer; Paku's set 5
player.vars.SQUAD_RANGE_7, player.vars.SQUAD_DELAY_7, player.vars.SQUAD_DELAYSET_7, player.vars.SQUAD_RESTFIGHT_7 = 2, 2, 1, 40
player.vars.SQUAD_PROLE_7 = 5
player.vars[R.varName(8, xi.job.BLM)] = 5

local function run(...)
    player.lines = {}
    plans.command(player, { ... })
    return table.concat(player.lines, '\n')
end

local function slotOf(name)
    local plan = plans.working(player)
    local party, place = plans.slotOf(plan, name)
    return party and plan.slots[party][place] or nil
end

local function lineOf(pattern)
    for _, line in ipairs(player.lines) do
        if line:find(pattern) then
            return line
        end
    end

    return nil
end

local function fields(line)
    local out = {}
    for f in (line or ''):gmatch('([^|]*)|?') do
        out[#out + 1] = f
    end

    if out[#out] == '' then
        out[#out] = nil
    end

    return out
end

-- ---------------------------------------------------------------- General is made from what the player has: captured per job
run('show')
local slot = slotOf('mira')
check(slot ~= nil and type(slot.s) == 'table' and slot.s.WHM ~= nil and slot.s.WHM.range == 2 and slot.s.WHM.wait == 2 and slot.s.WHM.rest == 40,
    'General: Mira\'s settings for WHM are in her slot')
check(slot.proles.WHM == 'H' and slot.job == 'WHM' and slot.sub == 'BLM', 'and her party role (healer) and her jobs')
check(slotOf('paku').gambits ~= nil and slotOf('paku').gambits.BLM ~= nil and slotOf('paku').gambits.BLM.num == 5 and slotOf('paku').rs == nil,
    'Paku\'s Rule Set (recordSets) is kept as its gambit for BLM (no version 1 rs left)')
check(slotOf('kelin') ~= nil and slotOf('kelin').s.WAR ~= nil, 'the bot player in the party is in the plan too')

-- ---------------------------------------------------------------- the setter and the release word reach the same store
local said = run('member', 'Mira', 'range', 'near', 'attack', 'off')
check(player.vars.SQUAD_RANGE_7 == 5 and player.vars.SQUAD_AUTOATK_7 == 5 and slotOf('mira').s.WHM.range == 5 and slotOf('mira').s.WHM.attack == 5,
    'plan member Mira range near attack off: the char vars and the plan, for WHM')
check(lineOf('^squadpanel:almb|1|%d|Mira|m|1|o|WHM|75|BLM|37|') ~= nil and lineOf('^squadpanel:alok|member|1$') ~= nil, 'answers its almb line, then alok: ' .. said)
check(select(2, said:gsub('range near', '')) == 1 and T.said(player, '^Mira: range near, attack off%.$') ~= nil,
    'the release words\' own answers are not said in chat: one line says what was set (the menu shows the row)')
xi.squad.command(player, 'range', '1', 'far')
check(player.vars.SQUAD_RANGE_7 == 3 and slotOf('mira').s.WHM.range == 3, '!squad range 1 far (the release word): the same store')
local done = {
    { 'rest', '60', function() return slotOf('mira').s.WHM.rest == 60 end },
    { 'rest', 'off', function() return slotOf('mira').s.WHM.rest == 0 end },
    { 'wait', '4', function() return slotOf('mira').s.WHM.wait == 4 and player.vars.SQUAD_DELAYSET_7 == 1 end },
    { 'wait', 'job', function() return slotOf('mira').s.WHM.wait == -1 and player:getCharVar('SQUAD_DELAYSET_7') == 0 end },
    { 'attack', 'auto', function() return slotOf('mira').s.WHM.attack == 0 end },
    { 'getup', 'call', function() return slotOf('mira').getup == 'call' and player.vars['[Ally]GetUp_7'] == 1 end },
    { 'getup', 'default', function() return slotOf('mira').getup == nil and player.vars['[Ally]GetUp_7'] == nil end },
    { 'gambit', '3', function() return slotOf('mira').gambits.WHM.num == 3 and R.choice(player, mira, 7, xi.job.WHM).num == 3 end },
    { 'gambit', 'alliance', function() return slotOf('mira').gambits.WHM == 'alliance' end },
    { 'gambit', 'auto', function() return slotOf('mira').gambits.WHM == 'auto' and R.choice(player, mira, 7, xi.job.WHM).plan end },
}
for _, one in ipairs(done) do
    run('member', 'Mira', one[1], one[2])
    check(one[3]() and lineOf('^squadpanel:alok|member|1$') ~= nil, string.format('plan member Mira %s %s: kept in the plan', one[1], one[2]))
end

-- the same through the release words
xi.squad.command(player, 'restfight', '1', '30')
xi.squad.command(player, 'delay', '1', '7')
xi.squad.command(player, 'autoattack', '1', 'on')
xi.squad.command(player, 'getup', 'Mira', 'now')
xi.squad.command(player, 'ruleset', '1', '6')
local s = slotOf('mira').s.WHM
check(s.pos == nil and s.rest == 30 and s.wait == 7 and s.attack == 3 and slotOf('mira').getup == 'now' and slotOf('mira').gambits.WHM.num == 6,
    'restfight, delay, autoattack, getup, ruleset (the release words): the same store (a Position is a row: test_alliance_row_order.lua)')

-- the gambit is the plan's, always (no load "with sets"): the member's own choice is not what runs
player.vars[R.varName(7, xi.job.WHM)] = 3
check(plans.working(player).rsOn == nil and plans.ruleSetOf(player, mira, xi.job.WHM).num == 6 and R.choice(player, mira, 7, xi.job.WHM).num == 6,
    'the plan\'s gambit runs, without a load with sets')

-- party roles: !squad plan role and the store per job
run('role', 'Mira', 'tank,mage')
check(slotOf('mira').proles.WHM == 'TC' and lineOf('|TC/CH|') ~= nil and lineOf('^squadpanel:alok|role|1$') ~= nil, 'plan role Mira tank,mage: per job, shown as chosen/by job')
run('role', 'Mira', 'auto')
check(slotOf('mira').proles.WHM == 'A', 'plan role auto: by job')

-- ---------------------------------------------------------------- per job: a job change swaps to the plan's values of that job
run('member', 'Mira', 'range', 'melee')
LOOKS = {}
run('member', 'Mira', 'job', 'RDM', 'range', 'long')
check(T.squad[1].mjob == xi.job.RDM and slotOf('mira').job == 'RDM' and slotOf('mira').s.RDM.range == 6 and slotOf('mira').s.WHM.range == 1,
    'job RDM range long in one command: the job first, then the range for RDM; WHM keeps melee')
check(#LOOKS == 1 and LOOKS[1] == 7, 'the job change runs the look at its jobs now (R.lookNow): in seconds')
check(T.said(player, '^Mira: job RDM, range long%.$') ~= nil, 'and one line in chat says what was set: ' .. table.concat(player.lines, ' / '))
check(lineOf('|RDM|50|') ~= nil or lineOf('|RDM|') ~= nil, 'its row shows RDM')
xi.squad.command(player, 'job', '1', 'WHM')
check(player.vars.SQUAD_RANGE_7 == 1 and slotOf('mira').job == 'WHM', 'back to WHM: its WHM range (melee) comes back')
xi.squad.command(player, 'job', '1', 'RDM')
check(player.vars.SQUAD_RANGE_7 == 6, 'and RDM again: long')
xi.squad.command(player, 'job', '1', 'WHM')

-- (2026-12-16, soak) the support job is a main job's own value: WHM/BLM to BLM drops the support job (the release), back to
-- WHM it is WHM/BLM again; a support job chosen on BLM is BLM's
xi.squad.command(player, 'sub', '1', 'BLM')
check(T.squad[1].sjob == xi.job.BLM and slotOf('mira').sub == 'BLM', '(Mira is WHM/BLM)')
xi.squad.command(player, 'job', '1', 'BLM')
check(T.squad[1].mjob == xi.job.BLM and T.squad[1].sjob == 0 and slotOf('mira').sub == nil and slotOf('mira').s.WHM.sub == 'BLM',
    'job BLM: BLM with no support job, and the plan keeps BLM as the support job she had on WHM')
xi.squad.command(player, 'job', '1', 'WHM')
check(T.squad[1].mjob == xi.job.WHM and T.squad[1].sjob == xi.job.BLM and slotOf('mira').job == 'WHM' and slotOf('mira').sub == 'BLM',
    'back to WHM: WHM/BLM again')
xi.squad.command(player, 'job', '1', 'BLM')
xi.squad.command(player, 'sub', '1', 'RDM')
xi.squad.command(player, 'job', '1', 'WHM')
check(T.squad[1].sjob == xi.job.BLM and slotOf('mira').s.BLM.sub == 'RDM', 'BLM/RDM to WHM: WHM/BLM, and the plan keeps RDM for BLM')
xi.squad.command(player, 'job', '1', 'BLM')
check(T.squad[1].sjob == xi.job.RDM and slotOf('mira').sub == 'RDM', 'and BLM again: BLM/RDM')
xi.squad.command(player, 'sub', '1', 'none')
xi.squad.command(player, 'job', '1', 'WHM')
check(T.squad[1].sjob == xi.job.BLM and slotOf('mira').s.BLM.sub == 'none', 'her support job taken off on BLM: WHM is still WHM/BLM')
xi.squad.command(player, 'job', '1', 'BLM')
check(T.squad[1].sjob == 0 and slotOf('mira').sub == nil, 'and BLM comes back with none')
xi.squad.command(player, 'job', '1', 'WHM')
-- the store keeps it: a job, 'none'; never the main job itself or a word that is no job
do
    local slot = plans.cleanSlotV2({}, { s = { WHM = { sub = 'blm', range = 2 }, BLM = { sub = 'none' }, RDM = { sub = 'RDM', range = 1 }, WAR = { sub = 'XYZ', range = 1 } } }, {})
    check(slot.s.WHM.sub == 'BLM' and slot.s.BLM.sub == 'none' and slot.s.RDM.sub == nil and slot.s.WAR.sub == nil and slot.s.WHM.range == 2,
        'a plan read from the store keeps each job\'s support job')
end


-- (review) the kept support job comes back only with a main job change: one the player sets on the job it is on stays, also
-- when the plan still holds another for this job (a plan read from the store, a job the plan could not apply)
slotOf('mira').s.WHM.sub = 'BLM'
xi.squad.command(player, 'sub', '1', 'RDM')
check(T.squad[1].sjob == xi.job.RDM and slotOf('mira').sub == 'RDM' and slotOf('mira').s.WHM.sub == nil, 'sub RDM on WHM: WHM/RDM, not put back to BLM')
xi.squad.command(player, 'sub', '1', 'BLM')

-- in a fight: the job waits for its end, and says so
mira.engaged, LOOKS = true, {}
player.lines = {}
xi.squad.command(player, 'job', '1', 'RDM')
check(#LOOKS == 0 and T.said(player, 'changes jobs when this fight ends') ~= nil, 'in a fight: no look yet, and the answer says when')
mira.engaged = false
T.now = T.now + 3
T.runTimers()
check(#LOOKS == 1, 'the fight ended: the look runs')
xi.squad.command(player, 'job', '1', 'WHM')

-- ---------------------------------------------------------------- a bot player: the same row
run('member', 'Kelin', 'attack', 'off')
check(player.vars.SQUAD_AUTOATK_21000050 == 5 and slotOf('kelin').s.WAR.attack == 5, 'Kelin attack off: under its character id, in the plan')
run('member', 'Kelin', 'attack', 'auto')
check(player:getCharVar('SQUAD_AUTOATK_21000050') == 0 and slotOf('kelin').s.WAR.attack == 0, 'attack auto')
run('member', 'Kelin', 'attack', 'on')
check(player.vars.SQUAD_AUTOATK_21000050 == 3, 'attack on (the word of before): Melee')
run('member', 'Kelin', 'attack', 'ranged')
check(player.vars.SQUAD_AUTOATK_21000050 == 4 and fields(lineOf('^squadpanel:almb|1|%d|Kelin|'))[14] == '4', 'attack ranged, on its row')
local kline = fields(lineOf('^squadpanel:almb|1|%d|Kelin|'))
check(kline[5] == 'b' and kline[6] == '21000050' and kline[21]:find('o', 1, true) ~= nil, 'its row: kind b, gid its id, flag o (its jobs are its own)')
REQUESTS = {}
run('member', 'Kelin', 'job', 'NIN', 'sub', 'WAR')
check(#REQUESTS == 1 and REQUESTS[1].main == xi.job.NIN and REQUESTS[1].sub == xi.job.WAR and T.said(player, '%[BotJob%] Kelin will change') ~= nil and
    lineOf('^squadpanel:alok|member|1$') ~= nil, 'Kelin job NIN sub WAR: asked once through !botjob\'s request, its answer said')
run('member', 'Kelin', 'job', 'PLD')
check(lineOf('^squadpanel:alno|member|Kelin|job|Kelin has not levelled Paladin%.') ~= nil and lineOf('alok') == nil, 'a job it does not have: refused with its reason')

-- !bots gambit (bots_party.lua P.setTemp) hands the choice without a job: the job of the bot out, kept for that job
check(plans.handChoice(player, 'Kelin', 'auto') and slotOf('kelin').gambits.WAR == 'auto' and plans.ruleSetOf(player, kelin, xi.job.WAR) == 'auto',
    '!bots gambit Kelin off: auto for WAR in the plan, in force')
check(plans.ruleSetOf(player, kelin, xi.job.NIN) == nil, 'for another job the plan holds nothing: its own choice')

-- ---------------------------------------------------------------- the commands' edges
run('member', 'Mira', 'range', 'away')
check(lineOf('^squadpanel:alno|member|Mira|range|') ~= nil and lineOf('alok') == nil, 'a value the setter does not take: alno, nothing done')
run('member', 'Mira', 'colour', 'red')
check(lineOf('^squadpanel:alno|member|Mira|%-|colour is no field') ~= nil, 'a field that is not one: alno')
run('member', 'Nobody', 'range', 'far')
check(lineOf('^squadpanel:alno|member|Nobody|') ~= nil, 'nobody of that name: alno')
run('member', 'me', 'range', 'far')
check(lineOf('^squadpanel:alno|member|Leader|range|') ~= nil, 'your own range: refused')
run('member', 'Mira', 'range=close', 'attack=off', 'getup=now', 'rest=20', 'wait=1')
s = slotOf('mira').s.WHM
check(s.range == 4 and s.attack == 5 and s.pos == nil and s.rest == 20 and s.wait == 1 and #player.lines == 3,
    'field=value: five fields in one command (the chat command takes ten words), one row, one line to read and one alok: ' .. table.concat(player.lines, ' || '))

-- ---------------------------------------------------------------- the almb lines
T.squad[1].name = 'Abcdefghijklmn'
BOTS[21000051] = { name = 'Abcdefghijklmno' }
c.out[#c.out + 1] = T.entity({ id = 21000051, name = 'Abcdefghijklmno', job = 'RUN', sub = 'BLU', owner = player:getID(), pt = 3 })
c.out[#c.out].getSubLvl = function() return 37 end
player.vars['[Ally]GetUp_21000051'], player.vars.SQUAD_POS_21000051, player.vars.SQUAD_RESTFIGHT_21000051 = 3, 120, 90
player.lines = {}
-- (2026-12-16, glue) the row's last field, where it is (alliance_form.lua F.rowState); the longest: cannot with a 40-letter why
A.form.rowState = function(_, name)
    return name == 'abcdefghijklmno' and 'cannot:it is inside a battlefield and cannot le' or 'out'
end
-- (review) while a menu shows the members its row says the change: no line in chat for an edit
plans.UI.members(player, { 'ui', 'members' })
run('member', 'Mira', 'range', 'far')
check(T.said(player, '^Mira: range far%.$') == nil and lineOf('^squadpanel:alok|member|1$') ~= nil, 'a menu watching: the row and alok, no chat line')
run('member', 'Mira', 'range', 'close')
player.lines = {}
plans.UI.members(player, { 'ui', 'members' })
local longest, count, ok22, cut = 0, 0, true, nil
for _, line in ipairs(player.lines) do
    if line:find('^squadpanel:almb|') then
        count = count + 1
        longest = math.max(longest, #line)
        ok22 = ok22 and #fields(line) == 22
        cut = line:find('|Abcdefghijklmno|', 1, true) and line:match('|(cannot:[^|]*)$') or cut
    end
end

A.form.rowState = nil
check(count == 5 and ok22 and longest <= 140, string.format('ui members: a row per member, 22 fields each, at most 140 bytes (%d rows, longest %d)', count, longest))
check(cut ~= nil and #cut >= 8, 'a long why is cut to fit, the row stays whole: ' .. tostring(cut))
-- (2026-12-16, review) a whole answer starts with almbs|<rows>, just before its first almb
local firstRow = nil
for i, line in ipairs(player.lines) do
    firstRow = firstRow or (line:find('^squadpanel:almb|') and i or nil)
end

check(firstRow ~= nil and player.lines[firstRow - 1] == string.format('squadpanel:almbs|%d', count), 'a whole answer is framed: almbs|<rows> first')
check(lineOf('^squadpanel:almb|1|1|Leader|y|99|o|RDM|75|WHM|37|s|%-|%-|%-|%-|%-|%-|') ~= nil, 'you first: kind y, gid 99, no settings')
check(lineOf('^squadpanel:almb|3|%d|Abcdefghijklmno|b|') ~= nil and lineOf('|-|90|j|safe|') ~= nil, 'a 15-letter bot in pt3, rest 90 shown as stored; its Position is no setting of its own any more')
check(lineOf('^squadpanel:algs|WHM|3|Heals$') ~= nil and lineOf('^squadpanel:algs|WHM|6|Heals two$') ~= nil and lineOf('^squadpanel:algs|BLM|5|Nukes$') ~= nil,
    'algs: the Rule Sets of the members\' jobs')
check(player.lines[#player.lines] == 'squadpanel:alok|members|5', 'ends with alok|members|<rows>')

-- pushes: only while the menu asked in the last minute
player.lines = {}
xi.squad.command(player, 'range', '2', 'mid')
check(lineOf('^squadpanel:almb|1|%d|Paku|') ~= nil and lineOf('^squadpanel:almbs|') == nil, 'after ui members: a release word pushes the changed row, unframed')
T.now = T.now + 61
player.lines = {}
xi.squad.command(player, 'range', '2', 'far')
check(lineOf('almb') == nil and slotOf('paku').s.BLM.range == 3, 'a minute later: no push (the plan still keeps it)')

-- ---------------------------------------------------------------- loading a plan and the log in apply them
run('new', 'second', 'copy')
run('member', 'Mira', 'range', 'melee')
check(plans.working(player).name == 'second' and player.vars.SQUAD_RANGE_7 == 1, 'a copy in use: Mira melee there')
run('load', 'general', 'keep')
check(player.vars.SQUAD_RANGE_7 == 4, 'load general: Mira\'s range of General (close) is in force again')
T.squad[1].mjob = xi.job.RDM
player.vars.SQUAD_RANGE_7 = 0
LOOKS = {}
plans.use(player, plans.working(player), 'log in')
check(T.squad[1].mjob == xi.job.WHM and player.vars.SQUAD_RANGE_7 == 4 and #LOOKS == 1, 'the log in: the plan\'s job (WHM) and its WHM range come back')

-- ---------------------------------------------------------------- a share's sets for every job survive the import
local plan = plans.empty()
plan.lineup[1] = { 'mira' }
plan.slots[1][1] = { name = 'mira', job = 'WHM', gambits = { WHM = { set = 1 }, BLM = { set = 2 } } }
plan.rulesets = { { job = 'WHM', name = 'Heals', rules = { 'x' } }, { job = 'BLM', name = 'Nukes', rules = { 'y' } } }
local cleaned = plans.clean(plan, false)
check(cleaned.slots[1][1].gambits.BLM.set == 2 and cleaned.slots[1][1].gambits.WHM.set == 1, 'a share read: both jobs\' sets are kept as { set = n }')
package.loaded['modules/custom/lua/gambits_squad'] = {
    encodeRule = function(rule) return rule.text end,
    decodeRule = function(text) return { text = text } end,
    save = function(edit) SETS[#SETS + 1] = { num = 10 + #SETS, job = edit.job, name = edit.name, id = 'u.4.n', rules = edit.rules }
        return SETS[#SETS] end,
}
R.condList, R.setConds = nil, nil
plans.adoptSets(player, cleaned)
-- (2026-12-16, review finding 1) the settings id the After a Raise exception is kept under, one helper for writers and the
-- reader (bots.lua getUpMode): a squadmate's body by its squad row id (7), not its own id (21000001); a bot by its own id
local miraBody = bodies()[21000001]
check(miraBody ~= nil and S.settingsId(player, miraBody) == 7 and S.settingsId(player, miraBody) == S.forEntity(player, miraBody).id,
    'settingsId: a squadmate body is keyed by its squad row id, as S.forEntity')
check(S.settingsId(player, player) == (xi.squad.MEMBER_ID_ME or player:getID()), 'settingsId: you')

local g = cleaned.slots[1][1].gambits
check(type(g.WHM) == 'table' and g.WHM.num ~= nil and g.WHM.job == 'WHM' and type(g.BLM) == 'table' and g.BLM.num ~= nil and g.BLM.job == 'BLM',
    'adopted: the WHM and the BLM gambit name the player\'s sets (the job not in use too)')

T.done()
