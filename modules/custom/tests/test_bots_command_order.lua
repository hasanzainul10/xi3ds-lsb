-- (2026-12-23, Discord Hasuko: "(Meursault) on it" after every press of the Squads menu's Attack button; "'on it' is constant
-- from any squadmate upon being issued an order") !squad attack and !squad stop are commands, not lines of party chat: the
-- order is carried out as the same word in party chat is, and no member answers it in party chat. A word TYPED in party chat
-- is answered as before. Run on the real code: xi.bots.commandOrder and the part of the party line handler that carries an
-- order out and answers it are cut out of bots.lua; squad.lua's !squad attack is read as text.
--   luajit test_bots_command_order.lua <server root>
local root = assert(arg[1], 'usage: test_bots_command_order.lua <server root>')
local passed, failed = 0, 0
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
    local a = assert(text:find(from, 1, true), name .. ': start not found')
    local b = assert(text:find(to, a + 1, true), name .. ': end not found')
    return text:sub(a, b - 1)
end

local function compile(code, name)
    return assert((loadstring or load)(code, '=' .. name))
end

local botsSrc = readAll(root .. '/modules/custom/lua/bots.lua')
local squadSrc = readAll(root .. '/modules/custom/lua/squad.lua')

-- ---------------------------------------------------------------- the world
local zoneId = 100
xi = { bots = {}, objType = { PC = 1 }, v2 = { party = {} } }
local oneVoice, allies = true, false
xi.v2.party.requestsOn = function() return oneVoice end
xi.v2.party.alliancesOn = function() return allies end
BotIsBot = function(id) return id >= 16000000 end
local did = {}
BotStop = function(id) did[#did + 1] = 'stop ' .. id end
BotAttackOff = function(id) did[#did + 1] = 'off ' .. id end
BotAttack = function(id) did[#did + 1] = 'attack ' .. id end
BotFollow = function(id) did[#did + 1] = 'follow ' .. id end
xi.bots.stayOrFollow = function(member, st, word) st.mode = word end
xi.bots.stopMember = function() return false end

local timers = {}
local function newMember(id, name)
    local m = { id = id, name = name, locals = {} }
    m.getID = function() return id end
    m.getName = function() return name end
    m.getObjType = function() return xi.objType.PC end
    m.getZoneID = function() return zoneId end
    m.isAlive = function() return true end
    m.isDead = function() return false end
    m.setLocalVar = function(self, k, v) self.locals[k] = v end
    m.timer = function(self, ms, fn) timers[#timers + 1] = { who = self, fn = fn } end
    return m
end

local you = newMember(1, 'Hasuko')
local meursault, ryoshu = newMember(16000301, 'Meursault'), newMember(16000302, 'Ryoshu')
you.getParty = function() return { you, meursault, ryoshu } end
local foe = { getID = function() return 17000001 end, getTargID = function() return 77 end }

-- ---------------------------------------------------------------- 1. the handler's own part: an order is carried out and answered
-- from where every bot obeys to where an order nobody took is marked; its upvalues are given as arguments
local block = cut(botsSrc, '    -- (v0.3.3, G18) every bot obeys, one of them answers', '    if not obeyed then\n', 'the order part')
check(block:find('if line and not silent and not (oneVoice and answered) then', 1, true) ~= nil,
    'the answer is said only when the order is not silent')
local carry = compile(string.format([[
local player, word, read, calls, state, answer, attackLine, silent, petsMod, MELEE_STOP = ...
%s
return obeyed, attackers
]], block), 'bots.lua the order part')

local function order(word, silent)
    did, timers = {}, {}
    local said, state = {}, {}
    local obeyed, attackers = carry(you, word, { foe = word == 'attack' and foe or nil }, nil, state,
        function(b, kind, line) said[#said + 1] = { who = b.name, kind = kind, line = line } end, 'on it', silent, nil, 3)
    for _, t in ipairs(timers) do
        t.fn(t.who)
    end

    return said, obeyed, #attackers, state
end

local said, obeyed, n, state = order('attack', false)
check(obeyed and n == 2 and #did == 4, 'a typed "attack": both members go for the monster')
check(#said == 1 and said[1].line == 'on it' and said[1].kind == 4, 'a typed "attack": one of them answers "on it" in party chat, as before')

said, obeyed, n, state = order('attack', true)
check(obeyed and n == 2 and #did == 4 and state[meursault.id].attacking == foe.getID() and state[ryoshu.id].attacking == foe.getID(),
    '!squad attack (silent): both members go for the monster all the same')
check(#said == 0, '!squad attack (silent): nobody says "on it"')

said, obeyed = order('stop', true)
check(obeyed and #said == 0 and did[1] == 'off ' .. meursault.id, '!squad stop (silent): they break off, nobody says "stopping"')
said = order('stop', false)
check(#said == 1 and said[1].line == 'stopping', 'a typed "stop" is answered "stopping", as before')

oneVoice = false
said = order('follow', false)
check(#said == 2 and said[1].line == 'k, following', 'without the one-voice rule each member answers a typed word, as before')
said = order('attack', true)
check(#said == 0, '... and none of them answers a command')
oneVoice = true

-- the mark is read once, when the handler starts: its answers are said a moment later, after the command is over
check(botsSrc:find("local silent = xi.bots.orderSilent == true", 1, true) ~= nil, 'the handler reads the mark once, as a local')
local handler = cut(botsSrc, 'xi.bots.partyOrder = function(player, text)', '\nxi.bots.partyWords = xi.bots.partyOrder', 'partyOrder')
local readAt = handler:find('local silent = xi.bots.orderSilent == true', 1, true)
local useAt = handler:find('if line and not silent and not (oneVoice and answered) then', 1, true)
check(readAt ~= nil and useAt ~= nil and readAt < useAt, '... inside the party line handler, before the answers')
-- an order that cannot be carried out is still answered with the reason
local why = cut(handler, 'local why = xi.bots.orderProblem(player, read.foe)', 'player:setLocalVar(\'ORDER_DROP_SAID\', 0)', 'the problem answer')
check(why:find('answer(b, 4, line)', 1, true) ~= nil and why:find('silent', 1, true) == nil,
    'an order that cannot be carried out is still answered with the reason, for a command too')

-- ---------------------------------------------------------------- 2. xi.bots.commandOrder
compile(cut(botsSrc, 'xi.bots.commandOrder = function(player, word)', '\n-- (2026-11-23, Yenkei) !squad attack', 'commandOrder'), 'bots.lua commandOrder')()
check(type(xi.bots.commandOrder) == 'function', 'bots.lua has xi.bots.commandOrder')
local seen = {}
xi.bots.partyOrder = function(player, text, extra)
    seen[#seen + 1] = { player = player, text = text, extra = extra, silent = xi.bots.orderSilent }
end
check(xi.bots.commandOrder(you, 'attack') == true and #seen == 1 and seen[1].player == you and seen[1].text == 'attack' and seen[1].extra == nil,
    'it hands the word to the party line handler (the one in place now: the raid calls and job talk read it first)')
check(seen[1].silent == true and xi.bots.orderSilent == nil, 'the mark is on while the handler runs, and off after')
xi.bots.partyOrder = function() error('boom') end
local realPrint, printed = print, {}
print = function(s) printed[#printed + 1] = tostring(s) end
local ok = xi.bots.commandOrder(you, 'stop')
print = realPrint
check(ok == false and xi.bots.orderSilent == nil and #printed == 1 and printed[1]:find('command order', 1, true) ~= nil,
    'a handler that fails: the mark is off again, one line in the log')
-- a typed line right after a command is answered again
seen = {}
xi.bots.partyOrder = function(player, text) seen[#seen + 1] = xi.bots.orderSilent end
xi.bots.commandOrder(you, 'attack')
xi.bots.partyOrder(you, 'attack')
check(seen[1] == true and seen[2] == nil, 'a line typed after a command is not silent')

-- ---------------------------------------------------------------- 3. squad.lua: !squad attack and !squad stop use it
local attack = cut(squadSrc, "    if action == 'attack' or action == 'stop' then", "    if action == 'pose' and player:getGMLevel() > 0 then", '!squad attack')
check(attack:find("local order = type(xi.bots.commandOrder) == 'function' and xi.bots.commandOrder or xi.bots.partyOrder", 1, true) ~= nil,
    '!squad attack / !squad stop give the order through xi.bots.commandOrder (an older bots.lua: partyOrder, as before)')
check(attack:find("pcall(order, player, stop and 'stop' or 'attack')", 1, true) ~= nil and
    attack:find("pcall(xi.bots.partyOrder, player", 1, true) == nil, '... and no longer as a line of party chat')

io.write(string.format('test_bots_command_order: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
