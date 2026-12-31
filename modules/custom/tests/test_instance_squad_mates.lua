-- Stand-in test for modules/custom/late/instance_squad_mates.lua (2026-12-15).
-- Run from the server folder:  luajit modules/custom/tests/test_instance_squad_mates.lua
local pass, fail = 0, 0
local function check(name, ok)
    if ok then
        pass = pass + 1
    else
        fail = fail + 1
        print('FAILED: ' .. name)
    end
end

-- the module loader, as modules/module_utils.lua does it
local captured
package.loaded['modules/module_utils'] = true
Module = { new = function(_, name)
    return { addOverride = function(_, target, fn) captured = { target = target, fn = fn } end }
end }

-- three characters: Hero (a player with Assault orders), Mate (Hero's squad mate body), Stray (a mate whose owner left)
local chars = {}
local function char(id, zone, orders)
    local c = { id = id, zone = zone, orders = orders }
    function c:getID() return self.id end
    function c:getZoneID() return self.zone end
    chars[id] = c
    return c
end
local hero  = char(1, 50, true)
local mate  = char(2, 50, false)
local stray = char(3, 50, false)
local other = char(4, 51, true) -- stray's owner, in another zone
GetPlayerByID = function(id) return chars[id] end
xi = { v2 = { member = { heldBy = function(e)
    local id = e:getID()
    return (id == 2 and 1) or (id == 3 and 4) or nil
end } } }

local rules = {
    entryRequirements = function(p) return p.orders == true end,
    registryRequirements = function(p) return p.orders == true end,
    onInstanceCreated = 'kept',
}
-- (2026-12-27) the game asks by zone and instance name now; both must reach the original
local calls = 0
GetCachedInstanceScript = function(zoneId, name)
    calls = calls + 1
    return zoneId == 50 and name == 'lebros_supplies' and rules or nil
end

dofile(arg and arg[1] or 'modules/custom/late/instance_squad_mates.lua')
check('override target', captured and captured.target == 'GetCachedInstanceScript')

-- applyOverride: the override sees `super`
local old = GetCachedInstanceScript
setfenv(captured.fn, setmetatable({ super = old }, { __index = _G }))
GetCachedInstanceScript = captured.fn

local r = GetCachedInstanceScript(50, 'lebros_supplies')
check('player with orders passes', r.entryRequirements(hero) == true)
check('mate passes for its owner here', r.entryRequirements(mate) == true)
check('mate whose owner is elsewhere does not', r.entryRequirements(stray) == false)
other.zone = 50
check('... and passes once the owner is here', r.entryRequirements(stray) == true)
other.orders = false
check('... but not when the owner does not qualify', r.entryRequirements(stray) == false)
check('other fields read through', r.onInstanceCreated == 'kept' and r.registryRequirements == rules.registryRequirements)
check('same wrapped table each time', GetCachedInstanceScript(50, 'lebros_supplies') == r)
check('missing script stays nil', GetCachedInstanceScript(50, 'no_such_instance') == nil)
check('the zone is passed on too', GetCachedInstanceScript(51, 'lebros_supplies') == nil)

-- bot players: Guest was invited by Hero, Friend is a second player in the party without orders, Wild has a party of bots
local guest  = char(5, 50, false)
local friend = char(6, 50, false)
local wild   = char(7, 50, false)
local buddy  = char(8, 50, true)
local parties = { [5] = { friend, hero, guest }, [7] = { wild, buddy }, [6] = { friend, hero, guest } }
for _, c in ipairs({ guest, friend, wild }) do
    function c:getParty() return parties[self.id] end
    function c:getPartyLeader() return parties[self.id] and parties[self.id][1] end
end
BotIsBot = function(id) return id == 2 or id == 3 or id == 5 or id == 7 or id == 8 end
check('invited bot passes for a player of its party', r.entryRequirements(guest) == true)
check('a second player needs orders of its own', r.entryRequirements(friend) == false)
check('a bot does not pass for another bot', r.entryRequirements(wild) == false)
parties[7] = { buddy, wild, hero }
check('a party led by a bot: a guest does not pass for it', r.entryRequirements(wild) == false)
check('mate still passes for its owner', r.entryRequirements(mate) == true)
other.orders = true
other.zone = 51
parties[3] = { stray, hero }
function stray:getParty() return parties[3] end
check('a mate passes for its own player only', r.entryRequirements(stray) == false)
hero.zone = 51
check('invited bot: its player is in another zone', r.entryRequirements(guest) == false)
hero.zone = 50
rules.entryRequirements = function() return false end
check('invited bot: the right to register counts too', r.entryRequirements(guest) == true)
rules.entryRequirements = function(p) return p.orders == true end
parties[5] = nil
check('invited bot without a party', r.entryRequirements(guest) == false)
parties[5] = { friend, hero, guest }
check('... and in it again', r.entryRequirements(guest) == true)
hero.orders = false
check('invited bot: its player has no orders', r.entryRequirements(guest) == false)
check('owner without orders: mate refused', r.entryRequirements(mate) == false)
rules.entryRequirements = function() error('boom') end
check('an error in the rules is a no', r.entryRequirements(hero) == false)

print(string.format('instance_squad_mates: %d passed, %d failed', pass, fail))
os.exit(fail == 0 and 0 or 1)
