-- Switchstix's pause until the next conquest tally (late/quest_waits.lua).
-- Report (2026-12-24, Zellious, shamwow_guy): after he hands back a second or third stage relic weapon, Switchstix
-- takes no new commission for any relic weapon until the next conquest tally and only says his usual line. With
-- short quest waits on that is now an hour, a pause already running on the era clock ends at the next talk, and he
-- says how long it is either way.
-- The game's own Switchstix.lua and the real late/quest_waits.lua run here on stand-ins. No server, no database;
-- nothing is written.
--   luajit test_relic_tally_wait.lua <server folder>
local ROOT = arg[1]
assert(ROOT, 'usage: test_relic_tally_wait.lua <server folder>')

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function section(n) io.write('\n== ', n, '\n') end

-- ---------------------------------------------------------------- the world
local now, tally, short = 1000000, 1000000 + 3 * 86400, true
function GetSystemTime() return now end
function NextConquestTally() return tally end
function getVanaMidnight() return now + 1800 end

local nextItem = 1000
local items = setmetatable({}, { __index = function(t, k) nextItem = nextItem + 10 rawset(t, k, nextItem) return nextItem end })
xi = {
    settings = { main = { RESTRICT_CONTENT = 1, RELIC_2ND_UPGRADE_WAIT_TIME = 7200, RELIC_3RD_UPGRADE_WAIT_TIME = 3600 } },
    item     = items,
    inv      = { INVENTORY = 0 },
    zone     = setmetatable({}, { __index = function(_, k) return k end }),
    msg      = { channel = { SYSTEM_3 = 29 } },
    module   = { registry = {}, commandRegistry = {} },
}
utils = { splitStr = function() return {} end }
zones = setmetatable({}, { __index = function() return { text = setmetatable({}, { __index = function(_, k) return k end }) } end })

package.path = ROOT .. '/?.lua;' .. package.path
package.preload['modules/custom/lua/quest_waits_config'] = function() return { short = short } end
assert(loadfile(ROOT .. '/modules/module_utils.lua'))()
package.loaded['modules/module_utils'] = true

local entity = assert(loadfile(ROOT .. '/scripts/zones/Castle_Zvahl_Baileys/npcs/Switchstix.lua'))()
xi.zones = { Castle_Zvahl_Baileys = { npcs = { Switchstix = entity } } }

local module = assert(loadfile(ROOT .. '/modules/custom/late/quest_waits.lua'))()
local applied = {}
for _, override in ipairs(module.overrides) do
    local name = override.name:match('^xi%.zones%.Castle_Zvahl_Baileys%.npcs%.Switchstix%.(%w+)$')
    if name then
        applyOverride(entity, name, override.func, override.name, 'quest_waits.lua')
        applied[name] = (applied[name] or 0) + 1
    end
end

-- ---------------------------------------------------------------- a player
local function newPlayer(vars, bag)
    local p = { vars = vars or {}, bag = {}, events = {}, said = {}, free = 5 }
    for _, id in ipairs(bag or {}) do p.bag[id] = true end
    function p:getCharVar(n) return self.vars[n] or 0 end
    function p:setCharVar(n, v) self.vars[n] = v end
    function p:hasItem(id) return self.bag[id] == true end
    function p:hasItemQty(id) return self.bag[id] == true end
    function p:startEvent(csid, ...) self.events[#self.events + 1] = csid end
    function p:printToPlayer(text, channel) self.said[#self.said + 1] = { text, channel } end
    function p:getFreeSlotsCount() return self.free end
    function p:addItem(id) self.bag[id] = true return true end
    function p:messageSpecial() end
    function p:tradeComplete() end
    return p
end
local function talk(p) p.events, p.said = {}, {} entity.onTrigger(p, {}) return p.events[1], p.said[1] and p.said[1][1] end

local DYNAMIS_SCYTHE, MEMENTO, GK_FINAL = xi.item.DYNAMIS_SCYTHE, xi.item.MEMENTO_SCYTHE, xi.item.TOTSUKANOTSURUGI
local GK_FINAL_EVENT = 77

section('the file is wired to Switchstix')
check(applied.onTrade == 1 and applied.onTrigger == 1, 'trade and talk are overridden once each')
check(applied.onEventFinish == 1, 'picking a weapon up is overridden (it starts the pause)')

section('short waits: the pause after a second or third stage weapon is an hour')
for _, csid in ipairs({ 16, 19 }) do
    short = true
    local p = newPlayer({ RELIC_IN_PROGRESS = MEMENTO, RELIC_DUE_AT = now - 5 }, { GK_FINAL })
    entity.onEventFinish(p, csid, 0, {})
    check(p.bag[MEMENTO + 1], 'event ' .. csid .. ': the upgraded weapon is handed over')
    check(p:getCharVar('RELIC_IN_PROGRESS') == 0, 'event ' .. csid .. ': nothing is in progress any more')
    check(p:getCharVar('RELIC_CONQUEST_WAIT') == now + 3600, 'event ' .. csid .. ': the pause ends an hour from now, not at the tally in 3 days (' ..
        tostring(p:getCharVar('RELIC_CONQUEST_WAIT') - now) .. ' s)')
end

do
    short = true
    local p = newPlayer({ RELIC_IN_PROGRESS = MEMENTO, RELIC_DUE_AT = now - 5 }, { GK_FINAL })
    entity.onEventFinish(p, 19, 0, {})
    p.bag[MEMENTO + 1] = nil                                   -- (the new scythe goes to the Mog House)
    local event, hint = talk(p)
    check(event == 10, 'during the hour he says his usual line')
    check(hint == 'Switchstix takes his next relic weapon in about 60 minutes.', 'and the player is told how long: ' .. tostring(hint))
    check(p.said[1] ~= nil and p.said[1][2] == 29, 'on the system channel')
    now = now + 1800
    event, hint = talk(p)
    check(event == 10 and hint == 'Switchstix takes his next relic weapon in about 30 minutes.', 'half an hour later: ' .. tostring(hint))
    now = now + 1750
    event, hint = talk(p)
    check(event == 10 and hint == 'Switchstix takes his next relic weapon in about a minute.', 'near the end: ' .. tostring(hint))
    now = now + 51
    event, hint = talk(p)
    check(event == GK_FINAL_EVENT, 'after the hour the final stage of the other weapon starts (event ' .. tostring(event) .. ')')
    check(hint == nil, 'and nothing more is said about waiting')
    entity.onEventFinish(p, GK_FINAL_EVENT, 0, {})
    check(p:getCharVar('RELIC_IN_PROGRESS') == GK_FINAL and p:getCharVar('RELIC_CONQUEST_WAIT') == 0, 'the final stage is in progress')
    now = 1000000
end

section('short waits: a pause already running on the era clock (the report)')
do
    short = true
    local p = newPlayer({ RELIC_CONQUEST_WAIT = tally }, { GK_FINAL })
    local event, hint = talk(p)
    check(event == GK_FINAL_EVENT, 'the first talk starts the final stage at once (event ' .. tostring(event) .. ')')
    check(hint == nil, 'with no line about waiting')
    check(p:getCharVar('RELIC_CONQUEST_WAIT') <= now, 'the pause is over')

    local q = newPlayer({ RELIC_CONQUEST_WAIT = now + 3600 }, { GK_FINAL })
    event, hint = talk(q)
    check(event == 10 and q:getCharVar('RELIC_CONQUEST_WAIT') == now + 3600, 'a pause of an hour or less is kept as it is')
end

section('short waits off: the era pause stays, and he says how long')
do
    short = false
    local p = newPlayer({ RELIC_IN_PROGRESS = MEMENTO, RELIC_DUE_AT = now - 5 }, { GK_FINAL })
    entity.onEventFinish(p, 19, 0, {})
    check(p:getCharVar('RELIC_CONQUEST_WAIT') == tally, 'the pause runs to the next conquest tally')
    p.bag[MEMENTO + 1] = nil
    local event, hint = talk(p)
    check(event == 10, 'he says his usual line')
    check(hint == 'Switchstix takes his next relic weapon after the next conquest tally, in about 3 days.', 'the player is told: ' .. tostring(hint))
    check(p:getCharVar('RELIC_CONQUEST_WAIT') == tally, 'talking does not shorten it')
    now = tally - 5 * 3600
    event, hint = talk(p)
    check(hint == 'Switchstix takes his next relic weapon after the next conquest tally, in about 5 hours.', 'five hours before the tally: ' .. tostring(hint))
    now = tally + 1
    event, hint = talk(p)
    check(event == GK_FINAL_EVENT and hint == nil, 'after the tally the final stage starts')
    now = 1000000
end

section('nothing is said when there is nothing to wait for')
for _, on in ipairs({ true, false }) do
    short = on
    local label = on and 'short waits' or 'era'
    local p = newPlayer({}, { GK_FINAL })
    local event, hint = talk(p)
    check(event == GK_FINAL_EVENT and hint == nil, label .. ': no pause, a final stage weapon: straight to its event')
    p = newPlayer({}, {})
    event, hint = talk(p)
    check(event == 10 and hint == nil, label .. ': no weapon and no pause: his usual line and nothing else')
    p = newPlayer({ RELIC_IN_PROGRESS = MEMENTO }, {})
    event, hint = talk(p)
    check(event == 12 and hint == nil, label .. ': a weapon in progress that waits for its currency: unchanged')
    p = newPlayer({ RELIC_IN_PROGRESS = MEMENTO, RELIC_DUE_AT = now + 600 }, {})
    event, hint = talk(p)
    check(event == 18 and hint == nil, label .. ': a weapon being worked on: unchanged')
end

section('what else Switchstix does is unchanged')
do
    short = true
    local p = newPlayer({ RELIC_IN_PROGRESS = DYNAMIS_SCYTHE, RELIC_DUE_AT = now - 5 }, {})
    entity.onEventFinish(p, 52, 0, {})
    check(p.bag[DYNAMIS_SCYTHE + 1] and p:getCharVar('RELIC_CONQUEST_WAIT') == 0, 'the third upgrade is handed over with no pause after it')
    p = newPlayer({ RELIC_IN_PROGRESS = MEMENTO, RELIC_DUE_AT = now + 50, RELIC_CONQUEST_WAIT = now + 900 }, {})
    entity.onEventFinish(p, 87, 666, {})
    check(p:getCharVar('RELIC_IN_PROGRESS') == 0 and p:getCharVar('RELIC_CONQUEST_WAIT') == 0, 'giving a weapon up clears everything')
    p = newPlayer({ RELIC_IN_PROGRESS = MEMENTO, RELIC_DUE_AT = now - 5 }, {})
    p.free = 0
    entity.onEventFinish(p, 19, 0, {})
    check(p:getCharVar('RELIC_IN_PROGRESS') == MEMENTO and p:getCharVar('RELIC_CONQUEST_WAIT') == 0, 'a full bag: nothing handed over, no pause started')
    -- the upgrade timers of 2026-12-04 still work
    p = newPlayer({ RELIC_IN_PROGRESS = MEMENTO, RELIC_DUE_AT = now + 6 * 86400 }, {})
    local event = talk(p)
    check(event == 19 and p:getCharVar('RELIC_DUE_AT') <= now, 'a second upgrade still on the 7 day clock is ready at the next talk')
end

io.write(string.format('\n%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
