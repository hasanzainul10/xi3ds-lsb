-- "No squad or bot chatter" (QUIET_CHATTER) keeps the answers to what you asked or ordered, run on the real code: the rule's
-- BotChat wrapper (squad.lua xi.squad.quietBots), xi.bots.answer (bots.lua) and job talk's delivery (bots_live_jobtalk.lua)
-- are cut out of their files. (2026-12-13, SprinklesAK: with the rule on, a request that could not be done failed without a
-- word, and a job change or a shopping trip asked in party chat was done in silence.)
--   luajit test_bots_quiet_answers.lua <server root>
local root = assert(arg[1], 'usage: test_bots_quiet_answers.lua <server root>')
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

-- the text from the first match of `from` to the end of the first match of `to` after it
local function cut(text, from, to, name)
    local a = assert(text:find(from), name .. ': start not found')
    local _, b = text:find(to, a)
    assert(b, name .. ': end not found')

    return text:sub(a, b)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

local squadSrc = readAll(root .. '/modules/custom/lua/squad.lua')
local botsSrc = readAll(root .. '/modules/custom/lua/bots.lua')
local jobtalkSrc = readAll(root .. '/modules/custom/lua/bots_live_jobtalk.lua')
local itemsSrc = readAll(root .. '/modules/custom/v2/items.lua')
local teleSrc = readAll(root .. '/modules/custom/lua/bots_tele.lua')

-- the game's own functions, as bots.cpp registers them
local said = {}
local emoted = 0
local told = {}
BotChat = function(id, kind, text)
    said[#said + 1] = { id = id, kind = kind, text = text }
    return true
end

BotEmote = function()
    emoted = emoted + 1
    return true
end

BotTell = function(id, to, text)
    told[#told + 1] = { id = id, to = to, text = text }
    return true
end

xi = { settings = { main = { QUIET_CHATTER = 0 } }, squad = {}, bots = {} }

compile((cut(squadSrc, 'xi%.squad%.quiet = function', '\nend\nxi%.squad%.MAX_SLOTS', 'quiet'):gsub('xi%.squad%.MAX_SLOTS$', '')), 'quiet')()
compile(cut(botsSrc, 'xi%.bots%.answer = function', '\nend\n', 'answer'), 'answer')()
check(type(xi.squad.quietBots) == 'function' and type(xi.bots.answer) == 'function', 'the rule and xi.bots.answer are cut out')

local function reset()
    said, told, emoted = {}, {}, 0
end

local function quiet(on)
    xi.settings.main.QUIET_CHATTER = on and 1 or 0
end

-- before the first log in: the rule has not wrapped BotChat yet, an answer still goes out
reset()
check(xi.bots.answer(1, 4, 'ok') == true and #said == 1, 'before the rule wraps BotChat, an answer goes through the game function')

xi.squad.quietBots() -- (the first log in)
check(BotChatLoud ~= nil and BotChat ~= BotChatLoud, 'the rule wraps BotChat at the first log in')

-- rule off: nothing changes
quiet(false)
reset()
BotChat(1, 0, 'nice weather')
xi.bots.answer(1, 4, "can't get to Mira")
BotEmote(1, nil, 1, 0)
check(#said == 2 and emoted == 1, 'rule off: chatter, answers and emotes all go out')

-- rule on: chatter and emotes are dropped, answers go out
quiet(true)
reset()
check(BotChat(1, 0, 'nice weather') == false and #said == 0, 'rule on: chatter is dropped')
check(BotEmote(1, nil, 1, 0) == false and emoted == 0, 'rule on: emotes are dropped')
xi.bots.answer(1, 4, "can't get to Mira")
check(#said == 1 and said[1].text == "can't get to Mira" and said[1].kind == 4, 'rule on: an answer is said in party chat')

-- job talk's delivery: an answer goes out with the rule on, a line it says by itself does not; a tell always does
local L = {}
L.extend = function(tbl, name, _, fn)
    local old = tbl[name]
    tbl[name] = function(...)
        return fn(old, ...)
    end
end

local env = setmetatable({ L = L, TYPE_CPS = 7 }, { __index = _G })
local delivery = cut(jobtalkSrc, 'local outbox = {}', '\nend%)\n', 'delivery')
local makeQueue = compile(delivery .. '\nreturn queue\n', 'delivery')
setfenv(makeQueue, env)
local queue = makeQueue()
local bot = {
    getID = function()
        return 7
    end,
}

local realTime = os.time
local function deliver()
    os.time = function()
        return realTime() + 600
    end

    xi.bots.onTick()
    os.time = realTime
end

quiet(true)
reset()
queue(bot, 'Sprinkles', 'party', 'sure, going whm', 0)
queue(bot, 'Sprinkles', 'party', 'my bags are full, can I go sell?', 0, true)
queue(bot, 'Sprinkles', 'tell', 'sure, going whm', 0)
deliver()
check(#said == 1 and said[1].text == 'sure, going whm', 'rule on: job talk says its answer in party chat, not its own line')
check(#told == 1, 'rule on: a tell answer still goes out')

quiet(false)
reset()
queue(bot, 'Sprinkles', 'party', 'sure, going whm', 0)
queue(bot, 'Sprinkles', 'party', 'my bags are full, can I go sell?', 0, true)
deliver()
check(#said == 2, 'rule off: job talk says both')

-- the answers in the files use xi.bots.answer
local requests = cut(botsSrc, 'local function spellRequest', '\nxi%.bots%.squadOrder = function', 'requests')
check(not requests:find('[^%w_]chat%(') and select(2, requests:gsub('answer%(', '')) >= 15,
    'bots.lua: every party line of a request answer goes through answer()')
check(itemsSrc:find('xi%.bots%.answer') ~= nil, 'v2/items.lua: an item request is answered through xi.bots.answer')
check(select(2, teleSrc:gsub('xi%.bots%.answer%(', '')) == 2, 'bots_tele.lua: the Teleport deal answers through xi.bots.answer')
check(select(2, jobtalkSrc:gsub("'party', text, [^\n]-, true%)", '')) == 7, 'bots_live_jobtalk.lua: the seven lines a bot says by itself are chatter')

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
