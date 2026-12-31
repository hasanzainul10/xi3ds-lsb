-- Rest in fights while magic is held (alliances, 2026-12-15, the owner): "/p hold magic" follows the member's Rest in fights
-- setting. Held (the HoldMagic bit of ALLY_GATES) with the setting on: it rests at any MP below full and gets up at full;
-- with the setting off nothing changes. When the hold ends above its setting it gets up; being hit still stands it up.
-- xi.bots.fightPause is cut out of bots.lua and run on stand-ins, one turn a second.
--   luajit test_bots_rest_held_magic.lua <server root>
local root = assert(arg[1], 'usage: test_bots_rest_held_magic.lua <server root>')
local passed = 0
local failed = 0

local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local f = assert(io.open(root .. '/modules/custom/lua/bots.lua', 'rb'))
local text = f:read('*a'):gsub('\r\n', '\n')
f:close()
local a = assert(text:find('xi.bots.REST_FIGHT = ', 1, true), 'start not found')
local _, b = text:find('\nend\n', assert(text:find('xi.bots.fightPause = function', a, true)), true)
assert(b, 'end not found')

local HEALING = 33
local alliancesOn = true
xi = { job = { SMN = 15 }, animation = { HEALING = HEALING }, bots = { isCasting = function() return false end },
       v2 = { party = { alliancesOn = function() return alliancesOn end } } }
print = function() end -- (the "stops resting" log line)

local bot = { vars = {}, mp = 80, maxMp = 100, hp = 1000, anim = 0, job = 4 } -- (a Black Mage: mage by its job)
function bot:getMainJob() return self.job end
function bot:getGambitsEnabled() return true end
function bot:getID() return 21000001 end
function bot:getName() return 'Mage' end
function bot:getLocalVar(k) return self.vars[k] or 0 end
function bot:getMaxMP() return self.maxMp end
function bot:getMP() return self.mp end
function bot:getHP() return self.hp end
function bot:getAnimation() return self.anim end
function bot:isEngaged() return false end
function bot:checkDistance() return 5 end

local leader = { x = 0, z = 0 }
function leader:getPos() return { x = self.x, y = 0, z = self.z } end
function leader:getCharVar() return 0 end

local target = {}
function target:getID() return 17000001 end

BotHeal = function(_, on)
    bot.anim = on and HEALING or 0
end
BotAttackOff = function() end
BotIsMoving = function() return false end
BotStop = function() end
BotFoesOn = function() return 0 end

assert((loadstring or load)(text:sub(a, b), '=bots.lua (fightPause)'))()

local function hold(on)
    bot.vars.ALLY_GATES = on and 2 or 0
end

local function fresh(mp, threshold)
    bot.mp, bot.hp, bot.anim = mp, 1000, 0
    bot.vars.SQUAD_RESTFIGHT = threshold
    leader.x, leader.z = 0, 0
    return {}
end

-- Do not begin a rest while a long item is active, even after the initial delay.
xi.action = { category = { ITEM_USING = 28 } }
function bot:getCurrentAction()
    return self.action
end

bot.action = xi.action.category.ITEM_USING
bot.vars.GAMBIT_ITEM_AT = os.time() - 6
local drinking = fresh(5, 20)
check(not xi.bots.fightPause(bot, drinking, leader, target) and bot.anim ~= HEALING, 'no first rest mid-item')
bot.action = 0
check(xi.bots.fightPause(bot, drinking, leader, target) and bot.anim == HEALING, 'rest allowed after item')
bot.vars.GAMBIT_ITEM_AT = 0

-- (code review 2026-12-15) only a member whose role is mage, and neither healer nor tank, rests because magic is held
hold(true)
for _, case in ipairs({ { 3, 0, 'a White Mage (mage and healer by its job)' }, { 7, 0, 'a Paladin (tank)' }, { 8, 0, 'a Dark Knight (melee)' },
                        { 5, 5, 'a Red Mage whose role is set to healer' }, { 4, 1, 'a Black Mage whose role is set to tank' } }) do
    bot.job = case[1]
    local stOther = fresh(90, 40)
    bot.vars.SQUAD_ROLE = case[2]
    check(xi.bots.fightPause(bot, stOther, leader, target) == false and bot.anim ~= HEALING, case[3] .. ' at 90% with Rest in fights 40: held magic does not sit it down')
    bot.mp = 30
    check(xi.bots.fightPause(bot, stOther, leader, target) == true and bot.anim == HEALING, case[3] .. ' below its setting: it rests as always')
end
bot.job, bot.vars.SQUAD_ROLE = 5, 0
local stRdm = fresh(90, 40)
check(xi.bots.fightPause(bot, stRdm, leader, target) == true and bot.anim == HEALING, 'a Red Mage by its job (mage): held, it rests below full')
bot.job = 4

-- held + Rest in fights on (30) + MP 80%: it rests
hold(true)
local st = fresh(80, 30)
check(xi.bots.fightPause(bot, st, leader, target) == true and bot.anim == HEALING, 'held, Rest in fights 30, MP 80%: it sits down')
bot.mp = 95
check(xi.bots.fightPause(bot, st, leader, target) == true and bot.anim == HEALING, 'held: it rests on past its setting + band (50%)')
bot.mp = 100
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0 and st.restFight == nil, 'held: at full MP it gets up')

-- held + Rest in fights off: no resting
st = fresh(80, 0)
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0, 'held, Rest in fights off: it does not rest')
st = fresh(10, 0)
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0, 'held, Rest in fights off, MP 10%: still no resting')

-- the hold released at 80% with setting 30: it stands up
st = fresh(80, 30)
xi.bots.fightPause(bot, st, leader, target)
hold(false)
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0 and st.restFight == nil and (st.restFightNext or 0) == 0,
      'hold released at 80% (setting 30): it stands up, no cooldown')
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0, 'and does not sit again (80% is above its setting)')

-- the hold released below the setting: it rests on to setting + band, as usual
hold(true)
st = fresh(20, 30)
xi.bots.fightPause(bot, st, leader, target)
hold(false)
check(xi.bots.fightPause(bot, st, leader, target) == true and bot.anim == HEALING, 'hold released at 20% (setting 30): it rests on')
bot.mp = 40
check(xi.bots.fightPause(bot, st, leader, target) == true, 'at 40% still resting (below 30 + 20)')
bot.mp = 50
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0, 'at 50% it gets up, as without a hold')

-- held + being hit: it stands up
hold(true)
st = fresh(80, 30)
xi.bots.fightPause(bot, st, leader, target)
bot.hp = 900
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0 and (st.restFightNext or 0) > 0, 'held and hit: it stands up, with the cooldown')
check(xi.bots.fightPause(bot, st, leader, target) == false, 'and does not sit again during the cooldown')

-- held, the leader goes away: it stands up
st = fresh(80, 30)
xi.bots.fightPause(bot, st, leader, target)
leader.x = 30
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0, 'held, you go away: it stands up')

-- a member with no MP (a melee job): never rests for the hold
st = fresh(0, 30)
bot.maxMp = 0
check(xi.bots.fightPause(bot, st, leader, target) == false, 'no MP at all: nothing to rest for')
bot.maxMp = 100

-- hold melee only (bit 1): no change
bot.vars.ALLY_GATES = 1
st = fresh(80, 30)
check(xi.bots.fightPause(bot, st, leader, target) == false, 'hold melee only: above its setting it fights, as before')

-- alliances switched off: as the release (above its setting, no resting whatever ALLY_GATES says)
alliancesOn = false
hold(true)
st = fresh(80, 30)
check(xi.bots.fightPause(bot, st, leader, target) == false and bot.anim == 0, 'alliances off: as the release')
st = fresh(20, 30)
check(xi.bots.fightPause(bot, st, leader, target) == true and bot.anim == HEALING, 'alliances off: below its setting it rests, as the release')
bot.mp = 50
check(xi.bots.fightPause(bot, st, leader, target) == false, 'alliances off: up at setting + band, as the release')

io.write(string.format('test_bots_rest_held_magic: %d passed, %d failed\n', passed, failed))
if failed > 0 then
    os.exit(1)
end
