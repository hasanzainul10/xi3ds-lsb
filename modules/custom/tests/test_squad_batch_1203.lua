-- The 2026-12-03 Discord batch (C:\xifo-dev\reports\discord-reports-2026-12-03.md), the Lua side:
--   B3  the puller names what it waits for (party chat + the menu's campwait line), "waiting for pops" too
--   B5  the camp's puller shares its camp's kills however far away it is
--   S1  Avoid links: never pull a monster with another one within N yalms (a choice, off by default)
--   S3  no CLAP among the seated emotes; the Rest (idle rest) button's own line
--   S6  !squad position withyou
--   S7  the party role Healer (5, bit 16; WHM by job), the target HEALER, its conditions
--   S4  the immunity conditions; S8 the action enweak
-- Helpers are cut out of squad.lua and run on stand-ins; the rest is read from the sources.
--   luajit test_squad_batch_1203.lua <server folder>
local SERVER = assert(arg[1], 'usage: test_squad_batch_1203.lua <server folder>')
local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return (s:gsub('\r\n', '\n')) end
local L = SERVER .. '/modules/custom/lua/'
local squad = readAll(L .. 'squad.lua')
local function cut(from, to)
    local a = assert(squad:find(from, 1, true), from)
    local b = assert(squad:find(to, a + 1, true), to)
    assert(loadstring(squad:sub(a, b - 1), from))()
end

-- B3: what the puller waits for
SQUAD_CAMPX = {}
camps = {}
local said, pushes, why = {}, 0, {}
function squadCampWhy(c, text) why[#why + 1] = text end
local chunk = squad:sub(assert(squad:find('SQUAD_CAMPX.WAIT_REPEAT = 120', 1, true)),
    assert(squad:find('-- (2026-12-01, Discord Josh / FalconX51; the owner\'s choice: per puller)', 1, true)) - 1)
chunk = chunk:gsub('camps%[', 'CAMPS[')
CAMPS = {}
assert(loadstring(chunk, 'campx'))()
SQUAD_CAMPX.say = function(_, _, text) said[#said + 1] = text end
SQUAD_CAMPX.push = function() pushes = pushes + 1 end
local player = { getID = function() return 7 end, getCharVar = function(_, k) return k == 'SQUAD_LINK_AVOID' and 12 or 0 end }
local c = {}
CAMPS[7] = c
SQUAD_CAMPX.wait(player, c, nil, 'pops', 'waiting for pops: no Exoray within 90 yalms')
SQUAD_CAMPX.wait(player, c, nil, 'pops', 'waiting for pops: no Exoray within 90 yalms')
check(#said == 1 and said[1]:find('Exoray', 1, true), 'the same wait is said once (then again only after WAIT_REPEAT seconds)')
check(SQUAD_CAMPX.waitLine(player) == 'squadpanel:campwait|waiting for pops: no Exoray within 90 yalms', 'the menu line carries it')
SQUAD_CAMPX.wait(player, c, nil, 'mate5', 'waiting for Kupo: knocked out (raise, or dismiss and call it)')
check(#said == 2 and said[2]:find('knocked out', 1, true), 'a new reason is said at once')
SQUAD_CAMPX.notWaiting(player, c)
check(SQUAD_CAMPX.waitLine(player) == 'squadpanel:campwait|-' and c.waitKey == nil, 'a pull (or a fight) clears it')
c.paused = true
c.waitText = 'x'
check(SQUAD_CAMPX.waitLine(player) == 'squadpanel:campwait|-', 'a paused camp shows no wait')
check(squad:find("SQUAD_CAMPX.wait(player, c, puller, 'mate' .. trust:getID(), text)", 1, true) ~= nil
    and squad:find("'waiting for pops: no ' .. wantLabel", 1, true) ~= nil
    and squad:find("string.format('waiting for %s: knocked out (raise, or dismiss and call it)', name)", 1, true) ~= nil
    and not squad:find("campSay(player, puller, 'waiting a bit, need hp/mp')", 1, true),
    'the camp tick names who or what it waits for; the old "waiting a bit, need hp/mp" is gone')
check(squad:find("'squadpanel:cap2|campwait,avoidlinks,idlerest'", 1, true) ~= nil and squad:find("say(player, SQUAD_CAMPX.waitLine(player))", 1, true) ~= nil,
    'the panel answer carries campwait and camplinks, with their caps (on the cap2 line)')
-- (DEV r52, 2026-12-03) the game cuts a chat line after 150 bytes: the cap line with every word was 154 and lost "withyou".
-- The fullest cap line (as before this batch) and the cap2 line must each fit, with room to spare (at most 140).
do
    local a = assert(squad:find("say(player, 'squadpanel:cap|'", 1, true))
    local line1 = squad:match("say%(player, ('squadpanel:cap|'[^\n]+)", a)
    local fixed = {}
    for s in line1:gmatch("'([^']*)'") do fixed[#fixed + 1] = s end
    -- the longest form: reapply1,campmove + matepos + restfight + the fixed words
    local full1 = 'squadpanel:cap|reapply1,campmove,matepos,restfight' .. fixed[#fixed]
    local full2 = 'squadpanel:cap2|campwait,avoidlinks,idlerest,withyou'
    check(#full1 <= 140 and fixed[#fixed]:sub(-10) == 'pullopener', 'the fullest cap line fits (' .. #full1 .. ' bytes) and ends where it ended before this batch')
    check(#full2 <= 140 and squad:find("'squadpanel:cap2|campwait,avoidlinks,idlerest' .. (rawget(_G, 'SquadHealerEngine') ~= nil and ',withyou' or '')", 1, true) ~= nil,
        'the cap2 line carries the new words (' .. #full2 .. ' bytes), withyou only with the Healer map server')
end

-- S1: Avoid links
check(SQUAD_CAMPX.linkAvoid(player) == 12, 'Avoid links reads SQUAD_LINK_AVOID (12)')
check(SQUAD_CAMPX.linksLine(player) == 'squadpanel:camplinks|12', 'and tells the menu')
local mob = { getID = function() return 1 end }
local pool = { { id = 1, x = 0, z = 0 }, { id = 2, x = 10, z = 0 }, { id = 3, x = 30, z = 0 } }
check(SQUAD_CAMPX.neighbours(pool, mob, { x = 0, z = 0 }, 12) == 1 and SQUAD_CAMPX.neighbours(pool, mob, { x = 0, z = 0 }, 8) == 0,
    'a monster 10 yalms away counts within 12, not within 8; the target itself never counts')
local off = { getID = function() return 7 end, getCharVar = function() return 0 end }
check(SQUAD_CAMPX.linkAvoid(off) == 0, 'off by default (as before: a clean monster preferred, never a hard no)')
check(squad:find("if free and avoid > 0 then", 1, true) ~= nil and squad:find("elseif what == 'avoidlinks' then", 1, true) ~= nil,
    'campPick skips such a monster; !squad camp avoidlinks <off | yalms>')

-- B5: the puller's EXP
check(squad:find("(mate:checkDistance(mob) < 100 or (pullerId ~= 0 and squadId == pullerId))", 1, true) ~= nil,
    'the camp\'s puller shares its camp\'s kills however far it is; everyone else within 100 yalms as before')

-- S3
check(squad:find('SQUAD_IDLEFUN.SEATED_EMOTES = { 8, 7, 4 }', 1, true) ~= nil, 'no CLAP (13) among the seated emotes')
check(squad:find("say(player, 'squadpanel:idlerest|' .. (player:getCharVar('SQUAD_IDLEREST_OFF') == 0 and 1 or 0))", 1, true) ~= nil,
    'idle rest has its own menu line (the Rest button beside Idle)')

-- S6
check(squad:find("withyou = 3, you = 3, me = 3", 1, true) ~= nil and squad:find("',withyou'", 1, true) ~= nil,
    '!squad position <slot> withyou (3), offered with the cap withyou')

-- S7 party role Healer
local J = dofile(L .. 'squad_jobs.lua')
check(J.parseRoles({ 'healer' }) == 5 and J.parseRoles({ 'mage', 'healer' }) == 36 and J.validRole(5) and J.validRole(47) and not J.validRole(48),
    'healer = 5 alone, Mage + Healer = 16 + 4 + 16 = 36; values up to 47')
check(J.jobRoleBit(3) == 20 and J.autoTargets(3) == 'CH' and J.autoTargets(4) == 'C', 'a WHM by job: Mage and Healer; a BLM Mage only')
check(J.roleName(36) == 'mage + healer' and J.roleName(5) == 'healer', 'the chat names')

-- S7 / S4 / S8 rules
local R = dofile(L .. 'squad_rulesets.lua')
check(R.CONDITIONS.IN_ROLE_HEALER == 'none' and R.CONDITIONS.IMMUNE_TO == 'immunity' and R.CONDITIONS.PHYSICAL_IMMUNE == 'none',
    'the conditions: Healer role, immunity (with { immunity = NAME }), physical / magic immune')
xi = { immunity = { SLOW = 0x80, BLIND = 0x40 } }
check(R.immunityArg({ immunity = 'SLOW' }) == 0x80 and R.immunityArg({ immunity = 'NONE' }) == nil and R.immunityArg('SLOW') == nil,
    'IMMUNE_TO { immunity = "SLOW" } -> the immunity bits')
check(R.ACTION_KINDS.enweak == false, 'the action enweak (no name)')
local gs = readAll(L .. 'gambits_squad.lua')
check(gs:find("e = 'enweak'", 1, true) and gs:find("words[#words + 1] = 'healer1'", 1, true) and gs:find("flags == 'jmfsoh'", 1, true)
    and gs:find("lists.c[#lists.c + 1] = name .. ':i'", 1, true), 'the editor gets the action e, the cap healer1, catm jmfsoh and the argument i')

-- (DEV r51, 2026-12-03) the hello line with every word G.caps() can give must fit one reply (140 bytes): with healer1 on it
-- it was 145 and was never sent ("The Squad editor needs the server update"). New words go on the caps line before it.
local function capsWords(fn)
    local a = gs:find('function ' .. fn .. '()', 1, true)
    if not a then return '' end
    local b = assert(gs:find('\nend\n', a, true))
    local words = {}
    for w in gs:sub(a, b):gmatch("words%[#words %+ 1%] = '([%w_]+)'") do words[#words + 1] = w end
    return table.concat(words, ',')
end
local REPLY_MAX = tonumber(gs:match('local REPLY_MAX%s*=%s*(%d+)'))
local helloLine = 'GSQ|99999999|hello|12|32|120|64|' .. capsWords('G.caps')
local capsLine = 'GSQ|99999999|caps|' .. capsWords('G.capsMore')
check(REPLY_MAX == 140 and #helloLine <= REPLY_MAX, 'the fullest hello line fits (' .. #helloLine .. ' bytes)')
check(#capsLine <= REPLY_MAX and capsWords('G.caps'):find('healer1', 1, true) == nil and capsWords('G.capsMore'):find('^healer1') ~= nil
        and capsWords('G.capsMore'):find('noteco1', 1, true) ~= nil and capsWords('G.caps'):find('noteco1', 1, true) == nil, -- (later words: item1, ooc1, r65 noteco1)
    'healer1 is on the caps line (' .. #capsLine .. ' bytes), not on the hello line')
-- (2026-12-18) the caps lists go out through G.replyCaps, on as many lines as they need (test_v2_body_gambits.lua)
local capsAt, helloAt = gs:find("G.replyCaps(player, w[2], G.capsMore())", 1, true), gs:find("G.reply(player, w[2], 'hello', VERSION", 1, true)
check(capsAt ~= nil and helloAt ~= nil and capsAt < helloAt, 'the caps line is sent before the hello line (the editor reads it with the hello answer)')
local gl = readAll(SERVER .. '/scripts/globals/gambits.lua')
check(gl:find('HEALER                     = 16', 1, true) and gl:find('IN_ROLE_HEALER     = 65', 1, true) and gl:find('MAGIC_IMMUNE       = 70', 1, true),
    'gambits.lua: target HEALER 16, conditions 65-70')
check(squad:find("return { ai.r.MA, ai.s.EN_MOB_WEAKNESS, 0 }", 1, true) ~= nil and squad:find("R.immunityArg(spec[2])", 1, true) ~= nil,
    'squad.lua builds the enweak action and the immunity argument')

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
