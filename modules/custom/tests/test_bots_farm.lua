-- (2026-12-17) bots_hunt.lua / bots.lua: a bot that waits for a party (Lv15+) or finds no room for one may go farming:
-- alone, on easy prey under its level, for drops and gil (H.farmPick, H.farm).
--   luajit test_bots_farm.lua <server root>
local root = assert(arg[1], 'usage: test_bots_farm.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label, detail)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, detail ~= nil and ('  -- ' .. tostring(detail)) or '', '\n')
    end
end

local function read(name)
    local f = assert(io.open(root .. '/modules/custom/lua/' .. name, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

local HT = dofile(root .. '/modules/custom/tests/bots_hunt_text.lua') -- bots_hunt.lua and its parts
local hunt, bots = HT.text(root), read('bots.lua')
check(HT.compiles(root), 'bots_hunt.lua compiles (60 upvalues, 200 locals)')
check((loadstring or load)(bots, '=bots.lua') ~= nil, 'bots.lua compiles')

-- where it is used (bots.lua)
local soloAt = bots:find('if hunt.soloBlocked and hunt.soloBlocked(bot, st) then', 1, true)
local roomAt = bots:find('if hunt.noRoom and hunt.noRoom(bot, st) then', 1, true)
check(soloAt and bots:find("if hunt.farmPick and hunt.farmPick(bot) then\n                        other = 'farm'", soloAt, true) ~= nil,
    'a bot waiting for a party may go farming')
check(roomAt and bots:find("if hunt.farmPick and hunt.farmPick(bot) then\n                        other = 'farm'", roomAt, true) ~= nil,
    'a bot with no room for a party may go farming')
local farmAt = bots:find("elseif plan == 'farm' and hunt and hunt.farm then", 1, true)
local questAt = bots:find("elseif plan == 'quest' then", 1, true)
local craftAt = bots:find("elseif plan ~= 'town' and craft then", 1, true)
check(farmAt and questAt and craftAt and farmAt < questAt and farmAt < craftAt, 'the farm plan runs before the craft plans')

-- the helpers
local a = assert(hunt:find('\n-- (2026-12-17) a bot that waits for a party (H.soloBlocked)', 1, true))
local _, b = assert(hunt:find('\nfunction H%.farm%(.-\nend\n', a))
local H, said, started = {}, {}, {}
local chunk = assert((loadstring or load)('local H, PARTY_MIN_LVL, print, jobOf, rnd = ...\n' .. hunt:sub(a, b), '=farm'))
chunk(H, 10, function(s) said[#said + 1] = s end, function() return 'WAR' end, function(x, y) return x end)
H.start = function(bot, st, minutes)
    started[#started + 1] = minutes
    if bot.camp then
        st.hunt = { phase = 'find' }
    end

    return bot.zones
end

check(H.FARM_CHANCE == 0.4, 'FARM_CHANCE 0.4', H.FARM_CHANCE)
check(H.FARM_MINUTES[1] == 20 and H.FARM_MINUTES[2] == 40, 'FARM_MINUTES 20-40')

local function bot(lvl, camp, zones)
    return { getMainLvl = function() return lvl end, getName = function() return 'Farmer' end, camp = camp, zones = zones }
end

local realRandom = math.random
math.random = function() return 0.1 end
check(H.farmPick(bot(15)) == true, 'Lv15 picks a farm trip now and then')
check(H.farmPick(bot(9)) == false, 'under Lv10: never (it hunts alone as before)')
math.random = function() return 0.9 end
check(H.farmPick(bot(20)) == false, 'and most times something else')
math.random = realRandom

local st = {}
check(H.farm(bot(16, true, true), st) == true, 'zoning to its farm area: says so to bots.lua')
check(st.hunt and st.hunt.farm == true, 'its hunt is marked a farm')
check(started[#started] == 20, 'for FARM_MINUTES', started[#started])
check(said[#said]:find('goes farming: easy prey alone for drops and gil', 1, true) ~= nil, 'the farm line', said[#said])
check(not said[#said]:find('%%'), 'no percent sign in it')
local st2 = {}
check(H.farm(bot(16, false, false), st2) == false and st2.hunt == nil, 'no camp it can take: no farm')

-- the solo cap it farms by (H.soloCheckCap): easy prey from Lv15, mages incredibly easy prey
check(hunt:find('if lvl >= H.SOLO_STOP and job ~= 9 then\n        return weak and 1 or H.SOLO_CHECK_WEAK', 1, true) ~= nil,
    'from Lv15 alone: easy prey at most (mages: incredibly easy prey)')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
