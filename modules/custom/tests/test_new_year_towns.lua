-- Stand-in test for modules/custom/lua/new_year_towns.lua (phase 4: stall, Ake and Ome, Chacharoon, Macchi)
-- and scripts/items/new_years_pouch.lua
-- (run from a scratch copy of the server dir: luajit test_new_year_towns.lua <server dir>)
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

local rolls = {}
math.random = function(a, b)
    local r = table.remove(rolls, 1)
    if a == nil then return r or 0.99 end
    return r or a
end

xi = {
    msg = { channel = { NS_SAY = 13, SYSTEM_3 = 29 }, basic = { ITEM_UNABLE_TO_USE = 56 } },
    module = {},
    server = { onServerStart = function() end },
}
local animal = 'sheep'
xi.newYear = { state = { active = true }, animal = function() return { key = animal } end, eventYear = function() return 2027 end }

local mountsGiven = {}
xi.xifoMounts = {
    owned = {},
    has = function(player, mnt) return xi.xifoMounts.owned[mnt] == true end,
    earn = function(player, source, mnt, why)
        if xi.xifoMounts.owned[mnt] then return false end
        xi.xifoMounts.owned[mnt] = true
        table.insert(mountsGiven, { source = source, mount = mnt })
        return true
    end,
}
local shops = {}
xi.shop = { general = function(player, stock) table.insert(shops, stock) end }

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
    npcUtil = { giveItem = function(player, id)
        if player.full then return false end
        player.inv[id] = (player.inv[id] or 0) + 1
        return true
    end }
    return true
end

local handedOn = {}
InteractionGlobal = {
    onTrigger = function(player, npc) table.insert(handedOn, 'trigger:' .. npc:getID()); return 0 end,
    onTrade   = function(player, npc, trade) table.insert(handedOn, 'trade:' .. npc:getID()) end,
}

local m = dofile(server .. '/modules/custom/lua/new_year_towns.lua')
local T = xi.newYear.towns
ok(m and m.name == 'new_year_towns', 'the module loads')
call('xi.server.onServerStart')
ok(InteractionGlobal.newYearTownsWrapped, 'clicks and trades are wrapped at server start')
ok(type(xi.newYear.creatureHooks) == 'table' and #xi.newYear.creatureHooks == 1, 'the creature hook is registered')

local function npc(id, name) return { getID = function() return id end, getPacketName = function() return name or 'x' end } end
local function newPlayer(name)
    local p = { name = name or 'Hurami', inv = {}, said = {}, menus = {}, vars = {}, gil = 0, added = {} }
    function p:getName() return self.name end
    function p:hasItem(id) return (self.inv[id] or 0) > 0 end
    function p:printToPlayer(text, ch, who) table.insert(self.said, (who and (who .. ': ') or '') .. text) end
    function p:customMenu(t) table.insert(self.menus, t) end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:tradeComplete() self.completed = true; return true end
    function p:confirmTrade() self.confirmed = true; return true end
    function p:addItem(t) if self.full then return nil end table.insert(self.added, t); return {} end
    function p:addGil(n) self.gil = self.gil + n end
    return p
end
local function said(p, needle)
    for _, s in ipairs(p.said) do if s:find(needle, 1, true) then return true end end
    return false
end
local function newTrade(items, gil)
    local t = { items = items or {}, gil = gil or 0, confirmed = {} }
    function t:getItemQty(id) return self.items[id] or 0 end
    function t:getSlotCount() local n = 0 for _ in pairs(self.items) do n = n + 1 end if self.gil > 0 then n = n + 1 end return n end
    function t:getGil() return self.gil end
    function t:confirmItem(id, n) self.confirmed[id] = n; return true end
    return t
end

-- the stall
local stock = T.stock()
ok(#stock == 12, 'the stall: 7 fireworks, the Kadomatsu, 3 Snowmen and the Snowman Cap')
local prices = {}
for _, s in ipairs(stock) do prices[s[1]] = s[2] end
ok(prices[87] == 10000 and prices[176] == 10000 and prices[4215] == 440, 'the 2010 stall prices')
xi.newYear.LATER = false
ok(#T.stock() == 11, 'era only: no Snowman Cap')
xi.newYear.LATER = nil

local p = newPlayer()
local talkedCards = false
T.moogleMenu(p, npc(1), function() talkedCards = true end)
ok(#p.menus == 1 and #p.menus[1].options == 2, 'the card moogle offers the stall or the cards')
p.menus[1].options[1][2](p)
ok(#shops == 1 and #shops[1] == 12, 'browse: the stall opens')
p.menus[1].options[2][2](p)
ok(talkedCards, 'the cards: the card talk')

-- Ake and Ome
handedOn = {}
local a = newPlayer()
InteractionGlobal.onTrigger(a, npc(17723674))
ok(said(a, 'Ake: Akemashite'), 'Ake greets you')
ok(a.inv[8736] == 1 and a.vars['[NewYear]AkeOme'] == 2027, 'an Ake-Ome Spirit, once a New Year')
InteractionGlobal.onTrigger(a, npc(17744060))
ok(said(a, 'Ome: ...omedetou'), 'Ome answers')
ok(a.inv[8736] == 1, 'not twice in one New Year')
ok(#handedOn == 0, 'their usual scripts are not run')
local full = newPlayer()
full.full = true
InteractionGlobal.onTrigger(full, npc(17760470))
ok(full.vars['[NewYear]AkeOme'] == nil, 'a full bag: no spirit, it can be had later')

-- Chacharoon
local c = newPlayer('Hurami')
InteractionGlobal.onTrigger(c, npc(17772785))
ok(said(c, 'New Year\'s Pouch'), 'Chacharoon explains the pouch')
InteractionGlobal.onTrade(c, npc(17772785), newTrade({}, 25000))
ok(c.completed and #c.added == 1, 'gil: a pouch')
local pouch = c.added[1]
ok(pouch.id == 6536 and pouch.signature == 'Hurami', 'signed with your name')
ok(T.pouchAmount(pouch.exdata) == 25000, 'holding the gil')
local c2 = newPlayer()
InteractionGlobal.onTrade(c2, npc(17772785), newTrade({}, 100001))
ok(not c2.completed and said(c2, 'Between 1 and 100,000'), 'over 100,000: nothing taken')
InteractionGlobal.onTrade(c2, npc(17772785), newTrade({ [4096] = 1 }, 0))
ok(not c2.completed and said(c2, 'Gil only'), 'items: nothing taken')
local c3 = newPlayer()
c3.full = true
InteractionGlobal.onTrade(c3, npc(17772785), newTrade({}, 500))
ok(c3.gil == 500 and said(c3, 'too full'), 'a full bag: the gil comes back')
ok(T.pouchAmount(T.pouchExdata(99999)) == 99999 and T.pouchAmount(T.pouchExdata(1)) == 1, 'the amount survives the bytes')

-- the pouch item
local P = dofile(server .. '/scripts/items/new_years_pouch.lua')
local function pouchItem(sig, amount)
    local raw = T.pouchExdata(amount)
    return { getSignature = function() return sig end, getExDataRaw = function() return raw end }
end
local maker = newPlayer('Hurami')
ok(P.onItemCheck(maker, pouchItem('Hurami', 500)) == 56, 'the maker can\'t open it')
local alt = newPlayer('Valoredge')
ok(P.onItemCheck(alt, pouchItem('Hurami', 500)) == 0, 'another character can')
P.onItemUse(alt, alt, pouchItem('Hurami', 500))
ok(alt.gil == 500 and said(alt, '500 gil'), 'opening it gives the gil')
ok(P.onItemCheck(alt, pouchItem('Hurami', 0)) == 56, 'an empty pouch can\'t be opened')

-- Macchi Gazlitah: only in an Ox year, only with cowbells
handedOn = {}
local mc = newPlayer()
InteractionGlobal.onTrade(mc, npc(17772598), newTrade({ [4091] = 1, [4092] = 1, [4093] = 1 }))
ok(handedOn[1] == 'trade:17772598', 'not an Ox year: her usual trades')
animal = 'ox'
handedOn = {}
InteractionGlobal.onTrade(mc, npc(17772598), newTrade({ [4366] = 1 }))
ok(handedOn[1] == 'trade:17772598', 'no cowbell: her usual trades')
InteractionGlobal.onTrade(mc, npc(17772598), newTrade({ [4091] = 1, [4092] = 1 }))
ok(not mc.confirmed and said(mc, 'all three'), 'two bells: she wants all three')
InteractionGlobal.onTrade(mc, npc(17772598), newTrade({ [4091] = 1, [4092] = 1, [4093] = 1 }))
ok(mc.confirmed and mountsGiven[1] and mountsGiven[1].mount == 29, 'all three: the Buffalo mount')
mc.confirmed = false
InteractionGlobal.onTrade(mc, npc(17772598), newTrade({ [4091] = 1, [4092] = 1, [4093] = 1 }))
ok(not mc.confirmed and said(mc, 'already ride'), 'already have it: bells kept')

-- creature hooks: Ox cowbells, Horse Alicorn
local hook = xi.newYear.creatureHooks[1]
local h = newPlayer()
rolls = { 0.01 }
ok(hook(h, npc(1, 'Felific Buffalo'), 'ox') == true and h.inv[4091] == 1, 'an Ox trade: sometimes a cowbell')
rolls = { 0.01 }
hook(h, npc(1, 'Felific Buffalo'), 'ox')
ok(h.inv[4092] == 1, 'the next one you lack')
rolls = { 0.9 }
ok(hook(h, npc(1, 'Felific Buffalo'), 'ox') == false, 'usually nothing extra')
rolls = { 0.001 }
ok(hook(h, npc(1, 'Mirthful Ixion'), 'horse') == false, 'the Ixion gives no Alicorn')
rolls = { 0.001 }
ok(hook(h, npc(1, 'Gleeful Alicorn'), 'horse') == true and xi.xifoMounts.owned[38], 'the Gleeful Alicorn: very rarely the Alicorn mount')
rolls = { 0.001 }
ok(hook(h, npc(1, 'Gleeful Alicorn'), 'horse') == false, 'only once')
ok(hook(h, npc(1, 'Fortune Ram'), 'sheep') == false, 'other years: nothing extra')

-- outside the New Year: all handed on
xi.newYear.state.active = false
handedOn = {}
local o = newPlayer()
InteractionGlobal.onTrigger(o, npc(17723674))
InteractionGlobal.onTrigger(o, npc(17772785))
InteractionGlobal.onTrade(o, npc(17772785), newTrade({}, 500))
ok(#handedOn == 3 and o.inv[8736] == nil and not o.completed, 'outside the New Year: their usual scripts')

print(string.format('%d checks, %d failed', checks, failed))
os.exit(failed == 0 and 0 or 1)
