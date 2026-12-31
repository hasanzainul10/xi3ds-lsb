-- (2026-12-15, Discord Syfin) late/dynamis_squad_mates.lua: a New squad mate's body passes the Dynamis hourglass check
-- while its player is in the same Dynamis zone with a glass of this run; otherwise the normal check (and eject).
-- The real hourglass.lua and the real module, with stand-ins for the engine.
--   luajit modules\custom\tests\test_v2_dynamis_glass.lua <server root>
local SERVER = assert(arg[1], 'usage: test_v2_dynamis_glass.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local NOW = 1000000
function GetSystemTime() return NOW end

local BASTOK = 186 -- Dynamis - Bastok
local MINES  = 234 -- Bastok Mines
local GLASS  = 4237

local ejected = {}
xi = {
    item = { PERPETUAL_HOURGLASS = GLASS },
    dynamis = {
        debugPrint  = function() end,
        isGM        = function(p) return p.gm == true end,
        ejectPlayer = function(p) ejected[#ejected + 1] = p:getName() end,
    },
}

local function newGlass(zoneId, startTime, endTime)
    local ex = { flags = 1, zoneId = zoneId, startTime = startTime, endTime = endTime }
    return {
        getExData = function() return ex end,
        setExData = function(_, e) ex = e end,
    }
end

local chars = {}
local function newChar(id, name, zoneId, glasses)
    local c = { id = id, name = name, zone = zoneId, glasses = glasses or {}, charVars = {} }
    c.getID = function() return c.id end
    c.getName = function() return c.name end
    c.getZoneID = function() return c.zone end
    c.findItems = function(_, itemId) return itemId == GLASS and c.glasses or {} end
    c.setCharVar = function(_, k, v) c.charVars[k] = v end
    chars[id] = c
    return c
end
function GetPlayerByID(id) return chars[id] end

-- who holds which body (xi.v2.member.heldBy, as member.lua: owner id or nil)
local holders = {}
local heldByCalls = 0
xi.v2 = { member = { heldBy = function(e) heldByCalls = heldByCalls + 1; return holders[e:getID()] end } }

dofile(SERVER .. '/scripts/globals/dynamis/hourglass.lua')
local base = xi.dynamis.hasHourglass

local overrides = {}
package.preload['modules/module_utils'] = function()
    Module = {}
    function Module:new() return { addOverride = function(_, target, fn) overrides[target] = fn end } end
    return true
end
local returned = dofile(SERVER .. '/modules/custom/late/dynamis_squad_mates.lua')
check(type(returned) == 'table', 'the module returns its table')
local wrap = overrides['xi.dynamis.hasHourglass']
check(type(wrap) == 'function', 'the module overrides xi.dynamis.hasHourglass')
setfenv(wrap, setmetatable({ super = base }, { __index = _G }))
xi.dynamis.hasHourglass = wrap

local START, END = NOW - 600, NOW + 3000
local function tick(p, start, endTime)
    ejected = {}
    return xi.dynamis.hasHourglass(p, start or START, BASTOK, endTime or END)
end

local owner = newChar(1, 'Owner', BASTOK, { newGlass(BASTOK, START, END) })
local mate  = newChar(2, 'Mate', BASTOK, {})
holders[2] = 1

-- 1. mate, its player in the zone with this run's glass: passes, nobody ejected, nothing given
check(tick(mate) == true, '1 mate passes while its player holds this run\'s glass')
check(#ejected == 0, '1 nobody ejected')
check(#mate.glasses == 0, '1 nothing put in the mate\'s bag')

-- every tick again (no per-run state): still passes
check(tick(mate) == true and tick(mate) == true and #ejected == 0, '1b passes tick after tick')

-- 2. its player in another zone: normal check, ejected
owner.zone = MINES
check(tick(mate) == false, '2 player outside: normal check fails')
check(#ejected == 1 and ejected[1] == 'Mate', '2 player outside: the mate is ejected (once)')
owner.zone = BASTOK

-- 3. not a squad mate: normal check
local stranger = newChar(3, 'Stranger', BASTOK, {})
check(tick(stranger) == false and #ejected == 1 and ejected[1] == 'Stranger', '3 not a mate, no glass: ejected')
local guest = newChar(4, 'Guest', BASTOK, { newGlass(BASTOK, START, END) })
check(tick(guest) == true and #ejected == 0, '3 not a mate, own glass: passes')

-- the player itself: normal check (its own glass)
check(tick(owner) == true and #ejected == 0, '3b the player passes with its own glass')

-- 4. a second entry: a new run with a new start time and a new glass
local START2, END2 = NOW - 30, NOW + 3600
owner.glasses = { newGlass(BASTOK, START2, END2) }
check(tick(mate, START2, END2) == true and #ejected == 0, '4 second entry, new glass: mate passes')
-- the player only holds the old run's glass: not for this run
owner.glasses = { newGlass(BASTOK, START, END) }
check(tick(mate, START2, END2) == false and #ejected == 1, '4b player has only the old run\'s glass: mate ejected')
-- the glass of another Dynamis zone does not count
owner.glasses = { newGlass(185, START2, END2) }
check(tick(mate, START2, END2) == false and #ejected == 1, '4c a glass for another Dynamis: mate ejected')

-- 5. its player has no glass: normal check
owner.glasses = {}
check(tick(mate) == false and #ejected == 1 and ejected[1] == 'Mate', '5 player without a glass: mate ejected')
-- ... and the player itself is not ejected by the mate's check (read only on the player)
for _, n in ipairs(ejected) do check(n ~= 'Owner', '5b the player is never ejected by its mate\'s check') end

-- 6. player is a GM (the tick never checks a GM): its mate passes
owner.gm = true
check(tick(mate) == true and #ejected == 0, '6 GM player in the zone: mate passes')
owner.zone = MINES
check(tick(mate) == false and #ejected == 1, '6b GM player outside: mate ejected')
owner.zone, owner.gm = BASTOK, nil
owner.glasses = { newGlass(BASTOK, START, END) }

-- 7. the run is over / never started: normal check
check(tick(mate, START, NOW) == false and #ejected == 1, '7 run expired: mate ejected')
check(tick(mate, 0, END) == false and #ejected == 1, '7b no run (start 0): mate ejected')

-- 8. the player is offline (GetPlayerByID nil) or heldBy errors: normal check, no error
holders[2] = 99
check(tick(mate) == false and #ejected == 1, '8 player not in the world: mate ejected')
holders[2] = 1
local realHeldBy = xi.v2.member.heldBy
xi.v2.member.heldBy = function() error('boom') end
local ok, res = pcall(tick, mate)
check(ok and res == false and #ejected == 1, '8b heldBy raises: normal check, no error')
xi.v2.member.heldBy = realHeldBy
xi.v2 = nil
check(tick(mate) == false and #ejected == 1, '8c no xi.v2: normal check')
check(tick(guest) == true and #ejected == 0, '8d no xi.v2: a glass still passes')
xi.v2 = { member = { heldBy = realHeldBy } }

-- a mate with its own glass (player away) passes by the normal check
owner.zone = MINES
mate.glasses = { newGlass(BASTOK, START, END) }
check(tick(mate) == true and #ejected == 0, '9 mate with its own glass passes with its player away')
mate.glasses = {}
owner.zone = BASTOK

-- 10. stacked with another wrap (DEV's alliance_entry style: true early or hand on): one eject at most
local inner = xi.dynamis.hasHourglass
local outerCalls = 0
xi.dynamis.hasHourglass = function(p, ...)
    outerCalls = outerCalls + 1
    if p:getName() == 'Ally' then return true end
    return inner(p, ...)
end
check(tick(mate) == true and #ejected == 0, '10 stacked: mate passes')
owner.zone = MINES
check(tick(mate) == false and #ejected == 1, '10b stacked: mate ejected exactly once')
owner.zone = BASTOK
-- and wrapped the other way round (ours outside another)
local other = function(p, ...) if p:getName() == 'Ally' then return true end return base(p, ...) end
local outer = overrides['xi.dynamis.hasHourglass']
-- a fresh copy of our wrap over the other one
overrides = {}
dofile(SERVER .. '/modules/custom/late/dynamis_squad_mates.lua')
local wrap2 = overrides['xi.dynamis.hasHourglass']
setfenv(wrap2, setmetatable({ super = other }, { __index = _G }))
xi.dynamis.hasHourglass = wrap2
check(outer ~= nil and tick(mate) == true and #ejected == 0, '10c ours outside another wrap: mate passes')
local ally = newChar(5, 'Ally', BASTOK, {})
check(tick(ally) == true and #ejected == 0, '10d ours outside another wrap: the other wrap still decides its own')
owner.glasses = {}
check(tick(mate) == false and #ejected == 1, '10e ours outside another wrap: failing mate ejected once')

io.write(string.format('test_v2_dynamis_glass: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
