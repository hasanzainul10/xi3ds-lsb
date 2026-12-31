-----------------------------------
-- New Year, phase 3: the Tenshodo card hunt (XI: Forever Offline seasonal event)
-----------------------------------
-- Retail's "Moogles vs. Goblins" (New Year 2005, rerun about 2010 and from 2014; BG Wiki, New Year 2005 and the
-- Starlight 2010 guide), while the New Year runs (new_year.lua):
--  * Overturned Soil appears in the 12 card-hunt zones (24 each): West Ronfaure, South Gustaberg, East Sarutabaruta,
--    La Theine, Konschtat, Tahrongi, Jugner, Pashhow, Meriphataud, Batallia, Rolanberry and Sauromugue. Goblin Riders
--    on chocobos race from soil to soil and dig them up first if they can. A dug soil comes back after a while.
--  * Examine a soil before the goblins do: a Tenshodo card (the Seven Lucky Gods: Bishamon, Benten, Daikoku,
--    Fukurokuju, Hotei, Jurojin, and the rare Ebisu), or a Wayward Worm that binds you for a moment.
--  * A bigger party finds more: each party member within 20 yalms besides you (squad mates count, the owner's
--    choice) adds a chance of a second card.
--  * The cards are Rare: one of each. A card you already have is left in the ground (the owner's choice; retail
--    took yours away instead).
--  * Trade sets to the card moogle by the event moogles in Northern San d'Oria, Bastok Mines or Windurst Waters:
--      Bishamon + Benten + Daikoku          -> that nation's stove (Poele Classique, Kanonenofen, Pot Topper)
--      Fukurokuju + Hotei + Jurojin         -> that nation's belt (Rabbit, Worm, Mandragora Belt)
--      all seven                            -> that nation's stables neckpiece (Kingdom Stables Collar, Republic
--                                              Stables Medal, Federation Stables Scarf: warps you to its stables)
--
-- !newyear soil [n]   this zone's soil spots and which are up; with n, go to spot n (to check them)
--
-- NOT FROM RETAIL CAPTURES: the soil spots (new_year_cards_data.lua), the odds, how long a soil stays dug, the
-- goblins' pace, the card moogles' spots and all the text (our own, in the chat log). Check them in game.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/npc_util')

local m    = Module:new('new_year_cards')
local DATA = require('modules/custom/lua/new_year_cards_data')

xi = xi or {}
xi.newYear = xi.newYear or {}
local N = xi.newYear
local K = {}
N.cards = K

K.DATA = DATA

K.CARD =
{
    EBISU      = 1749,
    BISHAMON   = 1750,
    HOTEI      = 1751,
    BENTEN     = 1752,
    DAIKOKU    = 1753,
    JUROJIN    = 1754,
    FUKUROKUJU = 1755,
}
K.COMMON = { 1750, 1752, 1753, 1755, 1751, 1754 }
K.NAMES  =
{
    [1749] = 'Ebisu', [1750] = 'Bishamon', [1751] = 'Hotei', [1752] = 'Benten', [1753] = 'Daikoku',
    [1754] = 'Jurojin', [1755] = 'Fukurokuju',
}

K.NATION =
{
    [231] = { key = 'sandoria', stove = 365, belt = 15297, neck = 13179, pos = { -219.8, 7.999, 79.0, 64 } },  -- Northern San d'Oria
    [234] = { key = 'bastok',   stove = 366, belt = 15298, neck = 13180, pos = { -35.0, 0.0, -80.0, 64 } },     -- Bastok Mines
    [238] = { key = 'windurst', stove = 367, belt = 15299, neck = 13181, pos = { -7.5, -1.0, 27.0, 64 } },      -- Windurst Waters
}
local CITY_SCRIPT = { [231] = 'Northern_San_dOria', [234] = 'Bastok_Mines', [238] = 'Windurst_Waters' }

K.WORM_CHANCE   = 0.25
K.EBISU_CHANCE  = 0.05
K.EXTRA_PER     = 0.10  -- second card chance for each party member besides you, within PARTY_RANGE
K.EXTRA_MAX     = 0.50
K.PARTY_RANGE   = 20
K.RESPAWN_S     = 300   -- a dug soil comes back after 5 minutes
K.REACH         = 3     -- yalms: a goblin this close to its soil digs it
K.TICK_MS       = 2000
K.STUCK_TICKS   = 8
K.RIDER_MODEL   = 1249  -- Goblin on Chocobo (the zone data gives the blank model 50)
K.MOOGLE_MODEL  = 82
K.BIND_SECONDS  = 10

local state =
{
    soils   = {}, -- [soil npc id] = { zone, spot index, up = bool, dugAt }
    riders  = {}, -- [rider npc id] = { zone, target, still, lastX, lastZ, gen }
    moogles = {}, -- [zoneId] = dynamic npc id
    shown   = false,
    gen     = 0,
}
K.state = state

-----------------------------------
-- small helpers
-----------------------------------
local function channel(name, fallback)
    return (xi.msg and xi.msg.channel and xi.msg.channel[name]) or fallback
end

local SAY = channel('NS_SAY', 13)
local SYS = channel('SYSTEM_3', 29)

local function tell(player, text)
    player:printToPlayer(text, SYS)
end

local function moogleSay(player, text)
    player:printToPlayer(text, SAY, 'Moogle')
end

local function active()
    return N.state ~= nil and N.state.active == true
end

local function hasItem(player, id)
    local ok, has = pcall(function()
        return player:hasItem(id)
    end)
    return ok and has
end

local function status(name, fallback)
    return (xi.status and xi.status[name]) or fallback
end

local SHOWN  = status('NORMAL', 0)
local HIDDEN = status('DISAPPEAR', 2)

local function now()
    return os.time()
end

-----------------------------------
-- soils
-----------------------------------
local function soilSpot(id)
    local s = state.soils[id]
    local zone = s and DATA[s.zone]
    return zone and zone.spots[s.spot]
end

local function setSoil(id, up)
    local s = state.soils[id]
    local npc = GetNPCByID(id)
    if not s or not npc then
        return
    end

    s.up = up
    s.dugAt = (not up) and now() or nil
    if up then
        local p = soilSpot(id)
        if p then
            npc:setPos(p[1], p[2], p[3])
        end
    end

    npc:setStatus(up and SHOWN or HIDDEN)
end

K.setSoil = setSoil

local function respawnSoils(zoneId)
    local t = now()
    for id, s in pairs(state.soils) do
        if s.zone == zoneId and not s.up and s.dugAt and t - s.dugAt >= K.RESPAWN_S then
            setSoil(id, true)
        end
    end
end

K.respawnSoils = respawnSoils

-- how many party members (squad mates too) stand within range, you included
local function partyNear(player)
    local ok, party = pcall(function()
        return player:getPartyWithTrusts()
    end)
    if not ok or type(party) ~= 'table' or #party == 0 then
        return 1
    end

    local n = 0
    for _, member in ipairs(party) do
        if member:getID() == player:getID() then
            n = n + 1
        else
            local okD, d = pcall(function()
                return player:checkDistance(member)
            end)
            if okD and d <= K.PARTY_RANGE then
                n = n + 1
            end
        end
    end

    return math.max(1, n)
end

K.partyNear = partyNear

local function drawCard()
    if math.random() < K.EBISU_CHANCE then
        return K.CARD.EBISU
    end

    return K.COMMON[math.random(1, #K.COMMON)]
end

-- one card found: given, or left behind when you already have it
local function findCard(player, card)
    local name = K.NAMES[card] .. ' card'
    if hasItem(player, card) then
        tell(player, string.format('You find a %s, but you already carry one, so you leave it in the ground.', name))
        return false
    end

    if npcUtil.giveItem(player, card) then
        return true
    end

    return false
end

K.dig = function(player, soil)
    local s = state.soils[soil:getID()]
    if not s or not s.up then
        return
    end

    setSoil(soil:getID(), false)

    if math.random() < K.WORM_CHANCE then
        tell(player, 'A Wayward Worm wriggles out of the soil and wraps itself around your feet before slithering off!')
        local bind = xi.effect and xi.effect.BIND
        if bind then
            player:addStatusEffect(bind, { power = 1, duration = K.BIND_SECONDS, origin = player })
        end

        return
    end

    tell(player, 'You dig through the Overturned Soil...')
    local first = drawCard()
    findCard(player, first)

    local extra = math.min(K.EXTRA_MAX, (partyNear(player) - 1) * K.EXTRA_PER)
    if extra > 0 and math.random() < extra then
        local second = drawCard()
        if second ~= first then
            tell(player, 'Your party turns up another card nearby!')
            findCard(player, second)
        end
    end
end

-----------------------------------
-- Goblin Riders
-----------------------------------
local function playersNear(zoneId, npc, range)
    local out = {}
    local zone = GetZone(zoneId)
    if not zone then
        return out
    end

    for _, p in pairs(zone:getPlayers()) do
        local ok, d = pcall(function()
            return p:checkDistance(npc)
        end)
        if ok and d <= range then
            table.insert(out, p)
        end
    end

    return out
end

local function pickTarget(zoneId)
    local up = {}
    for id, s in pairs(state.soils) do
        if s.zone == zoneId and s.up then
            table.insert(up, id)
        end
    end

    if #up == 0 then
        return nil
    end

    return up[math.random(1, #up)]
end

local function runTo(rider, p)
    local flags = xi.pathflag and xi.pathflag.RUN or nil
    rider:pathTo(p[1], p[2], p[3], flags)
end

local function riderTick(rider, gen)
    local r = state.riders[rider:getID()]
    if not r or gen ~= state.gen or not state.shown then
        return
    end

    respawnSoils(r.zone)

    local target = r.target and state.soils[r.target]
    if not target or not target.up then
        r.target = pickTarget(r.zone)
        r.still = 0
        local p = r.target and soilSpot(r.target)
        if p then
            runTo(rider, p)
        end
    else
        local soil = GetNPCByID(r.target)
        local ok, d = pcall(function()
            return rider:checkDistance(soil)
        end)
        if ok and d <= K.REACH then
            setSoil(r.target, false)
            for _, p in ipairs(playersNear(r.zone, rider, 50)) do
                tell(p, 'A Goblin Rider gets to the Overturned Soil first and digs it up! "Hee hee! Lucky card mine!"')
            end

            r.target = nil
        else
            local pos = rider:getPos()
            if r.lastX and math.abs(pos.x - r.lastX) + math.abs(pos.z - r.lastZ) < 0.5 then
                r.still = (r.still or 0) + 1
            else
                r.still = 0
            end

            r.lastX, r.lastZ = pos.x, pos.z
            if r.still >= K.STUCK_TICKS then
                r.target = nil -- caught on something: pick another soil
            end
        end
    end

    rider:timer(K.TICK_MS, function(n)
        riderTick(n, gen)
    end)
end

K.riderTick = riderTick

-----------------------------------
-- the card moogles
-----------------------------------
local function hasAll(trade, ids)
    for _, id in ipairs(ids) do
        if trade:getItemQty(id) ~= 1 then
            return false
        end
    end

    return trade:getSlotCount() == #ids and trade:getGil() == 0
end

K.moogleTrigger = function(player, npc)
    moogleSay(player, 'Kupo! The goblins are riding all over the fields digging up the Tenshodo\'s lucky cards! Find them in the Overturned Soil before they do, kupo!')
    local have = {}
    for _, id in ipairs({ 1750, 1752, 1753, 1755, 1751, 1754, 1749 }) do
        if hasItem(player, id) then
            table.insert(have, K.NAMES[id])
        end
    end

    if #have == 0 then
        tell(player, 'Bring me Bishamon, Benten and Daikoku for a stove, Fukurokuju, Hotei and Jurojin for a belt, or all seven Lucky Gods for something very special, kupo!')
    else
        tell(player, 'Your cards: ' .. table.concat(have, ', ') .. '.')
    end
end

K.moogleTrade = function(player, npc, trade)
    local nation = K.NATION[npc:getZoneID()]
    if not nation then
        return
    end

    local prize, set
    local all = { 1750, 1752, 1753, 1755, 1751, 1754, 1749 }
    if hasAll(trade, all) then
        prize, set = nation.neck, all
    elseif hasAll(trade, { 1750, 1752, 1753 }) then
        prize, set = nation.stove, { 1750, 1752, 1753 }
    elseif hasAll(trade, { 1755, 1751, 1754 }) then
        prize, set = nation.belt, { 1755, 1751, 1754 }
    else
        moogleSay(player, 'That\'s not a set, kupo. Three gods for a stove or a belt, or all seven together!')
        return
    end

    if hasItem(player, prize) then
        moogleSay(player, 'You already have that one, kupo! Keep your cards for another set.')
        return
    end

    for _, id in ipairs(set) do
        trade:confirmItem(id, 1)
    end

    player:confirmTrade()
    if npcUtil.giveItem(player, prize) then
        moogleSay(player, 'The Lucky Gods smile on you, kupo! Happy New Year!')
    else
        npcUtil.giveItem(player, set)
        moogleSay(player, 'No room in your bag, kupo. Here are your cards back.')
    end
end

-- talking to the card moogle: phase 4 (new_year_towns.lua) adds the New Year stall in front of the card talk
K.moogleTalk = function(player, npc)
    if N.towns and N.towns.moogleMenu then
        return N.towns.moogleMenu(player, npc, K.moogleTrigger)
    end

    return K.moogleTrigger(player, npc)
end

local function spawnMoogle(zoneId)
    if state.moogles[zoneId] then
        return GetNPCByID(state.moogles[zoneId])
    end

    local zone = GetZone(zoneId)
    local nation = K.NATION[zoneId]
    if not zone or not nation then
        return nil
    end

    local npc = zone:insertDynamicEntity({
        objtype   = xi.objType.NPC,
        name      = 'NewYear_CardMoogle',
        packetName = 'Moogle',
        look      = K.MOOGLE_MODEL,
        x         = nation.pos[1],
        y         = nation.pos[2],
        z         = nation.pos[3],
        rotation  = nation.pos[4],
        widescan  = 1,
        onTrigger = K.moogleTalk,
        onTrade   = K.moogleTrade,
    })
    if npc then
        state.moogles[zoneId] = npc:getID()
    end

    return npc
end

-----------------------------------
-- on and off
-----------------------------------
K.applyZone = function(zoneId, on)
    local d = DATA[zoneId]
    if not d then
        return
    end

    for i, id in ipairs(d.soils) do
        if d.spots[i] then
            state.soils[id] = state.soils[id] or { zone = zoneId, spot = i, up = false }
            setSoil(id, on)
        end
    end

    for _, id in ipairs(d.riders) do
        local rider = GetNPCByID(id)
        if rider then
            if on then
                if not state.riders[id] then
                    state.riders[id] = { zone = zoneId }
                    rider:setModelId(K.RIDER_MODEL)
                    -- a path finder for the goblin (must come before its first timer)
                    rider:initNpcAi()
                end

                local p = d.spots[math.random(1, #d.spots)]
                rider:setPos(p[1], p[2], p[3])
                rider:setStatus(SHOWN)
                state.riders[id].target = nil
                rider:timer(K.TICK_MS, function(n)
                    riderTick(n, state.gen)
                end)
            else
                rider:setStatus(HIDDEN)
            end
        end
    end
end

K.applyAll = function(on)
    state.gen = state.gen + 1
    state.shown = on
    for zoneId in pairs(DATA) do
        local ok, err = pcall(K.applyZone, zoneId, on)
        if not ok then
            print('[new_year] ' .. tostring(err))
        end
    end

    for zoneId in pairs(K.NATION) do
        local ok, err = pcall(function()
            local npc = on and spawnMoogle(zoneId) or (state.moogles[zoneId] and GetNPCByID(state.moogles[zoneId]))
            if npc then
                npc:setStatus(on and SHOWN or HIDDEN)
            end
        end)
        if not ok then
            print('[new_year] ' .. tostring(err))
        end
    end
end

-----------------------------------
-- the soil clicks (the soils are zone NPCs with no script file)
-----------------------------------
local SOIL_IDS = {}
for _, d in pairs(DATA) do
    for _, id in ipairs(d.soils) do
        SOIL_IDS[id] = true
    end
end
K.SOIL_IDS = SOIL_IDS

K.handleTrigger = function(player, npc)
    if not active() or not player or not npc or not SOIL_IDS[npc:getID()] then
        return false
    end

    K.dig(player, npc)
    return true
end

K.wrapInteraction = function()
    if type(InteractionGlobal) ~= 'table' or InteractionGlobal.newYearCardsWrapped then
        return
    end

    local originalTrigger = InteractionGlobal.onTrigger
    InteractionGlobal.onTrigger = function(player, npc, fallbackFn)
        local ok, handled = pcall(K.handleTrigger, player, npc)
        if not ok then
            print('[new_year] ' .. tostring(handled))
        elseif handled then
            return 0
        end

        return originalTrigger(player, npc, fallbackFn)
    end

    InteractionGlobal.newYearCardsWrapped = true
end

-----------------------------------
-- !newyear soil
-----------------------------------
K.soilCommand = function(player, n)
    local zoneId = player:getZoneID()
    local d = DATA[zoneId]
    if not d then
        tell(player, 'There is no card hunt in this zone.')
        return
    end

    local index = tonumber(n)
    if index then
        local p = d.spots[index]
        if not p then
            tell(player, string.format('Soil spots here: 1 to %d.', #d.spots))
            return
        end

        player:setPos(p[1], p[2], p[3])
        tell(player, string.format('Soil spot %d of %d: x %.1f, y %.1f, z %.1f.', index, #d.spots, p[1], p[2], p[3]))
        return
    end

    local up = 0
    for i, id in ipairs(d.soils) do
        if d.spots[i] and state.soils[id] and state.soils[id].up then
            up = up + 1
        end
    end

    tell(player, string.format('%d soil spots here, %d up now (!newyear soil <n> takes you to one):', #d.spots, up))
    for i, p in ipairs(d.spots) do
        local s = state.soils[d.soils[i]]
        tell(player, string.format('  %d: x %.1f, z %.1f, %.0f yalms away, %s', i, p[1], p[3],
            math.sqrt((p[1] - player:getXPos()) ^ 2 + (p[3] - player:getZPos()) ^ 2), (s and s.up) and 'up' or 'dug'))
    end
end

N.extraCommands = N.extraCommands or {}
N.extraCommands.soil = function(player, a2)
    K.soilCommand(player, a2)
end

-----------------------------------
-- hooks
-----------------------------------
if N.onChange then
    N.onChange(function(on)
        K.applyAll(on)
    end)
end

m:addOverride('xi.server.onServerStart', function()
    super()
    K.wrapInteraction()
end)

return m
