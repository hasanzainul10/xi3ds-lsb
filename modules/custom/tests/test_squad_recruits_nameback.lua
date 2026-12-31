-- (2026-12-16) A squad mate's character that got a letter under v0.4.27 to v0.4.29 ("Miraa" for its squad mate Mira) takes
-- its squad mate's own name back, with the launcher's Squadmates on New only, just before a called character logs in
-- (squad_recruits.lua R.nameBack, from the recruits' pass). The real squad_recruits.lua, bots_born.lua and bots_story.lua
-- with stand-ins for the map server: the name free, held by a bot that gives way, held by a holder that does not, the
-- 15-letter name, a failed rename undone whole, out now versus logged out, Classic and 0, a squad mate renamed on purpose,
-- told once, two squad mates at once, the player's own bot friend, and the conversion check's line.
--   luajit test_squad_recruits_nameback.lua <server root>     (from the server root: bots_story.txt is backed up and put back)
local SERVER = assert(arg[1], 'usage: test_squad_recruits_nameback.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function has(text, needle) return tostring(text):find(needle, 1, true) ~= nil end
local function slurp(p) local f = io.open(p, 'rb'); if not f then return nil end; local s = f:read('*a'); f:close(); return s end
local function put(p, s) local f = assert(io.open(p, 'wb')); f:write(s); f:close() end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end
local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_squad_recruits_nameback_state.lua'
local RENAMES = tmp .. '/test_squad_recruits_nameback_renames.txt'
local STORY = 'modules/custom/lua/bots_story.txt'
local storyBefore = slurp(STORY)
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp', RENAMES }) do os.remove(p) end
put(STORY, '')

-- the map server: bots, their char vars, who is online, parties, real players' names
local bots, vars, online, parties, renamesTried, logins, triedIds = {}, {}, {}, {}, {}, {}, {}
local function triedSince(id, from)
    for i = from + 1, #triedIds do
        if triedIds[i] == id then return true end
    end
    return false
end
local realNames, renameFailsTo, hidden = {}, {}, {}
BotIsBot = function(id) return id >= 16000000 end
BotList = function()
    local out = {}
    for id, b in pairs(bots) do out[id] = { name = b.name, online = online[id] == true } end
    return out
end
local friendRows = {}
BotRename = function(id, name)
    renamesTried[#renamesTried + 1] = name
    triedIds[#triedIds + 1] = id
    if renameFailsTo[name] then return false, renameFailsTo[name] end
    if online[id] then return false, 'it is online' end
    if realNames[string.lower(name)] then return false, 'that name is taken' end
    for other, b in pairs(bots) do
        if other ~= id and string.lower(b.name) == string.lower(name) then return false, 'that name is taken' end
    end
    bots[id].name = name
    for _, row in ipairs(friendRows) do
        if row.bot == id then row.name = name end
    end
    return true, 'renamed'
end
BotNameTaken = function(name)
    if realNames[string.lower(name)] then return true end
    for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return true end end
    return false
end
BotLogout = function(id) online[id] = nil end
BotLogin = function(id) logins[#logins + 1] = id; return true end -- (stays offline in the stand-in: the pass is what is tested)
BotJoinParty = function() return true end
BotPlace = function() return true end
BotCreateSquad = function() return 0, 'not in this test' end
GetCharVar = function(id, k) return (vars[id] or {})[k] or 0 end
SetCharVar = function(id, k, v) vars[id] = vars[id] or {}; vars[id][k] = (v ~= 0) and v or nil end
local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
SetServerVariable = function(k, v) serverVars[k] = v end
local players = {}
local function entity(id)
    return {
        getID = function() return id end,
        getName = function() return bots[id] and bots[id].name or 'Real' end,
        getCharVar = function(_, k) return GetCharVar(id, k) end,
        getParty = function() return parties[id] or {} end,
    }
end
GetPlayerByID = function(id)
    if players[id] then return players[id] end
    return (online[id] and not hidden[id]) and entity(id) or nil
end
GetPlayerByName = function() return nil end

local mates = {}
function GetSquad(charid)
    local out = {}
    for id, m in pairs(mates) do
        if m.charid == charid then
            out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race or 1, face = 1, mjob = 1, sjob = 0, nation = 0, jobs = {} }
        end
    end
    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end
function SetSquadJob() end

package.preload['modules/module_utils'] = function()
    Module = { new = function(_, name) return setmetatable({ name = name }, { __index = function() return function() end end }) end }
    return true
end
local friendBots = {}
package.preload['modules/custom/lua/bots_friends'] = function()
    return {
        isFriendBot = function(id) return friendBots[id] ~= nil end,
        friendsOf = function(id) return friendBots[id] or {} end,
        botsOf = function(name)
            local out = {}
            for id, list in pairs(friendBots) do
                for _, n in ipairs(list) do if n == name then out[#out + 1] = id end end
            end
            table.sort(out)
            return out
        end,
    }
end
package.preload['modules/custom/lua/bots_life'] = function()
    return { logOut = function(id) BotLogout(id) end }
end

xi = { recruits = { STATE_PATH = STATE, RENAMES_PATH = RENAMES }, squad = { MAX_SLOTS = 18 }, settings = { main = { SQUAD_BODIES = 2 } } }
xi.v2 = { pace = { beside = function() return 1, 0, 1 end } } -- (custom/v2/pace.lua: a free place beside its owner)
dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
local R = xi.recruits
local BORN = require('modules/custom/lua/bots_born')

local function newPlayer(id, name)
    local pv, told = {}, {}
    local p = {
        vars = pv, told = told,
        getID = function() return id end,
        getName = function() return name end,
        getGMLevel = function() return 0 end,
        getCharVar = function(_, k) return pv[k] or 0 end,
        getCharVarsWithPrefix = function(_, prefix)
            local out = {}
            for k, v in pairs(pv) do if k:sub(1, #prefix) == prefix then out[k] = v end end
            return out
        end,
        setCharVar = function(_, k, v) pv[k] = (v ~= 0) and v or nil end,
        printToPlayer = function(_, text) told[#told + 1] = text end,
        getPartyWithTrusts = function() return {} end,
        isInMogHouse = function() return false end,
        getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end,
        getZoneID = function() return 100 end,
    }
    players[id] = p
    return p
end
local function clear(p) for i = #p.told, 1, -1 do p.told[i] = nil end end
local function toldText(p) return table.concat(p.told, '\n') end

-- a squad mate's character made under v0.4.29: entry as enlist writes it, called (out = 1), offline
local st = R.loadState()
local function character(id, name, owner, mateId, mateName)
    bots[id] = { name = name }
    st[id] = { owner = owner, at = 1, out = 1, name = name, mj = 1, ml = 10, sj = 0, sl = 0, ws = {}, mate = mateId, built = 1,
        off = 0, snap = '', g = 0, seen = os.time(), on = 'x', mn = mateName, lk = 257 }
end
local T = os.time()
local function pass()
    T = T + 100 -- (past every wait: R.LOGIN_EVERY, R.TICK_EVERY)
    R.tick(T)
end
local function errors()
    local out = {}
    for _, l in ipairs(logs) do
        if has(l, 'its own name:') or has(l, 'attempt to') or has(l, 'stack traceback') then out[#out + 1] = l end
    end
    return out
end

-- 1. the name is free: the character takes it at its next log in, the player is told once
local p = newPlayer(22, 'Player')
p.vars[R.BODY_VAR] = 2
mates[1] = { charid = 22, slot = 1, name = 'Mira' }
character(16000101, 'Miraa', 22, 1, 'Mira')
R.saveState()
pass()
check(bots[16000101].name == 'Mira' and st[16000101].name == 'Mira', 'free: Miraa is Mira again: ' .. tostring(bots[16000101].name))
check(logins[#logins] == 16000101, '... renamed just before its log in')
check(toldText(p) == '[Recruit] Mira has its own name again (it was Miraa).', 'told: ' .. toldText(p))
local saved = GetSquadBodies()[16000101]
check(saved and saved.name == 'Mira', '... and the saved ownership row has the new name')
local tried = #triedIds
pass()
check(#p.told == 1 and #triedIds == tried, 'a second pass does nothing and says nothing')

-- 2. a bot player of the world holds the name: it gives way (a name no character has: not the lettered one), then the
-- character takes the name
mates[2] = { charid = 22, slot = 2, name = 'Ayame' }
bots[16000201] = { name = 'Ayame' }
online[16000201] = true
character(16000102, 'Ayamea', 22, 2, 'Ayame')
clear(p)
pass()
check(bots[16000102].name == 'Ayame' and bots[16000201].name == 'Ayameo', 'gives way: the squad mate Ayame, the bot Ayameo: ' .. tostring(bots[16000201].name))
check(not online[16000201], '... the bot was logged out first, as for a new character')
check(BORN.of(entity(16000201)) == 'Ayame', '... its birth name kept')
check(has(slurp(RENAMES) or '', '\t16000201\tAyame\tAyameo\t'), '... its record line for the chat memory')
check(GetCharVar(16000201, R.RENAMED_VAR) > 0 and GetServerVariable(R.SEQ_VAR) > 0, '... marked renamed, its friends hear of it at log in')
check(toldText(p) == '[Recruit] Ayame has its own name again (it was Ayamea). The bot player Ayame goes by Ayameo now.', 'told: ' .. toldText(p))
pass()
check(#p.told == 1, '... once')

-- 3. holders that keep the name: nothing changes, nothing is said; tried again at each log in, logged once
mates[3] = { charid = 22, slot = 3, name = 'Realname' }
realNames['realname'] = true
character(16000103, 'Realnamea', 22, 3, 'Realname')
mates[4] = { charid = 22, slot = 4, name = 'Zeid' }
bots[16000204] = { name = 'Zeid' }
st[16000204] = { owner = 30, at = 1, out = 0, name = 'Zeid', ws = {}, mate = 77, built = 1, off = 0, snap = '', mn = 'Zeid', lk = 1 }
character(16000104, 'Zeida', 22, 4, 'Zeid')
mates[5] = { charid = 22, slot = 5, name = 'Lion' }
bots[16000205] = { name = 'Lion' }
st[16000205] = { owner = 31, at = 1, out = 0, name = 'Lion', ws = {}, mate = 88, built = 1, off = 0, snap = '', rec = 1 }
character(16000105, 'Liona', 22, 5, 'Lion')
mates[6] = { charid = 22, slot = 6, name = 'Nanaa' }
bots[16000206] = { name = 'Nanaa' }
online[16000206] = true
parties[16000206] = { entity(16000206), { getID = function() return 50 end, getName = function() return 'Someone' end } }
character(16000106, 'Nanaaa', 22, 6, 'Nanaa')
clear(p)
local mark = #logs
pass()
pass()
check(bots[16000103].name == 'Realnamea', 'a real player\'s character has the name: Realnamea stays')
check(bots[16000104].name == 'Zeida' and bots[16000204].name == 'Zeid', 'another player\'s squad mate has it: Zeida stays')
check(bots[16000105].name == 'Liona' and bots[16000205].name == 'Lion', 'somebody\'s recruit has it: Liona stays')
check(bots[16000106].name == 'Nanaaa' and bots[16000206].name == 'Nanaa' and online[16000206], 'a bot in a real player\'s party: both stay, the bot still online')
check(#p.told == 0, 'the player is told nothing: ' .. toldText(p))
local said = {}
for i = mark + 1, #logs do
    if has(logs[i], 'keeps its name for now') then said[#said + 1] = logs[i] end
end
check(#said == 4, 'the log says why once per character over two passes: ' .. #said)
check(has(table.concat(said, '\n'), 'Nanaaa keeps its name for now, not Nanaa: the bot player Nanaa cannot give way now (it is in Someone\'s party)'), '... and why: ' .. table.concat(said, ' | '))
-- the party breaks up: at the next log in the bot gives way
parties[16000206] = nil
pass()
check(bots[16000106].name == 'Nanaa' and bots[16000206].name == 'Nanaao', 'out of the real party: the bot gives way at the next log in: ' .. bots[16000206].name)
-- (Nanaaa is a lettered form of Nanaa; the bot's new name skips the names characters have)

-- 4. the 15-letter name: its last letter was replaced
mates[7] = { charid = 22, slot = 7, name = 'Abcdefghijklmno' }
character(16000107, 'Abcdefghijklmna', 22, 7, 'Abcdefghijklmno')
clear(p)
pass()
check(bots[16000107].name == 'Abcdefghijklmno', '15 letters: Abcdefghijklmna is Abcdefghijklmno again')
check(R.letteredFrom('Abcdefghijklmne', 'Abcdefghijklmna') == 'Abcdefghijklmna' and R.letteredFrom('Abcdefghijklmnaa', 'Abcdefghijklmna') == nil,
    '... the form is the 15-letter one, never a 16-letter name')

-- 5. the character's own rename fails after the bot gave way: the bot's rename is undone whole
mates[8] = { charid = 22, slot = 8, name = 'Joachim' }
bots[16000208] = { name = 'Joachim' }
friendBots[16000208] = { 'Player' }
friendRows[#friendRows + 1] = { acc = 7, bot = 16000208, name = 'Joachim', pending = 0 }
character(16000108, 'Joachima', 22, 8, 'Joachim')
renameFailsTo = { Joachim = 'the database said no' } -- (the bot's way back is the same name: allowed once it is the bot's)
local realRename = BotRename
BotRename = function(id, name)
    if id == 16000108 and name == 'Joachim' then
        renamesTried[#renamesTried + 1] = name
        triedIds[#triedIds + 1] = id
        return false, 'the database said no'
    end
    renameFailsTo = {}
    return realRename(id, name)
end
clear(p)
pass()
BotRename = realRename
check(bots[16000108].name == 'Joachima' and bots[16000208].name == 'Joachim', 'the character could not be renamed: the bot has its name back, the character keeps Joachima')
check(friendRows[#friendRows].name == 'Joachim' and GetCharVar(16000208, BORN.VARS[1]) == 0 and GetCharVar(16000208, R.RENAMED_VAR) == 0,
    '... its friend row, no birth name pinned, not marked renamed')
local rec = slurp(RENAMES) or ''
check(has(rec, '\t16000208\tJoachim\tJoachimo\t') and has(rec, '\t16000208\tJoachimo\tJoachim\t'), '... the record has the way back for its chat memory')
check(#p.told == 0 and R.friendNotice(p) == 0, '... and the player is told nothing')
pass()
check(bots[16000108].name == 'Joachim' and bots[16000208].name == 'Joachimo', 'at the next log in it works: Joachim, the friend Joachimo')
check(toldText(p) == '[Recruit] Joachim has its own name again (it was Joachima). Your friend Joachim goes by Joachimo now (same friend, same memories).',
    'the player\'s own bot friend: the courtesy line: ' .. toldText(p))
check(R.friendNotice(p) == 0, '... not told again at the next log in')

-- 6. out now versus logged out: a character that is online (here between two areas) is not renamed; sent home it is not
-- renamed either (not logging in); called again, it is, before its log in
mates[9] = { charid = 22, slot = 9, name = 'Kuyin' }
character(16000109, 'Kuyina', 22, 9, 'Kuyin')
online[16000109], hidden[16000109] = true, true
local before = #triedIds
pass()
check(bots[16000109].name == 'Kuyina' and not triedSince(16000109, before), 'online: never renamed under the player')
online[16000109], hidden[16000109] = nil, nil
st[16000109].out = 0
pass()
check(bots[16000109].name == 'Kuyina' and not triedSince(16000109, before), 'sent home (offline, not called): nothing yet')
st[16000109].out = 1
pass()
check(bots[16000109].name == 'Kuyin', 'called again: Kuyin before its log in')

-- 7. Old launcher settings no longer block V2 name recovery.
mates[10] = { charid = 22, slot = 10, name = 'Tenzen' }
character(16000110, 'Tenzena', 22, 10, 'Tenzen')
before = #triedIds
clear(p)
for _, setting in ipairs({ 1, 0 }) do
    xi.settings.main.SQUAD_BODIES = setting
    st[16000110].out = 1
    pass()
    check(bots[16000110].name == 'Tenzen', 'name recovery under setting ' .. setting)
end
local tries = 0
for i = before + 1, #triedIds do
    if triedIds[i] == 16000110 then tries = tries + 1 end
end
check(tries == 1, 'the name is recovered once: ' .. tries)
R.conversionCheck(p)
check(has(toldText(p), 'Tenzen: has its character already.'), 'the preview sees the recovered name: ' .. toldText(p))
xi.settings.main.SQUAD_BODIES = 2

-- 8. a squad mate renamed on purpose to "Mikaa" whose character is "Mikaa": its own name, nothing to put right
mates[11] = { charid = 22, slot = 11, name = 'Mikaa' }
bots[16000211] = { name = 'Mika' }
character(16000111, 'Mikaa', 22, 11, 'Mikaa')
before = #triedIds
clear(p)
pass()
check(bots[16000111].name == 'Mikaa' and bots[16000211].name == 'Mika' and not triedSince(16000111, before) and not triedSince(16000211, before) and #p.told == 0, 'Mikaa stays Mikaa')
-- a card renamed since (the entry still says the old name): not this pass's work
mates[12] = { charid = 22, slot = 12, name = 'Selhteus' }
character(16000112, 'Prishea', 22, 12, 'Prishe')
before = #triedIds
pass()
check(bots[16000112].name == 'Prishea' and not triedSince(16000112, before), 'a card renamed since: never "Prishe" (its new name is R.followRename\'s work at its next call): ' .. bots[16000112].name)

-- 9. two squad mates of one player whose names two bots hold: both in one pass
mates[13] = { charid = 22, slot = 13, name = 'Iroha' }
mates[14] = { charid = 22, slot = 14, name = 'Arciela' }
bots[16000213] = { name = 'Iroha' }
bots[16000214] = { name = 'Arciela' }
character(16000113, 'Irohaa', 22, 13, 'Iroha')
character(16000114, 'Arcielaa', 22, 14, 'Arciela')
clear(p)
pass()
check(bots[16000113].name == 'Iroha' and bots[16000114].name == 'Arciela', 'both squad mates have their names')
check(bots[16000213].name == 'Irohao' and bots[16000214].name == 'Arcielao', 'both bots gave way: ' .. bots[16000213].name .. ', ' .. bots[16000214].name)
check(#p.told == 2, 'told once each: ' .. toldText(p))

-- 10. the conversion check says it before it happens, and why not when a holder keeps the name
mates[15] = { charid = 22, slot = 15, name = 'Lilisette' }
bots[16000215] = { name = 'Lilisette' }
character(16000115, 'Lilisettea', 22, 15, 'Lilisette')
clear(p)
R.conversionCheck(p)
local check10 = toldText(p)
check(has(check10, 'Lilisette: has its character, called Lilisettea: it takes its own name Lilisette the next time it logs in.'), 'the check, a bot that gives way: ' .. check10)
check(has(check10, 'Zeid: has its character, called Zeida: it keeps that name for now (the name is held by another player\'s squad mate); it takes Zeid at a later log in once it can.'), 'the check, a holder that keeps it')
check(has(check10, 'Mira: has its character already.'), 'the check, its own name: as before')
check(bots[16000215].name == 'Lilisette', '... the check renames nobody')

-- 10b. (2026-12-21, Discord Rambo Commando) made again after its first one was deleted, and called with an "a" since: the
-- deleted one's character gives way at the next log in
mates[17] = { charid = 22, slot = 17, name = 'Sheila' }
character(16000217, 'Sheila', 22, 917, 'Sheila')
st[16000217].out, st[16000217].off = 0, 1
character(16000117, 'Sheilaa', 22, 17, 'Sheila')
clear(p)
pass()
check(bots[16000117].name == 'Sheila' and bots[16000217].name == 'Sheilao', 'the deleted one gives way: Sheila, ' .. bots[16000217].name)
check(has(toldText(p), 'Sheila has its own name again (it was Sheilaa). The character of the deleted squad mate goes by Sheilao now.'), 'told: ' .. toldText(p))
clear(p)
pass()
check(bots[16000117].name == 'Sheila' and #p.told == 0, '... once')

-- 10c. (2026-12-23, Discord Blastinrails "Squad Names some gain +a": a second character's squad with the names of the
-- first one's, every one called with an "a", and deleting the first squad's cards did not help) what holds the name is
-- left behind by another character: the tables say so (bots.cpp BotLeftBehind), and it gives way at the next log in
local deletedInGame = {}
BotLeftBehind = function(owner, mate)
    if owner < 61 or owner > 63 then return 0 end -- (the earlier cases stay as they were)
    if deletedInGame[owner] then return 1 end
    if mate == 0 then return 0 end
    return (mates[mate] ~= nil and mates[mate].charid == owner) and 0 or 2
end
local pb = newPlayer(60, 'Blast')
pb.vars[R.BODY_VAR] = 2
local function others(id, name, owner, mateId)
    bots[id] = { name = name }
    st[id] = { owner = owner, at = 1, out = 0, name = name, ws = {}, mate = mateId, built = 1, off = 0, snap = '', g = 0, on = 'First', mn = name, lk = 257 }
end
-- another character that is still there deleted its cards (all of them: its squad reads as empty)
mates[601] = { charid = 60, slot = 1, name = 'Zazarg' }
others(16000611, 'Zazarg', 61, 701)
character(16000601, 'Zazarga', 60, 601, 'Zazarg')
-- another character deleted in the game: its row keeps its own name, its cards stay
deletedInGame[62] = true
mates[702] = { charid = 62, slot = 1, name = 'Hopaq' }
mates[602] = { charid = 60, slot = 2, name = 'Hopaq' }
others(16000612, 'Hopaq', 62, 702)
character(16000602, 'Hopaqa', 60, 602, 'Hopaq')
-- another character that still has the card keeps the name
mates[703] = { charid = 63, slot = 1, name = 'Tohka' }
mates[603] = { charid = 60, slot = 3, name = 'Tohka' }
others(16000613, 'Tohka', 63, 703)
character(16000603, 'Tohkaa', 60, 603, 'Tohka')
R.saveState()
pass()
check(bots[16000601].name == 'Zazarg' and bots[16000611].name == 'Zazargo', 'a card another character deleted: Zazarg again, the old one ' .. bots[16000611].name)
check(bots[16000602].name == 'Hopaq' and bots[16000612].name == 'Hopaqo', 'a character deleted in the game: Hopaq again, the old one ' .. bots[16000612].name)
check(bots[16000603].name == 'Tohkaa' and bots[16000613].name == 'Tohka', 'another character with its card: both as they were')
check(has(toldText(pb), 'Zazarg has its own name again (it was Zazarga). The character of the deleted squad mate goes by Zazargo now.') and
    has(toldText(pb), 'Hopaq has its own name again (it was Hopaqa). The character of the deleted squad mate goes by Hopaqo now.') and
    not has(toldText(pb), 'Tohka'), 'told of the two: ' .. toldText(pb))
clear(pb)
pass()
check(#pb.told == 0 and bots[16000601].name == 'Zazarg' and bots[16000602].name == 'Hopaq', '... once')
BotLeftBehind = nil

-- 11. called directly (no pcall): no error is swallowed anywhere
character(16000116, 'Cida', 22, 16, 'Cid')
mates[16] = { charid = 22, slot = 16, name = 'Cid' }
check(R.nameBack(16000116, st[16000116], p, nil, nil) == true and bots[16000116].name == 'Cid', 'R.nameBack without a run table')
check(#errors() == 0, 'no error in any pass: ' .. table.concat(errors(), ' | '))

if storyBefore then put(STORY, storyBefore) else os.remove(STORY) end
for _, p2 in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp', RENAMES }) do os.remove(p2) end
io.write(string.format('test_squad_recruits_nameback: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
