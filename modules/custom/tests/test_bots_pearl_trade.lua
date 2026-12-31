-- LuaJIT modules/custom/tests/test_bots_pearl_trade.lua <server root>
-- The C++ trade handler is a stand-in. It can acknowledge delivery only after both sides confirm.
local root = assert(arg[1], 'server root required')
local clock = 10000
os.time = function()
    return clock
end

local total = 0
local function check(result, reason)
    assert(result, reason)
    total = total + 1
end

local people, vars, trades, tells, jobs = {}, {}, {}, {}, {}
local status, failMove, squad, invites, returns
xi = { bots = {}, v2 = { party = { shell = {} } } }
function xi.bots.state(id)
    return jobs[id]
end

function xi.v2.party.shell.takesPearl(id)
    return squad == id
end

function GetServerVariable(name)
    return vars[name] or 0
end

function SetServerVariable(name, value)
    vars[name] = value
end

function GetPlayerByID(id)
    return people[id]
end

function GetPlayerByName(name)
    for _, who in pairs(people) do
        if who.name == name then
            return who
        end
    end
end

function BotList()
    return {}
end

function BotTell(_, _, text)
    table.insert(tells, text)
end

function BotStop(id)
    people[id].stopped = true
end

function BotIsOnline(id)
    return people[id] ~= nil
end

function BotTradePearl(id, playerId, shell, action)
    assert(shell == 42)
    if action == 'check' then
        return status
    elseif action == 'invite' then
        local b, p = people[id], people[playerId]
        if status ~= 'ready' or b.zone ~= p.zone or b:checkDistance(p) > 6 then
            return 'away'
        end

        invites = invites + 1
        trades[id] = playerId
        return 'open'
    elseif action == 'wait' then
        return trades[id] == playerId and status == 'ready' and 'open' or 'closed'
    elseif action == 'cancel' then
        if trades[id] == playerId then
            trades[id] = nil
        end

        return 'closed'
    elseif action == 'return' then
        returns = returns + 1
        return trades[id] and 'busy' or 'ready'
    end

    error(action)
end

local function character(id, name, zone, x)
    local c = { id = id, name = name, zone = zone, x = x, level = 55, vars = {} }
    people[id] = c
    function c:getID()
        return self.id
    end

    function c:getName()
        return self.name
    end

    function c:getMainLvl()
        return self.level
    end

    function c:getZoneID()
        return self.zone
    end

    function c:getCharVar(key)
        return self.vars[key] or 0
    end

    function c:setCharVar(key, value)
        self.vars[key] = value
    end

    function c:isDead()
        return self.dead
    end

    function c:isEngaged()
        return self.engaged
    end

    function c:getPartyLeader()
        return self.leader
    end

    function c:hasPreventActionEffect()
        return self.held
    end

    function c:getPos()
        return { x = self.x, y = 0, z = 0, rot = 12 }
    end

    function c:checkDistance(other)
        return math.abs(self.x - other.x)
    end

    function c:setPos(x, _, _, _, area)
        if failMove == 'error' then
            error('simulated zone failure')
        elseif not failMove then
            self.x = x
            self.zone = area or self.zone
        end
    end

    function c:addLinkpearl()
        error('a tell must not insert items')
    end

    return c
end

local ls = dofile(string.format('%s/modules/custom/lua/bots_ls.lua', root))
local bot, player
local function reset()
    vars = { ['[Bots]LS1'] = 42, ['[Bots]LSGen1'] = 3, ['[Bots]LSType1'] = 4, ['[Bots]LSSeed'] = 20 }
    people, trades, tells, jobs = {}, {}, {}, {}
    status, failMove, squad, invites, returns = 'ready', false, nil, 0, 0
    bot = character(9100, 'Mira', 10, 90)
    bot:setCharVar('[Bot]LS', 1)
    bot:setCharVar('[Bot]LSGen', 3)
    player = character(1, 'Adventurer', 11, 50)
    ls._reset()
end

local function ask()
    check(ls.askedPearl(bot, player.name, 'Can I join your LS?'), 'a tell was ignored')
end

local function missed()
    check(not ls.delivering(bot.id) and not trades[bot.id], 'request leaked')
    check(player:getCharVar('[Bots]LS') == 0 and not vars['[Bots]LSPlayer1'], 'membership on failed request')
end

local function invite()
    ask()
    ls.deliveriesTick()
    ls.deliveriesTick()
    check(trades[bot.id] == 1 and invites == 1, 'missing or duplicate trade')
end

reset()
check(not ls.askedPearl(bot, player.name, 'hello'), 'unrelated tell')
player.level = 54
ask()
check(tells[1]:find('55+', 1, true), 'endgame level')
missed()
player.level = 55
ask()
check(ls.delivering(bot.id) and player:getCharVar('[Bots]LS') == 0, 'no immediate grant')
check(BotRequestedPearl(bot, player, false) == 0, 'premature trade')
ls.deliveriesTick()
check(bot.zone == player.zone and bot.stopped and bot.x == 51 and invites == 0, 'warp first')
people[bot.id] = nil
ls.deliveriesTick()
check(ls.delivering(bot.id) and invites == 0, 'wait through a zone transition')
people[bot.id] = bot
ls.deliveriesTick()
ask()
local other = character(2, 'Other', 11, 50)
check(ls.askedPearl(bot, other.name, 'linkpearl please'), 'a second requester should get a reply')
local second = character(9101, 'Another', 11, 50)
second:setCharVar('[Bot]LS', 1)
check(ls.askedPearl(second, player.name, 'linkpearl please') and not ls.delivering(second.id), 'parallel pearl requests')
check(BotRequestedPearl(bot, other, false) == 0, 'wrong player')
check(BotRequestedPearl(bot, player, false) == 42, 'wrong shell')
check(invites == 1 and player:getCharVar('[Bots]LS') == 0, 'accept is not a delivery')
trades[bot.id] = nil
check(BotRequestedPearl(bot, player, true) == 42, 'successful exchange')
check(BotRequestedPearl(bot, player, true) == 0, 'duplicate completion')
ls.deliveriesTick()
check(player:getCharVar('[Bots]LS') == 1 and player:getCharVar('[Bots]LSGen') == 3, 'membership missing')
check(vars['[Bots]LSPlayer1'] == 1 and player:getCharVar('[Bots]LSNew') == 1, 'welcome missing')
check(returns == 1 and bot.zone == 10 and bot.x == 90 and not ls.delivering(bot.id), 'home position lost')

for _, reason in ipairs({ 'full', 'owned', 'busy', 'away' }) do
    reset()
    status = reason
    ask()
    check(#tells == 1 and not bot.stopped and invites == 0, 'preflight failure')
    missed()
end

for _, reason in ipairs({ 'leader', 'dead', 'engaged', 'held', 'squad', 'timer', 'hunt' }) do
    reset()
    if reason == 'squad' then
        squad = bot.id
    elseif reason == 'timer' then
        bot:setCharVar('[Bot]BackAt', clock + 20)
    elseif reason == 'hunt' then
        jobs[bot.id] = { hunt = {} }
    else
        bot[reason] = true
    end

    ask()
    missed()
end

for _, reason in ipairs({ 'cancel', 'out', 'leave', 'logout', 'late', 'level', 'generation', 'bag' }) do
    reset()
    invite()
    if reason == 'cancel' then
        trades[bot.id] = nil
    elseif reason == 'out' then
        bot.engaged = true
    elseif reason == 'leave' then
        player.zone = 12
    elseif reason == 'logout' then
        people[player.id] = nil
    elseif reason == 'late' then
        clock = clock + 61
        check(BotRequestedPearl(bot, player, false) == 0, 'late confirmation')
    elseif reason == 'level' then
        player.level = 54
        check(BotRequestedPearl(bot, player, false) == 0, 'level changed')
    elseif reason == 'generation' then
        bot:setCharVar('[Bot]LSGen', 4)
        check(BotRequestedPearl(bot, player, false) == 0, 'old shell')
    else
        status = 'full'
    end

    ls.deliveriesTick()
    missed()
end

reset()
ask()
ls.deliveriesTick()
people[player.id], people[bot.id] = nil, nil
ls.deliveriesTick()
people[bot.id] = bot
ls.deliveriesTick()
check(returns == 1 and bot.zone == 10, 'disconnected while zoning')
missed()

reset()
failMove = true
ask()
ls.deliveriesTick()
clock = clock + 31
ls.deliveriesTick()
missed()
check(invites == 0, 'failed teleport offered a pearl')
reset()
failMove = 'error'
ask()
ls.deliveriesTick()
missed()
reset()
bot.zone = player.zone
invite()
check(bot.x == 51, 'same zone warp')
trades[bot.id] = nil
ls.deliveriesTick()
check(bot.x == 90 and bot.zone == player.zone, 'same zone return')
missed()
reset()
bot.zone, bot.x = player.zone, player.x
invite()
trades[bot.id] = nil
ls.deliveriesTick()
check(returns == 0 and bot.x == player.x, 'unnecessary teleport')
missed()
for _, mode in ipairs({ 0, 1, 2, 3, 4, 6 }) do
    reset()
    player:setCharVar('[HC]Mode', mode)
    invite()
    check(BotRequestedPearl(bot, player, false) == 42, 'free pearl unavailable for a character mode')
    trades[bot.id] = nil
    check(BotRequestedPearl(bot, player, true) == 42 and player:getCharVar('[Bots]LS') == 1, 'membership missing')
    ls.deliveriesTick()
    check(player:getCharVar('[HC]Mode') == mode and not ls.delivering(bot.id), 'delivery changed character mode')
end

-- Exercise the real scheduler predicates without starting the bot population, world or compiler.
local function predicate(file, signature, suffix, context)
    local path = string.format('%s/modules/custom/lua/%s.lua', root, file)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local start = assert(text:find(signature, 1, true))
    local _, last = assert(text:find('\nend\n', start, true))
    local code = string.format('%s\nreturn %s', text:sub(start, last), suffix)
    return setfenv(assert(loadstring(code, path)), context)()
end

reset()
do
    -- (as bots.lua sets it)
    local f = assert(io.open(root .. '/modules/custom/lua/bots.lua', 'rb'))
    local text = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local code = assert(text:match('(xi%.bots%.deliveringPearl = function%(id%).-\n    end\n)'))
    assert(loadstring('local linkshells = ...\n' .. code))(ls)
end

jobs[bot.id] = {}
local env = setmetatable({
    cfg = { enabled = true },
    L = {},
    T = {},
    H = { QUEST_HELP_LEVELS = 10, warmingUp = function() return false end },
    PARTY_MIN_LVL = 10,
    MIN_LEVEL = 20,
    state = jobs,
    offers = {},
    deals = {},
    botJobs = {},
    weaponOn = function() return true end,
    realPlayerParty = function() return false end,
}, { __index = _G })
function bot:isAlive()
    return not self.dead
end

function bot:getPartySize()
    return 1
end

local leave = predicate('bots_life', 'local function canLeave(', 'canLeave', env)
local free = predicate('bots_bcnm', 'local function free(', 'free', env)
local parts = 'bots_hunt_parties'
env.bringingPearl = predicate(parts, 'local function bringingPearl(', 'bringingPearl', env)
local party = predicate(parts, 'local function freeForParty(', 'freeForParty', env)
local mission = predicate(parts, 'local function lonely(', 'lonely', env)
local helpers = predicate(parts, 'function H.questHelpers(', 'H.questHelpers', env)
env.T.busy = predicate('bots_tele', 'function T.busy(', 'T.busy', env)
local idle = predicate('bots_tele', 'local function idle(', 'idle', env)
ls.setup(nil, env.T)

local function selectionChecks(reserved)
    check(leave(bot.id) == not reserved, 'session turnover')
    check(leave(bot.id, true) == not reserved, 'roster reduction')
    check((free(bot.id) == bot) == not reserved, 'orb trip or battlefield assignment')
    check((party(bot.id) == bot) == not reserved, 'hunt assignment')
    check((mission(bot.id) == bot) == not reserved, 'mission assignment')
    check(#helpers(player, 1) == (reserved and 0 or 1), 'quest assignment')
    check(idle(bot) == not reserved, 'teleport assignment')
end

selectionChecks(false)
for _, pending in ipairs({ env.offers, env.deals, env.botJobs }) do
    pending[bot.id] = {}
    ask()
    missed()
    pending[bot.id] = nil
end

jobs[bot.id].errand = {}
ask()
missed()
jobs[bot.id].errand = nil
ask()
selectionChecks(true)
ls.deliveriesTick()
selectionChecks(true)
ls.deliveriesTick()
selectionChecks(true)
env.cfg.enabled = false
check(leave(bot.id, true), 'explicitly disabling the bots must still work')
env.cfg.enabled = true
trades[bot.id] = nil
ls.deliveriesTick()
selectionChecks(false)
missed()

-- On an errand of its own (bot_travel.lua travel.go): nobody takes it along, its session does not end
xi.botTravel = { onErrand = function(id) return id == bot.id end }
check(not leave(bot.id), 'on an errand: session turnover')
env.cfg.enabled = false
check(leave(bot.id, true), 'on an errand: disabling the bots still works')
env.cfg.enabled = true
check(free(bot.id) == nil, 'on an errand: orb trip or battlefield assignment')
check(party(bot.id) == nil, 'on an errand: hunt assignment')
check(mission(bot.id) == nil, 'on an errand: mission assignment')
check(#helpers(player, 1) == 0, 'on an errand: quest assignment')
check(not idle(bot), 'on an errand: teleport assignment')
xi.botTravel = nil
selectionChecks(false)
invites = 0
invite()
clock = clock + 61
ls.deliveriesTick()
selectionChecks(false)
missed()
ls.setup(nil, nil)

reset()
BotTradePearl = nil
ask()
missed()
print(string.format('test_bots_pearl_trade: %d checks passed', total))
