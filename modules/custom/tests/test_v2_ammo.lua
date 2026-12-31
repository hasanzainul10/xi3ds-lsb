-----------------------------------
-- Squadmates V2 (2026-12-12, the owner): the ammunition of a squad mate's body (custom/v2/ammo.lua): nothing used up with the
-- "Supplies" perk at world levels 1-2, "Ranged attack with <ammunition>" rules and "/p Mira sleep bolt". Runs the real
-- ammo.lua, items.lua, squad_recruit_kit.lua, bots_live_fixes.lua, the rule check and the generated ammunition table.
-- Stand-ins only: no map server, no database; the C++ side (no spending, the engine's request) is not run here.
--   luajit test_v2_ammo.lua <server root>
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_v2_ammo.lua <server root>')
package.path = ROOT .. '/?.lua;' .. package.path

local passed, failed = 0, 0
local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        print(string.format('FAIL: %s', label))
    end
end

local clock = 100000
os.time = function() return clock end

-- ---------------------------------------------------------------- the stand-in world
local W = { level3 = false, supplies = true, allGear = false }
local CROSSBOW, GUN, BOLT, ACID, SLEEP, ARROW, BULLET, SHURIKEN, SWORD = 17217, nil, 17336, 18148, 18149, 17320, nil, 17301, 16535
local T = dofile(ROOT .. '/modules/custom/lua/bots_ammo.lua')
check(T.ammo[BOLT] and T.ammo[ACID] and T.ammo[SLEEP] and T.ammo[ARROW], 'the table knows the bolts and the arrow')
for id, r in pairs(T.ranged) do
    if r[1] == 26 and r[2] == 1 then GUN = GUN or id end
end
for id, a in pairs(T.ammo) do
    if a[1] == 26 and a[2] == 1 then BULLET = BULLET or id end
end
check(T.ranged[CROSSBOW] and T.ranged[CROSSBOW][1] == 26 and T.ranged[CROSSBOW][2] == 0, 'the crossbow of the test is one')

xi = {
    itemState = { EQUIPPED = 5 }, job = { WAR = 1, RNG = 11, NIN = 13, COR = 17 }, settings = { main = {} },
    msg = { channel = { SYSTEM_3 = 6 } }, objType = { PC = 1, MOB = 2 }, slot = { RANGED = 2, AMMO = 3 },
    itemType = { USABLE = 2, ARMOR = 8, WEAPON = 0x10 },
    inv = { INVENTORY = 0, MOG_SAFE = 1, WARDROBE = 8, WARDROBE_2 = 10 },
    item = { CROSSBOW_BOLT = BOLT, ACID_BOLT = ACID, SLEEP_BOLT = SLEEP, IRON_ARROW = ARROW, SHURIKEN = SHURIKEN, BRONZE_SWORD = SWORD, SHIHEI = 1179 },
    bots = {},
}
local NAMES = { [BOLT] = 'crossbow_bolt', [ACID] = 'acid_bolt', [SLEEP] = 'sleep_bolt', [ARROW] = 'iron_arrow', [SHURIKEN] = 'shuriken', [SWORD] = 'bronze_sword' }
local SKILL = { [SHURIKEN] = 27, [SWORD] = 3 }
GetReadOnlyItem = function(id)
    return {
        getName = function() return NAMES[id] or ('item_' .. id) end,
        getFlag = function() return 0 end,
        isType = function(_, t) return t == xi.itemType.WEAPON end,
        getSkillType = function() return SKILL[id] or (T.ammo[id] and T.ammo[id][1]) or (T.ranged[id] and T.ranged[id][1]) or 0 end,
    }
end
GetSquadItemInfo = function(id) return { valid = true, slot = id == SHURIKEN and 8 or 1, skill = SKILL[id], subskill = 0, level = 1 } end
Module = { new = function() return {} end }
package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/squad_bags'] = function() return { worldOn = function() return W.level3 end } end
package.preload['modules/custom/v2/member'] = function() return true end
package.preload['modules/custom/lua/squad_food'] = function() return { enabled = false } end
local L = { FEATURES = {}, mode = function() return 'on' end, log = function() end, extend = function() end, SUPPLY_DEFAULT = 'free' }
package.preload['modules/custom/lua/bots_live'] = function() return L end
for _, name in ipairs({ 'bots_inventory', 'bots_craft', 'bots_gear', 'bots_party' }) do
    package.preload['modules/custom/lua/' .. name] = function() return {} end
end

local BODY, OWNER, BOT, MATE = 21000001, 4, 21000009, 7
local OUTFIT = { [11] = { [2] = CROSSBOW, [3] = BOLT } }

local function character(id, name)
    local c = { vars = {}, locals = {}, bag = {}, worn = {}, timers = {}, said = {}, size = 30, action = 1, alive = true, objType = 1 }
    function c:getID() return id end
    function c:getName() return name end
    function c:getObjType() return self.objType end
    function c:getZoneID() return 1 end
    function c:isAlive() return self.alive end
    function c:getMainJob() return 11 end
    function c:getMainLvl() return 75 end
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
    function c:isEngaged() return self.engaged == true end
    function c:getItemCount(item) return self.bag[item] or 0 end
    function c:kinds()
        local n = 0
        for _, q in pairs(self.bag) do n = n + (q > 0 and 1 or 0) end
        return n
    end
    function c:getFreeSlotsCount() return self.size - self:kinds() end
    function c:addItem(item, n)
        self.bag[item] = (self.bag[item] or 0) + n
        return true
    end
    function c:delItem(item, n)
        if (self.bag[item] or 0) < n then return false end
        self.bag[item] = self.bag[item] - n
        return true
    end
    local function handle(item, q)
        return { getID = function() return item end, getQuantity = function() return q end, getLocationID = function() return 0 end, state = function() return 0 end }
    end
    function c:findItems(item) return (self.bag[item] or 0) > 0 and { handle(item, self.bag[item]) } or {} end
    function c:getItems(container)
        local out = {}
        for item, q in pairs(container == 0 and self.bag or {}) do
            if q > 0 then out[#out + 1] = handle(item, q) end
        end
        return out
    end
    function c:getEquipID(slot) return self.worn[slot] or 0 end
    function c:canEquipItem(item) return not (self.cannot or {})[item] end
    function c:equipItem(item, _, slot) if not self.blocked then self.worn[slot] = item; self.changes = (self.changes or 0) + 1 end end
    function c:unequipItem(slot) self.worn[slot] = nil end
    function c:getCurrentAction() return self.action end
    function c:timer(_, fn) self.timers[#self.timers + 1] = fn end
    function c:tick()
        local t = self.timers
        self.timers = {}
        for _, fn in ipairs(t) do fn(self) end
    end
    function c:removeListener(n) if self.listener == n then self.listener = nil end end
    function c:addListener(event, n, fn) self.listener, self.event, self.heard = n, event, fn end
    function c:printToPlayer(t) self.said[#self.said + 1] = t end
    function c:getCursorTarget() return self.target end
    function c:getTarget() return self.target end
    function c:getTargID() return 1 end
    function c:getPartyWithTrusts() return self.party or {} end
    return c
end

local owner, body, bot = character(OWNER, 'Wild'), character(BODY, 'Mira'), character(BOT, 'Stray')
owner.party = { owner, body, bot }
local mob = character(999, 'Crab')
mob.objType = 2
GetPlayerByID = function(id) return (id == OWNER and owner) or (id == BODY and body) or (id == BOT and bot) or nil end
BotIsBot = function(id) return id >= 21000000 end
local shots, spoken = {}, {}
BotShoot = function(id, target) shots[#shots + 1] = { id, target, GetPlayerByID(id):getEquipID(3) }; return true end
BotChat = function(id, _, text) spoken[#spoken + 1] = text end
local given = { [SLEEP] = true, [BOLT] = true, [SWORD] = true }
local reads = 0
GetSquadUnlocks = function() reads = reads + 1; return given end
squadGearNeedsUnlock = function() return true end
squadAllGearAllows = function(_, id) return W.allGear and id ~= ACID end

xi.v2 = { member = {
    perk = function(e, name) return name ~= 'supplies' and true or (W.supplies and e:getID() == BODY) end,
    control = function() return 'owner' end,
    cardOf = function(e)
        if (type(e) == 'number' and e or e:getID()) == BODY then return MATE, OWNER end
    end,
} }

assert(loadfile(ROOT .. '/modules/custom/v2/items.lua'))()
local AM, IT = xi.v2.ammo, xi.v2.items
check(type(AM) == 'table', 'items.lua loads ammo.lua')
assert(loadfile(ROOT .. '/modules/custom/lua/bots_live_fixes.lua'))()
assert(loadfile(ROOT .. '/modules/custom/lua/squad_recruit_kit.lua'))()
local K = xi.recruits.kit
xi.recruits.mateOf = function(id) return id == BODY and MATE or nil end
xi.recruits.ownerOf = function(id) return id == BODY and OWNER or nil end
xi.recruits.tell = function() end
local mate = { id = MATE, mjob = 11, mlvl = 75, equip = OUTFIT }

-- ---------------------------------------------------------------- nothing used up
print('== the mark: the perk, world levels 1-2, a map server that has it')
check(K.freeSupplies(body) == false, 'an older map server: as before')
SquadAmmoEngine = function() return 1 end
check(K.freeSupplies(body) == true and K.freeSupplies(bot) == false, 'a squad mate\'s body: free; another bot: not')
W.supplies = false
check(K.freeSupplies(body) == false, 'the perk off: used up')
W.supplies, W.level3 = true, true
check(K.freeSupplies(body) == false, 'world level 3: used up')
W.level3 = false

print('== a look: its outfit\'s ammunition, one stack, the mark set')
K.pass(body, owner, { name = 'Mira', mate = MATE }, mate, 'apply')
check(body:getLocalVar('SQUAD_FREE_SUPPLIES') == 1 and L.neverSpends(body), 'the mark is set')
check(body.worn[3] == BOLT and body.bag[BOLT] == 99, 'a stack of its outfit\'s bolts, worn')

print('== a refused change from another bolt stack')
do
    local e = { name = 'Mira', mate = MATE }
    local function applyBlocked()
        body.worn[3], body.blocked = ACID, true
        K.dress(body, owner, e, mate, 'apply')
        body.blocked = false
    end
    body.bag[ACID] = 11
    applyBlocked()
    check(body.worn[3] == ACID, 'the first equip was refused')
    K.dress(body, owner, e, mate, 'sync')
    check(body.worn[3] == BOLT, 'a refused outfit bolt change recovers on its next quiet look')
    check(body.bag[BOLT] == 99 and body.bag[ACID] == 11, 'neither stack changes count')
    body.worn[3] = ACID
    K.dress(body, owner, e, mate, 'sync')
    check(body.worn[3] == ACID, 'a later manual choice is left alone')
    applyBlocked()
    body:setLocalVar('SQUAD_AMMO_ON', ACID)
    K.dress(body, owner, e, mate, 'sync')
    check(body.worn[3] == ACID, 'an active pull or shot keeps its stack')
    body:setLocalVar('SQUAD_AMMO_ON', 0)
    K.dress(body, owner, e, mate, 'sync')
    check(body.worn[3] == ACID, 'the pull also cancels a pending retry')
    applyBlocked()
    body.blocked = true
    K.dress(body, owner, e, mate, 'sync')
    body.blocked = false
    K.dress(body, owner, e, mate, 'sync')
    check(body.worn[3] == ACID, 'a second refusal does not lead to repeated tries')
    applyBlocked()
    body.worn[2] = GUN
    K.dress(body, owner, e, mate, 'sync')
    check(body.worn[2] == GUN and body.worn[3] == ACID, 'a changed weapon cancels the retry')
    body.worn[2] = CROSSBOW
    applyBlocked()
    body.cannot = { [BOLT] = true }
    K.dress(body, owner, e, mate, 'sync')
    check(body.worn[3] == ACID, 'cannot bypass canEquipItem')
    body.cannot = nil
    applyBlocked()
    body.worn[3] = SLEEP
    K.dress(body, owner, e, mate, 'sync')
    check(body.worn[3] == SLEEP, 'a changed stack cancels the retry')
    body.worn[3], body.bag[ACID] = BOLT, nil
end

print('== the bots\' own top-up adds nothing')
BotList = function() return { [BODY] = { online = true } } end
L.realLeader = function() return owner end
local bagBefore = body:kinds()
L.fieldTopUp()
check(body:kinds() == bagBefore and not body.bag[1179], 'no second kind of bolts, no tools')
body.worn[3] = nil
clock = clock + 200
L.fieldTopUp()
check(body.worn[3] == BOLT and body:kinds() == bagBefore, 'an empty ammunition slot is filled from what it carries')
check(L.keepsSupply(body, 1179) == false, 'Shihei left from before need not be kept')

-- ---------------------------------------------------------------- the engine's request
print('== a rule asks for Sleep Bolts')
AM.listen(body)
check(body.event == 'SQUAD_AMMO_REQUEST', 'a body listens')
local you = character(50, 'Me')
AM.listen(you)
check(you.event == nil, 'you do not')
local function ask(id) body.heard(body, id); return body:getLocalVar('SQUAD_AMMO_READY') == 1 end
body.engaged = true
check(ask(SLEEP) and body.worn[3] == SLEEP and body.bag[SLEEP] == 99, 'issued and worn')
check(body:getCharVar('[RG]' .. SLEEP) == 2, 'marked as issued ammunition')
check(#body.timers == 1, 'one watch')
local changes = body.changes
check(ask(SLEEP) and body.changes == changes and #body.timers == 1, 'asked again: nothing changes hands')
body.action = 12
clock = clock + 60
body:tick()
check(body.worn[3] == SLEEP, 'never changed while a shot is aimed')
check(ask(ACID) == false and body.worn[3] == SLEEP, 'nor for another kind')
body.action = 1
body:tick()
check(body.worn[3] == BOLT and body:getLocalVar(AM.ON) == 0 and #body.timers == 0, 'the usual bolts back on, the watch ends')

print('== a plain ranged attack or a weapon skill: the usual ones at once')
ask(SLEEP)
body.heard(body, 0)
check(body.worn[3] == BOLT and body:getLocalVar('SQUAD_AMMO_ON') == 0, 'back on before its time')

print('== refused, and not asked again every tick')
clock = clock + 10
check(ask(ACID) == false and not body.bag[ACID], 'Acid Bolts, not given to your squad: no')
given[ACID] = true
clock = clock + 2
check(ask(ACID) == false, 'asked again at once: still no (AM.NOT_AGAIN)')
clock = clock + 10
check(ask(ACID) == true and body.worn[3] == ACID, 'given since: yes')
check(ask(SLEEP) and body.worn[3] == SLEEP, 'from one kind to another')
body.heard(body, 0)
check(body.worn[3] == BOLT, 'and back to its usual one, not the first kind')
check(ask(ARROW) == false and body.worn[2] == CROSSBOW, 'an arrow in a crossbow: no (the weapon would come off)')
check(not AM.fits(body, SHURIKEN) and not AM.fits(body, BULLET), 'nor a shuriken or a bullet')
body.worn[2] = nil
check(AM.fits(body, SHURIKEN), 'a shuriken with no ranged weapon: yes')
body.worn[2] = CROSSBOW
body.cannot = { [SLEEP] = true }
check(not AM.fits(body, SLEEP), 'one its job or level cannot wear: no')
body.cannot = nil

print('== out of combat what a rule got goes back')
body.engaged = false
K.pass(body, owner, { name = 'Mira', mate = MATE }, mate, 'sync')
check((body.bag[SLEEP] or 0) == 0 and (body.bag[ACID] or 0) == 0 and body.bag[BOLT] == 99 and body.worn[3] == BOLT, 'only its outfit\'s bolts are left')

print('== the bag full')
clock = clock + 10
body.size = body:kinds()
check(ask(SLEEP) == false and body.worn[3] == BOLT, 'no room: not now, its own bolts stay on')
body.size = 30

print('== a job change dressed it meanwhile')
clock = clock + 10
ask(SLEEP)
body.worn[3] = ARROW
clock = clock + 10
body:tick()
check(body.worn[3] == ARROW and body:getLocalVar(AM.ON) == 0, 'left alone')
body.worn[3] = BOLT

print('== world level 3 and bots: only what is carried')
W.level3, body.bag[SLEEP] = true, 0
clock = clock + 10
check(ask(SLEEP) == false, 'level 3, none in its bag: no')
body.bag[SLEEP] = 5
clock = clock + 10
check(ask(SLEEP) == true and body.bag[SLEEP] == 5, 'level 3, five in its bag: those')
body.heard(body, 0)
W.level3, body.bag[SLEEP] = false, 0
bot.worn[2], bot.bag[SLEEP] = CROSSBOW, 3
check(AM.putOn(bot, SLEEP) == true and select(2, AM.putOn(bot, ACID)) == 'none', 'another bot: what it carries, nothing issued')
bot.worn[3], bot.locals, bot.timers = nil, {}, {}

print('== "Squad gets all gear"')
W.allGear = true
check(AM.allowed(owner, ARROW), 'era ammunition needs no giving')
W.allGear = false

-- ---------------------------------------------------------------- /p
print('== /p Mira sleep bolt')
local function say(text)
    spoken = {}
    local took = IT.partyRequest(owner, text)
    body:tick()
    return took, spoken[1] or ''
end
clock = clock + 10
owner.target = mob
check(say('mira sleep bolt') == true and #shots == 1 and shots[1][2] == mob and shots[1][3] == SLEEP, 'one shot with a Sleep Bolt at your target')
clock = clock + 10
body:tick()
check(body.worn[3] == BOLT, 'and its usual bolts back')
local _, t = say('mira bolt')
check(t:find('which one'), '"bolt": which one?')
_, t = say('mira iron arrow')
check(t:find('does not fit') and #shots == 1, 'an arrow: it does not fit')
given[ACID] = nil
clock = clock + 11
_, t = say('mira acid bolt')
check(t:find('squad collection'), 'not given: says so')
owner.target = nil
_, t = say('mira sleep bolt')
check(t:find('no enemy'), 'no enemy: says so')
check(say('mira hello there') == false and say('mira attack') == false, 'other talk goes on')

-- (2026-12-12, DEV) bots.lua answered "don't have sleep": it read the line as the spell Sleep. Its own party chat handler, with
-- stand-ins for the spell and ability requests
print('== party chat: an item named with two words or more goes before a spell')
do
    local file = assert(io.open(ROOT .. '/modules/custom/lua/bots.lua', 'rb'))
    local source = file:read('*a'):gsub('\r\n', '\n')
    file:close()
    local from = assert(source:find('xi.bots.partyOrder = function(player, text)', 1, true))
    local to = select(2, source:find('\nend\n', from, true))
    local bots, spells = xi.bots, 0
    xi.bots = {}
    assert(loadstring('local spellRequest, abilityRequest, talk, state, bodyRequest, chainRequest = ...\n' .. source:sub(from, to)))(function()
        spells = spells + 1
        return true
    end, function() return true end, nil, {}, function() return false end, function() return false end)
    xi.v2.words = { expand = function(text) return text end, read = function(_, text) -- (what it reads: test_v2_requests.lua)
        return (text:find('sleep') or text:find('bolt')) and { kind = 'spell' } or nil
    end }
    local order = xi.bots.partyOrder
    xi.bots = bots
    owner.target = mob
    clock = clock + 10
    local before = #shots
    order(owner, 'Mira sleep bolt')
    body:tick()
    check(#shots == before + 1 and spells == 0, '"sleep bolt": the ammunition, no spell')
    order(owner, 'Mira sleep')
    check(#shots == before + 1 and spells == 1, '"sleep": the spell')
    order(owner, 'Mira bolt')
    check(spells == 2, 'one word: a spell of that name goes first')
    owner.target = nil
end

-- ---------------------------------------------------------------- rules and the editor
print('== the rule { shot, NAME }')
local ENEMY = { TARGET = true, ENEMY_ADD = true }
check(AM.ruleProblem('SLEEP_BOLT', 'TARGET', ENEMY) == nil, 'Enemy: fine')
check(AM.ruleProblem('SLEEP_BOLT', 'SELF', ENEMY) ~= nil, 'Self: no')
check(AM.ruleProblem('BRONZE_SWORD', 'TARGET', ENEMY) ~= nil and AM.ruleProblem('NO_SUCH', 'TARGET', ENEMY) ~= nil, 'no ammunition: no')
dofile(ROOT .. '/scripts/globals/gambits.lua')
local R = dofile(ROOT .. '/modules/custom/lua/squad_rulesets.lua')
check(type(R.PACT_ENEMY_TARGETS) == 'table', 'the rule check is there')
local eng = SquadAmmoEngine
SquadAmmoEngine = nil
check(AM.ruleProblem('SLEEP_BOLT', 'TARGET', ENEMY):find('updated map server') ~= nil, 'an older map server: says so')
SquadAmmoEngine = eng

clock = clock + 11
body.bag[BOLT] = 99
local list = AM.editorList(owner, body)
check(#list == 2 and list[1] == BOLT and list[2] == SLEEP, 'a member that is out: what your squad has and it can shoot')
given[ARROW] = true
clock = clock + 11
check(#AM.editorList(owner, body) == 2 and #AM.editorList(owner, nil) == 3, 'away: everything your squad has')
reads = 0
for _ = 1, 50 do AM.allowed(owner, ACID) end
check(reads == 0, 'the collection is not read again at every ask')

-- ---------------------------------------------------------------- waiting its turn (custom/v2/requests.lua Q.whenFree)
print('== /p Mira sleep bolt while it casts')
do
    assert(loadfile(ROOT .. '/modules/custom/v2/requests.lua'))()
    GetMobByID = function() return mob end
    owner.target, body.action, body.bag[SLEEP], clock = mob, 30, 10, clock + 20
    local plain, n = BotShoot, #shots
    BotShoot = function(id, target) plain(id, target) body.action = 12 return true end
    say('mira sleep bolt')
    for _ = 1, 5 do clock = clock + 1 body:tick() end
    check(#shots == n and body.worn[3] ~= SLEEP, 'not yet, and its ammunition is not changed')
    body.action = 1
    for _ = 1, 3 do clock = clock + 1 body:tick() end
    check(#shots == n + 1 and shots[n + 1][3] == SLEEP, 'one Sleep Bolt right after the cast')
    body.action = 30
    clock = clock + 20
    say('mira sleep bolt')
    mob.alive, body.action = false, 1
    for _ = 1, 3 do clock = clock + 1 body:tick() end
    check(#shots == n + 1 and body:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0, 'the enemy died while it waited: no shot, and it lets go')
    mob.alive, BotShoot = true, plain
end

-- ---------------------------------------------------------------- the stack is used up, or you take it off (K.reload, K.dress)
print('== the next stack goes on; ammunition you took off stays off')
do
    W.level3 = true
    xi.recruits.bagOf = function() return BODY end -- (its own bags hold its owner's things)
    body.locals, body.timers, body.engaged, body.vars = {}, {}, false, {}
    body.worn, body.bag = { [2] = CROSSBOW }, { [CROSSBOW] = 1, [BOLT] = 99 }
    local e = { name = 'Mira', mate = MATE }
    local function look(equip, why) K.dress(body, owner, e, { id = MATE, mjob = 11, mlvl = 75, equip = { [11] = equip } }, why) end
    look({ [2] = CROSSBOW, [3] = BOLT }, 'apply')
    check(body.worn[3] == BOLT and K.reload(body) == false, 'worn: nothing to reload')
    body.worn[3], body.engaged = nil, true
    check(K.reload(body) == true and body.worn[3] == BOLT, 'used up in a fight: the next stack it carries goes on')
    body.worn[3], body.bag[BOLT] = nil, 0
    check(K.reload(body) == false, 'none left: nothing')
    body.engaged, body.worn[3], body.bag[BOLT] = false, BOLT, 99
    K.reload(body)
    look({ [2] = CROSSBOW }, 'sync')
    check(body.worn[3] == nil and body.worn[2] == CROSSBOW, 'you take the ammunition off: it comes off, the crossbow stays')
    for _ = 1, 3 do K.reload(body) look({ [2] = CROSSBOW }, 'apply') end
    check(body.worn[3] == nil and body.bag[BOLT] == 99, 'and stays off, also after a call; it keeps the stack')
    look({ [2] = CROSSBOW, [3] = BOLT }, 'sync')
    check(body.worn[3] == BOLT, 'chosen again: on again')
    K.reload(body)
    body.worn[3] = SLEEP
    body.locals = { SQUAD_AMMO_ON = SLEEP, SQUAD_AMMO_BASE = BOLT, SQUAD_AMMO_UNTIL = 0 }
    look({ [2] = CROSSBOW }, 'sync')
    AM.restore(body, true)
    K.reload(body)
    check(body.worn[3] == nil, 'taken off while a rule\'s ammunition is on: neither stays')
    look({ [2] = CROSSBOW }, 'sync')
    body.worn[3] = BOLT
    look({ [2] = CROSSBOW }, 'apply')
    check(body.worn[3] == BOLT, 'ammunition its outfit never had (a puller\'s own) is left alone')
    W.level3 = false
end
print('== released')
K.leave(BODY, body, owner, { mate = MATE })
check(body:getLocalVar('SQUAD_FREE_SUPPLIES') == 0, 'the mark is gone')

print(string.format('test_v2_ammo: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
