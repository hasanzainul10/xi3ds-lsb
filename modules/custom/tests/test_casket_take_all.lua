-- luajit modules/custom/tests/test_casket_take_all.lua   (from the server folder)
-- (2026-12-23) Take all on treasure caskets, and the potion 1 casket in 10 holds. Runs casket_tweaks.lua and
-- late/casket_take_all.lua on stand-ins.
-- (2026-12-26) Choose is a list of its own (the game's window opened from the menu belonged to no casket).
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 print('FAIL: ' .. what) end end

local roll = 0.5
local gameOpened = 0
local chain = {}
Module = { new = function() return { addOverride = function(_, path, fn)
    local before = chain[path] or function() gameOpened = gameOpened + 1 end
    setfenv(fn, setmetatable({ super = before }, { __index = _G }))
    chain[path] = fn
end } end }
package.loaded['modules/module_utils'] = true
package.loaded['scripts/globals/caskets'] = true
package.loaded['modules/custom/lua/casket_loot_custom'] = { cosmetics = {}, blue = {}, brown = {} }
set = function(t) local r = {} for _, v in pairs(t) do r[v] = true end return r end
local item = setmetatable({ POTION = 4112, HI_POTION = 4116, X_POTION = 4120, HANDFUL_OF_STONE_ARROWHEADS = 900 },
    { __index = function(_, k) return k end })
xi = { item = item, inv = { TEMP_ITEMS = 3 }, status = { DISAPPEAR = 2 }, objType = { PC = 1 },
    animationString = { STATUS_DISAPPEAR = 'kesu' }, settings = { main = {} }, msg = { channel = { SYSTEM_3 = 29 } },
    caskets = { storeLoot = function(p, id, n)
        if not (p.auto and p.auto[id]) then return false end
        p.trove[id] = (p.trove[id] or 0) + n
        return true
    end, prepareTemporaryDrops = function(npc)
        if npc.vars['[caskets]LOOT_TYPE'] == 1 and npc:getLocalVar('[caskets]ITEMS_SET') == 0 then
            npc.vars['[caskets]TEMP1'], npc.vars['[caskets]TEMP2'], npc.vars['[caskets]ITEMS_SET'] = 5001, 5002, 1
        end
    end } }
utils = { randomEntry = function(t) return t[1] end }
math.randomFloat = function() return roll end
math.randomInt = function(a) return a end
zones = { [172] = { text = { PLAYER_OBTAINS_TEMP_ITEM = 1, PLAYER_OBTAINS_ITEM = 2, ITEM_CANNOT_BE_OBTAINED = 3, ALREADY_POSSESS_TEMP = 4, ITEM_OBTAINED = 5 } } }
npcUtil = { giveItem = function(p, id) return p:addItem(id, 1) end }
dofile('modules/custom/lua/casket_tweaks.lua')
dofile('modules/custom/late/casket_take_all.lua')

-- item names as the server has them, and Tetra Master's card (lua/tetramaster.lua) as a counter
local names = { [700] = 'bronze_sword', [701] = 'leather_vest', [900] = 'handful_of_stone_arrowheads', [4112] = 'potion',
    [5001] = 'flask_of_eye_drops', [5002] = 'pot_of_silent_oil',
    [801] = 'handful_of_darksteel_bolt_heads', [802] = 'handful_of_darksteel_bolt_heads',
    [803] = 'handful_of_darksteel_bolt_tails', [804] = 'handful_of_platinum_arrowheads_x' }
GetReadOnlyItem = function(id) if names[id] then return { getName = function() return names[id] end } end end
local cards = 0
xi.caskets.rollCard = function(_, npc)
    if npc.vars['[caskets]SPAWNSTATUS'] == 2 and npc.vars['TM_ROLLED'] ~= 1 then
        npc.vars['TM_ROLLED'] = 1
        cards = cards + 1
    end
end
local touch = function(p, n) return chain['xi.caskets.onTrigger'](p, n) end

local function chest(vars)
    local n = { vars = { ['[caskets]SPAWNSTATUS'] = 1, ['[caskets]PARTYID'] = 1, ['[caskets]SPAWNTIME'] = 50 }, gone = false }
    for k, v in pairs(vars) do n.vars['[caskets]' .. k] = v end
    n.getID = function() return 77 end
    n.getLocalVar = function(_, k) return n.vars[k] or 0 end
    n.setLocalVar = function(_, k, v) n.vars[k] = v end
    n.entityAnimationPacket = function() n.gone = true end
    n.timer = function() end
    for _, f in ipairs({ 'setAnimationSub', 'setUntargetable', 'clearTimerQueue' }) do n[f] = function() end end
    GetNPCByID = function() return n end
    return n
end

local function person(free)
    local p = { bag = {}, trove = {}, temps = {}, pool = {}, gil = 0, free = free or 10, far = 2, said = {}, lines = {} }
    p.getLeaderID = function() return 1 end
    p.getZoneID = function() return 172 end
    p.getAlliance = function() return { p } end
    p.messageName = function() end
    p.messageSpecial = function(_, m) p.said[#p.said + 1] = m end
    p.printToPlayer = function(_, text) p.lines[#p.lines + 1] = text end
    p.checkDistance = function() return p.far end
    p.getFreeSlotsCount = function() return p.free end
    p.addItem = function(_, id, n) if p.free == 0 then return false end p.free = p.free - 1 p.bag[id] = n return true end
    p.addTempItem = function(_, id) p.temps[id] = true return true end
    p.hasItem = function(_, id) return p.temps[id] == true end
    p.addTreasure = function(_, id) p.pool[#p.pool + 1] = id end
    p.addGil = function(_, n) p.gil = p.gil + n end
    p.timer = function(_, _, fn) fn(p) end
    p.customMenu = function(_, m) p.menu = m end
    return p
end

-- temporary items
local p, n = person(), chest({ LOOT_TYPE = 1, GIL = 300 })
touch(p, n)
check(p.menu and p.menu.title == 'Treasure casket: 2 items' and gameOpened == 0, 'the menu comes first')
check(n.vars['[caskets]SPAWNSTATUS'] == 1 and p.gil == 0, 'closing the menu leaves the casket shut and unpaid')
p.menu.options[1][2](p)
check(p.temps[5001] and p.temps[5002] and n.gone and p.gil == 300, 'take all: both items, the gil, and the casket goes')
check(cards == 1, "take all: Tetra Master's card is rolled")

-- one already held stays
p, n = person(), chest({ LOOT_TYPE = 1, GIL = 300 }); p.temps[5001] = true
touch(p, n); p.menu.options[1][2](p)
check(p.temps[5002] and not n.gone and n.vars['[caskets]TEMP1'] == 5001 and n.vars['[caskets]TEMP2'] == 0, 'a temporary item you hold stays inside')
check(p.said[1] == 4 and p.lines[1] == 'Still in the casket, because you already carry one: Flask of eye drops.', 'and the player is told which, and why')
touch(p, n); p.menu.options[1][2](p)
check(p.gil == 300, 'the gil is paid once')

-- real items, bulk ones by the 33, a potion on top
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 900, ITEM3 = 700, GIL = 100, POTION = 4116 })
touch(p, n); p.menu.options[1][2](p)
check(p.bag[900] == 33 and p.bag[700] == 1 and p.bag[4116] == 1 and n.gone, 'items by their amounts, and the potion')

-- a full bag
p, n = person(1), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700, ITEM2 = 701, POTION = 4112 })
touch(p, n); p.menu.options[1][2](p)
check(p.bag[700] == 1 and n.vars['[caskets]ITEM2'] == 701 and not n.gone and p.said[1] == 3, 'what does not fit stays inside')
check(p.pool[1] == 4112, 'the potion goes to the treasure pool then')

-- (2026-12-26) XITrove's Auto-store drops: what it takes goes there, bulk by the 33, also with a full bag
p, n = person(0), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 900, ITEM2 = 701, POTION = 4116 }); p.auto = { [900] = true, [4116] = true }
touch(p, n); p.menu.options[1][2](p)
check(p.trove[900] == 33 and p.bag[900] == nil and n.vars['[caskets]ITEM1'] == 0, 'a stored item, by its amount, with a full bag')
check(n.vars['[caskets]ITEM2'] == 701 and not n.gone and p.said[1] == 3, 'what auto-store does not take still needs room')
check(p.trove[4116] == 1 and #p.pool == 0 and p.said[2] == 5, 'the potion as well, and it is said')
p, n = person(), chest({ LOOT_TYPE = 1 }); p.auto = { [5001] = true, [5002] = true }
touch(p, n); p.menu.options[1][2](p)
check(p.temps[5001] and p.temps[5002] and next(p.trove) == nil, 'temporary items never go there')

-- choose: a list of what is inside, one pick at a time
local function labels(menu) local t = {} for i, o in ipairs(menu.options) do t[i] = o[1] end return table.concat(t, '|') end
local function bytes(menu) local b = #menu.title + 2 for _, o in ipairs(menu.options) do b = b + #o[1] + 2 end return b end
local opened, before = gameOpened, cards
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700, ITEM3 = 701, GIL = 100 })
touch(p, n); p.menu.options[2][2](p)
check(gameOpened == opened, "Choose does not open the game's own window")
check(n.vars['[caskets]SPAWNSTATUS'] == 2 and p.gil == 100 and cards == before + 1, 'Choose opens the casket: the lid, the gil, the card')
check(p.menu.title == 'Take which?' and labels(p.menu) == 'Bronze sword|Leather vest|Leave the rest' and next(p.bag) == nil, 'and lists what is inside by name')
p.menu.options[2][2](p)
check(p.bag[701] == 1 and p.bag[700] == nil and n.vars['[caskets]ITEM3'] == 0 and not n.gone, 'a pick hands over that one item')
check(labels(p.menu) == 'Bronze sword|Leave the rest', 'and the list comes back with what is left')
p.menu.options[2][2](p)
check(n.vars['[caskets]ITEM1'] == 700 and not n.gone and p.bag[700] == nil, 'leaving the rest leaves it')
p.menu = nil; touch(p, n)
check(p.menu.title == 'Treasure casket: 1 item', 'the casket asks again at the next touch')
p.menu.options[2][2](p); p.menu.options[1][2](p)
check(p.bag[700] == 1 and n.gone and p.gil == 100 and cards == before + 1, 'the last pick ends it; the gil and the card came once')

-- choose: a temporary item you already carry, and a full bag
p, n = person(), chest({ LOOT_TYPE = 1 }); p.temps[5001] = true
touch(p, n); p.menu.options[2][2](p)
check(labels(p.menu) == 'Flask of eye drops|Pot of silent oil|Leave the rest', 'temporary items are listed the same way')
p.menu.options[1][2](p)
check(p.said[1] == 4 and n.vars['[caskets]TEMP1'] == 5001 and labels(p.menu) == 'Flask of eye drops|Pot of silent oil|Leave the rest', 'one you already carry stays, and the list comes back')
p.menu.options[2][2](p)
check(p.temps[5002] and n.vars['[caskets]TEMP2'] == 0 and not n.gone and labels(p.menu) == 'Flask of eye drops|Leave the rest', 'the other one is yours')
p, n = person(0), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700 })
touch(p, n); p.menu.options[2][2](p); p.menu.options[1][2](p)
check(p.said[1] == 3 and n.vars['[caskets]ITEM1'] == 700 and not n.gone and labels(p.menu) == 'Bronze sword|Leave the rest', 'a full bag: it stays, and you are told')

-- choose: XITrove's Auto-store drops takes a pick as well, also with a full bag
p, n = person(0), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 900, ITEM2 = 701 }); p.auto = { [900] = true }
touch(p, n); p.menu.options[2][2](p); p.menu.options[1][2](p)
check(p.trove[900] == 33 and p.bag[900] == nil and n.vars['[caskets]ITEM1'] == 0 and #p.said == 0, 'a stored pick, by its amount, with a full bag')
check(labels(p.menu) == 'Leather vest|Leave the rest', 'and the list comes back without it')
p.menu.options[1][2](p)
check(p.said[1] == 3 and n.vars['[caskets]ITEM2'] == 701 and not n.gone, 'what auto-store does not take still needs room')

-- choose: the party, the distance, a casket that is gone
for _, mode in ipairs({ 1, 2 }) do
    p, n = person(0), chest({ LOOT_TYPE = 1, ITEMS_SET = 1, TEMP1 = 5001 })
    local attempts = 0
    p.addTempItem = function(_, id)
        attempts = attempts + 1
        if attempts == 1 then return false end
        p.temps[id] = true
        return true
    end
    touch(p, n)
    p.menu.options[mode][2](p)
    if mode == 2 then p.menu.options[1][2](p) end
    check(p.said[1] == 3 and not n.gone and n.vars['[caskets]TEMP1'] == 5001,
        'temporary refusal is visible and retained, mode ' .. mode)
    touch(p, n)
    p.menu.options[1][2](p)
    check(attempts == 2 and p.temps[5001] and n.gone, 'temporary retry grants once, mode ' .. mode)
end

p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700, ITEM2 = 701 })
touch(p, n); p.menu.options[2][2](p); n.vars['[caskets]ITEM1'] = 0; p.menu.options[1][2](p)
check(p.bag[700] == nil and p.bag[701] == nil and labels(p.menu) == 'Leather vest|Leave the rest', 'what a party member took meanwhile is not given twice')
n.vars['[caskets]ITEM2'] = 0; p.menu.options[1][2](p)
check(p.bag[701] == nil and n.gone, 'and an emptied casket goes')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700 })
touch(p, n); p.menu.options[2][2](p); p.far = 30; p.menu.options[1][2](p)
check(p.bag[700] == nil and p.lines[#p.lines] == 'The casket is no longer within reach.', 'a pick from across the area')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700 })
touch(p, n); p.menu.options[2][2](p); n.vars['[caskets]SPAWNTIME'] = 99; p.menu.options[1][2](p)
check(p.bag[700] == nil, 'a pick from a casket that has been replaced')

-- choose: the labels
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 4112, ITEM2 = 4112, ITEM4 = 9999 })
touch(p, n); p.menu.options[2][2](p)
check(labels(p.menu) == 'Potion|Potion (2)|Item 9999|Leave the rest', 'two of the same get a number, an unknown item its id')
p.menu.options[2][2](p)
check(n.vars['[caskets]ITEM1'] == 4112 and n.vars['[caskets]ITEM2'] == 0 and labels(p.menu) == 'Potion|Item 9999|Leave the rest', 'the numbered one is the second slot')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 801, ITEM2 = 802, ITEM3 = 803, ITEM4 = 804 })
touch(p, n); p.menu.options[2][2](p)
do
    local seen, same = {}, false
    for _, o in ipairs(p.menu.options) do same = same or seen[o[1]] ~= nil seen[o[1]] = true end
    check(bytes(p.menu) <= 148 and not same and #p.menu.options == 5, 'four long names fit one packet (' .. bytes(p.menu) .. ' bytes) and stay apart: ' .. labels(p.menu))
end
p.menu.options[2][2](p)
check(p.bag[802] == 1 and p.bag[801] == nil, 'a shortened label still takes its own slot')

-- the refusals
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700 })
touch(p, n); n.vars['[caskets]SPAWNTIME'] = 99; p.menu.options[1][2](p)
check(p.bag[700] == nil, 'a new casket in its place is not emptied by the old menu')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700 })
touch(p, n); p.far = 30; p.menu.options[1][2](p)
check(p.bag[700] == nil, 'not from across the area')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700, LOCKED = 1 }); touch(p, n)
check(p.menu == nil, 'a locked casket keeps its lock')
p, n = person(), chest({ LOOT_TYPE = 2, ITEMS_SET = 1, ITEM1 = 700, PARTYID = 9 }); touch(p, n)
check(p.menu == nil, "another party's casket")

-- the potion's odds and size
roll = 0.099
check(xi.caskets.rollPotion(10) == 4112 and xi.caskets.rollPotion(25) == 4112, 'low: Potion')
check(xi.caskets.rollPotion(26) == 4116 and xi.caskets.rollPotion(50) == 4116, 'middle: Hi-Potion')
check(xi.caskets.rollPotion(75) == 4120 and xi.caskets.rollPotion(120) == 4120, 'high: X-Potion')
roll = 0.10
check(xi.caskets.rollPotion(75) == 0, '9 in 10: none')

print(string.format('%d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
