-- (2026-12-16) the Squads menu's Friends tab, server side (bots_friends.lua with bots.lua's commands): !bots friends panel
-- (fr / frp / frk / frend lines, 20 friends a page, recruited friends left out, what a friend is doing, friendship words),
-- !bots invite on the plans path (a resting friend logs in beside you, one in another party leaves it, refusals with why),
-- !bots befriend (the same answer as the tell "can I add you?"), and a released squadmate's friend request.
-- The real bots_friends.lua is loaded on stand-ins of the map server, with BotFriendList / BotList rows shaped as
-- bots.cpp makes them. The switch: bots.lua's new branches are read from the file and must leave the release's alone.
--   luajit test_bots_friends_panel.lua <server root>
local root = assert(arg[1], 'usage: test_bots_friends_panel.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local logs = {}
local realPrint = print
print = function(s) logs[#logs + 1] = tostring(s) end

-- ---------------------------------------------------------------- the world
local entities = {}   -- [id] = entity
local botRows = {}    -- BotList(): [id] = { online, name, zone }
local friendRows = {} -- BotFriendList()
local requests = {}   -- BotFriendRequest calls: { id, name }
local tells = {}      -- BotTell calls: { id, to, text }
local timers = {}

local function newEntity(f)
    local e = { vars = {}, said = {} }
    for k, v in pairs(f) do e[k] = v end
    function e:getID() return self.id end
    function e:getName() return self.name end
    function e:getObjType() return 1 end
    function e:getCharVar(k) return self.vars[k] or 0 end
    function e:setCharVar(k, v) self.vars[k] = v end
    function e:getMainJob() return self.mjob or 1 end
    function e:getMainLvl() return self.mlvl or 1 end
    function e:getSubJob() return self.sjob or 0 end
    function e:getSubLvl() return self.slvl or 0 end
    function e:getZoneID() return self.zone or 230 end
    function e:getPartySize() return self.partySize or 1 end
    function e:getPartyLeader() return self.leader end
    function e:getBattlefield() return self.field end
    function e:checkDistance() return self.dist or 999 end
    function e:timer(ms, fn) timers[#timers + 1] = { ms = ms, fn = fn, who = self } end
    function e:printToPlayer(text) self.said[#self.said + 1] = text end
    function e:getParty() return self.party or { self } end
    function e:getAlliance() return self.party or { self } end
    function e:getPartyWithTrusts() return self.party or { self } end
    function e:isAlive() return true end
    entities[e.id] = e
    return e
end

local function addBot(id, name, opts)
    opts = opts or {}
    botRows[id] = { online = opts.online ~= false, name = name, zone = opts.zone or 230 }
    local b = nil
    if opts.online ~= false then
        b = newEntity({ id = id, name = name, mjob = opts.mjob or 1, mlvl = opts.mlvl or 30, sjob = opts.sjob or 0,
            slvl = opts.slvl or 0, zone = opts.zone or 230, partySize = opts.partySize, dist = opts.dist })
    end

    if opts.friend then
        friendRows[#friendRows + 1] = { bot = id, acc = 1000, name = 'Sprinkles', mutual = true, asked = false, listed = true }
    end

    return b
end

local function runTimers()
    local list = timers
    timers = {}
    for _, t in ipairs(list) do t.fn(t.who) end
end

xi = { objType = { PC = 1 }, squad = {} }
BotIsBot = function(id) return id >= 17000000 end
BotIsOnline = function(id) return botRows[id] ~= nil and botRows[id].online end
BotList = function() return botRows end
BotFriendList = function() return friendRows end
BotFriendRequest = function(id, name) requests[#requests + 1] = { id = id, name = name }; return true, 'sent' end
BotTell = function(id, to, text) tells[#tells + 1] = { id = id, to = to, text = text } end
GetPlayerByID = function(id) local b = botRows[id]; if b and not b.online then return nil end; return entities[id] end
GetPlayerByName = function(name)
    for _, e in pairs(entities) do if e.name == name then return e end end
    return nil
end

-- a character in the database (as bots.cpp SquadBodyCharacter reads it, test_squad_body_rows.lua)
SquadBodyCharacter = function(id)
    if id == 17000050 then
        return { race = 2, face = 1, nation = 0, mjob = 3, sjob = 4, jobs = { [3] = { level = 60, exp = 0 }, [4] = { level = 40, exp = 0 } } }
    end
    return nil
end

local recruitOwner = {}
xi.v2 = { member = { heldBy = function(id) return recruitOwner[id] end } }

local F = dofile(root .. '/modules/custom/lua/bots_friends.lua')
local states = {}
local joins = {}
F.setup({ state = states, join = function(bot, from) joins[#joins + 1] = { id = bot:getID(), from = from }; return true end })

local me = newEntity({ id = 100, name = 'Sprinkles', zone = 230, mjob = 3, mlvl = 75 })
me.party = { me }

local function lines(prefix)
    local out = {}
    for _, l in ipairs(me.said) do
        if l:sub(1, #prefix) == prefix then out[#out + 1] = l end
    end
    return out
end

local function fields(line)
    local out = {}
    for f in (line .. '|'):gmatch('([^|]*)|') do out[#out + 1] = f end
    return out
end

-- ---------------------------------------------------------------- 1. friendship words
check(F.word(0) == 'new' and F.word(24) == 'new', 'under 25 points: new')
check(F.word(25) == 'good' and F.word(199) == 'good', '25 to 199: good')
check(F.word(200) == 'best' and F.word(1000) == 'best', '200 and more: best')

-- ---------------------------------------------------------------- 2. the rows: what each friend is doing
local partyBot = addBot(17000001, 'Aldric', { friend = true, mjob = 1, mlvl = 30, sjob = 2, slvl = 15, partySize = 5 })
partyBot.vars['[BotF]Sprinkles'] = 230
local shopper = addBot(17000002, 'Bexi', { friend = true, mjob = 5, mlvl = 40, sjob = 3, slvl = 20, dist = 10 })
states[17000002] = { task = { kind = 'market' } }
shopper.vars['[BotF]Sprinkles'] = 30
local quester = addBot(17000003, 'Corin', { friend = true })
states[17000003] = { quest = { kind = 'quest', item = { name = 'x' }, phase = 'errand' } }
local withMe = addBot(17000004, 'Dax', { friend = true })
me.party = { me, withMe }
local inField = addBot(17000005, 'Eryn', { friend = true })
inField.field = {}
local coop = addBot(17000006, 'Fenwickshireton', { friend = true })
coop.leader = newEntity({ id = 200, name = 'Visitorwithlong' })
coop.partySize = 2
local recruitedFriend = addBot(17000007, 'Gale', { friend = true })
recruitOwner[17000007] = 100
addBot(17000050, 'Hollowmere', { friend = true, online = false, zone = 102 })
local hunter = addBot(17000008, 'Ivo', { friend = true })
states[17000008] = { hunt = { phase = 'walk' } }
local town = addBot(17000009, 'Jun', { friend = true })
states[17000009] = { life = { kind = 'rest', phase = 'there' } }
local notFriend = addBot(17000010, 'Kell', {})
notFriend.vars['[BotF]Sprinkles'] = 12
friendRows[#friendRows + 1] = { bot = 17000011, acc = 1000, name = 'Sprinkles', mutual = false, asked = true, listed = false }
addBot(17000011, 'Lio', {})

check(F.panel(me) == true, 'the panel answers')
local fr = lines('squadpanel:fr|')
check(#fr == 9, 'nine friends listed (recruited Gale, Kell and the waiting Lio left out): ' .. #fr)
local byName = {}
for _, l in ipairs(fr) do
    local f = fields(l)
    byName[f[3]] = f
end
check(byName.Gale == nil, 'a recruited friend is not listed (it is a squadmate)')
check(byName.Kell == nil and byName.Lio == nil, 'only friends on both sides are listed')
check(fields(fr[1])[3] == 'Aldric' and fields(fr[#fr])[3] == 'Jun', 'sorted by name')
local a = byName.Aldric
check(a[1] == 'squadpanel:fr' and a[3] == 'Aldric' and a[4] == 'WAR' and a[5] == '30' and a[6] == 'MNK' and a[7] == '15' and a[8] == '230',
    'Aldric: main / sub with levels, area: ' .. fr[1])
check(a[9] == 'party' and a[10] == 'in a party of 5', 'Aldric: in a party of 5')
check(a[11] == '230' and a[12] == 'best' and a[13] == 'on', 'Aldric: 230 points, best, on')
check(byName.Bexi[9] == 'shop' and byName.Bexi[10] == 'at the auction house, near you' and byName.Bexi[12] == 'good',
    'Bexi: at the auction house, near you, good: ' .. table.concat(byName.Bexi, '|'))
check(byName.Corin[9] == 'quest' and byName.Corin[10] == 'on a quest' and byName.Corin[12] == 'new', 'Corin: on a quest, new')
check(byName.Dax[9] == 'you' and byName.Dax[10] == 'with you', 'Dax: with you')
-- (2026-12-16, F3) the last field: the party of yours a friend stands in (the menu shows Kick there), 0 for the others
check(byName.Dax[14] == '1' and byName.Aldric[14] == '0' and byName.Hollowmere[14] == '0', 'fr field 14: Dax is in your party 1, Aldric and a resting friend 0: ' ..
    tostring(byName.Dax[14]) .. tostring(byName.Aldric[14]))
check(byName.Eryn[9] == 'bf' and byName.Eryn[13] == 'bf', 'Eryn: in a battlefield (state bf)')
check(byName.Fenwickshireton[9] == 'coop' and byName.Fenwickshireton[10] == 'with Visitorwithlong' and byName.Fenwickshireton[13] == 'coop',
    'Fenwick...: with another player (state coop)')
local h = byName.Hollowmere
check(h[4] == 'WHM' and h[5] == '60' and h[6] == 'BLM' and h[7] == '30' and h[8] == '102', 'a resting friend: jobs from its character (sub capped at half), last area')
check(h[9] == 'rest' and h[10] == 'resting' and h[13] == 'rest' and h[11] == '-' and h[12] == '-', 'a resting friend: resting, points unknown')
check(byName.Ivo[9] == 'hunt' and byName.Ivo[10] == 'hunting alone', 'Ivo: hunting alone')
check(byName.Jun[9] == 'town' and byName.Jun[10] == 'taking a break in town', 'Jun: taking a break in town')
for _, l in ipairs(me.said) do
    check(#l <= 140, 'a panel line fits 140 bytes: ' .. l)
end

-- party members, not friends; know you well; the end line
me.party = { me, withMe, notFriend, recruitedFriend }
me.said = {}
F.panel(me)
local frp = lines('squadpanel:frp|')
check(#frp == 1 and frp[1] == 'squadpanel:frp|17000010|Kell|WAR|30|-|0|1', 'party members, not friends: Kell only (not a friend, not a squadmate): ' .. tostring(frp[1]))
local frk = lines('squadpanel:frk|')
check(#frk == 0, 'know you well: Kell is in the party list, not twice')
me.party = { me, withMe }
me.said = {}
F.panel(me)
frk = lines('squadpanel:frk|')
check(#frk == 1 and frk[1] == 'squadpanel:frk|17000010|Kell|WAR|30|12', 'know you well: Kell 12 points: ' .. tostring(frk[1]))
local fend = lines('squadpanel:frend|')
check(#fend == 1 and fend[1] == 'squadpanel:frend|9|0|1|-|1|1', 'frend: 9 friends, 0 in party, 1 knows you, requests unknown without the binding, page 1 of 1: ' .. tostring(fend[1]))
check(me.said[#me.said] == fend[1], 'frend is the last line')
-- (glue) the tab's switches, with page 1: invites (on), supplies (the world's default), loot (bots pass: no bots_live here)
local fset = lines('squadpanel:frset|')
check(#fset == 1 and fset[1] == 'squadpanel:frset|1|default|pass|stocked', 'frset with page 1: ' .. tostring(fset[1]))
local liveBefore = rawget(xi, 'botsLive')
rawset(xi, 'botsLive', { SUPPLY_VAR = 'BOTS_SUPPLIES', SUPPLY_DEFAULT = 'stocked', lootSettings = function() return 'lot' end,
    mode = function() return 'off' end })
me.vars.BOTS_SUPPLIES = 1
me.said = {}
F.sayFriendSettings(me, false)
check(lines('squadpanel:frset|')[1] == 'squadpanel:frset|1|free|timer|free', 'frset after a change: free supplies, lot with bot lotting off = timer')
local stranger = newEntity({ id = 101, name = 'Other', zone = 230, mjob = 1, mlvl = 1 })
F.sayFriendSettings(stranger, false)
check(#stranger.said == 0, 'frset after a change only once the panel was asked')
rawset(xi, 'botsLive', liveBefore)
me.vars.BOTS_SUPPLIES = nil

BotFriendRequestsWaiting = function(name) return name == 'Sprinkles' and 2 or 0 end
me.said = {}
F.panel(me)
check(lines('squadpanel:frend|')[1] == 'squadpanel:frend|9|0|1|2|1|1', 'with the binding: 2 requests waiting')

-- ---------------------------------------------------------------- 3. pages of 20; know you well at most 20
for i = 1, 15 do
    addBot(17000100 + i, string.format('Pal%02d', i), { friend = true })
end
for i = 1, 25 do
    local b = addBot(17000200 + i, string.format('Know%02d', i), {})
    b.vars['[BotF]Sprinkles'] = i
end
me.said = {}
F.panel(me, '1')
check(#lines('squadpanel:fr|') == 20, 'page 1: 20 friends')
check(#lines('squadpanel:frk|') == 20, 'know you well: at most 20')
check(fields(lines('squadpanel:frk|')[1])[3] == 'Know25', 'know you well: most points first')
check(lines('squadpanel:frend|')[1] == 'squadpanel:frend|24|0|20|2|1|2', 'frend page 1 of 2: ' .. tostring(lines('squadpanel:frend|')[1]))
me.said = {}
F.panel(me, '2')
check(#lines('squadpanel:fr|') == 4, 'page 2: the other 4')
check(#lines('squadpanel:frp|') == 0 and #lines('squadpanel:frk|') == 0, 'frp and frk come with page 1 only')
check(lines('squadpanel:frend|')[1] == 'squadpanel:frend|24|0|20|2|2|2', 'frend page 2 of 2')
me.said = {}
F.panel(me, '9')
check(lines('squadpanel:frend|')[1]:sub(-4) == '|2|2', 'a page past the end: the last page')

-- a 15-letter name, the longest doing text and points: still 140 bytes
local long = addBot(17000300, 'Abcdefghijklmno', { friend = true, zone = 255 })
long.leader = newEntity({ id = 201, name = 'Pqrstuvwxyzabcd' })
long.partySize = 6
long.vars['[BotF]Sprinkles'] = 1000
me.said = {}
F.panel(me, 1)
for _, l in ipairs(me.said) do
    check(#l <= 140, 'longest line fits: ' .. #l)
end

-- ---------------------------------------------------------------- 4. Invite
local told = {}
local function tell(_, text) told[#told + 1] = text end
local woke = {}
local function wake(_, id)
    woke[#woke + 1] = id
    botRows[id].online = true
    newEntity({ id = id, name = botRows[id].name, mjob = 3, mlvl = 60 })
    return true
end

me.party = { me }
me.said, told, joins = {}, {}, {}
check(F.invite(me, 'eryn', tell, wake) == false, 'Invite: a friend in a battlefield is refused')
check(told[1] == 'Eryn is inside a battlefield and cannot leave it now.', 'Invite: why, in plain words: ' .. tostring(told[1]))
check(lines('squadpanel:alno|')[1] == 'squadpanel:alno|fr|Eryn|-|Eryn is inside a battlefield and cannot leave it now.', 'Invite: the menu gets alno')
told = {}
check(F.invite(me, 'Fenwickshireton', tell, wake) == false and told[1] == 'Fenwickshireton is playing with Visitorwithlong.', 'Invite: co-op refused with whom')
told = {}
check(F.invite(me, 'gale', tell, wake) == false and told[1]:find('your squadmate', 1, true) ~= nil, 'Invite: your own squadmate is called, not invited')
told = {}
recruitOwner[17000007] = 999
check(F.invite(me, 'gale', tell, wake) == false and told[1] == 'Gale is another adventurer\'s squadmate.', 'Invite: another player\'s squadmate')
recruitOwner[17000007] = 100
told = {}
check(F.invite(me, 'nobody', tell, wake) == false and told[1]:find('Usage: !bots invite', 1, true) == 1, 'Invite: an unknown name: usage')

-- in a bot party of 5, somewhere else: it leaves and comes
told, joins = {}, {}
states[17000001] = { hunt = { phase = 'fight' }, task = { kind = 'craft' } }
check(F.invite(me, 'Aldric', tell, wake) == true, 'Invite: a friend in another party')
check(told[1] == 'Aldric leaves its party and comes to you.', 'Invite: says it leaves its party: ' .. tostring(told[1]))
check(#joins == 1 and joins[1].id == 17000001 and joins[1].from == 'Sprinkles', 'Invite: through the ask-to-join path (joinAskedParty)')
check(states[17000001].hunt == nil and states[17000001].task == nil and states[17000001].mode == 'follow', 'Invite: its own plans end')

-- resting: logs in (beside you in a town; in the field where it was, then travels: 2026-12-19, the call/death timer), then joins
told, joins = {}, {}
check(F.invite(me, 'Hollowmere', tell, wake) == true and woke[1] == 17000050, 'Invite: a resting friend is logged in beside you (wake)')
check(told[1] == 'Hollowmere was resting: it logs in and joins your party.', 'Invite: resting, said so')
check(#joins == 0, 'Invite: it joins a moment after its log in')
runTimers()
check(#joins == 1 and joins[1].id == 17000050, 'Invite: then joins your party')

-- a log in that fails
botRows[17000050].online = false
told = {}
check(F.invite(me, 'Hollowmere', tell, function() return false, 'Hollowmere could not log in: no room.' end) == false
    and told[1] == 'Hollowmere could not log in: no room.', 'Invite: a failed log in says why')
botRows[17000050].online = true

-- (2026-12-20, the owner: "Call back after a fall" retired) one that lies fallen with you: invited, it is released now
-- (bots.lua xi.bots.callFallen, tested in test_call_death_timer.lua); one that stays down or holds a Raise: a refusal
do
    local down = addBot(17000060, 'Dov', {})
    me.party = { me, down }
    local answer = { 'sent', 'Dov is on the way: about 5 min.' }
    local asked = 0
    local botsWas = xi.bots
    xi.bots = { callFallen = function(player, b)
        asked = asked + 1
        if player == me and b == down then
            return answer[1], answer[2]
        end
    end }
    told, joins = {}, {}
    check(F.invite(me, 'Dov', tell, wake) == true and told[1] == 'Dov is on the way: about 5 min.' and #joins == 0 and asked == 1,
        'Invite: fallen in your party, it is released now and travels back (no join, no "with you already")')
    answer = { 'held', 'Dov is down and holds its Raise: "/p Dov get up" brings it up.' }
    told, me.said = {}, {}
    check(F.invite(me, 'Dov', tell, wake) == false and told[1] == answer[2] and lines('squadpanel:alno|')[1] == 'squadpanel:alno|fr|Dov|-|' .. answer[2],
        'Invite: it holds a Raise for "get up": refused, the menu gets why')
    answer = {}
    told = {}
    check(F.invite(me, 'Dov', tell, wake) == false and told[1] == 'Dov is with you already.', 'Invite: alive with you: with you already, as before')
    xi.bots = botsWas
end

-- your party is full
me.party = { me }
for i = 1, 5 do me.party[#me.party + 1] = newEntity({ id = 300 + i, name = string.format('Fill%d', i) }) end
told = {}
check(F.invite(me, 'Ivo', tell, wake) == false and told[1] == 'Your party is full: add Ivo to party 2 or 3 of your plan instead.', 'Invite: a full party points to the plan')
me.party = { me }

-- ---------------------------------------------------------------- 5. Add friend / Send request
timers, requests, tells = {}, {}, {}
told = {}
check(F.befriend(me, 'Kell', tell) == true, 'befriend: Kell is asked')
check(told[1]:find('You asked Kell to be friends', 1, true) == 1, 'befriend: a plain answer')
-- Kell has 12 points; ready depends on its nature: easygoing / most (3) accept, picky (15) does not
local need = F._need(notFriend)
if need <= 12 then
    check(#requests == 1 and requests[1].id == 17000010 and requests[1].name == 'Sprinkles', 'befriend: ready, it sends a real game request')
else
    check(#requests == 0, 'befriend: not ready, no request')
end
runTimers()
check(#tells == 1 and tells[1].to == 'Sprinkles', 'befriend: the bot answers by tell')
told = {}
botRows[17000050].online = false
check(F.befriend(me, 'Hollowmere', tell) == false and told[1] == 'Hollowmere is not in the world now: invite it first.', 'befriend: a resting bot')
botRows[17000050].online = true

-- the tell "can I add you?" goes the same way
timers, requests, tells = {}, {}, {}
local picky = addBot(17000400, 'Mox', {})
picky.vars['[BotF]Sprinkles'] = 500
check(F.onTell(picky, 'Sprinkles', 'can I add you?') == true and #requests == 1 and requests[1].id == 17000400, 'the tell "can I add you?" still sends a request')
timers, requests, tells = {}, {}, {}
check(F.befriend(me, 'Mox', tell) == true and #requests == 1 and requests[1].id == 17000400, 'befriend: the same request as the tell')

-- ---------------------------------------------------------------- 6. a released squadmate asks to be friends
requests = {}
check(F.askToBeFriends(17000001, 'Sprinkles') == 'friend' and #requests == 0, 'release: a friend already: nothing sent')
check(F.askToBeFriends(17000010, 'Sprinkles') == 'sent' and #requests == 1 and requests[1].id == 17000010, 'release: not a friend, on: a request now')
check(notFriend.vars['[BotFO]Sprinkles'] ~= nil, 'release: a request of yours to it is accepted at once')
requests = {}
addBot(17000500, 'Nell', { online = false })
check(F.askToBeFriends(17000500, 'Sprinkles') == 'later' and #requests == 0, 'release: resting: later')
botRows[17000500].online = true
local nell = newEntity({ id = 17000500, name = 'Nell' })
F.onLogin(nell)
check(#requests == 1 and requests[1].id == 17000500, 'release: at its next log in it sends the request')
requests = {}
F.onLogin(nell)
check(#requests == 0, 'release: once')

-- (2026-12-16, review finding 6) the promise survives a restart: kept as a char var on the bot (SetCharVar works offline)
local offlineVars = {}
SetCharVar = function(id, var, value) offlineVars[id] = offlineVars[id] or {}; offlineVars[id][var] = value end
addBot(17000501, 'Opal', { online = false })
check(F.askToBeFriends(17000501, 'Sprinkles') == 'later' and offlineVars[17000501]['[BotFAsk]'] == me:getID(), 'release while it rests: kept on the bot')
F._reset() -- (the map server restarts: memory is gone)
botRows[17000501].online = true
local opal = newEntity({ id = 17000501, name = 'Opal' })
opal.vars['[BotFAsk]'] = offlineVars[17000501]['[BotFAsk]']
requests = {}
F.onLogin(opal)
check(#requests == 1 and requests[1].id == 17000501 and requests[1].name == 'Sprinkles' and opal.vars['[BotFAsk]'] == 0,
    'after a restart, at its next log in it sends the request, once')
-- its player away when it comes: sent when both are in the world
addBot(17000502, 'Pim', { online = false })
F.askToBeFriends(17000502, 'Sprinkles')
F._reset()
botRows[17000502].online = true
local pim = newEntity({ id = 17000502, name = 'Pim' })
pim.vars['[BotFAsk]'] = offlineVars[17000502]['[BotFAsk]']
entities[me:getID()] = nil
requests = {}
F.onLogin(pim)
check(#requests == 0 and pim.vars['[BotFAsk]'] == me:getID(), 'its player is away: it waits')
entities[me:getID()] = me
F.tick({})
check(#requests == 1 and requests[1].id == 17000502 and pim.vars['[BotFAsk]'] == 0, 'the player back: the request goes')
SetCharVar = nil

-- (review finding 9) an Invite's join cancelled before it lands
botRows[17000050].online = false
entities[17000050] = nil
told, joins = {}, {}
check(F.invite(me, 'Hollowmere', tell, wake) == true, 'Invite: a resting friend again')
F.cancelJoin(17000050)
runTimers()
check(#joins == 0, 'the player took it out meanwhile: its join does not land')
xi.bots = {}
F.setup({ state = states, join = function(bot, from) joins[#joins + 1] = { id = bot:getID(), from = from }; return true end })
check(xi.bots.cancelJoin == F.cancelJoin, 'xi.bots.cancelJoin is set for the line-up (alliance_form.lua)')
xi.bots = nil

-- ---------------------------------------------------------------- 7. bots.lua: the switch
local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local t = f:read('*a')
    f:close()
    return t
end

local function gitShow(path)
    local h = io.popen(string.format('git -C "%s" show v0.4.29:%s 2>nul', root, path))
    local t = h and h:read('*a') or ''
    if h then h:close() end
    return t
end

local function between(text, from, to)
    local a = text:find(from, 1, true)
    if not a then return nil end
    local b = text:find(to, a + #from, true)
    return b and text:sub(a, b - 1) or nil
end

local mine = readAll(root .. '/modules/custom/lua/bots.lua')
local release = gitShow('modules/custom/lua/bots.lua')
if release ~= '' then
    local relInvite = between(release, "    elseif action == 'invite' then\n", "    elseif action == 'say' then")
    local myInvite = between(mine, "    elseif action == 'invite' then\n", "    elseif action == 'say' then")
    check(relInvite ~= nil and relInvite == myInvite, 'switch off: !bots invite is the release\'s, unchanged')
    local relFriends = between(release, "        for _, text in ipairs(friends.report(player)) do", "    elseif action == 'dialogue' then")
    local myFriends = between(mine, "        for _, text in ipairs(friends.report(player)) do", "    elseif action == 'dialogue' then")
    check(relFriends ~= nil and relFriends == myFriends, 'switch off: !bots friends (and friends panel) is the release\'s report')
    local relUsage = release:match("tell%(player, 'Usage: !bots %[list[^\n]*")
    check(relUsage ~= nil and mine:find(relUsage, 1, true) ~= nil, 'switch off: the !bots usage line is the release\'s (no befriend in it)')
else
    io.write('note: v0.4.29 not readable here: the release comparison was skipped\n')
end
check(mine:find("elseif action == 'invite' and friends and plansOn(player) then", 1, true) ~= nil, 'the new Invite only on the plans path')
check(mine:find("elseif action == 'befriend' and friends and plansOn(player) then", 1, true) ~= nil, 'befriend only on the plans path (else the usage, as an unknown word)')
check(mine:find("if string.lower(a1 or '') == 'panel' and plansOn(player) then", 1, true) ~= nil, 'friends panel only on the plans path')
-- (2026-12-16, review) every way out of a join reports back to the plan's line-up (alliance_form.lua F.joinEnded), never a clock
local joinBody = between(mine, 'local function joinAskedParty(bot, from, after)\n', '\nif tele then')
check(joinBody ~= nil and joinBody:find("joinEnded(id, playerId, true)", 1, true) ~= nil and joinBody:find("joinEnded(id, playerId, false, 'it could not join')", 1, true) ~= nil and
    joinBody:find("joinEnded(id, playerId, false, 'your party was full')", 1, true) ~= nil and joinBody:find("joinEnded(id, playerId, false, 'you left the area')", 1, true) ~= nil,
    'joinAskedParty: joined, gave up, a full party and the player gone each report the end')
-- (glue) the line-up's add to party 1 invites a bot player through the Friends tab's path (alliance_form.lua comeOver)
local exported = between(mine, '    xi.bots.invite = function(player, name)\n', '\n    end\n')
check(exported ~= nil and exported:find('if not plansOn(player) then', 1, true) ~= nil and
    exported:find('local ok, why = friends.invite(player, name, tell, wakeBeside)', 1, true) ~= nil, 'xi.bots.invite: the Friends tab\'s Invite, plans only')

-- the helpers: S1's xi.squad.plansOn when it is there, else the switch (squad_recruits.lua R.plansOn; bots.lua asks it)
local function helperOf(text, tag)
    local body = between(text, 'local function plansOn(player)\n', '\nend\n')
    local env = { xi = { squad = {} }, rawget = rawget, type = type }
    env.xi.v2 = { party = setmetatable({}, { __index = function(_, k) return env.xi.squad[k] end }) }
    local chunk = assert(loadstring(string.format('%s\nend\nreturn plansOn', body), tag))
    setfenv(chunk, env)
    return chunk(), env
end

local recruitsPlansOn, renv = helperOf(readAll(root .. '/modules/custom/lua/squad_recruits.lua'), '=squad_recruits plansOn')
local botsPlansOn, benv = helperOf(mine, '=bots plansOn')
benv.xi.recruits = { plansOn = recruitsPlansOn }
benv.xi.squad = renv.xi.squad
renv.xi.squad.alliancesOn = function() return false end
check(recruitsPlansOn({}) == false and botsPlansOn({}) == false, 'helper: switch off, no plansOn yet: off')
renv.xi.squad.alliancesOn = function() return true end
check(recruitsPlansOn({}) == true and botsPlansOn({}) == true, 'helper: switch on, no plansOn yet: on')
renv.xi.squad.plansOn = function() return false end
check(recruitsPlansOn({}) == false and botsPlansOn({}) == false, 'helper: S1\'s plansOn decides once it is there (a Classic player: off)')
benv.xi.recruits = nil
check(botsPlansOn({}) == true, 'helper: bots.lua without the recruits file: the switch alone')

-- (2026-12-18, Discord Tetsu "Squad Chat OFF Sends Tells After Trade") a gift: a free bot thanks you by tell; a
-- squadmate's body sends no tell (its squad answers in party chat) and gets no friendship points
do
    local giftFree = addBot(17000081, 'Giftee', {})
    local giftBody = addBot(17000082, 'Bodyone', {})
    recruitOwner[17000082] = 100
    timers, tells = {}, {}
    F.onGift(giftBody, 'Sprinkles')
    runTimers()
    check(#tells == 0 and (giftBody.vars['[BotF]Sprinkles'] or 0) == 0, 'gift to a squad body: no tell, no points')
    F.onGift(giftFree, 'Sprinkles')
    runTimers()
    check(#tells == 1 and tells[1].id == 17000081 and (giftFree.vars['[BotF]Sprinkles'] or 0) == 2, 'gift to a free bot: a thank-you tell and 2 points')
    recruitOwner[17000082] = nil
end

print = realPrint
print(string.format('test_bots_friends_panel: %d passed, %d failed', passed, failed))
if failed > 0 then os.exit(1) end
