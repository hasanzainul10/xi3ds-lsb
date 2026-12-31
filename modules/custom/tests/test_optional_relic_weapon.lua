-- The Geomancer's relic weapon (late/optional_jobs_relic_weapon.lua, late/optional_jobs_relic.lua): Trial Wand -> three
-- Nodal Wands at Switchstix -> Idris at Mjollnir's ??? in the Sanctuary of Zi'Tah, with Mjollnir's demands and the relic
-- weapons' waits; the Trial Wand as an extra roll in Dynamis - Windurst; nothing at all with Geomancer switched off.
-- The game's own Switchstix.lua and relic_mjollnir.lua and the real modules run here on stand-ins. No server, no
-- database; nothing is written.
--   luajit test_optional_relic_weapon.lua <server folder>
local ROOT = arg[1]
assert(ROOT, 'usage: test_optional_relic_weapon.lua <server folder>')

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function section(n) io.write('\n== ', n, '\n') end

-- ---------------------------------------------------------------- the world
local now, short = 1000000, true
function GetSystemTime() return now end
function NextConquestTally() return now + 3 * 86400 end
function getVanaMidnight() return now + 1800 end
function JstMidnight() return now + 40000 end

local nextItem = 1000
local items = setmetatable({}, { __index = function(t, k) nextItem = nextItem + 10 rawset(t, k, nextItem) return nextItem end })
xi = {
    settings = { main = { RESTRICT_CONTENT = 1, ENABLE_GEO_RUN = 1, ENABLE_SCH_DNC = 0, RELIC_2ND_UPGRADE_WAIT_TIME = 7200, RELIC_3RD_UPGRADE_WAIT_TIME = 3600 } },
    item     = items,
    job      = { DNC = 19, SCH = 20, GEO = 21, RUN = 22 },
    inv      = { INVENTORY = 0 },
    zone     = setmetatable({}, { __index = function(_, k) return k end }),
    msg      = { channel = { SYSTEM_3 = 29 } },
    module   = { registry = {}, commandRegistry = {} },
    mob      = { onMobDeathEx = function() return 'core' end },
}
utils = { splitStr = function() return {} end }
zones = setmetatable({}, { __index = function() return { text = setmetatable({}, { __index = function(_, k) return k end }) } end })

-- a trade: { [item] = quantity }; tradeHasExactly as scripts/globals/npc_util.lua reads its list (item or { item, qty })
npcUtil = {}
local function wanted(list)
    local want = {}
    for _, v in ipairs(list) do
        if type(v) == 'table' then want[v[1]] = (want[v[1]] or 0) + v[2] else want[v] = (want[v] or 0) + 1 end
    end

    return want
end
function npcUtil.tradeHasExactly(trade, list)
    local want = wanted(list)
    for item, qty in pairs(want) do if trade.items[item] ~= qty then return false end end
    for item in pairs(trade.items) do if want[item] == nil then return false end end
    return true
end
function npcUtil.tradeHas(trade, list)
    for item, qty in pairs(wanted(list)) do if (trade.items[item] or 0) < qty then return false end end
    return true
end
function npcUtil.giveItem(player, list)
    if player.full then return false end
    for item, qty in pairs(wanted(type(list) == 'table' and list or { list })) do player.bag[item] = (player.bag[item] or 0) + qty end
    return true
end

package.path = ROOT .. '/?.lua;' .. package.path
package.preload['modules/custom/lua/quest_waits_config'] = function() return { short = short } end
package.preload['modules/custom/lua/optional_jobs_relic_minus_data'] = function() return {} end
assert(loadfile(ROOT .. '/modules/module_utils.lua'))()
package.loaded['modules/module_utils'] = true

local switchstix = assert(loadfile(ROOT .. '/scripts/zones/Castle_Zvahl_Baileys/npcs/Switchstix.lua'))()
local zitah      = assert(loadfile(ROOT .. '/scripts/zones/The_Sanctuary_of_ZiTah/npcs/relic_mjollnir.lua'))()
local glacier    = assert(loadfile(ROOT .. '/scripts/zones/Beaucedine_Glacier/npcs/relic.lua'))()
xi.zones = { Castle_Zvahl_Baileys = { npcs = { Switchstix = switchstix } }, The_Sanctuary_of_ZiTah = { npcs = { relic_mjollnir = zitah } },
    Beaucedine_Glacier = { npcs = { relic = glacier } } }

local module  = assert(loadfile(ROOT .. '/modules/custom/late/optional_jobs_relic_weapon.lua'))()
local applied = 0
for _, override in ipairs(module.overrides) do
    local zone, npc, name = override.name:match('^xi%.zones%.([%w_]+)%.npcs%.([%w_]+)%.(%w+)$')
    if zone then
        applyOverride(xi.zones[zone].npcs[npc], name, override.func, override.name, 'optional_jobs_relic_weapon.lua')
        applied = applied + 1
    end
end

local W = xi.optionalRelicWeapon

-- ---------------------------------------------------------------- a player
local function newPlayer(vars, bag)
    local p = { vars = vars or {}, bag = {}, events = {}, said = {}, taken = 0 }
    for _, id in ipairs(bag or {}) do p.bag[id] = 1 end
    function p:getCharVar(n) return self.vars[n] or 0 end
    function p:setCharVar(n, v) self.vars[n] = v end
    function p:hasItem(id) return (self.bag[id] or 0) > 0 end
    function p:startEvent(csid, ...) self.events[#self.events + 1] = csid end
    function p:printToPlayer(text, channel) self.said[#self.said + 1] = text end
    function p:messageSpecial() end
    function p:confirmTrade() self.taken = self.taken + 1 end
    function p:tradeComplete() self.taken = self.taken + 1 end
    return p
end
local function trade(list)
    local t = { items = wanted(list) }
    function t:getGil() return 0 end
    function t:getItemCount() local n = 0 for _, q in pairs(self.items) do n = n + q end return n end
    function t:hasItemQty(item, qty) return (self.items[item] or 0) >= qty end
    function t:getItemId() return next(self.items) end
    return t
end
local function give(p, list) p.said, p.events = {}, {} switchstix.onTrade(p, {}, trade(list)) return p.said[1] end
local function talk(p) p.said, p.events = {}, {} switchstix.onTrigger(p, {}) return p.said[1], p.events[1] end

section('the file is wired to Switchstix and to Mjollnir\'s ???')
check(applied == 4, 'four overrides: his trade, his talk, the two ??? trades (' .. applied .. ')')

section('the three steps at Switchstix, with Mjollnir\'s demands')
local STEPS = {
    { wand = 21066, with = { xi.item.WOOTZ_INGOT, xi.item.PLATINUM_INGOT, xi.item.SQUARE_OF_RAINBOW_CLOTH }, pay = { xi.item.MONTIONT_SILVERPIECE, 5 }, wait = 1800 },
    { wand = 21067, with = { xi.item.WARHAMMER, xi.item.HOLY_MAUL, xi.item.BRASS_HAMMER }, pay = { xi.item.ONE_HUNDRED_BYNE_BILL, 16 }, wait = 7200 },
    { wand = 21068, with = { xi.item.ATTESTATION_OF_SACRIFICE }, pay = { xi.item.LUNGO_NANGO_JADESHELL, 62 }, wait = 3600, place = 'Zi\'Tah' },
    -- the Rune Fencer's, with Ragnarok's demands
    { wand = 20749, with = { xi.item.SQUARE_OF_GRIFFON_LEATHER, xi.item.ADAMAN_INGOT, xi.item.PLATINUM_INGOT }, pay = { xi.item.MONTIONT_SILVERPIECE, 4 }, wait = 1800 },
    { wand = 20750, with = { xi.item.CLAYMORE, xi.item.MYTHRIL_CLAYMORE, xi.item.DARKSTEEL_CLAYMORE }, pay = { xi.item.LUNGO_NANGO_JADESHELL, 16 }, wait = 7200 },
    { wand = 20751, with = { xi.item.ATTESTATION_OF_RIGHTEOUSNESS }, pay = { xi.item.ONE_HUNDRED_BYNE_BILL, 61 }, wait = 3600, place = 'Beaucedine' },
}
for i, step in ipairs(STEPS) do
    short = true
    local p    = newPlayer()
    local list = { step.wand }
    for _, item in ipairs(step.with) do list[#list + 1] = item end

    check(give(p, { step.wand }) == nil and p.taken == 0, 'step ' .. i .. ': the wand alone is not taken')
    local line = give(p, list)
    check(p.taken == 1 and p:getCharVar(W.VAR_ITEM) == step.wand, 'step ' .. i .. ': the wand and its materials are taken')
    check(line ~= nil and line:find(tostring(step.pay[2]), 1, true) ~= nil, 'step ' .. i .. ': he names the currency (' .. tostring(line) .. ')')
    check(#p.events == 0, 'step ' .. i .. ': none of his own scenes starts')

    line = talk(p)
    check(line ~= nil and line:find('Bring me', 1, true) ~= nil and p.bag[step.wand + 1] == nil, 'step ' .. i .. ': before the payment he asks for it')
    give(p, { { step.pay[1], step.pay[2] - 1 } })
    check(p.taken == 1 and p:getCharVar(W.VAR_DUE) == 0, 'step ' .. i .. ': one piece too few is not taken')
    give(p, { step.pay })
    check(p.taken == 2 and p:getCharVar(W.VAR_DUE) == now + step.wait, 'step ' .. i .. ': paid, short wait ' .. step.wait .. ' s (' ..
        tostring(p:getCharVar(W.VAR_DUE) - now) .. ')')

    line = talk(p)
    check(line ~= nil and line:find('Not done', 1, true) ~= nil and p.bag[step.wand + 1] == nil, 'step ' .. i .. ': he does not hand it over early')
    now = now + step.wait
    p.full = true
    talk(p)
    check(p.bag[step.wand + 1] == nil and p:getCharVar(W.VAR_ITEM) == step.wand, 'step ' .. i .. ': full bags: he keeps it')
    p.full = false
    line = talk(p)
    check(p.bag[step.wand + 1] == 1 and p:getCharVar(W.VAR_ITEM) == 0 and p:getCharVar(W.VAR_DUE) == 0, 'step ' .. i .. ': the next wand is handed over, nothing is held')
    check(line ~= nil and (step.place == nil or line:find(step.place, 1, true) ~= nil), 'step ' .. i .. ': he says where it goes next (' .. tostring(line) .. ')')
    now = 1000000
end

section('the era waits when short waits are off')
short = false
check(W.dueAt(1) == now + 40000, 'first step: Japanese midnight')
check(W.dueAt(2) == now + 604800, 'second step: 7 days')
check(W.dueAt(3) == now + 302400, 'third step: 84 hours')
short = true

section('one job at a time')
do
    local p = newPlayer({ RELIC_IN_PROGRESS = xi.item.DYNAMIS_MAUL })
    local line = give(p, { 21066, xi.item.WOOTZ_INGOT, xi.item.PLATINUM_INGOT, xi.item.SQUARE_OF_RAINBOW_CLOTH })
    check(p.taken == 0 and p:getCharVar(W.VAR_ITEM) == 0 and line ~= nil, 'with a relic weapon of his own in progress the wand is refused')
end

section('his hint for a wand the player carries, then his own words')
do
    local p = newPlayer({}, { 21067 })
    local line, event = talk(p)
    check(line ~= nil and line:find('Warhammer', 1, true) ~= nil, 'he says what he wants for the second wand (' .. tostring(line) .. ')')
    check(event == 10, 'and then his usual scene')
    p = newPlayer({}, { 21069 })
    line = talk(p)
    check(line ~= nil and line:find('Zi\'Tah', 1, true) ~= nil, 'for the last wand he sends the player to Zi\'Tah')
end

section('the last step at the ???')
do
    local p    = newPlayer()
    local list = { 21069, xi.item.RANPERRE_GOLDPIECE, xi.item.HEAVENLY_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE }
    zitah.onTrade(p, {}, trade({ 21069, xi.item.RANPERRE_GOLDPIECE, xi.item.HEAVENLY_FRAGMENT }))
    check(p.taken == 0 and p.bag[21070] == nil, 'without the shard nothing happens')
    zitah.onTrade(p, {}, trade(list))
    check(p.taken == 1 and p.bag[21070] == 1, 'the wand, goldpiece, fragment and shard give Idris')
    check(p.bag[xi.item.MONTIONT_SILVERPIECE] == 30, 'and 30 Montiont Silverpieces back, as Mjollnir does')
    check(#p.events == 0, 'no scene of Mjollnir starts')
    -- Mjollnir's own trade still reaches the game's file
    local q = newPlayer({ RELIC_IN_PROGRESS = xi.item.GULLINTANI })
    zitah.onTrade(q, {}, trade({ xi.item.GULLINTANI, xi.item.RANPERRE_GOLDPIECE, xi.item.HEAVENLY_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE }))
    check(q.events[1] == 216, 'Mjollnir\'s own trade starts its scene as before')

    -- the Rune Fencer's at Ragnarok's ???
    local r = newPlayer()
    glacier.onTrade(r, {}, trade({ 20752, xi.item.RANPERRE_GOLDPIECE, xi.item.HEAVENLY_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE }))
    check(r.taken == 0 and r.bag[20753] == nil, 'the blade with the club\'s fragment: nothing')
    glacier.onTrade(r, {}, trade({ 20752, xi.item.RANPERRE_GOLDPIECE, xi.item.INTRICATE_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE }))
    check(r.taken == 1 and r.bag[20753] == 1 and r.bag[xi.item.MONTIONT_SILVERPIECE] == 30, 'the blade, goldpiece, Intricate Fragment and shard give Epeolatry and 30 Silverpieces')
    zitah.onTrade(r, {}, trade({ 20752, xi.item.RANPERRE_GOLDPIECE, xi.item.INTRICATE_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE }))
    check(r.taken == 1, 'the blade at the club\'s ???: nothing')
    local v = newPlayer({ RELIC_IN_PROGRESS = xi.item.VALHALLA })
    glacier.onTrade(v, {}, trade({ xi.item.VALHALLA, xi.item.RANPERRE_GOLDPIECE, xi.item.INTRICATE_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE }))
    check(v.events[1] == 139, 'Ragnarok\'s own trade starts its scene as before')
end

section('Geomancer switched off: nothing of this')
do
    xi.settings.main.ENABLE_GEO_RUN = 0
    local p = newPlayer({}, { 21067 })
    give(p, { 21066, xi.item.WOOTZ_INGOT, xi.item.PLATINUM_INGOT, xi.item.SQUARE_OF_RAINBOW_CLOTH })
    check(p.taken == 0 and p:getCharVar(W.VAR_ITEM) == 0, 'the wand is not taken')
    local line, event = talk(p)
    check(line == nil and event == 10, 'no hint, his usual scene')
    local q = newPlayer()
    zitah.onTrade(q, {}, trade({ 21069, xi.item.RANPERRE_GOLDPIECE, xi.item.HEAVENLY_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE }))
    check(q.taken == 0 and q.bag[21070] == nil, 'the ??? gives nothing')
    local r = newPlayer()
    give(r, { 20749, xi.item.SQUARE_OF_GRIFFON_LEATHER, xi.item.ADAMAN_INGOT, xi.item.PLATINUM_INGOT })
    check(r.taken == 0, 'the Trial Blade is not taken')
    -- a weapon he already holds is still handed back
    local h = newPlayer({ [W.VAR_ITEM] = 21066, [W.VAR_DUE] = now - 5 })
    talk(h)
    check(h.bag[21067] == 1 and h:getCharVar(W.VAR_ITEM) == 0, 'a wand he holds is handed back even with the job off')
    xi.settings.main.ENABLE_GEO_RUN = 1
end

section('the Trial Wand in Dynamis - Windurst')
do
    assert(loadfile(ROOT .. '/modules/custom/late/optional_jobs_relic.lua'))()
    local function rolls(zone, item)
        local groups = {}
        local loot   = { addGroupFixed = function(_, rate, list) groups[#groups + 1] = { rate = rate, list = list } end }
        local mob    = { getZoneID = function() return zone end, getName = function() return 'Vanguard_Mesmerizer' end }
        xi.optionalRelic.onItemDrops(mob, loot)
        for _, g in ipairs(groups) do
            if #g.list == 1 and g.list[1].item == (item or 21066) then return g.rate end
        end

        return nil
    end
    check(rolls(xi.zone.DYNAMIS_WINDURST) == 3, 'a roll of its own at 0.3 % in Dynamis - Windurst')
    check(rolls(xi.zone.DYNAMIS_BASTOK) == nil, 'the wand not in Dynamis - Bastok')
    check(rolls(xi.zone.DYNAMIS_BASTOK, 20749) == 3 and rolls(xi.zone.DYNAMIS_WINDURST, 20749) == nil, 'the Trial Blade at 0.3 % in Dynamis - Bastok only')
    xi.settings.main.ENABLE_GEO_RUN = 0
    check(rolls(xi.zone.DYNAMIS_WINDURST) == nil, 'not with Geomancer switched off')
    xi.settings.main.ENABLE_GEO_RUN = 1
end

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
