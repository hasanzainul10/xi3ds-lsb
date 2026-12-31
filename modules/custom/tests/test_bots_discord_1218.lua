-- (2026-12-18) Discord 12-17/12-18 fixes in bots.lua, on parts cut out of the file and run on stand-ins:
--  * koaka_koala "disengages between targets": its monster fell, another is on the party: straight on to it (xi.bots.switchFoe),
--    and a refused attack right after a fight goes again a second later (xi.bots.attackTurn);
--  * Dragus "Mates get stuck and idle": campStuck does not count a turn it casts, rests or uses an item, and the spot it takes
--    is marked as only for now;
--  * Kupo Nut "Drink with (wake)": an item use is under way for ITEM_BUSY seconds (xi.bots.usingItem).
--   luajit test_bots_discord_1218.lua <server root>
local root = assert(arg[1], 'usage: test_bots_discord_1218.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

local f = assert(io.open(root .. '/modules/custom/lua/bots.lua', 'rb'))
local src = f:read('*a'):gsub('\r\n', '\n')
f:close()
local function cut(from, to)
    local a = assert(src:find(from, 1, true), from)
    local b = assert(src:find(to, a, true), to)
    return src:sub(a, b - 1)
end

local clock = 1000
os.time = function() return clock end

local SENT = {}
function BotHeal() end
function BotAttack(id, mob) SENT[#SENT + 1] = mob:getID() return true end
function GetMobByID(id) return MOBS[id % 4096] end
MOBS = {}

xi = { objType = { MOB = 2 }, bots = { isCasting = function(b) return b.casting == true end, planned = function() return false end,
    defends = function() return true end, fightsBack = function() return true end } }
assert(loadstring(src:match('(xi%.bots%.mobByTargid = function.-\nend\n)'), '=bots.lua mobByTargid'))() -- (2026-12-23) the lookup by targid
assert(loadstring(cut('xi.bots.ENGAGE_REACH = ', '\n-- Thief bots ')))()
assert(loadstring(cut('xi.bots.fightsNow = function', '\n-- (2026-12-')))()
xi.bots.FIGHT_ON_RADIUS = 25
xi.bots.linkWaits = function() return false end
xi.bots.ORDER_LEASH = 60
xi.effect = { SLEEP_I = 2, SLEEP_II = 19, LULLABY = 193 }
assert(loadstring(cut('xi.bots.awakeFoe = function', '\n-- (2026-12-06, parity audit gap 6)')))()
assert(loadstring(src:match('(xi%.bots%.placeOf = function.-\nend\n)')))()
assert(loadstring(src:match('(xi%.bots%.CHOICE = .-\nend\n)')))()
assert(loadstring(cut('xi.bots.foeIsFree = function', '\n-- (2026-12-06, parity audit gap 5) its gambit engine holds')))()
assert(loadstring(cut('xi.bots.campTank = function', '\n-- true: this turn the tank')))()
xi.bots.state = function() return nil end
xi.v2 = { party = { alliancesOn = function() return false end } }
assert(loadstring(cut('xi.bots.ITEM_BUSY = ', '\nxi.bots.fightPause = function')))()
local campStuck = assert(loadstring(cut('local function campStuck(', '\n-- (2026-12-16, the owner, Discord Jaymz') .. '\nreturn campStuck'))()

local function unit(id, x)
    local u = { id = id, x = x or 0, alive = true, vars = {} }
    function u:getID() return self.id end
    function u:getTargID() return self.id end
    function u:isAlive() return self.alive end
    function u:isEngaged() return self.target ~= nil end
    function u:getTarget() return self.target end
    function u:getObjType() return xi.objType.MOB end
    function u:getPos() return { x = self.x, y = 0, z = 0 } end
    function u:checkDistance(o) return math.abs(self.x - o.x) end
    function u:getLocalVar(k) return self.vars[k] or 0 end
    function u:hasStatusEffect(effect)
        return self.effect == effect
    end
    function u:getGambitsEnabled() return true end
    function u:hasPreventActionEffect() return false end
    function u:getZoneID() return 0 end
    function u:getPartyWithTrusts() return self.party or { self } end
    MOBS[id] = u
    return u
end

-- ---------------------------------------------------------------- switchFoe
local leader, bot = unit(1), unit(2)
local dead, next1 = unit(10, 3), unit(11, 5)
local FOES = { next1 }
SquadPartyFoes = function() return #FOES, '', FOES[1] and FOES[1]:getTargID() or 0 end
dead.alive, bot.target = false, dead
local st = { attacking = 10 }
check(xi.bots.switchFoe(bot, st, leader, nil, dead, false, true) and SENT[#SENT] == 11, 'its monster fell, another is on the party: attacked at once')
SENT = {}
check(not xi.bots.switchFoe(bot, { attacking = 10 }, leader, { x = 0, z = 0 }, dead, false, true) and #SENT == 0, 'at a camp: left to campTarget')
check(not xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, true, true), 'with plans or told to stop: no')
check(not xi.bots.switchFoe(bot, { attacking = 10, mode = 'stay' }, leader, nil, dead, false, true), 'told to stay: no')
FOES = {}
check(not xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, false, true), 'nothing else on the party: no (it disengages, as before)')
FOES = { next1 }
xi.bots.defends = function() return false end
check(not xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, false, true), '"Defend the party" off: no')
xi.bots.defends = function() return true end

-- (2026-12-22) what another member fights already comes before the nearest, while it is in reach
local mate, other = unit(30), unit(31, 9)
bot.party, mate.target, other.target = { bot, mate }, other, mate
check(xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, false, true) and SENT[#SENT] == other:getID(),
    'another member fights one already: that one, not the nearest')
other.x = 40
check(xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, false, true) and SENT[#SENT] == next1:getID(),
    '... not when it is out of reach')
bot.party, mate.target, SENT = nil, nil, {}

-- A quick retarget after a kill must respect the same sleep protection as a normal turn.
local ally, awake = unit(20), unit(21, 7)
function leader:getAlliance()
    return { bot, ally }
end
ally.target = awake
next1.vars.ALLY_SLEPT, next1.effect = ally:getID(), xi.effect.LULLABY
-- A second sleeper with no duty mark must not become the replacement.
local sleeping, mage = unit(22, 4), unit(23)
sleeping.effect, mage.target = xi.effect.SLEEP_II, sleeping
function leader:getAlliance()
    return { bot, mage, ally }
end
check(xi.bots.awakeFoe(bot, leader, next1) == awake, 'skip the unmarked sleeper when replacing a marked one')
check(xi.bots.awakeFoe(bot, leader, sleeping, true) == awake, 'unmarked sleep is still sleep')
function leader:getAlliance()
    return { bot, ally }
end
function leader:hasClaim(target)
    return target == awake and not target.foreign
end
function leader:getNotorietyList()
    return self.foes or {}
end
function awake:getUntargetable()
    return false
end
local place = { x = 0, y = 0, z = 0, fight = 25 }
do
    -- A fresh plan selection can be on another alliance party, absent from this
    -- party's hate lists and not yet targeted by anyone else.
    local reach = xi.bots.engageDistance
    xi.bots.engageDistance = function() return 25 end
    ally.target, awake.target, next1.target = nil, mage, leader
    for _, effect in ipairs({ xi.effect.SLEEP_I, xi.effect.SLEEP_II, xi.effect.LULLABY }) do
        next1.effect = effect
        local st = { pick = { id = next1:getID(), till = os.time() + 5 } }
        check(xi.bots.keepChoice(bot, st, leader, awake, place) == awake, 'a fresh awake choice beats a sleeping lock ' .. effect)
        check(st.pick.id == awake:getID(), 'the lock now remembers the awake target ' .. effect)
        next1.effect = nil
        check(xi.bots.keepChoice(bot, st, leader, next1, place) == awake, 'do not jump back immediately when it wakes')
    end
    next1.effect, next1.target, xi.bots.engageDistance = xi.effect.LULLABY, nil, reach
end
ally.target, awake.target, leader.foes = nil, leader, { awake }
FOES = { next1, awake }
check(xi.bots.fightOnTarget(bot, leader, place, false) == awake, 'nobody engaged yet, prefer an awake attacker')
check(xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, false, true) and SENT[#SENT] == awake:getID(),
    'quick switch chooses the awake attacker before allies engage')
SENT = {}
next1.vars.ALLY_SLEPT = 0
bot.vars.SQUAD_ROLE = 1
for _, effect in ipairs({ xi.effect.SLEEP_I, xi.effect.SLEEP_II, xi.effect.LULLABY }) do
    next1.effect = effect
    check(xi.bots.fightOnTarget(bot, leader, place, false) == awake, 'tank after a kill skips an unmarked sleeper ' .. effect)
    bot.target = next1
    check(xi.bots.fightOnTarget(bot, leader, nil, false) == awake, 'an existing target falls asleep ' .. effect)
    bot.target = dead
    bot.vars.SQUAD_ROLE, bot.party, mate.target, next1.target = 0, { bot, mate }, next1, leader
    check(xi.bots.fightOnTarget(bot, leader, nil, false) == awake, 'a party vote follows a sleeping add ' .. effect)
    bot.vars.SQUAD_ROLE, bot.party, mate.target, next1.target = 1, nil, nil, nil
end

bot.target = next1
awake.foreign = true
check(xi.bots.fightOnTarget(bot, leader, nil, false) == next1, 'foreign claim cannot replace an existing target')
awake.foreign, next1.effect = nil, nil
check(xi.bots.fightOnTarget(bot, leader, nil, false) == next1, 'retains an awake target')
bot.target, next1.effect = dead, xi.effect.LULLABY

if xi.bots.awakeDefense then
    check(xi.bots.awakeDefense(bot, leader, next1, place, 25, nil) == awake, 'defense before allies engage')
    check(xi.bots.awakeDefense(bot, leader, next1, place, 5, nil) == next1, 'plan reach still limits the tank')
    xi.bots.linkWaits = function() return true end
    check(xi.bots.awakeDefense(bot, leader, next1, place, 25, place) == next1, 'waiting links stay out of the fight')
    place.state, bot.target = 'pulling', next1
    check(xi.bots.fightOnTarget(bot, leader, place, false) == next1, 'a waiting link never replaces a sleeping pull')
    local link = unit(70, 4)
    link.target, ally.target = leader, link
    xi.bots.linkWaits = function(_, mob) return mob == link end
    check(xi.bots.awakeFoe(bot, leader, next1, true, place, false) == awake, 'do not switch to a waiting link another ally has targeted')
    local function picked()
        return xi.bots.keepChoice(bot, { pick = { id = link:getID(), till = os.time() + 5 } }, leader, awake, place)
    end
    check(picked() == awake, 'a recent target lock cannot restore the waiting link')
    xi.bots.linkWaits = function() return false end
    check(xi.bots.awakeFoe(bot, leader, next1, true, place, false) == link, 'after the delay the ally target can be assisted again')
    check(picked() == link, 'a valid recent target lock still works after the delay')
    ally.target = nil
    place.state, bot.target = nil, dead
end
bot.vars.SQUAD_ROLE, next1.vars.ALLY_SLEPT = 0, ally:getID()
awake.effect = xi.effect.SLEEP_I
check(xi.bots.fightOnTarget(bot, leader, place, false) == next1, 'all asleep, keep the original choice')
awake.effect, awake.foreign = nil, true
check(xi.bots.fightOnTarget(bot, leader, place, false) == next1, 'a foreign claim cannot replace a sleeping target')
awake.foreign, awake.x = false, 26
check(xi.bots.fightOnTarget(bot, leader, place, false) == next1, 'do not extend fight radius')
awake.x, awake.target = 7, mage
check(xi.bots.fightOnTarget(bot, leader, place, false) == next1, 'old hate on the leader is insufficient')
ally.target, awake.target, leader.foes = awake, nil, {}

FOES = { next1, awake }
check(not xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, false, true) and #SENT == 0,
    'after a kill, leave the lulled add for the awake enemy a party member fights')
next1.effect = nil
check(xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, false, true) and SENT[#SENT] == next1:getID(),
    'a stale mark does not block a quick switch once the sleep wears off')
next1.effect = xi.effect.LULLABY
ally.target = nil
FOES = { next1 }
check(xi.bots.switchFoe(bot, { attacking = 10 }, leader, nil, dead, false, true) and SENT[#SENT] == next1:getID(),
    'the last sleeping enemy can still be fought')

-- ---------------------------------------------------------------- attackTurn after a fight
local b2, foe = unit(3), unit(12, 4)
SENT = {}
local st2 = { attacking = nil }
for _ = 1, 8 do
    xi.bots.attackTurn(b2, st2, foe) -- (refused every time: it never gets engaged)
    clock = clock + 1
end
check(#SENT == 4, 'refused after a fight: again after 1 s twice, then every 3 s (' .. #SENT .. ' in 8 s)')

-- ---------------------------------------------------------------- campStuck
local b3 = unit(4, 5)
local s3 = { campSpot = { x = 0, y = 0, z = 0 } }
b3.casting = true
for _ = 1, 6 do campStuck(b3, s3, 25) end
check(s3.campSpot.x == 0, 'casting: no turn counts')
b3.casting, s3.resting = false, true
for _ = 1, 6 do campStuck(b3, s3, 25) end
check(s3.campSpot.x == 0, 'resting: no turn counts')
s3.resting, b3.vars.GAMBIT_ITEM_AT = nil, clock
for _ = 1, 6 do campStuck(b3, s3, 25) end
check(s3.campSpot.x == 0, 'an item use under way: no turn counts')
b3.vars.GAMBIT_ITEM_AT = 0
local took = false
for _ = 1, 6 do took = campStuck(b3, s3, 25) or took end
check(took and s3.campSpot.x == 5 and s3.campSpot.stuck == true, 'standing still otherwise: takes where it stands, only for now')
check(src:find('if st.attacking and st.campSpot and st.campSpot.stuck then', 1, true) ~= nil, 'think drops that spot when the fight ends')

-- ---------------------------------------------------------------- usingItem
local b4 = unit(5)
b4.vars.GAMBIT_ITEM_AT = clock - 2
check(xi.bots.usingItem(b4), 'an item used 2 s ago: still under way')
b4.vars.GAMBIT_ITEM_AT = clock - 3
check(not xi.bots.usingItem(b4), '3 s ago: done')
check(src:find('not xi.bots.isCasting(bot) and not xi.bots.usingItem(bot) and os.time() >= (st.partyWait or 0)', 1, true) ~= nil,
    'the re-sit waits for the item use')

print(string.format('test_bots_discord_1218: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
