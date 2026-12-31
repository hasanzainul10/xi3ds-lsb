-- Retiring V1. Old launcher values, per-player choices and commands cannot restore Trust squads.
-- Real squad_recruits.lua with stand-ins for the map server. Also test migration notices, name checks and relogs.
--   luajit test_squad_recruits_bodies.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_recruits_bodies.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function has(text, needle) return tostring(text):find(needle, 1, true) ~= nil end

print = function() end
local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_squad_recruits_bodies_state.lua'
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end

-- the squad tables: mates[id] = { charid, slot, name, race, face, mjob, sjob }
local mates = {}
function GetSquad(charid)
    local out = {}
    for id, m in pairs(mates) do
        if m.charid == charid then
            out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race, face = m.face, mjob = m.mjob, sjob = m.sjob, jobs = {} }
        end
    end

    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end
function SetSquadJob() end
function SaveSquadMate() return 1 end

local bots = {}
BotIsBot = function(id) return id >= 16000000 end
BotList = function() return bots end
BotJoinParty = function() return true end
BotLogin = function() return true end
BotLogout = function() return true end
local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
SetServerVariable = function(k, v) serverVars[k] = v end

local function newPlayer(id, name, gm)
    local vars, told, timers = {}, {}, {}
    return {
        vars = vars, told = told, timers = timers,
        getID = function() return id end,
        getName = function() return name end,
        getGMLevel = function() return gm and 5 or 0 end,
        getCharVar = function(_, k) return vars[k] or 0 end,
        setCharVar = function(_, k, v) vars[k] = (v ~= 0) and v or nil end,
        printToPlayer = function(_, text) told[#told + 1] = text end,
        getPartyWithTrusts = function() return {} end,
        timer = function(self, _ms, fn) timers[#timers + 1] = function() fn(self) end end,
    }
end

local override = {}
package.preload['modules/module_utils'] = function()
    Module = { new = function(_, name)
        return setmetatable({ name = name, addOverride = function(_, path, fn) override[path] = fn end }, { __index = function() return function() end end })
    end }
    return true
end

-- a bot friend (bots_friends.lua F.isFriendBot)
local friendBots = {}
package.preload['modules/custom/lua/bots_friends'] = function()
    return { isFriendBot = function(id) return friendBots[id] ~= nil end, friendsOf = function(id) return friendBots[id] or {} end,
        botsOf = function() return {} end }
end

xi = { recruits = { STATE_PATH = STATE }, squad = { MAX_SLOTS = 18 }, settings = { main = {} } }
dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
local R = xi.recruits
local function setting(v) xi.settings.main.SQUAD_BODIES = v end
local function told(p) return table.concat(p.told, '\n') end

-- 1. Every combination of old settings resolves to V2, including a missing settings entry.
local p = newPlayer(21, 'Owner')
for _, world in ipairs({ false, 0, 1, 2, -1 }) do
    setting(world or nil)
    for _, choice in ipairs({ false, 1, 2 }) do
        p.vars[R.BODY_VAR] = choice or nil
        for _, converted in ipairs({ 0, 1 }) do
            serverVars[R.CONVERT_VAR] = converted
            local mode, chosen = R.bodyMode(p)
            check(R.worldBodies() == 'new' and mode == 'new' and chosen == true and R.newBodies(p),
                string.format('world %s, saved choice %s, conversion %d', tostring(world), tostring(choice), converted))
            check(p.vars[R.BODY_VAR] == (choice or nil), 'the saved choice is untouched')
        end
    end
end
serverVars[R.CONVERT_VAR] = nil

-- 2. An older addon cannot reactivate the body selector.
p.vars[R.BODY_VAR] = 1
setting(0)
for _, want in ipairs({ 'classic', 'new', '' }) do
    check(R.setBodyMode(p, want) == false and p.vars[R.BODY_VAR] == 1, 'retired body command: ' .. want)
    check(has(p.told[#p.told], 'V2') and not has(p.told[#p.told], 'Rules > Squad'), 'V2 explanation: ' .. told(p))
end

-- 3. Old administrative commands are inert, even on a world previously set to Classic.
setting(1)
local gm = newPlayer(26, 'Gm', true)
for _, action in ipairs({ 'on', 'off', 'undo' }) do
    R.command(gm, 'conversion', action)
    check(serverVars[R.CONVERT_VAR] == nil and has(gm.told[#gm.told], 'V2'), 'retired conversion command: ' .. action)
end

-- 4. who holds a name, and what the check says
local st = R.loadState()
bots[16000001] = { name = 'Ayame' }    -- a bot player of the world
bots[16000002] = { name = 'Kupipi' }   -- a bot friend
bots[16000003] = { name = 'Lion' }     -- someone's recruit
bots[16000004] = { name = 'Zeid' }     -- another player's squad mate's character
friendBots[16000002] = { 'Player' }
st[16000003] = { owner = 30, at = 1, out = 0, name = 'Lion', ws = {}, mate = 0, built = 1, off = 0, snap = '' }
st[16000004] = { owner = 30, at = 1, out = 0, name = 'Zeid', ws = {}, mate = 77, built = 1, off = 0, snap = '' }
R.saveState()
check(R.nameHolder('Ayame', bots, st) == 'bot', 'a bot player of the world')
check(R.nameHolder('kupipi', bots, st) == 'friend', 'a bot friend (case does not matter)')
check(R.nameHolder('Lion', bots, st) == 'recruit', 'a recruited bot player')
check(R.nameHolder('Zeid', bots, st) == 'squadmate', 'another player\'s squad mate')
check(R.nameHolder('Nanaa', bots, st) == nil, 'a free name')
check(R.nameHolder('Zeid', bots, st, 30) == 'yours', 'seen by its owner: another character of its own squad')

local q = newPlayer(22, 'Player')
mates[1] = { charid = 22, slot = 1, name = 'Ayame', race = 2, face = 1, mjob = 3, sjob = 0 }
mates[2] = { charid = 22, slot = 2, name = 'Kupipi', race = 7, face = 0, mjob = 3, sjob = 0 }
mates[3] = { charid = 22, slot = 3, name = 'Lion', race = 2, face = 1, mjob = 6, sjob = 0 }
mates[4] = { charid = 22, slot = 4, name = 'Zeid', race = 8, face = 1, mjob = 8, sjob = 0 }
mates[5] = { charid = 22, slot = 5, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
setting(2)
local n, clashes = R.conversionCheck(q)
check(n == 5 and #clashes == 4, 'five squad mates, four names held: ' .. tostring(n) .. ' ' .. tostring(#clashes))
local text = told(q)
-- (a bot player of the world gives way only where the map server can rename: test_squad_recruits_giveway.lua)
check(has(text, 'Ayame: gets its character the first time you call it (the name Ayame is held by a bot player of this world (this map server cannot rename a character): its character will be called Ayamea, the card keeps Ayame)'),
    'Ayame: the holder and the name it gets: ' .. text)
check(has(text, 'held by your bot friend (this map server cannot rename a character): its character will be called Kupipia'), 'Kupipi: your bot friend, on a server that cannot rename')
check(has(text, 'held by a recruited bot player: its character will be called Liona'), 'Lion: a recruit')
check(has(text, 'held by another player\'s squad mate: its character will be called Zeida'), 'Zeid: another squad mate')
check(has(text, 'Nanaa: gets its character the first time you call it.'), 'Nanaa: no clash')
check(has(text, 'Your squad uses V2.'), 'explains V2 even on old world settings: ' .. text)
bots[16000005] = { name = 'Ayamea' }
local _, again = R.conversionCheck(q, true)
check(again[1].as == 'Ayameo', 'the next letter when the first is taken too: ' .. tostring(again[1].as))
bots[16000005] = nil

-- 4b. A preview is not a repair. Missing and conflicting characters must be reported and left alone.
do
    local id = 16000006
    local entry = { owner = 22, mate = 5, mn = 'Other', lk = 257, name = 'Other', out = 0, off = 0, rec = 1 }
    st[id], bots[id] = entry, { name = 'Other' }
    R.conversionCheck(q)
    check(has(told(q), 'Nanaa: needs review because the saved character does not match this card'), 'mismatch is visible')
    check(st[id] == entry and entry.mate == 5 and entry.mn == 'Other' and entry.lk == 257, 'preview preserved conflicting link')
    check(R.callMate(q, GetSquad(22)[5], true) == true and st[id] == entry and entry.mate == 5, 'mismatch blocks the call and keeps the link')
    entry.lk = 7 * 256 + 2
    R.conversionCheck(q)
    check(entry.mn == 'Other', 'a preview does not record a rename')
    bots[id] = nil
    R.conversionCheck(q)
    check(has(told(q), 'Nanaa: needs review because the linked character is missing'), 'missing character is visible')
    check(st[id] == entry and entry.mate == 5 and entry.rec == 1, 'preview kept an unavailable character linked')
    st[id] = nil
end

-- 5. the notice at log in: once, only when the kind changes, and only with squad mates
for i = #q.told, 1, -1 do q.told[i] = nil end
local login = override['xi.player.onGameIn']
check(type(login) == 'function', 'a log in hook')
super = function() return 'ok' end
check(login(q, false, false) == 'ok' and #q.timers == 1, 'login schedules the V2 notice')
q.timers[1]()
text = told(q)
check(has(text, 'Squadmates now use V2.') and has(text, 'first'), 'the first call is explained: ' .. text)
check(has(text, '!recruit conversion check') and not has(text, 'switch back'), 'notice offers a preview, no retired setting')
check(q.vars[R.NOTICE_VAR] == 2, 'marked with the setting told of (2 New)')
local lines = #q.told
check(R.bodiesNotice(q) == false and #q.told == lines, 'never twice')
check(login(q, false, true) == 'ok' and #q.timers == 1, 'a zone change: nothing')
check(login(newPlayer(16000001, 'Ayame'), false, false) == 'ok', 'a bot logging in: nothing (no timer asked)')

local chose = newPlayer(23, 'Chose')
chose.vars[R.BODY_VAR] = 2
mates[11] = { charid = 23, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodiesNotice(chose) == false and #chose.told == 0 and chose.vars[R.NOTICE_VAR] == 2, 'it chose New before: nothing changes, nothing said, marked')
local none = newPlayer(24, 'Nobody')
check(R.bodiesNotice(none) == false and #none.told == 0 and none.vars[R.NOTICE_VAR] == 2, 'no squad mates: nothing said')
setting(1)
local wasNew = newPlayer(27, 'WasNew')
wasNew.vars[R.BODY_VAR] = 2
mates[12] = { charid = 27, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodiesNotice(wasNew) == false and wasNew.vars[R.NOTICE_VAR] == 2, 'old Classic setting cannot announce a downgrade')
local later = newPlayer(31, 'Later')
later.vars[R.NOTICE_VAR] = 1
mates[15] = { charid = 31, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodiesNotice(later) == true and has(told(later), 'Squadmates now use V2.'), 'previous Classic notice gets one upgrade notice')
setting(0)
check(later.vars[R.NOTICE_VAR] == 2 and R.bodiesNotice(later) == false, 'obsolete settings do not repeat the notice')

-- 5b. Era remains V2.
xi.hardcore = { ERA = 6, ERA_LABEL = 'Era mode', mode = function(player) return player:getName() == 'Era' and 6 or 0 end }
setting(1)
local era = newPlayer(30, 'Era')
mates[15] = { charid = 30, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodyMode(era) == 'new' and R.bodiesNotice(era) == false and #era.told == 0, 'Era was already on V2')
check(R.setBodyMode(era, 'classic') == false and has(era.told[#era.told], 'V2'), 'Era still refuses Classic')
R.conversionCheck(era)
check(has(era.told[#era.told], 'V2'), 'conversion check in Era')
xi.hardcore = nil

-- 5c. Existing V2 bodies, including a recruited bot, survive relogs on upgraded worlds.
do
    local saved = { BotLogin, GetPlayerByID, BotPlace, BotLogout, BotLeaveParty, xi.v2, xi.squad.alliancesOn }
    local logins, logouts, left, players, T = {}, {}, {}, {}, os.time()
    BotLogin = function(id) logins[#logins + 1] = id return true end
    BotLogout = function(id) logouts[#logouts + 1] = id bots[id].online = false return true end
    BotLeaveParty = function(id) left[#left + 1] = id players[id].leader = nil end
    BotPlace = function() return true end
    GetPlayerByID = function(id) return players[id] end
    xi.v2 = { pace = { beside = function() return 1, 0, 1 end } }
    xi.squad.alliancesOn = function() return false end
    local function pass(n)
        for _ = 1, n or 1 do T = T + 100 R.tick(T) end
    end
    -- a player who left with both out, and is back; relog: they are still in the world (a quick log in again)
    local function back(id, name, choice, relog)
        for k in pairs(st) do st[k] = nil end
        for k in pairs(mates) do mates[k] = nil end
        logins, logouts, left = {}, {}, {}
        local who = newPlayer(id, name)
        who.isInMogHouse = function() return false end
        who.getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end
        who.getZoneID = function() return 100 end
        who.getParty = function() return players end
        who.vars[R.BODY_VAR] = choice
        players = { [id] = who }
        for i, mateName in ipairs({ 'Nanaa', 'Kupipi' }) do
            local bot, mate = id * 100000 + 16000000 + i, id * 10 + i
            mates[mate] = { charid = id, slot = i, name = mateName, race = 7, face = 2, mjob = 6, sjob = 0 }
            bots[bot] = { name = mateName, online = relog or false }
            st[bot] = { owner = id, at = i, out = 1, name = mateName, mj = 6, ml = 10, sj = 0, sl = 0, ws = {}, mate = mate, rec = i - 1, built = 1, off = 0, snap = '', g = 0,
                seen = T, on = name, mn = mateName, lk = 7 * 256 + 2 }
            players[bot] = relog and { getID = function() return bot end, getName = function() return mateName end, isEngaged = function() return false end, isDead = function() return false end,
                leader = who, getPartyLeader = function(self) return self.leader end, getZoneID = function() return 100 end } or nil
        end
        return who, id * 100000 + 16000001, id * 100000 + 16000002
    end
    local function answer(who, zoning)
        return login(who, false, zoning or false)
    end

    for _, case in ipairs({ { 1, 2 }, { 0, 1 }, { 2, 1 }, { 0, 2 } }) do
        setting(case[1])
        local who, a, b = back(32 + case[1], 'Back', case[2])
        answer(who)
        pass()
        check(#logins == 2 and st[a].out == 1 and st[b].out == 1, 'both come back regardless of previous settings')
        check(st[a].mate == who:getID() * 10 + 1 and st[b].owner == who:getID(), 'same card and ownership')
        R.command(who, 'conversion', 'undo')
        check(st[a] and st[b] and st[b].rec == 1 and mates[st[b].mate], 'legacy undo leaves both cards intact')

        who, a, b = back(36 + case[1], 'Quick', case[2], true)
        answer(who)
        pass(3)
        check(st[a].out == 1 and st[b].out == 1 and #left == 0 and #logouts == 0 and #logins == 0,
            string.format('a quick relog does not eject or double-login either member: %d %d %d %d %d', st[a].out, st[b].out, #left, #logouts, #logins))
        answer(who, true)
        check(st[a].out == 1 and st[b].out == 1, 'zoning does not send anyone home')
    end

    BotLogin, GetPlayerByID, BotPlace, BotLogout, BotLeaveParty, xi.v2, xi.squad.alliancesOn = unpack(saved, 1, 7)
    for k in pairs(st) do st[k] = nil end
    for k in pairs(mates) do mates[k] = nil end
end

-- 6. A failed first call is handled by V2 for every legacy value. No Trust fallback.
local enlisted = {}
R.enlist = function(_, word) enlisted[#enlisted + 1] = word; return false end
local classic = newPlayer(29, 'Classic')
classic.vars[R.BODY_VAR] = 1
mates[14] = { charid = 29, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
local plain = { id = 14, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
for i, world in ipairs({ 0, 1, 2 }) do
    setting(world)
    check(R.callMate(classic, plain) == true and enlisted[i] == '1', 'first call, saved mode ' .. world)
    check(mates[14].name == 'Nanaa' and classic.vars.SQUAD_CALLED_14 == nil, 'failed call preserves card and cooldown')
end

for _, path in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(path) end
io.write(string.format('test_squad_recruits_bodies: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
