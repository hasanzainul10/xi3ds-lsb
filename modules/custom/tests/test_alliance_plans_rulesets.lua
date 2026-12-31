-- Alliance plans and Rule Sets (2026-12-14, items 30 and 31): each slot of a plan may name the Rule Set its member uses;
-- "plan save" records what each member uses now, "plan load" puts them in force for every member at once until "plan
-- new" or the breakup, a set that is gone or for another job is skipped and named by plan check; an export carries one
-- copy of each set of the player's own its slots name, and an import adds them to the importer's store (or uses an
-- identical set he has) and points the slots at them; a plan works in a plain party too.
-- The real alliance_plans.lua, squad_rulesets.lua (R.choice, the one decision) and gambits_squad.lua (the rules' wire
-- text) with stand-ins (alliance_plans_prelude.lua) and a Rule Set store in memory.
--   luajit test_alliance_plans_rulesets.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_rulesets.lua <server root>')
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, check, A = T.plans, T.check, T.A

-- ---------------------------------------------------------------- the server's names, the Rule Set modules, a store in memory
dofile(root .. '/scripts/globals/gambits.lua')
xi.settings = { main = {} }
xi.msg = { channel = { SYSTEM_3 = 121 } }
for _, file in ipairs({ 'effect.codegen', 'mod.codegen', 'magic', 'job_ability.codegen' }) do
    dofile(string.format('%s/scripts/enum/%s.lua', root, file))
end

for _, name in ipairs({ 'squad_rulesets', 'squad_ability_rules', 'squad_ja_jobs_data', 'squad_rulesets_store', 'squad_default_sets' }) do
    package.preload['modules/custom/lua/' .. name] = function()
        return dofile(string.format('%s/modules/custom/lua/%s.lua', root, name))
    end
end

package.preload['modules/custom/lua/squad_rulesets_data'] = function()
    return { format = 'xifo-ruleset-store', version = 1, sets = {} }
end

-- (the map server's engines this branch has: every rule form is readable)
for _, engine in ipairs({ 'SquadCondSubjectEngine', 'SquadEcosystemEngine', 'SquadNotEcoEngine', 'SquadHealerEngine', 'SquadRoleCondEngine',
                          'SquadRoleNotEngine', 'SquadLogicEngine', 'SquadRoleFilterEngine', 'SquadCorEngine', 'SquadPactEngine',
                          'SquadItemEngine', 'SquadAlsoOocEngine', 'SquadStatusTierEngine', 'SquadJobExpansionEngine',
                          'SquadDmgTakeEngine', 'SquadFeedbackEngine', 'SquadPartyCountHp', 'SquadGambitsBatchEngine',
                          'SquadWsRuleEngine', 'SquadPetRuleEngine', 'SquadWsOnlyRulesEngine', 'SquadFallenEngine', 'SquadAllianceEngine',
                          'SquadAllianceStockEngine' }) do
    _G[engine] = function() return 1 end
end
local R = require('modules/custom/lua/squad_rulesets')
local St = require('modules/custom/lua/squad_rulesets_store')
local G = dofile(root .. '/modules/custom/lua/gambits_squad.lua')
package.loaded['modules/custom/lua/gambits_squad'] = G
package.loaded['modules/custom/lua/gambits_member'] = { memberId = function(member) return member:getID() end }

-- every character's sets in one raw store, as squad_rulesets_store.lua keeps them; saves go through its own checks
local raw = { format = 'xifo-ruleset-store', version = 1, sets = {} }
R.load = function()
    local out = { byNum = {}, list = {}, problems = {} }
    for _, set in ipairs(raw.sets) do
        if #R.setProblems(set) == 0 then
            out.byNum[set.num] = set
            out.list[#out.list + 1] = set
        end
    end

    return out
end

G.save = function(edit, charId)
    return St.applyEdit(raw, edit, charId, R, T.now)
end

local function rule(target, cond, arg, kind, name)
    return { id = 'r1', on = true, target = target, cond = { cond, arg }, action = { kind, name } }
end

local function ownSet(owner, job, name, rules)
    for i, one in ipairs(rules) do
        one.id = 'r' .. i
    end

    local set, code, why = G.save({ op = 'save', num = 0, job = job, name = name, rules = rules }, owner)
    return assert(set, string.format('%s: %s', tostring(code), tostring(why)))
end

-- ---------------------------------------------------------------- a plain party: three members, three kinds of choice
local player, c = T.world({ { name = 'Mira', job = 'WHM', sub = 'BLM' }, { name = 'Oriel', job = 'PLD', sub = 'WAR' },
                            { name = 'Paku', job = 'BLM', sub = 'WHM' } })
player.cv = {}
function player:getCharVar(k) return self.cv[k] or 0 end
function player:setCharVar(k, v) self.cv[k] = v end
local mira, oriel, paku = c.out[1], c.out[2], c.out[3]
local whmSet = ownSet(4, 'WHM', 'My WHM', { rule('PARTY', 'HPP_LT', 60, 'family', 'CURE'), rule('PARTY_FALLEN', 'ALWAYS', nil, 'family', 'RAISE') })
local pldSet = ownSet(4, 'PLD', 'Tank', { rule('TARGET', 'ALWAYS', nil, 'ja', 'PROVOKE') })
R.select(player, mira:getID(), xi.job.WHM, whmSet)
R.select(player, oriel:getID(), xi.job.PLD, pldSet)
R.select(player, paku:getID(), xi.job.BLM, R.ALLIANCE_NUM)

local function run(line)
    player.lines = {}
    local words = {}
    for word in line:gmatch('%S+') do
        words[#words + 1] = word
    end

    plans.command(player, words)
    return table.concat(player.lines, ' / ')
end

local function slotOf(plan, name)
    local party, place = plans.slotOf(plan, name)
    return party and plan.slots[party][place] or nil
end

-- (2026-12-16, plan format 2) the gambit a slot keeps for a job: gambits[job] (a hand choice with plans on), else version 1's rs
local function refOf(slot, job)
    return type(slot.gambits) == 'table' and slot.gambits[job] ~= nil and slot.gambits[job] or slot.rs
end

run('save fight')
local plan = plans.working(player)
check(#plan.lineup[1] == 3 and plan.lineup[1][1] == 'mira', '(item 31) saved in a plain party with no line-up: the party is pt1')
-- (2026-12-16, review) plan format 2: what each runs now is filed under the job it is on (slot.gambits[JOB])
local rsMira, rsOriel, rsPaku = slotOf(plan, 'mira').gambits.WHM, slotOf(plan, 'oriel').gambits.PLD, slotOf(plan, 'paku').gambits.BLM
check(type(rsMira) == 'table' and rsMira.num == whmSet.num and rsMira.hash == R.idHash(whmSet.id) and rsMira.job == 'WHM' and rsMira.name == 'My WHM',
    'save records a set of the player\'s own by reference (number, id check, job, name)')
check(type(rsOriel) == 'table' and rsOriel.name == 'Tank' and rsPaku == 'alliance', 'and the Stock Alliance set by name')
check(type(plans.ruleSetOf(player, mira, xi.job.WHM)) == 'table', '(2026-12-16) with plans the plan in use is always in force')
local stored = plans.readStore()
local entry = plans.saved(stored, player:getID(), 'fight')
check(entry ~= nil and type(slotOf(entry.plan, 'mira').gambits.WHM) == 'table' and entry.plan.rsOn == nil, 'the saved plan keeps the references, not a copy')

-- the player changes his members' choices; loading the plan applies its sets to all of them at once
R.select(player, mira:getID(), xi.job.WHM, nil)
R.select(player, oriel:getID(), xi.job.PLD, nil)
R.select(player, paku:getID(), xi.job.BLM, nil)
local said = run('load fight')
check(said:find('Rule Sets: 3 of the plan\'s 3 places with a set have a member, who follow it.', 1, true) ~= nil, 'load says it: ' .. said)
local ref = plans.ruleSetOf(player, mira, xi.job.WHM)
check(type(ref) == 'table' and ref.num == whmSet.num and plans.ruleSetOf(player, paku, xi.job.BLM) == 'alliance', 'in force: the plan names them')
local pick = R.choice(player, mira, mira:getID(), xi.job.WHM)
check(pick.plan and pick.num == whmSet.num, 'R.choice (the one decision) follows the plan')
check(R.choice(player, paku, paku:getID(), xi.job.BLM).kind == 'alliance', 'the Stock Alliance set, in a plain party too')
check(R.findChosen(pick.num, pick.hash, xi.job.WHM).name == 'My WHM', 'and the set is found')
-- an edit to the set shows in every plan that names it (a reference)
whmSet.rules[1].cond = { 'HPP_LT', 70 }
check(R.findChosen(pick.num, pick.hash, xi.job.WHM).rules[1].cond[2] == 70, 'an edited set: the plan runs the edit')

-- a set for another job, a set that is gone: skipped, the member keeps its own choice, plan check names it
mira.job = 'RDM'
check(plans.ruleSetOf(player, mira, xi.job.RDM) == nil, 'a member now of another job: the plan\'s set is skipped')
run('check')
check(T.said(player, 'is for WHM, Mira is RDM') ~= nil, 'plan check names it')
mira.job = 'WHM'
for i, set in ipairs(raw.sets) do
    if set == pldSet then
        table.remove(raw.sets, i)
    end
end

run('check')
check(T.said(player, 'Oriel: the Rule Set Tank is gone') ~= nil, 'a set that was deleted: plan check names it')
R.select(player, oriel:getID(), xi.job.PLD, nil)
local fell = R.choice(player, oriel, oriel:getID(), xi.job.PLD)
check(fell.plan and R.findChosen(fell.num, fell.hash, xi.job.PLD) == nil, '(R.forMob then asks again without the plan: the member\'s own choice)')
check(R.choice(player, oriel, oriel:getID(), xi.job.PLD, true).num == 0, 'its own choice: nothing chosen')
raw.sets[#raw.sets + 1] = pldSet

-- plan new: back to their usual choice
run('new fresh')
-- (2026-12-16, review) a new plan takes what each member runs now (plans.recordSets), for the job it is on
local fresh = plans.ruleSetOf(player, mira, xi.job.WHM)
check(type(fresh) == 'table' and fresh.num == whmSet.num and plans.working(player).rsOn == nil, 'plan new: each member keeps what it runs now')
run('load fight')
check(plans.working(player).rsOn == true, 'loaded again: in force')
check(plans.fingerprint(plans.working(player)) == plans.fingerprint(plans.clean(entry.plan, true)), 'being in force is no change to save')

-- ---------------------------------------------------------------- (fix 10, the owner) a Rule Set chosen by hand while the plan's
-- sets are in force: the member's place in the plan in use takes it (the plan in use is the player's working copy), so that set
-- runs, the plan is changed since it was saved, and the member's own choice is written as before. !squad ruleset is also the
-- Gambits editor's way ("Use always" sends !squad ruleset <slot> <num|alliance>, "Back to the Stock set" ... off)
do
    local mates = { { id = mira:getID(), name = 'Mira', mjob = xi.job.WHM }, { id = oriel:getID(), name = 'Oriel', mjob = xi.job.PLD },
        { id = paku:getID(), name = 'Paku', mjob = xi.job.BLM }, { id = 21000077, name = 'Benched', mjob = xi.job.BLM } }
    local deps = { say = function(p, text) p.lines[#p.lines + 1] = text end, findMate = function(_, slot) return mates[slot] end,
        jobNames = { [xi.job.WHM] = 'WHM', [xi.job.PLD] = 'PLD', [xi.job.BLM] = 'BLM' } }
    local function ruleset(slot, choice)
        player.lines = {}
        R.command(player, {}, slot, choice, deps)
        return table.concat(player.lines, ' / ')
    end

    local savedText = plans.text(plans.saved(plans.readStore(), player:getID(), 'fight').plan)
    check(plans.ruleSetOf(player, paku, xi.job.BLM) == 'alliance' and not plans.changed(player), '(fix 10) before: the plan names the Stock Alliance set for Paku')
    local said = ruleset('3', 'off')
    check(refOf(slotOf(plans.working(player), 'paku'), 'BLM') == 'auto' and plans.ruleSetOf(player, paku, xi.job.BLM) == 'auto' and
        R.choice(player, paku, paku:getID(), xi.job.BLM).kind == 'stock' and said:find('Paku uses its BLM job rules again', 1, true) ~= nil,
        '(fix 10) "off" (Back to the Stock set): the place takes auto, the Stock set runs: ' .. said)
    check(R.selectedNum(player, paku:getID(), xi.job.BLM) == 0, '(fix 10) its own choice is written as before')
    plans.flush(player)
    check(plans.text(plans.saved(plans.readStore(), player:getID(), 'fight').plan) ~= savedText and refOf(slotOf(plans.saved(plans.readStore(), player:getID(), 'fight').plan, 'paku'), 'BLM') == 'auto',
        '(2026-12-16) the plan in use keeps the choice: it is in the plan itself')
    ruleset('3', 'alliance')
    check(refOf(slotOf(plans.working(player), 'paku'), 'BLM') == 'alliance' and R.choice(player, paku, paku:getID(), xi.job.BLM).kind == 'alliance' and
        R.selectedNum(player, paku:getID(), xi.job.BLM) == R.ALLIANCE_NUM, '(fix 10) "alliance" (Use always on the Stock Alliance set): the place takes it')
    local whm2 = ownSet(4, 'WHM', 'Other WHM', { rule('PARTY', 'HPP_LT', 50, 'family', 'CURE') })
    said = ruleset('1', tostring(whm2.num))
    local rsNow = refOf(slotOf(plans.working(player), 'mira'), 'WHM')
    local pickNow = R.choice(player, mira, mira:getID(), xi.job.WHM)
    check(type(rsNow) == 'table' and rsNow.num == whm2.num and rsNow.hash == R.idHash(whm2.id) and rsNow.job == 'WHM' and rsNow.name == 'Other WHM' and
        pickNow.num == whm2.num and said:find('now follows Rule Set', 1, true) ~= nil, '(fix 10) a set of the player\'s own: the place takes its reference, and it runs')
    plans.flush(player)
    check(refOf(slotOf(plans.saved(plans.readStore(), player:getID(), 'fight').plan, 'mira'), 'WHM').num == whm2.num, '(2026-12-16) and that one too')
    -- a member with no place in the plan: as today (its own choice only)
    local before = plans.text(plans.working(player))
    ruleset('4', 'alliance')
    check(plans.text(plans.working(player)) == before and R.selectedNum(player, 21000077, xi.job.BLM) == R.ALLIANCE_NUM,
        '(fix 10) a member with no place in the plan: its own choice, the plan unchanged')
    -- save, new, load: the choice comes back with the plan; after plan new the member keeps its own choice
    run('new fresh2')
    check(R.choice(player, paku, paku:getID(), xi.job.BLM).kind == 'alliance' and R.choice(player, mira, mira:getID(), xi.job.WHM).num == whm2.num,
        '(fix 10) plan new: the members keep what the player chose')
    -- (no plan's sets in force: the command writes the member's own choice only, as today)
    ruleset('3', 'off')
    check(plans.working(player).rsOn == nil and R.selectedNum(player, paku:getID(), xi.job.BLM) == 0,
        '(fix 10) no plan\'s sets in force: only its own choice')
    run('load fight')
    check(plans.ruleSetOf(player, paku, xi.job.BLM) == 'alliance' and plans.ruleSetOf(player, mira, xi.job.WHM).num == whm2.num,
        '(fix 10) plan load again: the choices saved with the plan are in force')
    -- (as before for what follows: Mira on My WHM, Paku on the Stock Alliance set, saved)
    ruleset('1', tostring(whmSet.num))
    for i, set in ipairs(raw.sets) do
        if set == whm2 then
            table.remove(raw.sets, i)
        end
    end

    A.touch(player)
    run('load fight')
    entry = plans.saved(plans.readStore(), player:getID(), 'fight')
end

-- ---------------------------------------------------------------- export: one copy of each own set, built-in sets by name
-- (a second member on the same set: still one copy)
plan = plans.working(player)
plan.lineup[1][#plan.lineup[1] + 1] = 'mira2'
c.out[#c.out + 1] = T.entity({ id = 21000009, name = 'Mira2', job = 'WHM', sub = 'BLM', owner = player:getID() })
plans.syncSlots(plan, function(n) return n == 'mira2' and { job = 'WHM', sub = 'BLM' } or nil end)
slotOf(plan, 'mira2').rs = { num = whmSet.num, hash = R.idHash(whmSet.id), job = 'WHM', name = 'My WHM' }
A.touch(player)
plans.flush(player)
run('export fight')
local file = T.disk[plans.SHARE_DIR .. '/fight.plan.txt']
check(file ~= nil and not file:find('mira', 1, true), 'the share file, without names')
local shared = assert(plans.parse(file))
check(type(shared.rulesets) == 'table' and #shared.rulesets == 2, 'it carries the two sets of the player\'s own its slots name, one copy each: ' .. tostring(shared.rulesets and #shared.rulesets))
local whmCopy = nil
for n, one in ipairs(shared.rulesets or {}) do
    whmCopy = one.name == 'My WHM' and n or whmCopy
end

local slotSets = {}
for place = 1, 5 do
    local slot = shared.slots[1][place]
    local ref = slot and refOf(slot, slot.job) or nil
    slotSets[#slotSets + 1] = slot and (type(ref) == 'table' and string.format('set%s', tostring(ref.set)) or tostring(ref)) or '-'
end

check(table.concat(slotSets, ' ') == string.format('set%d set%d alliance set%d -', whmCopy, 3 - whmCopy, whmCopy), 'the slots point at the copies and name the built-in: ' .. table.concat(slotSets, ' '))
check(shared.rulesets[whmCopy].job == 'WHM' and #shared.rulesets[whmCopy].rules == 2 and shared.rulesets[whmCopy].rules[1]:find('CURE', 1, true) ~= nil,
    'a copy: the job, the name and every rule as text')

-- the share code holds the same, and is read back the same
local share = plans.toShare(plans.saved(plans.readStore(), player:getID(), 'fight').plan, nil, function(r) return plans.setCopy(player, r) end)
local code = assert(plans.encode(share))
local back = assert(plans.parse(code))
check(#back.rulesets == 2 and plans.text(back) == plans.text(plans.parse(plans.fileText(share))), 'the share code and the share file carry the same plan')

-- ---------------------------------------------------------------- import on another character
local other = T.entity({ id = 5, name = 'Second', job = 'WHM', sub = 'BLM' })
A.ensure(other).out = {}
-- he has a set with exactly the rules of My WHM already (another name): it is used, not copied
local his = ownSet(5, 'WHM', 'Healer', { rule('PARTY', 'HPP_LT', 70, 'family', 'CURE'), rule('PARTY_FALLEN', 'ALWAYS', nil, 'family', 'RAISE') })
local before = #raw.sets
other.lines = {}
plans.command(other, { 'import', 'fight' })
local importSaid = table.concat(other.lines, ' / ')
check(importSaid:find('Rule Sets of the plan: 1 added to yours, 1 you had already.', 1, true) ~= nil, 'import: ' .. importSaid)
check(#raw.sets == before + 1 and raw.sets[#raw.sets].owner == 5 and raw.sets[#raw.sets].name == 'Tank' and raw.sets[#raw.sets].num ~= pldSet.num,
    'the new set is his, under a new number')
local imported = plans.saved(plans.readStore(), 5, 'fight').plan
local refs = {}
for place = 1, 5 do
    local slot = imported.slots[1][place]
    local ref = slot and refOf(slot, slot.job) or nil
    refs[#refs + 1] = slot and (type(ref) == 'table' and ref.name or tostring(ref)) or '-'
end

check(imported.rulesets == nil and table.concat(refs, ' ') == 'Healer Tank alliance Healer -', 'his saved plan names his own sets: ' .. table.concat(refs, ' '))
other.lines = {}
plans.command(other, { 'import', 'fight', 'as', 'fight2' })
check(#raw.sets == before + 1 and table.concat(other.lines, ' '):find('0 added to yours, 2 you had already', 1, true) ~= nil,
    'imported again: nothing is copied twice')

-- (fix 9, soak S) his set with the same rules under ids that are not r1..rn (edited: rows removed, added): still found
local third = T.entity({ id = 6, name = 'Third', job = 'WHM', sub = 'BLM' })
A.ensure(third).out = {}
local edited = { rule('PARTY', 'HPP_LT', 70, 'family', 'CURE'), rule('PARTY_FALLEN', 'ALWAYS', nil, 'family', 'RAISE') }
edited[1].id, edited[2].id = 'r3', 'r7'
local thirdSet = assert(G.save({ op = 'save', num = 0, job = 'WHM', name = 'Edited', rules = edited }, 6))
check(thirdSet.rules[1].id == 'r3' and thirdSet.rules[2].id == 'r7', 'the stand-in keeps the edited ids r3 and r7')
local thirdBefore = #raw.sets
third.lines = {}
plans.command(third, { 'import', 'fight' })
check(T.said(third, '1 added to yours, 1 you had already') ~= nil and #raw.sets == thirdBefore + 1,
    'a set with the same rules under other ids is used, not copied: ' .. table.concat(third.lines, ' / '))
third.lines = {}
plans.command(third, { 'import', 'fight', 'as', 'fight3' })
check(T.said(third, '0 added to yours, 2 you had already') ~= nil and #raw.sets == thirdBefore + 1, 'and imported twice: nothing copied')

-- (fix 11, regression 4) his set keeps a condition as a one-entry conds list (written without the editor), the plan carries it
-- as cond: the same rules, used, not copied
local fourth = T.entity({ id = 7, name = 'Fourth', job = 'WHM', sub = 'BLM' })
A.ensure(fourth).out = {}
local shaped = ownSet(7, 'WHM', 'Shaped', { rule('PARTY', 'HPP_LT', 70, 'family', 'CURE'), rule('PARTY_FALLEN', 'ALWAYS', nil, 'family', 'RAISE') })
local kept = nil
for _, set in ipairs(raw.sets) do
    if set.owner == 7 and set.num == shaped.num then
        kept = set
    end
end

kept.rules[1].conds, kept.rules[1].cond = { kept.rules[1].cond }, nil
local fourthBefore = #raw.sets
fourth.lines = {}
plans.command(fourth, { 'import', 'fight' })
check(T.said(fourth, '1 added to yours, 1 you had already') ~= nil and #raw.sets == fourthBefore + 1 and kept.rules[1].cond == nil,
    '(fix 11) a set kept with conds = { one } is the same as one with cond: ' .. table.concat(fourth.lines, ' / '))

-- a carried set that fails the checks is left out and said; the plan still comes in
local bad = plans.parse(file)
bad.rulesets[1].rules = { 'garbage;;' }
local badFile = plans.fileText(plans.toShare(bad))
T.disk[plans.SHARE_DIR .. '/bad.plan.txt'] = badFile
other.lines = {}
plans.command(other, { 'import', 'bad', 'as', 'bad' })
check(T.said(other, '^Not added: ') ~= nil and T.said(other, '^Imported the plan bad') ~= nil, 'a set that fails the checks: not added, said; the plan is imported')

-- a plan the launcher imported keeps its sets until it is first loaded: then they are added
local launcherPlan = plans.parse(file)
launcherPlan.name = 'fromlauncher'
plans.keep(5, 'fromlauncher', launcherPlan, true)
local count = #raw.sets
other.lines = {}
plans.command(other, { 'load', 'fromlauncher' })
check(T.said(other, '0 added to yours, 2 you had already') ~= nil and #raw.sets == count and plans.saved(plans.readStore(), 5, 'fromlauncher').plan.rulesets == nil,
    'a launcher import: its sets are added (or found) at the first load, and the saved plan names them from then on')

-- a plan loaded with nobody out: its sets are in force for whoever is lined up in their places later
other.lines = {}
plans.command(other, { 'load', 'fight' })
-- (2026-12-16) the count names the places whose version 1 rs is left (commands.load); with plans the gambits are always in force
check(plans.working(other).rsOn == true and T.said(other, 'places with a set have a member') ~= nil, 'loaded with nobody out: in force for later')
local later = T.entity({ id = 21000077, name = 'Late', job = 'WHM', sub = 'BLM', owner = 5 })
local wp = plans.working(other)
wp.slots[1][1].name = 'late'
check(type(plans.ruleSetOf(other, later, xi.job.WHM)) == 'table', 'a member seated in the place later follows its set')

-- ---------------------------------------------------------------- old codes, sizes
local old = plans.clean({ name = 'old', lineup = { { 'a' } }, slots = { { { job = 'WHM', name = 'a' } }, {}, {} } }, true)
check(slotOf(old, 'a').rs == nil and plans.ruleSetOf(player, mira, xi.job.WHM) ~= nil, 'a plan from before: no slot names a set (the members keep their choice)')
check(plans.cleanRs({ num = 3 }, {}) == nil and plans.cleanRs({ set = 4 }, { {} }) == nil and plans.cleanRs('stock', {}) == nil and plans.cleanRs('auto', {}) == 'auto',
    'a slot\'s set: only what it may be')
-- a full alliance of members on seventeen different sets of the player's own still fits one share code
local big = plans.empty()
local stock = R.stockSet('WHM', 'alliance')
for n = 1, 17 do
    local copy = {}
    for i, one in ipairs(stock.rules) do
        copy[i] = G.encodeRule(one, i)
    end

    copy[1] = copy[1]:gsub('75', tostring(n))
    big.rulesets = big.rulesets or {}
    big.rulesets[n] = { job = 'WHM', name = string.format('Set %d', n), rules = copy }
    local party = n <= 5 and 1 or (n <= 11 and 2 or 3)
    big.slots[party][#big.slots[party] + 1] = { job = 'WHM', rs = { set = n } }
end

local bigCode, why = plans.encode(plans.clean(big, false))
check(bigCode ~= nil and #bigCode <= plans.MAX_CODE, string.format('seventeen carried White Mage sets of %d rules: one share code of %s characters (at most %d) %s', #stock.rules,
    tostring(bigCode and #bigCode), plans.MAX_CODE, tostring(why)))
local bigBack = bigCode and plans.parse(bigCode) or nil
check(bigBack ~= nil and #bigBack.rulesets == 17, 'and it is read back whole')
io.write(string.format('a share code with 17 carried sets of %d rules: %d characters\n', #stock.rules, bigCode and #bigCode or -1))

-- (2026-12-15, review P1) the Squads menu sends that code in parts of 80 characters (servermenu squadally.lua sendCode):
-- every part is taken, up to the last one, in order; a part that did not arrive is named, not read as a broken code
local function sendCode(name, total, skip)
    run(total and string.format('code begin %d', total) or 'code begin')
    local count = math.ceil(#bigCode / 80)
    for i = count, 1, -1 do -- (in any order)
        if not skip or not skip[i] then
            run(string.format('code part %d %s', i, bigCode:sub((i - 1) * 80 + 1, i * 80)))
        end
    end

    return run(string.format('code end %s', name)), count
end

local menuSaid, partCount = sendCode('menubig')
check(partCount > 200 and menuSaid:find('squadpanel:alimp|menubig', 1, true) ~= nil and plans.saved(plans.readStore(), player:getID(), 'menubig') ~= nil,
    string.format('the menu sends a code of %d characters in %d parts: it is imported (%s)', #bigCode, partCount, menuSaid:sub(1, 200)))
menuSaid = sendCode('menugap', nil, { [3] = true, [250] = true })
check(menuSaid:find('Not imported: parts 3, 250 of ', 1, true) ~= nil and menuSaid:find('squadpanel:alimp|-', 1, true) ~= nil
    and plans.saved(plans.readStore(), player:getID(), 'menugap') == nil, 'parts missing on the way: named, nothing imported: ' .. menuSaid:sub(1, 120))
menuSaid = sendCode('menutail', partCount, { [partCount] = true })
check(menuSaid:find(string.format('Not imported: part %d of %d did not arrive', partCount, partCount), 1, true) ~= nil,
    'a menu that says how many parts come ("code begin <parts>"): a lost last part is named too: ' .. menuSaid:sub(1, 120))
run('code begin')
run('code part 801 AP1zz')
menuSaid = run('code end menufar')
check(menuSaid:find('had no number from 1 to 800', 1, true) ~= nil, 'a part numbered beyond the most there can be: said')
run('code begin')
for i = 1, 700 do
    run(string.format('code part %d %s', i, string.rep('x', 100)))
end

menuSaid = run('code end menulong')
check(menuSaid:find(string.format('longer than %d characters', plans.MAX_CODE), 1, true) ~= nil, 'a code over the most characters: said')

T.done()
