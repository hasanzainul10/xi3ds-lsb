-----------------------------------
-- Squadmates V2 (2026-12-12, Discord blitz): Auto-equip and the Level Sync outfit on a squad mate's body, as a Classic squad mate
-- gets them at a call. Runs the real squad_recruit_kit.lua, xi.squad.bodyGear with squadAutoEquip (cut out of squad.lua) and the
-- level step of bots.lua on stand-ins: no server, no database.
--   luajit test_v2_auto_gear.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_v2_auto_gear.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path

local passed, failed = 0, 0
local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL: ' .. label)
    end
end

local function read(rel)
    local f = assert(io.open(ROOT .. '/' .. rel, 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

local clock = 100000
os.time = function() return clock end

-- ---------------------------------------------------------------- the stand-in world
local W = { level3 = false, gearPerk = true }
xi = { itemState = { EQUIPPED = 5 }, job = { PLD = 7 }, settings = { main = {} }, msg = { channel = {} }, squad = {}, bots = {} }
Module = { new = function() return {} end }
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_bags'] = function() return { worldOn = function() return W.level3 end, mode = function() return W.level3 end, stock = function() return {} end } end
package.preload['modules/custom/lua/squad_food'] = function() return { enabled = false } end
package.preload['modules/custom/v2/member'] = function()
    xi.v2 = { member = {
        perk = function(_, name) return name == 'sharedGear' and W.gearPerk end,
        control = function(e) return e:getID() == 21000001 and 'owner' or 'self' end,
    } }
    return true
end
for _, name in ipairs({ 'bots_inventory', 'bots_craft', 'bots_live', 'bots_gear', 'bots_party' }) do
    package.preload['modules/custom/lua/' .. name] = function() return {} end
end

local MAIN, SUB, HEADS, BODIES = 1, 2, 2 ^ 4, 2 ^ 5
local ITEMS = {}
local function item(id, level, slot, skill) ITEMS[id] = { valid = true, level = level, jobs = 0xFFFFFF, slot = slot, skill = skill or 0 } end
item(100, 1, MAIN, 3) item(110, 10, MAIN, 3) item(120, 20, MAIN, 3) item(130, 30, MAIN, 3)
item(200, 1, BODIES) item(210, 10, BODIES) item(220, 20, BODIES) item(230, 30, BODIES)
item(310, 10, HEADS)
local UNLOCKS, PICKS = {}, 0

local OWNER, BODY, STRAY, MATE, WAR = 4, 21000001, 21000009, 7, 1
local function character(id, level)
    local c = { vars = {}, locals = {}, bag = {}, worn = {}, size = 30, own = level, level = level, engaged = false }
    function c:getID() return id end
    function c:getName() return 'Mira' end
    function c:isAlive() return true end
    function c:getMainJob() return self.job or WAR end
    function c:getJobLevel() return self.own end
    function c:getMainLvl() return self.level end
    function c:getSubJob() return 0 end
    function c:getSubLvl() return 0 end
    function c:getMaxMP() return 0 end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    function c:getLocalVar(k) return self.locals[k] or 0 end
    function c:setLocalVar(k, v) self.locals[k] = v end
    function c:getCharVarsWithPrefix(prefix)
        local out = {}
        for k, v in pairs(self.vars) do
            if k:sub(1, #prefix) == prefix then out[k] = v end
        end
        return out
    end
    function c:isEngaged() return self.engaged end
    function c:getItemCount(i) return self.bag[i] or 0 end
    function c:getFreeSlotsCount() return self.size end
    function c:addItem(i, n) self.bag[i] = (self.bag[i] or 0) + n return true end
    function c:delItem(i, n)
        self.bag[i] = (self.bag[i] or 0) - n
        if self.bag[i] <= 0 then self.bag[i] = nil end
        return true
    end
    function c:findItems(i) return self.bag[i] and { { getLocationID = function() return 0 end, state = function() return 0 end } } or {} end
    function c:getEquipID(slot) return self.worn[slot] or 0 end
    function c:equipItem(i, _, slot) if self.bag[i] and ITEMS[i].level <= (((xi.settings.map ~= nil and xi.settings.map.DISABLE_GEAR_SCALING == false)) and self.own or self.level) then self.worn[slot] = i end end
    function c:unequipItem(slot) self.worn[slot] = nil end
    -- the server: the level changes, what is above it comes off (charutils CheckValidEquipment)
    function c:play(level)
        self.level = level
        for slot, i in pairs(self.worn) do
            if ITEMS[i].level > (((xi.settings.map ~= nil and xi.settings.map.DISABLE_GEAR_SCALING == false)) and self.own or level) then self.worn[slot] = nil end
        end
    end
    return c
end

local owner, body, mate
GetPlayerByID = function(id) return id == OWNER and owner or nil end
GetSquadItemInfo = function(id) return ITEMS[id] or { valid = false } end
GetSquadUnlocks = function() PICKS = PICKS + 1 return UNLOCKS end
SetSquadEquip = function(_, job, slot, id) mate.saved[slot] = id; mate.savedJob = job end

-- ---------------------------------------------------------------- squad.lua: the real choice
local squad = read('modules/custom/lua/squad.lua')
local a = assert(squad:find('xi.squad.bodyGear = function', 1, true), 'xi.squad.bodyGear')
local b = assert(squad:find('-- V1 BEGIN: a squad Trust\'s once-a-second team tick', a, true))
local STARTED = 0
local env = setmetatable({
    ensureStarterGear = function() STARTED = STARTED + 1 end,
    itemLevel = function(id) return ITEMS[id].level end,
    levelsFor = function(m) return m.jobs[m.mjob].level, 0, 0 end,
    hasBit = function(mask, n) return math.floor((mask or 0) / (2 ^ n)) % 2 == 1 end,
    squadAllGear = function() return false end,
    squadWeaponType = function() return 0, 0 end,
    squadSubConflict = function() return nil end,
    squadCanDualWield = function() return false end,
    squadRaceFits = function() return true end,
    squadAutoAnimatorFits = function() return true end,
    squadGearIsRare = function() return false end,
    squadOutfitFix = function(o) return o end,
    SQUAD_SWITCHES = { partyTank = function() return false end },
    SQUAD_TWO_HANDED = {}, SQUAD_RARE = {},
}, { __index = _G })
setfenv(assert(loadstring(squad:sub(a, b - 1), '=squad.lua gear')), env)()

-- (2026-12-13) the bots' own dressing from everything they carry (bots_live_keep.lua): the kit keeps it off a squad mate
local DRESSED = 0
require('modules/custom/lua/bots_live').dress = function() DRESSED = DRESSED + 1 return 3 end
assert(loadfile(ROOT .. '/modules/custom/lua/squad_recruit_kit.lua'))()
local K = xi.recruits.kit
xi.recruits.mateOf = function(id) return id == BODY and MATE or nil end
xi.recruits.ownerOf = function(id) return id == BODY and OWNER or nil end
xi.recruits.mateRow = function() return mate, true end
xi.recruits.tell = function() end

local function world(level, auto, saved)
    UNLOCKS, PICKS, STARTED, W.level3, W.gearPerk = {}, 0, 0, false, true
    for id in pairs(ITEMS) do UNLOCKS[id] = true end
    owner, body = character(OWNER, 75), character(BODY, level)
    owner:setCharVar('SQUAD_AUTOEQUIP', auto and 1 or 0)
    mate = { id = MATE, name = 'Mira', mjob = WAR, sjob = 0, race = 1, jobs = { [WAR] = { level = level } }, equip = { [WAR] = saved }, saved = {} }
    K.leave(BODY, nil, owner, { mate = MATE })
end

local function look(why) clock = clock + 60 return K.pass(body, owner, { name = 'Mira', mate = MATE }, mate, why) end
local function wears(...)
    local want = { [0] = (select(1, ...)), [5] = (select(2, ...)), [4] = (select(3, ...)) }
    return body.worn[0] == want[0] and body.worn[5] == want[5] and body.worn[4] == want[4]
end

print('== Auto-equip at a call, a level up and a job change')
world(20, true, { [0] = 100, [5] = 200 })
look('apply')
check(wears(120, 220, 310), 'called: the best it can wear at 20')
check(mate.saved[0] == 120 and mate.saved[5] == 220, 'and saved on its card, as at a Classic call')
check(STARTED == 1 and not body.bag[100], 'its starter gear first; the old piece is taken back')
local picks = PICKS
look('sync') look('sync')
check(PICKS == picks, 'not chosen again at every look')
mate.jobs[WAR].level = 30
look('sync')
check(wears(120, 220, 310) and PICKS == picks, 'its card levelled, its body not yet (a fight): nothing changes')
body.own = 30
body:play(30)
check(K.now(body) == true and wears(130, 230, 310), 'the level up: dressed at once')
check(not body.bag[120] and not body.bag[220], 'and the old pieces taken back')

world(20, false, { [0] = 100, [5] = 200 })
look('apply')
check(wears(100, 200, nil) and PICKS == 0 and next(mate.saved) == nil, 'Auto-equip off: your own choice stays')
world(20, true, { [0] = 100, [5] = 200 })
owner:setCharVar(string.format('SQUAD_GLOCK_%d_%d', MATE, WAR), 1)
look('apply')
check(wears(100, 220, 310), 'a locked slot stays')
world(20, true, { [0] = 100 })
mate.mjob, mate.jobs[2], mate.equip[2] = 2, { level = 20 }, { [0] = 110 }
look('sync')
check(PICKS == 0, 'a job change that waits for a town: not chosen for yet')
body.job = 2
look('apply')
check(body.worn[0] == 120 and mate.savedJob == 2, 'on the new job: chosen for it')

print('== the bots\' own dressing (Discord blitz: a level 1 hat took the cloak off)')
do
    local dress = require('modules/custom/lua/bots_live').dress
    world(20, true, { [0] = 100, [5] = 200 })
    look('apply')
    check(dress(body) == 0 and DRESSED == 0, 'a mate with an outfit: kept off')
    check(dress(character(STRAY, 20)) == 3 and DRESSED == 1, 'an invited bot: as before')
end

print('== Level Sync')
world(30, false, { [0] = 130, [5] = 230, [4] = 310 })
look('apply')
check(wears(130, 230, 310), 'its own gear')
body:play(20)
check(wears(nil, nil, 310), '(the server takes off what is above the level)')
check(K.now(body) == true and wears(120, 220, 310), 'synced to 20, Auto-equip off: the best for 20 in the empty slots, the hat stays')
check(next(mate.saved) == nil and mate.equip[WAR][0] == 130, 'nothing saved')
picks = PICKS
look('sync') look('sync')
check(PICKS == picks and wears(120, 220, 310), 'kept, not chosen at every look')
body:play(10)
check(K.now(body) and wears(110, 210, 310), 'a lower sync: chosen again')
body:play(20)
check(K.now(body) and wears(120, 220, 310), 'the sync level rises: chosen again')
body:play(30)
check(K.now(body) and wears(130, 230, 310) and not body.bag[120] and not body.bag[220], 'the sync ends: its own gear back, the others gone')

world(30, true, { [0] = 130, [5] = 230 })
body:play(20)
look('apply')
check(mate.saved[0] == nil and mate.saved[4] == 310 and wears(120, 220, 310), 'called while synced: its card gets the choice for its own level')

world(30, false, { [0] = 130, [5] = 230 })
UNLOCKS = { [130] = true, [230] = true, [210] = true }
look('apply')
body:play(20)
K.now(body)
check(wears(nil, 210, nil) and not body.bag[130], 'nothing to replace the weapon: left out, not tried for ever')

print('== Level Sync with gear scaling on (2026-12-15, the owner: as for you)')
world(30, false, { [0] = 130, [5] = 230, [4] = 310 })
look('apply')
xi.settings.map = { DISABLE_GEAR_SCALING = false }
picks = PICKS
body:play(20)
K.now(body)
check(wears(130, 230, 310) and PICKS == picks and next(mate.saved) == nil, 'synced to 20: its own gear, nothing chosen or saved')
xi.settings.map = { DISABLE_GEAR_SCALING = true }
body:play(10)
K.now(body)
check(wears(110, 210, 310), 'scaling off again: the best for the level, as before')
xi.settings.map = nil

print('== in a fight')
world(30, false, { [0] = 130, [5] = 230 })
look('apply')
body.engaged = true
body:play(20)
check(K.now(body) == false and wears(120, 220, nil), 'its weapon was taken off in the fight: it gets one now')
body:play(30)
check(K.now(body) == false and wears(120, 220, nil), 'armed: the rest waits')
body.engaged = false
check(K.now(body) == true and wears(130, 230, nil), 'and is done after it')

print('== a level up in a fight, with a gear swap in it (2026-12-19, Discord Yurial)')
world(20, true, { [0] = 100, [5] = 200 })
look('apply')
mate.jobs[WAR].level, body.own, body.engaged = 30, 30, true
body:play(30)
picks, mate.saved = PICKS, {}
local during = K.wearing(body, mate, owner)
check(during[0] == 120 and during[5] == 220 and PICKS == picks and next(mate.saved) == nil, 'the swap gets the outfit it has: nothing new is chosen that nobody hands out')
check(K.now(body) == false and wears(120, 220, 310), 'still in the fight: as it was')
body.engaged = false
check(K.now(body) == true and wears(130, 230, 310) and mate.saved[0] == 130, 'after it: chosen, handed out and put on')

print('== who is left alone')
world(30, true, { [0] = 100 })
local stray = character(STRAY, 30)
check(K.now(stray) == true and next(stray.worn) == nil and PICKS == 0, 'an invited bot dresses itself')
W.gearPerk = false
look('apply')
check(PICKS == 0, 'the "Gear" perk off: nothing is chosen or issued')
world(30, true, { [0] = 100 })
xi.squad.bodyGear, env.keep = nil, xi.squad.bodyGear
look('apply')
check(body.worn[0] == 100, 'a squad.lua without the service: the card\'s gear, as before')
xi.squad.bodyGear = env.keep

print('== bag level 3: from what it carries')
world(30, true, { [0] = 100 })
W.level3 = true
xi.recruits.bagOf = function() return BODY end
xi.squad.bagGear = { on = function() return true end, candidates = function() return body.bag end, stock = function() return body.bag end }
body.bag = { [100] = 1, [120] = 1, [130] = 1, [220] = 1 }
look('apply')
check(wears(130, 220, nil) and STARTED == 0, 'the best in its bag')
body:play(20)
K.now(body)
check(wears(120, 220, nil) and body.bag[130] == 1, 'synced: from its bag, and nothing leaves it')
body:play(30)
K.now(body)
check(wears(130, 220, nil), 'and back')
xi.squad.bagGear, xi.recruits.bagOf, W.level3 = nil, nil, false

print('== gear swaps stage 3: the pieces of its gear sets are issued, its mode\'s set is worn, and it is left alone during an action')
world(30, false, { [0] = 130, [5] = 230 })
look('apply')
check(wears(130, 230, nil) and body.bag[120] == nil and body.bag[310] == nil, 'no set: only its outfit')
local SETS = { cure = { [0] = 120, [4] = 310 }, tp = { [4] = 310 }, both = { [0] = 130, [5] = 210 } }
package.loaded['modules/custom/lua/squad_gearsets'] = { find = function(o, job, name) return (o == owner and job == WAR and SETS[name]) and { items = SETS[name] } or nil end }
local used, modeSet, acting = { modes = {}, rules = { 'cure' } }, nil, false
xi.v2.gearswap = {
    setsFor = function(b) return b == body and used or { modes = {}, rules = {} } end,
    acting = function() return acting end,
    layer = function(_, _, mateId, want)
        local out = {}
        for slot, id in pairs(want) do out[slot] = id end
        for slot, id in pairs((mateId == MATE and modeSet) and SETS[modeSet] or {}) do out[slot] = id end
        return out
    end,
}
look('sync')
check(body.bag[120] == 1 and body.bag[310] == 1 and wears(130, 230, nil), 'a rule\'s set: its sword and hat are issued; it still wears its outfit')
used = { modes = { 'tp' }, rules = { 'both' } }
look('sync')
check(body.bag[120] == nil and body.bag[310] == 1 and body.bag[210] == 1 and body.bag[130] == 1,
    'other sets: what left goes back, a piece that is also in the outfit is issued once')
modeSet = 'tp'
look('sync')
check(wears(130, 230, 310), 'its mode\'s set is laid over the outfit: the kit puts the hat on')
body.worn[5], acting = 210, true -- (a rule's set is on: gearswap.lua changed its body piece)
check(look('apply') == false and body.worn[5] == 210, 'a rule\'s set is on for an action: the kit changes nothing')
acting = false
look('apply')
check(wears(130, 230, 310), 'afterwards a look puts outfit and mode set right again')
used, modeSet = { modes = {}, rules = {} }, nil
look('sync')
check(body.bag[310] == nil and body.bag[210] == nil, 'no sets any more: their pieces go back')
xi.v2.gearswap = nil
package.loaded['modules/custom/lua/squad_gearsets'] = nil
print('== bots.lua: when its level changes')
local bots = read('modules/custom/lua/bots.lua')
local from = assert(bots:find('    local gearLvl = bot:getMainLvl()', 1, true))
-- (alliances, round 7) its Reraise note follows the gear step: the piece ends there when it is in the file
local to = bots:find('    -- (round 7) whether it had Reraise', from, true) or
    assert(bots:find('    if bot:isDead() and not (st.hunt and hunt) then', from, true))
local step = assert(loadstring('local bot, st = ...\n' .. bots:sub(from, to - 1)))
local calls, answer = 0, true
K.now = function() calls = calls + 1 return answer end
local st = {}
body:play(30)
step(body, st)
check(calls == 0, 'its first think: the look at its log in dresses it')
body:play(20)
step(body, st) step(body, st)
check(calls == 1, 'a change: once')
answer = false
body:play(30)
step(body, st) step(body, st)
check(calls == 2, 'it has to wait')
clock, answer = clock + 3, true
step(body, st)
clock = clock + 3
step(body, st)
check(calls == 3, 'asked again after 3 s, until it is done')

print(string.format('test_v2_auto_gear: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
