-----------------------------------
-- Squadmates V2 (2026-12-13, Discord): the puller's opener (Jaymz), the tutorial's squad mate step (Ryusajin) and the Gambits
-- editor's mate list (blitz). Runs the real parts of bots_party.lua, tutorial_forever.lua and gambits_squad.lua, cut out of their
-- files, on stand-ins: no server, no database.
--   luajit test_v2_discord_1213.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_v2_discord_1213.lua <server root>')

local passed, failed = 0, 0
local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. label)
    end
end

local function part(rel, from, to)
    local f = assert(io.open(ROOT .. '/modules/custom/lua/' .. rel, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local a = assert(s:find(from, 1, true), rel .. ': not found: ' .. from)
    local b = assert(s:find(to, a, true), rel .. ': not found: ' .. to)
    return s:sub(a, b - 1)
end

local clock = 1000
os.time = function() return clock end

print('== the puller opens only on a monster it sees')
local SKILL = { MARKSMANSHIP = 26, ARCHERY = 25, THROWING = 27 }
xi = {
    job = { WAR = 1, BRD = 10 }, slot = { RANGED = 2, AMMO = 3 }, recast = { MAGIC = 1, ABILITY = 2 },
    skill = SKILL, jobAbility = { PROVOKE = 35 }, objType = { PC = 1, TRUST = 8 }, squad = {}, bots = {},
}
local W
local bot = {}
function bot:getID() return 21000001 end
function bot:getMainJob() return 6 end
function bot:getSubJob() return W.sub or 13 end
function bot:getMainLvl() return 70 end
function bot:getSubLvl() return 35 end
function bot:checkDistance() return W.away end
function bot:canSee() W.looks = W.looks + 1 return W.sees end
function bot:getCurrentAction() return W.action end
function bot:getWeaponSkillType() return W.crossbow and 26 or 0 end
function bot:hasRecast() return false end
function bot:lookAt() end
local mob = { getPos = function() return {} end }
local leader = { getCharVar = function(_, k) return W.vars[k] or 0 end }
xi.bots.isCasting = function() return W.action == 30 end
BotIsMoving = function() return false end
BotStop = function() end
BotAbility = function() W.provokes = (W.provokes or 0) + 1 return W.accept end
BotShoot = function() W.asked = W.asked + 1 if W.accept then W.action = 12 end return true end
BotCast = function() W.asked = W.asked + 1 if W.accept then W.action = 30 end return true end
local P = {}
assert(loadstring('local P, canCast, settingsId, abilityRecast = ...\n' ..
    part('bots_party.lua', 'local PULL_SONGS', '-- for the tests')))(P, function(_, id) return W.spell == id end,
    function() return 7 end, function() return 5 end)

local function new(over)
    clock = clock + 100
    W = { away = 18, sees = true, action = 0, crossbow = true, vars = {}, accept = true, asked = 0, looks = 0 }
    for k, v in pairs(over or {}) do W[k] = v end
    return {}
end
local function open(p) return P.pullOpen(bot, leader, mob, p) end

local p = new()
check(open(p) == true and W.asked == 1 and p.shots == 1, 'in sight at 18 yalms: it shoots, one try')
clock = clock + 1
check(open(p) == true and W.asked == 1, 'it stands while it aims')
clock = clock + 5
check(open(p) == true and W.asked == 1, 'a slow bow: no second order while it still aims')
W.action = 0
check(open(p) == true and W.asked == 2 and p.shots == 2, 'then the next shot')

p = new({ sees = false })
for _ = 1, 20 do
    check(open(p) == false, 'behind a tree: it walks on')
    clock = clock + 1
end
check(W.asked == 0 and p.shots == nil, 'and none of its tries is used up')
W.sees = true
check(open(p) == true and p.shots == 1, 'it sees the monster: it shoots at once')

p = new({ accept = false })
check(open(p) == false and W.asked == 1 and (p.shots or 0) == 0, 'the server refuses the shot: closer, the try is not counted')
clock = clock + 1
check(open(p) == false and W.asked == 1, 'it walks for a moment')
clock, W.accept = clock + 1, true
check(open(p) == true and W.asked == 2 and p.shots == 1, 'then it tries again')

p = new()
for _ = 1, 3 do
    open(p)
    W.action, clock = 0, clock + 4
end
check(p.shots == 3 and open(p) == false and W.asked == 3, 'three real shots that did not bring it: it walks in, as before')

p = new({ away = 21 })
check(open(p) == false and W.looks == 0, 'farther than 20 yalms: it walks on')
p = new({ spell = 23, crossbow = false, accept = false })
check(open(p) == false and (p.casts or 0) == 0, 'a refused spell is not counted either')
clock, W.accept = clock + 2, true
check(open(p) == true and p.casts == 1, 'one that began is')
p = new({ sub = 1, away = 15, sees = false, vars = { SQUAD_PULLOPEN_7 = 3 } })
check(open(p) == false and W.provokes == nil, 'Provoke needs to see it too')
W.sees = true
check(open(p) == true and W.provokes == 1, 'and is used when it does')
for _ = 1, 2 do
    clock = clock + 4
    open(p)
end
clock = clock + 4
check(W.provokes == 3 and open(p) == true and W.provokes == 3 and p.shots == 1, 'refused three times: it opens as on Auto')
p = new({ sub = 1, away = 15, accept = false, vars = { SQUAD_PULLOPEN_7 = 3 } })
check(not open(p) and W.provokes == 1 and (p.provokes or 0) == 0, 'a Provoke packet rejected by the server is no attempt')
check(p.tryAt == nil and p.closerTill == clock + 2, 'no four-second pause after a rejected Provoke')
clock = clock + 1
check(not open(p) and W.provokes == 1, 'move closer before retrying Provoke')
clock, W.accept = clock + 1, true
check(open(p) and W.provokes == 2 and p.provokes == 1 and W.asked == 0, 'retry Provoke with the first attempt available')
clock = clock + 1
check(open(p) and W.provokes == 2, 'after submission, wait the normal time')
p = new({ sub = 1, away = 15, accept = false, vars = { SQUAD_PULLOPEN_7 = 3 } })
for _ = 1, 3 do
    open(p)
    clock = clock + 4
end
W.accept = true
check(open(p) and W.provokes == 4 and p.provokes == 1 and W.asked == 0, 'three rejected packets do not force a ranged fallback')
p = new({ sub = 1, away = 15, crossbow = false, vars = { SQUAD_PULLOPEN_7 = 3 } })
p.provokes = 3
check(open(p) == false and W.provokes == nil, 'with nothing else to open with it walks in')
p = new()
local see = bot.canSee
bot.canSee = nil
check(open(p) == true and p.shots == 1, 'no answer about the line of sight: the server decides')
bot.canSee = see

print('== the tutorial: call your first squad mate')
local has = assert(loadstring(part('tutorial_forever.lua', 'local function hasSquadMate(player)', 'local function apply(quest)') ..
    '\nreturn hasSquadMate'))()
local function member(kind) return { getObjType = function() return kind end } end
local party = {}
local player = { getID = function() return 4 end, getPartyWithTrusts = function() return party end }
local BODIES = {}
xi.squad.bodies = function() return BODIES end
party = { member(1) }
check(has(player) == false, 'alone: not yet')
party = { member(1), member(1) }
check(has(player) == false, 'another player or an invited bot: not yet')
BODIES = { { mateId = 7 } }
check(has(player) == true, 'a mate that is out as a character')
BODIES, party = {}, { member(1), member(8) }
check(has(player) == true, 'a Classic mate, as before')
xi.squad.bodies = function() error('no V2') end
check(has(player) == true, 'and when the V2 part fails')

print('== the Gambits editor: the mates in call order')
GetSquad = function() return { { slot = 1 }, { slot = 2 }, { slot = 3 } } end
local squadOf = assert(loadstring(part('gambits_squad.lua', 'local function squadOf(player)', '-- (2026-12-06, Discord Ichirou)') ..
    '\nreturn squadOf'))()
local function slots()
    local out = {}
    for i, m in ipairs(squadOf(player)) do out[i] = m.slot end
    return table.concat(out, ',')
end
check(slots() == '1,2,3', 'a squad.lua without an order: by slot')
xi.squad.orderedSquad = function(_, list) return { list[3], list[1], list[2] } end
check(slots() == '3,1,2', 'your order')
xi.squad.extraMembers = function() return { { slot = 99 } } end
check(slots() == '3,1,2,99', 'you and the bots after the mates')
xi.squad.orderedSquad = function() error('x') end
check(slots() == '1,2,3,99', 'an order that fails: by slot')

print(string.format('test_v2_discord_1213: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
