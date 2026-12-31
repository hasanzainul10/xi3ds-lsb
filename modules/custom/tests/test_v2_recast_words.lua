-- (2026-12-16, Discord mark devlin: "I really wish I could see the cool down timers") "/p Fox recast": a body says which of its
-- job abilities are on cooldown (custom/v2/requests.lua Q.recasts, V2BodyRecasts of v2_body.cpp). The real requests.lua on
-- small stand-ins.
--   luajit test_v2_recast_words.lua <server root>
local ROOT = assert(arg[1], 'usage: test_v2_recast_words.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

xi = { v2 = {} }
-- abilities 44 Sneak Attack and 46 Trick Attack (recasts 64, 66), 97 Phantom Roll and 98 Fighter's Roll (both recast 193)
local ABILITIES = { [44] = { 'sneak_attack', 64 }, [46] = { 'trick_attack', 66 }, [97] = { 'phantom_roll', 193 }, [98] = { 'fighters_roll', 193 },
    [35] = { 'provoke', 5 } }
GetAbility = function(id)
    local a = ABILITIES[id]
    if a == nil then return nil end
    return { getName = function() return a[1] end, getRecastID = function() return a[2] end }
end
dofile(ROOT .. '/modules/custom/v2/requests.lua')
local Q = xi.v2.requests

local running = {}
V2BodyRecasts = function(id) return running[id] or {} end
local said = {}
local function bot(id, name)
    local b = { id = id, name = name }
    function b:getID() return self.id end
    function b:getName() return self.name end
    function b:timer(_, fn) fn(self) end
    return b
end
local fox, ana = bot(1, 'Fox'), bot(2, 'Ana')
local E = { say = function(b, line) said[#said + 1] = b:getName() .. ': ' .. line end }

-- names
check(Q.recastName(64) == 'Sneak Attack', 'one ability on its recast: its name - ' .. Q.recastName(64))
check(Q.recastName(193) == 'Phantom Roll', 'a shared recast: the group\'s name - ' .. Q.recastName(193))
check(Q.recastName(999) == 'recast 999', 'an unknown recast: its number')

-- the lines that ask
check(Q.recastAsked('recast', { fox, ana }) ~= nil and #Q.recastAsked('recast', { fox, ana }) == 2, '"recast": each one')
check(#Q.recastAsked('Fox recast?', { fox, ana }) == 1 and Q.recastAsked('fox cd', { fox, ana })[1] == fox, '"Fox recast?" / "fox cd": Fox only')
check(#Q.recastAsked('all cooldowns', { fox, ana }) == 2, '"all cooldowns": each one')
check(Q.recastAsked('long recast', { fox, ana }) == nil and Q.recastAsked('recast cure', { fox, ana }) == nil and Q.recastAsked('cure', { fox, ana }) == nil,
    'talk and other requests: not this')

-- what they say
running[1] = { [64] = 34, [66] = 12, [193] = 75 }
said = {}
check(Q.recasts(nil, 'Fox recast', { fox, ana }, E) == true, 'answered')
check(#said == 1 and said[1] == 'Fox: on cooldown: Trick Attack 12s, Sneak Attack 34s, Phantom Roll 1:15', 'soonest first, minutes past 60 s - ' .. tostring(said[1]))
said = {}
Q.recasts(nil, 'recast', { fox, ana }, E)
check(#said == 2 and said[2] == 'Ana: all my abilities are ready', 'one with nothing running - ' .. tostring(said[2]))

-- a long list is cut to one line
local many = {}
for i = 1, 30 do many[1000 + i] = i end
running[2] = many
local line = Q.recastLine(ana)
check(#line <= 140 and line:find('and %d+ more$') ~= nil, 'a long list ends with "and N more" - ' .. line)

-- a crowd: without a name one of them asks for one; with a name as before; a full party still answers
local crowd = { fox, ana }
for i = 3, 17 do crowd[i] = bot(i, 'Mate' .. i) end
for _, text in ipairs({ 'recast', 'all recast' }) do
    said = {}
    check(Q.recasts(nil, text, crowd, E) == true and #said == 1 and said[1] == 'Fox: that is 17 of us: say whose, "Fox recast"', text .. ' of 17: a name is asked for - ' .. tostring(said[1]))
end
said = {}
Q.recasts(nil, 'ana recast', crowd, E)
check(#said == 1 and said[1]:find('^Ana: on cooldown') ~= nil, 'a name in a crowd: that one answers')
said = {}
Q.recasts(nil, 'recast', { fox, ana, crowd[3], crowd[4], crowd[5] }, E)
check(#said == 5, 'five in one party: each one answers, as before')

-- an older map server: not answered here
V2BodyRecasts = nil
check(Q.recasts(nil, 'recast', { fox }, E) == false, 'without V2BodyRecasts: not taken')

print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
