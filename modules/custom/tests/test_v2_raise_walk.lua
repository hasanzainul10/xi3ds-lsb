-- (2026-12-13) the walk to a fallen party member for a Raise rule (bots.lua xi.bots.raiseWalk): the real function with stand-ins.
--   luajit test_v2_raise_walk.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_raise_walk.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local f = assert(io.open(SERVER .. '/modules/custom/lua/bots.lua', 'rb'))
local src = f:read('*a'):gsub('\r\n', '\n')
f:close()
local from = assert(src:find('xi.bots.RAISE_STOP = 15', 1, true), 'raiseWalk not found')
local to = select(2, assert(src:find('\nend\n', src:find('xi.bots.raiseWalk = function', from, true), true)))
xi = { bots = {}, animation = { HEALING = 33 } }
assert(load(src:sub(from, to)))()

local now, calls, moving, casting = 1000, {}, false, false
local due
xi.bots.raiseDue = function(fallen, seconds) due = fallen.name .. ' ' .. seconds end
os.time = function() return now end
BotIsMoving = function() return moving end
BotStop = function() calls[#calls + 1] = 'stop'; moving = false end
BotFollow = function(_, who, dist) calls[#calls + 1] = 'follow ' .. who.name .. ' ' .. dist; moving = true end
BotHeal = function(_, on) calls[#calls + 1] = on and 'sit' or 'stand' end
xi.bots.isCasting = function() return casting end

local function body(id, name)
    local b = { id = id, name = name, vars = {}, alive = true, zone = 5, pc = true, menu = false, dist = 30, anim = 0 }
    function b:getID() return self.id end
    function b:isAlive() return self.alive end
    function b:getZoneID() return self.zone end
    function b:isPC() return self.pc end
    function b:hasRaiseTractorMenu() assert(self.pc, 'asked of a Trust'); return self.menu end
    function b:getLocalVar(k) return self.vars[k] or 0 end
    function b:setLocalVar(k, v) self.vars[k] = v end
    function b:checkDistance(o) return o.dist end
    function b:getAnimation() return self.anim end
    function b:getPartyWithTrusts() return self.party end
    return b
end

local owner, healer, other = body(1, 'Owner'), body(2, 'Healer'), body(3, 'Other')
healer.party = { owner, healer, other }
local st
local function turn(setup)
    calls, moving, casting, st = {}, false, false, { mode = 'follow' }
    owner.alive, owner.menu, owner.zone, owner.dist, owner.pc, healer.anim = false, false, 5, 30, true, 0
    healer.vars = { GAMBIT_RAISE_TO = 1, GAMBIT_RAISE_AT = now }
    if setup then setup() end
    return xi.bots.raiseWalk(healer, st), table.concat(calls, ',')
end

local walks, did = turn()
check(walks and did == 'follow Owner 8', 'the owner lies 30 yalms away: it walks there - ' .. did)
check(due == 'Owner 5', '(2026-12-19) and the fallen one is told that a Raise is on its way')
walks, did = turn(function() healer.vars.GAMBIT_RAISE_AT = now - 4 end)
check(walks and did ~= '', 'between two asks of the rule it goes on')
walks, did = turn(function() healer.vars.GAMBIT_RAISE_AT = now - 6 end)
check(not walks and did == '', 'the rule stopped asking: back to its own business')
walks, did = turn(function() healer.vars.GAMBIT_RAISE_TO = 0 end)
check(not walks and did == '', 'nobody to raise: nothing')
walks, did = turn(function() owner.dist, moving = 14, true end)
check(walks and did == 'stop', 'within reach it stands still for the cast')
walks, did = turn(function() st.resting = true end)
check(walks and did == 'stand,follow Owner 8' and st.resting == nil, 'resting: it gets up first')
walks, did = turn(function() healer.anim = 33 end)
check(walks and did == 'stand,follow Owner 8', 'sitting without the note of it: it gets up too')
walks, did = turn(function() casting = true end)
check(walks and did == '', 'casting: it is left alone')
walks, did = turn(function() st.requestUntil = now + 5 end)
check(not walks and did == '', 'working on something you asked for: that goes first')
walks, did = turn(function() owner.alive = true end)
check(not walks and did == '' and healer.vars.GAMBIT_RAISE_TO == 0, 'up again: the walk is over')
walks, did = turn(function() owner.menu = true end)
check(not walks and healer.vars.GAMBIT_RAISE_TO == 0, 'someone else raised it: over')
walks, did = turn(function() owner.zone = 6 end)
check(not walks and healer.vars.GAMBIT_RAISE_TO == 0, 'gone to its home point: over')
walks, did = turn(function() owner.pc, owner.menu = false, true end)
check(walks, 'a fallen Trust body: no menu to look for')
walks, did = turn(function() st.mode = 'stay' end)
check(not walks and did == '' and healer.vars.GAMBIT_RAISE_SKIP == 1 and healer.vars.GAMBIT_RAISE_SKIP_UNTIL == now + 30, 'told to stay: it stays, and the rule leaves that member alone')

check(src:find('(xi.bots.raiseWalk(bot, st) or xi.bots.castWalk(bot, st, leader))\n    then\n        schedule(bot, token)\n        return', 1, true) ~= nil, 'the brain asks for it and ends the turn there')
io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)