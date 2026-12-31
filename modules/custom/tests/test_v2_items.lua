-----------------------------------
-- Squadmates V2 (2026-12-12, the owner): every kind of usable item can be unlocked for the whole squad by trading one, the
-- one traded is used up, Ex items too (custom/v2/items.lua). Runs the real module against the real item scripts
-- (scripts/items/*.lua, for the warp / teleport and food checks), and the real squad_item_rule.lua names. Stand-ins only:
-- no server, no database.
--   luajit test_v2_items.lua <server root>     (run from the server root: the item scripts are read from scripts/items)
-----------------------------------
local ROOT = assert(arg and arg[1], 'usage: test_v2_items.lua <server root>')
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

-- ---------------------------------------------------------------- the stand-in world
local CAN_USE, SCROLL, EX, RARE, BOX = 0x200, 0x80, 0x4000, 0x8000, 0x4
local USABLE, ARMOR, WEAPON = 2, 8, 0x10
xi = {
    itemFlag = { CAN_USE = CAN_USE, SCROLL = SCROLL, EXCLUSIVE = EX, RARE = RARE },
    itemType = { USABLE = USABLE, ARMOR = ARMOR, WEAPON = WEAPON },
    targetType = { SELF = 1, PLAYER_PARTY = 2, ENEMY = 4 },
    msg = { channel = { SYSTEM_3 = 6 } },
    inv = { INVENTORY = 0 },
    item = { FLASK_OF_ECHO_DROPS = 4151, BOTTLE_OF_PSYCHOANIMA = 5261, DAEDALUS_WING = 4202, SCROLL_OF_INSTANT_WARP = 4181,
        PIECE_OF_BUBBLE_CHOCOLATE = 4495, BRONZE_SWORD = 16535, SCROLL_OF_CURE = 4609 },
}

-- id -> { name, flags, type, targets }
local ITEMS = {
    [4151]  = { 'flask_of_echo_drops', CAN_USE, USABLE, 1 },
    [5261]  = { 'bottle_of_psychoanima', CAN_USE + RARE + BOX, USABLE, 4 },
    [4202]  = { 'daedalus_wing', CAN_USE + RARE + EX, USABLE, 1 + 2 },
    [4181]  = { 'scroll_of_instant_warp', CAN_USE, USABLE, 1 },
    [4495]  = { 'piece_of_bubble_chocolate', CAN_USE, USABLE, 1 },
    [16535] = { 'bronze_sword', 0, WEAPON, 0 },
    [4609]  = { 'scroll_of_cure', CAN_USE + SCROLL, USABLE, 1 },
    [4611]  = { 'scroll_of_cure_iii', CAN_USE + SCROLL, USABLE, 1 },
    [4612]  = { 'scroll_of_cure_iv', CAN_USE + SCROLL, USABLE, 1 },
    [4112]  = { 'potion', CAN_USE, USABLE, 1 },
    [5264]  = { 'bottle_of_yellow_liquid', CAN_USE + RARE, USABLE, 4 },  -- (2026-12-15) food effect, used on a Mammet
    [4541]  = { 'bottle_of_goblin_drink', CAN_USE, USABLE, 1 },           -- a food without addMod (MP while resting)
    [4153]  = { 'bottle_of_antacid', CAN_USE, USABLE, 1 },               -- takes food off
}

GetReadOnlyItem = function(id)
    local e = ITEMS[id]
    if not e then
        return nil
    end

    return {
        getName = function() return e[1] end,
        getFlag = function() return e[2] end,
        isType = function(_, t) return t == e[3] or (t == USABLE and e[3] == USABLE) end,
    }
end

BotItemUseInfo = function(id)
    local e = ITEMS[id]
    return e and { targets = e[4], charges = 0, useDelay = 0, reuseDelay = 0 } or nil
end

local function character(id, name)
    local c = { vars = {}, bag = {}, said = {}, name = name }
    function c:getID() return id end
    function c:getName() return self.name end
    function c:getCharVar(k) return self.vars[k] or 0 end
    function c:setCharVar(k, v) self.vars[k] = (v ~= 0) and v or nil end
    function c:getCharVarsWithPrefix(prefix)
        local out = {}
        for k, v in pairs(self.vars) do
            if k:sub(1, #prefix) == prefix then
                out[k] = v
            end
        end

        return out
    end

    function c:printToPlayer(text) self.said[#self.said + 1] = text end
    function c:findItems(item)
        return (self.bag[item] or 0) > 0 and { { getLocationID = function() return 0 end } } or {}
    end

    function c:delItem(item, n)
        if (self.bag[item] or 0) < n then
            return false
        end

        self.bag[item] = self.bag[item] - n
        return true
    end

    return c
end

local OWNER, FRIEND, BODY, OTHER_BOT = 4, 5, 21000001, 21000009
local owner, friend = character(OWNER, 'Wild'), character(FRIEND, 'Pal')
local body = character(BODY, 'Mira')
GetPlayerByID = function(id)
    return (id == OWNER and owner) or (id == FRIEND and friend) or (id == BODY and body) or nil
end

local gifts = {}
xi.bots = { onGift = function(bot, info) gifts[#gifts + 1] = { bot = bot, info = info } end }
xi.v2 = { member = { cardOf = function(e)
    local id = type(e) == 'number' and e or e:getID()
    if id == BODY then
        return 7, OWNER
    end
end } }

local requests = 0
xi.bots.onTradeRequest = function()
    requests = requests + 1
end
assert(loadfile(string.format('%s/modules/custom/v2/items.lua', ROOT)))()
local IT = xi.v2.items

-- ---------------------------------------------------------------- what can be unlocked
print('== what can be unlocked')
check(IT.why(4151) == nil, 'Echo Drops: yes')
check(IT.why(5261) == nil, 'Psychoanima (Rare, on an enemy): yes')
check(IT.why(4202) == nil, 'Daedalus Wing (Ex, gives TP): yes (it is no warp)')
check(IT.why(4112) == nil, 'Potion: yes')
check(IT.why(4181) == 'movesaway', 'Scroll of Instant Warp: no (it moves the user away)')
check(IT.why(4495) == 'food', 'a food: no (the food menu)')
check(IT.why(5264) ~= 'food', 'Bottle of Yellow Liquid (food effect, used on an enemy): no food (Discord Jaymz)')
check(IT.why(4541) == 'food', 'Goblin Drink (no stats, MP while resting): a food')
check(IT.why(4153) ~= 'food', 'Antacid (takes food off): no food')
check(IT.why(16535) == 'gear', 'a sword: no (gear)')
check(IT.why(4609) == 'scroll', 'a spell scroll: no (learned)')
check(IT.why(99999) == 'unknown', 'no such item: no')
check(IT.isRare(5261) and not IT.isRare(4151), 'Rare told apart')
check(IT.isEx(4202) and not IT.isEx(4151), 'Ex told apart')

print('== targets (the game\'s data)')
check(IT.targets(4151, 'self') and not IT.targets(4151, 'enemy'), 'Echo Drops: itself, not an enemy')
check(IT.targets(5261, 'enemy') and not IT.targets(5261, 'self'), 'Psychoanima: an enemy, not itself')
check(IT.targets(4202, 'party') and IT.targets(4202, 'self'), 'Daedalus Wing: itself or a party member')

print('== rule names (xi.item)')
check(IT.idOf('BOTTLE_OF_PSYCHOANIMA') == 5261 and IT.ruleName(5261) == 'BOTTLE_OF_PSYCHOANIMA', 'name and id, both ways')
check(IT.idOf('NO_SUCH_THING') == nil, 'an unknown name: nil')
-- (2026-12-15, Discord Jaymz) an item xi.item leaves out gets a name made from its own
check(IT.ruleName(5264) == 'BOTTLE_OF_YELLOW_LIQUID', 'Yellow Liquid (not in xi.item): a made name: ' .. tostring(IT.ruleName(5264)))
check(IT.idOf('BOTTLE_OF_YELLOW_LIQUID') == 5264, '... and back to its id')
check(IT.ruleName(5261) == 'BOTTLE_OF_PSYCHOANIMA' and IT.ruleName(99999) == nil, 'an xi.item name stays; no item, no name')
ITEMS[5999] = { "copy_of_rem's_tale,_chapter_9", CAN_USE, USABLE, 1 }
check(IT.ruleName(5999) == 'COPY_OF_REMS_TALE_CHAPTER_9', 'shaped as xi.item keys (apostrophe dropped, comma and spaces to _)')
ITEMS[5998] = { 'mistmelt_two', CAN_USE, USABLE, 1 }
GetItemIDByName = function(name) return name == 'mistmelt_two' and 5998 or 0 end
check(IT.idOf('MISTMELT_TWO') == 5998, 'a made name asked first (a rule saved before a restart): found by the item\'s name')
check(IT.idOf('NO_SUCH_THING_EITHER') == nil, 'an unknown made-looking name: nil')
GetItemIDByName, ITEMS[5998], ITEMS[5999] = nil, nil, nil

-- ---------------------------------------------------------------- unlock by trade to a Classic squad mate
print('== a trade to a Classic squad mate: the first one unlocks for the whole squad and is used up')
local taken = 0
local function take() taken = taken + 1; return true end
check(IT.offer(owner, owner, 5261, take) == 'unlocked' and taken == 1, 'unlocked, one taken')
check(IT.unlocked(owner, 5261), 'on the owner (the whole squad)')
check(IT.offer(owner, owner, 5261, take) == 'already' and taken == 1, 'again: already, nothing taken')
check(IT.offer(owner, owner, 16535, take) == nil and taken == 1, 'gear: not this (the trade goes on)')
check(IT.offer(owner, owner, 4181, take) == nil and not IT.unlocked(owner, 4181), 'a warp item: never unlocked')
check(IT.offer(owner, owner, 4151, function() return false end) == nil and not IT.unlocked(owner, 4151),
    'the item could not be taken: nothing unlocked')
check(IT.offer(friend, owner, 4151, take) == 'unlocked' and #owner.said >= 1, 'a friend unlocks it for your squad: you are told')

print('== the list')
local list = IT.list(owner)
check(#list == 2 and list[1] == 4151 and list[2] == 5261, 'sorted ids: Echo Drops, Psychoanima')
IT.forget(owner, 4151)
check(not IT.unlocked(owner, 4151) and #IT.list(owner) == 1, 'forgotten')

-- ---------------------------------------------------------------- the move: earlier Classic trades count as traded
print('== medicine and juice traded before unlocks existed count as unlocked')
local veteran = character(6, 'Old')
veteran.vars['[SqM]7:4151'], veteran.vars['[SqM]3:4112'], veteran.vars['[SqJ]7:4202'] = 3, 0, 1
veteran.vars['[SqM]7:4181'] = 2 -- (a warp item in a count: never unlocked)
check(IT.unlocked(veteran, 4151), 'Echo Drops with a count of 3: unlocked')
check(not IT.unlocked(veteran, 4112), 'Potion with a count of 0: not unlocked')
check(IT.unlocked(veteran, 4202) and not IT.unlocked(veteran, 4181), 'any count above 0 of an unlockable item; a warp item never')
check(veteran.vars['[SqM]7:4151'] == 3, 'nothing taken from the counts')
local taken2 = 0
check(IT.offer(veteran, veteran, 4151, function() taken2 = taken2 + 1; return true end) == 'already' and taken2 == 0,
    'trading Echo Drops now: already unlocked, nothing used up')
veteran.vars['[SqM]3:4112'] = 4
check(not IT.unlocked(veteran, 4112), 'the move is made once per server start (a later count is a Classic count, no unlock)')

-- ---------------------------------------------------------------- Ex items to a squad mate's body
print('== an Ex item may be traded to a squad mate\'s body (the map server asks SquadItemMayTradeEx)')
check(SquadItemMayTradeEx(OWNER, BODY, 4202) == true, 'Daedalus Wing to your squad mate\'s body: yes')
check(SquadItemMayTradeEx(OWNER, OTHER_BOT, 4202) == false, 'to another bot: no')
check(SquadItemMayTradeEx(OWNER, BODY, 4181) == false, 'an item that cannot be unlocked: no')
owner:setCharVar('SQUAD_ITEMU_4202', 1)
check(SquadItemMayTradeEx(OWNER, BODY, 4202) == false, 'already unlocked: no (an Ex item is never handed over for nothing)')
owner:setCharVar('SQUAD_ITEMU_4202', 0)

-- ---------------------------------------------------------------- a gift to the body
print('== a gift to a squad mate\'s body: the first unlocks and is used up, the rest stay its own')
body.bag[4202], body.bag[4112], body.bag[16535] = 1, 3, 1
xi.bots.onGift(body, { from = OWNER, items = { { id = 4202, qty = 1 }, { id = 4112, qty = 3 }, { id = 16535, qty = 1 } } })
check(IT.unlocked(owner, 4202) and body.bag[4202] == 0, 'Daedalus Wing: unlocked, the one used up')
check(IT.unlocked(owner, 4112) and body.bag[4112] == 2, 'Potion: unlocked, 2 of 3 stay in its bag')
check(not IT.unlocked(owner, 16535) and body.bag[16535] == 1, 'a sword: no unlock, it stays')
check(#gifts == 1, 'the bots module still gets the gift (the wrap calls it)')
local rest = gifts[1].info.items
check(#rest == 2 and rest[1].id == 4112 and rest[1].qty == 2 and rest[2].id == 16535 and rest[2].qty == 1,
    'the gift record excludes the spent single and the one spent from a stack')
xi.bots.onGift(body, { from = OWNER, items = { { id = 4112, qty = 2 } } })
check(body.bag[4112] == 2, 'unlocked already: nothing more taken')
check(gifts[2].info.items[1].qty == 2, 'previously unlocked: both are still gifts')
local stray = character(OTHER_BOT, 'Stray')
stray.bag[4151] = 1
xi.bots.onGift(stray, { from = OWNER, items = { { id = 4151, qty = 1 } } })
check(stray.bag[4151] == 1 and not IT.unlocked(owner, 4151), 'a bot that is no squad mate: nothing unlocked, nothing taken')

print('== the Supplies perk off: an item given to it stays in its bag')
local supplies = false
xi.v2.member.perk = function(_, name) return name == 'supplies' and supplies end
IT.forget(owner, 4112)
body.bag[4112] = 3
local gift = { from = OWNER, items = { { id = 4112, qty = 3 } } }
xi.bots.onGift(body, gift)
check(body.bag[4112] == 3 and not IT.unlocked(owner, 4112), 'Potion: all 3 stay, nothing is used up for an unlock it could not use')
check(#gifts > 0 and gifts[#gifts].info.items[1].qty == 3, 'and the bots module records all 3 as given')
IT.forget(owner, 4202)
check(SquadItemMayTradeEx(OWNER, BODY, 4202) == false, 'an Ex item is not handed over (there is no unlock to buy with it)')
supplies = true
check(SquadItemMayTradeEx(OWNER, BODY, 4202) == true, 'the perk on: it may be traded')
xi.bots.onGift(body, { from = OWNER, items = { { id = 4112, qty = 3 } } })
check(body.bag[4112] == 2 and IT.unlocked(owner, 4112), 'the perk on: the first unlocks and is used up, as before')
IT.offer(owner, owner, 4202, function() return true end)
xi.v2.member.perk = nil

-- ---------------------------------------------------------------- the rule names (squad_item_rule.lua)
print('== a Use item rule may name an unlocked kind of item')
package.preload['modules/custom/lua/squad_meds'] = function() return { items = { [4151] = { name = 'Echo Drops', cures = { 'SILENCE' } } } } end
package.preload['modules/custom/lua/squad_juice'] = function() return { items = {} } end
package.preload['modules/custom/lua/squad_bags'] = function() return {} end
local U = require('modules/custom/lua/squad_item_rule')
check(U.itemId('ECHO_DROPS') == 4151, 'the Classic names stay')
check(U.itemId('BOTTLE_OF_PSYCHOANIMA') == 5261, 'any item that can be unlocked, by its xi.item name')
do
    local R = require('modules/custom/lua/squad_rulesets')
    local saved = SquadItemEngine
    SquadItemEngine = function() end
    local name = 'BOTTLE_OF_PSYCHOANIMA'
    check(R.itemProblem(name, 'TARGET') == nil, 'an enemy is a valid Anima target')
    for _, target in ipairs({ 'TANK', 'SELF' }) do
        local msg = R.itemProblem(name, target) or ''
        check(msg:find('target Enemy', 1, true) and not msg:find('SELF', 1, true),
            'an invalid ' .. target .. ' target recommends Enemy only')
    end
    check(R.itemProblem('ECHO_DROPS', 'TARGET') ~= nil, 'an enemy is still refused for Echo Drops')
    SquadItemEngine = saved
end
check(U.itemId('SCROLL_OF_INSTANT_WARP') == nil and U.itemId('BRONZE_SWORD') == nil, 'a warp item or gear: no')

-- ---------------------------------------------------------------- "/p X <item> [Y]"
print('== party chat: /p X <item> [Y]')
ITEMS[4206] = { 'bottle_of_catholicon', CAN_USE, USABLE, 1 + 2 }
ITEMS[4116] = { 'hi-potion', CAN_USE, USABLE, 1 }
xi.objType = { PC = 1, MOB = 2, TRUST = 3 }
local clock2 = 5000
os.time = function() return clock2 end
local uses, lines = {}, {}
BotIsBot = function(id) return id >= 21000000 end
BotUseItem = function(...) uses[#uses + 1] = { ... }; return true end
BotChat = function(_, _, text) lines[#lines + 1] = text end
local function inWorld(c, kind)
    c.kind, c.alive, c.locals = kind, true, {}
    function c:getObjType() return self.kind end
    function c:getZoneID() return 100 end
    function c:isAlive() return self.alive end
    function c:getTargID() return self:getID() % 1000 end
    function c:getLocalVar(k) return self.locals[k] or 0 end
    function c:setLocalVar(k, v) self.locals[k] = v end
    function c:timer(_, fn) fn(self) end
    function c:checkDistance(other) return math.abs((self.at or 0) - (other.at or 0)) end
    function c:getItems()
        local out = {}
        for id, n in pairs(self.bag) do
            if n > 0 then
                out[#out + 1] = { getID = function() return id end, getSlotID = function() return id % 80 end }
            end
        end

        return out
    end

    return c
end

inWorld(owner, 1)
inWorld(body, 1)
local belan = inWorld(character(21000005, 'Belan'), 1)
local mob = inWorld(character(17000001, 'Bogy'), 2)
local cursor = nil
function owner:getPartyWithTrusts() return { owner, body, belan } end
function owner:getCursorTarget() return cursor end
function owner:getTarget() return nil end
function body:getTarget() return nil end
body.bag = { [4151] = 2, [4206] = 1, [5261] = 1, [4116] = 1, [4112] = 1 }
local function ask(text)
    uses, lines = {}, {}
    clock2 = clock2 + 10
    return IT.partyRequest(owner, text)
end

check(ask('Mira echo drops') and #uses == 1 and uses[1][1] == BODY and uses[1][4] == nil, '/p Mira echo drops: on herself')
check(ask('mira catholicon belan') and uses[1] and uses[1][4] == 21000005 and uses[1][5] == 5, '/p Mira catholicon Belan: on Belan')
check(ask('Mira catholicon me') and uses[1] and uses[1][4] == OWNER, '/p Mira catholicon me: on you')
check(ask('Mira echo drops Belan') and #uses == 0 and lines[1] == 'Flask of Echo Drops only works on myself',
    'Echo Drops on Belan: the game allows it only on oneself, said: ' .. tostring(lines[1]))
check(ask('Mira psychoanima') and #uses == 0 and lines[1] and lines[1]:find('no enemy', 1, true), 'an Anima with no enemy targeted: said so')
cursor = mob
check(ask('Mira psychoanima') and uses[1] and uses[1][4] == 17000001, 'an Anima: on the enemy you target')
check(ask('Mira potion') and uses[1] and uses[1][1] == BODY and #lines == 0, '"potion": Potion (the exact name wins over Hi-Potion)')
check(ask('Mira hi potion') and uses[1] ~= nil, '"hi potion": Hi-Potion')
body.locals.GAMBIT_ITEM_AT = clock2 + 10 - 2
check(ask('Mira echo drops') and #uses == 0 and lines[1] == 'one moment', 'an item used 2 s ago: one moment')
body.bag[4202] = 0
owner:setCharVar('SQUAD_ITEMU_4202', 0)
check(ask('Mira daedalus wing') == false, 'an item it neither carries nor has unlocked: not an item request (the line goes on)')
check(ask('Mira protect') == false and ask('Belan hello there') == false, 'a spell or talk: not an item request')
check(ask('Bogy echo drops') == false, 'a name that is no bot of your party: not an item request')
xi.recruits = { kit = { supplyFor = function(b, id) b.bag[id] = 2; return true end } }
owner:setCharVar('SQUAD_ITEMU_4202', 1)
check(ask('Mira daedalus wing') and uses[1] ~= nil and body.bag[4202] == 2, 'unlocked, not carried: issued by the kit (Supplies) and used')
xi.recruits = { kit = { supplyFor = function() return false end, rareSpent = function() return true end } }
body.bag[4202] = 0
body.locals.GAMBIT_ITEM_AT = 0
check(ask('Mira daedalus wing') and lines[1] ~= nil and lines[1]:find('in a town', 1, true) ~= nil,
    'a Rare one, unlocked, used already: "I get a new one in a town"')
owner:setCharVar('SQUAD_ITEMU_4202', 0)
xi.recruits = nil

-- ---------------------------------------------------------------- "!squad unlock <item>"
print('== !squad unlock: from your own bag (Ex items too: the trade window never offers them to a body)')
function owner:hasItem(id) return (self.bag[id] or 0) > 0 end
owner.said = {}
owner.bag = { [4206] = 2, [4116] = 1, [4112] = 1, [16535] = 1, [4181] = 1 }
owner:setCharVar('SQUAD_ITEMU_4206', 0)
owner:setCharVar('SQUAD_ITEMU_4112', 0)
owner:setCharVar('SQUAD_ITEMU_4116', 0)
local function last() return owner.said[#owner.said] or '' end
IT.command(owner, { 'catholicon' })
check(IT.unlocked(owner, 4206) and owner.bag[4206] == 1, 'Catholicon (Ex): unlocked, one used up from your bag')
IT.command(owner, { 'catholicon' })
check(owner.bag[4206] == 1 and last():find('already unlocked', 1, true), 'again: already unlocked, nothing used up')
IT.command(owner, { 'potion' })
check(IT.unlocked(owner, 4112) and not IT.unlocked(owner, 4116) and owner.bag[4112] == 0, '"potion": Potion, the exact name (not Hi-Potion)')
IT.command(owner, { '4116' })
check(IT.unlocked(owner, 4116) and owner.bag[4116] == 0, 'by id: Hi-Potion')
IT.command(owner, { 'bronze', 'sword' })
check(owner.bag[16535] == 1 and last():find('gear', 1, true), 'a sword: not unlocked (gear), kept')
IT.command(owner, { 'scroll', 'of', 'instant', 'warp' })
check(owner.bag[4181] == 1 and last():find('away', 1, true), 'a warp item: not unlocked, kept')
IT.command(owner, { 'psychoanima' })
check(last():find('nothing called', 1, true) ~= nil, 'an item you do not carry: said so')
owner.said = {}
IT.command(owner, {})
check(#owner.said == 2 and owner.said[1]:find('Catholicon', 1, true) ~= nil, '!squad unlock alone: the list and how to unlock')

-- ---------------------------------------------------------------- world level 3 (squad bags: nothing is free)
print('== world level 3: nothing is unlocked; the bag decides')
local bagsBefore = package.loaded['modules/custom/lua/squad_bags']
package.loaded['modules/custom/lua/squad_bags'] = { worldOn = function() return true end }
check(IT.levelThree() == true, 'level 3 seen (squad_bags.worldOn)')
owner:setCharVar('SQUAD_ITEMU_4116', 0)
owner.bag[4116] = 1
local took = false
check(IT.offer(owner, owner, 4116, function() took = true; return true end) == nil and not took and not IT.unlocked(owner, 4116),
    'a trade: nothing used up, nothing unlocked (the item stays where the trade put it)')
owner.said = {}
IT.command(owner, { 'hi-potion' })
check(owner.bag[4116] == 1 and #owner.said == 1 and owner.said[1]:find('Bag window', 1, true) ~= nil, '!squad unlock: says it is not used at this level, takes nothing')
check(SquadItemMayTradeEx(OWNER, BODY, 4206) == false, 'no Ex trade to a body (Trove and the Bag window move Rare / Ex items)')
local listed = {}
for _, id in ipairs(IT.editorList(owner)) do listed[id] = true end
check(listed[4116] and listed[4206] and not listed[16535], 'the editor list: the usable items you carry (not gear)')
package.loaded['modules/custom/lua/squad_bags'] = bagsBefore
check(IT.levelThree() == false, 'levels 1-2 again')

-- ---------------------------------------------------------------- waiting its turn (custom/v2/requests.lua Q.whenFree)
print('== asked while it casts: used right after it')
do
    assert(loadfile(string.format('%s/modules/custom/v2/requests.lua', ROOT)))()
    xi.recast = { MAGIC = 1, ABILITY = 2 }
    xi.bots.partyMember = function(_, id) return id == 21000005 and belan or owner end
    GetMobByID = function() return mob end
    local timers, refuse = {}, 0
    body.alive, body.bag, body.action = true, { [4151] = 2, [4206] = 1 }, 30
    function body:getCurrentAction() return self.action end
    function body:timer(_, fn) timers[#timers + 1] = fn end
    BotUseItem = function(...)
        uses[#uses + 1] = { ... }
        if refuse > 0 then refuse = refuse - 1 else body.action = 28 end
        return true
    end
    local function pass(seconds)
        for _ = 1, seconds do
            clock2 = clock2 + 1
            local due = timers
            timers = {}
            for _, fn in ipairs(due) do fn(body) end
        end
    end
    local function heard(part) for _, l in ipairs(lines) do if l:find(part, 1, true) then return true end end return false end

    ask('Mira echo drops')
    pass(20)
    check(#uses == 0 and heard('right after this'), 'a cast of 20 s: waited out, and said so')
    check(body:getLocalVar('GAMBIT_REQUEST_UNTIL') > clock2, 'its own rules wait meanwhile')
    refuse, body.action = 2, 16
    pass(4)
    check(#uses == 3 and body.action == 28, 'refused in the pause after the spell: tried again until it is used')
    pass(3)
    check(#uses == 3 and body:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0, 'used once, then its rules go on')

    body.action = 16
    ask('Mira echo drops')
    uses, lines, body.action = {}, {}, 16
    IT.partyRequest(owner, 'Mira catholicon me')
    pass(3)
    check(#uses == 0, 'a second item right after the first: not yet')
    pass(4)
    check(#uses == 1 and uses[1][4] == OWNER, '... and then, on the one you named')

    body.action, refuse = 16, 99
    ask('Mira echo drops')
    pass(12)
    check(heard("can't use") and body:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0, 'never taken: says so, and lets go')

    refuse, body.action, body.bag = 0, 30, { [4151] = 1 }
    ask('Mira echo drops')
    body.bag[4151] = 0
    local kit = xi.recruits
    xi.recruits = { kit = { supplyFor = function() body.bag[4151] = 1 return true end } }
    body.action = 16
    pass(2)
    xi.recruits = kit
    check(#uses == 1, 'its free one went back while it waited: it gets a new one')

    -- (2026-12-19, Discord blitz "Squad Item Usage Range", Dation) an Anima for a mate at the back
    print('== out of reach: it walks there; a use that did not go off; the monster named; the end of a name')
    do
        ITEMS[5262] = { 'bottle_of_hysteroanima', CAN_USE + RARE + BOX, USABLE, 4 }
        local st, walk, stopped = { mode = 'follow' }, nil, 0
        xi.bots.state = function(id) return id == BODY and st or nil end
        BotFollow = function(id, target, near) walk = { id = id, target = target, near = near } return true end
        BotStop = function() walk, stopped = nil, stopped + 1 end
        BotHeal = function(_, on) st.healed = on end
        function body:getItemCount(id) return self.bag[id] or 0 end
        local pace, consumes = 5, true
        BotUseItem = function(...)
            uses[#uses + 1] = { ... }
            -- (the packet's and the script's own limit)
            if select(4, ...) == mob:getID() and body:checkDistance(mob) > 10 then return true end
            body.action = 28
            if consumes then body.bag[5261] = 0 end
            return true
        end
        local function go(seconds)
            for _ = 1, seconds do
                pass(1)
                if walk and body.at > walk.near then body.at = math.max(walk.near, body.at - pace) end
            end
        end
        local function start(text, at)
            clock2 = clock2 + 60
            uses, lines, timers, walk, stopped = {}, {}, {}, nil, 0
            st.requestWalk, st.requestUntil, st.healed = nil, nil, nil
            body.alive, body.at, body.action, body.bag, mob.at, mob.alive = true, at, 1, { [5261] = 1 }, 0, true
            cursor = mob
            return IT.partyRequest(owner, text)
        end

        start('Mira psychoanima', 10)
        check(#uses == 1 and st.requestWalk == nil and uses[1][4] == mob:getID(), '10 yalms: in reach, at once')
        start('Mira psychoanima', 18)
        check(#uses == 0 and walk and walk.target == mob and walk.near == 8 and st.requestWalk > clock2, '18 yalms: walks to 8')
        check(body:getLocalVar('GAMBIT_REQUEST_UNTIL') > clock2, '... its own rules wait meanwhile')
        go(5)
        check(#uses == 1 and body.action == 28 and walk == nil and stopped == 1, '... stands still and uses it once')
        body.action = 1
        go(6)
        check(st.requestWalk == nil and st.requestUntil <= clock2 and body:getLocalVar('GAMBIT_REQUEST_UNTIL') <= clock2, '... then its own place and rules again')
        check(#lines == 1 and heard('on my way'), '... it said it was on its way, and a use that went off needs no word')
        st.resting = true
        start('Mira psychoanima', 18)
        check(st.resting == nil and st.healed == false, 'resting: it gets up first')
        pace = 0
        start('Mira psychoanima', 18)
        go(30)
        check(#uses == 0 and heard("can't get close enough to use Bottle of Psychoanima") and st.requestWalk <= clock2, 'no way there: says so, and lets go')
        pace, st.mode = 5, 'stay'
        start('Mira psychoanima', 18)
        go(12)
        check(#uses == 0 and walk == nil and heard('you told me to stay'), 'told to stay: it stays, and says so')
        start('Mira psychoanima', 9)
        check(#uses == 1, 'told to stay, in reach: used')
        st.mode = 'follow'
        start('Mira psychoanima', 18)
        mob.alive = false
        local gone = GetMobByID
        GetMobByID = function() return nil end
        go(12)
        check(#uses == 0 and heard('the target is gone'), 'the monster is gone on the way: says so')
        GetMobByID = gone

        consumes = false
        start('Mira psychoanima', 5)
        go(2)
        check(#lines == 0, 'under way: nothing said yet')
        body.action = 1
        go(3)
        check(heard('did not go off') and #uses == 1, 'stopped by a hit: still in its bag, says so')
        consumes = true

        for _, said in ipairs({ 't', '<t>', 'it' }) do
            start('Mira psychoanima ' .. said, 5)
            check(#uses == 1 and uses[1][4] == mob:getID(), '"psychoanima ' .. said .. '": what you target')
        end
        cursor = nil
        uses, lines, body.action, body.bag = {}, {}, 1, { [5261] = 1 }
        check(IT.partyRequest(owner, 'Mira psychoanima <t>') and #uses == 0, 'nothing targeted')
        go(2)
        check(heard('no enemy to use'), '... says so')

        local words = xi.v2.words
        assert(loadfile(string.format('%s/modules/custom/v2/words.lua', ROOT)))() -- (the real reading of a monster's name)
        function mob:getPacketName() return 'Memory Receptacle' end
        start('Mira psychoanima Memory Receptacle', 5)
        check(#uses == 1 and uses[1][4] == mob:getID(), 'the name the game writes for <t>, two words')
        check(start('Mira anima Memory Receptacle', 5) and #uses == 1, '"anima <t>": the only one it has')
        check(start('Mira psychoanima Somebody', 5) and #uses == 0, 'a name that is nobody here: not used')
        go(2)
        check(heard('no "somebody" here'), '... and says so')
        start('Mira echo drops', 5)
        uses, lines, body.action, body.bag = {}, {}, 1, { [4151] = 1 }
        check(IT.partyRequest(owner, 'Mira echo drops Memory Receptacle') and #uses == 0, 'Echo Drops on a monster: not used')
        go(2)
        check(heard('does not go on an enemy'), '... and says so')
        check(IT.partyRequest(owner, 'Mira echo drops please') == false, 'other words after an item for itself: not an item request, as before')
        xi.v2.words, mob.getPacketName = words, nil

        start('Mira hello', 5)
        uses, lines, body.bag = {}, {}, { [5261] = 1, [5262] = 1, [4151] = 1 }
        check(IT.partyRequest(owner, 'Mira anima', 2) == false, '"anima": not before the spells')
        check(IT.partyRequest(owner, 'Mira anima') and #uses == 0, '"anima" with two kinds')
        go(2)
        check(heard('which one? ') and heard('Psychoanima') and heard('Hysteroanima'), '... asks which one')
        for _, word in ipairs({ 'rops', 'nima', 'ima', 'tion' }) do
            local took = IT.partyRequest(owner, 'Mira ' .. word)
            check(took == (word == 'nima'), '"' .. word .. '": only the end (4 letters or more) of an item for an enemy')
        end

        -- (2026-12-19, the owner) the same for a "Use item" rule of its own: asked on every rules pass, every 2-3 s
        print('== a "Use item" rule: it walks there, and does not run back and forth')
        do
            local alliance, called = xi.alliance, {}
            xi.alliance = { call = function(_, key) return called[key] end }
            local function fresh(at)
                start('Mira hello', at)
                st.itemWalk = nil
                body:setLocalVar('GAMBIT_REQUEST_UNTIL', 0)
            end

            fresh(9)
            check(IT.ruleReach(body, mob) and walk == nil and stopped == 0, 'in reach: used where it stands')
            fresh(18)
            check(not IT.ruleReach(body, mob) and walk and walk.target == mob and walk.near == 8, '18 yalms: walks to 8')
            check(st.requestWalk >= clock2 + 5, '... its brain leaves it alone past the next pass')
            check(body:getLocalVar('GAMBIT_REQUEST_UNTIL') == clock2 + 1, '... the rules after it wait on this pass, and the ones before it run on the next')
            go(3)
            check(IT.ruleReach(body, mob) and walk == nil and stopped == 1 and st.requestWalk == nil, '... there: it stands, used now')
            fresh(18)
            IT.ruleReach(body, mob)
            local till = st.requestWalk
            go(6)
            check(st.requestWalk == till and till <= clock2, 'the rule holds no more: nothing renews the walk, it goes back')

            pace = 0
            fresh(18)
            local asked, walked = 0, 0
            for _ = 1, 20 do -- (50 s)
                walk = nil
                IT.ruleReach(body, mob)
                asked, walked = asked + 1, walked + (walk and 1 or 0)
                go(asked % 2 == 0 and 2 or 3)
            end
            check(walked == 8, 'no way there: 20 s of tries, then it leaves it (' .. walked .. ')')
            go(5)
            walk = nil
            IT.ruleReach(body, mob)
            check(walk ~= nil, '... and tries again 30 s later')
            pace = 5

            fresh(26)
            check(not IT.ruleReach(body, mob) and walk == nil, 'a monster far off (a pull on its way): it does not go')
            fresh(18)
            st.mode = 'stay'
            check(not IT.ruleReach(body, mob) and walk == nil, 'told to stay: it stays')
            check(body:getLocalVar('GAMBIT_REQUEST_UNTIL') == 0, '... and its other rules go on')
            st.mode = 'follow'
            for _, key in ipairs({ 'away', 'spread', 'stack' }) do
                fresh(18)
                called = { [key] = 15 }
                check(not IT.ruleReach(body, mob) and walk == nil, 'placed by a call (' .. key .. '): it holds its place')
            end
            called = {}
            fresh(18)
            check(IT.ruleReach(body, belan) and walk == nil, 'a party member: as before')
            xi.alliance = alliance
        end

        BotFollow, BotStop, BotHeal, xi.bots.state, body.getItemCount, body.at, mob.at = nil, nil, nil, nil, nil, nil, nil
        cursor, body.action, uses, lines, timers = mob, 16, {}, {}, {}
    end

    -- (2026-12-16, Discord blitz) "everyone <item>": each bot with one uses its own on itself, one line for the group
    print('== everyone <item>: each its own')
    ITEMS[4154] = { 'flask_of_holy_water', CAN_USE, USABLE, 1 }
    local bodyTimer, belanTimer = body.timer, belan.timer
    local queue = {}
    local function slow(c)
        c.action = 16
        function c:getCurrentAction() return self.action end
        function c:timer(_, fn) queue[#queue + 1] = { c, fn } end
    end
    slow(body) slow(belan)
    local byId = { [BODY] = body, [21000005] = belan }
    BotUseItem = function(id, ...)
        uses[#uses + 1] = { id, ... }
        byId[id].action = 28
        return true
    end
    local function tick(seconds)
        for _ = 1, seconds do
            clock2 = clock2 + 1
            local due = queue
            queue = {}
            for _, t in ipairs(due) do t[2](t[1]) end
        end
    end
    local function group(text, seconds)
        uses, lines, queue = {}, {}, {}
        clock2 = clock2 + 30
        body.action, belan.action = body.action == 30 and 30 or 16, 16
        local took = IT.partyRequest(owner, text, 2) or IT.partyRequest(owner, text)
        tick(seconds or 3)
        return took
    end
    local function usedBy(id) for _, u in ipairs(uses) do if u[1] == id then return u end end return nil end

    body.bag, belan.bag = { [4154] = 1 }, { [4154] = 2 }
    check(group('everyone holy water') and usedBy(BODY) and usedBy(21000005) and usedBy(BODY)[4] == nil and usedBy(21000005)[4] == nil,
        '"everyone holy water": each uses its own, on itself (not the spell Holy)')
    check(#lines == 1 and lines[1] == 'Flask of Holy Water: Mira, Belan', 'one line for the group: ' .. tostring(lines[1]))
    body.bag, belan.bag = { [4151] = 1 }, {}
    check(group('all echo drops') and usedBy(BODY) and not usedBy(21000005), '"all echo drops": the one that has it')
    check(#lines == 1 and lines[1] == 'Flask of Echo Drops: Mira (Belan has none)', 'and who had none: ' .. tostring(lines[1]))
    for _, lead in ipairs({ 'everybody', 'party', 'us', 'every1' }) do
        body.bag = { [4151] = 1 }
        check(group(lead .. ' echo drops') and usedBy(BODY), '"' .. lead .. ' echo drops"')
    end
    body.bag, belan.bag = {}, {}
    check(group('everyone echo drops') and #uses == 0 and lines[1] == 'none of us has Flask of Echo Drops', 'nobody has one: one line says so')
    body.bag, belan.bag = { [4154] = 1 }, { [4154] = 1 }
    body.action = 30
    check(group('everyone holy water', 2) and usedBy(21000005) and not usedBy(BODY), 'one casting: the free one at once')
    body.action = 16
    tick(4)
    check(usedBy(BODY) ~= nil and #lines == 1, '... the other right after its cast, and still one line')
    body.bag, belan.bag = { [5261] = 1 }, {}
    check(group('all psychoanima') and #uses == 0 and lines[1] and lines[1]:find('by name', 1, true), 'an item for an enemy: not for each, ask one by name')
    body.bag = { [4154] = 1 }
    check(group('everyone holy water Mira') == false and #uses == 0, 'a name after it: not this (no target for the group)')
    check(group('everyone ready') == false and group('everyone hello there') == false, 'talk: not an item request')
    xi.recruits = { kit = { supplyFor = function(b, id) if b == belan then b.bag[id] = 1 return true end return false end } }
    body.bag, belan.bag = {}, {}
    owner:setCharVar('SQUAD_ITEMU_4151', 1)
    check(group('everyone echo drops') and usedBy(21000005) and lines[1] == 'Flask of Echo Drops: Belan (Mira has none)',
        'issued by the same supply rules as one mate: ' .. tostring(lines[1]))
    owner:setCharVar('SQUAD_ITEMU_4151', 0)
    xi.recruits = nil
    -- a full party of long names: the line stays short
    local party = { owner }
    for k = 1, 5 do
        local b = inWorld(character(21000100 + k, string.rep(string.char(64 + k), 15)), 1)
        slow(b)
        b.bag, byId[b:getID()] = { [4154] = 1 }, b
        party[#party + 1] = b
    end
    local plainParty = owner.getPartyWithTrusts
    function owner:getPartyWithTrusts() return party end
    group('everyone holy water')
    check(#uses == 5 and lines[1] ~= nil and #lines[1] <= 150 and lines[1]:find('+', 1, true), 'a full party of long names: all five use it, the line stays within 150 bytes: ' .. tostring(lines[1]))
    owner.getPartyWithTrusts = plainParty
    body.timer, belan.timer = bodyTimer, belanTimer
end

-- ---------------------------------------------------------------- gear given to the body (Discord MisterProfane)
print('== gear given to a squad mate\'s body: kept or used up by Classic\'s rules, and who gave it is a name')
do
    local COPY, SWORD, EXGEAR, ARROWS = 12345, 16535, 12555, 17320
    ITEMS[COPY] = { 'artifact_hat', RARE + EX, ARMOR, 0 }
    ITEMS[EXGEAR] = { 'ex_ring', EX, ARMOR, 0 }
    ITEMS[ARROWS] = { 'iron_arrow', 0, WEAPON, 0 }
    local unlocks, lines, KEEP, LEVEL3 = {}, {}, false, false
    GetSquadUnlocks = function(id) return id == OWNER and unlocks or {} end
    UnlockSquadItem = function(id, item) if id == OWNER then unlocks[item] = true end end
    GetSquadItemInfo = function(id) local e = ITEMS[id]; return { valid = e ~= nil and (e[3] == ARMOR or e[3] == WEAPON), name = e and e[1] } end
    GetPlayerByID = function(id)
        assert(type(id) == 'number', 'GetPlayerByID takes a number') -- (as the map server: a name is an error)
        return (id == OWNER and owner) or (id == FRIEND and friend) or (id == BODY and body) or nil
    end
    GetPlayerByName = function(name) return (name == 'Wild' and owner) or (name == 'Pal' and friend) or nil end

    xi.v2.member = { cardOf = function(e)
        if (type(e) == 'number' and e or e:getID()) == BODY then return 7, OWNER end
    end }

    -- the real rules, cut out of squad.lua
    local h = assert(io.open(ROOT .. '/modules/custom/lua/squad.lua', 'rb'))
    local src = h:read('*a'):gsub('\r\n', '\n')
    h:close()
    local a = assert(src:find('do -- (in a block: squad.lua is at Lua\'s local limit)\nlocal function gearUnlocked(', 1, true))
    local b = assert(src:find('-- (2026-11-21) an item as players type it', a, true))
    xi.squad = { bagGear = { on = function() return LEVEL3 end } }
    local env = setmetatable({ speak = function(_, name, event) lines[#lines + 1] = name .. ' ' .. event end,
        prettyItem = function(n) return n end, isRareItem = function(id) return id == COPY end,
        squadKeepGear = function() return KEEP end }, { __index = _G })
    setfenv(assert(loadstring(src:sub(a, b - 1))), env)()
    dofile(ROOT .. '/modules/custom/v2/party.lua')
    package.preload['modules/custom/lua/squad_bags'] = function() return { worldOn = function() return LEVEL3 end } end
    package.loaded['modules/custom/lua/squad_bags'] = nil

    local hint = 0
    function owner:getLocalVar(k)
        assert(k == 'SquadAFHint')
        return hint
    end

    function owner:setLocalVar(k, v)
        assert(k == 'SquadAFHint')
        hint = v
    end

    owner.said = {}
    xi.bots.onTradeRequest(body, { id = FRIEND })
    xi.bots.onTradeRequest(stray, { id = OWNER })
    check(#owner.said == 0, 'no hint on another player or a free bot')
    xi.bots.onTradeRequest(body, { id = OWNER })
    xi.bots.onTradeRequest(body, { id = OWNER })
    check(#owner.said == 1 and owner.said[1]:find('Give AF', 1, true) and owner.said[1]:find('!squad give', 1, true),
        'owner sees the Gear shortcut and the plain command once')
    LEVEL3, hint = true, 0
    xi.bots.onTradeRequest(body, { id = OWNER })
    check(#owner.said == 2 and owner.said[2]:find('Bag window', 1, true), 'level three points to individual bags')
    check(requests == 5 and next(unlocks) == nil, 'all requests reach the original handler and unlock nothing')
    LEVEL3 = false

    local function offer(id, qty, from)
        lines = {}
        return xi.bots.onTradeOffer(body, { from = from or 'Wild', items = { { slot = 1, id = 4112, qty = 1 }, { slot = 2, id = id, qty = qty or 1 } } })
    end
    local snapshot
    xi.bots.onPearlOffer = function(b, info)
        snapshot = b == body and info.from == 'Wild' and info.items[2].id
    end
    check(#offer(515) == 0 and snapshot == 515, 'trade OK records a pearl before transfer without retaining its slot')
    xi.bots.onPearlOffer = nil
    local out = offer(COPY)
    check(#out == 1 and out[1] == 2 and unlocks[COPY] and lines[1] == 'Mira thanks', 'one of a kind: unlocked, its slot leaves the trade (you keep it), the potion stays in')
    out = offer(COPY)
    check(#out == 1 and lines[1] == 'Mira alreadyhave', 'already the squad\'s: you keep it, and the mate says so')
    KEEP = true
    out = offer(SWORD)
    check(#out == 1 and unlocks[SWORD], '"you keep the item" on: unlocked, you keep it')
    unlocks[SWORD], KEEP = nil, false
    out = offer(SWORD)
    check(#out == 0 and not unlocks[SWORD], 'switch off: it changes hands, nothing unlocked yet')
    body.bag[SWORD] = 1
    local info = { from = 'Pal', items = { { id = SWORD, qty = 1 } } }
    friend.said, gifts = {}, {}
    xi.bots.onGift(body, info)
    check(unlocks[SWORD] and body.bag[SWORD] == 0 and #info.items == 0, '... and then it is used up and unlocked; it is no gift to keep')
    check(friend.said[1] ~= nil and friend.said[#friend.said]:find('Wild', 1, true) ~= nil, 'a friend gave it: told whose squad has it: ' .. tostring(friend.said[#friend.said]))
    body.bag[ARROWS] = 99
    info = { from = 'Wild', items = { { id = ARROWS, qty = 99 } } }
    xi.bots.onGift(body, info)
    check(unlocks[ARROWS] and body.bag[ARROWS] == 98 and info.items[1].qty == 98, 'a stack of arrows: one is used up, the rest stay its own')
    body.bag[SWORD] = 1
    xi.bots.onGift(body, { from = 'Wild', items = { { id = SWORD, qty = 1 } } })
    check(body.bag[SWORD] == 1, 'unlocked already and traded all the same: nothing is taken')

    check(SquadItemMayTradeEx(OWNER, BODY, EXGEAR) == true, 'Ex gear may be given to a squad mate\'s body')
    unlocks[EXGEAR] = true
    check(SquadItemMayTradeEx(OWNER, BODY, EXGEAR) == false, '... not once it is unlocked')
    unlocks[EXGEAR] = nil
    check(SquadItemMayTradeEx(OWNER, OTHER_BOT, EXGEAR) == false, '... and never to another bot')
    check(#xi.bots.onTradeOffer(stray, { from = 'Wild', items = { { slot = 1, id = COPY, qty = 1 } } }) == 0, 'another bot: the trade goes on as before')

    -- an item as the map server reports it: with the giver's NAME (an id look-up with a name is an error: nothing was unlocked)
    owner:setCharVar('SQUAD_ITEMU_4151', 0)
    body.bag[4151] = 1
    xi.bots.onGift(body, { from = 'Wild', items = { { id = 4151, qty = 1 } } })
    check(IT.unlocked(owner, 4151) and body.bag[4151] == 0, 'Echo Drops, given by name: unlocked')

    -- gear given before a trade unlocked it (the owner, 12-12): unlocked once, the piece stays with the mate
    print('== gear given earlier')
    function body:getItemCount(id) return self.bag[id] or 0 end
    local function given(...)
        for k, id in ipairs({ ... }) do body:setCharVar('[BotGift]i' .. k, id) body:setCharVar('[BotGift]q' .. k, 1) end
        body:setCharVar('[BotGift]n', select('#', ...))
        body:setCharVar(IT.OLD_GEAR, 0)
        owner.said = {}
    end
    unlocks[SWORD], unlocks[COPY], unlocks[EXGEAR], unlocks[ARROWS] = nil, true, nil, nil
    body.bag[SWORD], body.bag[COPY], body.bag[EXGEAR], body.bag[4112], body.bag[ARROWS] = 1, 1, 0, 1, 5
    given(SWORD, COPY, EXGEAR, 4112)
    LEVEL3 = true
    check(IT.oldGear(body, owner) == 0 and not unlocks[SWORD] and body:getCharVar(IT.OLD_GEAR) == 0, 'world level 3: not now, and not marked as done')
    LEVEL3 = false
    check(IT.oldGear(body, nil) == 0 and body:getCharVar(IT.OLD_GEAR) == 0, 'its owner is away: not marked as done')
    check(IT.oldGear(body, owner) == 1 and unlocks[SWORD], 'a sword given earlier is unlocked')
    check(body.bag[SWORD] == 1, '... and stays in its bag')
    check(not unlocks[EXGEAR], 'a piece it no longer has: not')
    check(not unlocks[4112], 'a potion: not gear')
    check(not unlocks[ARROWS], 'arrows nobody gave it: not')
    check(#owner.said == 1 and owner.said[1]:find('Mira', 1, true) ~= nil, 'told in one line: ' .. tostring(owner.said[1]))
    unlocks[SWORD] = nil
    check(IT.oldGear(body, owner) == 0 and not unlocks[SWORD] and #owner.said == 1, 'once per mate')
    given()
    check(IT.oldGear(body, owner) == 0 and #owner.said == 0, 'nothing was given: nothing said')

    LEVEL3 = true
    KEEP, unlocks[SWORD] = true, nil
    check(#offer(SWORD) == 0 and not unlocks[SWORD], 'world level 3: gear goes into its own bag, nothing unlocked, the switch does not count')
    xi.bots.onGift(body, { from = 'Wild', items = { { id = SWORD, qty = 1 } } })
    check(body.bag[SWORD] == 1 and not unlocks[SWORD], '... and it stays there')
    check(SquadItemMayTradeEx(OWNER, BODY, EXGEAR) == false, '... Ex gear by the Bag window, as before')
end

-- ---------------------------------------------------------------- food and scrolls given to the body (Discord Zerikferil)
print('== food and a spell scroll given to a squad mate\'s body: Classic\'s rules')
do
    local FOOD, SCROLL_ID = 4495, 4609
    local level3, perks, teaches, asked = false, {}, true, 0
    package.loaded['modules/custom/lua/squad_bags'] = { worldOn = function() return level3 end, mode = function() return level3 end }
    xi.v2.member = {
        cardOf = function(e)
            if (type(e) == 'number' and e or e:getID()) == BODY then return 7, OWNER end
        end,
        perk = function(_, name) return perks[name] ~= false end,
    }
    squadLearnScroll = function(forWhom, tell, id, take)
        asked = asked + 1
        if not teaches then
            tell('already knows')
            return true
        end

        tell('Your squad learns it.')
        return forWhom == owner and id == SCROLL_ID and take()
    end
    package.loaded['modules/custom/lua/squad_food'] = { foods = { { id = FOOD, name = 'Bubble Chocolate', price = 100, duration = 1800, mods = {} } } }
    package.loaded['modules/custom/lua/squad_meals'] = nil
    local meals = assert(loadfile(ROOT .. '/modules/custom/lua/squad_meals.lua'))()
    package.loaded['modules/custom/lua/squad_meals'] = meals

    local function give(id, qty, from)
        owner.said, friend.said = {}, {}
        body.bag[id] = qty
        local info = { from = from or 'Wild', items = { { id = id, qty = qty } } }
        xi.bots.onGift(body, info)
        return info
    end

    owner:setCharVar(meals.unlockVar(FOOD), 0)
    local info = give(FOOD, 3, 'Pal')
    check(owner:getCharVar(meals.unlockVar(FOOD)) ~= 0, 'a food: on the squad\'s food menu')
    check(body.bag[FOOD] == 2 and info.items[1].qty == 2, 'one is used up, the rest stay with the mate')
    check(#friend.said > 0, 'the one who gave it is told: ' .. tostring(friend.said[1]))
    give(FOOD, 1)
    check(body.bag[FOOD] == 1, 'unlocked already: nothing is used up')
    owner:setCharVar(meals.unlockVar(FOOD), 0)
    perks.supplies = false
    give(FOOD, 1)
    check(body.bag[FOOD] == 1 and owner:getCharVar(meals.unlockVar(FOOD)) == 0, 'Supplies off: it stays in its bag, to eat')
    -- (2026-12-15, Discord idontwannaknow) and the giver is told why, in one line
    check(#owner.said == 1 and owner.said[1]:find('Supplies', 1, true) ~= nil and owner.said[1]:find('!squad unlock', 1, true) ~= nil,
        'Supplies off: told why and how: ' .. tostring(owner.said[1]))
    perks.supplies, level3 = nil, true
    give(FOOD, 1)
    check(body.bag[FOOD] == 1 and owner:getCharVar(meals.unlockVar(FOOD)) == 0, 'world level 3: it stays in its own bag')
    check(#owner.said == 1 and owner.said[1]:find('world level', 1, true) ~= nil, 'world level 3: told why: ' .. tostring(owner.said[1]))

    -- (2026-12-15, Discord idontwannaknow) "!squad unlock <food>": one from your bag goes on the food menu
    print('== !squad unlock <food>: from your own bag onto the food menu')
    function owner:delItemAt(id, n, _, slot)
        if (self.bag[id] or 0) < n or slot ~= id % 80 then
            return false
        end

        self.bag[id] = self.bag[id] - n
        return true
    end

    owner.bag, owner.said = { [FOOD] = 1 }, {}
    IT.command(owner, { 'bubble', 'chocolate' })
    check(owner.bag[FOOD] == 1 and owner:getCharVar(meals.unlockVar(FOOD)) == 0 and owner.said[1]:find('world level', 1, true) == nil
        and owner.said[1]:find('At this level', 1, true) ~= nil, 'world level 3: refused with the reason, nothing taken: ' .. tostring(owner.said[1]))
    level3 = false
    owner.said = {}
    IT.command(owner, { 'bubble', 'chocolate' })
    check(owner.bag[FOOD] == 0 and owner:getCharVar(meals.unlockVar(FOOD)) ~= 0, 'one taken from your bag, on the food menu')
    check(owner.said[#owner.said] and owner.said[#owner.said]:find('!squad food', 1, true) ~= nil, 'told how to choose it: ' .. tostring(owner.said[#owner.said]))
    owner.bag[FOOD], owner.said = 1, {}
    IT.command(owner, { 'bubble', 'chocolate' })
    check(owner.bag[FOOD] == 1 and owner.said[1]:find('already', 1, true) ~= nil, 'on the menu already: said so, nothing taken')
    owner:setCharVar(meals.unlockVar(FOOD), 0)
    owner.bag[FOOD], owner.said = 0, {}
    IT.command(owner, { tostring(FOOD) })
    check(owner:getCharVar(meals.unlockVar(FOOD)) == 0 and owner.said[1]:find('Trade one to a squad mate, or carry one', 1, true) ~= nil,
        'none carried: how to add it: ' .. tostring(owner.said[1]))
    owner.said = {}
    IT.command(owner, { 'sole', 'sushi' })
    check(owner.said[1]:find('a food too', 1, true) ~= nil, 'a name you do not carry: says to carry one: ' .. tostring(owner.said[1]))

    info = give(SCROLL_ID, 1, 'Pal')
    check(body.bag[SCROLL_ID] == 0 and #info.items == 0 and friend.said[1] == 'Your squad learns it.', 'a spell scroll: the squad learns it, it is used up')
    teaches = false
    give(SCROLL_ID, 1)
    check(body.bag[SCROLL_ID] == 1 and owner.said[1] == 'already knows', 'the squad knows it: told so, nothing used up')
    perks.spells, asked = false, 0
    give(SCROLL_ID, 1)
    check(asked == 0 and body.bag[SCROLL_ID] == 1, 'its spells do not come from the squad: the scroll is its own')

    -- (2026-12-27, Discord Jaymz) a scroll the squad would not take stays out of the trade: you keep it, and are told why
    local function offerScroll(from)
        owner.said, friend.said = {}, {}
        return xi.bots.onTradeOffer(body, { from = from or 'Wild', items = { { slot = 1, id = 4112, qty = 1 }, { slot = 3, id = SCROLL_ID, qty = 1 } } })
    end
    perks.spells, teaches = nil, false
    local kept = offerScroll()
    check(#kept == 1 and kept[1] == 3, 'the squad knows it: its slot leaves the trade, the potion stays in')
    check(owner.said[1] == 'already knows The scroll stays with you.', 'told why, and that it stays: ' .. tostring(owner.said[1]))
    kept = offerScroll('Pal')
    check(#kept == 1 and friend.said[1] ~= nil and #owner.said == 0, 'a friend who gives it is the one told')
    teaches, asked = true, 0
    kept = offerScroll()
    check(#kept == 0 and asked == 1 and #owner.said == 0, 'a scroll it learns: the trade goes on, nothing said yet, nothing learned yet')
    perks.spells, asked = false, 0
    kept = offerScroll()
    check(#kept == 0 and asked == 0, 'its spells do not come from the squad: the trade goes on')
    perks.spells = nil

    -- Exercise the real decision before the trade and after the first copy arrives.
    local file = assert(io.open(ROOT .. '/modules/custom/lua/squad.lua', 'rb'))
    local learn = assert(file:read('*a'):gsub('\r\n', '\n'):match('(function squadLearnScroll%(.-\nend\n)'))
    file:close()
    local book, unlocks, synced = {}, 0, 0
    local env = setmetatable({
        SQUAD_SPELL_KEY = 50000,
        SquadScrollSpell = function(id) return { spell = id - 4608, name = 'cure', level = 21 } end,
        squadScrollsOn = function() return true end,
        GetSquadUnlocks = function() return book end,
        UnlockSquadItem = function(id, key)
            assert(id == OWNER)
            book[key], unlocks = true, unlocks + 1
        end,
        xi = { recruits = { learnScrolls = function(p) assert(p == owner) synced = synced + 1 end } },
    }, { __index = _G })
    if setfenv then
        setfenv(assert((loadstring or load)(learn)), env)()
    else
        assert(load(learn, '=squadLearnScroll', 't', env))()
    end
    squadLearnScroll = env.squadLearnScroll
    local function offerPair()
        return xi.bots.onTradeOffer(body, { from = 'Pal', items = {
            { slot = 1, id = 4611, qty = 1 }, { slot = 2, id = 4612, qty = 1 },
            { slot = 3, id = 4611, qty = 1 }, { slot = 5, id = 4611, qty = 1 },
        } })
    end
    kept = offerPair()
    check(#kept == 2 and kept[1] == 3 and kept[2] == 5, 'two extra copies stay with the giver, one of each new scroll goes through')
    check(unlocks == 0 and synced == 0, 'previewing a scroll trade teaches nothing')
    info = give(4611, 1, 'Pal')
    check(#info.items == 0 and body.bag[4611] == 0 and book[50003] and unlocks == 1 and synced == 1,
        'a new shared scroll still costs one and updates active recruits once')
    kept = offerPair()
    check(#kept == 3 and kept[1] == 1 and kept[2] == 3 and kept[3] == 5 and unlocks == 1,
        'all copies stay with the giver on a later trade, leaving the other new spell')
    perks.spells = false
    check(#offerPair() == 0, 'personal scrolls all go to the mate')
    perks.spells, level3 = nil, true
    check(#offerPair() == 0, 'level three keeps its own trade rules')
    level3 = false

    check(SquadBodyOwnerId(BODY) == OWNER and SquadBodyOwnerId(OTHER_BOT) == 0 and SquadBodyOwnerId(FRIEND) == 0,
        'whose squad mate a character is, for the Hardcore trade rule')
end

print(string.format('test_v2_items: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
