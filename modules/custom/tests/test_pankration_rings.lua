-- (2026-12-12) Pankration (modules/pankration/lua/pankration_rings.lua): Zandjarl's skill rings in !pitshop, 10,000
-- jettons each after 30 confirmed Pit wins, one of each, and their SQL rows (sql/pankration_rings.sql) against the mods
-- they name (data/enums/mod.yaml). Stand-ins for the module system and the game; nothing is written.
--   luajit test_pankration_rings.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_rings.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local COLOSSEUM = 71

xi = {
    item = { MANDRAGORA_BELT = 15299, GOBLIN_BELT = 15929, WORM_BELT = 15298 },
    zone = { THE_COLOSSEUM = COLOSSEUM },
    msg = { channel = { SYSTEM_3 = 29 } },
    module = {},
}

local commands = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function() end } end
    xi.module.registerCommand = function(name, command) commands[name] = command end
    return true
end

local giveWorks = true
npcUtil = {
    giveItem = function(player, itemId)
        if not giveWorks then
            return false
        end
        table.insert(player.items, itemId)
        return true
    end,
}

dofile(SERVER .. '/modules/pankration/lua/pankration_data.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_rings.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_shop.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_zandjarl.lua')

local WINS = xi.pankration.vars.WINS
local zandjarl = {}
local zone = { queryEntitiesByName = function(_, name) return name == 'Zandjarl' and { zandjarl } or {} end }

local function newPlayer()
    local p = { lines = {}, items = {}, vars = {}, jettons = 0, distance = 2, zoneId = COLOSSEUM }
    p.printToPlayer = function(self, text) table.insert(self.lines, text) end
    p.getZoneID = function(self) return self.zoneId end
    p.getZone = function() return zone end
    p.checkDistance = function(self) return self.distance end
    p.getCurrency = function(self, kind) assert(kind == 'jetton'); return self.jettons end
    p.delCurrency = function(self, kind, n) assert(kind == 'jetton'); self.jettons = self.jettons - n end
    p.hasItem = function(self, id) for _, i in ipairs(self.items) do if i == id then return true end end return false end
    p.getCharVar = function(self, k) return self.vars[k] or 0 end
    p.setCharVar = function(self, k, v) self.vars[k] = v end
    p.timer = function(self, ms, fn) fn(self) end
    p.customMenu = function(self, menu) self.menu = menu end
    return p
end

local function pick(p, prefix)
    for _, option in ipairs(p.menu.options) do
        if option[1]:sub(1, #prefix) == prefix then
            p.menu = nil
            option[2](p)
            return
        end
    end
    error('no menu option ' .. prefix)
end

local function last(p) return p.lines[#p.lines] end

local rings = xi.pankration.skillRings

-----------------------------------
-- The rings, their rows and their mods
-----------------------------------
check(WINS == '[Pankration]Wins', 'wins are kept in their own variable')
check(#rings == 11 and rings[1].itemId == 23876 and rings[11].itemId == 23886, 'eleven rings, 23876 to 23886')
for i, ring in ipairs(rings) do
    check(ring.itemId == 23875 + i, string.format('the %s has the next free id', ring.name))
    check(not ring.name:find('"', 1, true), string.format('the %s fits in a menu line', ring.name))
end

local function readAll(path)
    local file = assert(io.open(path, 'r'))
    local text = file:read('*a')
    file:close()
    return text
end

local mods = {}
for name, id in readAll(SERVER .. '/data/enums/mod.yaml'):gmatch('\n%s*([%w_]+):%s*(%d+)') do
    mods[name] = tonumber(id)
end
local wantMod =
{
    'woodworking_skillup_rate', 'smithing_skillup_rate', 'goldsmithing_skillup_rate', 'clothcraft_skillup_rate',
    'leathercraft_skillup_rate', 'bonecraft_skillup_rate', 'alchemy_skillup_rate', 'cooking_skillup_rate',
    'fishing_skillup_rate', 'magic_skillup_rate', 'combat_skillup_rate',
}
for i = 1, 8 do
    check(mods[wantMod[i]] == 1222 + i, string.format('%s is mod %d, in craft order', wantMod[i], 1222 + i))
end
check(mods.fishing_skillup_rate == 1231 and mods.magic_skillup_rate == 65 and mods.combat_skillup_rate == 64, 'fishing 1231, magic and combat use retail\'s mods')
local seen = {}
for name, id in pairs(mods) do
    if seen[id] then
        check(false, string.format('mod %d is used by %s and %s', id, seen[id], name))
    end
    seen[id] = name
end

local sql = readAll(SERVER .. '/modules/pankration/sql/pankration_rings.sql')
for i, ring in ipairs(rings) do
    local id = ring.itemId
    local basic = sql:match('REPLACE INTO `?item_basic`?[^\n]*VALUES %(' .. id .. ',([^\n]*)')
    check(basic and basic:find('63552', 1, true), string.format('the %s is in item_basic, rare and exclusive', ring.name))
    local equip = sql:match('REPLACE INTO `?item_equipment`?[^\n]*VALUES %(' .. id .. ',([^\n]*)')
    check(equip and equip:find(',1,0,4194303,', 1, true) and equip:find('24576', 1, true), string.format('the %s is a level 1 ring for every job', ring.name))
    local modId, value = sql:match('REPLACE INTO `?item_mods`?[^\n]*VALUES %(' .. id .. ',%s*(%d+),%s*(%d+)%)')
    check(tonumber(modId) == mods[wantMod[i]] and tonumber(value) == 50, string.format('the %s gives +50 %s', ring.name, wantMod[i]))
end

-- The server logs a module that adds no overrides as an error (moduleutils.cpp), so a Pankration file makes one only to add them.
for _, name in ipairs({ 'data', 'door', 'match', 'orders', 'pools', 'reflectors', 'rings', 'shop', 'skills', 'zandjarl' }) do
    local text = readAll(string.format('%s/modules/pankration/lua/pankration_%s.lua', SERVER, name))
    check(not text:find('Module:new(', 1, true) == not text:find(':addOverride(', 1, true), string.format('pankration_%s.lua makes a module only if it adds overrides', name))
end

-----------------------------------
-- The lock: 30 confirmed wins
-----------------------------------
local p = newPlayer()
p.jettons = 30000
p.vars[WINS] = 29
commands.pitshop.onTrigger(p)
check(#p.menu.options == 3 and p.menu.options[2][1] == 'Skill rings', 'the shop lists skill rings (no bands here: exp_band is not loaded)')
pick(p, 'Skill rings')
check(p.menu == nil and last(p):find('30 Pit wins. You have 29.', 1, true), 'not before 30 wins, and you hear how many you have')
check(not xi.pankration.buyRing(p, rings[1]) and p.jettons == 30000 and #p.items == 0, 'buying straight away is locked too')

-----------------------------------
-- The pages
-----------------------------------
p.vars[WINS] = 30
commands.pitshop.onTrigger(p)
pick(p, 'Skill rings')
check(p.menu.title == 'Skill rings, 10000 jettons each (1/3)', 'page 1 of 3, with the price')
check(#p.menu.options == 5 and p.menu.options[1][1] == 'Woodworking Pit Ring' and p.menu.options[5][1] == 'More rings', 'four rings and More rings')
pick(p, 'More rings')
check(p.menu.title:find('(2/3)', 1, true) and #p.menu.options == 5 and p.menu.options[1][1] == 'Leathercraft Pit Ring', 'page 2 starts at Leathercraft')
pick(p, 'More rings')
check(p.menu.title:find('(3/3)', 1, true) and #p.menu.options == 4 and p.menu.options[3][1] == 'Combat Pit Ring' and p.menu.options[4][1] == 'Back', 'the last page: fishing, magic, combat and Back')
pick(p, 'Back')
check(p.menu.title:find('Pit wares', 1, true), 'Back goes to the shop')

-----------------------------------
-- Buying
-----------------------------------
pick(p, 'Skill rings')
pick(p, 'Smithing Pit Ring')
-- (2026-12-24, Decimus) the whole question is the menu's title when its answer can come back whole; for a longer name
-- (this stand-in has none: counted as the longest, 15 letters) the title is shortened and the question is said in full
local asked = 'Buy the Smithing Pit Ring (+50% Smithing skill-up chance while worn) for 10000 jettons?'
check(p.menu.title == asked or (p.menu.title:sub(1, 25) == asked:sub(1, 25) and p.menu.title:sub(-3) == '...' and p.lines[#p.lines] == asked),
    'you confirm before paying: ' .. p.menu.title)
check(p.menu.options[1][1] == 'Buy it' and p.menu.options[2][1] == 'No', 'with both answers')
pick(p, 'No')
check(p.jettons == 30000 and #p.items == 0, 'no keeps your jettons')

commands.pitshop.onTrigger(p)
pick(p, 'Skill rings')
pick(p, 'Smithing Pit Ring')
pick(p, 'Buy it')
check(p.jettons == 20000 and p.items[1] == 23877 and last(p) == 'Zandjarl took 10000 jettons for the Smithing Pit Ring. You have 20000 left.', 'the Smithing Pit Ring for 10,000 jettons')
commands.pitshop.onTrigger(p)
pick(p, 'Skill rings')
check(p.menu.options[2][1] == 'Smithing Pit Ring (you have it)', 'the list shows the ring you have')
check(not xi.pankration.buyRing(p, rings[2]) and p.jettons == 20000 and #p.items == 1 and last(p):find('only hold one'), 'one of each ring')

check(xi.pankration.buyRing(p, rings[11]) and p.jettons == 10000 and p.items[2] == 23886, 'another ring is fine')
p.jettons = 9999
check(not xi.pankration.buyRing(p, rings[10]) and #p.items == 2 and last(p) == 'That costs 10000 jettons, and you have 9999.', 'not without the jettons')
p.jettons = 10000
giveWorks = false
check(not xi.pankration.buyRing(p, rings[10]) and p.jettons == 10000 and #p.items == 2, 'a full inventory takes nothing')
giveWorks = true
p.distance = 20
check(not xi.pankration.buyRing(p, rings[10]) and p.jettons == 10000 and last(p):find('Stand by Zandjarl'), 'a menu left open after walking away sells nothing')
p.distance = 2
check(xi.pankration.buyRing(p, rings[10]) and p.jettons == 0 and p.items[3] == 23885, 'the Magic Pit Ring')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
