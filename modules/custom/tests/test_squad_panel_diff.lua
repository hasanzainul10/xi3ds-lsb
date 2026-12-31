-- (2026-12-13) !squad panel <slots | all> k<id>: only what changed (squad_panel_diff.lua). The real squad.lua with the stand-ins
-- of test_squad_item_commands.lua; no server, no database, nothing is written.
--   luajit test_squad_panel_diff.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                    <server>/scripts/enum/job_ability.lua <server>/sql
arg[0] = arg[0] or string.format('%s/../tests/test_squad_panel_diff.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)
prefix = "package.preload['modules/custom/lua/squad_panel_diff'] = function() return dofile(arg[1] .. '/squad_panel_diff.lua') end\n" .. prefix

local body = [==[
do
local D = xi.squad.panelDiff
rawset(xi, 'hardcore', {})
rawset(xi, 'recruits', {})
rawset(_G, 'SQUAD_CIPHERS', nil)
-- what a menu does with an answer: the whole one, or the old one with the changes
local function build(old, map, fresh)
    local out, n = {}, 0
    for part in map:gmatch('[^,]+') do
        local plus = tonumber(part:match('^%+(%d+)$') or '')
        if plus then for _ = 1, plus do n = n + 1; out[#out + 1] = fresh[n] end
        else
            local a, b = part:match('^(%d+)%-(%d+)$')
            for i = tonumber(a or part), tonumber(b or part) do out[#out + 1] = old[i] end
        end
    end
    return out
end
local function same(a, b) return table.concat(a, '\n') == table.concat(b, '\n') end

section('the map')
do
    math.randomseed(7)
    local good = true
    for _ = 1, 2000 do
        local old, new = {}, {}
        for i = 1, math.random(1, 30) do old[i] = 'l' .. math.random(1, 25) end
        for _, l in ipairs(old) do
            local r = math.random()
            if r < 0.1 then new[#new + 1] = 'n' .. math.random(1, 99) elseif r < 0.2 then new[#new + 1] = l; new[#new + 1] = 'x' elseif r < 0.9 then new[#new + 1] = l end
        end
        if math.random() < 0.2 and #new > 2 then new[1], new[#new] = new[#new], new[1] end
        local map, fresh = D.map(old, new)
        if not same(build(old, map, fresh), new) then good = false end
    end
    check(good, '2000 random answers: the old one, the map and the new lines give the new one')
    local map, fresh = D.map({ 'a', 'b', 'c', 'd' }, { 'a', 'b', 'X', 'd' })
    check(map == '1-2,+1,4' and fresh[1] == 'X', 'one changed line: ' .. map)
    check(D.holds('k0') == 0 and D.holds('k12') == 12 and D.holds('12') == nil and D.holds(nil) == nil, 'the number in the question')
end

local p = reset({})
W.squad = {}
for slot = 1, 8 do
    W.squad[slot] = { id = 100 + slot, slot = slot, name = 'Mate' .. slot, mjob = 1, sjob = 0, jobs = { [1] = { level = 60, exp = 0 } }, equip = {}, race = 1, face = 0 }
end
local SAID = {}
local saved = p.printToPlayer
function p:printToPlayer(t) SAID[#SAID + 1] = t end
local function ask(...) SAID = {}; xi.squad.command(p, 'panel', ...); return SAID end
local function payloads(lines) local out = {} for i, l in ipairs(lines) do out[i] = assert(l:match('^squadpanel:(.*)$'), l) end return out end

section('whole, then only the changes')
do
    local plain = payloads(ask())
    check(plain[#plain] == 'end' and not plain[1]:find('full|', 1, true), 'without a number: as always')
    check(table.concat(plain, '\n'):find(',paneldiff', 1, true) ~= nil, 'the server says it can')
    local a = payloads(ask('all', 'k0'))
    local id, n = a[1]:match('^full|(%d+)|(%d+)$')
    check(id ~= nil and tonumber(n) == #a - 2 and a[#a] == 'end', 'k0: the whole answer, with its number and its length')
    local whole = {}
    for i = 2, #a - 1 do whole[#whole + 1] = a[i] end
    plain[#plain] = nil
    check(same(whole, plain), 'the same lines as without a number')

    local b = payloads(ask('all', 'k' .. id))
    local from, id2, map = b[1]:match('^dlt|(%d+)|(%d+)|(.*)$')
    check(#b == 2 and from == id and map == '1-' .. n and b[2] == 'dend|' .. id2 .. '|0', 'nothing changed: two lines instead of ' .. #a)

    W.squad[3].mjob = 2; W.squad[3].jobs[2] = { level = 12, exp = 0 }
    local c = payloads(ask('all', 'k' .. id2))
    local _, id3, map3 = c[1]:match('^dlt|(%d+)|(%d+)|(.*)$')
    local fresh = {}
    for i = 2, #c - 1 do fresh[#fresh + 1] = assert(c[i]:match('^d|(.*)$')) end
    local now = payloads(ask()); now[#now] = nil
    check(id3 ~= nil and #fresh >= 1 and #fresh < 8, 'a changed job: ' .. #fresh .. ' new lines')
    check(same(build(whole, map3, fresh), now), 'and they give what the whole answer says now')
    for _, l in ipairs(c) do check(not l:match('^%d+|') and l ~= 'end', 'nothing an older add-on would take for a whole list') end

    check(payloads(ask('all', 'k' .. id2))[1]:find('^full|') ~= nil, 'an old number (the last answer was lost): the whole answer')
    local d = payloads(ask('1,2,3', 'k0'))
    local pid = d[1]:match('^full|(%d+)|')
    check(payloads(ask('all', 'k' .. pid))[1]:find('^full|') ~= nil, 'another page: the whole answer')
    local e = payloads(ask('all', 'k0'))[1]:match('^full|(%d+)|')
    table.remove(W.squad)
    check(payloads(ask('all', 'k' .. e))[1]:find('^full|') ~= nil, 'a mate left: the whole answer')
end

section('a part that fails')
do
    ask('all', 'k0')
    xi.squad.panelTake = nil
    local ok = pcall(D.answer, p, 'all', 0, function() xi.squad.say(p, 'squadpanel:engage|0') error('broken', 0) end)
    check(not ok and xi.squad.panelTake == nil, 'the error goes on, and later lines are said again')
    SAID = {}
    xi.squad.say(p, 'hello')
    check(SAID[1] == 'hello', 'a line after it arrives')
    D.answer(p, 'all', 0, function() xi.squad.say(p, 'a plain line'); xi.squad.say(p, 'squadpanel:engage|0'); xi.squad.say(p, 'squadpanel:end') end)
    check(SAID[2] == 'a plain line' and SAID[3]:find('full|', 1, true) ~= nil, 'a line that is not the menu\'s is said as it is')
    local other = { getID = function() return 999 end, got = {} }
    function other:printToPlayer(t) self.got[#self.got + 1] = t end
    D.answer(p, 'all', 0, function() xi.squad.say(other, 'for you') xi.squad.say(p, 'squadpanel:end') end)
    check(other.got[1] == 'for you', 'another player\'s line is not held back')
end
p.printToPlayer = saved
io.write(string.format('\n%d checks passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
end
]==]
local chunk = assert((loadstring or load)(prefix .. '\n' .. body, '@test_squad_panel_diff.lua'))
chunk(...)
