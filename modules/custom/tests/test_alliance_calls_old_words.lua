-- Alliances (2026-12-13): the words party chat knew before the raid calls (follow, stay, attack, stop, release, spells,
-- abilities, items), with modules/custom/lua/alliance.lua and alliance_calls.lua loaded.
--   1. One party, no alliance: test_v2_requests.lua is run again as it is, with the two files loaded in front of the same
--      handler. Every check of it must pass, as many as without them: an old word keeps its meaning (design principle 9).
--   2. An alliance of three parties, with that test's stand-in server and the real handlers of bots.lua: the old words
--      reach the caller's members across the alliance, a who-word narrows them, "all" is the alliance and "us" your party.
--   luajit test_alliance_calls_old_words.lua <server root>
local ROOT = assert(arg[1], 'usage: test_alliance_calls_old_words.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local realPrint, realTime, realRandom, realExit = print, os.time, math.random, os.exit

local file = assert(io.open(ROOT .. '/modules/custom/tests/test_v2_requests.lua', 'rb'))
local source = file:read('*a'):gsub('\r\n', '\n')
file:close()

-- the stand-in characters of that test, with what alliance.lua asks of a character
local function patched(text)
    local methods = '    function e:getParty() return self.party end\n'
    assert(text:find(methods, 1, true), 'test_v2_requests.lua: the character stand-in has changed')
    return (text:gsub(methods:gsub('%p', '%%%0'), function()
        return methods ..
            '    function e:getAlliance() return self.alliance or self.party end\n' ..
            '    function e:getPartyLeader() return self.party and self.party[1] or nil end\n' ..
            '    function e:isSpawned() return true end\n' ..
            '    function e:getInstance() return nil end\n' ..
            '    function e:addListener() end\n'
    end))
end

-- the two files, loaded where that test has its handler ready (the cut of bots.lua ends before the line that names it)
local LOAD = [[
GetSystemTime = function() return math.floor(now) end
GetEntityByID = function(id) return all[id] end
xi.msg = { channel = { SYSTEM_3 = 6 } }
xi.element = { FIRE = 1, ICE = 2, WIND = 3, EARTH = 4, THUNDER = 5, WATER = 6, LIGHT = 7, DARK = 8 }
xi.job = { WAR = 1, WHM = 3, BLM = 4, RDM = 5, SMN = 15 } -- (2026-12-23: SMN, as that test's own table has it since its avatar orders)
BotChat = function(id, _, text) record(all[id], 4, text) end
xi.bots.partyWords = xi.bots.partyOrder
package.path = ROOT .. '/?.lua;' .. package.path
package.loaded['modules/custom/v2/words'] = xi.v2.words
xi.squad = rawget(xi, 'squad') or {}
xi.squad.alliancesOn = function() return true end -- (2026-12-14: alliances switched on, squad.lua's switch)
ALLIANCE = load('lua/alliance.lua')
CALLS = load('lua/alliance_calls.lua')
CALLS_AGAIN = load('lua/alliance_calls.lua') -- (the map server runs a changed file again)
]]
local HERE = 'local you, mira, lina, sten\n'
assert(source:find(HERE, 1, true), 'test_v2_requests.lua: the place the files are loaded at has changed')

local function summary(text)
    local out = nil
    print = function(line) out = tostring(line) end
    os.exit = function() end -- (that test ends with it)
    local ok, err = pcall(assert(loadstring(text, 'test_v2_requests')))
    print, os.time, math.random, os.exit = realPrint, realTime, realRandom, realExit
    local pass, fail = tostring(out):match('(%d+) passed, (%d+) failed')
    return ok and tonumber(pass) or nil, tonumber(fail), err
end

-- ---------------------------------------------------------------- 1. one party: nothing changes
arg = { ROOT }
local before, beforeFailed, beforeError = summary(source)
check(before ~= nil and before > 150 and beforeFailed == 0, 'test_v2_requests.lua passes as it is: ' .. tostring(beforeError))
ALLIANCE, CALLS = nil, nil
local with, withFailed, withError = summary((patched(source):gsub(HERE:gsub('%p', '%%%0'), function() return LOAD .. HERE end)))
check(CALLS ~= nil and type(CALLS.line) == 'function' and xi.alliance.calls == CALLS, 'the raid calls were loaded for the second run')
check(xi.bots.partyOrder == CALLS.front and CALLS.behind == xi.bots.partyWords, 'and read each line first, in front of the handler that was there')
check(CALLS_AGAIN == CALLS and CALLS.behind ~= CALLS.front, 'the file run a second time keeps its table, and wraps the handler once')
-- (its last checks are one for each line of !squad words, which has the raid words now)
check(with == before + #CALLS.WORDS and withFailed == 0, string.format('with the raid calls loaded every one of its %s checks passes: %s passed, %s failed %s',
    tostring(before), tostring(with), tostring(withFailed), tostring(withError or '')))
check(next(ALLIANCE.records) == nil, 'and no line of it made an alliance record')

-- ---------------------------------------------------------------- 2. an alliance
local marker = '-- ---------------------------------------------------------------- words\n'
local cut = assert(source:find(marker, 1, true), 'test_v2_requests.lua: its first section has changed')
local prelude = patched(source:sub(1, cut - 1)):gsub(HERE:gsub('%p', '%%%0'), function() return LOAD .. HERE end) .. [[
return { world = world, say = say, run = run, asked = asked, heard = heard, entity = entity, state = state,
    now = function() return { you = you, mira = mira, lina = lina, sten = sten, casts = casts, said = said, talked = talked, attacks = attacks } end }
]]
-- (who party talk is handed to, beside how often: bots.lua's talk branch)
local TALK = '{ onParty = function() talked = talked + 1 end }'
assert(prelude:find(TALK, 1, true), 'test_v2_requests.lua: its stand-in for the bots\' talk has changed')
prelude = prelude:gsub(TALK:gsub('%p', '%%%0'), function()
    return '{ onParty = function(_, _, list) talked = talked + 1 TALK_TO = list end }'
end)
local T = assert(loadstring(prelude, 'prelude'))()
local A, C = ALLIANCE, CALLS
local you, mira, lina, sten, koten, paku, hera, vee, zed, ouryu
local partyOf = {}
-- pt1: you, Mira (WHM), Lina (RDM), Sten (WAR). pt2: Koten (WHM), Paku (BLM). pt3: Hera (WHM); or Vee and her Zed (WHM)
local function alliance(shared)
    T.world()
    local w = T.now()
    you, mira, lina, sten = w.you, w.mira, w.lina, w.sten
    A.records, A.index, A.cache, C.seen = {}, {}, {}, {}
    koten, paku, hera = T.entity(20, 'Koten', 1, 3), T.entity(21, 'Paku', 1, 4), T.entity(22, 'Hera', 1, 3)
    vee, zed = T.entity(30, 'Vee', 1), T.entity(31, 'Zed', 1, 3)
    ouryu = T.entity(9, 'Ouryu', 3)
    local parties = { you.party, { koten, paku }, shared and { vee, zed } or { hera } }
    local everyone = {}
    partyOf = {}
    for n, party in ipairs(parties) do
        for _, e in ipairs(party) do
            e.party, e.alliance, partyOf[e.name] = party, everyone, n
            everyone[#everyone + 1] = e
            if e ~= you and e ~= vee then
                e.bot, T.state[e.id] = true, T.state[e.id] or {}
                for id = 1, 300 do e.spells[id] = true end
                if not (shared and n == 3) then
                    A.register(you, e, n)
                end
            end
        end
    end

    lina.spells, sten.spells = { [57] = true, [159] = true }, {}
    A.setFormed(you)
    you.target, sten.fights, you.near = ouryu, ouryu, { ouryu }
end
local function modes(...)
    local out = {}
    for _, e in ipairs({ ... }) do out[#out + 1] = tostring(T.state[e.id].mode) end
    return table.concat(out, ' ')
end
local function casters(id)
    local out = {}
    for _, c in ipairs(T.asked()) do
        if id == nil or c.id == id then out[#out + 1] = c.who .. '>' .. c.target end
    end

    table.sort(out)
    return table.concat(out, ' ')
end

print = function() end

-- ---------------------------------------------------------------- 1b. one party: the lines of review A (2026-12-14)
-- Each line is read twice in a new world: by the old handler alone (the raid calls taken away, as before they were
-- there), and through the whole chain with them. From a player who has used none of this the two must not differ: who
-- casts, who uses what, who stays or follows, what is said, and how often the line went on as talk
local function outcome(line, raid)
    T.world()
    A.records, A.index, A.cache, C.seen = {}, {}, {}, {}
    local w = T.now()
    local had = #w.attacks
    if raid then
        T.say(line)
    else
        local calls = xi.alliance.calls
        xi.alliance.calls = nil
        xi.bots.partyWords(w.you, line)
        xi.alliance.calls = calls
    end

    T.run(6)
    w = T.now()
    local casts = {}
    for _, c in ipairs(w.casts) do casts[#casts + 1] = string.format('%s>%s:%s', c.who, c.target, tostring(c.id)) end
    local members = {}
    for _, e in ipairs({ w.mira, w.lina, w.sten }) do
        members[#members + 1] = string.format('%s %s %d %d', e.name, tostring(T.state[e.id].mode), #e.used, e:getLocalVar('SQUAD_FIGHT_ON_HOLD') > 0 and 1 or 0)
    end

    return string.format('talk %d; casts %s; said %s; attacks %d; %s; record %s', w.talked, table.concat(casts, ' '), table.concat(w.said, ' | '),
        #w.attacks - had, table.concat(members, ', '), tostring(A.record(w.you) ~= nil)), w.talked
end
for _, line in ipairs({ 'everyone ready?', 'everyone go ahead', 'everyone fire', 'everyone hide', 'everyone boost', 'everybody stay', 'to me', 'go to sleep',
    'tactics?', 'Mira go', 'Mira back', 'Sten go ahead', 'swap', 'swap Mira', 'stop casting', 'stop melee', 'stop dps', 'hold off', 'hold on a sec', 'kill',
    'Mira kill it', 'kite it', 'layout ok', 'bring food', 'whm go', 'whm back', 'healers hold on', 'can someone go whm?', 'Mira stay', 'follow',
    'stop', 'cure me', 'all stone', 'sleep well everyone' }) do
    local before1, talk1 = outcome(line, false)
    local with1 = outcome(line, true)
    check(with1 == before1, string.format('"%s" in one party is read as before the raid calls:\n  before: %s\n  now:    %s', line, before1, with1))
    check(talk1 <= 1, string.format('(and "%s" went on as talk once at most)', line))
end

-- a squadmate whose name is a job word is asked by its name, as before
do
    T.world()
    A.records, A.index, A.cache, C.seen = {}, {}, {}, {}
    local w = T.now()
    w.sten.name = 'Sam'
    T.say('Sam stay') T.run(3)
    check(T.state[w.sten.id].mode == 'stay' and T.state[w.mira.id].mode == nil and not T.heard('no sam here'), '"Sam stay" with a squadmate called Sam: it stays')
    T.world()
    A.records, A.index, A.cache, C.seen = {}, {}, {}, {}
    w = T.now()
    w.sten.name = 'War'
    w.you.target = T.entity(9, 'Ouryu', 3)
    w.sten.fights, w.you.near = w.you.target, { w.you.target }
    T.say('War provoke') T.run(4)
    check(#w.sten.used == 1 and not T.heard('no war here'), '"War provoke" with a squadmate called War: it does')
end

-- and the calls that stay calls in one party work through the whole chain
do
    T.world()
    A.records, A.index, A.cache, C.seen = {}, {}, {}, {}
    local w = T.now()
    T.say('hold please') T.run(3)
    check(A.call(w.mira, 'hold') ~= nil and A.call(w.sten, 'hold') ~= nil and T.heard('holding') and w.talked == 0, '"hold please": a call, answered once, not talk')
    T.say('go') T.run(3)
    check(A.call(w.mira, 'hold') == nil and T.heard('hold off'), '"go" ends it')
    w.you.target = T.entity(9, 'Ouryu', 3)
    w.you.near = { w.you.target }
    T.say('keep asleep it') T.run(3)
    check(T.heard('keeping') or T.heard('sleep rule'), '"keep asleep it" answers from the first use (2026-12-16: "sleep adds" is no call any more)')
    T.say('tank swap') T.run(3)
    check(T.heard('no other tank') or T.heard('no tank here'), 'and "tank swap"')
    T.say('everyone hold') T.run(3)
    check(A.call(w.lina, 'hold') ~= nil and T.heard('everyone: holding'), '"everyone hold": a call for all, in one party too')
end

alliance() T.say('follow') T.run(3)
check(modes(mira, lina, sten, koten, paku, hera) == 'follow follow follow follow follow follow', '"follow": all three parties')
alliance() T.say('pt2 stay') T.run(3)
check(modes(mira, koten, paku, hera) == 'nil stay stay nil', '"pt2 stay": that party only')
alliance() T.say('Koten stay here') T.run(3)
check(modes(mira, koten, paku) == 'nil stay nil', 'a member of another party by name')
alliance() T.say('pt2 and pt3 stay') T.run(3)
check(modes(mira, koten, paku, hera) == 'nil stay stay stay', '"pt2 and pt3 stay"')
alliance() T.say('whm stay') T.run(3)
check(modes(mira, lina, koten, paku, hera) == 'stay nil stay nil stay', '"whm stay": the White Mages of every party')
alliance() T.say('everyone stay') T.run(3)
check(modes(mira, koten, hera) == 'stay stay stay', '"everyone stay"')
alliance()
local attacks = T.now().attacks
local had = #attacks
T.say('attack') T.run(3)
check(#attacks == had + 6, '"attack": every member, on your target')
alliance() T.say('pt3 attack') T.run(3)
check(#attacks == had + 7 and attacks[#attacks] == 'Hera>Ouryu', '"pt3 attack"')
-- (2026-12-17, the owner: "attack my target" in an alliance fight also marks that monster as the one to kill) an attack for
-- everyone also sets the primary target (the first of the kill order): every member carries it (ALLY_KILL) and its attack
-- order on it (SQUAD_ORDER_TARGET), so the engine's KillTarget names it while the order stands: it is the fight, never an
-- add, and the sleepers leave it alone; any other monster that fights is an add
local function killed() return table.concat(A.kill(you) or {}, ' ') end
xi.bots.state = xi.bots.state or function(id) return T.state[id] end -- (bots.lua's, past the cut this test loads)
alliance() T.say('hold') T.run(3)
check(A.call(mira, 'hold') ~= nil, '(a hold first)')
T.say('attack') T.run(3)
check(killed() == '9' and mira:getLocalVar('ALLY_KILL') == 9 and hera:getLocalVar('ALLY_KILL') == 9 and
    mira:getLocalVar('SQUAD_ORDER_TARGET') == ouryu:getTargID() and hera:getLocalVar('SQUAD_ORDER_TARGET') == ouryu:getTargID(),
    '"attack" for everyone: Ouryu is the primary target, and the attack order names the same monster: ' .. killed())
check(A.call(mira, 'hold') ~= nil and mira:getLocalVar('ALLY_LIFT') == 9 and koten:getLocalVar('ALLY_LIFT') == 9, '"attack" for everyone lifts the hold for Ouryu')
check(#A.kill(you) == 1, '(one primary target)')
T.say('stop') T.run(3)
check(killed() == '', '"stop" for everyone: the primary target the attack set ends with it')
alliance() T.say('pt2 attack') T.run(3)
check(killed() == '' and koten:getLocalVar('SQUAD_ORDER_TARGET') ~= 0 and mira:getLocalVar('SQUAD_ORDER_TARGET') == 0,
    '"pt2 attack": only pt2 goes, nothing is set for everyone')
alliance() T.say('mages attack') T.run(3)
check(killed() == '', '"mages attack": a role: nothing set for everyone')
-- a primary target the player set himself stays his: "stop" leaves it
alliance() T.say('kill it') T.run(3)
T.say('attack') T.run(3)
T.say('stop') T.run(3)
check(killed() == '9', '"kill it", then "attack" on the same monster, then "stop": the primary target stays (the player set it)')
alliance()
local wyrm = T.entity(8, 'Wyrm', 3)
you.near = { ouryu, wyrm }
T.say('kill it') T.run(3)
you.target = wyrm
T.say('attack') T.run(3)
check(killed() == '8 9', '"attack" on another monster: it goes first, the one the player set next: ' .. killed())
T.say('follow') T.run(3)
check(killed() == '9', '"follow" for everyone ends the attack, and the primary target it set; the player\'s stays: ' .. killed())
-- the monster dies: the next of the order, or none
alliance()
wyrm = T.entity(8, 'Wyrm', 3)
you.near = { ouryu, wyrm }
T.say('kill it') T.run(3)
you.target = wyrm
T.say('attack') T.run(3)
wyrm.dead = true
A.tick(GetSystemTime() + 1)
check(killed() == '9', 'the attacked monster dies: the next of the order is first: ' .. killed())
ouryu.dead = true
A.tick(GetSystemTime() + 2)
check(killed() == '', 'and when that one dies too: none')
ouryu.dead = nil
-- one party, a player who never used alliances: the attack works as before, no record and no primary target
T.world()
A.records, A.index, A.cache, C.seen = {}, {}, {}, {}
do
    local w = T.now()
    w.you.target = T.entity(9, 'Ouryu', 3)
    w.sten.fights, w.you.near = w.you.target, { w.you.target }
    local before = #w.attacks
    T.say('attack') T.run(3)
    check(#w.attacks > before and A.record(w.you) == nil and #(A.kill(w.you) or {}) == 0, 'one party, never used alliances: the attack goes, no record, no primary target')
    A.ensure(w.you) -- (a player with plans has a record)
    T.say('attack') T.run(3)
    check(table.concat(A.kill(w.you) or {}, ' ') == '9', 'one party with a record (plans): "attack" sets the primary target too')
end

-- (2026-12-17, review) the primary target an attack for everyone set ends whenever that attack ends, for any reason: the
-- player engages another monster himself (bots.lua xi.bots.memberOrder ends each member's order: it defends the party), and
-- the members go with the player, not back to it (xi.bots.killFirst). One the player set with "kill" stays
do
    local botsFile = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
    local botsSource = botsFile:read('*a'):gsub('\r\n', '\n')
    botsFile:close()
    local function cut(head)
        local at = assert(botsSource:find(head, 1, true), head)
        return botsSource:sub(at, select(2, botsSource:find('\nend\n', at, true)))
    end

    local realOrder, realFirst = xi.bots.memberOrder, xi.bots.killFirst
    assert(loadstring('local state = ...\n' .. cut('xi.bots.memberOrder = function')))(T.state)
    assert(loadstring('local nearCamp, CAMP_FIGHT = ...\n' .. cut('xi.bots.killFirst = function')))(function() return true end, 20)
    local stateBefore = xi.bots.state
    xi.bots.state = function(id) return T.state[id] end
    local defendsBefore = xi.bots.defends
    xi.bots.defends = function() return true end
    GetMobByID = GetMobByID or GetEntityByID
    local zed2 = nil
    alliance()
    zed2 = T.entity(7, 'Zahak', 3)
    you.near = { ouryu, zed2 }
    T.say('attack') T.run(3)
    check(killed() == '9' and A.record(you).attackKill == 9, '(attack Ouryu for everyone: the primary target)')
    -- the player engages Zahak himself
    you.isEngaged = function() return true end
    you.fights, you.target = zed2, zed2
    you.getTarget = function(self) return self.fights end
    ouryu.fights = mira
    for _, member in ipairs({ mira, lina, sten, koten, paku, hera }) do
        xi.bots.memberOrder(member, T.state[member.id], you)
    end

    check((T.state[mira.id] or {}).order == nil, '(the members\' attack orders ended: the leader fights another monster)')
    check(xi.bots.killFirst(mira, you, nil) == nil, 'killFirst: the attack-set primary target is no reason to go back to Ouryu')
    A.tick(GetSystemTime() + 1)
    check(killed() == '' and A.record(you).attackKill == nil, 'the player engaged another monster: no primary target left, the members go with him')
    -- a primary target the player set himself is untouched: before the attack, and after it
    alliance()
    zed2 = T.entity(7, 'Zahak', 3)
    you.near = { ouryu, zed2 }
    you.target = zed2
    T.say('kill it') T.run(3)
    you.target = ouryu
    T.say('attack') T.run(3)
    check(killed() == '9 7', '(the attack goes first, the player\'s Zahak next)')
    for _, member in ipairs({ mira, lina, sten, koten, paku, hera }) do
        T.state[member.id].order = nil -- (the attack ended, however)
    end

    A.tick(GetSystemTime() + 1)
    check(killed() == '7', 'the attack ended: its primary target goes, the one set by "kill" before stays')
    you.target = ouryu
    T.say('attack') T.run(3)
    T.say('kill it') T.run(3)
    for _, member in ipairs({ mira, lina, sten, koten, paku, hera }) do
        T.state[member.id].order = nil
    end

    A.tick(GetSystemTime() + 2)
    check(killed() == '9 7', '"kill it" after the attack makes it the player\'s: it stays when the attack ends: ' .. killed())
    xi.bots.memberOrder, xi.bots.killFirst, xi.bots.defends, xi.bots.state = realOrder, realFirst, defendsBefore, stateBefore
end

-- (review) a line for some members is not "everyone": a tactic run for pt2 whose list says "follow" leaves the primary target
-- an attack for everyone set; an "attack" in such a list sets none
alliance() T.say('attack') T.run(3)
C.limit = { [koten:getID()] = true, [paku:getID()] = true }
C.line(you, 'follow', true) T.run(3)
check(killed() == '9' and (T.state[koten.id] or {}).order == nil and (T.state[mira.id] or {}).order ~= nil,
    'a "follow" limited to pt2 (a tactic run for pt2): pt2 follows, the others attack on, the primary target stays')
C.limit = nil
alliance()
C.limit = { [koten:getID()] = true, [paku:getID()] = true }
C.line(you, 'attack', true) T.run(3)
C.limit = nil
check(killed() == '' and (T.state[koten.id] or {}).order ~= nil and (T.state[mira.id] or {}).order == nil,
    'an "attack" limited to pt2: pt2 attacks, and no primary target is set')

-- the bar's "Attack my target" (!p attack) does the same; "primary" is a word for the same call as "kill"; the menu's label
alliance() C.line(you, 'attack', true) T.run(3)
check(killed() == '9', '"!p attack" for everyone sets the primary target too')
alliance() T.say('primary it') T.run(3)
check(killed() == '9' and T.heard('primary target: Ouryu'), '"primary it": the primary target, answered in those words')
T.say('primary off') T.run(3)
check(killed() == '' and T.heard('primary target cleared'), '"primary off" clears it')
local labelOk = false
for _, e in ipairs(C.catalogue()) do
    labelOk = labelOk or (e.id == 'kill' and e.label == 'Set primary target' and e.call == 'kill it')
end
check(labelOk, 'the menu\'s entry: id kill, label "Set primary target", call "kill it"')

-- (2026-12-14, review 2-B finding 5) "attack <t>" holds, and ends at "follow", "stay", "reset all" and a new "attack"
alliance() T.say('pt3 attack') T.run(3)
check((T.state[hera:getID()] or {}).order ~= nil and hera:getLocalVar('SQUAD_ORDER_TARGET') ~= 0, '(the attack order stands for Hera)')
T.say('follow') T.run(3)
check((T.state[hera:getID()] or {}).order == nil and hera:getLocalVar('SQUAD_ORDER_TARGET') == 0, '"follow" ends an attack order')
T.say('pt3 attack') T.run(3)
T.say('stay') T.run(3)
check((T.state[hera:getID()] or {}).order == nil, '"stay" ends it')
T.say('pt3 attack') T.run(3)
xi.bots.state = xi.bots.state or function(id) return T.state[id] end -- (bots.lua's, past the cut this test loads)
T.say('reset all') T.run(3)
check((T.state[hera:getID()] or {}).order == nil and hera:getLocalVar('SQUAD_ORDER_TARGET') == 0, '"reset all" ends it')
T.say('pt3 attack') T.run(3)
T.say('reset') T.run(3)
check((T.state[hera:getID()] or {}).order == nil and hera:getLocalVar('SQUAD_ORDER_TARGET') == 0, '(fix 6) "reset" ends it too: it shows as a chip')
alliance() T.say('pt2 stop') T.run(3)
check(koten:getLocalVar('SQUAD_FIGHT_ON_HOLD') > os.time() and mira:getLocalVar('SQUAD_FIGHT_ON_HOLD') == 0, '"pt2 stop" disengages that party')

alliance() T.say('cure') T.run(6)
check(#T.asked() == 1 and T.asked()[1].target == 'Tester', '"cure": one cast on you, as before')
alliance() T.say('Koten cure me') T.run(6)
check(casters() == 'Koten>Tester', 'a caster of another party by name')
alliance() T.say('cure Paku') T.run(6)
check(#T.asked() == 1 and T.asked()[1].target == 'Paku', 'a member of another party can be named as the one it is for')
alliance() T.say('pt2 cure me') T.run(6)
check(casters() == 'Koten>Tester', '"pt2 cure me": one of that party')
alliance() T.say('blm stone') T.run(6)
check(casters() == 'Paku>Ouryu', '"blm stone": the Black Mages, and nobody else who has Stone')
alliance() T.say('all stone') T.run(6)
check(casters(159) == 'Hera>Ouryu Koten>Ouryu Lina>Ouryu Mira>Ouryu Paku>Ouryu', '"all stone": every member that has it, in every party')
alliance() T.say('stone') T.run(6)
check(#T.asked() == 1, '"stone": one of them')
alliance() T.say('pt2 stone') T.run(6)
check(casters() == 'Koten>Ouryu Paku>Ouryu', '"pt2 stone": each of that party that can')

alliance() T.say('haste all') T.run(60)
local own, total = true, 0
for _, c in ipairs(T.asked()) do
    total, own = total + 1, own and partyOf[c.who] == partyOf[c.target]
end
check(total == 7 and own, string.format('"haste all": everyone in the alliance, each party by a caster of its own (%s)', casters()))
alliance() T.say('haste us') T.run(40)
check(#T.asked() == 4 and not casters():find('Koten', 1, true) and not casters():find('Hera', 1, true) and not casters():find('Paku', 1, true),
    string.format('"haste us": your own party only, by its own casters (%s)', casters()))
alliance() koten.spells, paku.spells = {}, {} T.say('haste all') T.run(60)
check(#T.asked() == 7 and casters():find('>Koten', 1, true) ~= nil, 'a party with no caster of its own is served by another party\'s')

alliance() T.say('whm 2hr') T.run(4)
check(#mira.used == 1 and #koten.used == 1 and #hera.used == 1 and #sten.used == 0 and mira.used[1].id == 18, '"whm 2hr": each White Mage')
alliance() T.say('2hr') T.run(4)
check(#mira.used + #koten.used + #hera.used + #sten.used == 1, '"2hr": one of them, as before')
alliance() A.setRole(you, '2hr', { 'koten', 'sten' }) T.say('2hr') T.run(4)
check(#koten.used == 1 and #mira.used == 0 and #sten.used == 0, 'with a 2hr role: its first member')
koten.recast['2:0'] = os.time() + 3600 -- (the game keeps every two-hour under recast 0)
T.say('2hr') T.run(4)
check(#sten.used == 1 and #koten.used == 1, 'and then the next')
alliance() T.say('Sten provoke') T.run(4)
check(#sten.used == 1 and sten.used[1].on == 'Ouryu', 'an ability by name')

alliance() T.say('hello there everyone') T.run(3)
check(T.now().talked == 1 and #T.asked() == 0, 'talk in an alliance is talk, once')
alliance() T.say('pt2 are doing great') T.run(3)
check(T.now().talked == 1 and modes(koten) == 'nil', 'a who-word and then talk: talk')
alliance() T.say('hold on a sec') T.run(3)
check(T.now().talked == 1 and A.call(mira, 'hold') == nil, '"hold on a sec" is talk')
alliance() T.say('pt2 hold melee') T.run(3)
check(T.now().talked == 0 and A.call(koten, 'hold').melee and A.call(mira, 'hold') == nil and T.heard('pt2: holding melee') and
    koten:getLocalVar('ALLY_GATES') == 1, 'a raid call: taken, answered, and the engine\'s gate is set')

alliance() koten.dead = true T.say('release') T.run(3)
check(T.state[koten.id].releaseNow == nil and T.heard('release who?'), '"release" in an alliance needs a name')
T.say('Koten release yes') T.run(3)
check(T.state[koten.id].releaseNow == true and T.heard('see you back in town'), '"Koten release yes" sends it home')

A.setCall(you, { paku }, 'to', 'ledge')
T.say('pt2 follow') T.run(3)
check(A.call(paku, 'to') == nil and modes(paku) == 'follow', '"pt2 follow" ends its position call')

-- two players: Vee leads pt3 with her own member
alliance(true) T.say('stay') T.run(3)
check(modes(mira, koten) == 'stay stay' and modes(zed) == 'nil', 'your "stay" leaves the other player\'s member alone')
alliance(true) T.say('Zed stay') T.run(3)
check(modes(zed) == 'nil' and T.heard('Zed is not yours'), 'also by name')
alliance(true) T.say('whm 2hr') T.run(4)
check(#zed.used == 0 and #mira.used == 1 and #koten.used == 1, 'a job word reaches your own on that job')
alliance(true) T.say('cure Zed') T.run(6)
check(#T.asked() == 1 and T.asked()[1].target == 'Zed', 'but her member can be cured by yours')
alliance(true)
xi.bots.partyOrder(vee, 'stay') T.run(3)
check(modes(zed) == 'stay' and modes(mira, koten) == 'nil nil', 'her "stay" reaches hers only')

-- two players in one party: a call is the caller's, chatter is the party's (your bots may answer a visitor's talk)
local function talkTo()
    local out = {}
    for _, e in ipairs(TALK_TO or {}) do out[#out + 1] = e.name end
    table.sort(out)
    return table.concat(out, ' ')
end

T.world()
A.records, A.index, A.cache, C.seen = {}, {}, {}, {}
local w = T.now()
you, mira, lina, sten = w.you, w.mira, w.lina, w.sten
vee = T.entity(30, 'Vee', 1)
vee.party = you.party
table.insert(you.party, vee)
TALK_TO = nil
xi.bots.partyOrder(vee, 'hello there everyone') T.run(3)
check(T.now().talked == 1 and talkTo() == 'Lina Mira Sten', 'a visitor\'s talk in your party is handed to the bots of the party, yours too: ' .. talkTo())
xi.bots.partyOrder(vee, 'stay') T.run(3)
check(modes(mira, lina, sten) == 'nil nil nil', 'her "stay" still moves none of yours')
TALK_TO = nil
alliance() T.say('nice pull everyone') T.run(3)
check(T.now().talked == 1 and talkTo() == 'Hera Koten Lina Mira Paku Sten', 'alone in an alliance your talk reaches the bots of all three parties, as before: ' .. talkTo())

-- a party's own value for a whole-squad setting reaches bots.lua
alliance()
local bots = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb')):read('*a'):gsub('\r\n', '\n')
local from = assert(bots:find('xi.bots.defends = function', 1, true))
local to = select(2, bots:find('\nend\n', from, true))
xi.v2.member = { cardOf = function() return nil end }
assert(loadstring(bots:sub(from, to)))()
you.vars.SQUAD_FIGHT_ON = 1
check(xi.bots.defends(koten, you) and xi.bots.defends(mira, you), 'Defend the party is on for all')
C.command(you, 'defend', { 'off', 'pt2' }, function() end)
check(not xi.bots.defends(koten, you) and xi.bots.defends(mira, you) and xi.bots.defends(hera, you), '!squad defend off pt2: that party only')
xi.alliance = nil
check(xi.bots.defends(koten, you), 'without the alliance module the setting is read as before')

-- (2026-12-16) "!p <order>" does what "/p <order>" does, for every order of the menu's catalogue and the two-hour forms, in one
-- party and in an alliance (the menu sends its orders as "!p" through the addon channel). The one difference by design: a
-- "/p" line is seen in party chat, so the bots may also answer it as talk; "!p" is seen by nobody. Plans on
do
    local plansBefore = xi.squad.plansOn
    xi.squad.plansOn = function() return true end
    local function effects(w, had)
        local casts = {}
        for _, c in ipairs(w.casts) do casts[#casts + 1] = string.format('%s>%s:%s', c.who, c.target, tostring(c.id)) end
        local members = {}
        for _, e in ipairs({ w.mira, w.lina, w.sten, koten, paku, hera }) do
            if e ~= nil then
                local calls = {}
                for k, v in pairs(A.callsOf(e)) do calls[#calls + 1] = k .. '=' .. (type(v) == 'table' and 'T' or tostring(v)) end
                table.sort(calls)
                members[#members + 1] = string.format('%s %s %d %s', e.name, tostring(T.state[e.id] and T.state[e.id].mode), #e.used, table.concat(calls, ','))
            end
        end

        return string.format('casts %s; attacks %d; %s; kill %s', table.concat(casts, ' '), #w.attacks - had, table.concat(members, ' / '),
            table.concat(A.kill(w.you) or {}, ','))
    end

    local function both(line, ally)
        local out = {}
        for i = 1, 2 do
            if ally then
                alliance()
            else
                T.world()
                A.records, A.index, A.cache, C.seen = {}, {}, {}, {}
                koten, paku, hera = nil, nil, nil
            end

            local w = T.now()
            local had = #w.attacks
            if i == 1 then
                T.say(line)
            else
                C.line(w.you, line, true)
            end

            T.run(6)
            out[i] = effects(T.now(), had)
        end

        return out[1], out[2]
    end

    local lines = { '2hr', 'mira 2hr', 'whm 2hr', 'all 2hr', 'sten 2hr', 'pt2 2hr', 'attack', 'stop', 'get up', 'tank swap' }
    for _, e in ipairs(C.catalogue()) do
        lines[#lines + 1] = C.orderCall(e, e.values == '-' and nil or string.match(e.values, '^([^,]+)'))
    end

    for _, line in ipairs(lines) do
        for _, ally in ipairs({ false, true }) do
            local slash, bang = both(line, ally)
            check(slash == bang, string.format('"!p %s" does what "/p %s" does (%s):\n  /p: %s\n  !p: %s', line, line, ally and 'alliance' or 'one party',
                slash, bang))
        end
    end

    xi.squad.plansOn = plansBefore
end

print, os.time, math.random = realPrint, realTime, realRandom
print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
