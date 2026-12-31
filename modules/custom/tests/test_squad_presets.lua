-- (2026-12-13, Discord #suggestions: Dragus "Squad Party Presets", Jaymz "Squad menu pagination") !squad preset
-- (squad_presets.lua), the page form of !squad panel (!squad panel <slots>) and Call all with characters out: the real
-- squad.lua and squad_presets.lua with stand-ins for the engine; no server, no database, nothing is written.
--   luajit test_squad_presets.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                 <server>/scripts/enum/job_ability.lua <server>/sql
-- The stand-ins are those of test_squad_item_commands.lua: this file runs that file's set-up part and continues.
arg[0] = arg[0] or string.format('%s/../tests/test_squad_presets.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)

local body = [==[
do
local WHM, RDM, BRD, THF, MNK = 3, 5, 10, 6, 2
package.preload['modules/custom/lua/squad_presets'] = function() return dofile(LUA .. '/squad_presets.lua') end
local P = require('modules/custom/lua/squad_presets')
local OUT, DID, LOOKED, PARTY = {}, {}, {}, {}       -- [mate id] = true: out as a character (New)
local NEW = true
rawset(xi, 'hardcore', {})
rawset(xi, 'recruits', {
    mateOut = function(_, mate) return OUT[mate.id] == true end,
    dismissMate = function(_, mate) if not NEW then return false end DID[#DID + 1] = 'home ' .. mate.slot; OUT[mate.id] = nil; return true end,
    callMate = function(_, mate)
        if not NEW then return false end
        DID[#DID + 1] = (OUT[mate.id] and 'here ' or 'call ') .. mate.slot .. ' ' .. mate.mjob .. '/' .. (mate.sjob or 0)
        OUT[mate.id] = true
        return true
    end,
    lookNow = function(_, mate) LOOKED[#LOOKED + 1] = mate.slot end,
})
local function cardChar(mate)
    local c = { engaged = false }
    function c:getID() return 21000000 + mate.id end
    function c:getObjType() return xi.objType.PC end
    function c:getZoneID() return 116 end
    function c:isEngaged() return self.engaged end
    return setmetatable(c, { __index = function() return function() return 0 end end })
end
rawset(xi, 'v2', { member = { cardOf = function(m) if m:getID() > 21000000 then return m:getID() - 21000000, 4 end end } })

local TIMERS = {}
local function world(mates)
    local p = reset({})
    W.squad = {}
    for slot, m in pairs(mates) do
        local jobs = {}
        for _, j in ipairs({ WAR, MNK, WHM, RDM, THF, BRD }) do jobs[j] = { level = 60, exp = 0 } end
        W.squad[#W.squad + 1] = { id = 100 + slot, slot = slot, name = m[1], mjob = m[2], sjob = m[3] or 0, jobs = jobs, equip = {}, race = 1, face = 0 }
        OUT[100 + slot] = m.out
    end
    table.sort(W.squad, function(a, b) return a.slot < b.slot end)
    p.lv, p.chars, PARTY, TIMERS, DID, LOOKED = {}, {}, {}, {}, {}, {}
    function p:getParty()
        local all = { self }
        for _, m in ipairs(W.squad) do if OUT[m.id] then all[#all + 1] = p.chars[m.id] or cardChar(m) end end
        for _, m in ipairs(PARTY) do all[#all + 1] = m end
        return all
    end
    p.getPartyWithTrusts = p.getParty
    function p:getLocalVar(k) return self.lv[k] or 0 end
    function p:setLocalVar(k, v) self.lv[k] = v end
    function p:hasStatusEffect() return false end
    function p:isEngaged() return self.fighting == true end
    function p:isInMogHouse() return self.mh == true end
    function p:timer(ms, fn) TIMERS[#TIMERS + 1] = { ms, fn } end
    function p:hasJobUnlocked() return true end
    function p:hasJob() return true end
    function p:getJobLevel() return 60 end
    return p
end
local function flush(p) local at = {} for _, t in ipairs(TIMERS) do at[#at + 1] = t[1]; t[2](p) end TIMERS = {} return table.concat(at, ',') end
local function did() local s = table.concat(DID, ' | ') DID = {} return s end
local SIX = { [1] = { 'Tank', WAR, MNK }, [2] = { 'Heal', WHM, RDM }, [3] = { 'Sing', BRD, WHM }, [4] = { 'Stab', THF, WAR },
              [12] = { 'Late', MNK, WAR }, [18] = { 'Last', RDM, WHM } }
local function squad(out) local s = {} for k, m in pairs(SIX) do s[k] = { m[1], m[2], m[3], out = out[k] } end return s end

section('names and numbers')
do
    local p = world(squad({}))
    for _, n in ipairs({ 'Exp party', 'a', 'Zz9 0123456789X', 'ABCDE', 'x y' }) do
        P.setName(p, 2, n)
        check(P.name(p, 2) == n, 'the name comes back as it was: ' .. n .. ' / ' .. P.name(p, 2))
    end
    for _, v in pairs(p.vars) do check(v < 2 ^ 31 and v == math.floor(v), 'a char var holds it') end
    P.setName(p, 2, 'Nuke|Burn%n;--far too long a name')
    check(P.name(p, 2) == 'NukeBurnnfar to', 'other signs are dropped, 15 letters at most: ' .. P.name(p, 2))
    P.setName(p, 2, '')
    check(P.name(p, 2) == 'Preset 2', 'no name: Preset 2')
end

section('save')
local saved
do
    local p = world(squad({}))
    check(has(run(p, 'preset', 'save', '1', 'Exp'), 'call the ones you want first') and not P.exists(p, 1), 'nobody out: nothing is saved')
    check(has(run(p, 'preset'), 'No presets yet'), 'the list is empty')
    p = world(squad({ [1] = true, [2] = true, [12] = true }))
    run(p, 'order', '12,2,1')
    p.vars.SQUAD_FOODM_102 = nil
    local meals = require('modules/custom/lua/squad_meals')
    p.vars[meals.pickVar(102)] = 4356
    local said = run(p, 'preset', 'save', '1', 'Exp', 'party')
    local first = {}
    for _, m in ipairs(P.members(p, W.squad, 1)) do first[#first + 1] = m.mate.slot .. ':' .. m.mjob .. '/' .. m.sjob .. (m.food > 0 and (' ' .. m.food) or '') end
    check(#first == 3 and has(table.concat(first, ','), '2:3/5 4356'), 'who is out, their jobs and food: ' .. table.concat(first, ','))
    check(has(said, 'Saved preset 1. Exp party:') and has(said, 'Heal WHM/RDM'), 'it says what was saved: ' .. said)
    local order = xi.squad.orderedSquad(p, W.squad)
    check(first[1]:match('^%d+') == tostring(order[1].slot), 'in your call order')
    run(p, 'preset', 'save', 'Nukes')
    check(P.exists(p, 2) and P.name(p, 2) == 'Nukes', 'without a number: the first free one')
    check(has(run(p, 'preset', 'save', '9', 'x'), 'from 1 to 5'), 'no preset 9')
    OUT[112] = nil
    run(p, 'preset', 'save', '1')
    check(#P.members(p, W.squad, 1) == 2 and P.name(p, 1) == 'Exp party', 'saved over: the old mates are gone from it, the name stays')
    check(p.vars[P.mateVar(112, 1)] == 0, 'and its var is cleared')
    for k, v in pairs(p.vars) do
        if k:find('PRENAME', 1, true) then check(not k:match('^SQUAD_[A-Z_]*_%d+_?%d*$'), 'a name is not read as a mate setting by the launcher: ' .. k) end
    end
end

section('call, New bodies')
do
    local p = world(squad({ [1] = true, [2] = true, [3] = true }))
    run(p, 'order', 'reset')
    run(p, 'preset', 'save', '1', 'A')
    -- another day: the bard is out on another job, the tank is home, two others are out
    OUT[101], OUT[104], OUT[112] = nil, true, true
    W.squad[3].mjob, W.squad[3].sjob = RDM, WHM
    W.squad[1].mjob, W.squad[1].sjob = MNK, WAR
    DID = {}
    local said = run(p, 'preset', 'call', 'a')
    check(did() == 'home 4 | home 12', 'the two that are not in it go home first')
    check(W.squad[3].mjob == BRD and W.squad[3].sjob == WHM and W.squad[1].mjob == WAR and W.squad[1].sjob == MNK, 'the jobs are the preset\'s')
    check(table.concat(LOOKED, ',') == '3', 'the character that is out takes its new jobs at once')
    check(flush(p) == '3000' and did() == 'call 1 1/2', 'the one that was home is called when the others have left')
    check(not has(said, 'dismiss and call them again'), 'no "dismiss and call them again"')
    check(has(run(p, 'preset', 'call', '1'), 'still being called') and did() == '', 'a second press while it is being called: refused')
    p.lv.SQUAD_PRESET_BUSY = 0
    check(has(run(p, 'preset', 'call', '1'), 'is with you') and did() == '' and #TIMERS == 0, 'everyone there already: nothing happens')
    run(p, 'job', '2', 'BLM')
    check(has(table.concat(p.printed, '\n'), 'dismiss and call them again'), 'a job change by hand still says it')
end

section('call: the party has other people in it')
do
    local p = world(squad({ [1] = true, [2] = true, [3] = true, [4] = true, [12] = true }))
    run(p, 'preset', 'save', '1', 'Five')
    for k in pairs(OUT) do OUT[k] = nil end
    local friend = setmetatable({ getID = function() return 9 end, getObjType = function() return xi.objType.PC end, getZoneID = function() return 116 end,
        isEngaged = function() return false end }, { __index = function() return function() return 0 end end })
    PARTY = { friend }
    local said = run(p, 'preset', 'call', '1')
    local waits = flush(p)
    check(has(said, 'has no room for Late') and waits == '0,1500,3000,4500', 'a friend in the party: four come, the last is named: ' .. waits)
    local d = did()
    check(d == 'call 1 1/2 | call 2 3/5 | call 3 10/3 | call 4 6/1', 'in the preset\'s order: ' .. d)
end

section('refused: nothing is sent home')
do
    local p = world(squad({ [1] = true }))
    run(p, 'preset', 'save', '1', 'A')
    OUT[102] = true
    p.fighting = true
    check(has(run(p, 'preset', 'call', '1'), 'Not in a fight') and did() == '', 'you fight')
    p.fighting = false
    local c = cardChar(W.squad[2]); c.engaged = true
    p.chars = { [102] = c }
    check(has(run(p, 'preset', 'call', '1'), 'Not in a fight') and did() == '', 'a mate fights')
    p.chars = {}
    p.mh = true
    check(has(run(p, 'preset', 'call', '1'), 'Mog House') and did() == '', 'in a Mog House')
    p.mh = false
    xi.v2.arena = { closed = function() return 'begun' end }
    check(has(run(p, 'preset', 'call', '1'), 'nobody was sent home') and did() == '', 'in a battlefield nobody can enter')
    xi.v2.arena = { closed = function() return 'instance' end }
    OUT[101] = nil
    check(has(run(p, 'preset', 'call', '1'), 'cannot come to you here now, so nobody was sent home') and did() == '', 'in an instance, one that is not with you is wanted')
    OUT[101] = true
    run(p, 'preset', 'call', '1')
    local doneThere = did()
    check(doneThere:find('2', 1, true) ~= nil, string.format('... all wanted are with you, the other goes home: %s', doneThere))
    xi.v2.arena = nil
    check(has(run(p, 'preset', 'call', '4'), 'no such preset') and has(run(p, 'preset', 'call'), 'no such preset'), 'no such preset')
    check(has(run(p, 'preset', 'dance'), '!squad preset'), 'another word: the usage')
end

section('delete, rename, a mate that is deleted')
do
    local p = world(squad({ [1] = true, [2] = true }))
    run(p, 'preset', 'save', '3', 'Old')
    run(p, 'preset', 'name', '3', 'New', 'name')
    check(P.name(p, 3) == 'New name', 'another name')
    P.forget(p, 101)
    check(#P.members(p, W.squad, 3) == 1, 'a deleted mate is not in it any more')
    P.forget(p, 102)
    check(has(run(p, 'preset', 'call', '3'), 'has no mates any more') and did() == '', 'all its mates deleted: said, nobody is sent home')
    run(p, 'preset', 'delete', '3')
    check(not P.exists(p, 3) and p.vars.SQUAD_PRESETMASK == 0, 'deleted')
    local h = assert(io.open(LUA .. '/squad.lua', 'rb')); local src = h:read('*a'); h:close()
    check(src:find("squad_presets').forget(player, mate.id)", 1, true) ~= nil, '!squad delete clears its place')
end

section('the menu: !squad panel <slots>')
do
    local p = world(squad({ [1] = true, [4] = true }))
    run(p, 'preset', 'save', '2', 'Duo')
    local whole, page, none = run(p, 'panel'), run(p, 'panel', '2,12'), run(p, 'panel', '7')
    local function n(text, head) local c = 0 for line in (text .. '\n'):gmatch('(.-)\n') do if line:find('^squadpanel:' .. head) then c = c + 1 end end return c end
    check(n(whole, '%d+|') == 6 and n(page, '%d+|') == 6, 'every mate has its main line in both')
    check(n(whole, 'opt|') == 6 and n(whole, 'jl|') == 6 and n(whole, 'delay|') == 6 and n(whole, 'page|') == 0, 'without slots: everything, as before')
    check(n(page, 'page|2,12') == 1 and n(page, 'opt|') == 2 and n(page, 'jl|') == 2 and n(page, 'delay|') == 2 and n(page, 'pos|') == 2 and n(page, 'atk|') == 2 and n(page, 'rf|') == 2,
        'with slots: those two mates only')
    check(has(page, 'squadpanel:opt|2|') and has(page, 'squadpanel:opt|12|'), 'slots 2 and 12')
    check(n(page, 'rs|') == 4 and has(page, 'squadpanel:rs|1|') and has(page, 'squadpanel:rs|4|'), 'the Rules line also for the two that are out')
    check(n(none, 'page|') == 0 and n(none, 'opt|') == 6, 'no such slot: the whole answer')
    check(has(whole, 'panelpage,presets1') and has(page, 'squadpanel:end'), 'the menu is told it can ask that way')
    check(has(whole, 'squadpanel:preset|2|Duo|1:WAR/MNK#0,4:THF/WAR#0'), 'the presets are in the answer (#0: their job rules)')
    for line in (whole .. '\n' .. page):gmatch('[^\n]+') do if line:find('cap3|', 1, true) or line:find('preset|', 1, true) then check(#line < 150, 'the line fits: ' .. #line) end end
end

section('Call all with characters out')
do
    local p = world(squad({ [1] = true, [2] = true, [3] = true }))
    OUT[101], OUT[102], OUT[103] = true, true, true
    local said = run(p, 'call', 'all')
    flush(p)
    local d = did()
    check(has(d, 'call 4') and has(d, 'call 12') and not has(d, 'call 18'), 'three are out, so two more come (before: none did): ' .. d)
    check(has(said, 'so Last stays home'), 'and the sixth is named')
end

-- (2026-12-16, Discord blitz) a preset keeps each mate's Rule Set for its job; a call makes it the choice again
local R = require('modules/custom/lua/squad_rulesets')
local realLoad, realCommand = R.load, xi.squad.command
local function storeOf(sets)
    local s = { byNum = {}, byId = {}, list = {}, problems = {} }
    for _, set in ipairs(sets) do s.byNum[set.num], s.byId[set.id] = set, set; s.list[#s.list + 1] = set end
    return s
end
local TANK, HEAL, HEAL2, WAR2 = { num = 7, id = 'tank-b', job = 'WAR' }, { num = 12, id = 'heal-a', job = 'WHM' },
    { num = 13, id = 'heal-b', job = 'WHM' }, { num = 9, id = 'war-c', job = 'WAR' }
local STORE = storeOf({ TANK, HEAL, HEAL2, WAR2 })
R.load = function() return STORE end
xi.squad.command = function(p, action, a1, ...)
    if action == 'reapply' then DID[#DID + 1] = 'reapply ' .. tostring(a1) return end
    return realCommand(p, action, a1, ...)
end
local function choice(p, id, job) return R.selectedNum(p, id, job) .. '/' .. (p.vars[R.hashVarName(id, job)] or 0) end

section('Rule Sets in a preset, New bodies')
do
    local p = world(squad({ [1] = true, [2] = true }))
    R.select(p, 101, WAR, TANK)
    R.select(p, 102, WHM, nil)
    run(p, 'preset', 'save', '1', 'RS')
    check(p.vars[P.rsVar(101, 1)] == 7 and p.vars[P.rsHashVar(101, 1)] == R.idHash('tank-b'), 'save: the set and its id check')
    check(p.vars[P.rsVar(102, 1)] == -1 and (p.vars[P.rsHashVar(102, 1)] or 0) == 0, 'save: its job rules are kept as -1')
    for k in pairs(p.vars) do
        if k:find('PRERS', 1, true) then check(k:match('^SQUAD_[A-Z_]*_101_1$') or k:match('^SQUAD_[A-Z_]*_102_1$'), 'the launcher reads the mate id first: ' .. k) end
    end

    -- changed since: the healer got a set, the tank none
    R.select(p, 102, WHM, HEAL2)
    R.select(p, 101, WAR, nil)
    DID = {}
    local said = run(p, 'preset', 'call', '1')
    check(choice(p, 101, WAR) == '7/' .. R.idHash('tank-b') and choice(p, 102, WHM) == '0/0', 'call: the preset\'s sets are the choices again')
    local d = did()
    check(d == 'reapply 1 | reapply 2' and #LOOKED == 0, 'both build their rules again where they stand (no job change): ' .. d)
    check(has(said, 'is with you'), 'nobody else is called: ' .. said)

    p.lv.SQUAD_PRESET_BUSY = 0
    run(p, 'preset', 'call', '1')
    check(did() == '' and #TIMERS == 0, 'the same job and set: nothing happens')

    -- the tank's set got a new number: followed by its id
    STORE = storeOf({ { num = 8, id = 'tank-b', job = 'WAR' }, HEAL, HEAL2, WAR2 })
    R.select(p, 101, WAR, WAR2)
    p.lv.SQUAD_PRESET_BUSY = 0
    run(p, 'preset', 'call', '1')
    check(choice(p, 101, WAR) == '8/' .. R.idHash('tank-b') and did() == 'reapply 1', 'a set with a new number is found by its id')

    -- the tank's set was deleted: the current choice stays, said once
    STORE = storeOf({ HEAL, HEAL2, WAR2 })
    R.select(p, 101, WAR, WAR2)
    p.lv.SQUAD_PRESET_BUSY = 0
    said = run(p, 'preset', 'call', '1')
    check(choice(p, 101, WAR) == '9/' .. R.idHash('war-c') and did() == '', 'a deleted set: the choice stays, no reapply')
    check(has(said, 'Tank keeps its Rule Set: set 7 of this preset is gone.'), 'and it is said: ' .. said)
    for line in said:gmatch('[^\n]+') do check(#line <= 150, 'the line fits: ' .. #line) end

    -- a preset saved before this: nothing kept, the choice is left alone
    p.vars[P.rsVar(101, 1)], p.vars[P.rsHashVar(101, 1)] = 0, 0
    p.lv.SQUAD_PRESET_BUSY = 0
    run(p, 'preset', 'call', '1')
    check(choice(p, 101, WAR) == '9/' .. R.idHash('war-c') and did() == '', 'an older preset: the choice is not touched')
    STORE = storeOf({ TANK, HEAL, HEAL2, WAR2 })

    -- another job now, and another set for the preset's job: the job comes back, its set with it, no reapply on top
    W.squad[2].mjob = RDM
    R.select(p, 102, WHM, HEAL)
    p.lv.SQUAD_PRESET_BUSY = 0
    run(p, 'preset', 'call', '1')
    check(W.squad[2].mjob == WHM and choice(p, 102, WHM) == '0/0', 'job and set are the preset\'s')
    d = did()
    check(table.concat(LOOKED, ',') == '2' and d == '', 'the character takes its job (and that job\'s set) by itself: ' .. table.concat(LOOKED, ',') .. ' / ' .. d)

    -- the menu line: the set number after the jobs; the menu\'s own reading still finds slot and jobs
    p.vars[P.rsVar(101, 1)], p.vars[P.rsHashVar(101, 1)] = 7, R.idHash('tank-b')
    local panel = run(p, 'panel')
    local line = panel:match('squadpanel:preset|1|[^\n]*') or ''
    check(line == 'squadpanel:preset|1|RS|1:WAR/MNK#7,2:WHM/RDM#0', 'the menu line: ' .. line)
    local seen = {}
    for s, jobs in (line:match('^squadpanel:preset|%d+|[^|]*|(.*)$') or ''):gmatch('(%d+):([%u%?/]+)') do seen[#seen + 1] = s .. ':' .. jobs end
    check(table.concat(seen, ',') == '1:WAR/MNK,2:WHM/RDM', 'servermenu 1.75 reads it as before: ' .. table.concat(seen, ','))
end
xi.squad.command = realCommand

section('Call, Classic (Trusts)')
do
    NEW = false
    local p = world(squad({}))
    local trusts = {}
    local function trust(id) return setmetatable({ getID = function() return 5000 + id end, getObjType = function() return xi.objType.TRUST end, getZoneID = function() return 116 end,
        isEngaged = function() return false end, getLocalVar = function(_, k) return k == 'SQUAD_ID' and id or 0 end }, { __index = function() return function() return 0 end end }) end
    function p:getPartyWithTrusts() local all = { self } for _, t in ipairs(trusts) do all[#all + 1] = t end return all end
    function p:getParty() return { self } end
    SquadDismissMate = function(t) for i, o in ipairs(trusts) do if o == t then table.remove(trusts, i) end end DID[#DID + 1] = 'off ' .. (t:getID() - 5000); return true end
    trusts = { trust(101), trust(102) }
    run(p, 'preset', 'save', '1', 'T')
    check(#P.members(p, W.squad, 1) == 2, 'two Trusts are saved')
    trusts = { trust(101), trust(103) }
    W.squad[1].mjob = MNK
    W.squad[1].sjob = 0
    DID = {}
    run(p, 'preset', 'call', '1')
    check(did() == 'off 103 | off 101', 'the one not in it goes; the one whose job changed is sent off to come back as Apply does')
    check(#TIMERS == 2, 'two come: one again, one called')
end

section('Rule Sets in a preset, Classic (Trusts)')
do
    local p = world(squad({}))
    local trusts = {}
    local function trust(id) return setmetatable({ getID = function() return 5000 + id end, getObjType = function() return xi.objType.TRUST end, getZoneID = function() return 116 end,
        isEngaged = function() return false end, getLocalVar = function(_, k) return k == 'SQUAD_ID' and id or 0 end }, { __index = function() return function() return 0 end end }) end
    function p:getPartyWithTrusts() local all = { self } for _, t in ipairs(trusts) do all[#all + 1] = t end return all end
    function p:getParty() return { self } end
    SquadDismissMate = function(t) for i, o in ipairs(trusts) do if o == t then table.remove(trusts, i) end end DID[#DID + 1] = 'off ' .. (t:getID() - 5000); return true end
    trusts = { trust(101), trust(102) }
    R.select(p, 102, WHM, HEAL)
    run(p, 'preset', 'save', '1', 'T')
    DID = {}
    run(p, 'preset', 'call', '1')
    check(did() == '' and #TIMERS == 0, 'Classic, the same jobs and sets: nobody is sent off')
    R.select(p, 102, WHM, HEAL2)
    p.lv.SQUAD_PRESET_BUSY = 0
    run(p, 'preset', 'call', '1')
    check(did() == 'off 102' and choice(p, 102, WHM) == '12/' .. R.idHash('heal-a'), 'Classic, another set: the set comes back and only that Trust is sent off to come back (Apply)')
end
R.load = realLoad
end

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]

local chunk, err = (loadstring or load)(prefix .. body, '=test_squad_presets')
assert(chunk, err)
chunk()
