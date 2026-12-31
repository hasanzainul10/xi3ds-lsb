-----------------------------------
-- XI: Forever Offline: Ballista and Brenner on demand, the way in (2026-12-21): the !pvp command, and "Play now" at the city
-- Pursuivants (Ru'Lude Gardens, Port Bastok, Windurst Waters, Northern San d'Oria, Aht Urhgan Whitegate).
-- !ballista stays the GM command of the match engine.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('ballista_menu')

xi = xi or {}
xi.ballista = xi.ballista or {}

local config = xi.ballista.config

-- What each player picked last, so the menu opens on it.
local picks = {}

local function picksOf(player)
    local id = player:getID()
    picks[id] = picks[id] or { game = 'ballista', cap = 0, size = 4, minutes = 15 }

    return picks[id]
end

local function show(player, menu)
    -- One menu closes before the next opens.
    player:timer(100, function(timed)
        timed:customMenu(xi.pankration and xi.pankration.fitMenu and xi.pankration.fitMenu(timed, menu) or menu)
    end)
end

local function tell(player, text, ...)
    xi.ballista.say(player, string.format('[PvP] ' .. text, ...))
end

local function capName(cap)
    return cap == 0 and 'No cap' or string.format('Level %d', cap)
end

local openMain
local openOffer

local function close()
end

-----------------------------------
-- A match of your own
-----------------------------------
-- A list of values to pick one from, then back to the offer.
local function choose(player, title, values, name, onPick)
    local options = {}
    for _, value in ipairs(values) do
        local function pick(chooser)
            onPick(picksOf(chooser), value)
            openOffer(chooser)
        end

        table.insert(options, { name(value), pick })
    end

    show(player, { title = title, options = options })
end

local howTo =
{
    ballista = 'Off to the field. /quarry digs, a kill opens the rook, then throw your petras at it.',
    brenner  = 'Off to the island. Beat down their lit burners, take the open flame, and light your cold ones with it.',
}

local function start(player)
    local pick = picksOf(player)
    if not xi.ballista.bots.isAnyOnline() then
        local isCalled, why = xi.ballista.callPlayers(player, pick)
        if isCalled then
            tell(player, 'There are no bots here, so I called for players. It starts in %s if someone comes. You are on the list.',
                xi.ballista.waitText(config.schedule.callSeconds))
        else
            tell(player, 'Not now: %s.', why)
        end

        return
    end

    local isOpen, why = xi.ballista.open(player, pick)
    if not isOpen then
        tell(player, 'Not now: %s.', why)
        return
    end

    local match = xi.ballista.match
    if match.size < match.asked then
        tell(player, 'Only %d a side: too few bots of this level are free.', match.size)
    end

    tell(player, '%s Your squad waits here.', howTo[pick.game])
end

local function chooseSize(player)
    choose(player, 'Players a side', config.teamSizes, tostring, function(pick, value)
        pick.size = value
    end)
end

local function chooseCap(player)
    choose(player, 'Level cap', config.levelCaps, capName, function(pick, value)
        pick.cap = value
    end)
end

local function minutesName(value)
    return string.format('%d min', value)
end

local function chooseMinutes(player)
    choose(player, 'Match length', config.minutes, minutesName, function(pick, value)
        pick.minutes = value
    end)
end

openOffer = function(player)
    local pick = picksOf(player)
    show(player,
    {
        title   = xi.ballista.games[pick.game].name,
        options =
        {
            { 'Start', start },
            { string.format('Side: %d players', pick.size), chooseSize },
            { string.format('Cap: %s', capName(pick.cap)), chooseCap },
            { string.format('Time: %s', minutesName(pick.minutes)), chooseMinutes },
            { 'Back', openMain },
        },
    })
end

-----------------------------------
-- The shops
-----------------------------------
local openShop

local function confirm(player, gameKey, shelf, row)
    local function back(buyer)
        openShop(buyer, gameKey, shelf)
    end

    local function buy(buyer)
        local isBought, why = xi.ballista.shop.buy(buyer, gameKey, row)
        if isBought then
            local purse = xi.ballista.games[gameKey].purse
            tell(buyer, 'You bought %s. You have %d %s left.', row[2], purse.get(buyer), purse.name)
        else
            tell(buyer, 'No sale: %s.', why)
        end

        back(buyer)
    end

    show(player, { title = string.format('%s for %d?', row[2], row[3]), options = { { 'Buy', buy }, { 'Back', back } } })
end

local function openShelves(player, gameKey)
    local options = {}
    for _, shelf in ipairs(xi.ballista.shop.stock[gameKey]) do
        local function open(chooser)
            openShop(chooser, gameKey, shelf)
        end

        table.insert(options, { shelf.name, open })
    end

    table.insert(options, { 'Back', openMain })

    local purse = xi.ballista.games[gameKey].purse
    show(player, { title = string.format('%s: %d', purse.name, purse.get(player)), options = options })
end

-- A long shelf goes on behind "More", which show() puts in.
openShop = function(player, gameKey, shelf)
    local function back(chooser)
        openShelves(chooser, gameKey)
    end

    local options = {}
    for _, row in ipairs(shelf.goods) do
        local function pick(chooser)
            confirm(chooser, gameKey, shelf, row)
        end

        table.insert(options, { string.format('%s: %d', row[2], row[3]), pick })
    end

    table.insert(options, { 'Back', back })

    local purse = xi.ballista.games[gameKey].purse
    show(player, { title = string.format('%s (you have %d)', shelf.name, purse.get(player)), options = options })
end

local function openRewards(player)
    local function ballistaShop(chooser)
        openShelves(chooser, 'ballista')
    end

    local function brennerShop(chooser)
        openShelves(chooser, 'brenner')
    end

    show(player,
    {
        title   = 'Rewards',
        options =
        {
            { 'Ballista shop', ballistaShop },
            { 'Brenner shop', brennerShop },
            { 'Back', openMain },
        },
    })
end

-----------------------------------
-- The match that is on, and the one to come
-----------------------------------
local function leave(player)
    local hasLeft, why = xi.ballista.leave(player)
    if not hasLeft then
        tell(player, 'Not now: %s.', why)
    end
end

local function addRunning(player, match, options)
    if match.players[player:getID()] then
        table.insert(options, { 'Leave the match', leave })
        return
    end

    if match.phase == 'ended' then
        return
    end

    for teamIdx = 0, 1 do
        local function join(chooser)
            local hasJoined, why = xi.ballista.join(chooser, teamIdx)
            if not hasJoined then
                tell(chooser, 'Not now: %s.', why)
            end
        end

        local players, bots = xi.ballista.counts(teamIdx)
        table.insert(options, { string.format('Join %s (%d+%d bots)', xi.ballista.teamName[teamIdx], players, bots), join })
    end
end

local function addSignup(player, signup, options)
    local function signOff(chooser)
        xi.ballista.takeOff(chooser)
        tell(chooser, 'You are off the list.')
    end

    local function signOn(chooser)
        local isDown, why = xi.ballista.putDown(chooser)
        if not isDown then
            tell(chooser, 'Not now: %s.', why)
            return
        end

        local left = math.max(0, signup.startAt - GetSystemTime())
        tell(chooser, 'You are on the list. %s, %s, starts in %s and takes you there by itself.', xi.ballista.games[signup.game].name, capName(signup.cap):lower(),
            xi.ballista.waitText(left))
    end

    if signup.names[player:getID()] then
        table.insert(options, { 'Take me off the list', signOff })
    else
        table.insert(options, { string.format('Sign up: %s (%d so far)', xi.ballista.games[signup.game].name, xi.ballista.signupCount(signup)), signOn })
    end
end

local function offer(gameKey)
    return function(player)
        picksOf(player).game = gameKey
        openOffer(player)
    end
end

openMain = function(player)
    local match   = xi.ballista.match
    local signup  = xi.ballista.signup
    local options = {}
    local title   = 'Player against player'

    if match then
        title = string.format('%s: %s', match.game.name, match.game.status and match.isFighting and match.game.status(match) or capName(match.cap))
        addRunning(player, match, options)
    else
        table.insert(options, { 'Play Ballista', offer('ballista') })
        table.insert(options, { 'Play Brenner', offer('brenner') })
    end

    if signup then
        addSignup(player, signup, options)
    end

    table.insert(options, { 'Rewards', openRewards })
    table.insert(options, { 'Close', close })

    show(player, { title = title, options = options })

    local nextName, nextCap, nextIn = xi.ballista.nextScheduled()
    if nextName and not signup then
        tell(player, 'The next match for everyone: %s, %s, in %s.', nextName, capName(nextCap):lower(), xi.ballista.waitText(nextIn))
    end
end

xi.ballista.openMenu = openMain

xi.module.registerCommand('pvp',
{
    cmdprops =
    {
        permission = 0,
        parameters = 's',
    },

    onTrigger = function(player)
        openMain(player)
    end,
})

m:addOverride('xi.conflict.pursuivant.onTrigger', function(player, npc)
    local schedule = super

    -- No bot players on this server: there is nothing to offer beside the schedule.
    if
        not xi.ballista.match and
        not xi.ballista.signup and
        not xi.ballista.bots.isAnyOnline()
    then
        schedule(player, npc)
        return
    end

    local function openSchedule(chooser)
        schedule(chooser, npc)
    end

    show(player,
    {
        title   = 'Ballista',
        options =
        {
            { 'Play now', openMain },
            { 'Scheduled matches', openSchedule },
            { 'Close', close },
        },
    })
end)

return m
