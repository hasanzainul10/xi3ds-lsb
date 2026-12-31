-- (2026-12-12) Pankration (modules/pankration/lua/pankration_shop.lua): !pitshop by Zandjarl sells the Mandragora,
-- Goblin, Quadav and Worm costume belts. The experience bands left his shop for Pankration's own experience rings
-- (test_pankration_exp_rings.lua); the conquest overseers still sell the bands (modules/custom/late/exp_band.lua,
-- loaded for real). Stand-ins for the module system and the game; nothing is written.
--   luajit test_pankration_shop.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration_shop.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local COLOSSEUM, WHITEGATE = 71, 50
local EMPRESS, EMPEROR, CHARIOT = 15762, 15763, 15761
local MANDRAGORA, GOBLIN, WORM = 15299, 15929, 15298

xi = {
    item = { MANDRAGORA_BELT = MANDRAGORA, GOBLIN_BELT = GOBLIN, WORM_BELT = WORM, KUPO_SHIELD = 26406 },
    zone = { THE_COLOSSEUM = COLOSSEUM },
    msg = { channel = { SYSTEM_3 = 29 } },
    keyItem = { CONQUEST_PROMOTION_VOUCHER = 1 },
    settings = { main = { ALLOW_MULTIPLE_EXP_RINGS = 0, BYPASS_EXP_RING_ONE_PER_WEEK = 0 } },
    module = {},
}
zones = { [COLOSSEUM] = { text = {} } }
NextConquestTally = function() return 2000000 end

local overrides, commands = {}, {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, target, fn) overrides[target] = fn end } end
    xi.module.registerCommand = function(name, command) commands[name] = command end
    return true
end
package.preload['scripts/globals/conquest'] = function() return true end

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

dofile(SERVER .. '/modules/pankration/lua/pankration_shop.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_zandjarl.lua')
dofile(SERVER .. '/modules/custom/late/exp_band.lua')

local zandjarl = {}
local zone = { queryEntitiesByName = function(_, name) return name == 'Zandjarl' and { zandjarl } or {} end }

local function newPlayer()
    local p = { lines = {}, items = {}, vars = {}, jettons = 0, distance = 2, zoneId = COLOSSEUM, cp = 0 }
    p.printToPlayer = function(self, text) table.insert(self.lines, text) end
    p.getZoneID = function(self) return self.zoneId end
    p.getName = function() return 'Trainer' end -- (2026-12-24: a menu's title is cut to let its answer come back whole; that depends on the name)
    p.getZone = function() return zone end
    p.checkDistance = function(self) return self.distance end
    p.getCurrency = function(self, kind) assert(kind == 'jetton'); return self.jettons end
    p.delCurrency = function(self, kind, n) assert(kind == 'jetton'); self.jettons = self.jettons - n end
    p.hasItem = function(self, id) for _, i in ipairs(self.items) do if i == id then return true end end return false end
    p.getCharVar = function(self, k) return self.vars[k] or 0 end
    p.setCharVar = function(self, k, v) self.vars[k] = v end
    p.timer = function(self, ms, fn) fn(self) end
    p.customMenu = function(self, menu) self.menu = menu end
    p.getCP = function(self) return self.cp end
    p.hasKeyItem = function() return false end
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

-----------------------------------
-- The wares
-----------------------------------
check(xi.expBand and #xi.expBand.bands == 3, 'exp_band still has its three bands, for the overseers')
check(xi.pankration.bandPrices == nil and xi.pankration.buyBand == nil, 'Zandjarl no longer sells the bands')
check(#xi.pankration.belts == 4 and xi.pankration.belts[3].itemId == 10848, 'four belts: Mandragora, Goblin, Quadav, Worm')
for _, belt in ipairs(xi.pankration.belts) do
    local file = io.open(string.format('%s/scripts/items/%s.lua', SERVER, belt.name:lower():gsub(' ', '_')), 'r')
    local text = file and file:read('*a') or ''
    if file then file:close() end
    check(text:find('xi.effect.COSTUME', 1, true) and text:find('duration = 3600', 1, true), string.format('the %s turns you into its monster for an hour', belt.name))
end

-----------------------------------
-- !pitshop
-----------------------------------
local p = newPlayer()
p.distance = 20
commands.pitshop.onTrigger(p)
check(p.menu == nil and last(p):find('Stand by Zandjarl'), 'only by Zandjarl')
p.distance = 2
p.jettons = 5000
commands.pitshop.onTrigger(p)
check(p.menu and #p.menu.options == 2 and p.menu.title:find('5000 jettons') and p.menu.options[1][1] == 'Prizes: costume belts, the Kupo Shield', 'prizes and never mind, with your jettons')
pick(p, 'Prizes: costume belts, the Kupo Shield')
pick(p, 'Costume belts')
pick(p, 'Mandragora Belt')
pick(p, 'No')
check(p.jettons == 5000 and #p.items == 0, 'no keeps your jettons')
p.distance = 20
xi.pankration.buyBelt(p, xi.pankration.belts[1])
check(p.jettons == 5000 and #p.items == 0, 'a menu left open after walking away sells nothing')
p.distance = 2
p.jettons = 1250

-- Belts
commands.pitshop.onTrigger(p)
pick(p, 'Prizes: costume belts, the Kupo Shield')
pick(p, 'Costume belts')
check(#p.menu.options == 5 and p.menu.options[1][1] == 'Mandragora Belt: 500 jettons', 'four belts and Back')
pick(p, 'Back')
check(p.menu.title == 'Prizes', 'Back goes to the prizes')
pick(p, 'Costume belts')
pick(p, 'Mandragora Belt')
check(p.menu.title:find('a Mandragora for an hour') and p.menu.title:find('500 jettons'), 'the confirmation says what it does')
pick(p, 'Buy it')
check(p.jettons == 750 and p.items[1] == MANDRAGORA, 'the Mandragora Belt for 500 jettons')
xi.pankration.buyBelt(p, xi.pankration.belts[1])
check(p.jettons == 750 and #p.items == 1 and last(p):find('only hold one'), 'a rare belt is one per person')
p.jettons = 1000
xi.pankration.buyBelt(p, xi.pankration.belts[3])
xi.pankration.buyBelt(p, xi.pankration.belts[3])
check(p.jettons == 0 and #p.items == 3, 'the Quadav Belt is not rare')
xi.pankration.buyBelt(p, xi.pankration.belts[4])
check(#p.items == 3 and last(p):find('you have 0'), 'not without the jettons')

-- The Kupo Shield: the top prize
p.jettons = 99999
commands.pitshop.onTrigger(p)
pick(p, 'Prizes: costume belts, the Kupo Shield')
check(#p.menu.options == 3 and p.menu.options[2][1] == 'Kupo Shield: 100000 jettons', 'the prizes: the belts, the Kupo Shield for 100000 jettons, and Back')
pick(p, 'Kupo Shield: 100000 jettons')
pick(p, 'Buy it')
check(p.jettons == 99999 and #p.items == 3 and last(p):find('you have 99999'), 'not for 99999 jettons')
p.jettons = 150000
xi.pankration.buyBelt(p, xi.pankration.kupoShield)
check(p.jettons == 50000 and p.items[4] == xi.item.KUPO_SHIELD, 'with 100000 it\'s yours')
p.jettons = 150000
xi.pankration.buyBelt(p, xi.pankration.kupoShield)
check(p.jettons == 150000 and #p.items == 4 and last(p):find('only hold one'), 'one per person')

-- The overseer still sells bands for conquest points through the same rules
local q = newPlayer()
q.cp = 2000
table.insert(q.items, EMPRESS)
check(xi.expBand.blockedReason(q):find('Only one at a time'), 'exp_band\'s own rule text')
table.remove(q.items, 1)
q.delCP = function(self, n) self.cp = self.cp - n end
local finish = overrides['xi.conquest.overseerOnEventFinish']
setfenv(finish, setmetatable({ super = function() end }, { __index = _G }))
finish(q, 0, 32934, 0, 0, 0)
pick(q, 'Empress Band')
check(q.items[1] == EMPRESS and q.cp == 1000 and q.vars.CONQUEST_RING_RECHARGE == 1, 'the overseer still sells the Empress Band for 1,000 conquest points')
check(q.lines[#q.lines]:find('Empress Band: %+50%% experience'), 'with its usual description')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
