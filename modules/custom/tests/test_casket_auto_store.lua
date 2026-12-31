-- luajit modules/custom/tests/test_casket_auto_store.lua   (from the server folder)
-- (2026-12-26) "Choose" on a treasure casket: the game's own scripts/globals/caskets.lua hands an item to XITrove when the
-- opener's Auto-store drops takes it (XiTroveLoot), and to the inventory otherwise. Runs the real file on stand-ins.
local pass, fail = 0, 0
local function check(ok, what) if ok then pass = pass + 1 else fail = fail + 1 print('FAIL: ' .. what) end end

package.loaded['scripts/globals/casket_loot'] = true
package.loaded['scripts/globals/roe'] = true
bit = bit or require('bit')
set = function(t) local r = {} for _, v in pairs(t) do r[v] = true end return r end
local names = { __index = function(_, k) return k end }
xi = { item = setmetatable({ HANDFUL_OF_STONE_ARROWHEADS = 900 }, names), zone = setmetatable({}, names), status = { DISAPPEAR = 2 },
    animationString = { STATUS_DISAPPEAR = 'kesu' }, inv = { TEMP_ITEMS = 3 } }
zones = { [172] = { text = { PLAYER_OBTAINS_TEMP_ITEM = 100, PLAYER_OBTAINS_ITEM = 2, ITEM_CANNOT_BE_OBTAINED = 3, UNABLE_TO_OBTAIN_ITEM = 4 } } }
dofile('scripts/globals/caskets.lua')

local OBTAIN, REFUSE = 1, 2
local function chest(vars)
    local n = { vars = { ['[caskets]SPAWNSTATUS'] = 2, ['[caskets]LOOT_TYPE'] = 2 }, gone = false }
    for k, v in pairs(vars) do n.vars['[caskets]' .. k] = v end
    n.getLocalVar = function(_, k) return n.vars[k] or 0 end
    n.setLocalVar = function(_, k, v) n.vars[k] = v end
    n.entityAnimationPacket = function() n.gone = true end
    for _, f in ipairs({ 'timer', 'setAnimationSub', 'setUntargetable', 'clearTimerQueue', 'setStatus' }) do n[f] = function() end end
    return n
end

local function person(free, n)
    local p = { bag = {}, free = free, said = {}, named = {} }
    p.getZoneID = function() return 172 end
    p.getEventTarget = function() return n end
    p.getAlliance = function() return { p } end
    p.messageName = function(_, m, _, id) p.named[#p.named + 1] = m .. ':' .. id end
    p.messageSpecial = function(_, m) p.said[#p.said + 1] = m end
    p.getFreeSlotsCount = function() return p.free end
    p.addItem = function(_, id, q) p.free = p.free - 1 p.bag[id] = q return true end
    return p
end

local function choose(p, n, slot, what) xi.caskets.onEventFinish(p, 1000, slot + bit.lshift(what or OBTAIN, 16), n) end

-- without the module (XITrove off): the inventory
local n = chest({ ITEM1 = 900, ITEM2 = 701 })
local p = person(5, n)
choose(p, n, 1)
check(p.bag[900] == 33 and n.vars['[caskets]ITEM1'] == 0 and not n.gone, 'no XITrove: the inventory, by the 33')

-- the choice takes 900 and not 701
local asked, takes = {}, { [900] = true }
XiTroveLoot = function(_, id, q) asked[#asked + 1] = id .. 'x' .. q return takes[id] == true end
n = chest({ ITEM1 = 900, ITEM2 = 701 })
p = person(0, n)
choose(p, n, 1, REFUSE)
check(#asked == 0 and n.vars['[caskets]ITEM1'] == 900, 'refusing an item stores nothing')
choose(p, n, 1)
check(asked[1] == '900x33' and p.bag[900] == nil and n.vars['[caskets]ITEM1'] == 0, 'stored by the 33, with a full bag')
check(p.named[1] == '2:900' and #p.said == 0 and not n.gone, 'the usual message, and the casket stays for the rest')
choose(p, n, 1)
check(#asked == 1 and p.said[1] == 4, 'not a second time')
choose(p, n, 2)
check(n.vars['[caskets]ITEM2'] == 701 and p.said[2] == 3, 'what auto-store does not take still needs room')
p.free = 1
choose(p, n, 2)
check(p.bag[701] == 1 and n.gone, 'and goes to the inventory; the empty casket leaves')

-- the last item stored
n = chest({ ITEM3 = 900 })
p = person(0, n)
choose(p, n, 3)
check(n.gone, 'the casket leaves when the last item was stored')

-- A late finish may have no target. Only explicit Obtain can commit a slot.
do
    n = chest({ ITEM1 = 900 })
    p = person(0, n)
    local seen = #asked
    choose(p, n, 1, 3)
    check(#asked == seen and n.vars['[caskets]ITEM1'] == 900, 'unknown choice never takes a reward')
    p.getEventTarget = function() return nil end
    check(pcall(choose, p, n, 1) and #asked == seen, 'late finish without a chest')
end

-- Once a grant succeeded, a failure delivering the party announcement must not make it repeatable.
for _, store in ipairs({ true, false }) do
    local item = store and 900 or 701
    n = chest({ ITEM1 = item, ITEM2 = 702 })
    p = person(2, n)
    local named, seen = p.messageName, #asked
    p.messageName = function() error('party left') end
    pcall(choose, p, n, 1)
    p.messageName = named
    choose(p, n, 1)
    check(#asked == seen + 1 and p.free == (store and 2 or 1), 'no duplicate after a party message error')
end

n = chest({ LOOT_TYPE = 1, TEMP1 = 5001, TEMP2 = 5002 })
p = person(0, n)
p.hasItem = function() return false end
p.addTempItem = function() return false end
choose(p, n, 1)
check(n.vars['[caskets]TEMP1'] == 5001 and p.said[1] == 3, 'failed temporary grant leaves an explicit retry')
local tempCount = 0
p.addTempItem = function() tempCount = tempCount + 1 return true end
p.messageName = function() error('party left') end
pcall(choose, p, n, 1)
pcall(choose, p, n, 1)
check(tempCount == 1 and n.vars['[caskets]TEMP1'] == 0, 'only one temporary grant survives announcement failure')

print(string.format('%d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
