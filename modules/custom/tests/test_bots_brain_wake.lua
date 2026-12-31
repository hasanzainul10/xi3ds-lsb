-- (2026-12-12) a squad mate's brain starts again when the game cleared its timers (battlefield.cpp RemoveEntity: a battlefield won,
-- lost or out of time). The real schedule, startBrain and wakeStopped are cut out of bots.lua; a turn itself is a stand-in.
--   luajit test_bots_brain_wake.lua <server root>
local root = assert(arg[1], 'usage: test_bots_brain_wake.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local file = assert(io.open(root .. '/modules/custom/lua/bots.lua', 'rb'))
local source = file:read('*a'):gsub('\r\n', '\n')
file:close()
local function cut(from)
    local a = assert(source:find(from, 1, true), from .. ': not found')
    return source:sub(a, select(2, assert(source:find('\nend\n', a, true))))
end

local clock, said = 1000, {}
local env = setmetatable({
    os = { time = function() return clock end },
    print = function(s) said[#said + 1] = s end,
}, { __index = _G })
local online, chars, turns = {}, {}, {}
env.BotIsOnline = function(id) return online[id] == true end
env.GetPlayerByID = function(id) return chars[id] end
env.xi = { bots = {}, v2 = { requests = { drop = function() end } } }
env.turns = turns

local code = [[
local state, THINK_MS, loginCount, botExtras = {}, 1000, 0, nil
local broken = {}
local function wrapLeaveParty() end
local function chat() end
local think
]] .. cut('local function schedule(bot, token)') .. [[
think = function(bot, token) -- (the stand-in: its first lines are think's own)
    local id = bot:getID()
    local st = state[id]
    if not BotIsOnline(id) or not st or st.token ~= token then return end
    st.thoughtAt = os.time()
    turns[id] = (turns[id] or 0) + 1
    if broken[id] then return end
    schedule(bot, token)
end
]] .. cut('local function startBrain(bot, delay, hello)') .. cut('xi.bots.BRAIN_LOST_S, xi.bots.BRAIN_AGAIN_S') .. [[
return state, startBrain, broken
]]
local state, startBrain, broken = setfenv(assert(loadstring(code, '=brain')), env)()

-- the real think marks every turn, before anything in it can return or fail
local head = source:sub((assert(source:find('\nthink = function(bot, token)', 1, true))))
check(head:find('st.thoughtAt = os.time()', 1, true) < head:find('pcall(noticeChanges', 1, true), 'think marks its turn first')
check(cut('xi.bots.onTick = function()'):find('pcall(xi.bots.wakeStopped)', 1, true) ~= nil, 'the once-a-second tick looks')

local function character(id)
    local c = { timers = {} }
    c.getID = function() return id end
    c.getName = function() return 'Mira' .. id end
    c.timer = function(_, ms, fn) c.timers[#c.timers + 1] = { clock + ms / 1000, fn } end
    chars[id], online[id], state[id] = c, true, { mode = 'follow' }
    startBrain(c, 1500, false)
    return c
end
local function run(seconds)
    for _ = 1, seconds do
        clock = clock + 1
        for _, c in pairs(chars) do
            local due = c.timers
            c.timers = {}
            for _, t in ipairs(due) do
                if t[1] <= clock then t[2](c) else c.timers[#c.timers + 1] = t end
            end
        end
        env.xi.bots.wakeStopped()
    end
end

local a = character(1)
run(60)
check(turns[1] >= 55 and #said == 0 and #a.timers == 1, 'it thinks every second: left alone')

state[1].inArena = true
a.timers = {} -- (the battlefield put it out)
local before = turns[1]
run(5)
check(turns[1] == before, 'its timers are gone: it does nothing')
run(5)
check(turns[1] > before and #said == 1 and state[1].inArena == true, 'a few seconds later it thinks again, and knows it was in the arena')
before = turns[1]
run(20)
check(turns[1] - before == 20 and #a.timers == 1 and #said == 1, 'one brain, one turn a second')

-- an old brain that was only late cannot run beside the new one
local late = a.timers
a.timers = {}
run(8)
for _, t in ipairs(late) do a.timers[#a.timers + 1] = t end
before = turns[1]
run(60)
check(turns[1] - before <= 60 and #a.timers == 1, 'a late timer of the old brain does not make two')

-- zoning or logged out
a.timers, online[1], said = {}, false, {}
before = turns[1]
run(30)
check(turns[1] == before and #said == 0, 'between two areas or logged out: not touched')

-- a turn that fails every time: tried once a minute, not all the time
character(2)
broken[2] = true
run(125)
check(turns[2] >= 2 and turns[2] <= 4, 'a brain that stops at once again: at most once a minute')

-- a character that is not in the world
chars[1], online[1] = nil, true
check(pcall(env.xi.bots.wakeStopped), 'no character: nothing happens')

print(string.format('test_bots_brain_wake: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)