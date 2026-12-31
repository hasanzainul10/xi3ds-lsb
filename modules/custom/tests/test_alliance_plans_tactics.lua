-- Alliance plans (2026-12-15): a tactic of a plan is { about, on = { calls } }: one list (an "off" list of a plan saved earlier
-- that day is dropped when read; turned off, a tactic returns to the plan's Defaults). The plan's Defaults (plan.defaultCalls:
-- (2026-12-16) six base rows always there, then the player's own). The plan reader and writer (plans.clean, the store, share codes)
-- with one set of limits, a plan saved before (a tactic as a line of text), the commands "!squad plan tactic <name> ..." and
-- "!squad plan default ...", the example tactic of a new plan, and the Squads menu's lines (cap words alliance6: alts, altu,
-- alto; alliance7: aldf, altw). The real alliance_plans.lua with stand-ins (alliance_plans_prelude.lua).
--   luajit test_alliance_plans_tactics.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_tactics.lua <server root>')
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

-- (2026-12-21) an edit says nothing in chat: only the menu's own squadpanel: lines; nil when so, else the first chat line
local function chatSaid(player)
    for _, line in ipairs(player.lines) do
        if not line:find('^squadpanel:') then
            return line
        end
    end

    return nil
end

local function crew()
    local player, c = T.world({
        { name = 'Oriel', job = 'PLD', sub = 'WAR', pt = 1 }, { name = 'Koten', job = 'NIN', sub = 'WAR', pt = 2 },
        { name = 'Mira', job = 'WHM', sub = 'BLM', pt = 2 }, { name = 'Wabu', job = 'BLM', sub = 'RDM', pt = 3 },
    })
    player.charVars = {}
    function player:getCharVar(k) return self.charVars[k] or 0 end
    function player:setCharVar(k, v) self.charVars[k] = v end
    return player, c
end

-- ================================================================ the shape, and a plan saved before
local cleaned = plans.clean({ tactics = { old = 'melee in, mages at the wall', none = '' } })
check(cleaned.tactics.old.about == 'melee in, mages at the wall' and #cleaned.tactics.old.on == 0 and cleaned.tactics.old.off == nil
    and cleaned.tactics.none.about == '', 'a tactic saved as text: what it is for, and no calls')
local nine, long = {}, string.rep('a', plans.CALL_TEXT + 1)
for i = 1, 9 do
    nine[i] = string.format('away %d ', 10 + i)
end
nine[2] = 'Hold  Melee'
local left
cleaned, left = plans.clean({ tactics = { fb = { about = string.rep('x', 90), on = nine, off = { 'go', 'away off' } },
    gb = { on = { long, 'to a|b', 'go', 7, string.rep('b', plans.CALL_TEXT) } } } })
local fb = cleaned.tactics.fb
check(#fb.on == plans.TACTIC_CALLS and fb.on[2] == 'hold melee' and #fb.about == plans.TACTIC_ABOUT, 'at most 8 calls, in lower case, one blank between words; what it is for: 80 characters')
check(fb.off == nil, '(2026-12-15) an off-list of a plan saved earlier that day is dropped: a tactic has one list')
check(#cleaned.tactics.gb.on == 2 and cleaned.tactics.gb.on[1] == 'go' and #cleaned.tactics.gb.on[2] == plans.CALL_TEXT,
    'a call over 100 characters, with a "|" or not text is left out, never cut; 100 is kept')
local saidLeft = 0
for _, what in ipairs(left) do
    saidLeft = saidLeft + ((what:find('a call of the tactic fb', 1, true) or what:find('a call of the tactic gb', 1, true)) and 1 or 0)
end
check(saidLeft == 4, 'and what was left out is said (the ninth call, and 3 that are no calls): ' .. saidLeft)
-- the writer keeps what the reader reads: through the store and a share code
local player, c = crew()
local plan = plans.working(player)
plan.tactics.fb = { about = 'fall back', on = { 'hold', 'pt2 and pt3 to ledge' } }
plan.defaultCalls = { 'to marks', 'join order', 'defend on', 'sleep adds', 'getup safe', 'rest on', 'pt2 hold magic', 'hold 2hr' }
local okKeep = plans.keep(player:getID(), 'withcalls', plans.clean(plan, true), false)
local back = plans.saved(plans.readStore(), player:getID(), 'withcalls')
check(okKeep and back ~= nil and back.plan.tactics.fb.on[2] == 'pt2 and pt3 to ledge' and back.plan.tactics.fb.about == 'fall back',
    'the store keeps the list, in order')
check(back ~= nil and table.concat(back.plan.defaultCalls, ';') == 'to marks;join order;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup safe;weakness act;rest 100;restfight off;pt2 hold magic;hold 2hr',
    'the store keeps the Defaults, in order (2026-12-16: six base rows, "sleep adds" gone)')
local full = { about = string.rep('y', plans.TACTIC_ABOUT), on = {} }
for i = 1, plans.TACTIC_CALLS do
    full.on[i] = string.format('%s %d', string.rep('c', plans.CALL_TEXT - 3), i)
end
local big = plans.empty()
for i = 1, plans.MAX_TACTICS do
    big.tactics[string.format('t%d', i)] = full
end
for i = #plans.BASE + 1, plans.DEFAULT_CALLS do
    big.defaultCalls[i] = string.format('%s %d', string.rep('d', plans.CALL_TEXT - 3), i)
end
check(plans.room(big) == nil and #plans.clean(big).defaultCalls == plans.DEFAULT_CALLS, 'a plan with 32 tactics of 8 calls and 12 Defaults rows of 100 characters can be kept')
local share = plans.parse(assert(plans.encode(plans.clean(plan))))
check(type(share) == 'table' and plans.clean(share).tactics.fb.on[2] == 'pt2 and pt3 to ledge' and plans.clean(share).defaultCalls[13] == 'pt2 hold magic',
    'a share code carries the list and the Defaults')

-- ================================================================ the Defaults: six base rows, always there (2026-12-16)
local d = plans.clean({}).defaultCalls
check(table.concat(d, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off', 'a plan read without Defaults gets a new plan\'s six rows')
d = plans.clean({ defaultCalls = { 'pt2 hold', 'sleep adds off', 'Hold 2hr', 'hold 2hr', 'to marks', 'assist off', 'rest off' } }).defaultCalls
check(table.concat(d, ';') == 'to marks;join order;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness act;rest off;restfight off;pt2 hold;hold 2hr',
    'a plan read with some: each base row at its place (the missing ones a new plan\'s; assist off is join order), the others after, once: ' ..
    table.concat(d, ';'))
check(plans.baseOf('follow') == 1 and plans.baseOf('to camp') == 1 and plans.baseOf('layout air') == 1 and plans.baseOf('stay') == 1 and
    plans.baseOf('follow close') == 1 and plans.baseOf('join me') == 2 and plans.baseOf('join order') == 2 and plans.baseOf('engagedist 35') == 3 and plans.baseOf('engagedist 70') == nil and
    plans.baseOf('sleep adds off') == nil and plans.baseOf('raisewait 10') == 8 and plans.baseOf('raisewait 0') == 8 and plans.baseOf('raisewait 1000') == nil and plans.baseOf('getup call') == 9 and plans.baseOf('weakness act') == 10 and plans.baseOf('rest off') == 11 and plans.baseOf('pt2 follow') == nil and
    plans.baseOf('hold') == nil and plans.baseOf('restfight off') == 12 and plans.baseOf('restfight 50') == 12 and plans.baseOf('sleep adds') == nil and plans.baseOf('restfight 95') == 12 and plans.baseOf('restfight 101') == nil and plans.baseOf('rest 80') == 11 and plans.baseOf('rest 5') == nil and
    plans.baseOf('mages restfight 50') == nil, 'plans.baseOf: told from the words (2026-12-17: twelve rows, restfight the last)')
check(plans.baseOf('tankpos front') == 4 and plans.baseOf('tankpos a') == 4 and plans.baseOf('meleepos side') == 5 and plans.baseOf('meleepos ta') == nil and
    plans.baseOf('rangedpos any') == 6 and plans.baseOf('spacing 0') == 7 and plans.baseOf('spacing 21') == nil and plans.baseOf('pt2 spacing 5') == nil, 'and the four of where they stand')

-- ================================================================ the Defaults' commands
player, c = crew()
plans.ensure(player)
plan = plans.working(player)
local KINDS = { ['all 2hr'] = 'once', attack = 'once', ['tank swap'] = 'once', ['tactic air'] = 'tactic', ['kill it'] = 'kill', ['kite it around camp 10'] = 'kite',
    ['keep asleep crab'] = 'sleep', ['pt2 hold magic'] = 'hold', ['hold 2hr'] = 'hold2hr', ['pt2 to ledge'] = 'place', ['pt3 assist off'] = 'join' }
xi.alliance.calls = { check = function(_, call)
    if call:find('^release') then
        return 'release needs its own "yes": call it yourself'
    end

    return nil, KINDS[call] or 'hold', call:match('^(%a+)')
end }
run(player, 'default')
check(T.said(player, '^  1 follow  %(for everyone%)$') ~= nil and T.said(player, '^  2 join defend  %(for everyone%)$') ~= nil and
    T.said(player, '^  9 getup now  %(for everyone%)$') ~= nil and T.said(player, '^  11 rest 100  %(for everyone%)$') ~= nil and
    T.said(player, '^  8 raisewait 3  %(for everyone%)$') ~= nil and T.said(player, '^  10 weakness rest  %(for everyone%)$') ~= nil and T.said(player, '^  12 restfight off  %(for everyone%)$') ~= nil and T.said(player, '^Read from the top: for each member the first row') ~= nil and
    T.said(player, 'sleep adds') == nil, '!squad plan default: the six rows of a new plan (2026-12-16: no sleep adds), and the rule above them')
check(T.said(player, '^Nothing else is in force unless a row above says so: no holds, no primary target, no support, no burst element%.$') ~= nil,
    'and the visible line: nothing else is in force')
check(T.said(player, 'A command you give with /p stays until /p reset') ~= nil, 'and what a command you gave does (the owner, 2026-12-16)')
run(player, 'default add pt2_to_ledge')
run(player, 'default add hold 2hr')
run(player, 'default add pt3 assist off')
check(table.concat(plan.defaultCalls, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off;pt3 join order;hold 2hr;pt2 to ledge',
    'default add: (F5) each new row of the player\'s own goes to the top of them (kept after the six base rows)')
check(chatSaid(player) == nil, '(2026-12-21) an edit says nothing in chat, only the menu\'s lines: ' .. tostring(chatSaid(player)))
check(T.said(player, '^squadpanel:aldf|1|0|pt3 join order|') ~= nil and T.said(player, '^squadpanel:aldf|3|0|pt2 to ledge|') ~= nil and
    T.said(player, '^squadpanel:aldf|4|1|follow|') ~= nil and T.said(player, '^squadpanel:aldf|15|1|restfight off|') ~= nil and
    T.said(player, '^squadpanel:alok|default|15$') ~= nil,
    'an edit answers the aldf lines in the order they are read (own rows 1 to 3, the eight base rows 4 to 11), then alok|default|<rows>')
for _, pair in ipairs({ { 'all 2hr', 'happens once' }, { 'attack', 'happens once' }, { 'tank swap', 'happens once' }, { 'tactic air', 'a tactic is turned on by you' },
    { 'kill it', 'a monster of the fight' }, { 'kite it around camp 10', 'a monster of the fight' }, { 'keep asleep crab', 'a monster of the fight' },
    { 'release all yes', 'release needs' }, { 'to marks', 'row 4 says that for everyone' }, { 'assist off', 'row 5 says that' } }) do
    run(player, string.format('default add %s', pair[1]:gsub(' ', '_')))
    check(T.said(player, '^Not kept: ') ~= nil and T.said(player, pair[2]) ~= nil and #plan.defaultCalls == 15 and T.said(player, '^squadpanel:alno|default|') ~= nil,
        string.format('refused in the Defaults: %s', pair[1]))
end
-- (2026-12-16, F5) the numbers are the read order: own rows 1 to 3 (pt3 assist off, hold 2hr, pt2 to ledge), base rows 4 to 11
run(player, 'default remove 4')
check(T.said(player, '^Not kept: row 4 is always there: change it') ~= nil and #plan.defaultCalls == 15, 'a base row cannot be removed')
run(player, 'default up 7')
check(T.said(player, 'the rows for everyone come last') ~= nil and plan.defaultCalls[9] == 'getup now', 'nor moved')
run(player, 'default down 5')
check(T.said(player, 'the rows for everyone come last') ~= nil and plan.defaultCalls[2] == 'join defend', 'down: the same')
run(player, 'default up 1')
check(T.said(player, '^Not kept: row 1 is at the top already') ~= nil and plan.defaultCalls[13] == 'pt3 join order', 'the top row does not go up')
run(player, 'default down 3')
check(T.said(player, '^Not kept: row 3 is the last of your rows already') ~= nil and plan.defaultCalls[15] == 'pt2 to ledge', 'the last own row does not pass the base rows')
run(player, 'default set 4 to marks')
check(plan.defaultCalls[1] == 'to marks', 'default set 4 to marks: a base row is changed')
run(player, 'default set 4 hold')
check(T.said(player, '^Not kept: row 4 is Follow me') ~= nil and plan.defaultCalls[1] == 'to marks', 'only to its own kind')
run(player, 'default set 5 join order')
run(player, 'default set 6 engagedist 35')
run(player, 'default set 11 raisewait 10')
run(player, 'default set 12 getup call')
run(player, 'default set 13 weakness act')
run(player, 'default set 14 rest off')
run(player, 'default set 15 restfight 40')
check(table.concat(plan.defaultCalls, ';', 1, 12) == 'to marks;join order;engagedist 35;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 10;getup call;weakness act;rest off;restfight 40', 'every base row: changed in place')
run(player, 'default set 1 pt2 hold magic')
check(plan.defaultCalls[13] == 'pt2 hold magic', 'set: a row of the player\'s own changed in place')
run(player, 'default down 1')
check(plan.defaultCalls[14] == 'pt2 hold magic' and plan.defaultCalls[13] == 'hold 2hr', 'down 1: one place nearer the base rows')
run(player, 'default up 2')
check(plan.defaultCalls[13] == 'pt2 hold magic', 'up 2: back to the top')
run(player, 'default remove 3')
check(#plan.defaultCalls == 14 and plan.defaultCalls[14] == 'hold 2hr', 'remove 3')
run(player, 'default clear')
check(table.concat(plan.defaultCalls, ';') == 'to marks;join order;engagedist 35;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 10;getup call;weakness act;rest off;restfight 40', 'clear keeps the six rows as they are')
run(player, 'default reset')
check(table.concat(plan.defaultCalls, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off', 'reset: a new plan\'s rows')
run(player, 'default add one two three four five six seven')
check(T.said(player, '^Not kept: a command carries nine words') ~= nil, 'the nine-word rule (plans.CUT)')
run(player, 'default nonsense')
check(T.said(player, '^!squad plan default |') ~= nil, 'an unknown edit: how')
plans.flush(player)
check(table.concat(plans.saved(plans.readStore(), 4, 'general').plan.defaultCalls, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off',
    'a changed Defaults is kept in the plan (2026-12-16)')

-- ================================================================ the commands
player, c = crew()
plans.ensure(player)
plan = plans.working(player)
local checked = {}
xi.alliance.calls = { check = function(_, call, name)
    checked[#checked + 1] = string.format('%s:%s', name, call)
    if call:find('^release') then
        return 'release needs its own "yes": call it yourself'
    end

    return nil
end }
run(player, 'tactic fb add hold')
check(plan.tactics.fb ~= nil and plan.tactics.fb.on[1] == 'hold' and checked[1] == 'fb:hold' and T.said(player, '^Tactic fb, turned on, calls: 1 hold$') ~= nil,
    'add: a new tactic with its first call, checked by the call reader')
run(player, 'tactic fb on add pt2_and_pt3_away_20') -- (the form of the Squads menu 1.97-1.99 still works; _ for its blanks)
run(player, 'tactic fb add release all yes')
check(#plan.tactics.fb.on == 2 and T.said(player, '^Not kept: release needs its own "yes"') ~= nil, 'a refused call is not added, and why is said')
-- (2026-12-16, F5) a new call goes to the top of the list
check(plan.tactics.fb.on[1] == 'pt2 and pt3 away 20' and plan.tactics.fb.on[2] == 'hold', 'add: the new call is row 1')
run(player, 'tactic fb up 2')
check(plan.tactics.fb.on[1] == 'hold' and plan.tactics.fb.on[2] == 'pt2 and pt3 away 20', 'up 2')
run(player, 'tactic fb down 1')
check(plan.tactics.fb.on[1] == 'pt2 and pt3 away 20', 'down 1')
run(player, 'tactic fb on up 2')
run(player, 'tactic fb on down 1')
check(plan.tactics.fb.on[1] == 'pt2 and pt3 away 20', 'on up / on down too')
run(player, 'tactic fb up 2')
run(player, 'tactic fb remove 9')
check(T.said(player, '^Not kept: which row%?') ~= nil and #plan.tactics.fb.on == 2, 'a number that is not there: asked')
run(player, 'tactic fb set 2 pt2 away 15')
check(plan.tactics.fb.on[2] == 'pt2 away 15' and checked[#checked] == 'fb:pt2 away 15', 'set <n> <call>: changed in place, checked')
run(player, 'tactic fb set 2 release all yes')
check(plan.tactics.fb.on[2] == 'pt2 away 15' and T.said(player, '^Not kept: release') ~= nil, 'a refused set changes nothing')
run(player, 'tactic fb off add go')
check(T.said(player, '^A tactic has no list for turning off any more: turning it off returns what it changed to the plan\'s Defaults') ~= nil and
    plan.tactics.fb.off == nil, 'off add: answered that there is no off-list')
for _, call in ipairs({ 'pt1 hold', 'pt3 hold', 'mages hold magic', 'stack', 'side', 'front' }) do
    run(player, string.format('tactic fb add %s', call))
end
check(#plan.tactics.fb.on == plans.TACTIC_CALLS, 'add up to 8')
run(player, 'tactic fb add spread')
check(#plan.tactics.fb.on == plans.TACTIC_CALLS and T.said(player, '^Not kept: 8 calls at most') ~= nil, 'a ninth is refused')
run(player, 'tactic fb add hold')
check(T.said(player, '^Not kept: hold is in the list already') ~= nil, 'a call is in the list once')
check(#plans.cleanTactic({ on = { 'hold', 'Hold', 'go' } }).on == 2, 'and the reader keeps it once')
run(player, 'tactic fb clear')
check(#plan.tactics.fb.on == 0, 'clear empties the list')
run(player, 'tactic fb add pt2_and_pt3_away_20')
run(player, 'tactic fb add hold')
run(player, 'tactic fb about stop and step back')
check(plan.tactics.fb.about == 'stop and step back' and plan.tactics.fb.on[1] == 'hold', 'about: what it is for, the calls stay')
run(player, 'tactic fb melee in')
check(plan.tactics.fb.about == 'melee in' and #plan.tactics.fb.on == 2, 'the old form "tactic <name> <text>" still says what it is for')
A.tacticRows = function(member, name)
    return member:getName() == 'Koten' and 2 or 0, member:getName() == 'Mira' and 1 or 0
end
run(player, 'tactic fb')
check(T.said(player, '^Tactic fb: melee in$') ~= nil and T.said(player, '^  turned on, it calls: 1 hold; 2 pt2 and pt3 away 20$') ~= nil and
    T.said(player, '^  Turned off, what it changed goes back to the plan\'s Defaults') ~= nil and
    T.said(player, '2 rows in play only while it is on, 1 not in play while it is on, on 2 members') ~= nil,
    'tactic <name> (or show): what it is for, its list, what off does, the rows that name it')
run(player, 'tactic on add hold')
check(plan.tactics.on == nil and T.said(player, 'Not kept: on is a word of this command') ~= nil, 'a word of the command is no tactic name')
run(player, 'tactic burn on add hold')
check(plan.tactics.burn == nil and T.said(player, '^Not kept: burn is a spell') ~= nil, 'the naming rule of every name')
run(player, 'tactic fb rename fb2')
check(plan.tactics.fb == nil and plan.tactics.fb2.on[1] == 'hold' and T.said(player, 'keep that label') ~= nil, 'rename moves it, and says the rows keep their label')
run(player, 'tactic fb2 delete')
check(plan.tactics.fb2 == nil, '<name> delete')
run(player, 'tactic delete nosuch')
check(T.said(player, '^!squad plan tactic <name>') ~= nil, 'deleting one that is not there says how')

-- ================================================================ the example of a new plan
player, c = crew()
local blank = plans.blank(player)
check(blank.tactics.fallback ~= nil and blank.tactics.fallback.on[1] == 'hold' and blank.tactics.fallback.on[2] == 'away 20' and #blank.tactics.fallback.on == 2 and
    blank.tactics.fallback.off == nil, 'a new plan has the example: hold, away 20 (one list)')
check(table.concat(blank.defaultCalls, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off', 'and a new plan\'s Defaults')
run(player, 'new fresh')
plan = plans.working(player)
check(plan.tactics.fallback ~= nil and plans.changed(player) == false, 'plan new: the example is in it')
run(player, 'tactic delete fallback')
check(plans.working(player).tactics.fallback == nil and player.charVars[plans.EXAMPLE_VAR] == 1, 'the example is deleted like any other')
run(player, 'new fresh2')
check(plans.working(player).tactics.fallback == nil and plans.blank(player).tactics.fallback == nil, 'and does not come back in a new plan')
-- with tactics of its own a plan gets no example
local own = plans.empty()
own.tactics.mine = plans.cleanTactic('x')
player.charVars = {}
check(plans.addExample(player, own).tactics.fallback == nil, 'a plan with a tactic of its own gets no example')

-- ================================================================ the Squads menu's lines
player, c = crew()
plans.ensure(player)
plan = plans.working(player)
plan.tactics.fb = { about = 'fall | back', on = { 'hold', 'all 2hr', 'away 20' } }
plan.tactics.idle = plans.cleanTactic('')
plan.defaultCalls = { 'follow', 'assist on', 'sleep adds', 'pt2 hold magic' }
c.tacticsOn = { [2] = { 'fb' } }
c.out[2].tactics = { fb = true }
c.out[3].tactics = { fb = true }
xi.alliance.calls = { line = function() return true end, check = function(_, call) return nil, call == 'all 2hr' and 'once' or 'hold' end }
run(player, 'ui')
for _, line in ipairs(player.lines) do
    check(#line <= 140, 'a menu line fits the cut: ' .. line:sub(1, 30))
end
check(T.said(player, '^squadpanel:alt|fb|2|fall   back|0$') ~= nil, 'alt as before: what it is for, then (2026-12-16) not pinned')
check(T.said(player, '^squadpanel:alts|fb|parties|pt2$') ~= nil and T.said(player, '^squadpanel:alts|idle|off|%-$') ~= nil, 'alts: on for whole parties; off')
check(T.said(player, '^squadpanel:altu|fb|2|1|2$') ~= nil, 'altu: rows in play only while on, not in play while on, members')
check(T.said(player, '^squadpanel:alto|fb|on|1|hold|%-|%-|%-|%-|0$') ~= nil and T.said(player, '^squadpanel:alto|fb|on|3|away 20|') ~= nil and
    T.said(player, '^squadpanel:alto|fb|off|') == nil, 'alto: the calls, in order, no off rows')
check(T.said(player, '^squadpanel:altw|fb|1|0$') ~= nil and T.said(player, '^squadpanel:altw|fb|2|1$') ~= nil and T.said(player, '^squadpanel:altw|fb|3|0$') ~= nil,
    'altw: whether each call happens once (all 2hr) or goes back to the Defaults')
check(T.said(player, '^squadpanel:aldf|2|1|follow|') ~= nil and T.said(player, '^squadpanel:aldf|10|1|getup now|') ~= nil and
    T.said(player, '^squadpanel:aldf|1|0|pt2 hold magic|%-|%-|%-|%-$') ~= nil, 'aldf: the Defaults, base rows marked (who, kind, id, value: - without C.rowKey)')
local order = {}
for i, line in ipairs(player.lines) do
    order[line:match('^squadpanel:(%a+)|') or ''] = order[line:match('^squadpanel:(%a+)|') or ''] or i
end
check(order.aldf ~= nil and order.alt ~= nil and order.aldf < order.alt, 'the aldf lines come before the alt lines')
c.out[2].tactics = {}
run(player, 'ui')
check(T.said(player, '^squadpanel:alts|fb|some|Mira$') ~= nil, 'alts: some members, by name')
for _, e in ipairs(c.out) do e.tactics = { fb = true } end
run(player, 'ui')
check(T.said(player, '^squadpanel:alts|fb|all|everyone$') ~= nil, 'alts: everyone')
A.tacticRows = nil
run(player, 'ui')
check(T.said(player, '^squadpanel:altu|fb|%-|%-|%-$') ~= nil, 'altu: rules not known')

-- the cap word, in squad.lua's panel answer
local file = assert(io.open(root .. '/modules/custom/lua/squad.lua', 'rb'))
local squadLua = file:read('*a')
file:close()
check(squadLua:find("allianceWords[#allianceWords + 1] = 'alliance6'", 1, true) ~= nil and
    squadLua:find("allianceWords[#allianceWords + 1] = 'alliance7'", 1, true) ~= nil, 'squad.lua names the cap words alliance6 and alliance7')

-- ================================================================ code review 2026-12-15
-- "!squad" passes nine words after "plan": a text that fills the ninth may have lost its end, and is refused; with _ for
-- its blanks it is one word
xi.alliance.calls = { check = function() return nil end, barred = function(call)
    return call:find('release', 1, true) and 'release needs its own "yes": call it yourself' or nil
end }
player, c = crew()
plans.ensure(player)
plan = plans.working(player)
run(player, 'tactic zerg on add pt2 and pt3 hold melee') -- (what arrives of "... hold melee off": nine words)
check((plan.tactics.zerg == nil or #plan.tactics.zerg.on == 0) and T.said(player, '^Not kept: a command carries nine words') ~= nil,
    'a call that fills the ninth word is refused, not kept cut')
run(player, 'tactic zerg add pt2_and_pt3_hold_melee_off')
check(plan.tactics.zerg ~= nil and plan.tactics.zerg.on[1] == 'pt2 and pt3 hold melee off', 'written with _ it is kept whole')
run(player, 'tactic zerg add pt2 hold melee off')
check(plan.tactics.zerg.on[1] == 'pt2 hold melee off', 'a call of four words typed with blanks is kept (at the top)')
run(player, 'tactic zerg about one two three four five six')
check(plan.tactics.zerg.about == '' and T.said(player, '^Not kept: a command carries nine words') ~= nil, 'a description that fills the ninth word is refused')
run(player, 'tactic zerg about everyone_on_the_boss_and_the_mages_hold_their_nukes')
check(plan.tactics.zerg.about == 'everyone on the boss and the mages hold their nukes', 'with _ it is kept whole')

-- a tactic a plan already holds under a word of this command can be shown, renamed and deleted; a new one is refused
plan.tactics.up = plans.cleanTactic('melee up the stairs')
plan.tactics.show = plans.cleanTactic('')
run(player, 'tactic up show')
check(T.said(player, '^Tactic up: melee up the stairs') ~= nil, 'a tactic named "up" is shown')
run(player, 'tactic up rename stairs')
check(plan.tactics.up == nil and plan.tactics.stairs ~= nil, 'and renamed')
run(player, 'tactic delete show')
check(plan.tactics.show == nil, 'and one named "show" is deleted (the old form)')
run(player, 'tactic down')
check(plan.tactics.down == nil and T.said(player, '^Not kept: down is a word of this command') ~= nil, 'a new tactic of such a name is refused')

-- a plan from a share file: a call no tactic may make is left out, and said
plan.tactics.bad = { about = '', on = { 'release all yes', 'hold', 'pt2 release yes' } }
run(player, 'save shared')
run(player, 'export shared')
local friend = T.entity({ id = 9, name = 'Friend', job = 'WAR', sub = 'NIN' })
A.ensure(friend)
run(friend, 'import shared')
local got = plans.saved(plans.readStore(), 9, 'shared')
local bad = got ~= nil and got.plan.tactics.bad or nil
check(bad ~= nil and #bad.on == 1 and bad.on[1] == 'hold' and bad.off == nil, 'an imported plan keeps the calls a tactic may make and drops the others')
check(T.said(friend, 'release all yes') ~= nil and T.said(friend, 'release needs its own') ~= nil, 'and the player is told what was left out and why')

-- ================================================================ code review of the Defaults, 2026-12-15
-- a stand-in of alliance_calls.lua C.rowKey: the who before the call word, and the kind (test_alliance_tactics.lua covers
-- the real one)
local KIND_OF = { hold = 'hold', go = 'hold', to = 'place', follow = 'place', stay = 'place', layout = 'place', stack = 'place', away = 'away',
    assist = 'join', join = 'join', engagedist = 'engagedist', getup = 'getup', rest = 'rest', sleep = 'sleep', support = 'support', mb = 'mb' }
local edited = {}
local outNow = 3
local problemsNow = nil
xi.alliance.calls = {
    check = function(_, call) return nil, call:find('2hr', 1, true) and 'once' or 'hold', call:match('^(%a+)') end,
    rowKey = function(call)
        local who, at = {}, nil
        for word in call:gmatch('%S+') do
            if at == nil and KIND_OF[word] ~= nil then
                at = word
            elseif at == nil then
                who[#who + 1] = word
            end
        end

        if at == nil then
            return nil
        end

        local kind = KIND_OF[at]
        if kind == 'hold' and call:find('2hr', 1, true) then
            kind = 'hold2hr'
        end

        -- (what a hold holds, and the who as typed: alliance_calls.lua C.rowKey)
        local held = nil
        if at == 'hold' and kind == 'hold' and not call:find(' off$') then
            held = call:match('hold (%a+)$') or 'all'
        end

        return string.format('%s|%s', table.concat(who, ' '), kind), kind, held, table.concat(who, ' ')
    end,
    defaultsEdited = function(_, before, after)
        edited[#edited + 1] = { before = table.concat(before, ';'), after = table.concat(after, ';') }
        return outNow > 0 and { 'assist off' } or {}, problemsNow or {}, outNow
    end,
}

-- 12: one row per who and kind when a plan is read; a second base row for everyone is left out and said
local leftOut
d, leftOut = plans.clean({ defaultCalls = { 'follow', 'assist on', 'sleep adds', 'assist off', 'stay', 'pt2 hold', 'pt2 hold magic', 'to off',
    'pt2 hold', 'hold 2hr' } })
d = d.defaultCalls
check(table.concat(d, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness act;rest 100;restfight off;pt2 hold;hold 2hr', '12: a second row of a base kind, or of a who and kind already there, is dropped: ' ..
    table.concat(d, ';'))
local said12 = table.concat(leftOut, ' | ')
check(said12:find('stay (row 1', 1, true) ~= nil and
    said12:find('pt2 hold magic (row 13', 1, true) ~= nil and said12:find('to off (row 1', 1, true) ~= nil, '12: and what was left out says why: ' .. said12)
local many = {}
for i = 1, 25 do
    many[i] = string.format('m%d hold', i)
end
d, leftOut = plans.clean({ defaultCalls = many })
check(#d.defaultCalls == plans.DEFAULT_CALLS and #leftOut == 25 - (plans.DEFAULT_CALLS - #plans.BASE), '12: at most 12 rows, and the rest is said')
check(plans.baseOf('to off') == nil and plans.baseOf('layout off') == nil and plans.baseOf('to camp') == 1, '12: plans.baseOf as the launcher: "to off" is no base row')

-- the refusal the menu relies on: a row whose who and kind another row of the same list has
player, c = crew()
plans.ensure(player)
plan = plans.working(player)
run(player, 'default add pt2 hold')
run(player, 'default add pt2 hold magic')
check(#plan.defaultCalls == 13 and T.said(player, '^Not kept: row 1 %(pt2 hold%) says that already for pt2') ~= nil, 'a second row for pt2 holds: refused, naming the other row')
run(player, 'default add follow close')
check(#plan.defaultCalls == 13 and T.said(player, '^Not kept: row 2 says that for everyone') ~= nil, 'a row of where everyone stands beside the base row: refused')
run(player, 'default set 1 pt3 hold')
check(plan.defaultCalls[13] == 'pt3 hold', 'a row set in place is no clash with itself')
run(player, 'tactic t add pt2 hold')
run(player, 'tactic t add pt2 go')
check(#plan.tactics.t.on == 1 and T.said(player, '^Not kept: row 1 %(pt2 hold%) says that already for pt2') ~= nil, 'in a tactic\'s list the same')
run(player, 'tactic t add pt3 go')
check(#plan.tactics.t.on == 2, 'another who: kept')

-- 14: an edit of the Defaults takes effect at once for the members out, and the answer says so
edited = {}
run(player, 'default set 3 join order')
check(#edited == 1 and edited[1].before == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off;pt3 hold' and
    edited[1].after == 'follow;join order;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off;pt3 hold',
    '14: the edit is made for the members out (C.defaultsEdited, before and after)')
check(chatSaid(player) == nil and T.said(player, '^squadpanel:alok|default|') ~= nil, '14: (2026-12-21) and nothing is said in chat, the menu is told: ' .. tostring(chatSaid(player)))
outNow = 0
run(player, 'default remove 1')
check(chatSaid(player) == nil, '14: with nobody out, nothing said either')
outNow = 3
problemsNow = { 'Koten: not out of town' }
run(player, 'default add pt3 hold')
check(chatSaid(player) == 'Kept, but not in force on every member: Koten: not out of town.',
    '14: (2026-12-21) only what could not be put in force is said: ' .. tostring(chatSaid(player)))
problemsNow = nil
run(player, 'default remove 1')
outNow = 3
edited = {}
run(player, 'default')
check(#edited == 0, '14: show changes nothing')

-- 11: an edit word counts only in its exact shape; otherwise the words say what the tactic is for
plan.tactics.burn = { about = '', on = { 'hold', 'pt2 to ledge' } }
run(player, 'tactic burn clear the adds first')
check(#plan.tactics.burn.on == 2 and plan.tactics.burn.about == 'clear the adds first', '11: "tactic burn clear the adds first" is what it is for, the list stays')
run(player, 'tactic burn remove the adds')
check(#plan.tactics.burn.on == 2 and plan.tactics.burn.about == 'remove the adds', '11: "remove the adds" too')
run(player, 'tactic burn set up a wall')
check(#plan.tactics.burn.on == 2 and plan.tactics.burn.about == 'set up a wall', '11: "set up a wall" too')
run(player, 'tactic burn remove 2')
check(#plan.tactics.burn.on == 1, '11: "remove 2" is the edit')
run(player, 'tactic burn on add pt3 hold')
check(#plan.tactics.burn.on == 2 and plan.tactics.burn.on[1] == 'pt3 hold', '11: the old form "on add" still is')
run(player, 'tactic burn clear')
check(#plan.tactics.burn.on == 0, '11: "clear" alone clears')

-- ================================================================ second review of the Defaults, 2026-12-15
-- R4: an edit word that is incomplete or has the wrong number of words answers the usage; the description stays
plan.tactics.burn = { about = 'keep me', on = { 'hold', 'pt2 to ledge' } }
for _, line in ipairs({ 'tactic burn remove', 'tactic burn add', 'tactic burn set 2', 'tactic burn on remove', 'tactic burn remove 2 3',
    'tactic burn up', 'tactic burn on set 1' }) do
    run(player, line)
    check(plan.tactics.burn.about == 'keep me' and #plan.tactics.burn.on == 2 and T.said(player, '^!squad plan tactic <name> add <call>') ~= nil and
        T.said(player, 'does not read as an edit') ~= nil, string.format('R4: "%s": the usage, nothing changed (%s)', line, plan.tactics.burn.about))
end
run(player, 'tactic burn off remove')
check(plan.tactics.burn.about == 'keep me' and T.said(player, 'no list for turning off') ~= nil, 'R4: "off remove": no off list, nothing changed')
run(player, 'tactic burn remove the adds')
check(plan.tactics.burn.about == 'remove the adds' and #plan.tactics.burn.on == 2, 'R4: words that cannot be an edit still say what it is for')

-- R2: two holds for the same who add up: one row, said; a plan read with both has one
player, c = crew()
plans.ensure(player)
plan = plans.working(player)
run(player, 'default add pt3 hold melee')
run(player, 'default add pt3 hold magic')
check(#plan.defaultCalls == 13 and plan.defaultCalls[13] == 'pt3 hold' and chatSaid(player) == nil,
    'R2: "pt3 hold melee" then "pt3 hold magic": one row "pt3 hold", the menu shows it (2026-12-21: nothing in chat): ' .. table.concat(plan.defaultCalls, ';'))
run(player, 'default add pt2 hold magic')
run(player, 'default add mb thunder')
run(player, 'default set 1 pt2 hold melee')
check(table.concat(plan.defaultCalls, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness rest;rest 100;restfight off;pt2 hold;pt3 hold', 'R2: set: the row merges into the other one and goes: ' ..
    table.concat(plan.defaultCalls, ';'))
run(player, 'default add pt2 hold magic')
check(#plan.defaultCalls == 14 and T.said(player, '^Not kept: row 1 %(pt2 hold%) says that already for pt2') ~= nil, 'R2: what a row holds already: refused as before')
run(player, 'default add pt2 hold off')
check(#plan.defaultCalls == 14 and T.said(player, '^Not kept: row 1') ~= nil, 'R2: a row that ends the hold still replaces it: refused')
run(player, 'tactic t add pt2 hold melee')
run(player, 'tactic t add pt2 hold magic')
check(#plan.tactics.t.on == 1 and plan.tactics.t.on[1] == 'pt2 hold' and T.said(player, 'add up: row 1 is pt2 hold now') ~= nil, 'R2: in a tactic\'s list the same')
local merged, leftMerge = plans.clean({ defaultCalls = { 'follow', 'assist on', 'sleep adds', 'pt2 hold melee', 'mb ice', 'pt2 hold magic' } })
check(table.concat(merged.defaultCalls, ';') == 'follow;join defend;engagedist 20;tankpos front;meleepos behind;rangedpos any;spacing 3;raisewait 3;getup now;weakness act;rest 100;restfight off;pt2 hold;mb ice' and #leftMerge == 1 and leftMerge[1]:find('sleep adds', 1, true) ~= nil,
    'R2: a plan read with both rows has one "pt2 hold": ' .. table.concat(merged.defaultCalls, ';'))

-- 13: a plan already named "default" is saved under its name; a new plan may not take it
player, c = crew()
plans.ensure(player)
plan = plans.working(player)
check(plans.keep(player:getID(), 'default', plans.clean(plan, true), false), '(a plan named "default" from before it was a word)')
run(player, 'load default')
plan = plans.working(player)
check(plan.name == 'default', '13: a plan named "default" from before loads')
plan.roles.tanks = { 'oriel' }
A.touch(player)
plans.flush(player)
check(plans.saved(plans.readStore(), 4, 'default').plan.roles.tanks[1] == 'oriel', '13: and keeps itself under its name (2026-12-16)')
run(player, 'new default')
check(T.said(player, 'not a word of this command') ~= nil, '13: a new plan may not be named "default"')

-- ================================================================ 2026-12-16, plans1: S4's commands and lines
player, c = crew()
plans.ensure(player)
plan = plans.working(player)
local cancelled, lines, ended, renamed = {}, {}, {}, {}
xi.alliance.calls = {
    endTactic = function(_, name) ended[#ended + 1] = name return {}, {} end,
    renameTactic = function(_, old, new) renamed[#renamed + 1] = string.format('%s>%s', old, new) end,
    check = function(_, call)
        if call:find('^release') then
            return 'release needs its own "yes": call it yourself'
        end

        return nil, call == 'all 2hr' and 'once' or 'hold', call:match('^(%a+)')
    end,
    rowKey = function(call) return call == 'pt2 follow far' and 'pt2|place' or nil end,
    endAttack = function(_, who) cancelled[#cancelled + 1] = who .. ' attack' return true end,
    cancelOrder = function(_, who, kind)
        cancelled[#cancelled + 1] = string.format('%s %s', who, kind)
        return who == 'pt2' and { 'pt2 to ledge' } or nil, {}
    end,
    line = function(_, text) lines[#lines + 1] = text return true end,
    catalogue = function() return { { id = 'defend', label = 'Defend the party', kind = 'defend', once = false, call = 'defend {v}', values = 'on,off', base = true, row = true },
        { id = 'twohour', label = 'Two-hour now', kind = '-', once = true, call = '2hr', values = '-', base = false } } end,
}
-- the tactic pinned to the orders bar (alt's last field), and the menu's answers to a tactic edit
run(player, 'tactic burst add hold')
check(T.said(player, '^squadpanel:alt|burst|0||0$') ~= nil and T.said(player, '^squadpanel:alok|tactic|1$') ~= nil, 'a tactic edit answers its alt lines, then alok|tactic|<rows>')
run(player, 'tactic burst pin')
check(plan.tactics.burst.pin == true and T.said(player, '^squadpanel:alt|burst|0||1$') ~= nil and T.said(player, '^squadpanel:alok|tactic|1$') ~= nil, 'pin: kept, alt says 1')
check(plans.clean(plan).tactics.burst.pin == true, 'pin: kept through the plan reader')
run(player, 'tactic burst unpin')
check(plan.tactics.burst.pin == nil and T.said(player, '^squadpanel:alt|burst|0||0$') ~= nil, 'unpin')
run(player, 'tactic nothere pin')
check(T.said(player, '^squadpanel:alno|tactic|') ~= nil, 'pin of a tactic the plan lacks: alno')
run(player, 'tactic burst add release all yes')
check(T.said(player, '^squadpanel:alno|tactic|') ~= nil and T.said(player, '^Not kept: ') ~= nil, 'a refused tactic edit: alno and the reason')
run(player, 'tactic burst rename blast')
check(renamed[1] == 'burst>blast' and plan.tactics.blast ~= nil, '(review 7) a tactic renamed: what is on of it goes to the new name (C.renameTactic)')
run(player, 'tactic blast rename burst')
run(player, 'tactic burst delete')
check(plan.tactics.burst == nil and T.said(player, '^squadpanel:alok|tactic|0$') ~= nil and ended[1] == 'burst',
    'a tactic deleted: turned off first (review 7, C.endTactic), alok|tactic|0')
-- the orders list (alliance_calls.lua C.catalogue)
run(player, 'ui orders')
check(T.said(player, '^squadpanel:aldw|defend|Defend the party|defend|0|defend {v}|on,off|1|%-|1|all$') ~= nil and T.said(player, '^squadpanel:aldw|twohour|Two%-hour now|%-|1|2hr|%-|0|0|0|all$') ~= nil and
    T.said(player, '^squadpanel:alok|orders|2$') ~= nil, 'ui orders: aldw lines, then alok|orders|<n>')
-- In force: a chip removed by who and kind
run(player, 'inforce off pt2 place')
check(cancelled[#cancelled] == 'pt2 place' and T.said(player, '^Cancelled for pt2: where they are') ~= nil and T.said(player, '^squadpanel:alok|inforce|') ~= nil,
    'inforce off <who> <kind>: that order by hand ends (C.cancelOrder), then the chips and alok')
run(player, 'inforce off pt3 hold')
check(T.said(player, '^squadpanel:alno|inforce|pt3|hold|') ~= nil, 'no such order: alno')
run(player, 'inforce off pt2_and_pt3 tactic air')
run(player, 'inforce off all kill')
run(player, 'inforce off koten attack')
check(table.concat(lines, ';') == 'pt2 and pt3 tactic air off;kill off' and cancelled[#cancelled] == 'koten attack', 'a tactic chip and the kill order end by their own calls, an attack by itself: ' .. table.concat(lines, ';'))
-- the release's words with plans edit the Defaults' rows (plans.setRow)
plans.setRow(player, '', 'engagedist', 'engagedist 35')
check(plan.defaultCalls[3] == 'engagedist 35' and T.said(player, '^squadpanel:alok|default|12$') ~= nil, 'setRow for everyone: the base row')
plans.setRow(player, 'pt2', 'place', 'follow far')
check(plan.defaultCalls[13] == 'pt2 follow far', 'setRow for a party: a row of its own')
plans.setRow(player, 'pt2', 'place', nil)
check(#plan.defaultCalls == 12, 'setRow "default" for a party: its row goes')
-- the Camp row on the orders bar (al's last field)
run(player, 'camprow on')
check(plan.camprow == true and T.said(player, '^squadpanel:al|.*|1$') ~= nil and T.said(player, '^squadpanel:alok|plan|1$') ~= nil, 'camprow on: kept, al ends with 1')
run(player, 'camprow off')
check(plan.camprow == false and T.said(player, '^squadpanel:al|.*|0$') ~= nil and plans.clean(plan).camprow == false, 'camprow off: 0, kept through the reader')
run(player, 'camprow maybe')
check(T.said(player, '^squadpanel:alno|plan|') ~= nil, 'camprow with another word: alno')
-- "+ Add a second party": lined up (l) also with nobody in pt2 / pt3 yet
plan.parties = 3
check(plans.summaryLine(player, 'al'):find('|l|', 1, true) ~= nil, 'al: three parties and nobody lined up yet: state l')
plan.parties = nil
-- the plan check is not run on every poll: its count is kept until something it reads changes
local checks, realCheck = 0, plans.check
plans.check = function(p) checks = checks + 1 return realCheck(p) end
plans.checked = {}
plans.summaryLine(player, 'al')
plans.summaryLine(player, 'al')
plans.summaryLine(player, 'al')
check(checks == 1, 'three polls: the check ran once: ' .. checks)
A.fire('plan', player)
plans.summaryLine(player, 'al')
check(checks == 2, 'the plan changed: it runs again')
run(player, 'check ui')
plans.summaryLine(player, 'al')
check(checks == 3, 'the check asked: it runs and its count is kept for the next poll: ' .. checks)
T.now = T.now + plans.CHECK_EVERY
plans.summaryLine(player, 'al')
check(checks == 4, 'after a minute: again')
plans.check = realCheck
xi.alliance.calls = nil

T.done()
