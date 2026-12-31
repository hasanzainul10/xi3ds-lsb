-----------------------------------
-- New Year, phase 1: the lucky creature families (XI: Forever Offline seasonal event)
-----------------------------------
-- While the New Year runs (new_year.lua: Dec 31 - Jan 16, or the launcher / !newyear), the year's zodiac family walks
-- a loop in each of the 25 field zones retail used (new_year_routes.lua), and shows on wide scan.
--
-- Trade any family member anything (retail's loop):
--  * an item: one of it is used up, and you get either a short buff for you and your party (squad mates included,
--    within 20 yalms) or a prize: a New Year's Gift, a Galette des Rois, a Cait Sith Carving, a Kagami Mochi, a
--    Qiqirn Sack or the year's own prize (below). The animal's favourite food makes its prize three times as likely.
--  * gil alone: never used up (retail 2026), you always get a buff.
--  * Rare items you already have are not given again: the roll moves on to something you can take.
--
-- The year's own prize (the retail year it came from):
--   Rat: Snowman Knight, Miner, Mage (2008)      Ox: Buffalo Milk Case (2009)
--   Tiger: Qiqirn Sack, Feline Hagoita (2022)    Rabbit: Gyokuto Obi (2011), Kagami Mochi (2023)
--   Dragon: Snowman Cap (2012)                   Snake: Janus Guard (2013)
--   Horse: Okadomatsu, Hagoita (2014)            Sheep: Lamb Carving (2015)
--   Monkey, Rooster, Dog: none (retail gave buffs and the shared prizes)   Boar: Floral Hagoita (2019)
-- Favourite foods: Sheep Napa or La Theine Cabbage (2015), Rabbit San d'Orian Carrot (2023), Tiger meat (2022),
-- Rooster Gysahl Greens, Dog a Bone Chip (ours).
--
-- Later phases: the Ox's cowbells and mounts at Macchi Gazlitah, the Snake's tokens and the Dog's New Year's Pouch
-- (phase 4); bot players following the families (phase 5).
--
-- The owner's choices (2026-12-18): later years' prizes on (N.LATER = false keeps only the 2003-2008 ones), one
-- family per zone on wide scan, squad mates share the buffs, no petrification.
--
-- !newyear where          the family in this zone: who leads it and how far away it is
-- !newyear route [n]      this zone's route points; with n, go to point n (to check the route)
--
-- NOT FROM RETAIL CAPTURES: the routes (retail families wandered), the models marked GUESS, the odds, the buff
-- strengths and the creatures' lines (our own, in the chat log). Check them in game.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/npc_util')

local m      = Module:new('new_year_creatures')
local ROUTES = require('modules/custom/lua/new_year_routes')

xi = xi or {}
xi.newYear = xi.newYear or {}
local N = xi.newYear
local C = {}
N.creatures = C

-- false: only the 2003-2008 prizes (New Year's Gift, the Snowman furnishings), the plan's "later years' prizes" choice
if N.LATER == nil then
    N.LATER = true
end

C.ROUTES = ROUTES

-- Each family: its members' names and models, leader first (names from retail, see new_year.lua N.ANIMALS)
C.FAMILIES =
{
    rat     = { { 'Lucky Mouse', 1581 }, { 'Lucky Rat', 1735 } },                           -- Qiqirn (GUESS which is which)
    ox      = { { 'Felific Buffalo', 1357 } },                                             -- the Ranchers were townsfolk: left out
    tiger   = { { 'Waghoba', 308 } },
    rabbit  = { { 'Celebratory Coney', 335 }, { 'Harbinger Hare', 268 }, { 'Revelry Rarab', 269 },
                { 'Bountiful Bunny', 270 }, { 'Rejoicing Rabbit', 268 } },
    dragon  = { { 'Dragatama', 1097 }, { 'Wassailer Whitby', 318 }, { 'Lucky Ladon', 398 },  -- Dragatama: the Memory
                { 'Delightful Drake', 24 }, { 'Auspicious Ajattara', 761 } },                -- Receptacle, as in retail
    snake   = { { 'Fortuitous Leviathan', 20 }, { 'Gleeful Gukumatz', 2015 }, { 'Celebratory Kukulkan', 2015 } },
    horse   = { { 'Mirthful Ixion', 2435 }, { 'Gleeful Alicorn', 2434 } },
    sheep   = { { 'Fortune Ram', 344 }, { 'Bless Ewe', 340 }, { 'Merry Mary', 341 },
                { 'Happy Baabaa', 342 }, { 'Lucky Lamb', 2948 } },                           -- Lucky Lamb: the pet sheep (GUESS)
    monkey  = { { 'Papa Monkey', 416 }, { 'Mama Monkey', 417 }, { 'See-No-Evil', 418 },     -- Opo-opo (GUESS: retail's
                { 'Hear-No-Evil', 418 }, { 'Speak-No-Evil', 419 } },                         -- 2004 model is unknown)
    rooster = { { 'Smiling Chocobo', 86 }, { 'Felicitous Chocobo', 89 }, { 'Elated Cockatrice', 288 },
                { 'Mirthful Hatchling', 289 } },                                             -- Hatchling: GUESS
    dog     = { { 'Festive Fenrir', 17 } },
    boar    = { { 'Wood Bugard', 1351 }, { 'Fire Bugard', 1351 }, { 'Earth Bugard', 1351 },
                { 'Gold Bugard', 1352 }, { 'Water Bugard', 1352 } },
}

-- the voice of each family in the chat log (our own)
C.SOUND =
{
    rat = 'Squeak!', ox = 'Mooo!', tiger = 'Grrrowl!', rabbit = 'Hop hop!', dragon = 'Rrrawr!', snake = 'Hsss!',
    horse = 'Neigh!', sheep = 'Baa!', monkey = 'Ook ook!', rooster = 'Kweh!', dog = 'Awooo!', boar = 'Snort!',
}

local ITEM =
{
    NEW_YEARS_GIFT = { 4176, 4177, 4178 },  -- three kinds (the language written on it); each is Rare
    GALETTE        = 5875,
    CAIT_SITH      = 3695,
    KAGAMI_MOCHI   = 3754,
    QIQIRN_SACK    = 3750,
}

-- the shared prizes: weight, and whether it is from after 2008 (N.LATER)
C.POOL =
{
    { id = 'gift',             weight = 40, later = false },
    { id = ITEM.GALETTE,       weight = 25, later = true  },
    { id = ITEM.CAIT_SITH,     weight = 6,  later = true  },
    { id = ITEM.KAGAMI_MOCHI,  weight = 4,  later = true  },
    { id = ITEM.QIQIRN_SACK,   weight = 4,  later = true  },
}

-- each year's own prize: its items, and whether it is from after 2008
C.SIGNATURE =
{
    rat     = { items = { 176, 177, 178 },  later = false }, -- Snowman Knight, Miner, Mage
    ox      = { items = { 461 },            later = true  }, -- Buffalo Milk Case
    tiger   = { items = { 3750, 22045 },    later = true  }, -- Qiqirn Sack, Feline Hagoita
    rabbit  = { items = { 15860, 3754 },    later = true  }, -- Gyokuto Obi, Kagami Mochi
    dragon  = { items = { 10875 },          later = true  }, -- Snowman Cap
    snake   = { items = { 10808 },          later = true  }, -- Janus Guard
    horse   = { items = { 100, 21117 },     later = true  }, -- Okadomatsu, Hagoita
    sheep   = { items = { 3693 },           later = true  }, -- Lamb Carving
    boar    = { items = { 22039 },          later = true  }, -- Floral Hagoita
}
C.SIGNATURE_WEIGHT = 12
C.FOOD_BOOST       = 3

C.FOODS =
{
    sheep   = { 5235, 4366 },                                    -- Napa, La Theine Cabbage
    rabbit  = { 4389 },                                          -- San d'Orian Carrot
    tiger   = { 4358, 4372, 4359, 5152, 4435, 4377, 5755 },      -- meat
    rooster = { 4545 },                                          -- Gysahl Greens
    dog     = { 880 },                                           -- Bone Chip
}

-- how likely a traded item gives a buff (else a prize); the favourite food gives fewer buffs and more prizes
C.BUFF_CHANCE      = 0.55
C.BUFF_CHANCE_FOOD = 0.35
C.BUFF_RANGE       = 20

-- retail 2004's 30-60 second buffs (Protect, Shell, Blaze Spikes, Enfire), plus Regen and Refresh (ours)
C.BUFFS =
{
    { name = 'Protect',      effect = 'PROTECT',      power = 20,   seconds = 60 },
    { name = 'Shell',        effect = 'SHELL',        power = 1055, seconds = 60 },
    { name = 'Regen',        effect = 'REGEN',        power = 3,    seconds = 60, tick = 3 },
    { name = 'Refresh',      effect = 'REFRESH',      power = 1,    seconds = 60, tick = 3 },
    { name = 'Blaze Spikes', effect = 'BLAZE_SPIKES', power = 5,    seconds = 45 },
}

C.FOLLOW_MS    = 2500 -- how often followers catch up and the leader is checked
C.PAUSE_MS     = { 4000, 9000 }
C.STUCK_CHECKS = 6    -- checks without moving (about 15 s) before the leader is sent on to its next point

local state =
{
    zones = {}, -- [zoneId] = { [animal key] = { ids = { leader id, ... }, points = { {x,y,z}, ... }, at = 1 } }
    shown = {}, -- [zoneId] = animal key shown now
}
C.state = state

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

local function creatureSay(player, npc, text)
    player:printToPlayer(text, SAY, npc:getPacketName())
end

local function rnd(a, b)
    return math.random(a, b)
end

local function familyOf(key)
    return C.FAMILIES[key] or {}
end

-- the family and its record for an NPC id
local function findMember(npcId)
    for zoneId, byKey in pairs(state.zones) do
        for key, fam in pairs(byKey) do
            for index, id in ipairs(fam.ids) do
                if id == npcId then
                    return fam, key, index, zoneId
                end
            end
        end
    end

    return nil
end

C.findMember = findMember

-----------------------------------
-- the prizes
-----------------------------------
local function hasAny(player, id)
    local ok, has = pcall(function()
        return player:hasItem(id)
    end)
    return ok and has
end

local function isFood(key, itemId)
    for _, id in ipairs(C.FOODS[key] or {}) do
        if id == itemId then
            return true
        end
    end

    return false
end

-- the prizes this player can take now, with their weights
C.prizes = function(player, key, food)
    local out = {}
    for _, p in ipairs(C.POOL) do
        if N.LATER or not p.later then
            if p.id == 'gift' then
                for _, id in ipairs(ITEM.NEW_YEARS_GIFT) do
                    if not hasAny(player, id) then
                        table.insert(out, { id = id, weight = p.weight })
                        break
                    end
                end
            elseif p.id == ITEM.GALETTE or not hasAny(player, p.id) then
                table.insert(out, { id = p.id, weight = p.weight })
            end
        end
    end

    local sig = C.SIGNATURE[key]
    if sig and (N.LATER or not sig.later) then
        local own = {}
        for _, id in ipairs(sig.items) do
            if not hasAny(player, id) then
                table.insert(own, id)
            end
        end

        for _, id in ipairs(own) do
            local w = C.SIGNATURE_WEIGHT / #own
            if food then
                w = w * C.FOOD_BOOST
            end

            -- the same item may be in the pool too (Kagami Mochi, Qiqirn Sack): add its weight there
            local merged = false
            for _, p in ipairs(out) do
                if p.id == id then
                    p.weight = p.weight + w
                    merged = true
                end
            end

            if not merged then
                table.insert(out, { id = id, weight = w })
            end
        end
    end

    return out
end

local function pickWeighted(list)
    local total = 0
    for _, p in ipairs(list) do
        total = total + p.weight
    end

    if total <= 0 then
        return nil
    end

    local r = math.random() * total
    for _, p in ipairs(list) do
        r = r - p.weight
        if r <= 0 then
            return p
        end
    end

    return list[#list]
end

-- a buff for the player and their party (squad mates too) within range
C.blessParty = function(player)
    local b = C.BUFFS[rnd(1, #C.BUFFS)]
    local effect = xi.effect and xi.effect[b.effect]
    if not effect then
        return nil
    end

    local members = {}
    local ok, party = pcall(function()
        return player:getPartyWithTrusts()
    end)
    if ok and type(party) == 'table' and #party > 0 then
        members = party
    else
        members = { player }
    end

    local count = 0
    for _, member in ipairs(members) do
        local near = member:getID() == player:getID()
        if not near then
            local okD, d = pcall(function()
                return player:checkDistance(member)
            end)
            near = okD and d <= C.BUFF_RANGE
        end

        if near and member:isAlive() then
            member:delStatusEffect(effect)
            member:addStatusEffect(effect, { power = b.power, duration = b.seconds, origin = player, tick = b.tick })
            count = count + 1
        end
    end

    return b, count
end

-----------------------------------
-- trades and talk
-----------------------------------
local GIL = 65535

local function firstItemSlot(trade)
    for slot = 0, 7 do
        local id = trade:getItemId(slot)
        if id ~= nil and id ~= 0 and id ~= GIL then
            return slot, id
        end
    end

    return nil
end

local function giveBuff(player, npc, key)
    local b, count = C.blessParty(player)
    if not b then
        return
    end

    creatureSay(player, npc, C.SOUND[key] or '!')
    if count > 1 then
        tell(player, string.format('The %s\'s good fortune rubs off on your party: %s.', npc:getPacketName(), b.name))
    else
        tell(player, string.format('The %s\'s good fortune rubs off on you: %s.', npc:getPacketName(), b.name))
    end
end

C.onTrade = function(player, npc, trade)
    if not N.state or not N.state.active then
        return
    end

    local _, key = findMember(npc:getID())
    key = key or (N.animal and N.animal().key)

    local slot, itemId = firstItemSlot(trade)
    if not slot then
        if trade:getGil() > 0 then
            -- gil alone is never used up (retail 2026): the trade comes back, you get a buff
            giveBuff(player, npc, key)
        end

        return
    end

    trade:confirmSlot(slot, 1)
    player:confirmTrade()

    -- later phases' extra gifts (phase 4: the Ox's cowbells, the Alicorn mount); one that gives something ends the roll
    for _, hook in ipairs(N.creatureHooks or {}) do
        local ok, gave = pcall(hook, player, npc, key, itemId)
        if ok and gave then
            return
        end
    end

    local food = isFood(key, itemId)
    if math.random() < (food and C.BUFF_CHANCE_FOOD or C.BUFF_CHANCE) then
        giveBuff(player, npc, key)
        return
    end

    local prize = pickWeighted(C.prizes(player, key, food))
    if prize and npcUtil.giveItem(player, prize.id) then
        creatureSay(player, npc, (C.SOUND[key] or '!') .. ' ' .. (C.SOUND[key] or '!'))
        return
    end

    -- nothing left to give (or no room): a buff instead
    giveBuff(player, npc, key)
end

C.onTrigger = function(player, npc)
    local _, key = findMember(npc:getID())
    creatureSay(player, npc, C.SOUND[key] or '!')
    tell(player, string.format('The %s looks at your hands hopefully. It seems to want you to trade it something.', npc:getPacketName()))
end

-----------------------------------
-- walking
-----------------------------------
local function pointsFor(zone, zoneId)
    local out = {}
    for _, p in ipairs((ROUTES[zoneId] or {}).points or {}) do
        local x, y, z = p[1], p[2], p[3]
        local ok, snapped = pcall(function()
            return zone:findClosestNavPoint({ x = x, y = y, z = z })
        end)
        if ok and type(snapped) == 'table' and snapped.x then
            x, y, z = snapped.x, snapped.y, snapped.z
        end

        table.insert(out, { x = x, y = y, z = z })
    end

    return out
end

C.pointsFor = pointsFor

local function familyVisible(fam)
    return fam.visible == true
end

local function walkLeaderTo(npc, fam, index)
    local p = fam.points[index]
    if not p then
        return
    end

    fam.at = index
    fam.still = 0
    npc:pathTo(p.x, p.y, p.z)
end

local function nextIndex(fam)
    if #fam.points == 0 then
        return nil
    end

    return (fam.at % #fam.points) + 1
end

C.leaderPathComplete = function(npc)
    local fam = findMember(npc:getID())
    if not fam or not familyVisible(fam) then
        return
    end

    fam.paused = true
    npc:timer(rnd(C.PAUSE_MS[1], C.PAUSE_MS[2]), function(n)
        fam.paused = false
        if familyVisible(fam) then
            local i = nextIndex(fam)
            if i then
                walkLeaderTo(n, fam, i)
            end
        end
    end)
end

-- followers keep up with the leader, and a leader that has not moved for a while goes on to its next point
local function tick(leader, fam, gen)
    if not familyVisible(fam) or gen ~= fam.gen then
        if gen == fam.gen then
            fam.ticking = false
        end

        return
    end

    local lp = leader:getPos()
    if fam.lastX and not fam.paused then
        local moved = math.abs(lp.x - fam.lastX) + math.abs(lp.z - fam.lastZ)
        if moved < 0.5 then
            fam.still = (fam.still or 0) + 1
        else
            fam.still = 0
        end
    end

    fam.lastX, fam.lastZ = lp.x, lp.z

    if (fam.still or 0) >= C.STUCK_CHECKS then
        local i = nextIndex(fam)
        if i then
            fam.stuckTimes = (fam.stuckTimes or 0) + 1
            if fam.stuckTimes >= 3 then
                -- caught on something three times running: put it on its next point
                local p = fam.points[i]
                leader:setPos(p.x, p.y, p.z)
                fam.stuckTimes = 0
            end

            walkLeaderTo(leader, fam, i)
        end
    end

    for index = 2, #fam.ids do
        local f = GetNPCByID(fam.ids[index])
        if f then
            local angle = (index - 1) * (2 * math.pi / math.max(1, #fam.ids - 1))
            local tx = lp.x + 3 * math.cos(angle)
            local tz = lp.z + 3 * math.sin(angle)
            local fp = f:getPos()
            local dx, dz = fp.x - tx, fp.z - tz
            if dx * dx + dz * dz > 6 then
                if (dx * dx + dz * dz) > 60 * 60 then
                    f:setPos(tx, lp.y, tz)
                else
                    f:pathTo(tx, lp.y, tz)
                end
            end
        end
    end

    leader:timer(C.FOLLOW_MS, function(n)
        tick(n, fam, gen)
    end)
end

local function startWalking(fam)
    local leader = GetNPCByID(fam.ids[1])
    if not leader or fam.ticking then
        return
    end

    -- a new walk: an older tick chain (from before the family was hidden) sees the new number and stops
    fam.ticking = true
    fam.gen = (fam.gen or 0) + 1
    local gen = fam.gen
    leader:timer(2000, function(n)
        if not familyVisible(fam) or gen ~= fam.gen then
            return
        end

        local i = nextIndex(fam)
        if i then
            walkLeaderTo(n, fam, i)
        end

        tick(n, fam, gen)
    end)
end

-----------------------------------
-- showing and hiding
-----------------------------------
local function setVisible(fam, on)
    fam.visible = on
    if not on then
        fam.ticking = false
    end

    for _, id in ipairs(fam.ids) do
        local npc = GetNPCByID(id)
        if npc then
            npc:setStatus(on and xi.status.NORMAL or xi.status.DISAPPEAR)
        end
    end
end

local function spawnFamily(zone, zoneId, key)
    local points = pointsFor(zone, zoneId)
    if #points == 0 then
        return nil
    end

    local start = points[1]
    local fam = { ids = {}, points = points, at = 1, key = key }
    for index, member in ipairs(familyOf(key)) do
        local angle = (index - 1) * 1.3
        local npc = zone:insertDynamicEntity({
            objtype        = xi.objType.NPC,
            name           = 'NewYear_' .. key .. '_' .. index,
            packetName     = member[1],
            look           = member[2],
            x              = start.x + (index > 1 and 3 * math.cos(angle) or 0),
            y              = start.y,
            z              = start.z + (index > 1 and 3 * math.sin(angle) or 0),
            rotation       = rnd(0, 255),
            widescan       = 1,
            onTrade        = C.onTrade,
            onTrigger      = C.onTrigger,
            onPathComplete = index == 1 and C.leaderPathComplete or nil,
        })

        if npc then
            -- gives the NPC a path finder (must come before its first timer)
            npc:initNpcAi()
            table.insert(fam.ids, npc:getID())
        end
    end

    if #fam.ids == 0 then
        return nil
    end

    return fam
end

-- show this year's family in a zone (made the first time) and hide any other
C.applyZone = function(zoneId, on)
    local zone = GetZone(zoneId)
    if not zone then
        return
    end

    state.zones[zoneId] = state.zones[zoneId] or {}
    local key = N.animal().key
    for k, fam in pairs(state.zones[zoneId]) do
        if k ~= key or not on then
            if fam.visible then
                setVisible(fam, false)
            end
        end
    end

    if not on then
        state.shown[zoneId] = nil
        return
    end

    local fam = state.zones[zoneId][key]
    if not fam then
        fam = spawnFamily(zone, zoneId, key)
        if not fam then
            return
        end

        state.zones[zoneId][key] = fam
    end

    setVisible(fam, true)
    state.shown[zoneId] = key
    startWalking(fam)
end

C.applyAll = function(on)
    for zoneId in pairs(ROUTES) do
        local ok, err = pcall(C.applyZone, zoneId, on)
        if not ok then
            print('[new_year] ' .. tostring(err))
        end
    end
end

-----------------------------------
-- !newyear where / route
-----------------------------------
local function compass(dx, dz)
    local dirs = { 'east', 'northeast', 'north', 'northwest', 'west', 'southwest', 'south', 'southeast' }
    local a = math.atan2(-dz, dx)
    local i = math.floor(((a / (2 * math.pi)) * 8) + 0.5) % 8
    return dirs[i + 1]
end

C.where = function(player)
    local zoneId = player:getZoneID()
    local key = state.shown[zoneId]
    local fam = key and state.zones[zoneId] and state.zones[zoneId][key]
    if not fam then
        tell(player, 'No New Year family walks in this zone right now.')
        return
    end

    local leader = GetNPCByID(fam.ids[1])
    if not leader then
        return
    end

    local pp, lp = player:getPos(), leader:getPos()
    tell(player, string.format('%s leads the %s family here, %.0f yalms to the %s (point %d of %d).',
        leader:getPacketName(), N.animal().name, player:checkDistance(leader), compass(lp.x - pp.x, lp.z - pp.z), fam.at, #fam.points))
end

C.route = function(player, n)
    local zoneId = player:getZoneID()
    if not ROUTES[zoneId] then
        tell(player, 'This zone has no New Year route.')
        return
    end

    local zone = player:getZone()
    local points = pointsFor(zone, zoneId)
    local index = tonumber(n)
    if index then
        local p = points[index]
        if not p then
            tell(player, string.format('Route points here: 1 to %d.', #points))
            return
        end

        player:setPos(p.x, p.y, p.z)
        tell(player, string.format('Route point %d of %d: x %.1f, y %.1f, z %.1f.', index, #points, p.x, p.y, p.z))
        return
    end

    tell(player, string.format('This zone\'s New Year route has %d points (!newyear route <n> takes you to one):', #points))
    for i, p in ipairs(points) do
        tell(player, string.format('  %d: x %.1f, y %.1f, z %.1f, %.0f yalms away', i, p.x, p.y, p.z,
            math.sqrt((p.x - player:getXPos()) ^ 2 + (p.z - player:getZPos()) ^ 2)))
    end
end

N.extraCommands = N.extraCommands or {}
N.extraCommands.where = function(player)
    C.where(player)
end

N.extraCommands.route = function(player, a2)
    C.route(player, a2)
end

-----------------------------------
-- hooks
-----------------------------------
if N.onChange then
    N.onChange(function(on)
        C.applyAll(on)
    end)
end

for zoneId, r in pairs(ROUTES) do
    local id = zoneId
    m:addOverride('xi.zones.' .. r.script .. '.Zone.onInitialize', function(zone)
        super(zone)
        local active = N.state and N.state.active
        if active == nil and N.isActive then
            active = N.isActive()
        end

        if active then
            local ok, err = pcall(C.applyZone, id, true)
            if not ok then
                print('[new_year] ' .. tostring(err))
            end
        end
    end)
end

-- a short note when you arrive in a zone where a family walks (once per zone per day)
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)
    if not (N.state and N.state.active) then
        return
    end

    local zoneId = player:getZoneID()
    if not state.shown[zoneId] then
        return
    end

    local var = '[NewYear]Zone' .. zoneId
    local day = tonumber(os.date('%Y%m%d')) or 0
    if player:getLocalVar(var) ~= day then
        player:setLocalVar(var, day)
        tell(player, string.format('The lucky %s family is out walking in this area. It shows on wide scan.', N.animal().name))
    end
end)

return m
