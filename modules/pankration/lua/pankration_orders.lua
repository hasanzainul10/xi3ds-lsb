-----------------------------------
-- XI: Forever Offline: Pankration, phase 3 (2026-12-12). Orders and temperament.
-- Retail (BG Wiki User:BRP/Pankration, Allakhazam, Pankration): during a match you give orders through the speaking
-- tubes on the command platform. There are 9: two for each lean (tame, wild, defensive, aggressive) and "You're on
-- your own!". Orders shift the monster's temperament and aggressiveness; discipline sets how often it obeys, and rises
-- slowly in matches where its trainer gives orders. A tame, defensive monster holds back and saves its moves, for
-- example to answer the opponent's; a wild, aggressive one uses them early and presses the attack.
-- Retail never published the numbers, so these are ours: which order of a pair is the strong one, the obey chance,
-- how far an order moves the monster, and what the leans do to its moves and stats (see the values below).
-- Not retail yet: the speaking tubes open a two-step menu, not the retail order scene (see EVENTS.md).
-- Pit service at Zandjarl: !pitreset temperament or !pitreset discipline, for jettons.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('pankration_orders')

xi = xi or {}
xi.pankration = xi.pankration or {}

-- The 9 orders. temper moves the monster toward wild (+) or tame (-), aggro toward aggressive (+) or defensive (-).
-- A value of 1 is a strong order and 0.5 a mild one; own is "You're on your own!", which drops the last orders.
xi.pankration.orders =
{
    { text = 'Think, and then think again!',      lean = 'Tame',       temper = -1.0, aggro =  0.0 },
    { text = 'Watch your opponent, then attack!', lean = 'Tame',       temper = -0.5, aggro =  0.0 },
    { text = 'Less thinking, more striking!',     lean = 'Wild',       temper =  0.5, aggro =  0.0 },
    { text = 'Don\'t think, kill!',               lean = 'Wild',       temper =  1.0, aggro =  0.0 },
    { text = 'Guard! Block! Parry! Hold!',        lean = 'Defensive',  temper =  0.0, aggro = -1.0 },
    { text = 'Back off a bit!',                   lean = 'Defensive',  temper =  0.0, aggro = -0.5 },
    { text = 'Give \'em a little more bite!',     lean = 'Aggressive', temper =  0.0, aggro =  0.5 },
    { text = 'Show no mercy!!!',                  lean = 'Aggressive', temper =  0.0, aggro =  1.0 },
    { text = 'You\'re on your own!',              temper =  0.0, aggro =  0.0, own = true },
}

-- The leans in the order the speaking tubes list them.
xi.pankration.orderLeans = { 'Tame', 'Wild', 'Defensive', 'Aggressive' }

-- Seconds between two orders.
xi.pankration.ORDER_SECONDS = 10

-- The chance an order is obeyed, in percent: OBEY_LEAST at discipline 0, rising to OBEY_MOST at MAX_DISCIPLINE.
xi.pankration.OBEY_LEAST     = 25
xi.pankration.OBEY_MOST      = 95
xi.pankration.MAX_DISCIPLINE = 127

-- Discipline gained in a match where you gave at least one order (a rank is 16, so a rank every 4 such matches).
xi.pankration.DISCIPLINE_PER_MATCH = 4

-- How far one match can move temperament and aggressiveness, in raw points (a rank is 2). An obeyed order moves
-- them by its value.
xi.pankration.MOST_TRAINING_PER_MATCH = 2

-- How the monster fights. A lean runs from -1 (extremely tame or defensive) to 1 (extremely wild or aggressive).
-- TP moves: used once TP reaches TP_MIDDLE - TP_SWING * wildness, so a wild monster uses them at 1000 TP and a tame
-- one waits for 3000. A tame monster with 1000 TP or more answers the opponent's spell or TP move with its own.
-- Attack and defense: aggressiveness * STANCE_PERCENT more attack and that much less defense (less attack and more
-- defense when defensive).
xi.pankration.TP_MIDDLE      = 2000
xi.pankration.TP_SWING       = 1000
xi.pankration.TP_LEAST       = 1000
xi.pankration.LOW_HPP        = 25
xi.pankration.STANCE_PERCENT = 15

-- How often the monsters think, and how many thoughts a monster waits after starting a TP move.
xi.pankration.THINK_MS    = 1000
xi.pankration.REST_THINKS = 3

-- Pit service at Zandjarl: what a reset costs, and where temperament and aggressiveness go back to (the middle).
xi.pankration.RESET_JETTONS = 500
xi.pankration.RESET_TEMPER  = 7

xi.zones = xi.zones or {}
xi.zones.The_Colosseum = xi.zones.The_Colosseum or {}
xi.zones.The_Colosseum.npcs = xi.zones.The_Colosseum.npcs or {}
xi.zones.The_Colosseum.npcs.Speaking_Tubes = xi.zones.The_Colosseum.npcs.Speaking_Tubes or {}

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function clamp(value, least, most)
    return math.max(least, math.min(most, value))
end

-- Rounds half away from zero, so -0.5 and 0.5 both count as a point.
local function round(value)
    if value < 0 then
        return -math.floor(-value + 0.5)
    end

    return math.floor(value + 0.5)
end

-----------------------------------
-- The numbers
-----------------------------------
-- A raw temperament or aggressiveness (0-15) and an order's push, as a lean from -1 to 1.
xi.pankration.leanOf = function(raw, push)
    local half = xi.pankration.MAX_TEMPER / 2

    return clamp((raw - half) / half + push, -1, 1)
end

xi.pankration.tpThreshold = function(wildness)
    return clamp(round(xi.pankration.TP_MIDDLE - xi.pankration.TP_SWING * wildness), xi.pankration.TP_LEAST, 3000)
end

xi.pankration.obeyChance = function(discipline)
    local share = clamp(discipline, 0, xi.pankration.MAX_DISCIPLINE) / xi.pankration.MAX_DISCIPLINE

    return round(xi.pankration.OBEY_LEAST + (xi.pankration.OBEY_MOST - xi.pankration.OBEY_LEAST) * share)
end

-- A raw temperament or aggressiveness after a match's training.
xi.pankration.trainedValue = function(raw, training)
    local most  = xi.pankration.MOST_TRAINING_PER_MATCH
    local shift = clamp(round(training), -most, most)

    return clamp(raw + shift, 0, xi.pankration.MAX_TEMPER)
end

-----------------------------------
-- The monsters' minds
-----------------------------------
-- Attack up and defense down for an aggressive monster, the other way for a defensive one.
local function setStance(mob, brain)
    local attack = round(xi.pankration.STANCE_PERCENT * xi.pankration.leanOf(brain.aggressiveness, brain.aggroPush))
    if attack == brain.attack then
        return
    end

    mob:delMod(xi.mod.ATTP, brain.attack)
    mob:delMod(xi.mod.DEFP, -brain.attack)
    mob:addMod(xi.mod.ATTP, attack)
    mob:addMod(xi.mod.DEFP, -attack)
    brain.attack = attack
end

-- Takes a monster's stance off and gives it back its own TP moves, before its slot is used again.
local function clearMind(brain)
    local mob = GetMobByID(brain.mobId)
    if not mob then
        return
    end

    mob:delMod(xi.mod.ATTP, brain.attack)
    mob:delMod(xi.mod.DEFP, -brain.attack)
    brain.attack = 0
    mob:setMobAbilityEnabled(true)
end

-- One thought: use a TP move now, or keep it.
local function think(mob, brain)
    if brain.rest > 0 then
        brain.rest = brain.rest - 1
        return
    end

    if mob:getCurrentAction() == xi.action.category.MOBABILITY_USING then
        return
    end

    local tp = mob:getTP()
    if tp < xi.pankration.TP_LEAST then
        return
    end

    local wildness = xi.pankration.leanOf(brain.temperament, brain.temperPush)
    local useNow   = tp >= xi.pankration.tpThreshold(wildness) or mob:getHPP() < xi.pankration.LOW_HPP

    if not useNow and wildness < 0 then
        local other  = GetMobByID(brain.otherId)
        local action = other and other:getCurrentAction() or xi.action.category.NONE
        useNow = action == xi.action.category.MAGIC_CASTING or action == xi.action.category.MOBABILITY_USING
    end

    if useNow then
        mob:useMobAbility()
        brain.rest = xi.pankration.REST_THINKS
    end
end

local function startThinking(playerId, serial, side)
    local match = xi.pankration.matches[playerId]
    local brain = match.brains[side]
    local mob   = GetMobByID(brain.mobId)

    mob:setMobAbilityEnabled(false)
    setStance(mob, brain)

    local function loop(self)
        local current = xi.pankration.matches[playerId]
        if not current or current.serial ~= serial or current.over or not self:isAlive() then
            return
        end

        setStance(self, brain)
        think(self, brain)
        self:timer(xi.pankration.THINK_MS, loop)
    end

    mob:timer(xi.pankration.THINK_MS, loop)
end

-- pankration_match calls this once both monsters are on the field.
xi.pankration.onMatchStart = function(playerId, match, data, opponent)
    match.brains =
    {
        ally =
        {
            mobId          = match.allyId,
            otherId        = match.foeId,
            temperament    = data.temperament or xi.pankration.RESET_TEMPER,
            aggressiveness = data.aggressiveness or xi.pankration.RESET_TEMPER,
            temperPush     = 0,
            aggroPush      = 0,
            attack         = 0,
            rest           = 0,
        },
        foe =
        {
            mobId          = match.foeId,
            otherId        = match.allyId,
            temperament    = opponent.temperament or xi.pankration.RESET_TEMPER,
            aggressiveness = opponent.aggressiveness or xi.pankration.RESET_TEMPER,
            temperPush     = 0,
            aggroPush      = 0,
            attack         = 0,
            rest           = 0,
        },
    }
    match.training =
    {
        discipline   = data.discipline or 0,
        orders       = 0,
        temper       = 0,
        aggro        = 0,
        nextOrderAt  = 0,
    }

    startThinking(playerId, match.serial, 'ally')
    startThinking(playerId, match.serial, 'foe')
end

-- Writes what a match's orders taught the trainer's monster to their official reflector. Returns a line for them,
-- or nil. (A co-op rival's monster learns from their own orders the same way, pankration_match.lua.)
xi.pankration.trainFromOrders = function(player, training, monsterName)
    if not player or not training or training.orders == 0 then
        return nil
    end

    local item = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    local data = item and item:getExData()
    if not data or (data.poolId or 0) == 0 then
        return nil
    end

    local discipline     = math.min(xi.pankration.MAX_DISCIPLINE, (data.discipline or 0) + xi.pankration.DISCIPLINE_PER_MATCH)
    local temperament    = xi.pankration.trainedValue(data.temperament or 0, training.temper)
    local aggressiveness = xi.pankration.trainedValue(data.aggressiveness or 0, training.aggro)

    item:setExData({ discipline = discipline, temperament = temperament, aggressiveness = aggressiveness })

    return string.format('Your orders trained %s: %s discipline, %s, %s.',
        monsterName,
        xi.pankration.enumName(xi.pankration.discipline, math.floor(discipline / 16)),
        xi.pankration.enumName(xi.pankration.temperament, math.floor(temperament / 2)),
        xi.pankration.enumName(xi.pankration.aggressiveness, math.floor(aggressiveness / 2)))
end

-- pankration_match calls this when the match ends. It clears both monsters, and if the trainer is online, writes what
-- the match taught their monster to the official reflector. Returns a line for the trainer, or nil.
xi.pankration.onMatchEnd = function(match, player)
    if not match.brains then
        return nil
    end

    clearMind(match.brains.ally)
    clearMind(match.brains.foe)

    return xi.pankration.trainFromOrders(player, match.training, match.allyName)
end

-- The side a trainer's orders go to, its training and its monster's name: yours is the ally side, a co-op rival's
-- (phase 5 part 4) the foe side.
xi.pankration.sideOf = function(match, playerId)
    if match.rivalId and match.rivalId == playerId then
        return 'foe', match.rivalTraining, match.foeName
    end

    return 'ally', match.training, match.allyName
end

-----------------------------------
-- Giving an order
-----------------------------------
xi.pankration.giveOrder = function(player, order)
    local match = xi.pankration.matches[player:getID()]
    if not match or match.over or not match.brains then
        system(player, 'The match is over. The speaking tube is silent.')
        return
    end

    -- The special ladder's silent weeks (pankration_special.lua).
    if match.silent then
        system(player, 'This week\'s special ladder is fought without orders. The speaking tube is closed.')
        return
    end

    local side, training, monsterName = xi.pankration.sideOf(match, player:getID())
    local now      = os.time()
    if now < training.nextOrderAt then
        system(player, string.format('%s is still taking in your last order.', monsterName))
        return
    end

    training.nextOrderAt = now + xi.pankration.ORDER_SECONDS
    training.orders      = training.orders + 1

    player:printToPlayer(string.format('"%s"', order.text), xi.msg.channel.SAY, player:getName())

    if math.randomInt(1, 100) > xi.pankration.obeyChance(training.discipline) then
        system(player, string.format('%s ignores your order.', monsterName))
        return
    end

    local brain = match.brains[side]
    if order.own then
        brain.temperPush = 0
        brain.aggroPush  = 0
        system(player, string.format('%s fights its own way.', monsterName))
        return
    end

    if order.temper ~= 0 then
        brain.temperPush = order.temper
        training.temper  = training.temper + order.temper
    end

    if order.aggro ~= 0 then
        brain.aggroPush = order.aggro
        training.aggro  = training.aggro + order.aggro
    end

    system(player, string.format('%s heeds your order.', monsterName))
end

-----------------------------------
-- The speaking tubes
-----------------------------------
local function sendMenu(player, menu)
    player:timer(50, function(p)
        -- (2026-12-18) made to fit the one chat packet a menu travels in (pankration_shop.lua fitMenu)
        p:customMenu(xi.pankration.fitMenu and xi.pankration.fitMenu(p, menu) or menu)
    end)
end

local function leanMenu(player, lean)
    local options = {}

    for _, order in ipairs(xi.pankration.orders) do
        if order.lean == lean then
            table.insert(options, { order.text, function(p)
                xi.pankration.giveOrder(p, order)
            end })
        end
    end

    table.insert(options, { 'Back', function(p)
        xi.pankration.ordersMenu(p)
    end })

    sendMenu(player, { title = string.format('%s orders', lean), options = options })
end

xi.pankration.ordersMenu = function(player)
    local match = xi.pankration.matches[player:getID()]
    if not match then
        return
    end

    local options = {}
    for _, lean in ipairs(xi.pankration.orderLeans) do
        table.insert(options, { string.format('%s orders', lean), function(p)
            leanMenu(p, lean)
        end })
    end

    local own = xi.pankration.orders[#xi.pankration.orders]
    table.insert(options, { own.text, function(p)
        xi.pankration.giveOrder(p, own)
    end })

    local _, _, monsterName = xi.pankration.sideOf(match, player:getID())
    sendMenu(player, { title = string.format('Speaking tube: orders for %s', monsterName), options = options })
end

m:addOverride('xi.zones.The_Colosseum.npcs.Speaking_Tubes.onTrigger', function(player, npc)
    if xi.pankration.startProbe(player) then
        return
    end

    if not xi.pankration.matches[player:getID()] then
        system(player, 'The speaking tube carries your orders to your monster during a match.')
        return
    end

    xi.pankration.ordersMenu(player)
end)

m:addOverride('xi.zones.The_Colosseum.npcs.Speaking_Tubes.onEventUpdate', function(player, csid, option, npc)
    xi.pankration.reportProbe(player, csid, option, 'update')
end)

m:addOverride('xi.zones.The_Colosseum.npcs.Speaking_Tubes.onEventFinish', function(player, csid, option, npc)
    xi.pankration.reportProbe(player, csid, option, 'finish')
end)

-----------------------------------
-- Pit service: !pitreset temperament|discipline, by Zandjarl
-----------------------------------
local resetCommand = {}
resetCommand.cmdprops = { permission = 0, parameters = 's' }

resetCommand.onTrigger = function(player, kindArg)
    local kind = string.lower(kindArg or '')
    if kind ~= 'temperament' and kind ~= 'discipline' then
        system(player, string.format('Usage: !pitreset temperament or !pitreset discipline, by Zandjarl. Either costs %d jettons. Temperament and aggressiveness go back to the middle; discipline goes back to the lowest.', xi.pankration.RESET_JETTONS))
        return
    end

    local zandjarl = nil
    if player:getZoneID() == xi.zone.THE_COLOSSEUM then
        zandjarl = player:getZone():queryEntitiesByName('Zandjarl')[1]
    end

    if not zandjarl or player:checkDistance(zandjarl) > xi.pankration.BUY_BACK_DISTANCE then
        system(player, 'Stand by Zandjarl in The Colosseum for Pit services.')
        return
    end

    if xi.pankration.matches[player:getID()] then
        system(player, 'Finish your match first.')
        return
    end

    local item = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    local data = item and item:getExData()
    if not data or (data.poolId or 0) == 0 then
        system(player, 'Bring the official soul reflector of the monster to reset.')
        return
    end

    local owned = player:getCurrency('jetton')
    if owned < xi.pankration.RESET_JETTONS then
        system(player, string.format('That costs %d jettons, and you have %d.', xi.pankration.RESET_JETTONS, owned))
        return
    end

    if kind == 'temperament' then
        item:setExData({ temperament = xi.pankration.RESET_TEMPER, aggressiveness = xi.pankration.RESET_TEMPER })
    else
        item:setExData({ discipline = 0 })
    end

    player:delCurrency('jetton', xi.pankration.RESET_JETTONS)
    system(player, string.format('Zandjarl took %d jettons and reset your monster\'s %s. You have %d jettons left.', xi.pankration.RESET_JETTONS, kind, owned - xi.pankration.RESET_JETTONS))
end

xi.module.registerCommand('pitreset', resetCommand)

return m
