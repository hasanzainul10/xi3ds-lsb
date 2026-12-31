-- (2026-12-12) Pankration phase 0 (modules/pankration): the Pit door in Whitegate opens again over Phoenix's empty
-- override, Zandjarl pays retail's jetton rates, and !coins buys coins back at half rate by Zandjarl only.
-- The real module files are loaded with stand-ins for the module system and the game; nothing is written.
--   luajit test_pankration.lua <server root>
local SERVER = assert(arg[1], 'usage: test_pankration.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local COLOSSEUM, WHITEGATE = 71, 50
local BRONZE, SILVER, MYTHRIL, GOLD, SOULTRAPPER = 2184, 2185, 2186, 2187, 18721

xi = {
    item = { IMPERIAL_BRONZE_PIECE = BRONZE, IMPERIAL_SILVER_PIECE = SILVER, IMPERIAL_MYTHRIL_PIECE = MYTHRIL, IMPERIAL_GOLD_PIECE = GOLD },
    zone = { THE_COLOSSEUM = COLOSSEUM },
    msg = { channel = { SYSTEM_3 = 29 } },
    module = {},
}
zones = { [COLOSSEUM] = { text = { I_CAN_GIVE_YOU = 11523, THANKS_FOR_STOPPING_BY = 11522, EXCEED_THE_LIMIT_OF_JETTONS = 11525 } } }

local overrides, commands = {}, {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new(name) return { name = name, addOverride = function(self, target, fn) overrides[target] = fn end } end
    xi.module.registerCommand = function(name, command) commands[name] = command end
    return true
end

local gaveItems = true
npcUtil = { giveItem = function(player, items) if gaveItems then player.given = items end return gaveItems end }

dofile(SERVER .. '/modules/pankration/lua/pankration_door.lua')
dofile(SERVER .. '/modules/pankration/lua/pankration_zandjarl.lua')

local function call(target, super, ...)
    local fn = assert(overrides[target], 'no override for ' .. target)
    setfenv(fn, setmetatable({ super = super or function() end }, { __index = _G }))
    return fn(...)
end

local function newPlayer(jettons, zoneId, distance)
    local p = { jettons = jettons, zoneId = zoneId or COLOSSEUM, distance = distance or 3, lines = {}, vars = {} }
    p.getCurrency = function(self) return self.jettons end
    p.addCurrency = function(self, _, n) self.jettons = self.jettons + n end
    p.delCurrency = function(self, _, n) self.jettons = self.jettons - n end
    p.tradeComplete = function(self) self.traded = true end
    p.startEvent = function(self, csid) self.event = csid end
    p.setPos = function(self, x, y, z, rot, zone) self.pos = { x, y, z, rot, zone } end
    p.printToPlayer = function(self, text) table.insert(self.lines, text) end
    p.getLocalVar = function(self, name) return self.vars[name] or 0 end
    p.setLocalVar = function(self, name, value) self.vars[name] = value end
    p.getZoneID = function(self) return self.zoneId end
    p.getZone = function() return { queryEntitiesByName = function(_, name) return name == 'Zandjarl' and { {} } or {} end } end
    p.checkDistance = function(self) return self.distance end
    return p
end

local function newTrade(itemId, count, otherCount)
    return {
        getItemCount = function() return count + (otherCount or 0) end,
        hasItemQty = function(_, id, qty) return id == itemId and qty == count and not otherCount end,
    }
end

local function newNpc()
    local n = { texts = {} }
    n.showText = function(self, _, id, value) table.insert(self.texts, { id, value }) end
    return n
end

-- The Pit door
local door = { untargetable = true }
door.setUntargetable = function(self, value) self.untargetable = value end
local zone = { queryEntitiesByName = function(_, name) return name == '_1e9' and { door } or {} end }
local superRan = false
call('xi.zones.Aht_Urhgan_Whitegate.Zone.onInitialize', function() superRan = true end, zone)
check(superRan, 'Whitegate initialize still runs Phoenix and the core first')
check(door.untargetable == false, 'the Pit door can be targeted again')

local p = newPlayer(0, WHITEGATE)
call('xi.zones.Aht_Urhgan_Whitegate.npcs._1e9.onTrigger', nil, p, door)
check(p.event == 133, 'the door opens its event: ' .. tostring(p.event))
call('xi.zones.Aht_Urhgan_Whitegate.npcs._1e9.onEventFinish', nil, p, 133, 1, door)
check(p.pos and p.pos[5] == COLOSSEUM and p.pos[1] == -600 and p.pos[3] == 40, 'Enter takes you into The Colosseum')
p.pos = nil
call('xi.zones.Aht_Urhgan_Whitegate.npcs._1e9.onEventFinish', nil, p, 133, 0, door)
check(p.pos == nil, 'declining the door leaves you where you are')

-- Zandjarl: coins to jettons at retail rates
for _, case in ipairs({ { BRONZE, 4, 4 }, { SILVER, 3, 30 }, { MYTHRIL, 2, 60 }, { GOLD, 1, 200 } }) do
    local player, npc = newPlayer(5), newNpc()
    call('xi.zones.The_Colosseum.npcs.Zandjarl.onTrade', nil, player, npc, newTrade(case[1], case[2]))
    check(player.jettons == 5 + case[3], string.format('item %d x%d gives %d jettons, got %d', case[1], case[2], case[3], player.jettons - 5))
    check(player.traded and npc.texts[1][2] == case[3], 'trade completed and Zandjarl names the amount')
end

local player, npc = newPlayer(5), newNpc()
call('xi.zones.The_Colosseum.npcs.Zandjarl.onTrade', nil, player, npc, newTrade(BRONZE, 2, 1))
check(player.jettons == 5 and not player.traded and #npc.texts == 0, 'a mixed trade is refused')

player, npc = newPlayer(0), newNpc()
call('xi.zones.The_Colosseum.npcs.Zandjarl.onTrade', nil, player, npc, newTrade(SOULTRAPPER, 1))
check(player.jettons == 0 and not player.traded, 'anything but coins is refused')

player, npc = newPlayer(xi.pankration.JETTON_LIMIT - 100), newNpc()
call('xi.zones.The_Colosseum.npcs.Zandjarl.onTrade', nil, player, npc, newTrade(GOLD, 1))
check(not player.traded and npc.texts[1][1] == zones[COLOSSEUM].text.EXCEED_THE_LIMIT_OF_JETTONS, 'the jetton limit holds')

-- Zandjarl's talk: the core menu, and the !coins hint once per visit
local menus = 0
player = newPlayer(0)
call('xi.zones.The_Colosseum.npcs.Zandjarl.onTrigger', function() menus = menus + 1 end, player, newNpc())
call('xi.zones.The_Colosseum.npcs.Zandjarl.onTrigger', function() menus = menus + 1 end, player, newNpc())
check(menus == 2, 'the shop menu still opens each time')
check(#player.lines == 1 and player.lines[1]:find('!coins'), 'the !coins hint shows once per visit')

-- !coins: jettons back into coins at half rate
local coins = assert(commands.coins, '!coins registered')
for _, case in ipairs({ { 'bronze', '5', BRONZE, 10 }, { 'SILVER', nil, SILVER, 20 }, { 'mythril', '2', MYTHRIL, 120 }, { 'gold', '1', GOLD, 400 } }) do
    player = newPlayer(1000)
    coins.onTrigger(player, case[1], case[2])
    check(player.jettons == 1000 - case[4], string.format('!coins %s %s costs %d, cost %d', case[1], tostring(case[2]), case[4], 1000 - player.jettons))
    check(player.given and player.given[1][1] == case[3], 'the right coin is given')
end

player = newPlayer(399)
coins.onTrigger(player, 'gold', '1')
check(player.jettons == 399 and not player.given, 'not enough jettons: nothing changes')

player = newPlayer(1000, WHITEGATE)
coins.onTrigger(player, 'bronze', '1')
check(player.jettons == 1000 and not player.given, 'only in The Colosseum')

player = newPlayer(1000, COLOSSEUM, 20)
coins.onTrigger(player, 'bronze', '1')
check(player.jettons == 1000 and not player.given, 'only standing by Zandjarl')

for _, bad in ipairs({ '0', '100', '1.5', 'x' }) do
    player = newPlayer(1000)
    coins.onTrigger(player, 'bronze', bad)
    check(player.jettons == 1000 and not player.given, 'bad count refused: ' .. bad)
end

player = newPlayer(1000)
coins.onTrigger(player, 'platinum', '1')
check(player.jettons == 1000 and player.lines[1]:find('Usage'), 'unknown coin shows the usage')

gaveItems = false
player = newPlayer(1000)
coins.onTrigger(player, 'gold', '1')
check(player.jettons == 1000, 'a full inventory keeps the jettons')

io.write(string.format('test_pankration: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
