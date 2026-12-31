-- (2026-12-19) Discord 12-18/12-19 fixes, on parts cut out of the real files and run on stand-ins:
--  * krazy, Squad Grips: "Squad gets all gear" takes a grip (damage 1, no weapon skill), and it is rated by what it adds;
--  * Jaymz, raise order: a fallen mate waits for a Raise that is on its way, and for every job that can cast one;
--  * jamiehavok, animas: with the Supplies perk off the Use item list shows what that mate carries;
--  * Yurial and Hexblood, "v2 tanks run away from TA": a mate keeps the spot it has when a player steps up to it.
--  * Dexee, "Springfielda": a deleted character does not hold its name against a squad mate.
--   luajit test_discord_1219.lua <server root>
local ROOT = assert(arg and arg[1], 'usage: test_discord_1219.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

local function read(rel)
    local f = assert(io.open(ROOT .. '/' .. rel, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

local function cut(src, from, to)
    local a = assert(src:find(from, 1, true), from)
    local b = assert(src:find(to, a + #from, true), to)
    return src:sub(a, b - 1)
end

local clock = 1000
os.time = function() return clock end

-- ---------------------------------------------------------------- grips
print('== grips')
package.preload['modules/module_utils'] = function() return true end
xi = { mod = {}, bots = {} }
local squad = read('modules/custom/lua/squad.lua')
function squadAutoSkips() return false end
assert(loadstring(cut(squad, 'function squadAutoPoolFits(info, race, job)', 'function squadGearPool(job)')))()
local grip = { name = 'spear_strap', level = 1, slot = 2, skill = 0, shield = 0, dmg = 1, delay = 999, mods = {} }
local function like(change)
    local t = {}
    for k, v in pairs(grip) do t[k] = v end
    for k, v in pairs(change) do t[k] = v end
    return t
end
check(squadAutoPoolFits(grip, 1, 1) == true, 'a grip may be chosen')
check(not squadAutoPoolFits(like({ slot = 1 }), 1, 1), 'a Main piece with damage and no weapon skill: still not')
check(not squadAutoPoolFits(like({ slot = 3 }), 1, 1), 'one for Main and Sub: still not')
check(not squadAutoPoolFits(like({ slot = 4 }), 1, 1), 'a ranged one (the Soulgauger): still not')
check(not squadAutoIsGrip(like({ shield = 1 })) and not squadAutoIsGrip(like({ skill = 3 })), 'a shield and a sword are no grips')

for i, n in ipairs({ 'DEF', 'HP', 'MP', 'STR', 'DEX', 'VIT', 'AGI', 'INT', 'MND', 'CHR', 'EVA' }) do xi.mod[n] = i end
SQUAD_GEAR_SCORE = nil
assert(loadfile(ROOT .. '/modules/custom/late/squad_gear_score.lua'))()
local rate = SQUAD_GEAR_SCORE.rate
check(rate(grip, 1, 50) == rate(like({ dmg = 0, delay = 0 }), 1, 50), 'its damage 1 is worth nothing')
check(rate(like({ mods = { [xi.mod.STR] = 2 } }), 1, 50) > rate(grip, 1, 50) + 1, 'what it adds is')

-- ---------------------------------------------------------------- Raise
print('== a Raise on its way')
local bots = read('modules/custom/lua/bots.lua')
local planned, casting = false, nil
xi.bots.planned = function() return planned end
SquadRaiseComing = function(m) return casting == m end
assert(loadstring(cut(bots, 'xi.bots.RAISE_DUE, xi.bots.RAISE_TAKE_S', '-- a member of the player\'s party (a character or a squad mate) by id')))()
local function member(id, main, mainLevel, sub, subLevel)
    local m = { vars = {}, alive = true }
    function m:getID() return id end
    function m:isAlive() return self.alive end
    function m:getMainJob() return main or 1 end
    function m:getMainLvl() return mainLevel or 75 end
    function m:getSubJob() return sub or 0 end
    function m:getSubLvl() return subLevel or 0 end
    function m:getLocalVar(k) return self.vars[k] or 0 end
    function m:setLocalVar(k, v) self.vars[k] = v end
    function m:getParty() return self.party end
    return m
end
local you, down = member(1), member(2)
local near = xi.bots.raiseNear
local st = { deadAt = clock }
check(near(down, you, false, st) == false, 'nothing on its way: its time runs')
casting = down
check(near(down, you, false, st) == true, 'one is being cast on it: it stays')
casting = nil
xi.bots.raiseDue(down, 12)
xi.bots.raiseDue(down, 5)
clock = clock + 11
check(near(down, you, false, st) == true, 'you asked for one: it stays (a shorter note does not cut it)')
clock = clock + 1
check(near(down, you, false, st) == false, 'nobody came: its time runs again')
check(near(down, you, true, st) == true, 'offered: it stays to take it')
clock = clock + 19
check(near(down, you, true, st) == true, '... for a while')
clock = clock + 1
check(near(down, you, true, st) == false, '... not for ever')
st.deadAt = clock
check(near(down, you, true, st) == true, 'the next fall counts from its own offer')
xi.bots.raiseDue(down, 12)
check(near(down, nil, true, st) == false, 'a bot without a leader: as before')
clock, planned = clock + 60, true
check(near(down, you, true, st) == true and near(down, you, false, st) == false, 'with plans: as before')
planned = false

print('== who can raise')
xi.v2 = { party = { alliancesOn = function() return false end } }
local canRaise = assert(loadstring(cut(bots, 'xi.bots.RAISE_JOBS = ', '\nlocal function tell(') .. '\nreturn partyCanRaise'))()
local function with(...)
    local m = member(3, ...)
    down.party = { down, m }
    return canRaise(down), m
end
check(with(3, 25) and not with(3, 24), 'WHM 25')
check(with(5, 38) and not with(5, 37), 'RDM 38')
check(with(7, 50) and not with(7, 49), 'PLD 50')
check(with(20, 35) and not with(20, 34), 'SCH 35')
check(with(4, 75, 3, 37) and not with(4, 40, 3, 20), 'a support job WHM at its level')
check(not with(1, 75, 6, 37), 'WAR/THF: nobody')
local _, healer = with(3, 75)
healer.alive = false
check(not canRaise(down), 'a fallen White Mage raises nobody')
down.party = { member(2, 3, 75) }
check(not canRaise(down), 'nor does it raise itself')
check(bots:find('xi.bots.raiseDue(target, 20)', 1, true) and bots:find('xi.bots.raiseDue(m, 12)', 1, true) and bots:find('xi.bots.raiseDue(fallen, 5)', 1, true),
    'a Raise you ask for and the walk of a Raise rule both tell it')

-- ---------------------------------------------------------------- animas
print('== the Use item list with the Supplies perk off')
xi.inv = { INVENTORY = 0 }
local ANIMA, POTION, SWORD = 5261, 4112, 16535
local function carries(id, list)
    local b = { getID = function() return id end }
    function b:getItems()
        local out = {}
        for _, i in ipairs(list) do out[#out + 1] = { getID = function() return i end } end
        return out
    end
    return b
end
local onPerk, offPerk = carries(11, { 4151 }), carries(12, { ANIMA, SWORD })
local perks, level3 = { [11] = true, [12] = false }, false
package.loaded['modules/custom/lua/gambits_member'] = { mateBodies = function() return { { entity = onPerk }, { entity = offPerk } } end }
local IT = { levelThree = function() return level3 end, list = function() return { POTION } end, why = function(id) return id == SWORD and 'gear' or nil end }
xi.v2.member = { cardOf = function(id) return (id == 11 or id == 12) and 7 or nil end }
local items = read('modules/custom/v2/items.lua')
local ownBag = cut(items, 'function IT.ownBag(botId)', '\n-- (C++, bots.cpp) may this Ex item')
assert(loadstring('local IT, suppliesOn = ...\n' .. cut(items, 'function IT.editorList(player)', 'function IT.forget(') .. ownBag))(IT, function(id) return perks[id] end)
local me = carries(1, { 9999 })
local function list() return table.concat(IT.editorList(me), ' ') end
check(list() == '4112 5261', 'the unlocked ones and what the mate without Supplies carries: ' .. list())
perks[12] = true
check(list() == '4112', 'the perk on: the unlocked ones only: ' .. list())
perks[12], level3 = false, true
check(list() == '4151 5261 9999', 'world level 3: every bag, no unlocks, as before: ' .. list())
check(IT.ownBag(12) and not IT.ownBag(11) and not IT.ownBag(99), 'ownBag: the mate without the perk; not an invited bot')

-- ---------------------------------------------------------------- Trick Attack (the C++ side by its text: it needs a running map)
print('== Trick Attack')
local cpp = read('modules/custom/cpp/bots.cpp')
local keep = cut(cpp, 'void reserveCombatPosition(Bot* b, CCharEntity* PChar, CBattleEntity* target)\n{', '\n}\n')
local a = keep:find('occupied = combatOccupants(PChar, false);', 1, true)
local b = keep:find('if (!found)\n    {\n        occupied = combatOccupants(PChar);', 1, true)
check(a and b and a < b, 'the spot it has: bots only; players count when it needs a new one')
check(bots:find('thiefMove(bot, spot, true)', 1, true) ~= nil, 'the Trick Attack partner spot says it is beside a player')

-- ---------------------------------------------------------------- deleted characters (the C++ side by its text)
print('== a deleted character\'s name')
for _, fn in ipairs({ 'BotCreate', 'BotRename' }) do
    local part = cut(cpp, 'set_function("' .. fn .. '",', 'auto taken = ')
    check(part:find('validName(name)', 1, true) and part:find('freeDeletedName(name);', 1, true), fn .. ': a valid name is freed before it is looked up')
end
check(cut(cpp, 'set_function("BotNameTaken",', '});'):find('accid <> 0', 1, true) ~= nil, 'BotNameTaken: a deleted character does not count')

-- ---------------------------------------------------------------- squad chat's mission list
print('== missions')
do
    xi.mission = { log_id = { ZILART = 3, COP = 6, TOAU = 4 }, area = { [0] = 'sandoria' }, id = { sandoria = { SMASH = 0, BAT = 1, NONE = 65535 } } }
    local askedFor = {}
    local who = { getNation = function() return 0 end, getCurrentMission = function() return 65535 end,
        hasCompletedMission = function(_, _, id) askedFor[id] = true return id == 0 end }
    local story = assert(loadstring(cut(squad, 'local function chatStoryField(player)', '\n-- (2026-12-11) the same list') .. '\nreturn chatStoryField'))()
    check(story(who) == 'sandoria:65535:0', 'the list is as before: ' .. story(who))
    check(askedFor[0] and askedFor[1] and not askedFor[65535], 'and "no mission" is not asked for')
end

print(string.format('test_discord_1219: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
