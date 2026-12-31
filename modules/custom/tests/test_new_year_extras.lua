-- Stand-in test for New Year phase 6: modules/custom/lua/new_year_extras.lua (Snake tokens, town decorations),
-- Chacharoon's key and voucher (new_year_towns.lua) and the item scripts (New Year's Gift, Lamia Powder, Peiste Conc.)
-- (run from a scratch copy of the server dir: luajit test_new_year_extras.lua <server dir>)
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
    if r ~= nil then return math.max(a, math.min(b or a, r)) end
    return a
end

xi = {
    msg = { channel = { NS_SAY = 13, SYSTEM_3 = 29 }, basic = { ITEM_UNABLE_TO_USE = 56, CANT_BE_USED_IN_AREA = 316 } },
    module = { registerCommand = function() end },
    server = { onServerStart = function() end },
    status = { NORMAL = 0, DISAPPEAR = 2 },
    zone = { SOUTHERN_SAN_DORIA = 230, NORTHERN_SAN_DORIA = 231, BASTOK_MINES = 234, BASTOK_MARKETS = 235,
             WINDURST_WATERS = 238, WINDURST_WOODS = 241 },
    effect = { FISHING_IMAGERY = 210, COSTUME = 127 },
    zoneMisc = { COSTUME = 32 },
}
xi.zones = {}
for _, n in ipairs({ 'Southern_San_dOria', 'Northern_San_dOria', 'Bastok_Mines', 'Bastok_Markets', 'Windurst_Waters', 'Windurst_Woods' }) do
    xi.zones[n] = { Zone = { onInitialize = function() end } }
end

local listeners = {}
local animal = 'snake'
xi.newYear = {
    state = { active = true },
    animal = function() return { key = animal } end,
    eventYear = function() return 2027 end,
    onChange = function(fn) table.insert(listeners, fn) end,
}
local N = xi.newYear

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, t, fn) overrides[t] = fn end } end
    return true
end
local function call(target, ...)
    local fn = overrides[target]
    setfenv(fn, setmetatable({ super = function() end }, { __index = _G }))
    return fn(...)
end

package.preload['scripts/globals/npc_util'] = function()
    npcUtil = { giveItem = function(player, items)
        if player.full then return false end
        if type(items) == 'number' then items = { { items, 1 } } end
        for _, v in ipairs(items) do
            local id, qty = v, 1
            if type(v) == 'table' then id, qty = v[1], v[2] end
            player.inv[id] = (player.inv[id] or 0) + qty
        end
        return true
    end }
    return true
end

-- stand-in hidden decoration sets
package.preload['modules/custom/lua/doll_festival_spots'] = function()
    return {
        [231] = {
            { model = 1245, seen = 'Starlight Celebration', ids = { 101, 102 } },
            { model = 1293, seen = '', ids = { 111, 112, 113 } },
            { model = 2959, seen = '', ids = { 121 } },
        },
        [238] = { { model = 960, seen = '', ids = { 201 } } },
    }
end

local npcs = {}
function GetNPCByID(id)
    if not rawget(npcs, id) then
        rawset(npcs, id, { id = id, status = 2, x = id, z = 0 })
        local n = rawget(npcs, id)
        function n:setStatus(s) self.status = s end
        function n:getXPos() return self.x end
        function n:getZPos() return self.z end
    end
    return rawget(npcs, id)
end
setmetatable(npcs, { __index = function(t, k) return GetNPCByID(k) end })

local function newPlayer(zone, name)
    local p = { zone = zone, inv = {}, vars = {}, said = {}, name = name or 'Hurami', effects = {} }
    function p:getZoneID() return self.zone end
    function p:getName() return self.name end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:printToPlayer(text) table.insert(self.said, text) end
    function p:checkDistance(npc) return math.abs(npc.x - 100) end
    function p:hasStatusEffect(e) return self.effects[e] ~= nil end
    function p:addStatusEffect(e, t) self.effects[e] = t end
    function p:canUseMisc() return not self.noCostume end
    return p
end
local function lastSaid(p) return p.said[#p.said] or '' end
local function npc(name) return { getPacketName = function() return name end } end

local MARKS = '/tmp/ny_extras_marks.lua'
os.remove(MARKS)

local m = dofile(server .. '/modules/custom/lua/new_year_extras.lua')
local X = N.extras
ok(m and m.name == 'new_year_extras', 'the module loads')
X.MARKS_FILE = MARKS
package.path = '/tmp/?.lua;' .. package.path
X.MARKS_MODULE = 'ny_extras_marks'
ok(#N.creatureHooks == 1, 'the Snake token hook is registered')
ok(N.extraCommands.peek ~= nil, '!newyear peek is registered')

-----------------------------------
-- Snake tokens
-----------------------------------
local p = newPlayer(102)
local hook = N.creatureHooks[1]
ok(hook(p, npc('Fortuitous Leviathan'), 'snake', 795) == true and p.inv[6701] == 25, 'a Lapis Lazuli brings 25 Lamia Powder')
ok(hook(p, npc('Gleeful Gukumatz'), 'snake', 795) == true and p.inv[6702] == 25, '... and 25 Peiste Conc. from a peiste')
rolls = { 0.1, 7 }
ok(hook(p, npc('Celebratory Kukulkan'), 'snake', 4096) == true and p.inv[6702] == 32, 'sometimes 5 to 9 tokens for an ordinary trade')
rolls = { 0.9 }
ok(hook(p, npc('Fortuitous Leviathan'), 'snake', 4096) == false and p.inv[6701] == 25, 'mostly the usual buff or prize')
ok(hook(p, npc('Mirthful Ixion'), 'horse', 795) == false, 'only the Snake family')
N.LATER = false
ok(hook(p, npc('Fortuitous Leviathan'), 'snake', 795) == false, 'era only: no tokens')
N.LATER = nil
p.full = true
ok(hook(p, npc('Fortuitous Leviathan'), 'snake', 795) == false, 'a full bag: the usual roll instead')
p.full = nil

-----------------------------------
-- decorations
-----------------------------------
local g = newPlayer(231)
X.peekCommand(g)
ok(g.said[1]:find("Northern San d'Oria: 3 hidden sets", 1, true), 'peek lists the hidden sets')
ok(g.said[2]:find('Starlight Celebration', 1, true), 'with what each was seen in')
X.peekCommand(g, '2')
ok(npcs[111].status == 0 and npcs[113].status == 0, 'peek shows a set')
ok(lastSaid(g):find('nearest is 11 yalms', 1, true), 'and says where the nearest one is')
X.peekCommand(g, 'hide')
ok(npcs[111].status == 2, 'hide hides it again')
X.peekCommand(g, 'on', '2')
ok(lastSaid(g):find('now a New Year decoration', 1, true), 'mark a set as the New Year\'s')
local saved = io.open(MARKS):read('*a')
ok(saved:find("[231] = { [1293] = 'on' }", 1, true), 'the mark is saved')
ok(npcs[111].status == 0 and npcs[112].status == 0, 'and it is shown at once while the New Year runs')
X.peekCommand(g, 'off', '3')
ok(io.open(MARKS):read('*a'):find("[2959] = 'off'", 1, true), 'mark a set as not the New Year\'s')
ok(npcs[121].status == 2, 'that one stays hidden')
X.peekCommand(g, 'on', '9')
ok(lastSaid(g):find('Usage', 1, true), 'a wrong number: usage')
X.peekCommand(g)
ok(g.said[#g.said - 1]:find('New Year: yes', 1, true), 'the list shows the marks')

listeners[1](false)
ok(npcs[111].status == 2 and npcs[112].status == 2, 'off: the New Year decorations are hidden')
ok(npcs[101].status == 2, 'sets the New Year never showed are left alone')
npcs[101].status = 0 -- shown by something else (the Starlight script)
listeners[1](false)
ok(npcs[101].status == 0, 'and not hidden by the New Year')
listeners[1](true)
ok(npcs[111].status == 0, 'on: shown again')

local w = newPlayer(100)
X.peekCommand(w)
ok(lastSaid(w):find('Stand in one of the six nation cities', 1, true), 'outside the cities: where to stand')

-- a zone loading during the New Year shows its decorations
npcs[111].status = 2
call('xi.zones.Northern_San_dOria.Zone.onInitialize', {})
ok(npcs[111].status == 0, 'zone start: shown')

-----------------------------------
-- Chacharoon's key and voucher
-----------------------------------
dofile(server .. '/modules/custom/lua/new_year_towns.lua')
local T = N.towns
local c = newPlayer(243)
local today = tonumber(os.date('%Y%m%d'))
ok(T.chacharoonBonus(c, 4999) == nil, 'under 5,000 gil: just the pouch')
ok(T.chacharoonBonus(c, 5000) == 8973 and c.inv[8973] == 1, '5,000 gil: a Special Gobbiedial Key')
ok(c.vars['[NewYear]ChaKey'] == today, 'once an Earth day')
ok(T.chacharoonBonus(c, 6000) == nil, 'no second key today')
ok(T.chacharoonBonus(c, 10000) == 9277 and c.inv[9277] == 1, '10,000 gil: a Silver A.M.A.N. Voucher')
ok(T.chacharoonBonus(c, 50000) == nil, 'no second voucher today')
c.vars['[NewYear]ChaKey'] = 0
c.vars['[NewYear]ChaVoucher'] = 0
ok(T.chacharoonBonus(c, 20000) == 9277 and c.inv[8973] == 1, 'one trade brings one: the voucher first')
ok(T.chacharoonBonus(c, 20000) == 8973, 'and the key with a second trade')
N.LATER = false
local c2 = newPlayer(243)
ok(T.chacharoonBonus(c2, 20000) == nil, 'era only: no keys or vouchers')
N.LATER = nil
local towns = io.open(server .. '/modules/custom/lua/new_year_towns.lua'):read('*a')
ok(towns:find('T.chacharoonBonus(player, gil)', 1, true) ~= nil, 'the pouch trade asks for the bonus')

-----------------------------------
-- item scripts
-----------------------------------
local gift = dofile(server .. '/scripts/items/new_years_gift.lua')
local u = newPlayer(238)
ok(gift.onItemCheck(u) == 0, 'a New Year\'s Gift can be used')
gift.onItemUse(u, u)
ok(u.effects[210] and u.effects[210].power == 1 and u.effects[210].duration == 3600, 'it gives an hour of fishing support')
ok(gift.onItemCheck(u) == 56, 'not on top of another fishing support')

local lamia = dofile(server .. '/scripts/items/pinch_of_lamia_powder.lua')
local peiste = dofile(server .. '/scripts/items/peiste_concoction.lua')
local v = newPlayer(238)
lamia.onItemUse(v, v)
ok(v.effects[127] and v.effects[127].power == 1655, 'Lamia Powder: a lamia for an hour')
peiste.onItemUse(v, v)
ok(v.effects[127].power == 2015, 'Peiste Conc.: a peiste')
v.noCostume = true
ok(lamia.onItemCheck(v) == 316 and peiste.onItemCheck(v) == 316, 'not where costumes are not allowed')

-- !newyear passes the third word on (peek on <n>)
local nyText = io.open(server .. '/modules/custom/lua/new_year.lua'):read('*a')
ok(nyText:find("N.extraCommands[a1](player, a2, a3)", 1, true) and nyText:find("parameters = 'sss'", 1, true), '!newyear takes three words')

os.remove(MARKS)
print(string.format('%d checks, %d failed', checks, failed))
os.exit(failed == 0 and 0 or 1)
