-- What the player is told and what the member says when it is asked to come (2026-12-20, the owner's live test: a bot
-- added from the plans menu travelled two minutes without a word): call_timer.lua T.tellOnWay, T.sayOnWay, T.sayDue and
-- the batch of a form, and the ways in bots.lua that use them (a party invite, a join by tell, the Friends tab's Invite
-- through a log in, !bots come, a fallen bot player called). Exactly one line for the player and one party line from the
-- member per call, none twice. A fixed clock, stand-ins for the game; no server, no database.
--   luajit test_call_onway_lines.lua <server root>
local SERVER = assert(arg[1], 'usage: test_call_onway_lines.lua <server root>')
package.path = string.format('%s/?.lua;%s', SERVER, package.path)
local passed, failed = 0, 0
local realPrint = print
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint(string.format('FAIL: %s', label))
    end
end

print = function() end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from, 1, true), name .. ': start not found')
    local _, b = text:find(to, a, true)
    assert(b, name .. ': end not found')
    return text:sub(a, b)
end

local clock = 1000000
os.time = function()
    return clock
end

-- ---------------------------------------------------------------- the world
local cfg = { min = 5 }
package.preload['modules/custom/lua/squad_config'] = function() return { call_cooldown_min = cfg.min } end

local people, offline = {}, {}
local CITY, FIELD = 230, 100
local lines = {}  -- what the player read
local chats = {}  -- party lines: { id, kind, text }
local tells = {}  -- tells from members: { id, to, text }

local function character(id, name, zone)
    local e = { id = id, name = name, zone = zone, vars = {}, engaged = false, hp = 1000, party = nil }
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getObjType() return 1 end
    function e:getZoneID() return self.zone end
    function e:getZone()
        local town = self.zone == CITY
        return { getTypeMask = function() return town and 1 or 0 end }
    end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    function e:isEngaged() return self.engaged end
    function e:hasEnmity() return false end
    function e:getHP() return self.hp end
    function e:isDead() return self.hp == 0 end
    function e:isAlive() return self.hp > 0 end
    function e:getParty() return self.party and self.party.members or { self } end
    function e:getPartyWithTrusts() return self:getParty() end
    function e:getPartySize() return #self:getParty() end
    function e:getPartyLeader() return self.party and self.party.leader or nil end
    function e:getAlliance()
        if self.party == nil then
            return { self }
        end
        local out = {}
        for _, p in ipairs(self.party.alliance or { self.party }) do
            for _, m in ipairs(p.members) do
                out[#out + 1] = m
            end
        end
        return out
    end
    function e:getPos() return { x = 0, y = 0, z = 0, rot = 0 } end
    function e:printToPlayer(text) lines[#lines + 1] = text end
    function e:timer() end
    people[id] = e
    return e
end

local function party(leader, ...)
    local p = { leader = leader, members = { leader, ... } }
    for _, m in ipairs(p.members) do
        m.party = p
    end
    return p
end

local function alone(...)
    for _, m in ipairs({ ... }) do
        m.party = nil
    end
end

function GetPlayerByID(id) return people[id] end
function GetPlayerByName(name)
    for _, e in pairs(people) do
        if e.name == name then
            return e
        end
    end
    return nil
end
function BotIsBot(id) return id >= 16000000 end
function GetCharVar(id, k) return (offline[id] or {})[k] or 0 end
function SetCharVar(id, k, v)
    offline[id] = offline[id] or {}
    offline[id][k] = v
end
function BotChat(id, kind, text)
    chats[#chats + 1] = { id = id, kind = kind, text = text }
    return true
end
function BotTell(id, to, text) tells[#tells + 1] = { id = id, to = to, text = text } end

xi = {
    objType = { PC = 1 },
    msg = { channel = { SYSTEM_3 = 29 } },
    zoneType = { CITY = 1 },
    bots = {},
}

local T = require('modules/custom/lua/call_timer')
local BACK = T.BOT_BACK
local function reset()
    lines, chats, tells = {}, {}, {}
    T.forgetTold()
end

local function chatsOf(id)
    local n = 0
    for _, c in ipairs(chats) do
        n = c.id == id and n + 1 or n
    end
    return n
end

local you = character(21, 'You', FIELD)
local hollow = character(16000030, 'Hollow', FIELD + 5)
local mira = character(16000031, 'Mira', FIELD + 6)
local koten = character(16000032, 'Koten', FIELD + 7)
local dax = character(16000033, 'Dax', FIELD + 8)

-- ---------------------------------------------------------------- 1. one call: one line, one party line
party(you, hollow)
T.arrive(you, hollow.id, hollow.zone)
check(T.tellOnWay(you, hollow.id, 'Hollow', { prefix = '[Bots] ' }) == true and #lines == 1 and
    lines[1] == '[Bots] Hollow is on the way: about 5 min.', 'a call in the field: the player is told once: ' .. tostring(lines[1]))
check(#chats == 1 and chats[1].id == hollow.id and chats[1].kind == T.CHAT_PARTY and chats[1].text == 'On my way, about 5 minutes.',
    '... and the member says it in its party: ' .. tostring(chats[1] and chats[1].text))
clock = clock + 2
T.tellOnWay(you, hollow.id, 'Hollow', { prefix = '[Bots] ', verb = 'joins your party and is on the way' })
check(#lines == 1 and #chats == 1, 'a second path of the same call (the join after the log in): no second line, no second party line')
check(T.saysOnWay(hollow.id) == true, '... and its own answer is left out (it just said it is on its way)')
T.tellOnWay(you, hollow.id, 'Hollow', { prefix = '[Bots] ', again = true })
check(#lines == 2 and lines[2] == '[Bots] Hollow is on the way: about 5 min.' and #chats == 1,
    'the player calls it again (again): told again, the member does not repeat itself')
clock = clock + T.TOLD_S
T.tellOnWay(you, hollow.id, 'Hollow', { prefix = '[Bots] ' })
check(#lines == 3 and lines[3] == string.format('[Bots] Hollow is on the way: %s.', T.about(hollow.vars[BACK] - clock)) and #chats == 1 and T.saysOnWay(hollow.id) == false,
    'a later call of the same trip: told how long is left, still one party line per trip')
check(T.tellOnWay(you, koten.id, 'Koten', {}) == false and #lines == 3, 'no trip (it comes now): nothing said here')
T.tellOnWay(you, koten.id, 'Koten', { plain = true })
check(lines[4] == 'Koten is on the way.' and chatsOf(koten.id) == 0, 'plain: "<name> is on the way." with no time, and no party line')

-- ---------------------------------------------------------------- 2. called while offline or before it joins
reset()
alone(you, hollow)
hollow.vars = {}
people[mira.id] = nil -- (offline)
T.arrive(you, mira.id, FIELD + 6)
T.tellOnWay(you, mira.id, 'Mira', { prefix = '[Alliance] ' })
check(#lines == 1 and lines[1] == '[Alliance] Mira is on the way: about 5 min.' and #chats == 0,
    'offline: the player is told at once, the party line waits')
people[mira.id] = mira
mira.vars[BACK] = GetCharVar(mira.id, BACK)
T.sayDue(mira)
check(#chats == 0, 'logged in, not in your party yet: still waiting')
party(you, mira)
clock = clock + 3
T.sayDue(mira)
T.sayDue(mira)
check(#chats == 1 and chats[1].text == 'On my way, about 5 minutes.', 'in your party: it says it once (about 5 minutes still, 3 s later)')
reset()
alone(you, mira)
mira.vars = {}
T.arrive(you, mira.id, mira.zone)
T.tellOnWay(you, mira.id, 'Mira', {})
clock = clock + T.SAY_S + 1
party(you, mira)
T.sayDue(mira)
check(#chats == 0, 'it never joined in time: the party line is dropped')
alone(you, mira)
mira.vars = {}

-- ---------------------------------------------------------------- 3. "No squad or bot chatter"
reset()
local loud = BotChat
BotChatLoud = function() return true end
BotChat = function() return false end -- (squad.lua xi.squad.quietBots with the rule on)
party(you, dax)
T.arrive(you, dax.id, dax.zone)
T.tellOnWay(you, dax.id, 'Dax', {})
check(#lines == 1 and #chats == 0, 'the rule on: the player is told, the member says nothing (BotChat, not BotChatLoud)')
BotChat, BotChatLoud = loud, nil
alone(you, dax)
dax.vars = {}

-- ---------------------------------------------------------------- 4. the fight, the words
reset()
alone(you, hollow) -- (invited: not in your party yet)
hollow.zone = FIELD
you.engaged = true
T.arrive(you, hollow.id, FIELD)
T.tellOnWay(you, hollow.id, 'Hollow', { verb = 'accepts and is on the way' })
party(you, hollow)
T.sayDue(hollow)
check(lines[1] == 'Hollow accepts and is on the way: once the fight is over.' and chats[1] ~= nil and
    chats[1].text == 'On my way, I\'ll come once the fight is over.', 'called in your area during a fight: the fight words')
you.engaged = false
hollow.zone, hollow.vars = FIELD + 5, {}
alone(you, hollow)
check(T.sayText(30) == 'On my way, be there in under a minute.' and T.sayText(80) == 'On my way, about a minute.' and
    T.sayText(150) == 'On my way, about 3 minutes.' and T.sayText(1, 'fight') == 'On my way, I\'ll come once the fight is over.',
    'the party line in plain words')

-- ---------------------------------------------------------------- 5. a form: one line, one party line per party
reset()
local p1 = party(you, hollow, mira)
local p2 = party(koten, dax)
p1.alliance, p2.alliance = { p1, p2 }, { p1, p2 }
T.batchBegin(you)
for _, m in ipairs({ hollow, mira, koten }) do
    T.arrive(you, m.id, m.zone)
    T.tellOnWay(you, m.id, m.name, { prefix = '[Alliance] ' })
end
cfg.min = 3
T.forget()
T.arrive(you, dax.id, dax.zone)
T.batchBegin(you) -- (nested: a squadmate's own call inside the form)
T.tellOnWay(you, dax.id, 'Dax', { prefix = '[Recruit] ' })
check(#T.batchEnd(you) == 0 and #lines == 0, 'a nested batch keeps its lines for the outer one')
local summary = T.batchEnd(you, true)
check(#lines == 0 and #summary == 1 and summary[1] == 'On the way: Hollow, Mira, Koten (about 5 min); Dax (about 3 min).',
    'a form of four: one line, by time: ' .. tostring(summary[1]))
check(#chats == 2 and chatsOf(hollow.id) == 1 and chatsOf(koten.id) == 1, 'one member of each party says it is on its way')
cfg.min = 5
T.forget()
reset()
T.batchBegin(you)
T.tellOnWay(you, hollow.id, 'Hollow', { prefix = '[Bots] ' })
T.batchEnd(you)
check(#lines == 1 and lines[1] == '[Bots] Hollow is on the way: about 5 min.', 'a batch of one: its own line, printed at the end')
reset()
T.batchBegin(you)
clock = clock + T.BATCH_STALE_S + 1
T.tellOnWay(you, hollow.id, 'Hollow', {})
check(#lines == 1, 'a batch never ended holds nothing back for long')
check(#T.batchEnd(you) == 0, '... and ending it later says nothing more')
for _, m in ipairs({ you, hollow, mira, koten, dax }) do
    m.party = nil
    if m ~= you then
        m.vars = {}
    end
end

-- ---------------------------------------------------------------- 6. the ways in bots.lua
local botsSrc = readAll(string.format('%s/modules/custom/lua/bots.lua', SERVER))
assert(loadstring(cut(botsSrc, 'xi.bots.wayWords = function(player, id, how)', '\nend\n', 'wayWords')))()
local botsTell = function(player, text) player:printToPlayer(string.format('[Bots] %s', text)) end

-- the game's party invite: one line, and the party line instead of its greeting
reset()
local greeting = nil
hollow.timer = function(self, _, fn) greeting = fn end
local onInvite = assert(loadstring(string.format([[
local tell, tele, state, chat = ...
%s
return xi.bots.onInvite]], cut(botsSrc, 'xi.bots.onInvite = function(bot, inviterName)', '\nend\n', 'onInvite'))))(
    botsTell, nil, {}, function(b, kind, text) BotChat(b:getID(), kind, text) end)
BotAnswerInvite = function() end
BotFollow = function() end
onInvite(hollow, 'You')
party(you, hollow)
greeting(hollow)
check(#lines == 1 and lines[1] == '[Bots] Hollow accepts and is on the way: about 5 min.' and #chats == 1 and
    chats[1].text == 'On my way, about 5 minutes.', 'a party invite: one line for the player, one party line (no greeting): ' ..
    tostring(chats[1] and chats[1].text))
alone(you, hollow)
hollow.vars = {}
reset()
hollow.zone = FIELD
onInvite(hollow, 'You')
party(you, hollow)
greeting(hollow)
check(#lines == 0 and #chats == 1 and chats[1].text ~= 'On my way, about 5 minutes.', 'a party invite in your area: no time, its greeting as before')
alone(you, hollow)
hollow.zone, hollow.vars, hollow.timer = FIELD + 5, {}, function() end

-- a join by tell ("/tell Hollow join"), and the Friends tab's Invite that logs a resting friend in first
local join = assert(loadstring(string.format([[
local tell, state, joinTicket, joinLive, joinEnded, plansOn, BotJoinParty, BotMakeLeader, BotFollow, BotLeaveParty = ...
%s
return joinAskedParty]], cut(botsSrc, 'local function joinAskedParty(bot, from, after)', '\n    tryJoin(1)\n    return true\nend\n', 'joinAskedParty'))))(
    botsTell, {}, {}, {}, function() end, function() return false end,
    function(id, pid) party(people[pid], people[id]) return true end, function() end, function() end, function() end)
GetSystemTime = function() return clock end
reset()
join(hollow, 'You')
check(#lines == 1 and lines[1] == '[Bots] Hollow joins your party and is on the way: about 5 min.' and #chats == 1 and #tells == 0,
    'a join by tell in the field: one line, one party line, no tell answer besides')
alone(you, hollow)
hollow.vars = {}
reset()
hollow.zone = FIELD
join(hollow, 'You')
check(#lines == 0 and #chats == 0 and #tells == 1, 'a join by tell in your area: its tell answer, as before')
alone(you, hollow)
hollow.zone, hollow.vars = FIELD + 5, {}
-- (2026-12-20, the #170 soak: an add from the plans menu printed three lines, and this test counted only the line that
-- says how long) the Friends tab's Invite, the real bots_friends.lua F.invite through bots.lua's xi.bots.invite, with the
-- real join above. wake stands in for alliance_form.lua summon in the field (it logs the bot in where it was, its trip
-- starts, the player is told how long: tested with the real summon in test_alliance_lineup_mirror.lua). Every line the
-- player reads is counted: one per Invite, one party line from the member
local roster = {}
BotList = function() return roster end
BotIsOnline = function(id) return roster[id] ~= nil and roster[id].online end
local Fr = dofile(string.format('%s/modules/custom/lua/bots_friends.lua', SERVER))
Fr.setup({ state = {}, join = join })
local woken = {}
local function wakeLikeSummon(player, id)
    woken[#woken + 1] = id
    T.arrive(player, id, roster[id].zone)
    roster[id].online = true
    people[id] = woken.body
    woken.body.vars[BACK] = GetCharVar(id, BACK) -- (its log in reads its variables)
    T.tellOnWay(player, id, roster[id].name, { prefix = '[Alliance] ' })
    return true
end

local invite = assert(loadstring(string.format('local friends, tell, wakeBeside, plansOn = ...\n%s\nreturn xi.bots.invite',
    cut(botsSrc, '    xi.bots.invite = function(player, name)\n', '\n    end\n', 'xi.bots.invite'))))(Fr, botsTell, wakeLikeSummon,
    function() return true end)
local later = {}
local function runLater()
    local due = later
    later = {}
    for _, t in ipairs(due) do
        t.fn(t.who)
    end
end

local function inviteOf(e, zone, opts)
    opts = opts or {}
    if opts.keep then -- (taken out and invited again: its trip and what was told go on)
        lines, chats, tells = {}, {}, {}
    else
        reset()
        e.vars = {}
        offline[e.id] = nil
    end

    alone(you, e)
    e.zone = zone
    e.timer = function(self, _, fn) later[#later + 1] = { fn = fn, who = self } end
    roster[e.id] = { name = e.name, online = not opts.resting, zone = zone }
    if opts.resting then
        people[e.id], woken.body = nil, e
    end

    if opts.party then
        party(dax, e)
    end

    local ok = invite(you, e.name)
    runLater()
    return ok
end

check(inviteOf(hollow, FIELD + 5, { resting = true }) == true and #woken == 1 and #lines == 1 and
    lines[1] == '[Alliance] Hollow is on the way: about 5 min.' and #chats == 1 and #tells == 0,
    'the Friends tab\'s Invite of a resting friend in another area: one line how long (no "was resting"), one party line, no tell: ' ..
    table.concat(lines, ' | '))
check(inviteOf(hollow, FIELD + 5) == true and #lines == 1 and lines[1] == '[Bots] Hollow joins your party and is on the way: about 5 min.' and
    #chats == 1 and #tells == 0, 'an Invite of one online in another area: one line how long (no "is on its way to you"): ' .. table.concat(lines, ' | '))
clock = clock + 5
check(inviteOf(hollow, FIELD + 5, { keep = true }) == true and #lines == 1 and
    lines[1] == '[Bots] Hollow joins your party and is on the way: about 5 min.' and #chats == 0,
    '(review) taken out and invited again 5 s later, its trip running on: told again how long (not left without a word), ' ..
    'the member does not repeat itself: ' .. table.concat(lines, ' | '))
check(inviteOf(hollow, FIELD + 5, { party = true }) == true and #lines == 1 and
    lines[1] == '[Bots] Hollow joins your party and is on the way: about 5 min.' and #chats == 1,
    'an Invite of one in another party in another area: one line once it joined (no "leaves its party"): ' .. table.concat(lines, ' | '))
check(inviteOf(hollow, FIELD) == true and #lines == 1 and lines[1] == '[Bots] Hollow is on its way to you.' and #chats == 0 and #tells == 1,
    'an Invite of one in your area: its own words, once, and its answer by tell: ' .. table.concat(lines, ' | '))
check(inviteOf(hollow, FIELD, { party = true }) == true and #lines == 1 and lines[1] == '[Bots] Hollow leaves its party and comes to you.',
    'an Invite of one in another party in your area: its own words, once: ' .. table.concat(lines, ' | '))
you.zone = CITY
check(inviteOf(hollow, FIELD + 5) == true and #lines == 1 and lines[1] == '[Bots] Hollow is on its way to you.' and #chats == 0,
    'an Invite in a town (it comes at once): its own words, once: ' .. table.concat(lines, ' | '))
you.zone = FIELD
check(botsSrc:find("        xi.callTimer.batchBegin(player)\n        friends.invite(player, a1, tell, wakeBeside)\n        xi.callTimer.batchEnd(player)", 1, true) ~= nil,
    'bots.lua: !bots invite and the menu\'s Invite hold their line for after their own words, as xi.bots.invite does')
for _, e in ipairs({ you, hollow, dax }) do
    e.party = nil
end
hollow.vars, hollow.zone, hollow.timer = {}, FIELD + 5, function() end
people[hollow.id] = hollow
BotList, BotIsOnline = nil, nil

-- !bots come
local come = assert(loadstring(string.format([[
local tell, botByName, player, a1 = ...
local action = 'come'
if false then
%s
end]], cut(botsSrc, "    elseif action == 'come' then\n", "            tell(player, bot:getName() .. ' is on the way (zoning).')\n        end\n", '!bots come'))))
local moved = {}
hollow.setPos = function(self, x, y, z, rot, zone) moved[#moved + 1] = zone end
BotMoveTo = function() end
xi.bots.callFallen = function() return nil end
local function botByName(name)
    local e = GetPlayerByName(name)
    return e and e:getID(), e
end
reset()
party(you, hollow)
come(botsTell, botByName, you, 'Hollow')
check(#moved == 1 and lines[1] == '[Bots] Hollow is on the way (zoning).' and #chats == 0 and (hollow.vars[BACK] or 0) == 0,
    '(review) !bots come, in your party in another area with no trip (told to stay, left behind): brought over now, no timer')
moved = {}
reset()
T.arrive(you, hollow.id, hollow.zone)
clock = clock + 60
come(botsTell, botByName, you, 'Hollow')
check(#lines == 1 and lines[1] == '[Bots] Hollow is on the way: about 4 min.' and #moved == 0 and #chats == 1,
    '!bots come for one on its way: not brought over its timer; told how long, one party line: ' .. tostring(lines[1]))
clock = clock + 1
come(botsTell, botByName, you, 'Hollow')
check(#lines == 2 and lines[2] == '[Bots] Hollow is on the way: about 4 min.' and #chats == 1, '... again: told again, not said again')
alone(you, hollow)
hollow.vars = {}
reset()
come(botsTell, botByName, you, 'Hollow')
check(#moved == 1 and lines[1] == '[Bots] Hollow is on the way (zoning).' and #chats == 0, '!bots come, not with you: brought over, as before')
moved = {}
party(you, hollow)
T.arrive(you, hollow.id, hollow.zone)
you.zone = CITY
reset()
come(botsTell, botByName, you, 'Hollow')
check(#moved == 0 and lines[1] == '[Bots] Hollow is on the way: about 5 min.', '!bots come in a town while its trip runs (a Hardcore floor): told how long')
you.zone = FIELD
alone(you, hollow)
hollow.vars, moved = {}, {}

-- a fallen bot player called: it heads home, the caller prints the words, it says it in its party
assert(loadstring(cut(botsSrc, 'xi.bots.callFallen = function(player, bot)', '\nend\n', 'callFallen')))()
reset()
local brains = {}
xi.bots.state = function(id) return brains[id] end
BotHomepoint = function() end
party(you, hollow)
hollow.hp = 0
local how, words = xi.bots.callFallen(you, hollow)
check(how == 'sent' and words == 'Hollow is on the way: about 5 min.' and #chats == 1 and chats[1].text == 'On my way, about 5 minutes.',
    'a fallen bot player called: the words for the caller, and one party line')
hollow.hp = 1000
alone(you, hollow)
hollow.vars = {}

-- ---------------------------------------------------------------- 7. (review) the corners
-- a party line that never got said (it never joined) no longer holds back its answers, and a new trip queues its own
reset()
T.arrive(you, mira.id, mira.zone)
T.tellOnWay(you, mira.id, 'Mira', {})
check(T.saysOnWay(mira.id) == true, 'queued: its own answer waits')
clock = clock + T.SAY_S + 1
check(T.saysOnWay(mira.id) == false, '(review) never joined: after T.SAY_S its answers are its own again')
mira.vars = {}
T.arrive(you, mira.id, mira.zone)
check(T.sayOnWay(you, mira.id) == true, '(review) a new trip after that: its line is queued again')
mira.vars = {}
-- "No squad or bot chatter": nothing counts as said, so its answer by tell is not taken away
reset()
BotChat = function() return false end
party(you, dax)
T.arrive(you, dax.id, dax.zone)
T.tellOnWay(you, dax.id, 'Dax', {})
check(#lines == 1 and T.saysOnWay(dax.id) == false, '(review) the rule on: the player is told, and the member\'s own answer stays')
BotChat = loud
alone(you, dax)
dax.vars = {}
-- "!squad call all" calls them a moment apart: one party line for the party
reset()
party(you, hollow, mira, koten)
for _, m in ipairs({ hollow, mira, koten }) do
    T.arrive(you, m.id, m.zone)
    T.tellOnWay(you, m.id, m.name, { prefix = '[Recruit] ' })
    clock = clock + 2
end
check(#lines == 3 and #chats == 1 and chats[1].id == hollow.id, '(review) three called a moment apart: three lines for you, one party line')
clock = clock + T.PARTY_QUIET_S
dax.zone = FIELD + 9
party(you, hollow, mira, koten, dax)
T.arrive(you, dax.id, dax.zone)
T.tellOnWay(you, dax.id, 'Dax', {})
check(#chats == 2 and chats[2].id == dax.id, '... one called later says its own')
for _, m in ipairs({ you, hollow, mira, koten, dax }) do
    m.party = nil
    if m ~= you then
        m.vars = {}
    end
end
-- the game bringing it back (no call): no time, nothing said in the party
reset()
T.arrive(you, hollow.id, hollow.zone)
T.tellOnWay(you, hollow.id, 'Hollow', { plain = true, noTime = true })
check(lines[1] == 'Hollow is on the way.' and #chats == 0 and T.saysOnWay(hollow.id) == false, 'noTime: "is on the way." as before, nothing said')
hollow.vars = {}
-- a batch that was never ended (an error in the middle): its lines are said, the next command's batch is its own
reset()
T.batchBegin(you)
T.arrive(you, hollow.id, hollow.zone)
T.tellOnWay(you, hollow.id, 'Hollow', {})
clock = clock + T.BATCH_NEST_S
T.batchBegin(you)
check(#lines == 1 and lines[1] == 'Hollow is on the way: about 5 min.', '(review) a leaked batch: said when the next one begins')
T.arrive(you, mira.id, mira.zone)
T.tellOnWay(you, mira.id, 'Mira', {})
local after = T.batchEnd(you)
check(#lines == 2 and lines[2] == 'Mira is on the way: about 5 min.' and #after == 1, '... and the next one ends by itself')
hollow.vars, mira.vars = {}, {}
-- one alone through alliance.lua's notice (R.call), with a '%' kept as it is
reset()
local noticed = {}
xi.alliance = { notice = function(player, key, text, name, opts) noticed[#noticed + 1] = { key = key, text = text, name = name, many = opts.many } end }
T.arrive(you, hollow.id, hollow.zone)
T.tellOnWay(you, hollow.id, 'Hollow', { prefix = '[Recruit 100%] ', notice = true })
local nt = noticed[1]
check(nt ~= nil and nt.key == 'onway about 5 min' and string.format(nt.text, 'Hollow') == '[Recruit 100%] Hollow is on the way: about 5 min.' and
    string.format(nt.many, 'Hollow, Mira') == '[Recruit 100%] On the way (about 5 min): Hollow, Mira.' and #lines == 0,
    '(review) notice: one line per time for those the game brings back, % escaped')
T.batchBegin(you)
T.forgetTold()
T.tellOnWay(you, hollow.id, 'Hollow', { prefix = '[Recruit] ', notice = true })
T.batchEnd(you)
check(#noticed == 2 and #lines == 0, '... a batch of one (R.call of one) still goes through the notice')
xi.alliance = nil
hollow.vars = {}

-- the other ways name what they use
local formSrc = readAll(string.format('%s/modules/custom/lua/alliance_form.lua', SERVER))
local recruitsSrc = readAll(string.format('%s/modules/custom/lua/squad_recruits.lua', SERVER))
check(formSrc:find("xi.callTimer.tellOnWay(controller, id, who.show, { prefix = '[Alliance] ' })", 1, true) ~= nil,
    'alliance_form.lua summon: the plans menu\'s add, a form and a fill tell how long')
check(select(2, formSrc:gsub('for _, line in ipairs%(xi%.callTimer%.batchEnd%(player, true%)%) do', '')) == 3,
    'alliance_form.lua: F.command, the plan\'s line-up and a join by tell give the line after their own')
check(select(2, recruitsSrc:gsub("T%.tellOnWay%(player, id, e%.name, { prefix = '%[Recruit%] ', plain = true, again = true, notice = true", '')) == 2 and
    recruitsSrc:find('noTime = not (rose or how ~= nil) })', 1, true) ~= nil,
    'squad_recruits.lua R.call: a call and a call of one on its way tell through T.tellOnWay (the game bringing it back: no time)')
check(recruitsSrc:find('    T.batchBegin(player)\n    local n = each(player, word, function(id, e)', 1, true) ~= nil and
    recruitsSrc:find('    end, callable)\n\n    T.batchEnd(player)\n', 1, true) ~= nil, '(review) squad_recruits.lua R.call: "call all" makes one line')
check(botsSrc:find('pcall(xi.callTimer.sayDue, bot)', 1, true) ~= nil, 'bots.lua: its brain says a waiting party line once it is with you')

io.write(string.format('test_call_onway_lines: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
