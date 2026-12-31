-- (2026-12-23, Discord Crimson: "/tell to a squad mate: they act like complete strangers") A tell from its own player to a
-- New squadmate's character is answered by the squad's chat, as that squadmate, and the answer comes back by tell. The
-- bots' chat keeps the tell when the squad's chat cannot answer, and gets it after all when no answer comes.
-- Run on the real code: squad_tell.lua, bots_chat.lua (B.onTell), v2/party.lua (the door), and squad.lua's own chatSend,
-- chatRead and tell services, cut out of the file. Stand-ins for the characters, the clock and the chat helper's files.
--   luajit test_squad_tell.lua <server root>
local ROOT = assert(arg[1], 'usage: test_squad_tell.lua <server root>')
package.path = string.format('%s/?.lua;%s', ROOT, package.path)
local passed, failed = 0, 0
local realPrint = print
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        realPrint('FAIL: ' .. label)
    end
end

local logs = {}
print = function(...)
    local parts = {}
    for i = 1, select('#', ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    logs[#logs + 1] = table.concat(parts, '\t')
end

local clock = 1000000
os.time = function() return clock end

local PREFIX = ((os.getenv('TEMP') or os.getenv('TMP') or '.'):gsub('\\', '/')) .. '/test_squad_tell_'
local IN, OUT, STATE = PREFIX .. 'in.txt', PREFIX .. 'out.txt', PREFIX .. 'state.json'
local function put(path, text, mode)
    local f = assert(io.open(path, mode or 'w'))
    f:write(text)
    f:close()
end
local function slurp(path)
    local f = io.open(path, 'r')
    if not f then return '' end
    local text = f:read('*a')
    f:close()
    return text
end
local function helperRead(offset) put(STATE, string.format('{"in_offset": %d}', offset)) end
local function clean() for _, p in ipairs({ IN, OUT, STATE }) do os.remove(p) end end
clean()

-- ---------------------------------------------------------------- the world: you, another player, two squadmates out, a bot player
local YOU, OTHER, KASUMI, GIO, STRANGER = 21, 22, 16000020, 16000021, 16000099
local function person(id, name)
    local p = { said = {} }
    function p:getID() return id end
    function p:getName() return name end
    function p:printToPlayer(text, channel, from) self.said[#self.said + 1] = { text = text, channel = channel, from = from } end
    return p
end
local you, other = person(YOU, 'You'), person(OTHER, 'Other')
local bodies = { [KASUMI] = person(KASUMI, 'Kasumia'), [GIO] = person(GIO, 'Gio'), [STRANGER] = person(STRANGER, 'Humef') }
local byName = { You = you, Other = other }
function GetPlayerByName(name) return byName[name] end
function GetPlayerByID(id) return bodies[id] or (id == YOU and you) or (id == OTHER and other) or nil end
function BotIsBot(id) return id >= 16000000 end
local tells, tellOk = {}, true
function BotTell(id, to, text)
    if not tellOk then return false end
    tells[#tells + 1] = { id = id, to = to, text = text }
    return true
end

-- Kasumi's character got a letter (Kasumia): the squad's chat knows her as Kasumi
local owners = { [KASUMI] = YOU, [GIO] = YOU }
local squadName = { [KASUMI] = 'Kasumi', [GIO] = 'Gio' }
local world = { quiet = false, visitor = false, holder = true }
xi = {
    squad = {
        quiet = function() return world.quiet end,
        visitor = function() return world.visitor end,
        chatOwnerOk = function() return world.holder end,
    },
    recruits = {
        ownerOf = function(id) return owners[id] end,
        mateOf = function(id) return owners[id] and (id - 16000000) or nil end,
        mateNameOf = function(id) return squadName[id] end,
        of = function(ownerId)
            local out = {}
            for id, o in pairs(owners) do if o == ownerId then out[#out + 1] = id end end
            table.sort(out)
            return out
        end,
    },
}

-- ---------------------------------------------------------------- 1. squad_tell.lua on its own
local T = dofile(ROOT .. '/modules/custom/lua/squad_tell.lua')
local live, chatOn, outNow, sendOk, size, lines = true, true, 'Kasumi,Gio', true, 1000, {}
T.setup({
    live = function() return live end,
    dir = PREFIX,
    send = function(kind, ...)
        if not sendOk then return false end
        lines[#lines + 1] = table.concat({ kind, ... }, '\t')
        size = size + 50
        T.wrote(size)
        return true
    end,
    clean = function(text) return (tostring(text or ''):gsub('[\r\n\t]', ' ')) end,
    enabled = function() return chatOn end,
    names = function() return outNow end,
})
local agains = {}
local function again(tag) return function() agains[#agains + 1] = tag end end
local function fresh()
    T._reset()
    tells, lines, agains, logs = {}, {}, {}, {}
    size = 1000
    os.remove(STATE)
end

-- pieces a tell can hold
check(#T.pieces('short') == 1 and T.pieces('short')[1] == 'short', 'a short line is one tell')
local long = string.rep('word ', 50) -- 250 characters
local parts = T.pieces(long)
local fits, joined = true, {}
for _, piece in ipairs(parts) do fits = fits and #piece <= T.LINE_MAX; joined[#joined + 1] = piece end
check(#parts == 3 and fits, 'a long line goes out in pieces a tell can hold (' .. #parts .. ')')
check(table.concat(joined, ' ') == long:gsub('%s+$', ''), '... cut at spaces, nothing lost')
check(#T.pieces(string.rep('x', 300)) == 3 and #T.pieces(string.rep('x', 300))[1] == T.LINE_MAX, 'a line without spaces is cut where it must be')
check(#T.pieces('') == 0, 'nothing: no tell')

-- is the chat helper reading?
fresh()
check(T.reading() == nil, 'nothing sent yet: it cannot be told')
T.wrote(1200)
check(T.reading() == nil, 'a line sent just now: it cannot be told yet')
clock = clock + T.PROBE_S
check(T.reading() == false, 'a line sent half a minute ago and no helper state: it does not run')
helperRead(1100)
check(T.reading() == false, 'it stopped before that line: it does not run')
helperRead(1200)
check(T.reading() == true, 'it has read that line: it is reading')
T.wrote(5000)
check(T.reading() == true, 'a line sent this second is not asked about (the helper may be busy)')
clock = clock + T.PROBE_S
check(T.reading() == false, '... half a minute later it is: the helper stopped')
T.wrote(300)
check(T.reading() == nil, 'the file was emptied: what was known of it is over')

-- who may not: the bots' chat keeps the tell
local function take(from, id, text, tag) return T.take(from, bodies[id], text, again(tag or 'x')) end
fresh()
T.wrote(900); clock = clock + T.PROBE_S; helperRead(900) -- (the helper is reading)
live = false
check(take('You', KASUMI, 'hello') == false, 'the stand-in tests (no chat bridge): no')
live = true
check(take('Other', KASUMI, 'hello') == false, 'another player\'s tell: no')
check(take('Nobody', KASUMI, 'hello') == false, 'a sender who is not in the world: no')
check(take('You', STRANGER, 'hello') == false, 'a bot player that is not your squadmate: no')
world.quiet = true
check(take('You', KASUMI, 'hello') == false, '"No squad or bot chatter": no')
world.quiet, world.visitor = false, true
check(take('You', KASUMI, 'hello') == false, 'a visitor (co-op): no')
world.visitor, chatOn = false, false
check(take('You', KASUMI, 'hello') == false, 'squad chat off for you: no')
chatOn, outNow = true, 'Gio'
check(take('You', KASUMI, 'hello') == false, 'she is not out with you: no')
outNow = 'Kasumi,Gio'
check(take('You', KASUMI, '  \t ') == false, 'an empty tell: no')
world.holder = false
check(take('You', KASUMI, 'hello') == false, 'another of your characters has the conversation: no')
world.holder, sendOk = true, false
check(take('You', KASUMI, 'hello') == false, 'the line could not be written: no')
sendOk = true
helperRead(100)
check(take('You', KASUMI, 'hello') == false, 'the chat helper is not reading: no, at once')
check(#lines == 0 and #tells == 0 and #agains == 0, 'none of them sent anything')

-- taken, answered by tell
helperRead(900)
check(take('You', KASUMI, ' how are\tyou? ') == true, 'your tell to your squadmate, the helper reading: taken')
check(#lines == 1 and lines[1] == 'TALK\tKasumi\thow are you?', 'the helper gets TALK, her squad name and the words: ' .. tostring(lines[1]))
check(T.answer(you, 'Gio', 'Ha!', false) == false and #tells == 0, 'a line of another squadmate is not her answer')
check(T.answer(you, 'Kasumi', 'Well enough.', true) == true, 'her answer (TOLD) goes back')
check(#tells == 1 and tells[1].id == KASUMI and tells[1].to == 'You' and tells[1].text == 'Well enough.', '... as a tell from her character to you')
check(T.answer(you, 'Kasumi', 'And you?', true) == true and #tells == 2, 'the next piece of the answer too')
clock = clock + 5
check(T.answer(you, 'Kasumi', 'Stay close.', false) == false and #tells == 2, 'what she says later is party chat again')
clock = clock + T.ANSWER_S
T.sweep(you)
check(#agains == 0, 'it was answered: the bots\' chat is never asked')

-- a long answer
fresh()
T.wrote(900); clock = clock + T.PROBE_S; helperRead(900)
take('You', GIO, 'tell me a story')
T.answer(you, 'Gio', long, true)
local ok = #tells == 3
for _, t in ipairs(tells) do ok = ok and #t.text <= 127 and t.id == GIO end
check(ok, 'a long answer goes back in pieces the tell packet holds')

-- an answer without a waiting tell (a server restart in between): still by tell, from her character
fresh()
check(T.answer(you, 'Kasumi', 'Still here.', true) == true and #tells == 1 and tells[1].id == KASUMI, 'a TOLD line nobody waits for finds her character')
check(T.answer(you, 'Nobody', 'Hm.', true) == false, '... and a name without a character is left to party chat')
tellOk = false
check(T.answer(you, 'Kasumi', 'Hello?', true) == false, 'her character cannot tell (gone): left to party chat')
tellOk = true

-- a chat helper from before (it answers with SAY)
fresh()
T.wrote(900); clock = clock + T.PROBE_S; helperRead(900)
take('You', KASUMI, 'hello')
check(T.answer(you, 'Gio', 'Ha!', false) == false, 'an old helper: a line of another squadmate is party chat')
check(T.answer(you, 'Kasumi', 'Aye.', false) == true and #tells == 1, '... her next line is the answer, by tell')
check(T.answer(you, 'Kasumi', 'Go on.', false) == true and #tells == 2, '... with its next piece (the same second)')
clock = clock + 2
check(T.answer(you, 'Kasumi', 'Quiet road.', false) == false, '... and her line after that is party chat')
take('You', KASUMI, 'one'); take('You', KASUMI, 'two')
check(T.answer(you, 'Kasumi', 'First.', false) == true, 'two tells: the first answer')
clock = clock + 2
check(T.answer(you, 'Kasumi', 'Second.', false) == true, '... and the second')
clock = clock + 2
check(T.answer(you, 'Kasumi', 'Third?', false) == false, '... and no third')
take('You', KASUMI, 'again')
check(T.answer(you, 'Kasumi', 'Marked.', true) == true, 'a TOLD line: this helper marks its answers')
take('You', KASUMI, 'and again')
check(T.answer(you, 'Kasumi', 'Battle line!', false) == false, '... so a SAY line is never taken for an answer again')
check(T.answer(you, 'Kasumi', 'Here.', true) == true, '... and the marked one is')

-- no answer: the bots' chat after all
fresh()
T.wrote(900); clock = clock + T.PROBE_S; helperRead(900)
take('You', KASUMI, 'hello?', 'late')
clock = clock + T.ANSWER_S - 1
T.sweep(you)
check(#agains == 0, 'the helper is reading: it has its time to answer')
clock = clock + 1
T.sweep(you)
check(#agains == 1 and agains[1] == 'late', 'no answer in time: the bots\' chat answers after all')
T.sweep(you)
clock = clock + 100
T.sweep(you)
check(#agains == 1, '... once')
check(T.answer(you, 'Kasumi', 'Sorry, I was miles away.', true) == true and #tells == 1, 'a marked answer that comes late still goes back by tell')
local _, waiting = T._state()
clock = clock + T.KEEP_S + 1
T.sweep(you)
check(next(waiting) == nil, 'nothing is kept after that')

-- it cannot be told yet whether the helper reads: taken, and looked at a moment later
fresh()
check(take('You', KASUMI, 'first words', 'early') == true, 'nothing sent before: taken for now')
clock = clock + T.READ_S - 1
T.sweep(you)
check(#agains == 0, 'not asked before its time')
clock = clock + 1
T.sweep(you)
check(#agains == 1 and agains[1] == 'early', 'the helper has not read the tell: the bots\' chat answers')
fresh()
take('You', KASUMI, 'first words', 'early')
helperRead(size)
clock = clock + T.READ_S
T.sweep(you)
check(#agains == 0, 'the helper has read it: it gets its time')
check(T.answer(you, 'Kasumi', 'Morning.', true) == true and #tells == 1, '... and answers')
clock = clock + T.ANSWER_S
T.sweep(you)
check(#agains == 0, '... so nobody else does')

-- an error in the bots' chat does not stop the sweep
fresh()
T.wrote(900); clock = clock + T.PROBE_S; helperRead(900)
T.take('You', bodies[KASUMI], 'a', function() error('boom') end)
T.take('You', bodies[GIO], 'b', again('gio'))
clock = clock + T.ANSWER_S
check(pcall(T.sweep, you) and #agains == 1 and agains[1] == 'gio', 'an error in one hand-over does not stop the others')

-- ---------------------------------------------------------------- 2. bots_chat.lua: who answers a tell
package.preload['modules/custom/lua/bots_dialogue'] = function() return { reply = function() return 'hey' end } end
package.preload['modules/custom/lua/crowds_config'] = function() return { chat_ai = false } end
local B = dofile(ROOT .. '/modules/custom/lua/bots_chat.lua')
B.setup(function() return {} end)
local function waitingAtBots()
    local n, last = 0, nil
    for _, p in pairs(B._pending) do
        n = n + 1
        last = p
    end

    return n, last
end
local function forget() for k in pairs(B._pending) do B._pending[k] = nil end end

local asked, takes = {}, true
xi.v2 = nil
B.onTell(bodies[KASUMI], 'You', 'hello')
check(waitingAtBots() == 1, 'a world without the V2 folder: the bots\' chat, as before')
forget()
xi.v2 = { party = { tellMate = function(from, body, text, againFn)
    asked[#asked + 1] = { from = from, id = body:getID(), text = text, again = againFn }
    return takes
end } }
B.onTell(bodies[STRANGER], 'You', 'hello')
check(#asked == 0 and waitingAtBots() == 1, 'a bot player: the bots\' chat answers, the squad is not asked')
forget()
B.onTell(bodies[KASUMI], 'You', 'hello')
check(#asked == 1 and asked[1].from == 'You' and asked[1].id == KASUMI and asked[1].text == 'hello', 'a squadmate\'s character: the squad\'s chat is asked, with who, whom and what')
check(waitingAtBots() == 0, '... it took the tell: the bots\' chat does not answer')
asked[1].again()
local n, p = waitingAtBots()
check(n == 1 and p.kind == 'tell' and p.to == 'You' and p.botId == KASUMI and p.text == 'hello', '... no answer came: the bots\' chat answers after all, the same tell')
forget()
bodies[KASUMI] = nil
asked[1].again()
check(waitingAtBots() == 0, '... unless her character has left the world meanwhile')
bodies[KASUMI] = person(KASUMI, 'Kasumia')
takes = false
B.onTell(bodies[KASUMI], 'You', 'hello')
check(waitingAtBots() == 1, 'the squad\'s chat leaves it: the bots\' chat answers')
forget()
xi.v2.party.tellMate = function() error('boom') end
B.onTell(bodies[KASUMI], 'You', 'hello')
check(waitingAtBots() == 1, 'an error there: the bots\' chat answers')
forget()

-- ---------------------------------------------------------------- 3. the whole way, on squad.lua's own code
local f = assert(io.open(ROOT .. '/modules/custom/lua/squad.lua', 'rb'))
local squad = f:read('*a'):gsub('\r\n', '\n')
f:close()
local function cut(from, to)
    local a = assert(squad:find(from, 1, true), 'squad.lua: not found: ' .. from)
    local _, b = squad:find(to or '\nend\n', a, true)
    assert(b, 'squad.lua: no end after: ' .. from)
    return (squad:sub(a, b))
end

xi.v2 = nil
dofile(ROOT .. '/modules/custom/v2/party.lua') -- (the real door: xi.v2.party.tellMate is xi.squad.tellMate)
check(xi.v2.SHARED.tellMate == true, 'tellMate is a shared party service')
package.loaded['modules/custom/lua/squad_tell'] = nil
local code = string.format([[
local CHAT_ACTIVE, CHAT_DIR, CHAT_IN, CHAT_OUT = true, %q, %q, %q
local chatOutCount = 0
local chatFightState = {}
local OUT_NOW = { names = 'Kasumi,Gio', on = true }
local function chatEnabled() return OUT_NOW.on end
local function chatActiveNames() return OUT_NOW.names end
%s
%s
%s
%s
return chatRead, OUT_NOW]], PREFIX, IN, OUT,
    cut('local function chatClean(text)'), cut('local function chatSend(kind, ...)'), cut('local function chatRead(player)'),
    cut('-- (2026-12-23, Discord Crimson: a /tell to a squad mate', '\n    return ok and went == true\nend\n'))
squadPartyEcho = function() end
clean()
put(OUT, '')
local chatRead, outState = assert(loadstring(code, 'squad.lua pieces'))()
local TT = xi.squad.tell
check(type(TT) == 'table' and type(xi.squad.tellMate) == 'function' and type(xi.squad.tellAnswer) == 'function', 'squad.lua loads squad_tell.lua and offers its two services')
TT._reset()
tells = {}
for i = #you.said, 1, -1 do you.said[i] = nil end

-- the squad's chat has been running: a line half a minute ago, read by the helper
put(IN, 'CTX\tRonfaure\t30\t0\tKasumi,Gio\n')
TT.wrote(#slurp(IN))
clock = clock + TT.PROBE_S
helperRead(#slurp(IN))

B.onTell(bodies[KASUMI], 'You', 'do you ever miss home?')
check(waitingAtBots() == 0, 'your tell to Kasumi: the bots\' chat does not answer')
check(slurp(IN):find('\nTALK\tKasumi\tdo you ever miss home?\n', 1, true) ~= nil, '... the chat helper gets it, under her squad name: ' .. slurp(IN):gsub('\n', ' | '))
put(OUT, 'SAY\tGio\tHa! Did somebody say fight?\nTOLD\tKasumi\tSometimes. Do not tell Gio.\n', 'a')
chatRead(you)
check(#tells == 1 and tells[1].id == KASUMI and tells[1].to == 'You' and tells[1].text == 'Sometimes. Do not tell Gio.', 'her answer comes back as a tell from her character')
check(#you.said == 1 and you.said[1].from == 'Gio' and you.said[1].channel == 4, '... and Gio\'s line is party chat, as ever')
put(OUT, 'SAY\tKasumi\tRoad is clear.\n', 'a')
clock = clock + 3
chatRead(you)
check(#tells == 1 and #you.said == 2 and you.said[2].from == 'Kasumi' and you.said[2].channel == 4, 'what she says next is party chat')

-- "No squad or bot chatter": party lines stay unsaid, and a tell is the bots' chat's
world.quiet = true
B.onTell(bodies[KASUMI], 'You', 'psst')
check(waitingAtBots() == 1, 'quiet world: the bots\' chat answers the tell, as before')
forget()
put(OUT, 'SAY\tKasumi\tHm.\n', 'a')
chatRead(you)
check(#you.said == 2 and #tells == 1, '... and a squad line stays unsaid')
world.quiet = false

-- a squadmate that is not out any more: its line is dropped, tell or not
outState.names = 'Gio'
put(OUT, 'TOLD\tKasumi\tToo late.\n', 'a')
chatRead(you)
check(#tells == 1 and #you.said == 2, 'a line of a squadmate that is not out now is dropped')
outState.names = 'Kasumi,Gio'

-- the helper does not run: nothing is written for it, the bots' chat answers at once
clock = clock + TT.PROBE_S
put(IN, 'CTX\tRonfaure\t30\t0\tKasumi,Gio\n', 'a')
TT.wrote(#slurp(IN))
clock = clock + TT.PROBE_S
local before = #slurp(IN)
B.onTell(bodies[KASUMI], 'You', 'anyone there?')
check(waitingAtBots() == 1 and #slurp(IN) == before, 'the chat helper stopped reading: the bots\' chat answers at once, nothing is sent')
forget()

-- squad.lua's wiring that this file does not run
check(squad:find("pcall(xi.squad.tell.wrote, handle:seek('end'))", 1, true) ~= nil, 'chatSend notes where the helper\'s file ends')
check(squad:find('pcall(xi.squad.tell.sweep, player)', 1, true) ~= nil, 'the chat poll hands unanswered tells back')
local where, inV1 = nil, false
do
    local n, open = 0, false
    for line in (squad .. '\n'):gmatch('(.-)\n') do
        n = n + 1
        if line:match('^%-%- V1 BEGIN') then open = true elseif line:match('^%-%- V1 END') then open = false end
        if line:match('^xi%.squad%.tellMate%s*=') then where, inV1 = n, open end
    end
end
check(where ~= nil and not inV1, 'xi.squad.tellMate is defined outside the closed V1 blocks')

clean()
realPrint(string.format('test_squad_tell: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
