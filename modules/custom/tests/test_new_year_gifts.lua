-- Stand-in test for modules/custom/lua/new_year_gifts.lua (phase 2: the children, the Battledore, the Hoary Spire)
-- (run from a scratch copy of the server dir: luajit test_new_year_gifts.lua <server dir>)
local server = arg[1] or '.'
package.path = server .. '/?.lua;' .. package.path
local checks, failed = 0, 0
local function ok(cond, what)
    checks = checks + 1
    if not cond then
        failed = failed + 1
        print('FAIL: ' .. what)
    end
end

local realRandom = math.random
math.random = function(a, b) return a end

xi = {
    msg = { channel = { NS_SAY = 13, SYSTEM_3 = 29 } },
    module = {},
    server = { onServerStart = function() end },
    slot = { MAIN = 0 },
}
xi.newYear = { state = { active = true } }

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, t, fn) overrides[t] = fn end } end
    return true
end
xi.module.registerCommand = function() end
local function call(target, ...)
    local fn = overrides[target]
    setfenv(fn, setmetatable({ super = function() end }, { __index = _G }))
    return fn(...)
end

package.preload['scripts/globals/npc_util'] = function()
    npcUtil = { giveItem = function(player, items)
        if player.full then return false end
        local list = type(items) == 'number' and { { items, 1 } } or items
        for _, it in ipairs(list) do
            player.inv[it[1]] = (player.inv[it[1]] or 0) + it[2]
        end
        return true
    end }
    return true
end

-- the game's own interaction entry points (what the wrapper hands on)
local handedOn = {}
InteractionGlobal = {
    onTrigger = function(player, npc) table.insert(handedOn, 'trigger:' .. npc:getID()); return 0 end,
    onTrade   = function(player, npc, trade) table.insert(handedOn, 'trade:' .. npc:getID()) end,
}

local m = dofile(server .. '/modules/custom/lua/new_year_gifts.lua')
local G = xi.newYear.gifts
ok(m and m.name == 'new_year_gifts', 'the module loads')
call('xi.server.onServerStart')
ok(InteractionGlobal.newYearWrapped == true, 'the interaction entry points are wrapped at server start')
local wrappedTrigger = InteractionGlobal.onTrigger
call('xi.server.onServerStart')
ok(InteractionGlobal.onTrigger == wrappedTrigger, 'wrapped only once')

local function npc(id) return { getID = function() return id end } end
local JEAN, BUNTA, PYRU, DIL, OTHER = npc(17723672), npc(17739969), npc(17760469), npc(17698837), npc(17723999)

local function newPlayer()
    local p = { inv = {}, said = {}, menus = {}, equip = 0, confirmed = false }
    function p:hasItem(id, loc) return (self.inv[id] or 0) > 0 end
    function p:delItem(id, n) self.inv[id] = (self.inv[id] or 0) - n; if self.inv[id] <= 0 then self.inv[id] = nil end; return true end
    function p:printToPlayer(text, ch, who) table.insert(self.said, (who and (who .. ': ') or '') .. text) end
    function p:customMenu(t) table.insert(self.menus, t) end
    function p:getEquipID(slot) return self.equip end
    function p:confirmTrade() self.confirmed = true; return true end
    return p
end
local function said(p, needle)
    for _, s in ipairs(p.said) do if s:find(needle, 1, true) then return true end end
    return false
end
local function newTrade(items, gil)
    local t = { items = items, gil = gil or 0, confirmed = {} }
    function t:getItemQty(id) return self.items[id] or 0 end
    function t:getSlotCount() local n = 0 for _ in pairs(self.items) do n = n + 1 end return n end
    function t:getGil() return self.gil end
    function t:confirmItem(id, n) self.confirmed[id] = n; return true end
    return t
end

-- children: talk and trade
local p = newPlayer()
InteractionGlobal.onTrigger(p, JEAN)
ok(said(p, 'Jeanparmand: Happy New Year!'), 'Jeanparmand talks about the New Year')
ok(#handedOn == 0, 'and the usual script is not run')

p.inv[4176] = 1
InteractionGlobal.onTrade(p, BUNTA, newTrade({ [4176] = 1 }))
ok(#p.menus == 1 and p.menus[1].title:find('Bunta', 1, true), 'trading a New Year\'s Gift to Bunta opens the choice')
ok(not p.confirmed, 'the trade itself takes nothing')
local menu = p.menus[1]
ok(#menu.options == 3, 'three answers')

-- something from my pocket: the Battledore, the gift used up
menu.options[1][2](p)
ok(p.inv[18846] == 1, 'something from my pocket: a Battledore')
ok(p.inv[4176] == nil, 'and the gift is used up')
ok(said(p, 'airship to Windurst'), 'Bunta points you at the airship')

-- again with a Battledore: a firework
p.inv[4177] = 1
InteractionGlobal.onTrade(p, PYRU, newTrade({ [4177] = 1 }))
p.menus[2].options[1][2](p)
ok(p.inv[4215] == 1 and p.inv[18846] == 1, 'with a Battledore already: a firework instead')
ok(p.inv[4177] == nil, 'the gift is used up')

-- happy new year: the gift goes, nothing comes back
p.inv[4178] = 1
InteractionGlobal.onTrade(p, JEAN, newTrade({ [4178] = 1 }))
p.menus[3].options[2][2](p)
ok(p.inv[4178] == nil and said(p, 'For me? Thank you!'), 'Happy New Year: the gift is used up, a thank you')

-- not now: nothing changes
p.inv[4176] = 1
InteractionGlobal.onTrade(p, JEAN, newTrade({ [4176] = 1 }))
p.menus[4].options[3][2](p)
ok(p.inv[4176] == 1, 'not now: the gift stays')

-- the gift gone before answering
local p2 = newPlayer()
p2.inv[4176] = 1
InteractionGlobal.onTrade(p2, JEAN, newTrade({ [4176] = 1 }))
p2.inv[4176] = nil
p2.menus[1].options[1][2](p2)
ok(p2.inv[18846] == nil and said(p2, 'Where did the present go'), 'no gift in the bag at the answer: nothing given')

-- a full bag: the gift comes back
local p3 = newPlayer()
p3.inv[4176] = 1
InteractionGlobal.onTrade(p3, BUNTA, newTrade({ [4176] = 1 }))
p3.full = true
p3.menus[1].options[1][2](p3)
ok(said(p3, 'too full'), 'no room: the child says so')
p3.full = false

-- a trade without a gift goes to the usual script
handedOn = {}
InteractionGlobal.onTrade(p, JEAN, newTrade({ [4096] = 1 }))
ok(handedOn[1] == 'trade:17723672', 'a trade without a gift is handed on')

-- Dilauriome
local d = newPlayer()
handedOn = {}
InteractionGlobal.onTrigger(d, DIL)
ok(handedOn[1] == 'trigger:17698837', 'without the Battledore: his usual lines')
d.equip = 18846
InteractionGlobal.onTrigger(d, DIL)
ok(said(d, 'Bast Parchment and two jars of Black Ink'), 'wearing the Battledore: he asks for parchment and ink')

d.equip = 0
InteractionGlobal.onTrade(d, DIL, newTrade({ [1134] = 1, [929] = 2 }))
ok(not d.confirmed and said(d, 'What would I paint'), 'the materials without the Battledore: nothing taken')

d.equip = 18846
InteractionGlobal.onTrade(d, DIL, newTrade({ [1134] = 1, [929] = 1 }))
ok(not d.confirmed and said(d, 'nothing more and nothing less'), 'the wrong amounts: nothing taken')
InteractionGlobal.onTrade(d, DIL, newTrade({ [1134] = 1, [929] = 2, [4096] = 1 }))
ok(not d.confirmed, 'something extra: nothing taken')

local t = newTrade({ [1134] = 1, [929] = 2 })
InteractionGlobal.onTrade(d, DIL, t)
ok(d.confirmed and t.confirmed[1134] == 1 and t.confirmed[929] == 2, 'the right trade: parchment and ink taken')
ok(d.inv[192] == 1 and said(d, 'Hoary Spire'), 'the Hoary Spire')

d.confirmed = false
InteractionGlobal.onTrade(d, DIL, newTrade({ [1134] = 1, [929] = 2 }))
ok(not d.confirmed and said(d, 'One is all a wall needs'), 'a second time: he keeps his materials')
InteractionGlobal.onTrigger(d, DIL)
ok(said(d, 'already hangs in your Mog House'), 'talking with one already: he says so')

-- other NPCs and other trades are untouched
handedOn = {}
InteractionGlobal.onTrigger(p, OTHER)
InteractionGlobal.onTrade(p, OTHER, newTrade({ [4176] = 1 }))
ok(#handedOn == 2, 'other NPCs: handed on')

-- outside the New Year: everything handed on
xi.newYear.state.active = false
handedOn = {}
local p4 = newPlayer()
p4.inv[4176] = 1
InteractionGlobal.onTrigger(p4, JEAN)
InteractionGlobal.onTrade(p4, JEAN, newTrade({ [4176] = 1 }))
p4.equip = 18846
InteractionGlobal.onTrigger(p4, DIL)
ok(#handedOn == 3 and #p4.menus == 0, 'outside the New Year: their usual scripts')

-- an error in a handler hands on instead of breaking the click
xi.newYear.state.active = true
local realHandle = G.handleTrigger
G.handleTrigger = function() error('boom') end
handedOn = {}
local realPrint = print
print = function() end
InteractionGlobal.onTrigger(p, JEAN)
print = realPrint
ok(handedOn[1] == 'trigger:17723672', 'an error: the usual script runs')
G.handleTrigger = realHandle

print(string.format('%d checks, %d failed', checks, failed))
os.exit(failed == 0 and 0 or 1)
