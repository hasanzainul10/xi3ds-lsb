-- (2026-12-16, plans: the Squads menu's first open was slow) !squad panel ... p1: a menu with plans gets only the lines its Squad
-- tab reads; with plans off, or without the word, the answer is as before. The real squad.lua with the stand-ins of
-- test_squad_item_commands.lua (as test_squad_panel_diff.lua); no server, no database, nothing is written.
--   luajit test_squad_panel_plans.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                     <server>/scripts/enum/job_ability.lua <server>/sql
arg[0] = arg[0] or string.format('%s/../tests/test_squad_panel_plans.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)
prefix = "package.preload['modules/custom/lua/squad_panel_diff'] = function() return dofile(arg[1] .. '/squad_panel_diff.lua') end\n" .. prefix

local body = [==[
do
rawset(xi, 'hardcore', {})
rawset(xi, 'recruits', {})
rawset(_G, 'SQUAD_CIPHERS', nil)
rawset(xi, 'addonChannel', { version = 1 })
local PLANS = false
xi.squad.plansOn = function() return PLANS end
local p = reset({})
local SAID = {}
function p:printToPlayer(t) SAID[#SAID + 1] = t end
local function ask(...) SAID = {}; xi.squad.command(p, 'panel', ...); return SAID end
local function kinds(lines)
    local out = {}
    for _, l in ipairs(lines) do
        local body = l:match('^squadpanel:(.*)$') or ''
        local kind = body:match('^full|') and 'full' or (body:match('^%d+|') and 'main' or body:match('^([%a%d]+)|') or body)
        out[kind] = (out[kind] or 0) + 1
    end
    return out
end
local function squadOf(n)
    W.squad = {}
    for slot = 1, n do
        W.squad[slot] = { id = 100 + slot, slot = slot, name = 'Mate' .. slot, mjob = 1, sjob = 0, jobs = { [1] = { level = 60, exp = 0 }, [3] = { level = 30, exp = 0 } },
            equip = {}, race = 1, face = 0 }
    end
end

for _, n in ipairs({ 6, 17 }) do
    section(string.format('%d squadmates', n))
    squadOf(n)
    PLANS = false
    local plain = ask('all', 'k0')
    local plainN = #plain
    local offP1 = ask('all', 'k0', 'p1')
    check(#offP1 == plainN and table.concat(offP1, '\n'):gsub('full|%d+', '') == table.concat(plain, '\n'):gsub('full|%d+', ''),
        'plans off: "p1" changes nothing (the answer as before)')
    PLANS = true
    local noWord = ask('all', 'k0')
    local nk = kinds(noWord)
    check(nk.opt == n and nk.pos == n and nk.atk == n and nk.rf == n and nk.delay == n and nk.jl == n and noWord[2]:find('^squadpanel:chan|') == nil,
        'plans on, a menu without the word: every line as before (the settings of each mate, the channel line at the end)')
    local slim = ask('all', 'k0', 'p1')
    local k = kinds(slim)
    io.write(string.format('    %d squadmates: %d lines (plans off), %d (plans on, no word), %d with p1\n', n, plainN, #noWord, #slim))
    check(k.main == n and k.jl == n and (k.opt or 0) == 0 and (k.pos or 0) == 0 and (k.atk or 0) == 0 and (k.rf or 0) == 0 and (k.delay or 0) == 0 and
        (k.rs or 0) == 0, 'p1: every mate\'s main and jl lines, none of the settings lines (they are on Plan > Members)')
    check(k.camp == 1 and k.adv == 1 and k.auto == 1 and k.cap == 1 and k.cap3 == 1 and k.chan == 1, 'p1: the shared lines stay')
    check(slim[2]:find('^squadpanel:chan|1') ~= nil, 'p1: the channel line comes first in the answer: ' .. tostring(slim[2]))
    check(#slim < plainN, 'p1: shorter')
    local profile = kinds(ask('3', 'k0', 'p1'))
    check(profile.opt == 1 and profile.pos == 1 and profile.atk == 1 and profile.rf == 1 and profile.delay == 1 and profile.main == n,
        'a page named (the Profile): everything about that mate, as before')
    local direct = kinds(ask('p1'))
    check(direct.main == n and (direct.opt or 0) == 0, 'without k<id> too')
end

io.write(string.format('\n%d checks passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
end
]==]
local chunk = assert((loadstring or load)(prefix .. '\n' .. body, '@test_squad_panel_plans.lua'))
chunk(...)
