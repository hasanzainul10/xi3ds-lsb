-- (2026-12-16) A squad mate's name takes precedence: a bot player of the world that is nobody's friend, nobody's recruit
-- and in no real player's party gives way (squad_recruits.lua R.giveWay); every other holder keeps the name. The real
-- squad_recruits.lua, bots_born.lua and bots_story.lua with stand-ins for the map server: the rename, what it keeps (the
-- birth name the readers hash, its story, the record for its chat memory), a rename that fails, conversion check's words,
-- and the readers unchanged for a bot that was never renamed.
--   luajit test_squad_recruits_giveway.lua <server root>     (from the server root: bots_story.txt is backed up and put back)
local SERVER = assert(arg[1], 'usage: test_squad_recruits_giveway.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function has(text, needle) return tostring(text):find(needle, 1, true) ~= nil end
local function slurp(p) local f = io.open(p, 'rb'); if not f then return nil end; local s = f:read('*a'); f:close(); return s end
local function put(p, s) local f = assert(io.open(p, 'wb')); f:write(s); f:close() end

local logs = {}
print = function(s) logs[#logs + 1] = tostring(s) end
local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_squad_recruits_giveway_state.lua'
local RENAMES = tmp .. '/test_squad_recruits_giveway_renames.txt'
local STORY = 'modules/custom/lua/bots_story.txt'
local storyBefore = slurp(STORY)
local T0 = os.time() - 3600 -- (story lines older than 180 days are dropped when the file is read)
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp', RENAMES }) do os.remove(p) end

-- the map server: bots, their char vars by id, the squad tables
local bots, vars, online, parties, renamesTried, loggedOut = {}, {}, {}, {}, {}, {}
local renameFails, renameFailsTo = nil, nil
BotIsBot = function(id) return id >= 16000000 end
BotList = function()
    local out = {}
    for id, b in pairs(bots) do out[id] = { name = b.name, online = online[id] == true } end
    return out
end
local friendRows = {} -- accounts_friends as the stand-in keeps it: { acc = the player's account, bot = its char id, name, pending }
BotRename = function(id, name)
    renamesTried[#renamesTried + 1] = name
    if renameFails then return false, renameFails end
    if renameFailsTo and renameFailsTo[name] then return false, renameFailsTo[name] end
    if online[id] then return false, 'it is online' end
    for other, b in pairs(bots) do
        if other ~= id and string.lower(b.name) == string.lower(name) then return false, 'that name is taken' end
    end
    bots[id].name = name
    for _, row in ipairs(friendRows) do
        if row.bot == id then row.name = name end -- (bots.cpp BotRename: the rows of its account, in the same step)
    end
    return true, 'renamed'
end
BotLogout = function(id) online[id] = nil end
BotJoinParty = function() return true end
BotLogin = function() return true end
GetCharVar = function(id, k) return (vars[id] or {})[k] or 0 end
local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
SetServerVariable = function(k, v) serverVars[k] = v end
SetCharVar = function(id, k, v) vars[id] = vars[id] or {}; vars[id][k] = (v ~= 0) and v or nil end
local function entity(id)
    return {
        getID = function() return id end,
        getName = function() return bots[id] and bots[id].name or 'Real' end,
        getCharVar = function(_, k) return GetCharVar(id, k) end,
        getParty = function() return parties[id] or {} end,
    }
end
GetPlayerByID = function(id) return online[id] and entity(id) or nil end
GetPlayerByName = function(name)
    for id, b in pairs(bots) do if b.name == name and online[id] then return entity(id) end end
    return nil
end

local mates = {}
function GetSquad(charid)
    local out = {}
    for id, m in pairs(mates) do
        if m.charid == charid then
            out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race, face = m.face, mjob = m.mjob, sjob = m.sjob, nation = 0, jobs = {} }
        end
    end
    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end
function SetSquadJob() end
local made = {}
local realNames, createFails = {}, nil -- (names real players' characters have; a BotCreateSquad that fails for another reason)
BotNameTaken = function(name)
    if realNames[string.lower(name)] then return true end
    for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return true end end
    return false
end
BotCreateSquad = function(name)
    if createFails then return 0, createFails end
    for _, b in pairs(bots) do if string.lower(b.name) == string.lower(name) then return 0, 'that name is taken' end end
    local id = 16000900 + #made + 1
    made[#made + 1] = name
    bots[id] = { name = name }
    return id, ''
end

package.preload['modules/module_utils'] = function()
    Module = { new = function(_, name) return setmetatable({ name = name }, { __index = function() return function() end end }) end }
    return true
end
local friendBots = {} -- [bot id] = { the names of the real players it is friends with }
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
    return { logOut = function(id) loggedOut[#loggedOut + 1] = id; BotLogout(id) end }
end

put(STORY, string.format('%d\tAyame\tgot to level 10\n%d\tOther\tjoined a linkshell\n%d\tAyame\tbecame a Warrior\n', T0 + 1, T0 + 2, T0 + 3))
xi = { recruits = { STATE_PATH = STATE, RENAMES_PATH = RENAMES }, squad = { MAX_SLOTS = 18 }, settings = { main = { SQUAD_BODIES = 2 } } }
dofile(SERVER .. '/modules/custom/tests/squad_body_fixture.lua')
dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
local R = xi.recruits
local BORN = require('modules/custom/lua/bots_born')
local STORYM = require('modules/custom/lua/bots_story')

local function newPlayer(id, name)
    local pv, told = {}, {}
    return {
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
end

-- 1. the birth name: packed and read back; a bot never renamed reads as its name (what every reader hashes)
local sample, seed = {}, 7
local L = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
for i = 1, 300 do
    local n, s = 3 + i % 13, {}
    for j = 1, n do
        seed = (seed * 1103515245 + 12345) % 2147483648
        local k = (j == 1) and (seed % 26 + 1) or (seed % 26 + 27)
        s[j] = L:sub(k, k)
    end
    sample[i] = table.concat(s)
end
local roundTrip, sameUnpinned = true, true
for i, name in ipairs(sample) do
    local p = BORN.pack(name)
    roundTrip = roundTrip and p ~= nil and BORN.unpack(p[1], p[2], p[3]) == name and p[1] < 2147483648
    bots[17000000 + i] = { name = name }
    sameUnpinned = sameUnpinned and BORN.of(entity(17000000 + i)) == name
end
check(roundTrip, '300 names of 3-15 letters are kept and read back exactly')
check(sameUnpinned, 'a bot never renamed: the readers get its own name, as in v0.4.29 (300 names)')
check(BORN.pack('Ab1') == nil and BORN.pack(string.rep('a', 16)) == nil, 'a name that is not 1-15 letters is not packed')
for i = 1, 300 do bots[17000000 + i] = nil end

-- each reader hashes the birth name, and exactly its own name without one (the same text as v0.4.29 then)
local readers = {
    { 'modules/custom/lua/bots_friends.lua', "hash(okBorn and BORN.of(bot) or bot:getName()) % 100" },
    { 'modules/custom/lua/bots_live_jobtalk.lua', "hash(string.format('%s%d%d', okBorn and BORN.of(bot) or bot:getName(), main, window))" },
    { 'modules/custom/lua/bots_live_favorites.lua', "tostring(okBorn and BORN.of(bot) or bot:getName()):gmatch('.')" },
    { 'modules/wedding/lua/wedding_romance.lua', "hash(p.born or p.name) % 100" },
    { 'modules/wedding/lua/wedding_romance.lua', "hash(string.format('%s#%s', p.born or p.name, k))" },
    { 'modules/custom/lua/bots_dialogue.lua', "name = type(bot) == 'string' and BORN.ofName(bot) or BORN.of(bot)" },
}
for _, r in ipairs(readers) do
    local text = slurp(SERVER .. '/' .. r[1]) or ''
    check(has(text, r[2]) and has(text, "pcall(require, 'modules/custom/lua/bots_born')"), r[1] .. ': reads the birth name')
end

-- bots_dialogue D.persona, the real function cut out of the file: the same persona for a sample and after a rename
do
    local src = slurp(SERVER .. '/modules/custom/lua/bots_dialogue.lua')
    local from = assert(src:find('local function hash(s)', 1, true))
    local to = assert(src:find('local function jobName', from, true))
    local personas = {}
    for i = 1, 11 do personas[i] = { id = i } end
    local D = {}
    assert(loadstring('local D, okBorn, BORN, ensure, data = ...\n' .. src:sub(from, to - 1)))(D, true, BORN, function() return true end, { personas = personas })
    local function old(name)
        local h = 7
        for i = 1, #name do h = (h * 31 + name:byte(i)) % 2147483647 end
        return personas[h % #personas + 1]
    end
    local same = true
    for i, name in ipairs(sample) do
        bots[17000000 + i] = { name = name }
        online[17000000 + i] = true
        same = same and D.persona(entity(17000000 + i)) == old(name) and D.persona(name) == old(name)
    end
    check(same, 'persona: the same as v0.4.29 for 300 bots never renamed (by entity and by name)')
    for i = 1, 300 do bots[17000000 + i], online[17000000 + i] = nil, nil end
    bots[16000070] = { name = 'Yoshi' }
    online[16000070] = true
    local before = D.persona(entity(16000070))
    online[16000070] = nil
    BORN.pin(16000070, 'Yoshi')
    bots[16000070].name = 'Yoshia'
    online[16000070] = true
    check(D.persona(entity(16000070)) == before and D.persona('Yoshia') == before, 'persona: a renamed bot keeps its own (by entity and by name)')
    bots[16000070], online[16000070], vars[16000070] = nil, nil, nil
end

-- 2. who gives way: a bot player of the world and a bot friend, out of every real party
local st = R.loadState()
bots[16000001] = { name = 'Ayame' }   -- a bot player of the world: gives way
bots[16000002] = { name = 'Kupipi' }  -- the player's own bot friend: gives way
bots[16000007] = { name = 'Lilisette' } -- another player's bot friend: gives way, that player is told at log in
bots[16000008] = { name = 'Rahal' }   -- another bot friend of that player, never renamed
bots[16000003] = { name = 'Lion' }    -- someone's recruit
bots[16000004] = { name = 'Zeid' }    -- another player's squad mate
bots[16000005] = { name = 'Nanaa' }   -- in a real player's party
bots[16000006] = { name = 'Mihli' }   -- one of the player's own squad
friendBots[16000002] = { 'Player' }
friendBots[16000007] = { 'Other' }
friendBots[16000008] = { 'Other' }
friendRows = { { acc = 1, bot = 16000002, name = 'Kupipi', pending = 0 }, { acc = 2, bot = 16000002, name = 'Kupipi', pending = 1 },
    { acc = 2, bot = 16000007, name = 'Lilisette', pending = 0 }, { acc = 2, bot = 16000008, name = 'Rahal', pending = 0 } }
vars[16000002] = { ['[BotF]Player'] = 31, ['[BotFS]Player'] = 2 } -- (its points and what it knows of you: on the bot, by id)
st[16000003] = { owner = 30, at = 1, out = 0, name = 'Lion', ws = {}, mate = 0, built = 1, off = 0, snap = '' }
st[16000004] = { owner = 30, at = 1, out = 0, name = 'Zeid', ws = {}, mate = 77, built = 1, off = 0, snap = '' }
st[16000006] = { owner = 22, at = 1, out = 0, name = 'Mihli', ws = {}, mate = 99, built = 1, off = 1, snap = '' } -- (its card, below, was renamed)
online[16000005] = true
parties[16000005] = { entity(16000005), { getID = function() return 50 end, getName = function() return 'Someone' end } }
R.saveState()

local q = newPlayer(22, 'Player')
local names = { 'Ayame', 'Kupipi', 'Lion', 'Zeid', 'Nanaa', 'Mihli', 'Lilisette' }
for i, n in ipairs(names) do mates[i] = { charid = 22, slot = i, name = n, race = 2, face = 1, mjob = 3, sjob = 0 } end
mates[99] = { charid = 22, slot = 18, name = 'Renamed', race = 2, face = 1, mjob = 3, sjob = 0 }

-- 3. conversion check, before anything happens
R.conversionCheck(q)
local text = table.concat(q.told, '\n')
check(has(text, 'Ayame: gets its character the first time you call it (Ayame keeps its name; the bot player Ayame becomes Ayamea)'), 'Ayame keeps its name, the bot player becomes Ayamea: ' .. text)
check(has(text, 'Kupipi: gets its character the first time you call it (it keeps its name; your friend Kupipi will go by Kupipia from then on (same friend, same memories))'), 'your friend: said as a courtesy')
check(has(text, 'Lilisette keeps its name; the bot player Lilisette, a friend of Other, becomes Lilisettea (its friends are told)'), 'another player\'s friend')
check(has(text, 'the name Lion is held by a recruited bot player: its character will be called Liona'), 'a recruit keeps its name')
check(has(text, 'the name Zeid is held by another player\'s squad mate: its character will be called Zeida'), 'another player\'s squad mate keeps its name')
check(has(text, 'the name Nanaa is held by a bot player of this world (it is in Someone\'s party): its character will be called Nanaaa'), 'a bot in a real player\'s party keeps its name, and why')
check(has(text, 'the name Mihli is held by another character of your own squad: its character will be called Mihlia'), 'another character of your own squad keeps its name')
check(bots[16000001].name == 'Ayame' and #renamesTried == 0, 'the check renames nobody')

-- 4. the first call: the bot player gives way, the squad mate's character takes the plain name
online[16000001] = true
for i = #q.told, 1, -1 do q.told[i] = nil end
check(R.enlist(q, '1') == true and made[1] == 'Ayame', 'Ayame\'s character is made as Ayame: ' .. tostring(made[1]))
check(bots[16000001].name == 'Ayamea', 'the bot player is Ayamea now')
check(loggedOut[1] == 16000001 and not online[16000001], 'it was logged out the way the roster does it first')
check(BORN.of(entity(16000001)) == 'Ayame', 'its birth name is kept: what it is made of stays')
check(has(table.concat(q.told, '\n'), 'Ayame keeps its name: the bot player Ayame is called Ayamea now.'), 'the player is told')
local story = slurp(STORY) or ''
check(has(story, string.format('%d\tAyamea\tgot to level 10', T0 + 1)) and has(story, string.format('%d\tAyamea\tbecame a Warrior', T0 + 3)) and not has(story, '\tAyame\t') and has(story, '\tOther\t'), 'its story moved in the file: ' .. story)
check(#STORYM.of('Ayamea') == 2 and #STORYM.of('Ayame') == 0, '... and in memory')
check(has(slurp(RENAMES) or '', '\t16000001\tAyame\tAyamea'), 'the record for its chat memory (the kit moves the file)')

-- 5. the player's own friend gives way: its friend list rows, points and request follow; told once, as a courtesy
for i = #q.told, 1, -1 do q.told[i] = nil end
check(R.enlist(q, '2') == true and made[2] == 'Kupipi' and bots[16000002].name == 'Kupipia', 'your friend: the squad mate is Kupipi, the friend Kupipia')
check(friendRows[1].name == 'Kupipia' and friendRows[2].name == 'Kupipia' and friendRows[2].pending == 1, 'the friend list rows show the new name, the request in flight too')
check(GetCharVar(16000002, '[BotF]Player') == 31 and GetCharVar(16000002, '[BotFS]Player') == 2, 'its points and what it knows of you stay (on the bot, by id)')
check(BORN.of(entity(16000002)) == 'Kupipi', 'same friend: its nature still comes from Kupipi')
check(table.concat(q.told, '\n'):find('Your squad mate Kupipi keeps its name. Your friend Kupipi goes by Kupipia from now on (same friend, same memories).', 1, true) ~= nil, 'the courtesy line: ' .. table.concat(q.told, ' | '))
local lines = #q.told
check(R.friendNotice(q) == 0 and #q.told == lines, 'not told again at the next log in')

-- another player's friend gives way: that player is told once at the next log in; a friend never renamed says nothing
check(R.enlist(q, '7') == true and made[#made] == 'Lilisette' and bots[16000007].name == 'Lilisettea' and friendRows[3].name == 'Lilisettea', 'another player\'s friend: renamed, its row follows')
check(friendRows[4].name == 'Rahal', 'a friend never renamed: its row is untouched')
local other = newPlayer(40, 'Other')
check(R.friendNotice(other) == 1 and other.told[1] == '[Recruit] Your friend Lilisette goes by Lilisettea now: a squad mate in this world has the name (same friend, same memories).', 'Other is told: ' .. tostring(other.told[1]))
check(R.friendNotice(other) == 0 and #other.told == 1, '... once')

-- 6. every other holder: no rename, the letter rule
local before = #renamesTried
check(R.enlist(q, '3') == true and made[#made] == 'Liona' and bots[16000003].name == 'Lion', 'a recruit: Liona')
check(R.enlist(q, '4') == true and made[#made] == 'Zeida', 'another player\'s squad mate: Zeida')
check(R.enlist(q, '5') == true and made[#made] == 'Nanaaa' and bots[16000005].name == 'Nanaa' and online[16000005], 'in a real player\'s party: Nanaaa, still online')
check(has(q.told[#q.told], 'could not give way now: it is in Someone\'s party'), 'the player is told why: ' .. tostring(q.told[#q.told]))
check(#renamesTried == before, 'none of them was renamed')

-- 7. a rename that fails: nothing half done, the lettered name
local p2 = newPlayer(23, 'Second')
bots[16000010] = { name = 'Shantotto' }
put(STORY, string.format('%d\tShantotto\tcast a spell\n', T0 + 4))
STORYM.reload()
mates[20] = { charid = 23, slot = 1, name = 'Shantotto', race = 5, face = 1, mjob = 4, sjob = 0 }
renameFails = 'the database said no'
check(R.enlist(p2, '1') == true and made[#made] == 'Shantottoa' and bots[16000010].name == 'Shantotto', 'BotRename refused: the squad mate is Shantottoa')
check(GetCharVar(16000010, BORN.VARS[1]) == 0, '... and the birth name kept for it is taken off again')
check(has(table.concat(logs, '\n'), 'keeps its name (the database said no)'), 'the log says why')
renameFails = nil
bots[16000011] = { name = 'Trion' }
mates[21] = { charid = 23, slot = 2, name = 'Trion', race = 1, face = 1, mjob = 1, sjob = 0 }
friendBots[16000011] = { 'Second' } -- (a friend: its row must roll back with its name)
friendRows[#friendRows + 1] = { acc = 3, bot = 16000011, name = 'Trion', pending = 0 }
R.RENAMES_PATH = tmp .. '/no-such-folder/x/renames.txt'
check(R.enlist(p2, '2') == true and made[#made] == 'Triona' and bots[16000011].name == 'Trion', 'the record cannot be written: renamed back, the squad mate is Triona')
check(GetCharVar(16000011, BORN.VARS[1]) == 0 and has(slurp(STORY) or '', '\tShantotto\tcast a spell'), '... birth name taken off, the story as it was')
check(has(table.concat(logs, '\n'), 'cannot be written'), '... and the log says why')
check(friendRows[#friendRows].name == 'Trion' and GetCharVar(16000011, R.RENAMED_VAR) == 0, '... its friend list row shows Trion again, and its friend hears of nothing')
check(not table.concat(p2.told, '\n'):find('goes by', 1, true), '... and Second is not told of a rename')
R.RENAMES_PATH = RENAMES

-- 9. the notice names the give way before it happens
local p3 = newPlayer(24, 'Third')
bots[16000012] = { name = 'Prishe' }
mates[30] = { charid = 24, slot = 1, name = 'Prishe', race = 4, face = 1, mjob = 2, sjob = 0 }
check(R.bodiesNotice(p3) == true and has(table.concat(p3.told, '\n'), 'Prishe keeps its name: the bot player Prishe will be called Prishea when Prishe gets its character.'), 'the notice: ' .. table.concat(p3.told, ' | '))

-- 10. (L4) a romance partner gives way like a friend, and is told like one
local lover = newPlayer(50, 'Lover')
bots[16000020] = { name = 'Iroha' }
bots[16000021] = { name = 'Arciela' }
lover.vars['[Love]SB16000020'] = 3     -- dating Iroha (no friend row)
mates[40] = { charid = 50, slot = 1, name = 'Iroha', race = 6, face = 1, mjob = 12, sjob = 0 }
for i = #lover.told, 1, -1 do lover.told[i] = nil end
R.conversionCheck(lover)
check(has(table.concat(lover.told, '\n'), 'it keeps its name; your partner Iroha will go by Irohaa from then on (same partner, same memories)'), 'your partner, in the check: ' .. table.concat(lover.told, ' | '))
for i = #lover.told, 1, -1 do lover.told[i] = nil end
check(R.enlist(lover, '1') == true and made[#made] == 'Iroha' and bots[16000020].name == 'Irohaa', 'your partner gives way')
check(has(table.concat(lover.told, '\n'), 'Your squad mate Iroha keeps its name. Your partner Iroha goes by Irohaa from now on (same partner, same memories).'), 'told at the moment')
check(R.friendNotice(lover) == 0, '... and not again at log in')
local spouse = newPlayer(51, 'Spouse')
spouse.vars['[Love]SB16000021'] = 5  -- married to Arciela, someone else's squad mate takes the name
mates[41] = { charid = 52, slot = 1, name = 'Arciela', race = 2, face = 1, mjob = 3, sjob = 0 }
check(R.enlist(newPlayer(52, 'Taker'), '1') == true and bots[16000021].name == 'Arcielaa', 'another player\'s partner gives way')
check(R.friendNotice(spouse) == 1 and spouse.told[1] == '[Recruit] Your partner Arciela goes by Arcielaa now: a squad mate in this world has the name (same partner, same memories).', 'that player is told at the next log in: ' .. tostring(spouse.told[1]))
check(has(slurp(SERVER .. '/modules/wedding/lua/wedding_romance.lua') or '', "entity = bot,\n        born = okBorn and BORN.of(bot) or nil }"), 'a gift reads the tastes of the name it was born with too (xi.bots.onGift)')

-- 11. (L4) the name it gets is really free: a real player's name and a long-gone bot's story are passed over, known before
-- it is logged out; with no free name it is not logged out at all
local p4 = newPlayer(60, 'Fourth')
bots[16000030] = { name = 'Cid' }
online[16000030] = true
realNames['cida'] = true
put(STORY, string.format('%d\tCido\ta bot long gone\n%d\tCid\tforged a sword\n', T0 + 5, T0 + 6))
STORYM.reload()
mates[50] = { charid = 60, slot = 1, name = 'Cid', race = 1, face = 1, mjob = 1, sjob = 0 }
mates[51] = { charid = 60, slot = 2, name = 'Ulmia', race = 2, face = 1, mjob = 10, sjob = 0 }
bots[16000031] = { name = 'Ulmia' }
online[16000031] = true
for _, l in ipairs({ 'a', 'o', 'e', 'i', 'u' }) do realNames['ulmia' .. l] = true end
R.conversionCheck(p4)
local four = table.concat(p4.told, '\n')
check(has(four, 'Cid keeps its name; the bot player Cid becomes Cide'), 'the check promises the name it really gets (not Cida: a player; not Cido: a story): ' .. four)
check(has(four, 'the name Ulmia is held by a bot player of this world (no free name is left for it): its character will be called'), 'no free name: said plainly')
local outBefore = #loggedOut
check(R.enlist(p4, '1') == true and bots[16000030].name == 'Cide' and made[#made] == 'Cid', 'Cid becomes Cide')
local story4 = slurp(STORY) or ''
check(has(story4, '\tCido\ta bot long gone') and has(story4, '\tCide\tforged a sword') and #STORYM.of('Cido') == 1, 'the story of the bot long gone is untouched, Cid\'s moved')
check(R.enlist(p4, '2') == true and bots[16000031].name == 'Ulmia' and online[16000031] and #loggedOut == outBefore + 1, 'Ulmia: no free name, never logged out, the squad mate takes a letter')
check(select(1, STORYM.rename('Cide', 'Cido')) == false, 'a story rename onto a name with lines is refused')

-- 12. (L4) the character cannot be made after the bot gave way: all of it is undone
local p5 = newPlayer(70, 'Fifth')
bots[16000040] = { name = 'Joachim' }
put(STORY, string.format('%d\tJoachim\tbecame a Paladin\n', T0 + 7))
STORYM.reload()
mates[60] = { charid = 70, slot = 1, name = 'Joachim', race = 1, face = 1, mjob = 7, sjob = 0 }
friendBots[16000040] = { 'Fifth' }
friendRows[#friendRows + 1] = { acc = 7, bot = 16000040, name = 'Joachim', pending = 0 }
createFails = 'the zone is full'
check(R.enlist(p5, '1') == false and bots[16000040].name == 'Joachim', 'BotCreateSquad failed: the bot has its name back')
check(friendRows[#friendRows].name == 'Joachim' and GetCharVar(16000040, BORN.VARS[1]) == 0 and GetCharVar(16000040, R.RENAMED_VAR) == 0, '... its friend row, no birth name pinned, not marked renamed')
check(has(slurp(STORY) or '', '\tJoachim\tbecame a Paladin') and #STORYM.of('Joachim') == 1, '... its story')
local rec = slurp(RENAMES) or ''
check(has(rec, '\t16000040\tJoachim\tJoachima') and has(rec, '\t16000040\tJoachima\tJoachim'), '... and the record has the way back for its chat memory')
check(not has(table.concat(p5.told, '\n'), 'goes by'), '... and the player is not told of a rename')
createFails = nil

-- 13. (L4) D.persona with a name in another case hashes the text as passed, as v0.4.29
do
    local src = slurp(SERVER .. '/modules/custom/lua/bots_dialogue.lua')
    local from = assert(src:find('local function hash(s)', 1, true))
    local to = assert(src:find('local function jobName', from, true))
    local personas = {}
    for i = 1, 11 do personas[i] = { id = i } end
    local D = {}
    assert(loadstring('local D, okBorn, BORN, ensure, data = ...\n' .. src:sub(from, to - 1)))(D, true, BORN, function() return true end, { personas = personas })
    local function old(name)
        local h = 7
        for i = 1, #name do h = (h * 31 + name:byte(i)) % 2147483647 end
        return personas[h % #personas + 1]
    end
    GetPlayerByName = function(name)
        for id, b in pairs(bots) do if string.lower(b.name) == string.lower(name) and online[id] then return entity(id) end end
        return nil
    end
    bots[16000050] = { name = 'Kuyin' }
    online[16000050] = true
    local same = true
    for _, n in ipairs({ 'kuyin', 'KUYIN', 'kUyin' }) do same = same and D.persona(n) == old(n) end
    check(same and D.persona('Kuyin') == old('Kuyin'), 'persona by a name in another case: as v0.4.29')
end

-- 14. (L5) the character cannot be made AND the bot cannot have its name back: it stays the renamed bot, whole, and is told
local p6 = newPlayer(80, 'Sixth')
bots[16000070] = { name = 'Mumor' }
put(STORY, string.format('%d\tMumor\tdanced in Jeuno\n', T0 + 8))
STORYM.reload()
mates[70] = { charid = 80, slot = 1, name = 'Mumor', race = 4, face = 1, mjob = 19, sjob = 0 }
friendBots[16000070] = { 'Sixth' }
friendRows[#friendRows + 1] = { acc = 8, bot = 16000070, name = 'Mumor', pending = 0 }
createFails, renameFailsTo = 'the zone is full', { Mumor = 'the database said no' }
local recBefore = #(slurp(RENAMES) or '')
check(R.enlist(p6, '1') == false and bots[16000070].name == 'Mumora', 'no way back: the bot stays Mumora')
check(BORN.of(entity(16000070)) == 'Mumor' and friendRows[#friendRows].name == 'Mumora', '... its birth name kept, its friend row Mumora')
check(#STORYM.of('Mumora') == 1 and #STORYM.of('Mumor') == 0, '... its story under Mumora')
local recNow = (slurp(RENAMES) or ''):sub(recBefore + 1)
check(has(recNow, '\t16000070\tMumor\tMumora\t') and not has(recNow, '\tMumora\tMumor\t'), '... the record has the rename, no way back: ' .. recNow)
check(GetCharVar(16000070, R.RENAMED_VAR) > 0, '... it is marked renamed, so its other friends hear of it')
check(has(table.concat(p6.told, '\n'), 'Your squad mate Mumor keeps its name. Your friend Mumor goes by Mumora from now on (same friend, same memories).'), '... and the player is told: ' .. table.concat(p6.told, ' | '))
check(has(table.concat(logs, '\n'), 'could not have its name back (the database said no): it stays Mumora'), '... and the log says why')
createFails, renameFailsTo = nil, nil

-- 15. (L5) each friend's rename is told once: telling one at the moment does not swallow another's
local p7 = newPlayer(81, 'Seventh')
bots[16000071] = { name = 'Gilgamesha' }
BORN.pin(16000071, 'Gilgamesh')
SetCharVar(16000071, R.RENAMED_VAR, os.time() - 10)
bots[16000072] = { name = 'Tenzen' }
friendBots[16000071], friendBots[16000072] = { 'Seventh' }, { 'Seventh' }
mates[71] = { charid = 81, slot = 1, name = 'Tenzen', race = 1, face = 1, mjob = 12, sjob = 0 }
check(R.enlist(p7, '1') == true and bots[16000072].name == 'Tenzena', 'Tenzen gives way (told now)')
for i = #p7.told, 1, -1 do p7.told[i] = nil end
check(R.friendNotice(p7) == 1 and has(p7.told[1], 'Your friend Gilgamesh goes by Gilgamesha now'), 'the earlier rename of Gilgamesh is still told at log in: ' .. tostring(p7.told[1]))
check(R.friendNotice(p7) == 0, '... once')

-- 16. (L5) every record line has a number of its own (the kit marks lines by it)
local seqs, unique = {}, true
for n in (slurp(RENAMES) or ''):gmatch('\t(%d+)\r?\n') do
    unique = unique and not seqs[n]
    seqs[n] = true
end
check(next(seqs) ~= nil and unique and GetServerVariable(R.SEQ_VAR) > 0, 'record lines are numbered, no number twice')

-- 17. (L5) romance rows of a bot long gone under a candidate name are not mixed: that name is passed over
local p8 = newPlayer(82, 'Eighth')
bots[16000073] = { name = 'Lehko' }
mates[72] = { charid = 82, slot = 1, name = 'Lehko', race = 1, face = 1, mjob = 1, sjob = 0 }
local renamedRows = {}
xi.romance = { botRows = { ['Lehkoa|Someone'] = 'Lehkoa\t3' }, renameBot = function(a, b) renamedRows[#renamedRows + 1] = a .. '>' .. b end }
check(R.enlist(p8, '1') == true and bots[16000073].name == 'Lehkoo' and renamedRows[1] == 'Lehko>Lehkoo', 'Lehkoa has old romance rows: the bot becomes Lehkoo')
xi.romance = nil

-- 18. (2026-12-21, Discord Rambo Commando) a squad mate deleted and made again with the same name: what the deleted one
-- left gives its name away, and only that
local gone = {} -- [name in the chars table] = charid: the rows of deleted players
GetPlayerIDByName = function(name) return gone[name] or 0 end
local p9 = newPlayer(83, 'Ninth')
local function left(id, name, owner, mateId, more)
    bots[id] = { name = name }
    st[id] = { owner = owner, at = 1, out = 0, name = name, ws = {}, mate = mateId, built = 1, off = 0, snap = '', on = 'Tenth', mn = name, lk = 1 }
    for k, v in pairs(more or {}) do st[id][k] = v end
end
local function card(id, slot, name)
    mates[id] = { charid = 83, slot = slot, name = name, race = 1, face = 2, mjob = 1, sjob = 0 }
end
local function callAs(slot) -- the name its new character was made with
    for i = #p9.told, 1, -1 do p9.told[i] = nil end
    local before = #made
    return R.enlist(p9, tostring(slot)) == true and #made == before + 1 and made[#made] or nil
end

left(16000080, 'Sheila', 83, 900)
card(80, 1, 'Sheila')
R.conversionCheck(p9)
check(has(table.concat(p9.told, '\n'), 'Sheila keeps its name; the character of the deleted squad mate becomes Sheilaa'), 'the check says it first: ' .. table.concat(p9.told, ' | '))
check(callAs(1) == 'Sheila' and bots[16000080].name == 'Sheilaa' and st[16000080].name == 'Sheilaa', 'deleted and made again: Sheila has no letter, the old one has')
check(has(table.concat(p9.told, '\n'), 'Sheila keeps its name: the character of the deleted squad mate is called Sheilaa now.'), '... and the player is told: ' .. table.concat(p9.told, ' | '))

-- deleted twice (the first, then the one with the letter), the last one still online in the world
left(16000081, 'Raogrimm', 83, 901, { off = 1 })
left(16000082, 'Raogrimma', 83, 902)
online[16000082] = true
card(81, 2, 'Raogrimm')
check(callAs(2) == 'Raogrimm' and bots[16000081].name == 'Raogrimmo' and bots[16000082].name == 'Raogrimma' and online[16000082],
    'deleted twice: the third is Raogrimm, the first takes a name that is free: ' .. bots[16000081].name)
left(16000083, 'Volker', 83, 903)
online[16000083] = true
card(82, 3, 'Volker')
check(callAs(3) == 'Volker' and bots[16000083].name == 'Volkera' and not online[16000083], 'one that is online logs out first')

-- set aside (no mate at all) gives way too; one in a real player's party does not
left(16000084, 'Naji', 83, 0, { off = 1 })
card(83, 4, 'Naji')
check(callAs(4) == 'Naji' and bots[16000084].name == 'Najia', 'set aside: gives way')
left(16000085, 'Cornelia', 83, 904)
online[16000085] = true
parties[16000085] = { entity(16000085), { getID = function() return 50 end, getName = function() return 'Someone' end } }
card(84, 5, 'Cornelia')
check(callAs(5) == 'Corneliaa' and bots[16000085].name == 'Cornelia' and online[16000085], 'in a real player\'s party: both as before')

-- its owner was deleted: known by the name its row has then, both ways
left(16000086, 'Ajido', 84, 905)
card(85, 6, 'Ajido')
check(callAs(6) == 'Ajidoa' and bots[16000086].name == 'Ajido', 'another player\'s mate, that player still there: keeps its name')
gone['_85'], gone['Del86Tenth'], gone['Del87Tenthtenth'] = 85, 86, 87
left(16000087, 'Semih', 85, 906)
card(86, 7, 'Semih')
check(callAs(7) == 'Semih' and bots[16000087].name == 'Semiha', 'its owner deleted (_85): gives way')
left(16000088, 'Karaha', 86, 907)
card(87, 8, 'Karaha')
check(callAs(8) == 'Karaha' and bots[16000088].name == 'Karahaa', 'its owner deleted (Del86Tenth): gives way')
check(R.leftOver({ owner = 87, on = 'Tenthtenthtenth', mate = 1 }, 83) == true, '... a name cut to 15 letters')
check(R.leftOver({ owner = 85, on = 'Tenth', mate = 1, g = 1 }, 83) == false, 'a visitor\'s: never')
check(R.leftOver({ owner = 83, mate = 908, rec = 1 }, 83) == false, 'a recruited bot player: freed by its own rule')
check(R.leftOver({ owner = 83, mate = 80 }, 83) == false, 'one with its card: never')

-- a squad that could not be read, or reads as empty, says nothing
local realSquad = GetSquad
GetSquad = function() error('the database is away') end
check(R.leftOver({ owner = 83, mate = 909 }, 83) == false, 'the squad could not be read: not left over')
GetSquad = function() return {} end
check(R.leftOver({ owner = 83, mate = 909 }, 83) == false, 'the squad reads as empty: not left over')
GetSquad = realSquad
GetPlayerIDByName = nil
check(R.leftOver({ owner = 85, on = 'Tenth', mate = 1 }, 83) == false, 'a map server without the lookup: as before')

-- 19. (2026-12-23, Discord Blastinrails "Squad Names some gain +a") the tables themselves (bots.cpp BotLeftBehind): the
-- squad of a character deleted in the game (its row keeps its own name: no proof by name), and a card another character
-- that is still there deleted, its last one too (its squad reads as empty then, which alone says nothing)
GetPlayerIDByName = function(name) return gone[name] or 0 end
local deletedInGame, tablesAway, asked = {}, false, 0
BotLeftBehind = function(owner, mate)
    asked = asked + 1
    if tablesAway then return 0 end
    if deletedInGame[owner] then return 1 end
    if mate == 0 then return 0 end
    return (mates[mate] ~= nil and mates[mate].charid == owner) and 0 or 2
end
local p10 = newPlayer(93, 'Eleventh')
local function card10(id, slot, name)
    mates[id] = { charid = 93, slot = slot, name = name, race = 1, face = 2, mjob = 1, sjob = 0 }
end
local function callAs10(slot)
    for i = #p10.told, 1, -1 do p10.told[i] = nil end
    local before = #made
    return R.enlist(p10, tostring(slot)) == true and #made == before + 1 and made[#made] or nil
end

-- another character that is still there, with its card: keeps its name, as before
mates[920] = { charid = 94, slot = 1, name = 'Maat', race = 1, face = 2, mjob = 1, sjob = 0 }
left(16000100, 'Maat', 94, 920)
card10(100, 1, 'Maat')
check(callAs10(1) == 'Maata' and bots[16000100].name == 'Maat', 'another character with its card: keeps its name')
-- deleted in the game: accid 0, its row keeps its own name and its cards (no _<id>, no Del<id><name>)
deletedInGame[95] = true
mates[921] = { charid = 95, slot = 1, name = 'Aldo', race = 1, face = 2, mjob = 1, sjob = 0 }
left(16000101, 'Aldo', 95, 921)
card10(101, 2, 'Aldo')
check(callAs10(2) == 'Aldo' and bots[16000101].name == 'Aldoa', 'its owner deleted in the game: gives way')
check(has(table.concat(p10.told, '\n'), 'Aldo keeps its name: the character of the deleted squad mate is called Aldoa now.'), '... and the player is told: ' .. table.concat(p10.told, ' | '))
-- a card another character deleted: its last one (that squad reads as empty), and one of several
left(16000102, 'Verena', 96, 922)
card10(102, 3, 'Verena')
check(#GetSquad(96) == 0 and callAs10(3) == 'Verena' and bots[16000102].name == 'Verenaa', 'another character deleted its last card: gives way')
mates[923] = { charid = 97, slot = 1, name = 'Excenmille', race = 1, face = 2, mjob = 1, sjob = 0 }
left(16000103, 'Halver', 97, 924)
card10(103, 4, 'Halver')
check(callAs10(4) == 'Halver' and bots[16000103].name == 'Halvera', '... one card of several: gives way')
-- set aside by another character (no squad mate at all, discharged): gives way; its recruit in service does not
left(16000104, 'Rainemard', 94, 0, { off = 1 })
card10(104, 5, 'Rainemard')
check(callAs10(5) == 'Rainemard' and bots[16000104].name == 'Rainemarda', 'set aside by another character: gives way')
left(16000105, 'Curilla', 94, 0)
card10(105, 6, 'Curilla')
check(callAs10(6) == 'Curillaa' and bots[16000105].name == 'Curilla', 'another character\'s recruit in service: keeps its name')
-- never a visitor's or a recruited bot player's, whatever the tables say of its owner
check(R.leftOver({ owner = 95, on = 'Tenth', mate = 921, g = 1 }, 93) == false, 'a visitor\'s: never, its owner deleted or not')
check(R.leftOver({ owner = 95, on = 'Tenth', mate = 921, rec = 1 }, 93) == false, 'a recruited bot player: by its own rule')
-- its own squad is read as before, the tables are not asked
local askedBefore = asked
check(R.leftOver({ owner = 93, mate = 100 }, 93) == false and R.leftOver({ owner = 93, mate = 999 }, 93) == true and asked == askedBefore, 'its own: by its squad, as before')
-- the tables could not be asked, the question fails, an older map server: nothing is concluded
tablesAway = true
check(R.leftOver({ owner = 95, on = 'Tenth', mate = 921 }, 93) == false and R.leftOver({ owner = 96, on = 'Tenth', mate = 922 }, 93) == false, 'the tables could not be asked: not left over')
tablesAway = false
local realLeftBehind = BotLeftBehind
BotLeftBehind = function() error('the database is away') end
check(R.leftOver({ owner = 95, on = 'Tenth', mate = 921 }, 93) == false, 'the question fails: not left over')
BotLeftBehind = nil
check(R.leftOver({ owner = 95, on = 'Tenth', mate = 921 }, 93) == false, 'an older map server: as before')
gone['_95'] = 95
check(R.leftOver({ owner = 95, on = 'Tenth', mate = 921 }, 93) == true, '... where the proof by name still counts')
gone['_95'] = nil
BotLeftBehind = realLeftBehind
check(R.leftOver({ owner = 95, on = 'Tenth', mate = 921 }, 93) == true, 'asked again: left over')
BotLeftBehind, GetPlayerIDByName = nil, nil

if storyBefore then put(STORY, storyBefore) else os.remove(STORY) end
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp', RENAMES }) do os.remove(p) end
io.write(string.format('test_squad_recruits_giveway: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
