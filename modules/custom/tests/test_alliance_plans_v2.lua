-- Alliance plans, plan format 2 (2026-12-16, the plan menu: DESIGN-plan-menu.md "The plan", PROTOCOL-plans1.md): General at
-- the first use and what it is made from, General never renamed or deleted, the two loads (keep / members) through the
-- seams of the later tasks, the menu's answers (alok / alno, al and alp end fields, alps), plans saved before (version 1
-- entries, the old plan-in-use entry in each of its cases, a player with no plans), a release preset made a plan, the
-- check's parts, the camp's settings in the plan and its spot as the mark camp, and the capability words (squad.lua:
-- none with the switch off, none for a Classic player, plans1 / friends1 for a New one). The real alliance_plans.lua with
-- stand-ins (alliance_plans_prelude.lua); squad.lua's switch and cap4 block are read from the file.
--   luajit test_alliance_plans_v2.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_v2.lua <server root>')
local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
local plans, check, A = T.plans, T.check, T.A

local function run(player, line)
    player.lines = {}
    local words = {}
    for word in line:gmatch('%S+') do
        words[#words + 1] = word
    end

    plans.command(player, words)
end

local function restart()
    A.records = {}
    T.timers = {}
    for _, key in ipairs({ 'unwritten', 'written', 'pointed', 'looked', 'restored', 'incoming', 'unread', 'tanks' }) do
        plans[key] = {}
    end
end

local function login(player)
    return T.overrides['xi.player.onGameIn'](player, false, false)
end

local function saved(id, name)
    return plans.saved(plans.readStore(), id, name)
end

local function crew()
    return T.world({
        { name = 'Oriel', job = 'PLD', sub = 'WAR', pt = 1 }, { name = 'Mira', job = 'WHM', sub = 'BLM', pt = 1 },
        { name = 'Paku', job = 'BLM', sub = 'WHM', pt = 1 },
    })
end

-- the seams, watched
local captured, applied, brought = {}, {}, {}
xi.alliance.memberSettings.capture = function(player, plan)
    captured[#captured + 1] = { player = player, plan = plan }
    for party = 1, 3 do
        for _, slot in pairs(plan.slots[party]) do
            slot.s = { [slot.job or 'WAR'] = { range = 4, attack = 1 } }
        end
    end
end

xi.alliance.memberSettings.apply = function(player, plan)
    applied[#applied + 1] = { player = player, name = plan.name }
end

-- ================================================================ General at the first use, from what the player has
local player, c = crew()
player.vars.SQUAD_PULL_RANGE, player.vars.SQUAD_CAMP_WAIT = 80, 1
c.plan = nil
run(player, '')
local plan = plans.working(player)
check(plan.name == 'general' and plan.general == true and plan.version == plans.PLAN_VERSION, 'the first use: General is in use (plan format 2)')
check(table.concat(plan.lineup[1], ' ') == 'oriel mira paku' and plan.slots[1][2].job == 'WHM', 'made from who is out: the party is its pt1, with their jobs')
check(#captured == 1 and captured[1].player == player and plan.slots[1][1].s.PLD.range == 4, 'the members\' settings are taken through xi.alliance.memberSettings.capture')
check(plan.camp ~= nil and plan.camp.range == 80 and plan.camp.wait == 1 and plan.camp.fight == nil, 'and the camp\'s settings as the char vars hold them')
check(#applied == 1 and applied[1].name == 'general', 'put in use: xi.alliance.memberSettings.apply')
local entry = saved(4, 'general')
check(entry ~= nil and entry.plan.general == true and entry.plan.slots[1][1].s.PLD.attack == 1 and saved(4, plans.WORKING).plan.inUse == 'general',
    'kept at once with what a slot keeps, the pointer names it')

-- General keeps its name and is never deleted
run(player, 'rename general2')
check(T.said(player, '^squadpanel:alno|plan|%-|name|General keeps its name') ~= nil and T.said(player, '^General keeps its name') ~= nil and
    plans.working(player).name == 'general', 'rename of General (the plan in use): refused, alno and a chat line')
run(player, 'rename general other')
check(T.said(player, 'General keeps its name') ~= nil and saved(4, 'other') == nil, 'rename general <new>: refused')
run(player, 'delete general')
check(T.said(player, '^squadpanel:alno|plan|%-|delete|General is your first plan') ~= nil and saved(4, 'general') ~= nil, 'delete general: refused')
run(player, 'new general copy')
check(T.said(player, 'General is the name of your first plan') ~= nil, 'no other plan may be called General')
run(player, 'new copy2 copy general')
check(plans.working(player).name == 'copy2' and plans.working(player).general == nil and saved(4, 'copy2').plan.camp.range == 80,
    'a copy of General is a plan of its own (not General), with the camp')

-- ================================================================ the two loads, the menu's answers
applied, brought = {}, {}
xi.alliance.lineup.bring = function(who, p)
    brought[#brought + 1] = p.name
    return 1
end

run(player, 'load general')
check(#brought == 0 and #applied == 1 and applied[1].name == 'general' and T.said(player, 'with who is out now') ~= nil, 'load <name>: keep who is out (nobody called), settings applied')
run(player, 'load copy2 members')
check(brought[1] == 'copy2' and #applied == 2 and T.said(player, 'with its members') ~= nil, 'load <name> members: lineup.bring, then the settings')
check(T.said(player, '^squadpanel:al|0|copy2|0|') ~= nil and T.said(player, '^squadpanel:alok|plan|1$') ~= nil, 'the whole ui answer, then alok')
local al = T.said(player, '^squadpanel:al|')
check(al:find('|0|o|3|0|%d+|%-$') ~= nil, 'al: General 0, one party (o), 3 out, nobody lined up in pt2 / pt3, the check count: ' .. al)
plans.working(player).lineup[2] = { 'zed' }
run(player, 'ui')
check(T.said(player, '^squadpanel:al|'):find('|0|l|3|1|%d+|%-$') ~= nil, 'al: lined up (l) with one in pt2')
plans.working(player).lineup[2] = {}
c.formed = true
run(player, 'ui')
check(T.said(player, '^squadpanel:al|'):find('|0|f|3|0|%d+|%-$') ~= nil, 'al: formed (f)')
c.formed = false
for _, line in ipairs(player.lines) do
    check(#line <= plans.LINE + 10, 'a ui line fits: ' .. line:sub(1, 40))
end

-- one party: nothing on this path asks for a formed alliance
run(player, 'new solo empty')
check(plans.working(player).name == 'solo' and table.concat(plans.working(player).lineup[1], ' ') == 'oriel mira paku', 'new empty in one party: who is out is its pt1')
run(player, 'load copy2')
run(player, 'check ui')
check(T.said(player, '^squadpanel:alckend|') ~= nil, 'check in one party')

-- ================================================================ the check's parts
xi.alliance.marks = { planCheck = function()
    return { 'Marks missing in this area: ledge.', 'Mira (healer): away 25 is beyond a Cure\'s range (20 yalms).', 'Oriel (kiter) has no speed tool: no Flee.' }
end }
plans.working(player).lineup[1][4] = 'zeno'
plans.working(player).slots[2][1] = { need = 'tank' }
run(player, 'check ui')
check(T.said(player, '^squadpanel:alck|Marks missing in this area: ledge%.|marks|%-$') ~= nil, 'a mark line: part marks')
check(T.said(player, '^squadpanel:alck|Mira %(healer%): away 25 .*|members|Mira$') ~= nil, 'a healer standing off: members, who Mira')
check(T.said(player, '^squadpanel:alck|Oriel %(kiter%) has no speed tool: no Flee%.|roles|Oriel$') ~= nil, 'a kiter: roles, who Oriel')
check(T.said(player, '^squadpanel:alck|1 member of party 1 is not out: Zeno|members|Zeno$') ~= nil, 'a member of the plan not out: one line for party 1, members, who')
check(T.said(player, '^squadpanel:alck|pt2 place 1 %(any tank%) is open|members|pt2$') ~= nil, 'an open place: members, who pt2')
local lines, tags = plans.check(player)
check(#lines == #tags and #lines >= 5, 'plans.check gives a part for every line')
run(player, 'check')
check(T.said(player, '|members|') == nil and T.said(player, '^%- 1 member of party 1 is not out: Zeno$') ~= nil, 'the typed check: the lines only')
table.remove(plans.working(player).lineup[1], 4)
plans.working(player).slots[2][1] = nil
xi.alliance.marks = nil

-- ================================================================ a release preset as a plan
package.loaded['modules/custom/lua/squad_presets'] = nil -- (the plan list's answers after new and load asked for the real one)
package.preload['modules/custom/lua/squad_presets'] = function()
    local P = { MAX = 5 }
    P.clean = function(text) return (tostring(text):gsub('[^%w ]', '')) end
    P.name = function(_, n) return ({ 'Dyna Team', 'Two' })[n] or string.format('Preset %d', n) end
    P.exists = function(_, n) return n <= 2 end
    P.find = function(_, word) local n = tonumber(word) return n and n <= 2 and n or nil end
    P.members = function(_, squad, n)
        if n ~= 1 then
            return {}
        end

        return
        {
            { mate = squad[1], place = 1, mjob = xi.job.WHM, sjob = xi.job.BLM, food = 4422, rs = 7, rsh = 1234 },
            { mate = squad[2], place = 2, mjob = xi.job.PLD, sjob = xi.job.WAR, food = 0, rs = -1, rsh = 0 },
        }
    end

    return P
end

T.squad = { { id = 1, name = 'Oriel', slot = 1 }, { id = 2, name = 'Hana', slot = 2 } }
run(player, 'ui plans')
check(T.said(player, '^squadpanel:alps|1|Dyna Team|Oriel,Hana$') ~= nil and T.said(player, '^squadpanel:alps|2|Two|$') ~= nil and
    T.said(player, '^squadpanel:alps|3') == nil, 'ui plans: the presets that exist, after the alp rows')
check(player.lines[1]:find('^squadpanel:alp|general|') ~= nil and T.said(player, '^squadpanel:alp|copy2|0|%d|0|0|%d+|0|1$') ~= nil,
    'alp: General first; the plan in use marked')
run(player, 'preset 1')
local made = saved(4, 'dynateam')
check(made ~= nil and T.said(player, '^The preset Dyna Team is the plan dynateam now: 2 members with their jobs%. Its food stays with the preset') ~= nil and
    T.said(player, '^squadpanel:alok|plan|1$') ~= nil, 'preset <n>: a plan named after it, and its food stays with the preset (said)')
check(table.concat(made.plan.lineup[1], ' ') == 'oriel hana' and made.plan.slots[1][1].job == 'WHM' and made.plan.slots[1][1].sub == 'BLM' and
    made.plan.slots[1][2].job == 'PLD', 'its mates in pt1 with their jobs')
check(type(made.plan.slots[1][1].gambits.WHM) == 'table' and made.plan.slots[1][1].gambits.WHM.num == 7 and made.plan.slots[1][2].gambits.PLD == 'auto',
    'and their Rule Sets for those jobs')
check(made.plan.slots[1][1].food == nil and not plans.text(made.plan):find('4422', 1, true), 'no food in the plan')
check(plans.working(player).name == 'copy2', 'making it a plan does not load it')
run(player, 'preset 1')
check(saved(4, 'dynateam2') ~= nil, 'made again: a free name')
run(player, 'preset 9')
check(T.said(player, '^squadpanel:alno|plan|%-|preset|') ~= nil, 'a preset that is not there: refused')

-- ================================================================ the camp in the plan
player.vars.SQUAD_PULL_RANGE, player.vars.SQUAD_CAMP_READY_HP = 120, 51
local campNow = { want = 'Goblin_Smithy,Orcish_Grunt', x = 1, y = 2, z = 3 }
xi.squad.campInfo = function() return campNow end
plans.campSoon(player)
T.now = T.now + plans.KEEP_AFTER
T.runTimers()
check(saved(4, 'copy2').plan.camp.range == 120 and saved(4, 'copy2').plan.camp.readyhp == 51 and saved(4, 'copy2').plan.camp.want == 'Goblin_Smithy,Orcish_Grunt',
    '!squad camp / pull: the plan in use takes the camp\'s settings a moment later')
run(player, 'load general')
check(player.vars.SQUAD_PULL_RANGE == 80 and player.vars.SQUAD_CAMP_READY_HP == nil and player.vars.SQUAD_CAMP_WAIT == 1 and campNow.want == nil,
    'load: the plan\'s camp settings are the character\'s (a value the plan does not have is unset)')
run(player, 'load copy2')
check(player.vars.SQUAD_PULL_RANGE == 120 and campNow.want == 'Goblin_Smithy,Orcish_Grunt', 'and back')
xi.squad.campInfo = nil
check(plans.cleanCamp({ range = 1 / 0, want = 'a|b', wait = 1 }).range == nil and plans.cleanCamp({ want = 'a|b', range = 30 }).want == nil and
    plans.cleanCamp({ range = 30 }).range == 30 and plans.cleanCamp({ fight = 10 }) == nil, 'the camp is read as data: no infinite number, no "|"')

-- ================================================================ (2026-12-17) Join fights and Defend the party of before are one row
do
    local function converted(rows, camp)
        local plan = plans.clean({ rowOrder = 1, defaultCalls = rows, camp = camp }, true)
        return table.concat(plan.defaultCalls, ';', 2, 3) .. (#plan.defaultCalls > 12 and ';' .. table.concat(plan.defaultCalls, ';', 13) or ''), plan
    end

    local E, D = { 'join engage', 'join first', 'join order' }, { 'defend on', 'defend off' }
    check(converted({ 'follow', E[1], D[1] }) == 'join defend;engagedist 20', 'when I engage + defend on: with me, or if attacked')
    check(converted({ 'follow', E[1], D[2] }) == 'join me;engagedist 20', 'when I engage + defend off: with me only')
    local text, plan = converted({ 'follow', E[2], D[1] })
    check(text == 'join defend;engagedist 20' and plan.joinWas.first and not plan.joinWas.back, 'after my first hit + defend on: with me, or if attacked, and Check points to Wait')
    text, plan = converted({ 'follow', E[2], D[2] })
    check(text == 'join me;engagedist 20' and plan.joinWas.first, 'after my first hit + defend off: with me only')
    text, plan = converted({ 'follow', E[3], D[1] })
    check(text == 'join order;engagedist 20' and plan.joinWas.back, 'on my order + defend on: on my order, and Check says they no longer fight back')
    text, plan = converted({ 'follow', E[3], D[2] })
    check(text == 'join order;engagedist 20' and not plan.joinWas.back and not plan.joinWas.first, 'on my order + defend off: the same, nothing to say')
    check(converted({ 'follow', E[1], D[1], 'pt2 defend off', 'mages join order' }) == 'join defend;engagedist 20;mages join order;pt2 join me', 'rows of a party and a role')
    check(converted({ 'follow', E[1], D[2], 'pt2 join first', 'pt2 defend on' }) == 'join me;engagedist 20;pt2 join defend', 'two rows of one party: one row')
    check(converted({ 'follow', E[3], D[1], 'pt2 defend off' }) == 'join order;engagedist 20', 'Defend of a party that waits for my order said nothing: gone')
    check(converted({ 'follow', 'join me', 'engagedist 35', 'pt2 join order' }) == 'join me;engagedist 35;pt2 join order', 'a plan of now is read as it is')
    check(converted({ 'follow', E[1], D[1] }, { fight = 10 }) == 'join defend;engagedist 10', 'a Fight radius I had changed is the Engage distance')
    check(converted({ 'follow', E[1], D[1] }, { fight = 20 }) == 'join defend;engagedist 20', '... 20 is the default')
    local tactic = plans.clean({ rowOrder = 1, tactics = { t = { about = '', on = { 'pt1 join first', 'pt2 defend off', 'hold' } } } }, true).tactics.t.on
    check(table.concat(tactic, ';') == 'pt2 join me;pt1 join defend;hold', 'a tactic too: ' .. table.concat(tactic, ';'))
    -- (review) a tactic's old row takes what it does not say from the Defaults
    local function tacticOf(defaults, on)
        local read = plans.clean({ rowOrder = 1, defaultCalls = defaults, tactics = { t = { about = '', on = on } } }, true)
        return table.concat(read.tactics.t.on, ';'), read.joinWas or {}
    end

    local on, was = tacticOf({ 'follow', E[3], D[1] }, { D[1], 'hold' })
    check(on == 'hold' and was.lone, 'on my order, a tactic "defend on": the row goes, they wait for my order, and Check says so: ' .. on)
    on, was = tacticOf({ 'follow', E[3], D[1] }, { D[2] })
    check(on == '' and was.lone, '... "defend off" too: ' .. on)
    on = tacticOf({ 'follow', E[3], D[1] }, { E[1] })
    check(on == 'join defend', '... a tactic that lets them join: with me, or if attacked: ' .. on)
    on = tacticOf({ 'follow', E[3], D[1], 'pt2 join engage' }, { 'pt2 defend off' })
    check(on == 'pt2 join me', '... for a party of its own value: ' .. on)
    on, was = tacticOf({ 'follow', E[1], D[2] }, { E[1] })
    check(on == 'join me' and not was.lone, 'with me only, a tactic "join engage": still with me only: ' .. on)
    check(tacticOf({ 'follow', E[1], D[2] }, { 'pt2 assist on' }) == 'pt2 join me', '... "pt2 assist on" too')
    check(tacticOf({ 'follow', E[1], D[1], 'pt2 join order' }, { D[2] }) == 'pt2 join order;join me', 'a tactic\'s row for everyone does not reach the party on my order')
    check(tacticOf({ 'follow', 'join me' }, { E[1] }) == 'join me', 'the Defaults in the words of now')
    -- (review) rows that name the same member
    check(converted({ 'follow', E[1], D[1], 'pt2 join engage', 'tanks defend off' }) == 'join defend;engagedist 20;tanks join me;pt2 join defend', 'a tank of party 2 still does not defend')
    check(converted({ 'follow', E[1], D[1], 'mira join engage', 'pt1 defend off' }) == 'join defend;engagedist 20;pt1 join me;mira join defend', 'nor Mira of party 1')
    text, plan = converted({ 'follow', E[3], D[1], 'mira join engage', 'pt1 defend off' })
    check(plan.joinWas.cross, 'where rows cannot tell it, Check says to look: ' .. text)
    check(plans.clean(plan, true).joinWas.cross, '... also after it was saved')
    local again = plans.clean(select(2, converted({ 'follow', E[3], D[1] })), true)
    check(again.joinWas ~= nil and again.joinWas.back and again.defaultCalls[2] == 'join order', 'read again: the same, the Check line stays until a Join fights row is changed')
end

-- ================================================================ (2026-12-17) where they stand in a fight: old rows, tactics and Positions
do
    local function read(raw)
        raw.rowOrder = 1
        local plan = plans.clean(raw, true)
        return table.concat(plan.defaultCalls, ';', 13), table.concat(plan.defaultCalls, ';', 4, 7), plan
    end

    local own, base, plan = read({ defaultCalls = { 'follow', 'join defend', 'pt2 side', 'mages spread 6', 'pt3 stack', 'mages stand back 15', 'koten position front' } })
    check(base == 'tankpos front;meleepos behind;rangedpos any;spacing 3' and plan.joinWas.placed, 'an old plan gets the four rows, and Check says so: ' .. base)
    check(own == 'pt2 meleepos side;pt2 rangedpos side;mages spacing 6;pt3 spacing 0;koten meleepos front;koten rangedpos front', 'its rows in the rows of now: ' .. own)
    check(plan.joinWas.gather and plan.joinWas.away, 'Stack up and Stand back of the Defaults: Check says what became of them')
    own, base = read({ defaultCalls = { 'follow', 'side', 'spread 8' } })
    check(base == 'tankpos front;meleepos side;rangedpos side;spacing 8' and own == '', 'rows for everyone are the base rows: ' .. base)
    local before = plans.converted
    local again = plans.clean(plan, true)
    check(plans.converted == before and table.concat(again.defaultCalls, ';') == table.concat(plan.defaultCalls, ';'), 'once: read again the same')
    local _, _, tactics = read({ defaultCalls = { 'follow' }, tactics = { t = { on = { 'side', 'spread', 'stack', 'stand back 20', 'mira position normal', 'mira front' } } } })
    check(table.concat(tactics.tactics.t.on, ';') == 'position side;spacing 6;stack;stand back 20;mira position any;mira position front', 'a tactic: ' .. table.concat(tactics.tactics.t.on, ';'))
    -- a member's own Position
    xi.bots = xi.bots or {}
    xi.bots.CASTER = { rows = { [3] = { 15, 8 }, [4] = { 15, 8 } } }
    local function slot(name, job, pos, range, attack) return { name = name, job = job, s = { [job] = { pos = pos, range = range, attack = attack } } } end
    own, _, plan = read({ defaultCalls = { 'follow' }, lineup = { { 'koten', 'mira', 'sten', 'wabu', 'paku' } },
        slots = { { slot('koten', 'WAR', 1), slot('mira', 'WHM', 6), slot('sten', 'SAM', 1), slot('wabu', 'WHM', 1, 1), slot('paku', 'THF', 2) } } })
    check(own == 'koten sten wabu meleepos behind;mira rangedpos side;paku meleepos ta', 'Positions of members: one row for the same choice, the kind by their Range: ' .. own)
    check(plan.joinWas.persons and plan.slots[1][1].s.WAR == nil or plan.slots[1][1].s.WAR.pos == nil, 'and they are gone from the members')
    check(table.concat(plans.clean(plan, true).defaultCalls, ';', 13) == own, 'once')
    local names, seats = {}, {}
    for n = 1, 17 do
        names[n] = string.format('m%s', string.rep(string.char(96 + n), 8))
    end

    local lineup = { { unpack(names, 1, 5) }, { unpack(names, 6, 11) }, { unpack(names, 12, 17) } }
    for party = 1, 3 do
        seats[party] = {}
        for place, name in ipairs(lineup[party]) do seats[party][place] = slot(name, 'WAR', 1) end
    end

    own, _, plan = read({ defaultCalls = { 'follow' }, lineup = lineup, slots = seats })
    local fits = #plan.defaultCalls == 15
    for n = 13, #plan.defaultCalls do fits = fits and #plan.defaultCalls[n] <= plans.CALL_TEXT end
    check(fits, 'seventeen names: three rows, each as long as a row may be: ' .. own)
    -- Attack in tactics
    _, _, plan = read({ defaultCalls = { 'follow' }, lineup = { { 'sten' } }, slots = { { slot('sten', 'RNG') } },
        tactics = { t = { on = { 'cor autoattack on', 'sten autoattack off', 'pt2 autoattack off', 'pt3 autoattack on' } } } })
    check(table.concat(plan.tactics.t.on, ';') == 'cor autoattack ranged;sten autoattack ranged;pt2 autoattack off;pt3 autoattack melee' and plan.joinWas.shots,
        'Attack of a tactic: ' .. table.concat(plan.tactics.t.on, ';'))
    local share = plans.parse(assert(plans.encode(plans.clean({ rowOrder = 1, attackWords = 1, defaultCalls = { 'follow', 'join defend', 'tankpos a', 'spacing 5' }, tactics = { t = { on = { 'autoattack off' } } } }, true))))
    local shared = plans.clean(share)
    check(shared.defaultCalls[4] == 'tankpos a' and shared.defaultCalls[7] == 'spacing 5' and (shared.joinWas == nil or not shared.joinWas.shots), 'a share code of now carries them, nothing is converted twice')
end

-- ================================================================ (2026-12-17) Weakness and Wait for Raise are rows everyone sees
do
    local rows = { 'follow', 'join defend', 'engagedist 20', 'getup safe', 'rest 100', 'restfight off', 'pt2 hold' }
    local solo = plans.clean({ rowOrder = 1, defaultCalls = rows, lineup = { { 'mira' }, {}, {} } }, true)
    check(table.concat(solo.defaultCalls, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup safe;weakness act;rest 100;restfight off;pt2 hold' and solo.joinWas.weak == 'act',
        'a saved plan of one party: its members acted while weakened, the row says so: ' .. table.concat(solo.defaultCalls, ';'))
    local big = plans.clean({ rowOrder = 1, defaultCalls = rows, lineup = { { 'mira' }, { 'koten' }, {} } }, true)
    check(big.defaultCalls[10] == 'weakness rest' and big.defaultCalls[8] == 'raisewait 3' and big.joinWas.weak == 'rest', 'one with a second party: they rested')
    local before = plans.converted
    local again = plans.clean(solo, true)
    check(plans.converted == before and again.defaultCalls[10] == 'weakness act' and again.joinWas.weak == 'act', 'once: read again nothing is added, and Check still says it')
    solo.defaultCalls[10] = 'weakness rest'
    check(plans.clean(solo, true).defaultCalls[10] == 'weakness rest', 'and what the player makes of it stays')
    local new = plans.empty()
    check(new.defaultCalls[10] == 'weakness rest' and new.defaultCalls[8] == 'raisewait 3' and new.joinWas == nil, 'a new plan: rest, 3 minutes, nothing to say')
end

-- ================================================================ plans saved before (plan format 1)
local v1 = plans.clean({
    name = 'old', lineup = { { 'mira', 'oriel' }, {}, {} },
    slots = { { { name = 'mira', job = 'WHM', sub = 'BLM', rs = { num = 3, hash = 99, job = 'WHM', name = 'Heals' } }, { name = 'oriel', auto = true, job = 'PLD', rs = 'alliance' } }, {}, {} },
    defaults = { [2] = { engage = 1, follow = 'close' } }, tactics = { air = 'ranged only' }, roles = { tanks = { 'oriel' } },
}, true)
check(v1.version == 2 and v1.slots[1][1].rs.num == 3 and v1.slots[1][1].gambits.WHM.num == 3 and v1.slots[1][2].gambits.PLD == 'alliance',
    'a version 1 slot: rs kept, and read into gambits for its job')
check(next(v1.defaults) == nil and table.concat(v1.defaultCalls, ';', #plans.BASE + 1) == 'pt2 join defend;pt2 follow close' and
    v1.tactics.air.about == 'ranged only' and v1.roles.tanks[1] == 'oriel',
    'the per-party values become rows of the Defaults (S4), tactics and roles stay as they were: ' .. table.concat(v1.defaultCalls, ';'))
local v2 = plans.clean({ slots = { { { job = 'RDM', gambits = { RDM = 'auto', WHM = { num = 2, hash = 5, job = 'WHM' }, XYZ = 'auto' },
    s = { RDM = { range = 4, attack = 2, pos = 105, rest = 40, wait = -1 }, WHM = { range = 99 } }, getup = 'call', proles = { RDM = 'TM', WHM = 'bad' } } }, {}, {} } }, true)
local slot = v2.slots[1][1]
check(slot.gambits.RDM == 'auto' and slot.gambits.WHM.num == 2 and slot.gambits.XYZ == nil, 'gambits per job: a job that is no job is left out')
check(slot.s.RDM.pos == nil and slot.s.RDM.attack == 2 and slot.s.RDM.wait == -1 and slot.s.WHM == nil and slot.getup == 'call' and slot.proles.RDM == 'TM' and slot.proles.WHM == nil,
    'settings per job, After a Raise, party roles: what is not of its kind is left out')
check(plans.clean(plans.parse(assert(plans.encode(v2)))).slots[1][1].s.RDM.range == 4, 'a share code carries them')

-- a plan saved by the branch before today, in the store: read without loss, and it loads
restart()
T.disk = {}
player, c = crew()
c.plan = nil
T.disk[plans.PATH] = string.format('%s\n%s,\n}\n', plans.HEADER,
    '{owner=4,name="old",saved=1,plan={name="old",lineup={{"mira","oriel"},{},{}},slots={{{name="mira",job="WHM",sub="BLM",rs={num=3,hash=99,job="WHM",name="Heals"}}},{},{}},roles={tanks={"oriel"}},tactics={air="ranged only"},defaultCalls={"follow","assist off","sleep adds"},zones={[7]={marks={ledge={x=1,y=2,z=3}}}}}}')
run(player, 'load old')
plan = plans.working(player)
check(plan.name == 'old' and plan.slots[1][1].gambits.WHM.num == 3 and plan.defaultCalls[2] == 'join order' and plan.zones[7].marks.ledge.z == 3 and plan.roles.tanks[1] == 'oriel',
    'a plan of the branch before: loads with its line-up, Rule Sets, Defaults, marks and roles')
check(saved(4, 'general') ~= nil and saved(4, 'old').plan.version == 2, 'General was made at the first use beside it; the old plan is written as format 2 once in use')

-- the old plan-in-use entry (a whole plan): each of its cases
local function oldWorking(working, named)
    restart()
    T.disk = {}
    local lines = { plans.HEADER }
    for _, one in ipairs(named or {}) do
        lines[#lines + 1] = string.format('{owner=4,name="%s",saved=1,plan=%s},', one[1], one[2])
    end

    lines[#lines + 1] = string.format('{owner=4,name="#working",saved=1,plan=%s},', working)
    lines[#lines + 1] = '}\n'
    T.disk[plans.PATH] = table.concat(lines, '\n')
    player, c = crew()
    A.records[4] = nil
    login(player)
    return A.record(player) and plans.working(player) or nil
end

-- (a) never saved under a name: it becomes General, with what it held
plan = oldWorking('{roles={tanks={"oriel"}},zones={[7]={marks={wall={x=1,y=1,z=1}}}}}')
check(plan ~= nil and plan.name == 'general' and plan.roles.tanks[1] == 'oriel' and plan.zones[7].marks.wall ~= nil, 'old plan in use, never saved: it is General, in use at the log in')
check(saved(4, 'general').plan.zones[7].marks.wall ~= nil and saved(4, plans.WORKING).plan.inUse == 'general', 'kept as General; the entry is a pointer now')
-- (b) the same as the plan it was loaded as: that plan is in use
plan = oldWorking('{name="tiamat",roles={tanks={"oriel"}}}', { { 'tiamat', '{name="tiamat",roles={tanks={"oriel"}}}' } })
check(plan ~= nil and plan.name == 'tiamat' and saved(4, 'general') == nil and saved(4, plans.WORKING).plan.inUse == 'tiamat', 'old plan in use, as saved: that plan in use, nothing else made')
-- (c) changed since it was saved: the changes are General, the saved plan as it was
plan = oldWorking('{name="tiamat",roles={tanks={"mira"}}}', { { 'tiamat', '{name="tiamat",roles={tanks={"oriel"}}}' } })
check(plan ~= nil and plan.name == 'general' and plan.roles.tanks[1] == 'mira' and saved(4, 'tiamat').plan.roles.tanks[1] == 'oriel',
    'old plan in use with changes: they are kept as General (in use), the saved tiamat untouched')
-- (d) the same with a General already there: a plan of its own
plan = oldWorking('{name="tiamat",roles={tanks={"mira"}}}', { { 'tiamat', '{name="tiamat",roles={tanks={"oriel"}}}' }, { 'general', '{name="general"}' } })
check(plan ~= nil and plan.name == 'inuse' and plan.roles.tanks[1] == 'mira' and saved(4, 'general') ~= nil and saved(4, 'tiamat').plan.roles.tanks[1] == 'oriel',
    'and with a General already: a plan "inuse" of its own, nothing lost')
-- (e) no plans at all: nothing at the log in, General at the first use
restart()
T.disk = {}
player, c = crew()
A.records[4] = nil
login(player)
check(A.record(player) == nil, 'a player with no plans: no record at the log in')
run(player, 'ui')
check(plans.working(player).name == 'general' and saved(4, 'general') ~= nil, 'General at the first use')

-- ================================================================ the capability words and the switch (squad.lua)
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local squadSrc = readAll(root .. '/modules/custom/lua/squad.lua')
local function cut(text, from, to)
    local a = assert(text:find(from), from)
    local _, b = text:find(to, a)
    return text:sub(a, assert(b, to))
end

local saveXi = xi
xi = { squad = {}, settings = { main = { SQUAD_ALLIANCES = 1 } } }
assert(loadstring(cut(squadSrc, 'xi%.squad%.alliancesOn = function', 'xi%.squad%.plansClassic = function.-\nend\n')))()
local body = { mode = 'new' }
xi.recruits = { newBodies = function() return body.mode == 'new' end }
check(xi.squad.plansOn(player) == true, 'plansOn: the switch on and New squadmates')
body.mode = 'classic'
check(xi.squad.plansOn(player) == false, 'plansOn: Classic squadmates: off')
body.mode = 'new'
xi.settings.main.SQUAD_ALLIANCES = 0
check(xi.squad.plansOn(player) == false, 'plansOn: the switch off: off')
xi.settings.main.SQUAD_ALLIANCES = 1
xi.recruits = nil
check(xi.squad.plansOn(player) == false and xi.squad.plansOn(nil) == false, 'plansOn: without squad_recruits.lua, or without a player: off')
xi.recruits = { newBodies = function() return body.mode == 'new' end }
-- No stale command or launcher option when an old server does not support plans.
local hint = 'Squadmates V2 is unavailable. Update your launcher and server together, then PLAY.'
xi.recruits.worldBodies = function() return 'classic' end
check(xi.squad.plansClassic() == hint and #hint <= 140, 'legacy setting: ' .. xi.squad.plansClassic())
xi.recruits.worldBodies = nil
check(xi.squad.plansClassic() == hint, 'missing setting: ' .. xi.squad.plansClassic())

-- (2026-12-17) the cap3 line with every word on, bodies1 (the launcher's Squadmates) too: printToPlayer goes on in a second line past
-- 148 bytes, and the menu would read half a word
do
    local block = cut(squadSrc, "        say%(player, 'squadpanel:cap3|'", "',gearsets1' or ''%)%)\n")
    local none = function() end
    local line = nil
    local all = setmetatable({ xi = { recruits = { panel = none, merits = { command = none }, bodyMode = none, worldBodies = function() return 'new' end },
        squad = { panelDiff = none, gearSave = none } }, SquadSuggest1210Engine = none, SquadBodyCharacter = none, SquadGearSetEngine = none }, { __index = _G })
    all._G = all
    local chunk = assert(loadstring(string.format('local player, say = ...\n%s', block)))
    setfenv(chunk, all)
    chunk(nil, function(_, text) line = text end)
    check(line:find(',bodies1,', 1, true) ~= nil and line:find(',gearsets1$') ~= nil and #line <= 148, string.format('cap3 with every word fits one line: %d bytes: %s', #line, line))
end

local capBlock = cut(squadSrc, '        local allianceWords = {}\n', '            say%(player, string%.format%(\'squadpanel:cap4|%%s\', table%.concat%(allianceWords, \',\'%)%)%)\n        end\n')
local caps = assert(loadstring(string.format('local player, say = ...\n%s', capBlock)))
local function capLine()
    local got = {}
    caps(player, function(_, text) got[#got + 1] = text end)
    return got[1]
end

xi.alliance = { plans = { command = true, panelState = true, tacticState = true, defaultProblem = true, UI = {} }, form = { fillByJob = true },
    assists = function() end }
xi.bots = { getUpMode = function() end }
check(capLine() == 'squadpanel:cap4|alliance1,alliance2,alliance3,alliance4,alliance5,alliance6,alliance7,plans1', 'a New player: alliance1-7 and plans1: ' .. tostring(capLine()))
xi.bots.friendsPanel = function() end
check(capLine() == 'squadpanel:cap4|alliance1,alliance2,alliance3,alliance4,alliance5,alliance6,alliance7,plans1,friends1', 'friends1 when bots.lua has the Friends panel')
check(#capLine() <= 140, 'the cap4 line fits')
body.mode = 'classic'
check(capLine() == nil, 'a Classic player: no cap4 line at all')
body.mode = 'new'
xi.alliance = nil
check(capLine() == nil, 'the switch off (no xi.alliance): no cap4 line')
xi = saveXi

T.done()
