-- Ballista on demand (modules/ballista): who gets a place, who gives one up, what a match pays, what the shops sell, and
-- the matches at set times.
-- luajit test_ballista_match.lua <server root>
local root = (arg and arg[1] or '.') .. '/'

local passed, failed = 0, 0
local function check(isOk, what)
    if isOk then
        passed = passed + 1
    else
        failed = failed + 1
        print('FAIL ' .. what)
    end
end

-----------------------------------
-- The server, as far as the module sees it
-----------------------------------
local clock   = 1000
local people  = {}
local botIds  = {}
local seated  = {}
local left    = {}
local winner  = nil
local FIELD   = 43
local TOWN    = 243

GetSystemTime = function()
    return clock
end

GetPlayerByID = function(id)
    return people[id]
end

BotIsBot = function(id)
    return botIds[id] == true
end

local conflict = { state = 4, calledOff = 0 }

function conflict:getState()
    return self.state
end

function conflict:setState(state)
    self.calledOff = self.calledOff + 1
end

function conflict:setCombatEnabled()
end

function conflict:isCombatEnabled()
    return true
end

function conflict:addPlayer(player, teamIdx)
    seated[player.id] = { team = teamIdx, points = 0 }
    return true
end

function conflict:hasPlayerLeft(player)
    return left[player.id] == true
end

function conflict:getWinningTeam()
    return winner
end

GetZone = function()
    return { getConflict = function()
        return conflict.state and conflict or nil
    end }
end

local function newPerson(id, level)
    local person = { id = id, level = level, zone = TOWN, vars = {}, currency = 0, exp = 0, said = {}, timers = {} }
    function person:getID() return self.id end
    function person:getName() return 'P' .. self.id end
    function person:getMainLvl() return self.level end
    function person:getZoneID() return self.zone end
    function person:getPos() return { x = -1.25, y = 2, z = 3.5, rot = 64 } end
    function person:setPos(x, y, z, rot, zone) self.at, self.zone = { x = x, y = y, z = z }, zone or self.zone end
    function person:setCharVar(name, value) self.vars[name] = value end
    function person:getCharVar(name) return self.vars[name] or 0 end
    function person:timer(_, func) table.insert(self.timers, func) end
    function person:printToPlayer(text) table.insert(self.said, text) end
    function person:isDead() return false end
    function person:isEngaged() return false end
    function person:hasEnmity() return self.enmity == true end
    function person:getBattlefield() return nil end
    function person:getInstance() return nil end
    function person:inMogHouse() return false end
    function person:hasStatusEffect() return false end
    function person:isInEvent() return false end
    function person:getCurrency() return self.currency end
    function person:addCurrency(_, amount, cap) self.currency = math.min(self.currency + amount, cap) end
    function person:delCurrency(_, amount) self.currency = self.currency - amount end
    function person:hasItem(itemId) return self.bag ~= nil and self.bag[itemId] ~= nil end
    function person:getFreeSlotsCount() return self.free or 10 end
    function person:addItem(item)
        self.bag          = self.bag or {}
        self.bag[item.id] = (self.bag[item.id] or 0) + item.quantity
        return true
    end

    function person:addExp(amount) self.exp = self.exp + amount end
    function person:getConflictEntry()
        local seat = seated[self.id]
        if not seat then
            return nil
        end

        return
        {
            getPoints = function() return seat.points end,
            leave     = function() seated[self.id], left[self.id] = nil, true end,
        }
    end

    people[id] = person
    return person
end

local overrides = {}
Module = {}
function Module:new()
    return { addOverride = function(_, name, func)
        overrides[name] = func
    end }
end

package.preload['modules/module_utils'] = function()
    return true
end

local session
local phases = { SETTING = 1, ENTRY = 2, BRIEFING = 3, MATCH = 4, ENDED = 6 }
xi =
{
    zone     = { DIORAMA_ABDHALJS_GHELSBA = FIELD, RULUDE_GARDENS = TOWN },
    msg      = { channel = { SYSTEM_3 = 1 } },
    effect   = { LEVEL_SYNC = 1 },
    conflictState = { ACTIVE = 4, CANCELLED = 7 },
    settings = { main = { CAP_CURRENCY_BALLISTA = 2000 } },
    conflict =
    {
        isMatchUnderway = function() return false end,
        diorama =
        {
            phase       = phases,
            sessions    = {},
            openSession = function(_, data)
                session = { phase = phases.SETTING, rules = {}, levelCap = data.levelCap }
                return session
            end,
            openEntries = function() return true end,
            startMatch  = function(started)
                started.phase, started.matchEnd = phases.BRIEFING, clock + 660
                return true
            end,
            conclude = function(ended)
                ended.phase, conflict.state = phases.ENDED, 5
            end,
        },
    },
}

dofile(root .. 'modules/ballista/lua/ballista_data.lua')
dofile(root .. 'modules/ballista/lua/ballista_match.lua')
dofile(root .. 'modules/ballista/lua/ballista_game.lua')

local free = {}
local discharged = {}
xi.ballista.bots =
{
    pick = function(count)
        local out = {}
        for _ = 1, count do
            if #free > 0 then
                table.insert(out, people[table.remove(free, 1)])
            end
        end

        return out
    end,
    roleFor     = function() return 'hunter' end,
    enlist      = function(bot) bot.zone = FIELD end,
    discharge   = function(bot) discharged[bot.id] = true; bot.zone = TOWN end,
    isAnyOnline = function() return #free > 0 end,
    leastUseful = function(match, teamIdx)
        local best
        for id, member in pairs(match.bots) do
            if member.team == teamIdx and (not best or id < best) then
                best = id
            end
        end

        return best
    end,
}

local function newBots(count)
    free = {}
    for index = 1, count do
        local id = 100 + index
        newPerson(id, 40)
        botIds[id] = true
        table.insert(free, id)
    end
end

local function runTimers(player)
    local timers = player.timers
    player.timers = {}
    for _, func in ipairs(timers) do
        func(player)
    end
end

local function tick(seconds)
    for _ = 1, seconds or 1 do
        clock = clock + 1
        xi.ballista.tick()
    end
end

-----------------------------------
-- A match from start to end
-----------------------------------
local host = newPerson(1, 40)
xi.ballista.online[1] = true

newBots(0)
check(not xi.ballista.open(host, { cap = 40, size = 3, minutes = 10 }), 'no bots free: no match')

host.enmity = true
newBots(8)
local isOpen, why = xi.ballista.open(host, { cap = 40, size = 3, minutes = 10 })
check(not isOpen and why == 'you are in a fight', 'not out of a fight')
host.enmity = false

check(xi.ballista.open(host, { cap = 40, size = 3, minutes = 10 }), 'a match opens')
local match = xi.ballista.match
check(match.size == 3, 'three a side')
local players0, bots0 = xi.ballista.counts(0)
local players1, bots1 = xi.ballista.counts(1)
check(players0 == 1 and bots0 == 2 and players1 == 0 and bots1 == 3, 'both sides are full')
check(not xi.ballista.open(newPerson(9, 40), { cap = 40, size = 3, minutes = 10 }), 'one match at a time')

runTimers(host)
check(host.zone == FIELD, 'the player is sent to the field')
tick()
check(match.phase == 'playing', 'the match starts once everyone is in')

session.phase = phases.MATCH
tick()

-- A friend takes a bot's place
local friend = newPerson(2, 60)
xi.ballista.online[2] = true
check(xi.ballista.join(friend, 1), 'a second player joins')
players1, bots1 = xi.ballista.counts(1)
check(players1 == 1 and bots1 == 2, 'a bot made room')
runTimers(friend)
tick()
check(seated[2] ~= nil and seated[2].team == 1, 'the second player has a place')

-- and gives it up again
check(xi.ballista.leave(friend), 'a player can leave')
check(friend.zone == TOWN and math.abs(friend.at.x + 1.25) < 0.011, 'and is home where they stood')
tick(11)
players1, bots1 = xi.ballista.counts(1)
check(players1 == 0 and bots1 == 3, 'another bot fills the place')
check(not xi.ballista.join(friend, 1), 'nobody comes back to a match they left')

-- The result
seated[1].points = 12
winner = 0
tick(300)
session.phase = phases.ENDED
tick()
check(host.currency == 12 + 60, 'a win pays 60 and what was earned')
check(host.exp == 0, 'experience waits for the level cap to come off')
tick(xi.ballista.config.returnSeconds + 1)
check(host.exp == math.floor(350 / 3), 'a ten minute match at 40 pays a third of 350')
check(host.zone == TOWN, 'the player is home')
check(xi.ballista.match == nil, 'the field is free again')
local allHome = true
for id in pairs(botIds) do
    allHome = allHome and people[id].zone == TOWN
end

check(allHome and discharged[101], 'the bots are home')
check(next(xi.conflict.diorama.sessions) == nil, 'the session is closed')

-----------------------------------
-- Fewer bots than asked, no reward for standing around, a player who never comes, a restart
-----------------------------------
left, seated = {}, {}
newBots(4)
check(xi.ballista.open(host, { cap = 0, size = 6, minutes = 30 }), 'a match with too few bots opens')
match = xi.ballista.match
check(match.size == 2, 'four bots free: two a side, one bot stays out')
runTimers(host)
tick()
session.phase = phases.MATCH
tick()
tick(60)
host.currency = 0
session.phase = phases.ENDED
tick()
check(host.currency == 0, 'a minute without a point pays nothing')
tick(xi.ballista.config.returnSeconds + 1)

left, seated = {}, {}
newBots(4)
xi.ballista.open(host, { cap = 0, size = 2, minutes = 10 })
host.timers = {}
tick(xi.ballista.config.cancelSeconds + 2)
check(xi.ballista.match == nil and conflict.calledOff > 0, 'called off when its player never arrives, the field freed')

host.zone = FIELD
host.vars['[Ballista]BackZone'] = TOWN
tick()
check(host.zone == TOWN, 'left in the field with no match: sent home')

-----------------------------------
-- The shops
-----------------------------------
local rareFlag = 0x8000
xi.itemFlag    = { RARE = rareFlag }
bit            = bit or require('bit')
GetReadOnlyItem = function(itemId)
    return { getFlag = function()
        return itemId > 10000 and rareFlag or 0
    end }
end

xi.ballista.brennerConfig = xi.ballista.brennerConfig or {}
xi.ballista.games.brenner =
{
    name      = 'Brenner',
    zone      = 44,
    camps     = xi.ballista.camps,
    whyClosed = function() return nil end,
    purse     =
    {
        name = 'Brenner Marks',
        get  = function(player) return player.marks or 0 end,
        take = function(player, amount) player.marks = player.marks - amount end,
    },
}
dofile(root .. 'modules/ballista/lua/ballista_shop.lua')

local shop      = xi.ballista.shop
local silks     = shop.stock.ballista[1].goods[1]
local shihei    = shop.stock.ballista[3].goods[1]
host.currency   = 700
check(shop.buy(host, 'ballista', silks) and host.currency == 400 and host.bag[silks[1]] == 1, 'a costume costs its price')
check(not shop.buy(host, 'ballista', silks) and host.currency == 400, 'a Rare one is sold once')
check(shop.buy(host, 'ballista', shihei) and shop.buy(host, 'ballista', shihei) and host.bag[1179] == 198, 'supplies are sold again')
host.free = 0
check(not shop.buy(host, 'ballista', shihei), 'a full bag takes nothing')
host.free = 10
check(not shop.buy(host, 'brenner', shop.stock.brenner[1].goods[1]), 'Ballista Points do not pay in the Brenner shop')

local seen, isTwice = {}, false
for _, itemId in ipairs(shop.cosmetics()) do
    isTwice      = isTwice or seen[itemId] == true
    seen[itemId] = true
end

check(not isTwice and seen[25777] and not seen[1179], 'each cosmetic is in one shop, and supplies are none')

-----------------------------------
-- Matches at set times
-----------------------------------
dofile(root .. 'modules/ballista/lua/ballista_schedule.lua')

local rules = xi.ballista.config.schedule
clock       = 3600 * 500 - 20 * 60
people      = { [1] = host, [2] = friend }
host.zone, friend.zone = TOWN, TOWN
left, seated, free     = {}, {}, {}
conflict.state         = 4

local function beat(seconds)
    for _ = 1, seconds do
        clock = clock + 1
        xi.ballista.tick()
        xi.ballista.tickSchedule()
    end
end

beat(15 * 60)
check(xi.ballista.signup == nil, 'nothing is scheduled away from the hub')
clock       = 3600 * 500 - 20 * 60
xi.hardcore = { isHub = true }
beat(5 * 60)
check(xi.ballista.signup == nil, 'the list is not open yet')
beat(6 * 60)
check(xi.ballista.signup ~= nil and xi.ballista.signup.startAt == 3600 * 500, 'on the hub the list opens ten minutes before the hour')
host.said = {}
check(xi.ballista.putDown(host), 'a name on the list')
beat(9 * 60 + 5)
check(xi.ballista.match == nil and xi.ballista.signup == nil, 'one player without bots is no match')
check(host.said[#host.said]:find('two players', 1, true) ~= nil, 'and is told so')

beat(3600 - 5 * 60)
local first = xi.ballista.signup.game
xi.ballista.putDown(host)
xi.ballista.putDown(friend)
xi.ballista.takeOff(friend)
xi.ballista.putDown(friend)
xi.ballista.signup.game = 'ballista'
beat(5 * 60)
match = xi.ballista.match
check(match ~= nil and match.players[1].team ~= match.players[2].team, 'two players on the list fight each other')
check(first ~= select(2, pcall(function()
    return rules.games[(500 % #rules.games) + 1]
end)), 'the games take turns')

for id = 11, 14 do
    local extra = newPerson(id, 50)
    check(xi.ballista.join(extra, 0), 'without bots there is room for more')
end

-- Real players with bots about: bots make up the places left over.
local function evenSides(guestCount, botCount)
    xi.ballista.match, xi.ballista.signup = nil, nil
    conflict.state = 4
    left, seated, free = {}, {}, {}
    local guests = {}
    for id = 21, 20 + guestCount do
        table.insert(guests, newPerson(id, 50))
        people[id] = guests[#guests]
    end

    for id = 61, 60 + botCount do
        people[id] = newPerson(id, 50)
        table.insert(free, id)
    end

    local isOpen = xi.ballista.host(guests, { game = 'ballista', cap = 0, size = 18, fill = 4, minutes = 20 })
    local players0, bots0 = xi.ballista.counts(0)
    local players1, bots1 = xi.ballista.counts(1)

    return isOpen and string.format('%d+%d %d+%d', players0, bots0, players1, bots1)
end

check(evenSides(3, 20) == '1+3 2+2', 'three players: bots make it four a side')
check(evenSides(8, 20) == '4+0 4+0', 'eight players need no bot')
check(evenSides(9, 20) == '5+0 4+1', 'nine players: one bot makes the sides even')
check(evenSides(9, 0) == '5+0 4+0', 'nine players without bots still play')

print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
