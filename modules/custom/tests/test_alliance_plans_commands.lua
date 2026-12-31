-- Alliance plans, the commands (alliance_plans.lua): !squad plan save / load / new / delete / check / macros / slot /
-- export / import, the warning before unsaved roles or marks are dropped, the Squads menu's lines, a share code sent in
-- parts, a call from the menu, and the walk across the alliance. The real alliance_plans.lua with stand-ins
-- (alliance_plans_prelude.lua); the hooks in squad.lua, gambits_member.lua, gambits_squad.lua and bots.lua are read.
--   luajit test_alliance_plans_commands.lua <server root>
local root = assert(arg[1], 'usage: test_alliance_plans_commands.lua <server root>')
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

local function crew()
    return T.world({
        { name = 'Oriel', job = 'PLD', sub = 'WAR', pt = 1 }, { name = 'Koten', job = 'NIN', sub = 'WAR', pt = 2 },
        { name = 'Mira', job = 'WHM', sub = 'BLM', pt = 2, mpp = 40 }, { name = 'Paku', job = 'BLM', sub = 'WHM', pt = 3 },
        { name = 'Wabu', job = 'BLM', sub = 'RDM', pt = 3, tp = 1200.7 },
    })
end

-- what the other streams' setup commands do: write into the working plan and touch it
local function setUp(player)
    plans.ensure(player)
    local plan = A.plan(player)
    plan.lineup = { { 'oriel' }, { 'koten', 'mira' }, { 'paku', 'wabu' } }
    plan.roles.tanks = { 'koten', 'oriel' }
    plan.roles.stunners = { 'wabu', 'paku' }
    plan.zones[7] = { marks = { wall = { x = 1, y = 2, z = 3 } }, routes = {}, layouts = { air = { [1] = 'wall' } } }
    A.touch(player)
    return plans.working(player)
end

-- (2026-12-15) "!squad plan save" no longer takes each party's Assist from the moment (2026-12-14 it did, into
-- plan.defaults[party].assist): the plan's Defaults say it in rows the player sees. A plan saved that way reads its "off" as
-- a row "ptN assist off"
local okAssist, whyAssist = pcall(function()
    local p2 = crew()
    setUp(p2)
    A.partyAssist = function(_, party)
        return ({ 1, 0, 'm' })[party]
    end
    run(p2, 'save assisted')
    local kept = plans.saved(plans.readStore(), 4, 'assisted')
    check(kept ~= nil and kept.plan.defaults[2] == nil and #kept.plan.defaultCalls == #plans.BASE, 'plan save: no Assist taken from the moment, the Defaults as they are')
    local old = plans.clean({ defaults = { [2] = { assist = 0, engage = 1 }, [3] = { assist = 1 } } }, true)
    check(old.defaultCalls[1] == 'follow' and old.defaultCalls[13] == 'pt2 join order' and
        #old.defaultCalls == 13 and next(old.defaults) == nil, 'a plan saved with pt2 Assist off: a Defaults row "pt2 join order" (its engage said nothing then), the old value dropped: ' ..
        table.concat(old.defaultCalls, ';'))
    A.partyAssist = nil
    T.disk[plans.PATH] = nil -- (the store as it was: the cases below start with no saved plan)
end)
check(okAssist, string.format('the Assist case ran: %s', tostring(whyAssist)))

-- ================================================================ always one plan in use: General, new, load, rename, delete
-- (2026-12-16, plan format 2: a plan keeps itself, there is no save and no "changed since saved")
local player, c = crew()
run(player, '')
check(T.said(player, '^Plan in use: General %(changes autosave%)$') ~= nil and T.said(player, '^Your plans: General$') ~= nil,
    '!squad plan with nothing set up: General is in use, made at the first use')
local plan = setUp(player)
check(plan.name == 'general' and plan.slots[2][2].name == 'mira' and plan.slots[2][2].job == 'WHM', 'a setup command changes General, and the slots follow the line-up')
run(player, 'save')
check(T.said(player, '^Plans keep themselves: every change is in the plan General already') ~= nil, 'save without a name: plans keep themselves')
run(player, 'new')
check(T.said(player, 'Give the plan a name') ~= nil and T.said(player, '^squadpanel:alno|plan|%-|name|') ~= nil, 'new without a name asks for one (alno for the menu)')
run(player, 'new two-words')
check(T.said(player, 'one word of letters and digits') ~= nil, 'a name that is not a word is refused')
run(player, 'new load')
check(T.said(player, 'not a word of this command') ~= nil, 'a command word is not a plan name')
run(player, 'new general')
check(T.said(player, 'General is the name of your first plan') ~= nil, 'nor is General')
run(player, 'new burn')
check(T.said(player, 'Not made: burn is a spell') ~= nil and plans.working(player).name == 'general', 'the naming rules of the alliance are asked (xi.alliance.nameProblem)')
run(player, 'new Tiamat copy')
plan = plans.working(player)
check(T.said(player, '^The plan tiamat %(a copy of the plan you used%) is in use') ~= nil and plan.name == 'tiamat' and plan.roles.tanks[2] == 'oriel' and
    T.said(player, '^squadpanel:al|0|tiamat|0|') ~= nil and T.said(player, '^squadpanel:alok|plan|1$') ~= nil, 'new <name> copy: a copy of the plan in use, in use at once')
check(T.disk[plans.PATH] ~= nil and plans.saved(plans.readStore(), 4, 'tiamat') ~= nil and plans.saved(plans.readStore(), 4, 'general') ~= nil,
    'both are in the data file, under this character')
run(player, '')
check(T.said(player, '^Plan in use: tiamat %(changes autosave%)$') ~= nil and T.said(player, '^pt2: Koten, Mira') ~= nil and T.said(player, '^tanks: Koten, Oriel') ~= nil
    and T.said(player, '^Here: 1 marks, 0 routes, 1 layouts') ~= nil and T.said(player, '^Your plans: General, tiamat') ~= nil, '!squad plan shows the plan in use and the plans')
-- (fix 11, regression 4) a member lined up but not out (pt2 / pt3 before form) is shown as the game writes its name
plan.lineup[3] = plan.lineup[3] or {}
plan.lineup[3][#plan.lineup[3] + 1] = 'zeno'
run(player, '')
check(T.said(player, '^pt3: .*Zeno') ~= nil and T.said(player, '^pt3: .*zeno') == nil, '(fix 11) a member not out: Zeno, not zeno')
table.remove(plan.lineup[3])
run(player, 'save tiamat')
check(T.said(player, 'you have a plan called tiamat already') ~= nil, 'save <name> is new <name> copy: a name that is taken is refused')

-- a change is in the plan in use; load asks nothing and keeps what is out
plan.roles.tanks = { 'oriel' }
plan.zones[7].marks.ledge = { x = 5, y = 5, z = 5 }
A.touch(player)
local usedBefore = A.used
run(player, 'load general')
check(A.used > usedBefore and T.said(player, '^Using the plan General, with who is out now%.') ~= nil and plans.working(player).zones[7].marks.ledge == nil,
    'load: another plan in use at once, nothing asked')
check(plans.saved(plans.readStore(), 4, 'tiamat').plan.zones[7].marks.ledge ~= nil and plans.saved(plans.readStore(), 4, 'tiamat').plan.roles.tanks[1] == 'oriel',
    'the plan left keeps its changes (written before the load)')
check(T.said(player, '^squadpanel:alend|') ~= nil and T.said(player, '^squadpanel:alok|plan|1$') ~= nil, 'load answers the whole ui answer, then alok')
run(player, 'load nosuch')
check(T.said(player, 'There is no plan called nosuch') ~= nil, 'loading a plan that is not there says so')
run(player, 'load tiamat bogus')
check(T.said(player, 'load <name> %[keep | members%]') ~= nil and plans.working(player).name == 'general', 'load with a word it does not know says how')
usedBefore = A.used
run(player, 'load tiamat keep')
plan = plans.working(player)
check(A.used == usedBefore + 1 and c.plan == plan and plan.zones[7].marks.ledge ~= nil and plan.roles.tanks[1] == 'oriel' and plan.lineup[3][2] == 'wabu',
    'load ... keep goes through xi.alliance.usePlan: its roles, marks and line-up')
check(plans.saved(plans.readStore(), 4, 'tiamat').plan ~= plan, 'the plan in use is a copy, not the table of the store')
-- load with its members: S3's seam is asked (a stub until then says so)
run(player, 'load general members')
check(T.said(player, 'with its members') ~= nil and T.said(player, 'not called on this server yet') ~= nil, 'load members with the stub: said that nobody is called')
local brought = nil
local bring = xi.alliance.lineup.bring
xi.alliance.lineup.bring = function(who, p)
    brought = { who = who, name = p.name }
    return 2
end

run(player, 'load tiamat members')
check(brought ~= nil and brought.who == player and brought.name == 'tiamat' and T.said(player, 'not called') == nil, 'load members: xi.alliance.lineup.bring(player, plan)')
xi.alliance.lineup.bring = bring

-- new empty, and copies of another plan
run(player, 'new fresh')
plan = plans.working(player)
check(T.said(player, '^The plan fresh %(empty%) is in use') ~= nil and next(plan.roles) == nil and plan.lineup[2][1] == 'koten' and plan.lineup[3][2] == 'wabu',
    'new <name>: empty, with the members out in their parties')
check(plans.saved(plans.readStore(), 4, 'tiamat').plan.roles.tanks[1] == 'oriel', 'the plan before is kept as it was')
c.formed = true
run(player, 'new fresh2 empty')
plan = plans.working(player)
check(#plan.lineup[2] == 2 and plan.lineup[3][1] == 'paku' and next(plan.roles) == nil, 'new while an alliance is formed keeps who is out, in their parties')
c.formed = false
run(player, 'new cp copy tiamat')
check(plans.working(player).name == 'cp' and plans.working(player).zones[7].marks.ledge ~= nil, 'new <name> copy <other>: a copy of that plan')
run(player, 'new cp2 copy nosuch')
check(T.said(player, 'there is no plan called nosuch') ~= nil and plans.working(player).name == 'cp', 'a copy of a plan that is not there is refused')

-- rename
run(player, 'rename general boss')
check(T.said(player, 'General keeps its name') ~= nil and T.said(player, '^squadpanel:alno|plan|') ~= nil, 'General is never renamed')
run(player, 'rename boss')
check(plans.working(player).name == 'boss' and plans.saved(plans.readStore(), 4, 'cp') == nil and plans.saved(plans.readStore(), 4, 'boss') ~= nil and
    plans.saved(plans.readStore(), 4, plans.WORKING).plan.inUse == 'boss' and T.said(player, '^squadpanel:al|0|boss|') ~= nil, 'rename <new>: the plan in use, the pointer follows')
run(player, 'rename tiamat tia')
check(plans.saved(plans.readStore(), 4, 'tia') ~= nil and plans.saved(plans.readStore(), 4, 'tiamat') == nil and T.said(player, '^squadpanel:alp|tia|0|') ~= nil and
    plans.working(player).name == 'boss', 'rename <old> <new>: from the list, with its alp line')
run(player, 'rename tia boss')
check(T.said(player, 'you have a plan called boss already') ~= nil, 'a name that is taken is refused')

-- delete
run(player, 'delete')
check(T.said(player, 'Which plan') ~= nil, 'delete needs a name')
run(player, 'delete general')
check(T.said(player, 'cannot be deleted') ~= nil and plans.saved(plans.readStore(), 4, 'general') ~= nil, 'General is never deleted')
run(player, 'delete tia')
check(T.said(player, '^Deleted the plan tia%.$') ~= nil and plans.saved(plans.readStore(), 4, 'tia') == nil and plans.saved(plans.readStore(), 4, 'boss') ~= nil,
    'delete removes that plan only')
run(player, 'delete boss')
check(T.said(player, 'General is in use now') ~= nil and plans.working(player).name == 'general' and plans.saved(plans.readStore(), 4, plans.WORKING).plan.inUse == 'general',
    'deleting the plan in use puts General in use')
run(player, 'what')
check(T.said(player, '^!squad plan |') ~= nil, 'an unknown word lists the forms')

-- a Classic player: one line, nothing else
T.plansOn = false
run(player, 'new other')
check(#player.lines == 1 and player.lines[1] == 'Plans need New squadmates.' and plans.saved(plans.readStore(), 4, 'other') == nil, 'a Classic player: one plain line for any plan command')
T.plansOn = nil

-- ================================================================ slots, check, macros
player, c = crew()
plan = setUp(player)
run(player, 'slot pt3 3 healer')
check(plan.slots[3][3].need == 'healer' and T.said(player, 'pt3 place 3 asks for any healer') ~= nil, 'slot: a place asks for any healer')
run(player, 'slot pt2 2 blm/rdm')
check(plan.slots[2][2].job == 'BLM' and plan.slots[2][2].sub == 'RDM' and plan.slots[2][2].name == 'mira' and plan.slots[2][2].auto == nil, 'slot: a place asks for a job and support job')
run(player, 'slot pt9 1 WHM')
check(T.said(player, '^!squad plan slot') ~= nil, 'slot with a bad party says how')
local slotsBefore = plans.text(plan.slots)
for _, place in ipairs({ 'nan', 'inf', '-inf', '1.5', '0', '7' }) do
    run(player, string.format('slot pt2 %s WHM', place))
    check(T.said(player, '^!squad plan slot') ~= nil and plans.text(plan.slots) == slotsBefore, string.format('slot: "%s" is no place', place))
end

c.out[4] = nil   -- Paku and Wabu are not out
c.out[5] = nil
plan.roles.kiters = { 'oriel' }
plan.watchlists.stun = { 'absolute terror' }
player.target = T.entity({ id = 17000001, name = 'Tiamat', mob = true, immune = xi.immunity.STUN })
xi.alliance.marks = { planCheck = function() return { 'mark ledge is missing in this zone' } end }
-- (2026-12-17) the two new rows are named by the check until the player changes his rows
do
    local planNow = plans.working(player)
    planNow.joinWas = { weak = 'act' }
    local function named() return table.concat(plans.check(player), '\n'):find('Two new rows for everyone: Weakness "Act normally", as this plan did until now, and Wait for Raise 3 minutes', 1, true) ~= nil end
    check(named(), 'check: the new rows, once for the plan')
    local list = {}
    for i, row in ipairs(planNow.defaultCalls) do list[i] = row end
    list[plans.baseAt('raisewait')] = 'raisewait 5'
    plans.keepDefaults(player, planNow, list)
    check(not named() and planNow.joinWas == nil, 'check: gone once he changed a row')
end

-- (2026-12-17, soak) no line of the check is cut: the menu's line is at most plans.LINE long, whatever the names
do
    local checkBefore, onBefore = plans.check, plans.on
    local name = 'Celesdeauloisos'
    local long = string.format('%s and the main tank take the monster from each other by turns: its Animated Flourish needs "The main tank is not on this monster"', name)
    local many = string.format('%s have no Raise rule', string.rep(name .. ' (WHM), ', 17))
    plans.on = function() return true end
    plans.check = function() return { long, many, 'short' }, { { part = 'members', who = name }, { part = 'roles', who = '-' }, { part = 'marks', who = '-' } } end
    local linesBefore = player.lines
    player.lines = {}
    plans.command(player, { 'check', 'ui' })
    local whole, most, ends, pieces = { '', '' }, 0, nil, 0
    for _, line in ipairs(player.lines) do
        most = math.max(most, #line)
        local text, part = line:match('^squadpanel:alck|(.-)|(%a+)|')
        local at = part == 'members' and 1 or (part == 'roles' and 2) or nil
        if at ~= nil then
            pieces = pieces + 1
            whole[at] = string.format('%s%s%s', whole[at], whole[at] ~= '' and ' ' or '', (text:gsub('^%.%.%. ', '')))
        end

        ends = line:match('^squadpanel:alckend|(%d+)') or ends
    end

    check(whole[1] == long and whole[2] == many and most <= plans.LINE, string.format('check ui: a long line comes whole, in parts (%d, the longest %d)', pieces, most))
    check(ends == '3', 'check ui: the count is of things, not of lines: ' .. tostring(ends))
    -- (review) the same without plans, whose line has no part and no who
    local asked = 0
    plans.on = function() asked = asked + 1 return asked == 1 end -- (they are switched off while the check runs)
    player.lines = {}
    plans.command(player, { 'check', 'ui' })
    local plain, longest = {}, 0
    for _, line in ipairs(player.lines) do
        longest = math.max(longest, #line)
        local text = line:match('^squadpanel:alck|(.*)$')
        plain[#plain + 1] = text ~= nil and (text:gsub('^%.%.%. ', '')) or nil
    end

    check(table.concat(plain, ' ') == string.format('%s %s short', long, many) and longest <= plans.LINE, string.format('check ui without plans: whole too (the longest %d)', longest))
    plans.on = function() return true end
    player.lines = {}
    plans.command(player, { 'check' })
    check(table.concat(player.lines, ' '):find('monster"', 1, true) ~= nil, 'check in the chat log: whole too')
    plans.check, plans.on, player.lines = checkBefore, onBefore, linesBefore
end

-- (2026-12-17) hate without being a tank, and a tank without a hate tool
do
    local A2 = xi.alliance
    local hateBefore, roleBefore, whoHas = A2.hateRows, A2.hasRole, {}
    local first, second = A2.all(player)[1], A2.all(player)[2]
    A2.hateRows = function(member) return whoHas[member:getID()] or { any = false } end
    A2.hasRole = function(member, role) return role == 'tanks' and member:getID() == first:getID() end
    whoHas[second:getID()] = { any = true, loose = 'Provoke' }
    local text = table.concat(plans.check(player), '\n')
    check(text:find(first:getName() .. ' is a tank without Provoke, Flash or another hate tool', 1, true) ~= nil, 'check: a tank with no hate rule')
    check(text:find(second:getName() .. ' has Provoke but is not in the Tanks', 1, true) ~= nil, 'check: Provoke on a member that is no tank')
    whoHas = { [first:getID()] = { any = true }, [second:getID()] = { any = true } }
    text = table.concat(plans.check(player), '\n')
    check(text:find('hate tool', 1, true) == nil and text:find('not in the Tanks', 1, true) == nil, 'check: nothing to say when the tank has one, and the other\'s rows mind the tank')
    -- two tanks, the second one's Provoke does not ask who the main tank is on
    A2.hasRole = function(_, role) return role == 'tanks' end
    whoHas = { [first:getID()] = { any = true, turns = 'Provoke' }, [second:getID()] = { any = true, turns = 'Provoke' } }
    local turnsText = 'and the main tank take the monster from each other by turns: its Provoke needs "The main tank is not on this monster"'
    local order = A2.role
    A2.role = function(p, role) if role == 'tanks' then return { first, second } end return order(p, role) end
    text = table.concat(plans.check(player), '\n')
    check(text:find(second:getName() .. ' ' .. turnsText, 1, true) ~= nil and text:find(first:getName() .. ' ' .. turnsText, 1, true) == nil, 'check: two tanks that take it by turns, said of the second')
    whoHas[second:getID()] = { any = true }
    check(not table.concat(plans.check(player), '\n'):find(turnsText, 1, true), 'check: its rows ask: nothing to say')
    A2.role = order
    A2.hateRows, A2.hasRole = hateBefore, roleBefore

    -- (2026-12-17) Attack against the rules and the weapon
    local attack = nil
    A2.attackNow = function(member) return member:getID() == first:getID() and attack or nil end
    local function says(a, line)
        attack = a
        return table.concat(plans.check(player), '\n'):find(string.format('%s: %s', first:getName(), line), 1, true) ~= nil
    end

    check(says({ mode = 'melee', chosen = true, rule = true, rules = false, value = 3 }, 'Attack is Melee, so its rule "Ranged attack" is not used'), 'check: a chosen Melee against a rule that shoots')
    check(says({ mode = 'ranged', chosen = true, rules = true, value = 4, missing = 'no ammunition' }, 'Attack is Ranged and it has no ammunition: it neither shoots nor hits'), 'check: Ranged without ammunition')
    check(says({ mode = 'ranged', chosen = true, rules = true, value = 1 }, 'Attack "on" is Ranged now'), 'check: the "on" of a Ranger from before')
    check(not says({ mode = 'melee', chosen = false, rule = true, rules = true, value = 0 }, 'Attack'), 'check: by job nothing to say')
    A2.attackNow = nil
    local planNow = plans.working(player)
    planNow.joinWas = { placed = true, gather = true, away = true, persons = true, shots = true }
    text = table.concat(plans.check(player), '\n')
    check(text:find('Melee position "behind", Ranged position "any" and Ranged spacing 3', 1, true) ~= nil and text:find('Ranged spacing 0 (close together)', 1, true) ~= nil and
        text:find('set their Range instead', 1, true) ~= nil and text:find('The Position of a member is a row', 1, true) ~= nil and text:find('A tactic sets Attack to Off', 1, true) ~= nil,
        'check: what became of an old plan')
    planNow.joinWas = nil

    -- a camp with a puller, and members that do not take what is brought
    local campBefore, callsBefore = xi.squad.campInfo, A2.calls
    local camp, values = { pullerBot = 21000001 }, {}
    xi.squad.campInfo = function() return camp end
    A2.calls = setmetatable({ joinOf = function(member) return values[member:getID()] or 'defend' end }, { __index = callsBefore })
    check(not table.concat(plans.check(player), '\n'):find('Camp with a puller', 1, true), 'check: a puller, everyone joins: nothing to say')
    values[first:getID()] = 'me'
    text = table.concat(plans.check(player), '\n')
    check(text:find('Camp with a puller, and Join fights "With me only" for ' .. first:getName() .. ': what is brought there waits until you fight it too', 1, true) ~= nil, 'check: "With me only" with a puller')
    for _, member in ipairs(A2.all(player)) do values[member:getID()] = 'order' end
    check(table.concat(plans.check(player), '\n'):find('"On my order" for everyone: what is brought there waits until you order an attack', 1, true) ~= nil, 'check: "On my order" with a puller')
    camp = { puller = 0 }
    check(not table.concat(plans.check(player), '\n'):find('Camp with a puller', 1, true), 'check: no puller: nothing')
    xi.squad.campInfo, A2.calls = campBefore, callsBefore
end

local lines = plans.check(player)
local all = table.concat(lines, '\n')
check(lines[1] == 'mark ledge is missing in this zone', 'check: the positions part comes from alliance_marks.lua, first')
check(all:find('pt3 place 3 (any healer) is open', 1, true) ~= nil, 'check: an open slot')
-- (2026-12-16, glue) a line-up before forming: parties 2 and 3 are not out by design, no line for them
check(all:find('Paku (pt3) is not out', 1, true) == nil, 'check: a lined-up member of pt3 before forming is no line')
check(all:find('pt2 place 2 asks for BLM/RDM, Mira is WHM', 1, true) ~= nil, 'check: a member in a slot that asks for another job')
check(all:find('stunners: nobody in this role is out (Wabu, Paku)', 1, true) ~= nil, 'check: a role with nobody in it')
check(all:find('healers: nobody', 1, true) ~= nil, 'check: no healer at all')
check(all:find('Oriel is a kiter without a speed tool', 1, true) ~= nil, 'check: a kiter without a speed tool')
check(all:find('Tiamat cannot be stunned', 1, true) ~= nil, 'check: the stun watchlist against a target that cannot be stunned')
xi.alliance.marks.planCheck = function() return { 'Oriel: a kiter needs Flee' } end
check(not table.concat(plans.check(player), '\n'):find('without a speed tool', 1, true), 'check: kiters are left to alliance_marks.lua when it reports them')
xi.alliance.marks.planCheck = function() error('boom') end
check(#plans.check(player) > 0, 'check: a failing positions part does not stop the rest')
xi.alliance.marks = nil
player.target = nil
c.out[1].speed = 62
check(not table.concat(plans.check(player), '\n'):find('kiter', 1, true), 'check: a kiter with faster feet is fine')
run(player, 'check')
check(T.said(player, '^Plan check, %d+ to look at:') ~= nil, '!squad plan check lists them')
player, c = crew()
plan = setUp(player)
plan.tactics.air = 'ranged only'
run(player, 'macros')
check(T.said(player, '^Suggested macro lines') ~= nil and T.said(player, '/p tactic air  %+  /p layout air') ~= nil and T.said(player, '/p tank swap') ~= nil
    and T.said(player, '/p readycheck') ~= nil, 'macros: suggestions from the plan (a tactic and a layout of one name in one macro, tank swap with two tanks)')
run(player, 'macros add /p pt3 healers support pt1')
check(plan.macros[1] == '/p pt3 healers support pt1', 'macros add keeps a line in the plan')
run(player, 'macros')
check(T.said(player, '^Macro lines of this plan') ~= nil and T.said(player, '/p pt3 healers support pt1') ~= nil and T.said(player, '/p tank swap') == nil, 'macros: the plan\'s own lines when it has any')
run(player, 'macros clear')
check(#plan.macros == 0, 'macros clear')
run(player, 'tactic Ground melee in, mages at the wall')
check(plan.tactics.ground.about == 'melee in, mages at the wall' and #plan.tactics.ground.on == 0 and T.said(player, '/p tactic ground') ~= nil, 'tactic: the plan names a tactic and what it is for')
run(player, 'tactic burn')
check(plan.tactics.burn == nil and T.said(player, 'Not kept: burn is a spell') ~= nil, 'tactic: the naming rules apply')
run(player, 'tactic delete ground')
check(plan.tactics.ground == nil, 'tactic delete')
run(player, 'tactic delete nosuch')
check(T.said(player, '^!squad plan tactic <name>') ~= nil, 'tactic delete of a name that is not there says how')
c.tacticsOn = { [2] = { 'burnphase' } }
run(player, 'save withtactic')
check(plans.working(player).tactics.burnphase.about == '' and plans.saved(plans.readStore(), 4, 'withtactic').plan.tactics.burnphase.about == '', 'save <name> (a copy): a tactic that is on now is one of the plan\'s')
c.tacticsOn = nil

-- ================================================================ export, import, a share code from the menu
player, c = crew()
plan = setUp(player)
run(player, 'save tiamat')
run(player, 'export tiamat')
local file = T.disk[plans.SHARE_DIR .. '/tiamat.plan.txt']
check(file ~= nil and T.said(player, 'tiamat.plan.txt') ~= nil, 'export writes a share file in the server\'s plan folder')
check(not file:find('koten', 1, true) and file:find('#2.1', 1, true) ~= nil and file:find('job="NIN"', 1, true) ~= nil, 'without names: slots with the jobs they need')
run(player, 'export tiamat ui')
local parts, total = {}, 0
for _, line in ipairs(player.lines) do
    local n, of, text = line:match('^squadpanel:alcode|(%d+)|(%d+)|(%w+)$')
    check(n ~= nil and #line <= 150, 'a code line fits a chat line')
    parts[tonumber(n)] = text
    total = tonumber(of)
end

check(#parts == total and total >= 2, 'the share code comes in numbered parts')
local code = table.concat(parts)
check(plans.parse(code) ~= nil, 'the parts together are the share code')
run(player, 'export nosuch ui')
check(T.said(player, '^squadpanel:alcode|0|0|') ~= nil, 'export of a plan that is not there answers the menu with the reason')

-- another character imports it
local friend = T.entity({ id = 9, name = 'Friend', job = 'WAR', sub = 'NIN' })
local fc = A.ensure(friend)
fc.out =
{
    T.entity({ id = 21000050, name = 'Hana', job = 'WHM', sub = 'BLM', owner = 9, pt = 1 }),
    T.entity({ id = 21000051, name = 'Riku', job = 'NIN', sub = 'WAR', owner = 9, pt = 1 }),
}
run(friend, 'import tiamat')
check(T.said(friend, '^Imported the plan tiamat %(5 slots%)') ~= nil, 'import reads the share file into the saved plans')
check(plans.saved(plans.readStore(), 9, 'tiamat').shared == true and plans.saved(plans.readStore(), 4, 'tiamat').shared == nil, 'as a shared plan of that character only')
check(next(plans.working(friend).roles) == nil, 'an import never touches the plan in use')
run(friend, 'import tiamat')
check(T.said(friend, 'You have a plan called tiamat already') ~= nil, 'a second import under the same name is refused')
run(friend, 'import tiamat as copy1')
check(T.said(friend, '^Imported the plan copy') ~= nil, 'import ... as <name>')
run(friend, 'import ../../etc/passwd')
check(T.said(friend, '^!squad plan import <file>') ~= nil, 'a file name is one word: no paths')
-- names Windows keeps for devices: "con.plan.txt" is the console, reading it would wait for a key in the server's window
for _, device in ipairs({ 'con', 'NUL', 'prn', 'aux', 'com1', 'lpt9' }) do
    T.disk[string.format('%s/%s.plan.txt', plans.SHARE_DIR, string.lower(device))] = file
    run(friend, string.format('import %s as fromdevice', device))
    check(T.said(friend, 'Windows keeps that name for a device') ~= nil and plans.saved(plans.readStore(), 9, 'fromdevice') == nil,
        string.format('import %s: a device name is no file', device))
    T.disk[string.format('%s/%s.plan.txt', plans.SHARE_DIR, string.lower(device))] = nil
end

check(not plans.deviceName('console') and not plans.deviceName('com10') and not plans.deviceName('tiamat') and not plans.deviceName(nil), '(other names are files)')
run(player, 'save nul')
run(player, 'export nul')
check(T.said(player, 'No file was written: Windows keeps the name nul for a device') ~= nil and T.disk[plans.SHARE_DIR .. '/nul.plan.txt'] == nil,
    'export of a plan called nul writes no file, and says how to get one')
run(player, 'export nul ui')
check(T.said(player, '^squadpanel:alcode|1|') ~= nil, 'its share code is still given to the menu')
run(player, 'delete nul')
-- (fix 10, the owner) a plan load says which of the plan's sleepers, stunners and raisers out have no row for it
A.noRuleLines = function(_, role, chosen)
    return role == 'sleepers' and chosen == true and { 'Wabu has no sleep rule: its Rule Set needs one, or it will not sleep.' } or {}
end
run(player, 'load tiamat')
check(T.said(player, '^Wabu has no sleep rule: its Rule Set needs one, or it will not sleep%.$') ~= nil, '(fix 10) plan load: a sleeper with no sleep row is named')
A.noRuleLines = nil
-- a share file that is too large is refused before anything looks through it (blanks without end kept the server busy)
T.disk[plans.SHARE_DIR .. '/big.plan.txt'] = string.format('%s x', string.rep(' ', 400000))
local began = os.clock()
run(friend, 'import big')
check(T.said(friend, string.format('Not imported: the text is longer than %d characters', plans.MAX_TEXT)) ~= nil and os.clock() - began < 2,
    'a share file over the size limit is refused at once')
check(select(2, plans.parse(string.rep(' ', plans.MAX_TEXT + 1))) ~= nil and plans.parse(string.format('%s%s', string.rep(' ', 1000), file)) ~= nil,
    '(blanks around a plan of a fair size are still fine)')
run(friend, 'load tiamat')
local theirs = plans.working(friend)
check(theirs.slots[2][1].name == 'riku' and theirs.slots[2][2].name == 'hana' and theirs.roles.tanks[1] == 'riku' and theirs.roles.tanks[2] == '#1.1',
    'loading the shared plan lines up the friend\'s own members by job; an open slot stays a slot')
check(T.said(friend, 'Lined up by job:') ~= nil and T.said(friend, 'Still open:') ~= nil, 'and says who went where and what is open')
check(theirs.zones[7].marks.wall.z == 3, 'the marks came with the plan')
local linedUp = T.said(friend, 'Lined up by job:') or ''
check(linedUp:find(': Riku', 1, true) ~= nil and linedUp:find(': Hana', 1, true) ~= nil and linedUp:find('riku', 1, true) == nil,
    '(fix 10) the line-up names the members as the game writes them, not in lower case')

-- the alliance's naming rules at an import: a name that would be misread in a call is left out
T.disk[plans.SHARE_DIR .. '/names.plan.txt'] = '{format="xifo-plan",version=1,plan={name="names",partyNames={[2]="burn",[3]="north"},'
    .. 'tactics={burn="x",air="y"},zones={[7]={marks={burn={x=1,y=1,z=1},wall={x=1,y=1,z=1},camp={x=2,y=2,z=2}},routes={wall={"wall","camp"},loop={"wall","camp"}}}}}}'
run(friend, 'import names')
local named = plans.saved(plans.readStore(), 9, 'names').plan
check(named.partyNames[2] == nil and named.partyNames[3] == 'north' and named.tactics.burn == nil and named.tactics.air.about == 'y'
    and named.zones[7].marks.burn == nil and named.zones[7].marks.wall ~= nil and named.zones[7].marks.camp ~= nil, 'a party name, tactic or mark that is a spell is left out; the others stay')
check(named.zones[7].routes.wall == nil and named.zones[7].routes.loop ~= nil, 'a route named like a mark of its zone is left out')
check(T.said(friend, 'the tactic burn %(burn is a spell%)') ~= nil, 'and the answer says why')
run(friend, 'import names as burn')
check(T.said(friend, 'Not imported: burn is a spell') ~= nil, 'the plan\'s own name follows the rules too')

-- the menu sends a code in parts
run(friend, 'code begin')
for n, part in ipairs(parts) do
    run(friend, string.format('code part %d %s', n, part))
end

run(friend, 'code end frommenu')
check(T.said(friend, '^squadpanel:alimp|frommenu$') ~= nil and plans.saved(plans.readStore(), 9, 'frommenu') ~= nil, 'a share code sent in parts is imported')
check(T.said(friend, '^squadpanel:alpend|5$') ~= nil, 'and the menu gets the list of plans again (General among them)')
run(friend, 'code begin')
run(friend, 'code part 1 AP1zzzzzzz')
run(friend, 'code end broken')
check(T.said(friend, '^squadpanel:alimp|%-$') ~= nil and T.said(friend, '^Not imported:') ~= nil, 'a broken code is refused with a reason')
run(friend, 'code end again')
check(#friend.lines == 0, 'an end without a begin does nothing')
for _, number in ipairs({ 'nan', 'inf' }) do
    run(friend, 'code begin')
    local okPart, whyPart = pcall(run, friend, string.format('code part %s AP1zzzzzzz', number))
    check(okPart and plans.incoming[9] == nil, string.format('a part numbered "%s" is no part (as any word there: the code ends), and no error (%s)', number, tostring(whyPart)))
end

-- ================================================================ the Squads menu's lines
player, c = crew()
plan = setUp(player)
plan.tactics.air = 'Tiamat flies: ranged | magic only'
plan.slots[3][3] = { need = 'tank' }
c.formed = true
c.tacticsOn = { [1] = { 'air' }, [3] = { 'air', 'burnphase' } }
c.calls[c.out[2].id] = { to = 'ledge', hold2hr = true }
c.out[2].tactics = { air = true }
c.out[3].zone = 9
T.squad = { { name = 'Oriel' }, { name = 'Zed' }, { name = 'Two Words' } }
xi.alliance.calls = { line = function() return true end }
run(player, 'ui')
for _, line in ipairs(player.lines) do
    check(line:sub(1, 11) == 'squadpanel:' and #line <= 150, 'a menu line fits a chat line: ' .. line:sub(1, 30))
end

check(player.lines[1]:find('^squadpanel:al|1|general|0|pt1|pt2|pt3|7|c|1|f|5|4|%d+|%-$') ~= nil, 'al: formed, the plan, changed (always 0), party names, zone, calls can be sent, General, state, out, lined up, check lines: ' .. player.lines[1])
check(T.said(player, '^squadpanel:alm|2|1|Koten|NIN|75|WAR|1|0|0|0|%-|1$') ~= nil, 'alm: a member with its party, place, jobs; HP / MP / TP fields kept as 0')
check(T.said(player, '^squadpanel:alm|2|2|Mira|WHM|75|BLM|2|0|0|0|%-|1$') ~= nil, 'alm: a member in another zone (state 2), MP spent: still 0, has MP 1')
check(T.said(player, '^squadpanel:alm|3|2|Wabu|BLM|75|RDM|1|0|0|0|%-|1$') ~= nil, 'alm: a member with TP: 0 (no live numbers)')
-- (2026-12-16) two answers a moment apart while HP, MP and TP change: identical line for line (a menu may ask less often)
local firstAnswer = table.concat(player.lines, '\n')
for _, member in ipairs(c.out) do
    member.hpp, member.mpp, member.tp = 37, 12, 2500
end

run(player, 'ui')
check(table.concat(player.lines, '\n') == firstAnswer, 'two plan answers while HP, MP and TP change: the same, line for line')
-- (2026-12-18) "ui same <n>": the answer in parts, a part the same as in answer n is one alsame line. Rebuilt as the menu does
-- (squadplan.lua P.expand), it is the whole answer, line for line
do
    local held = { n = 0, parts = {} }
    local function rebuild(lines)
        local out, parts, part, n, total = {}, {}, nil, nil, nil
        for _, line in ipairs(lines) do
            local payload = line:sub(12)
            if payload:match('^alseq|') then
                n = tonumber(payload:match('^alseq|(%d+)$'))
            elseif payload:match('^alpart|') then
                part = payload:match('^alpart|(.*)$')
                parts[part] = {}
            elseif payload:match('^alsame|') then
                for name in payload:match('^alsame|(.*)$'):gmatch('[^,]+') do
                    parts[name] = held.parts[name]
                    for _, l in ipairs(held.parts[name] or { 'MISSING ' .. name }) do
                        out[#out + 1] = l
                    end
                end
                part = nil
            elseif payload:match('^alsend|') then
                total = tonumber(payload:match('^alsend|%d+|(%d+)$'))
            else
                parts[part][#parts[part] + 1] = line
                out[#out + 1] = line
            end
        end

        check(n ~= nil and total == #out, string.format('ui same: alseq and alsend, %s lines counted, %d rebuilt', tostring(total), #out))
        held = { n = n, parts = parts }
        return out
    end

    run(player, 'ui same 0')
    local sent = #player.lines
    check(table.concat(rebuild(player.lines), '\n') == firstAnswer, 'ui same 0: every part, rebuilt the whole answer')
    check(sent > #rebuild(player.lines) - 1, 'ui same 0: nothing left out')
    run(player, string.format('ui same %d', held.n))
    local short = #player.lines
    check(table.concat(rebuild(player.lines), '\n') == firstAnswer, 'ui same n: rebuilt from the held parts, the whole answer')
    check(short <= 4, string.format('ui same n, nothing changed: %d lines (alseq, alsame, alsend)', short))
    check(T.said(player, '^squadpanel:alm|') == nil, 'ui same n: no member line again')
    run(player, 'ui same 12345')
    check(#player.lines == sent, 'ui same with a number the server did not send: every part')
    rebuild(player.lines)
    local zoneWas = c.out[3].zone
    c.out[3].zone = player:getZoneID()
    run(player, string.format('ui same %d', held.n))
    local changed = player.lines
    local got = rebuild(changed)
    run(player, 'ui')
    check(table.concat(got, '\n') == table.concat(player.lines, '\n'), 'a member zoned: rebuilt is the whole answer')
    check(#changed < sent and table.concat(changed, '\n'):find('squadpanel:alpart|members', 1, true) ~= nil, 'a member zoned: its part is sent again')
    c.out[3].zone = zoneWas
    run(player, 'ui')
end
check(T.said(player, '^squadpanel:alo|3|3|any tank$') ~= nil, 'alo: an open slot and what it asks for')
check(T.said(player, '^squadpanel:ald|Koten|tanks 1|air|at ledge,hold2hr$') ~= nil, 'ald: roles with the turn, tactics on, standing calls as status words them')
check(T.said(player, '^squadpanel:alr|tanks|koten,oriel$') ~= nil, 'alr: a role in its order')
check(T.said(player, '^squadpanel:alt|air|5|Tiamat flies: ranged   magic only|0$') ~= nil and T.said(player, '^squadpanel:alt|burnphase|4||0$') ~= nil,
    'alt: the plan\'s tactics and the ones that are on, with the parties they are on in')
check(T.said(player, '^squadpanel:all|air$') ~= nil and T.said(player, '^squadpanel:alk|wall$') ~= nil, 'all, alk: layouts and marks of this zone')
check(T.said(player, '^squadpanel:alx|Zed$') ~= nil, 'alx: squad mates that are not lined up yet')
check(player.lines[#player.lines] == 'squadpanel:alend|5', 'alend closes the answer')
c.out[6] = T.entity({ id = 21000099, name = 'Extra', job = 'RNG', sub = 'NIN', pt = 3, owner = 4 })
run(player, 'ui')
check(T.said(player, '^squadpanel:alm|3|0|Extra|RNG') ~= nil, 'a member that is out but not lined up is listed with place 0')
check(T.said(player, '^squadpanel:alav') == nil and T.said(player, '^squadpanel:alfill') == nil, 'without alliance_form.lua: no alav, no alfill')
-- (2026-12-14, cap word alliance3: form calls only the line-up) everyone who could come and is not lined up, for the Setup
-- view's list (alliance_form.lua F.roster), and whether Fill by job would replace changes of the player's own (F.fillState)
local paku = c.plan.lineup[3][1]
c.plan.lineup[2][3] = 'nobu'
xi.alliance.form =
{
    roster = function()
        return
        {
            { name = paku, show = 'Paku', kind = 'recruit', job = 4, level = 68, party = 3 },
            { name = 'nobu', show = 'Nobu', kind = 'recruit', job = 13, level = 68, party = 2 },
            { name = 'extra', show = 'Extra', kind = 'bot', job = 11, level = 70, party = nil, body = c.out[6] },
            { name = 'hana', show = 'Hana', kind = 'mate', job = 3, level = 61, party = nil },
            { name = 'rook', show = 'Rook', kind = 'recruit', job = 1, level = 75, party = nil, body = T.entity({ id = 21000098, name = 'Rook', job = 'WAR', zone = 9 }) },
            { name = 'theirs', show = 'Theirs', kind = 'bot', job = 1, level = 75, party = nil, theirs = true },
        }
    end,
    fillState = function()
        return 'h'
    end,
}
run(player, 'ui')
check(T.said(player, '^squadpanel:alav|Hana|WHM|61|0|mate$') ~= nil and T.said(player, '^squadpanel:alav|Rook|WAR|75|2|recruit$') ~= nil,
    'alav: one not lined up, with its job, level, at home (0) or out in another area (2), and its kind')
check(T.said(player, '^squadpanel:alav|Extra') == nil and T.said(player, '^squadpanel:alav|Paku') == nil and T.said(player, '^squadpanel:alav|Theirs') == nil,
    'not who is out in the alliance (alm place 0), not who is lined up, not another player\'s')
check(T.said(player, '^squadpanel:alm|2|3|Nobu|NIN|68|%-|0|') ~= nil and T.said(player, '^squadpanel:alav|Nobu') == nil,
    'alm: a member lined up at home (state 0) has the job and level its roster entry knows: ' .. tostring(T.said(player, '^squadpanel:alm|2|3|')))
check(T.said(player, '^squadpanel:alfill|h$') ~= nil and player.lines[#player.lines] == 'squadpanel:alend|7', 'alfill before alend: ' .. player.lines[#player.lines])
xi.alliance.form = nil
table.remove(c.plan.lineup[2], 3)
run(player, 'new uiplan copy')
run(player, 'ui plans')
check(T.said(player, '^squadpanel:alp|uiplan|0|1|2|3|1765600000|0|1$') ~= nil and T.said(player, '^squadpanel:alp|general|0|.*|1|0$') ~= nil and
    player.lines[1]:find('^squadpanel:alp|general|') ~= nil and T.said(player, '^squadpanel:alpend|') ~= nil,
    'alp: a plan with the slots of each party, General first, which one is in use: ' .. table.concat(player.lines, ' / '))

-- !squad panel's answer: one line with the summary
player.lines = {}
plans.panel(player)
check(#player.lines == 1 and player.lines[1]:find('^squadpanel:alsum|1|uiplan|0|pt1|pt2|pt3|7|c|0|f|6|4|%d+|%-$') ~= nil, 'alsum: the summary in the panel answer: ' .. tostring(player.lines[1]))
-- (2026-12-16) a player with plans always has one in use: the panel answer is a first use, General is made
local stranger = T.entity({ id = 77, name = 'Stranger', job = 'WAR' })
plans.panel(stranger)
check(#stranger.lines == 1 and stranger.lines[1]:find('^squadpanel:alsum|0|general|0|pt1|pt2|pt3|7|c|1|o|0|0|%d+|%-$') ~= nil and A.plan(stranger).name == 'general',
    'a player with plans who never used one: General at the first panel answer: ' .. tostring(stranger.lines[1]))
-- a Classic player (plans need New squadmates): no line, no record, and every plan word answers one line
local classic = T.entity({ id = 76, name = 'Classic', job = 'WAR' })
T.plansOn = false
local onDisk = T.disk[plans.PATH]
plans.panel(classic)
check(#classic.lines == 0 and A.records[76] == nil, 'a Classic player gets no alsum line and no record')
for _, line in ipairs({ 'ui', 'ui plans', 'export tiamat ui', 'check ui', '' }) do
    run(classic, line)
    check(#classic.lines == 1 and classic.lines[1] == 'Plans need New squadmates.' and A.records[76] == nil, string.format('Classic: "%s" is one plain line', line))
end

check(T.disk[plans.PATH] == onDisk, 'and nothing was written')
T.plansOn = nil
-- the plan answer of a player with plans and nothing set up: General, the squad mates that can be lined up
run(stranger, 'ui')
check(stranger.lines[1]:find('^squadpanel:al|0|general|0|pt1|pt2|pt3|7|c|1|o|0|0|%d+|%-$') ~= nil and stranger.lines[#stranger.lines] == 'squadpanel:alend|0',
    string.format('ui: the answer of General, nothing formed: %s ... %s', tostring(stranger.lines[1]), tostring(stranger.lines[#stranger.lines])))
check(T.said(stranger, '^squadpanel:alx|Oriel,Zed$') ~= nil, 'ui: the squad mates that can be lined up are still listed')
for _, key in ipairs({ 'alm', 'alo', 'ald', 'alr', 'all', 'alk' }) do
    check(T.said(stranger, string.format('^squadpanel:%s|', key)) == nil, string.format('ui: no %s line without members', key))
end

run(stranger, 'export tiamat ui')
check(T.said(stranger, '^squadpanel:alcode|0|0|There is no plan called tiamat') ~= nil, 'export <name> ui: read from the store')
-- a player who has a record is answered from it, as before
run(player, 'ui')
check(player.lines[1]:find('^squadpanel:al|1|uiplan|0|pt1|pt2|pt3|7|c|0|f|6|4|%d+|%-$') ~= nil and A.records[4] == c, 'ui: a player with a record gets its plan and alliance')

-- a call from the menu goes through the call handler
local got = {}
xi.alliance.calls = { line = function(who, text, flag) got = { who, text, flag } return text ~= 'pt2 dance' end }
player.target = T.entity({ id = 17000002, name = 'Fafnir', mob = true })
run(player, 'call pt2 attack <t>')
check(got[1] == player and got[2] == 'pt2 attack fafnir' and got[3] == true, 'call: the words go to xi.alliance.calls.line, <t> as the target\'s name')
run(player, 'call pt2 dance')
check(T.said(player, 'That is not a call: pt2 dance') ~= nil, 'call: a line the handler does not take is said')
xi.alliance.calls = nil
run(player, 'call pt2 stop')
check(T.said(player, 'Calls are not available') ~= nil, 'call: without alliance_calls.lua it says so')

-- ================================================================ the raid bar's lines (cap word alliance2)
do
    player, c = crew()
    plan = setUp(player)
    c.formed = true
    xi.effect = { SLEEP_I = 2, SLEEP_II = 19, LULLABY = 193 }
    xi.element = { FIRE = 1, THUNDER = 6 }
    xi.v2 = { requests = { mob = function(_, id) return { getName = function() return id == 900 and 'Fafnir' or 'Wyvern_Add' end } end } }
    local oriel, koten, mira, paku, wabu = c.out[1], c.out[2], c.out[3], c.out[4], c.out[5]
    for _, e in ipairs(c.out) do
        function e:isDead() return self.dead == true end
        function e:getLocalVar(name) return (self.vars or {})[name] or 0 end
        function e:isEngaged() return self.fights ~= nil end
        function e:getTarget() return self.fights end
        function e:getNotorietyList() return self.hated or {} end
    end

    -- two monsters fight the alliance: the boss (Oriel fights it) and an add that is awake; a third is asleep
    local function mob(id, asleep)
        return { getID = function() return id end, isAlive = function() return true end, getObjType = function() return xi.objType.MOB end,
            hasStatusEffect = function(_, effect) return asleep and effect == 2 end }
    end

    local boss, add, slept = mob(900), mob(901), mob(902, true)
    oriel.fights, oriel.hated, mira.hated = boss, { boss, add }, { add, slept }
    koten.dead, koten.hpp = true, 0
    mira.mpp = 35
    plan.roles.healers = { 'mira' }
    plan.roles.sleepers = nil
    -- the role lists as alliance.lua gives them: named (tanks), and read from jobs and spells (sleepers: nobody named them)
    local inferred = { sleepers = { paku, wabu }, healers = { mira } }
    local role = A.role
    A.role = function(who, name) return inferred[name] and name ~= 'healers' and inferred[name] or role(who, name) end
    A.roleNames = function(who, name) local r = A.record(who); return r and r.plan.roles[name] or {} end
    A.mainTank = function() return oriel end
    A.kill = function() return { 900, 901 } end
    A.callsOf = function(member) return c.calls[member:getID()] or {} end
    A.POSITION = { to = true, away = true }
    c.calls[koten.id] = { hold = { melee = true } }
    c.calls[mira.id] = { hold = { melee = true } }
    c.calls[paku.id] = { to = 'ledge', support = 1 }
    paku.vars = { ALLY_SLEEP = 1 }
    wabu.vars = { ALLY_SLEEP = 0 }
    paku.sleepRow, wabu.sleepRow = true, nil -- (2026-12-16: alpt counts the sleepers whose rules hold a sleep row)
    wabu.tactics = { air = true }
    xi.bots = { state = function(id) return (id == wabu.id and { mode = 'stay' }) or (id == oriel.id and { order = 901 }) or {} end }
    player.pos = { x = 0, y = 0, z = 0 }
    function player:getPos() return self.pos end
    A.marks = {
        readyLines = function(_, members)
            return { { party = 1, line = 'pt1: ready', level = 'g' }, { party = 2, line = 'pt2: Koten dead', level = 'r' },
                     { party = 3, line = 'pt3: no Reraise: all', level = 'a' } }
        end,
        list = function() return { { name = 'ledge', x = 30, y = 0, z = 40 }, { name = 'wall', x = 0.2, y = 0, z = 0.1 } } end,
        direction = function() return 'NE' end,
    }
    run(player, 'ui')
    for _, line in ipairs(player.lines) do
        check(#line <= 150, 'a raid bar line fits a chat line: ' .. line:sub(1, 30))
    end

    check(player.lines[#player.lines] == 'squadpanel:alend|5', 'alend still closes the answer')
    check(T.said(player, '^squadpanel:alst|Oriel|1|2|1|Fafnir > Wyvern Add$') ~= nil,
        'alst: the acting main tank, tanks alive and out, one awake add nobody fights, the kill order: ' .. tostring(T.said(player, '^squadpanel:alst')))
    check(T.said(player, '^squadpanel:alrl|tanks|n|Koten,Oriel$') ~= nil, 'alrl: the tanks the player named')
    check(T.said(player, '^squadpanel:alrl|sleepers|j|Paku,Wabu$') ~= nil, 'alrl: the sleepers read from jobs and spells, "by job"')
    check(T.said(player, '^squadpanel:alrl|healers|n|Mira$') ~= nil, 'alrl: the healers')
    check(T.said(player, '^squadpanel:alrl|stunners|n|Wabu,Paku$') ~= nil, 'alrl: the stunners in turn order')
    -- (2026-12-14, review 2-B finding 6) a long role list goes in parts, never cut inside a name
    local longNames = {}
    for i = 1, 9 do
        longNames[i] = { getName = function() return string.format('Korrigan%04d', i) end, getID = function() return 5000 + i end }
    end

    local before = A.role
    A.role = function(who, name) return name == 'sleepers' and longNames or before(who, name) end
    run(player, 'ui')
    local parts, whole = 0, {}
    for _, line in ipairs(player.lines) do
        local mark, list = line:match('^squadpanel:alrl|sleepers|(j%+?)|(.*)$')
        if mark ~= nil then
            parts = parts + 1
            check((parts == 1) == (mark == 'j') and #line <= 140, 'alrl part ' .. parts .. ': ' .. line)
            whole[#whole + 1] = list
        end
    end

    check(parts == 2 and table.concat(whole, ',') == 'Korrigan0001,Korrigan0002,Korrigan0003,Korrigan0004,Korrigan0005,Korrigan0006,Korrigan0007,Korrigan0008,Korrigan0009',
        'nine long names: two alrl lines that join to the whole list: ' .. table.concat(whole, ' / '))
    A.role = before
    run(player, 'ui')
    check(T.said(player, '^squadpanel:alpt|1|1|0|0|%-|0|0|0|0|0|g|pt1: ready$') ~= nil, 'alpt: party 1 ready, nothing held: ' .. tostring(T.said(player, '^squadpanel:alpt|1')))
    check(T.said(player, '^squadpanel:alpt|2|2|1|0|0|2|0|0|0|0|r|pt2: Koten dead$') ~= nil, 'alpt: party 2: one down, a healer out (0, no live MP), both holding melee: ' .. tostring(T.said(player, '^squadpanel:alpt|2')))
    check(T.said(player, '^squadpanel:alpt|3|2|0|0|%-|0|0|2|1|2|a|pt3: no Reraise: all$') ~= nil, 'alpt: party 3: two sleepers, one with a sleep row, both placed: ' .. tostring(T.said(player, '^squadpanel:alpt|3')))
    check(T.said(player, '^squadpanel:alin|kill off|primary target: Fafnir, then Wyvern Add|all|kill$') ~= nil, 'alin: the kill order, ended by kill off')
    -- (2026-12-14, cap word alliance4) alas: each party's Assist and where it is; no line without A.partyAssist (an older server)
    check(T.said(player, '^squadpanel:alas|') == nil, 'no alas line without the Assist switch')
    A.partyAssist = function(_, party) return ({ 1, 0, 'm' })[party] end
    run(player, 'ui')
    check(T.said(player, '^squadpanel:alas|1|1|%-$') ~= nil, 'alas: pt1 assists and follows: ' .. tostring(T.said(player, '^squadpanel:alas|1')))
    check(T.said(player, '^squadpanel:alas|2|0|') ~= nil and T.said(player, '^squadpanel:alas|3|m|') ~= nil, 'alas: pt2 waits for orders, pt3 mixed')
    A.partyAssist = nil
    -- (2026-12-16) In force lists what differs from the plan's Defaults: the standing calls themselves (made by the Defaults
    -- or by a tactic) are no chips; each order given by hand is one, with its chat line, removed by who and kind
    check(T.said(player, '^squadpanel:alin|.*hold melee') == nil and T.said(player, '^squadpanel:alin|.*support') == nil and
        T.said(player, '^squadpanel:alin|.*stay') == nil, 'alin: no chip for a standing call nobody gave by hand')
    c.orders = { ['pt2|hold'] = { who = 'pt2', kind = 'hold', line = 'pt2 hold melee', ids = { [koten.id] = true, [mira.id] = true }, back = {} },
        ['paku|place'] = { who = 'paku', kind = 'place', line = 'paku to ledge', ids = { [paku.id] = true }, back = {} },
        ['gone|rest'] = { who = 'gone', kind = 'rest', line = 'gone rest off', ids = { [12345] = true }, back = {} } }
    run(player, 'ui')
    check(T.said(player, '^squadpanel:alin|%-|pt2 hold melee|pt2|hold$') ~= nil and T.said(player, '^squadpanel:alin|%-|paku to ledge|paku|place$') ~= nil,
        'alin: an order by hand, with its chat line, who and kind')
    check(T.said(player, '^squadpanel:alin|%-|gone rest off') == nil, 'alin: not for a member that is not out')
    c.orders = nil
    check(T.said(player, '^squadpanel:alin|wabu tactic air off|tactic air|wabu|tactic$') ~= nil, 'alin: a tactic')
    check(T.said(player, '^squadpanel:alin|%-|attack Wyvern Add|pt1|attack$') ~= nil, '(2026-12-14) alin: an attack order from party chat (2026-12-17: its x ends it, with no stop)')
    check(T.said(player, '^squadpanel:alkd|ledge:50:NE,wall:0:here$') ~= nil, 'alkd: the marks here with yalms and direction')
    -- (2026-12-14) the careful setting is gone: no alcf line, also with a careful table left in the plan in use
    check(T.said(player, '^squadpanel:alcf|') == nil, 'no alcf line')
    plan.careful = { paku = 80, wabu = 40 }
    run(player, 'ui')
    check(T.said(player, '^squadpanel:alcf') == nil and T.said(player, '^squadpanel:alend|') ~= nil, 'an old careful table: still no alcf line, the answer ends')
    plan.careful = nil
    -- an order for everyone: who "all"
    c.orders = { ['all|hold'] = { who = 'all', kind = 'hold', line = 'hold', ids = { [oriel.id] = true }, back = {} } }
    run(player, 'ui')
    check(T.said(player, '^squadpanel:alin|%-|hold|all|hold$') ~= nil, 'an order by hand for everyone: who all')
    c.orders = nil
    -- no more than plans.CHIPS chips
    A.kill = function() return {} end
    for i, e in ipairs(c.out) do c.calls[e.id] = { away = i } end
    for _, e in ipairs(c.out) do e.tactics = { a = true, b = true, cc = true, d = true, e = true, f = true, g = true, h = true, i = true, j = true, k = true } end
    run(player, 'ui')
    local chips = 0
    for _, line in ipairs(player.lines) do chips = chips + (line:find('^squadpanel:alin|') and 1 or 0) end
    check(chips == plans.CHIPS, 'at most ' .. plans.CHIPS .. ' chips: ' .. chips)

    -- a player with no members: no raid bar line (2026-12-16: a player with plans gets General at the first look)
    local nobody = T.entity({ id = 78, name = 'Nobody', job = 'WAR' })
    run(nobody, 'ui')
    check(A.records[78] ~= nil and A.plan(nobody).name == 'general', 'the raid bar\'s questions are a first use: General')
    run(nobody, 'check ui')
    check(T.said(nobody, '^squadpanel:alckend|') ~= nil, '(2026-12-14) the Setup view\'s Check answers')
    for _, key in ipairs({ 'alst', 'alpt', 'alrl', 'alin', 'alkd' }) do
        check(T.said(nobody, string.format('^squadpanel:%s|', key)) == nil, 'no ' .. key .. ' line without members')
    end

    -- a player with no record and members out (bots in the party): the state is read, still no record
    local loner = T.entity({ id = 79, name = 'Loner', job = 'WAR' })
    local bot = T.entity({ id = 21000300, name = 'Botty', job = 'WHM', sub = 'BLM', pt = 1, owner = 79 })
    function bot:isDead() return false end
    function bot:getLocalVar() return 0 end
    local all = A.all
    A.all = function(who) if who == loner then return { bot } end return all(who) end
    A.role = role
    A.callsOf = function() return {} end
    A.mainTank = function() return nil end
    run(loner, 'ui')
    check(A.plan(loner).name == 'general', 'members out: the state is read (and General is in use)')
    check(T.said(loner, '^squadpanel:alst|%-|0|0|0|%-$') ~= nil and T.said(loner, '^squadpanel:alpt|1|1|0|0|') ~= nil, 'and the bar gets its lines: ' .. tostring(T.said(loner, '^squadpanel:alst')))
    A.all = all
    -- a state that cannot be read is left out, and the answer still ends
    A.mainTank = function() error('broken') end
    local pr = print; print = function() end
    run(player, 'ui')
    print = pr
    check(player.lines[#player.lines] == 'squadpanel:alend|5', 'a failing state read never breaks the answer')
    A.marks, A.mainTank, A.kill, A.callsOf, A.roleNames, A.POSITION, xi.bots = nil, nil, nil, nil, nil, nil, nil
end
-- the plan check for the Setup view: the same lines, as menu lines
do
    local p2 = crew()
    run(p2, '')
    local planLines, tags = plans.check(p2)
    run(p2, 'check ui')
    check(#p2.lines == #planLines + 1 and p2.lines[#p2.lines] == string.format('squadpanel:alckend|%d', #planLines), 'check ui: one alck line per finding, then alckend: ' .. tostring(p2.lines[#p2.lines]))
    check(#planLines == 0 or p2.lines[1] == string.format('squadpanel:alck|%s|%s|%s', planLines[1]:sub(1, 110), tags[1].part, tags[1].who),
        '(2026-12-16) with the words of the check, its part and who: ' .. tostring(p2.lines[1]))
    run(p2, 'check')
    check(T.said(p2, '^squadpanel:') == nil, 'the typed check is said in the chat log, as before')
end

-- ================================================================ the walk across the alliance
player, c = crew()
local visitor = T.entity({ id = 21000200, name = 'Visitor', job = 'WAR', sub = 'NIN', pt = 2, owner = 99 })
player.party = { player, c.out[1] }
player.alliance = { player, c.out[1], c.out[2], c.out[3], visitor, c.out[4] }
local walk, partyOf = plans.walk(player)
check(#walk == 2 and partyOf[c.out[1].id] == 1, 'without an alliance the walk is the party, as before')
c.formed = true
walk, partyOf = plans.walk(player)
check(#walk == 5 and partyOf[c.out[2].id] == 2 and partyOf[c.out[4].id] == 3 and partyOf[visitor.id] == nil, 'in an alliance: also the members the player controls in the other parties')
A.formed = nil
check(#plans.walk(player) == 2, 'if the alliance cannot be asked, the walk is the party')

-- ================================================================ the hooks in the shared files
local function readAll(path)
    local f = assert(io.open(root .. path, 'rb'))
    local text = f:read('*a')
    f:close()
    return text
end

local squadSrc = readAll('/modules/custom/lua/squad.lua')
check(squadSrc:find("if action == 'plan' or action == 'plans' then", 1, true) ~= nil and squadSrc:find('xi.alliance.plans.command(player, { arg1', 1, true) ~= nil,
    'squad.lua: !squad plan goes to xi.alliance.plans.command')
-- (v0.4.27) on a cap4 line of their own (cap3 is full)
check(squadSrc:find("if xi.alliance.plans.command ~= nil then\n                allianceWords[#allianceWords + 1] = 'alliance1'", 1, true) ~= nil,
    'squad.lua: the panel answer names alliance1 only when plans are loaded')
check(squadSrc:find("if xi.alliance.plans.panelState ~= nil then\n                allianceWords[#allianceWords + 1] = 'alliance2'", 1, true) ~= nil,
    'squad.lua: the panel answer names alliance2 when the raid bar\'s lines are there')
check(squadSrc:find("say(player, string.format('squadpanel:cap4|%s', table.concat(allianceWords, ',')))", 1, true) ~= nil,
    'squad.lua: they go on the cap4 line')
check(squadSrc:find('pcall(xi.alliance.plans.panel, player)', 1, true) ~= nil, 'squad.lua: the panel answer carries the alliance summary')
local memberSrc = readAll('/modules/custom/lua/gambits_member.lua')
check(memberSrc:find('xi.squad.partyWalk = function', 1, true) ~= nil and memberSrc:find('record.party = partyOf[m:getID()] or 1', 1, true) ~= nil,
    'gambits_member.lua: the member list walks the alliance and knows each bot\'s party')
local gsqSrc = readAll('/modules/custom/lua/gambits_squad.lua')
check(select(2, gsqSrc:gsub('kind, presence, stays, party[,)]', '')) == 2, 'gambits_squad.lua: the mates answer carries the party as field 21')
check(gsqSrc:find("builtin, live.fromPlan and 'p' or '-')", 1, true) ~= nil, 'gambits_squad.lua: fields 22-23, the built-in set running and the plan\'s choice')
local botsSrc = readAll('/modules/custom/lua/bots.lua')
check(botsSrc:find("squadpanel:botpt|%s|%d", 1, true) ~= nil, 'bots.lua: the Bots tab answer names the party of a bot in party 2 or 3')

-- ================================================================ (fix 5, review 3-B finding 3) every chip's ending line is a call
do
    local roles = { 'tanks', 'healers', 'melee', 'mages', 'ranged' }
    local list, byName = {}, {}
    local syll = { 'ka', 'lo', 'mi', 'ru', 'te', 'sha', 'bel', 'nor', 'qui', 'zan' }
    math.randomseed(5)
    for i = 1, 18 do
        local name = ''
        repeat
            name = name .. syll[math.random(1, #syll)]
        until #name >= (i % 3 == 0 and 13 or 5)
        name = (name:sub(1, 1):upper() .. name:sub(2, 15)) .. string.char(64 + i)
        name = name:sub(1, 15)
        local entity = { id = 9000 + i, role = roles[(i % #roles) + 1] }
        function entity:getID()
            return self.id
        end

        local info = { entity = entity, party = math.floor((i - 1) / 6) + 1, name = name }
        list[#list + 1] = info
        byName[name:lower()] = info
    end

    local savedHas = xi.alliance.hasRole
    xi.alliance.hasRole = function(entity, role)
        return entity.role == role
    end

    -- the who-words read back as party chat reads them: ptN, ptN <role>, a name, joined by "and"
    local function resolve(who)
        local out = {}
        if who == '' then
            for _, info in ipairs(list) do
                out[info.entity:getID()] = true
            end

            return out
        end

        for part in (who .. ' and '):gmatch('(.-) and ') do
            local n, role = part:match('^pt(%d) ?(%a*)$')
            for _, info in ipairs(list) do
                if
                    (n ~= nil and info.party == tonumber(n) and (role == '' or info.entity.role == role)) or
                    (n == nil and info.name:lower() == part:lower())
                then
                    out[info.entity:getID()] = true
                end
            end
        end

        return out
    end

    local function same(a, b)
        for k in pairs(a) do
            if not b[k] then
                return false
            end
        end

        for k in pairs(b) do
            if not a[k] then
                return false
            end
        end

        return true
    end

    local bad, total, split = 0, 0, 0
    local enders = { 'hold off', 'hold melee off', 'sleep adds off', 'tactic airborne off', 'follow', 'keep asleep off' }
    for round = 1, 600 do
        local ids = {}
        local size = math.random(1, 18)
        for _ = 1, size do
            ids[list[math.random(1, 18)].entity:getID()] = true
        end

        local group = { ids = ids, ends = enders[round % #enders + 1], text = 'hold', everyone = false }
        local chips = plans.chipsFor(group, list)
        local union = {}
        split = split + (#chips > 1 and 1 or 0)
        for _, chip in ipairs(chips) do
            total = total + 1
            local ending = (chip.who ~= '' and (chip.who .. ' ') or '') .. group.ends
            local count = 0
            for _ in ending:gmatch('%S+') do
                count = count + 1
            end

            local back = resolve(chip.who)
            local line = plans.chipLine(chip.who, group.ends, group.text, 1)
            if count > 12 or #line > plans.LINE or not same(back, chip.ids) then
                bad = bad + 1
                if bad <= 3 then
                    print('bad chip: ' .. line)
                end
            end

            for k in pairs(back) do
                union[k] = true
            end
        end

        if not same(union, ids) then
            bad = bad + 1
        end
    end

    check(bad == 0 and split > 0, string.format('(fix 5) %d chips of 600 random member sets (%d split): every ending line is at most 12 words, within the line, and names exactly its members (%d bad)', total, split, bad))
    -- the review's case: six held one by one across parties and roles
    local six = {}
    for _, i in ipairs({ 1, 4, 8, 11, 15, 18 }) do
        six[list[i].entity:getID()] = true
    end

    local chips = plans.chipsFor({ ids = six, ends = 'hold off', text = 'hold', everyone = false }, list)
    check(#chips >= 2, '(fix 5) six named members held one by one: more than one chip, each short enough: ' .. #chips)
    xi.alliance.hasRole = savedHas

    -- (fix 5, finding 4) names in parts: every part within the cut, every name whole and once
    local sink = { got = {} }
    function sink:printToPlayer(text)
        self.got[#self.got + 1] = text
    end

    local long = {}
    for i = 1, 12 do
        long[i] = string.rep(string.char(64 + i), i % 2 == 0 and 15 or 13)
    end

    plans.sayNames(sink, 'alrl|sleepers|j', long)
    local back, within = {}, true
    for _, line in ipairs(sink.got) do
        within = within and #line <= plans.LINE
        for name in line:match('^squadpanel:alrl|sleepers|j|(.*)$'):gmatch('[^,]+') do
            back[#back + 1] = name
        end
    end

    check(within and #sink.got > 1 and table.concat(back, ',') == table.concat(long, ','), '(fix 5) twelve long names: parts within the cut, no name cut: ' .. #sink.got .. ' parts')
end

-- (2026-12-15, review P3) marks keep their names through an export and an import: every name the game gives a mark itself
-- (Hold here: a ... z, a2 ... z2, a3 ... z3, alliance_marks.lua M.nextName; "a" is a small word party chat skips), the
-- reserved marks, and names a player may type (!squad mark <name>, which the naming rules let through)
do
    local okWords, words = pcall(dofile, root .. '/modules/custom/v2/words.lua')
    local small = {}
    for _, word in ipairs(okWords and type(words) == 'table' and words.SMALL or { 'a', 'i', 'u' }) do
        small[word] = true
    end

    check(small.a == true, 'the small words party chat skips include "a" (custom/v2/words.lua)')
    local realProblem = A.nameProblem
    A.nameProblem = function(controller, name, kind)
        if small[name] then
            return string.format('%s is a small word party chat skips', name)
        end

        return realProblem(controller, name, kind)
    end

    local p4, c4 = crew()
    local marks = { camp = { x = 1, y = 0, z = 1 }, recovery = { x = 2, y = 0, z = 2 } }
    local names = {}
    for round = 1, 3 do
        for code = string.byte('a'), string.byte('z') do
            local name = round > 1 and string.format('%s%d', string.char(code), round) or string.char(code)
            names[#names + 1] = name
        end
    end

    -- (40 marks in an area at most: the game names of one area, the others in a second area)
    local zoneA, zoneB, zoneC = { marks = {}, routes = {}, layouts = {} }, { marks = {}, routes = {}, layouts = {} }, { marks = {}, routes = {}, layouts = {} }
    for i, name in ipairs(names) do
        local zone = i <= 38 and zoneA or zoneB
        zone.marks[name] = { x = i, y = 0, z = -i, game = true }
    end

    zoneA.marks.camp, zoneA.marks.recovery = marks.camp, marks.recovery
    for _, typed in ipairs({ 'pillar', 'wall2', 'north', 'x9', 'stairs' }) do
        zoneC.marks[typed] = { x = 5, y = 0, z = 5 }
    end

    zoneA.routes.loop = { 'a', 'b', 'camp' }
    zoneA.layouts.air = { [1] = 'a', [2] = 'z' }
    plans.ensure(p4)
    local plan = A.plan(p4)
    plan.zones[7], plan.zones[8], plan.zones[9] = zoneA, zoneB, zoneC
    A.touch(p4)
    T.disk[plans.SHARE_DIR .. '/roundtrip.plan.txt'] = plans.fileText(plans.toShare(plans.working(p4)))
    p4.lines = {}
    plans.command(p4, { 'import', 'roundtrip', 'as', 'roundtrip' })
    local back = plans.saved(plans.readStore(), p4:getID(), 'roundtrip')
    local lost = {}
    for zoneId, zone in pairs({ [7] = zoneA, [8] = zoneB, [9] = zoneC }) do
        for name in pairs(zone.marks) do
            if back == nil or back.plan.zones[zoneId] == nil or back.plan.zones[zoneId].marks[name] == nil then
                lost[#lost + 1] = name
            end
        end
    end

    check(back ~= nil and #lost == 0, string.format('every mark name the game gives, the reserved ones and typed names come back from a share file (lost: %s; %s)',
        table.concat(lost, ' '), table.concat(p4.lines, ' / ')))
    check(back ~= nil and back.plan.zones[7].routes.loop ~= nil and back.plan.zones[7].layouts.air[1] == 'a', 'and the route and layout that name mark A')
    local share = plans.toShare(plans.working(p4))
    local code = assert(plans.encode(share))
    p4.lines = {}
    run(p4, 'code begin')
    for i = 1, math.ceil(#code / 80) do
        run(p4, string.format('code part %d %s', i, code:sub((i - 1) * 80 + 1, i * 80)))
    end

    run(p4, 'code end roundcode')
    back = plans.saved(plans.readStore(), p4:getID(), 'roundcode')
    check(back ~= nil and back.plan.zones[7].marks.a ~= nil and back.plan.zones[8].marks.z3 ~= nil and back.plan.zones[9].marks.pillar ~= nil,
        'the same through a share code from the menu: ' .. table.concat(p4.lines, ' / '))
    local refused = plans.fileText({ name = 'small', zones = { [7] = { marks = { the = { x = 1, y = 0, z = 1 } } } } })
    T.disk[plans.SHARE_DIR .. '/small.plan.txt'] = refused
    run(p4, 'import small')
    local smallBack = plans.saved(plans.readStore(), p4:getID(), 'small')
    check(small.the == true and smallBack ~= nil and (smallBack.plan.zones[7] == nil or smallBack.plan.zones[7].marks.the == nil),
        'a small word that is no name the game gives is still left out')
    A.nameProblem = realProblem
    c4.plan = nil
end

-- without alliance.lua the file does nothing
xi.alliance = nil

local loaded = assert(loadfile(root .. '/modules/custom/lua/alliance_plans.lua'))
local okLoad = pcall(loaded)
check(okLoad and xi.alliance == nil, 'without alliance.lua, alliance_plans.lua loads and sets nothing')

T.done()
