-- (2026-12-14, the owner's client test) One answer per party line: "pt2 stay" was answered "k, staying here" by the bots
-- and again in character by the squad chat ("Roger that, Captain! ..."), and every such answer loaded the local AI model.
-- Run on the real code: xi.squad.onPartyChat is cut out of squad.lua, xi.bots.untaken and xi.bots.lineTaken out of
-- bots.lua. squad.cpp hands the line to the squad chat first and bots.cpp to the bots right after, so the squad chat waits
-- a moment (a player timer) and then asks the bots whether their code took the line. A line takes the bots' way out only
-- through xi.bots.untaken (the party talk branch, or an order no bot here took); every other way out of their handlers is
-- a line they took.
--   luajit test_bots_line_taken.lua <server root>
local root = assert(arg[1], 'usage: test_bots_line_taken.lua <server root>')
local passed = 0
local failed = 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')

    return text:sub(a, b)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

local now = 1000000
local realTime = os.time
os.time = function(t)
    if t ~= nil then
        return realTime(t)
    end

    return now
end

-- (2026-12-15) alliances switched on: the one-answer rule is theirs (off, every line goes to the squad chat at once, below)
local allies = true
xi = { bots = {}, squad = { alliancesOn = function() return allies end }, objType = { PC = 1, TRUST = 4 } }
BotIsBot = function(id) return id >= 16000000 end

-- the player, with the game's entity timer (run by hand below, after the bots read the line)
local timers = {}
local function newPlayer(id, name, party)
    local p = { id = id, name = name, party = party }
    p.getID = function() return id end
    p.getName = function() return name end
    p.getParty = function() return p.party end
    p.getAlliance = function() return p.party end
    p.getObjType = function() return xi.objType.PC end
    p.timer = function(self, ms, fn) timers[#timers + 1] = { who = self, fn = fn } end
    return p
end

local function member(id, kind)
    return { getID = function() return id end, getObjType = function() return kind end }
end

-- squad.lua: the helper's own checks pass (chat on, a mate out, the owner); what goes to the helper is kept
local sent = {}
local squadSrc = readAll(root .. '/modules/custom/lua/squad.lua')
local onParty = cut(squadSrc, 'xi%.squad%.onPartyChat = function%(player, text%)', '\nend\n', 'onPartyChat')
compile(string.format([[
local chatEnabled, chatHasActive, chatClean, chatSend = ...
%s
]], onParty), 'squad.lua onPartyChat')(
    function() return true end,
    function() return true end,
    function(t) return (tostring(t or ''):gsub('[\r\n\t]', ' ')) end,
    function(kind, name, text) sent[#sent + 1] = { kind = kind, name = name, text = text } end)
xi.squad.visitor = function() return false end
xi.squad.chatOwnerOk = function() return true end
xi.squad.lineTaken = function() return false end

-- bots.lua: what the bots' code says about a line
local botsSrc = readAll(root .. '/modules/custom/lua/bots.lua')
compile(cut(botsSrc, 'xi%.bots%.TALK_SECONDS =', 'xi%.bots%.lineTaken = function.-\nend\n', 'lineTaken'), 'bots.lua lineTaken')()
check(type(xi.bots.untaken) == 'function' and type(xi.bots.lineTaken) == 'function', 'bots.lua has xi.bots.untaken and xi.bots.lineTaken')
-- the two ways out of the bots' party line handler that are not theirs: the party talk branch and an order nobody took
local handler = cut(botsSrc, 'xi%.bots%.partyOrder = function%(player, text%)', '\nxi%.bots%.partyWords = xi%.bots%.partyOrder', 'partyOrder')
local _, untakenCalls = handler:gsub('xi%.bots%.untaken%(player, text%)', '')
check(untakenCalls == 3, string.format('the party line handler marks a line untaken in three places: talk, an order no bot took, a stay no bot took (%d)', untakenCalls))
check(handler:find('if word == nil then\n        xi%.bots%.untaken%(player, text%)') ~= nil, 'one of them is the party talk branch')
-- (2026-12-15) a near miss ("twnk swap raninja", "reraise rasaint") is answered by alliance_calls.lua C.nearMiss before the
-- talk branch marks the line untaken: the line stays taken and the squad chat does not answer it
local nearAt = handler:find('calls%.nearMiss%(player, text%)')
local talkAt = handler:find('if word == nil then\n        xi%.bots%.untaken%(player, text%)')
check(nearAt ~= nil and talkAt ~= nil and nearAt < talkAt and handler:find('calls%.nearMiss%(player, text%)\n    then\n.-\n        return\n    end') ~= nil,
    'a near miss is answered before the talk branch, and the handler returns (the line is not marked untaken)')

-- a line said in party chat: the squad chat first, then the bots (handled = their code took it), then the timer
local function say(player, text, handled, botsText)
    timers = {}
    xi.squad.onPartyChat(player, text)
    if not handled then
        xi.bots.untaken(player, botsText or text)
    end

    for _, t in ipairs(timers) do
        t.fn(t.who)
    end

    return #timers
end

-- a party with a squadmate on a body (a bot character)
local zelko = newPlayer(1, 'Zelko', {})
zelko.party = { zelko, member(16000245, xi.objType.PC), member(16000021, xi.objType.PC) }

local n = #sent
check(say(zelko, 'pt2 stay', true) == 1 and #sent == n, '"pt2 stay", taken by the bots: the squad chat does not answer it')
check(say(zelko, 'pt1 follow', true) == 1 and #sent == n, '"pt1 follow", taken: no second answer')
check(say(zelko, 'koten go war/mnk', true) == 1 and #sent == n, 'a job line job talk took: no second answer')
check(say(zelko, 'cure me', true) == 1 and #sent == n, 'a spell request the bots took: no second answer')
check(say(zelko, 'twnk swap raninja', true) == 1 and #sent == n, 'a near miss the server answered: the squad chat does not answer it')
check(say(zelko, 'how was your day?', false) == 1 and #sent == n + 1 and sent[#sent].text == 'how was your day?',
    'small talk no code took: the squad chat answers it')
-- the bots read auto-translate phrases without the braces the squad chat keeps: the same line
check(say(zelko, '{ Hello! } how are you', false, 'Hello! how are you') == 1 and #sent == n + 2, 'auto-translate: the same line in both paths')
-- an untaken mark is for that line only, and only for a moment
xi.bots.untaken(zelko, 'hello there')
check(xi.bots.lineTaken(zelko, 'hello there') == false, 'the line marked untaken is not taken')
check(xi.bots.lineTaken(zelko, 'stay') == true, 'another line is taken (a bot is in the party)')
now = now + xi.bots.TALK_SECONDS + 1
check(xi.bots.lineTaken(zelko, 'hello there') == true, 'the mark is gone after a few seconds')

-- a party with Classic squad mates only (no bot characters): nothing changes, the squad chat hears every line
local solo = newPlayer(2, 'Solo', {})
solo.party = { solo, member(5001, xi.objType.TRUST) }
n = #sent
check(say(solo, 'follow', true) == 1 and #sent == n + 1, 'Classic squad mates only: the squad chat still hears "follow"')
-- a line a Classic squad mate's request took (xi.squad.lineTaken) is left alone at once, as before
xi.squad.lineTaken = function() return true end
check(say(solo, 'sneak me', true) == 0 and #sent == n + 1, 'a request a Classic squad mate took: no answer, no wait')
xi.squad.lineTaken = function() return false end

-- (2026-12-15) alliances switched off: the release, every line goes to the squad chat at once, a bot's order too
allies = false
n = #sent
check(say(zelko, 'pt2 stay', true) == 0 and #sent == n + 1, 'alliances off: "pt2 stay" goes to the squad chat at once, as in the release')
allies = true

-- without the bots (no xi.bots.lineTaken): sent at once, as before
local keep = xi.bots.lineTaken
xi.bots.lineTaken = nil
check(say(solo, 'hi', true) == 0 and #sent == n + 2, 'without the bots module: the line goes to the squad chat at once')
xi.bots.lineTaken = keep

os.time = realTime
io.write(string.format('test_bots_line_taken: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
