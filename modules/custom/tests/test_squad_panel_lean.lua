-- (2026-12-23, the 3DS Hub client: its Squad page was slow) !squad panel lean: a handheld client gets each squadmate's own
-- line, the camp's lines and auto-equip, and nothing else; without the word the answer is as before. The real squad.lua with
-- the stand-ins of test_squad_item_commands.lua (as test_squad_panel_plans.lua); no server, no database, nothing is written.
--   luajit test_squad_panel_lean.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                    <server>/scripts/enum/job_ability.lua <server>/sql
arg[0] = arg[0] or string.format('%s/../tests/test_squad_panel_lean.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)
prefix = "package.preload['modules/custom/lua/squad_panel_diff'] = function() return dofile(arg[1] .. '/squad_panel_diff.lua') end\n" ..
    "package.preload['modules/custom/lua/squad_panel_lean'] = function() return dofile(arg[1] .. '/squad_panel_lean.lua') end\n" .. prefix

local body = [==[
do
rawset(xi, 'hardcore', {})
rawset(xi, 'recruits', {})
rawset(_G, 'SQUAD_CIPHERS', nil)
rawset(xi, 'addonChannel', { version = 1 })
local PLANS = false
xi.squad.plansOn = function() return PLANS end
local L = xi.squad.panelLean
local p = reset({})
local SAID = {}
function p:printToPlayer(t) SAID[#SAID + 1] = t end
local function ask(...) SAID = {}; xi.squad.command(p, 'panel', ...); return SAID end
local function squadOf(n)
    W.squad = {}
    for slot = 1, n do
        W.squad[slot] = { id = 100 + slot, slot = slot, name = 'Mate' .. slot, mjob = 1, sjob = 0, jobs = { [1] = { level = 60, exp = 0 }, [3] = { level = 30, exp = 0 } },
            equip = {}, race = 1, face = 0 }
    end
end
-- the head of a line: "main" for a squadmate's own line
local function head(line)
    local body = line:match('^squadpanel:(.*)$')
    if body == nil then return nil end
    return body:match('^%d+|') and 'main' or body:match('^([^|]*)')
end
local function heads(lines)
    local out = {}
    for _, l in ipairs(lines) do
        local h = head(l) or '?'
        out[h] = (out[h] or 0) + 1
    end
    return out
end
-- every line of `part` is in `whole`, in the same order
local function within(part, whole)
    local at = 1
    for _, l in ipairs(part) do
        while at <= #whole and whole[at] ~= l do at = at + 1 end
        if at > #whole then return false, l end
        at = at + 1
    end
    return true
end

section('the file')
check(type(L) == 'table' and type(L.answer) == 'function', 'squad.lua loaded squad_panel_lean.lua')
check(L.asks('lean') and L.asks('LEAN') and L.asks('Lean'), 'the word, in any case')
check(not L.asks(nil) and not L.asks('') and not L.asks('all') and not L.asks('3') and not L.asks('p1') and not L.asks('k0') and not L.asks('leaner'),
    'no other word asks for it')
check(L.wanted('1|Mate1|WAR|60|-|0|auto|balanced|0|15') and L.wanted('17|Mate17|WHM|75|BLM|37|healer|safe|1|0'), "a squadmate's own line stays")
check(L.wanted('camp|0|0|0|0') and L.wanted('campst|0|0|off|0|0|0') and L.wanted('camprange|60|0') and L.wanted('adv|0|1|-') and L.wanted('auto|0') and
    L.wanted('end'), 'the camp, auto-equip and the end stay')
for _, line in ipairs({ 'jl|1|WAR:60,WHM:30', 'rs|1|off|-|0|-|0|-|0|0|-', 'campwait|-', 'camplinks|0', 'campreadyhp|60|0', 'campothersmp|30|0',
    'pullspell|0', 'pullspells|0/0|', 'pullopen|0', 'engage|1', 'fighton|0', 'plvl|-6|2|0', 'plvlfrom|0|75|Testcharone', 'delay|1|0',
    'opt|1|0|0|-|0|-', 'pos|1|0', 'atk|1|0', 'rf|1|0|-1', 'chan|1', 'cap|campmove,camprange', 'cap2|campwait', 'cap3|foodforget', 'body|new|1',
    'idle|1', 'idlerest|1', 'rec|7|Bot|WAR|10|-|0|1', 'recend|0|6', 'full|12|70', 'dlt|1|2|1-3', 'd|1|x', 'dend|2|0', '1x|Mate', '', '|1' }) do
    check(not L.wanted(line), 'not for a handheld: ' .. line)
end

for _, n in ipairs({ 6, 17 }) do
    for _, plans in ipairs({ false, true }) do
        section(string.format('%d squadmates, plans %s', n, plans and 'on' or 'off'))
        squadOf(n)
        PLANS = plans
        local whole = ask()
        local lean = ask('lean')
        io.write(string.format('    %d squadmates: %d lines, %d with lean\n', n, #whole, #lean))
        local k = heads(lean)
        check(k.main == n, "every squadmate's own line")
        check(k.camp == 1 and k.campst == 1 and k.camprange == 1 and k.adv == 1 and k.auto == 1, 'the camp (camp, campst, camprange, adv) and auto-equip, once each')
        check(k['end'] == 1 and lean[#lean] == 'squadpanel:end', 'it ends with "end"')
        check(#lean == n + 6, string.format('and nothing else: %d lines', #lean))
        local ok, miss = within(lean, whole)
        check(ok, 'each line is the whole answer\'s, in its order' .. (ok and '' or ': ' .. tostring(miss)))
        local wholeMain = {}
        for _, l in ipairs(whole) do
            if head(l) == 'main' then wholeMain[#wholeMain + 1] = l end
        end
        local leanMain = {}
        for _, l in ipairs(lean) do
            if head(l) == 'main' then leanMain[#leanMain + 1] = l end
        end
        check(table.concat(wholeMain, '\n') == table.concat(leanMain, '\n'), 'no squadmate is missing or changed')
        check(#lean * 4 < #whole, 'less than a quarter of the whole answer')
        check(table.concat(ask(), '\n') == table.concat(whole, '\n'), 'without the word: the whole answer, as before')
        check(table.concat(ask('LEAN'), '\n') == table.concat(lean, '\n'), 'the word in capitals')
        check(table.concat(ask('lean', 'k0'), '\n') == table.concat(lean, '\n') and table.concat(ask('lean', 'p1'), '\n') == table.concat(lean, '\n'),
            'a word after it changes nothing')
        check(xi.squad.panelTake == nil, 'the taker is put back')
    end
end

section('the menus are answered as before')
squadOf(6)
PLANS = false
local full = ask('all', 'k0')
check(full[1]:find('^squadpanel:full|%d+|%d+$') ~= nil and #full > 60, '!squad panel all k0: the whole answer with its id')
local page = heads(ask('3'))
check(page.main == 6 and page.opt == 1, '!squad panel 3: that page')
PLANS = true
local slim = heads(ask('all', 'k0', 'p1'))
check(slim.main == 6 and slim.jl == 6 and (slim.opt or 0) == 0, '!squad panel all k0 p1: the slim answer')
PLANS = false

section('no squad')
W.squad = {}
local none = ask('lean')
check(none[#none] == 'squadpanel:end' and (heads(none).main or 0) == 0, 'the camp lines and "end", no squadmate: ' .. #none .. ' lines')
check(#none <= #ask(), 'not longer than the whole answer')

section('other takers and other players')
squadOf(6)
-- a taker set before the question (as app_gear.lua and alliance_members.lua set one) gets the lean lines, and stays set
local got = {}
local outer = function(who, text)
    if who == p then got[#got + 1] = text; return true end
    return false
end
xi.squad.panelTake = outer
local said = ask('lean')
check(#said == 0 and #got == 12 and got[#got] == 'squadpanel:end', 'a taker set before gets the lines: ' .. #got)
check(xi.squad.panelTake == outer, 'and is set again after')
xi.squad.panelTake = nil

-- a line for somebody else, said while the answer is built, is not taken
local other = { id = 999 }
function other:getID() return self.id end
local otherSaid = {}
function other:printToPlayer(t) otherSaid[#otherSaid + 1] = t end
local lines = {}
function p:printToPlayer(t) lines[#lines + 1] = t end
L.answer(p, function()
    local take = xi.squad.panelTake
    check(take(other, 'squadpanel:jl|1|WAR:60') == false, 'a line for somebody else is left to them')
    check(take(nil, 'x') == false, 'and so is a line for nobody')
    check(take(p, 'squadpanel:1|Mate1|WAR|60|-|0|auto|balanced|0|15') == true and take(p, 'squadpanel:jl|1|WAR:60') == true, "this player's are taken")
    check(take(p, 'Your squad is resting.') == true, 'a line that is not the panel\'s is taken too')
    check(take(p, 'squadpanel:end') == true, 'the end')
end)
check(#lines == 3 and lines[1] == 'squadpanel:1|Mate1|WAR|60|-|0|auto|balanced|0|15' and lines[2] == 'Your squad is resting.' and lines[3] == 'squadpanel:end',
    'the squadmate, the plain line and the end go out, in the order said; the jl line does not')
check(#otherSaid == 0, 'nothing is said to anybody else')

section('a part that fails')
lines = {}
local ok, err = pcall(L.answer, p, function()
    xi.squad.panelTake(p, 'squadpanel:1|Mate1|WAR|60|-|0|auto|balanced|0|15')
    error('boom', 0)
end)
check(not ok and tostring(err) == 'boom', 'the error goes on')
check(#lines == 1 and lines[1]:find('^squadpanel:1|') ~= nil, 'what was said until then goes out')
check(xi.squad.panelTake == nil, 'the taker is put back')

io.write(string.format('\n%d checks passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
end
]==]
local chunk = assert((loadstring or load)(prefix .. '\n' .. body, '@test_squad_panel_lean.lua'))
chunk(...)
