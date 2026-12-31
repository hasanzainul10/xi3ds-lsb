-----------------------------------
-- XI: Forever Offline: Pankration, phase 2 (2026-12-12). The first match: one cage, your monster against another.
-- Retail (BG Wiki and Allakhazam, Pankration): a registration officer signs your official soul reflector up for a
-- match, a cage official sends you to the command platform, the two monsters fight for 3 minutes, and back at the
-- officer you confirm the result: the monster gains experience and you get the same number of jettons.
-- When nobody was waiting, retail matched you with a computer monster. From phase 5, a bot trainer whose monster is near
-- your monster's level takes the other side when there is one (pankration_bots.lua); otherwise the computer's monster,
-- with a random name and temperament, near your monster's level.
-- Not retail yet: the officers speak in chat lines, not their retail scenes and menus (see EVENTS.md); you sign up
-- by trading the reflector to a cage's registrar; the monsters' stats are the core's for their level; where the cages
-- and platforms are is a guess (pankration_data.lua). From phase 5 part 3 all four cages run matches: each cage's
-- registrar books you there and its official starts it, a cage with an exhibition or another match on waits for its
-- gong, and a booked ladder challenge brings that trainer's monster (pankration_ladder.lua). Orders and temperament (phase 3) are in
-- pankration_orders.lua, and feral skills (phase 4) in pankration_skills.lua; this file calls both when a match
-- starts and ends.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('pankration_match')

xi = xi or {}
xi.pankration = xi.pankration or {}

-- Matches running now, by player ID (or 'exhibition:<cage>' for bot exhibitions), and a count that tells one match's timers from the next one's.
xi.pankration.matches = xi.pankration.matches or {}
xi.pankration.matchSerial = xi.pankration.matchSerial or 0

-- The Pit's monster slots (408 of them in The Colosseum).
xi.pankration.PIT_MONSTER = 'Pit_Monster'

-- These NPCs and the Pit monster have no core script, so the tables the map server looks in are made here.
xi.zones = xi.zones or {}
xi.zones.The_Colosseum = xi.zones.The_Colosseum or {}
xi.zones.The_Colosseum.npcs = xi.zones.The_Colosseum.npcs or {}
xi.zones.The_Colosseum.mobs = xi.zones.The_Colosseum.mobs or {}
xi.zones.The_Colosseum.mobs[xi.pankration.PIT_MONSTER] = xi.zones.The_Colosseum.mobs[xi.pankration.PIT_MONSTER] or {}

for _, cage in pairs(xi.pankration.cages) do
    xi.zones.The_Colosseum.npcs[cage.registrar] = xi.zones.The_Colosseum.npcs[cage.registrar] or {}
    xi.zones.The_Colosseum.npcs[cage.official] = xi.zones.The_Colosseum.npcs[cage.official] or {}
end

local function say(player, npc, text)
    player:printToPlayer(text, xi.msg.channel.SAY, npc:getPacketName())
end

local function system(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function monsterName(data)
    return string.format('%s %s', xi.pankration.enumName(xi.pankration.firstName, data.nameFirst), xi.pankration.enumName(xi.pankration.secondName, data.nameLast))
end

-- The official reflector's data, or nil if the player has none or it holds no monster.
local function officialData(player)
    local item = player:findItem(xi.item.OFFICIAL_SOUL_REFLECTOR)
    if not item then
        return nil, nil
    end

    local data = item:getExData()
    if not data or (data.poolId or 0) == 0 then
        return nil, nil
    end

    return item, data
end

local function addProbeEvents(name)
    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onEventUpdate', name), function(player, csid, option, npc)
        xi.pankration.reportProbe(player, csid, option, 'update')
    end)

    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onEventFinish', name), function(player, csid, option, npc)
        xi.pankration.reportProbe(player, csid, option, 'finish')
    end)
end

-----------------------------------
-- The match
-----------------------------------
-- Two Pit monster slots that are not in a match now, or nil.
local function freeSlots(zone)
    local found = {}

    for _, mob in ipairs(zone:queryEntitiesByName(xi.pankration.PIT_MONSTER) or {}) do
        if not mob:isSpawned() then
            table.insert(found, mob)
            if #found == 2 then
                return found[1], found[2]
            end
        end
    end

    return nil, nil
end

-- Puts a slot on the field as the given monster. Returns false if its pool's look is unknown.
local function setUpMonster(zone, mob, side)
    local pool = xi.pankration.pools[side.poolId]
    if not pool then
        return false
    end

    local x, y, z, rotation = side.spot[1], side.spot[2], side.spot[3], side.spot[4]
    local ground = zone:findClosestNavPoint({ x = x, y = y, z = z })
    if ground then
        x, y, z = ground.x, ground.y, ground.z
    end

    -- pool: { model, model size, hitbox, skill list }
    mob:setModelId(pool[1])
    mob:setModelSize(pool[2])
    mob:setHitboxSize(pool[3])
    mob:setMobMod(xi.mobMod.SKILL_LIST, pool[4])
    mob:setMobMod(xi.mobMod.NO_DROPS, 1)
    mob:setMobMod(xi.mobMod.NO_AGGRO, 1)
    mob:setMobMod(xi.mobMod.NO_LINK, 1)
    mob:setRoamFlags(xi.roamFlag.SCRIPTED)
    mob:renameEntity(side.name, true)
    mob:setSpawn(x, y, z, rotation)
    DisallowRespawn(mob:getID(), true)
    mob:spawn()
    mob:setAllegiance(side.allegiance)
    mob:setMobLevel(side.level)
    mob:setDelay(xi.pankration.MONSTER_DELAY)

    return true
end

-- A monster that lost by falling leaves the field by itself.
local function despawnIfUp(mobId)
    local mob = GetMobByID(mobId)
    if mob and mob:isSpawned() and mob:isAlive() then
        mob:removeListener('PANKRATION_DEATH')
        DespawnMob(mobId)
    end
end

-- The exhibition cages (pankration_exhibition.lua) set up their monsters the same way.
xi.pankration.freeSlots    = freeSlots
xi.pankration.setUpMonster = setUpMonster
xi.pankration.despawnIfUp  = despawnIfUp
xi.pankration.monsterName  = monsterName

-- What holds the cage now: 'exhibition' (pankration_exhibition.lua), 'match' (a trainer's own match) or nil.
xi.pankration.cageBusy = function(cageKey)
    for key, match in pairs(xi.pankration.matches) do
        if not match.over and match.cage and match.cage.key == cageKey then
            return match.exhibition and 'exhibition' or 'match'
        end
    end

    return nil
end

-- The ally side's result: the side that fell loses; at the gong, more HP left wins.
xi.pankration.sideResult = function(match, loserSide)
    if loserSide == 'foe' then
        return xi.pankration.result.WIN
    elseif loserSide == 'ally' then
        return xi.pankration.result.LOSS
    end

    local ally    = GetMobByID(match.allyId)
    local foe     = GetMobByID(match.foeId)
    local allyHpp = (ally and ally:isAlive()) and ally:getHPP() or 0
    local foeHpp  = (foe and foe:isAlive()) and foe:getHPP() or 0
    if allyHpp > foeHpp then
        return xi.pankration.result.WIN
    elseif allyHpp < foeHpp then
        return xi.pankration.result.LOSS
    end

    return xi.pankration.result.DRAW
end

-- Where a trainer stands after the gong: in front of the registrar of the cage they fought in, on the side toward
-- the cage's command platform, facing the registrar, so each ladder's trainers come back to their own cage (Pochy:
-- Veteran, Master and Champion matches all sent you to Annihilation's exit). The rival of a co-op match stands a
-- little further out. If the registrar isn't in the zone, the cage's own exit (pankration_data.lua).
xi.pankration.EXIT_STAND_DISTANCE = 2

xi.pankration.cageExit = function(player, cage, further)
    local zone = player.getZone and player:getZone()
    local npc  = zone and (zone:queryEntitiesByName(cage.registrar) or {})[1]
    if not npc then
        return cage.exit
    end

    local x, y, z  = npc:getXPos(), npc:getYPos(), npc:getZPos()
    local dx, dz   = cage.platform[1] - x, cage.platform[3] - z
    local distance = math.sqrt(dx * dx + dz * dz)
    if distance < 0.01 then
        dx, dz, distance = 1, 0, 1
    end

    local stand  = xi.pankration.EXIT_STAND_DISTANCE + (further and 1.5 or 0)
    local standX = x + dx / distance * stand
    local standZ = z + dz / distance * stand
    local angle  = math.floor(math.atan2(z - standZ, x - standX) * -(128 / math.pi))
    if angle < 0 then
        angle = angle + 256
    end

    return { standX, y, standZ, angle % 256 }
end

-- Ends a match once: decides the result, clears the cage, and tells the trainer if they are online.
xi.pankration.endMatch = function(playerId, loserSide)
    local match = xi.pankration.matches[playerId]
    if not match or match.over then
        return
    end

    match.over = true
    xi.pankration.matches[playerId] = nil
    if match.rivalId then
        xi.pankration.matches[match.rivalId] = nil
    end

    local result = xi.pankration.sideResult(match, loserSide)

    local player = GetPlayerByID(playerId)
    local note      = xi.pankration.onMatchEnd(match, player)
    local skillNote = xi.pankration.onSkillsEnd(match, player)
    -- A bot trainer's monster grows from the match (phase 5). Kept apart so a fault there can't cost you your result.
    local ok, err = pcall(xi.pankration.onBotMatchEnd, match, result, player)
    if not ok then
        print(string.format('[Pankration] bot trainer after the match: %s', tostring(err)))
    end

    -- A ladder challenge moves the ranks (phase 5 part 3, pankration_ladder.lua), whether or not you're online; any
    -- match ends the wait to challenge the trainer who last beat you.
    local ladderNotes = {}
    if xi.pankration.onLadderMatchEnd then
        local okLadder, notes = pcall(xi.pankration.onLadderMatchEnd, match, result, playerId, player)
        if not okLadder then
            print(string.format('[Pankration] ladder after the match: %s', tostring(notes)))
        elseif type(notes) == 'table' then
            ladderNotes = notes
        end
    end

    despawnIfUp(match.allyId)
    despawnIfUp(match.foeId)

    -- A co-op rival (part 4) gets their side's result, training and skills too.
    if match.rivalId then
        local okRival, errRival = pcall(xi.pankration.finishRival, match, result)
        if not okRival then
            print(string.format('[Pankration] co-op rival after the match: %s', tostring(errRival)))
        end
    end

    if not player then
        return
    end

    local exp     = xi.pankration.matchExp(match.allyLevel, match.foeLevel, result)
    local expires = os.time() + xi.pankration.CONFIRM_SECONDS
    player:setCharVar(xi.pankration.vars.BOOKED, 0)
    player:setCharVar(xi.pankration.vars.CHALLENGE, 0)
    player:setCharVar(xi.pankration.vars.RESULT, result, expires)
    player:setCharVar(xi.pankration.vars.EXP, exp, expires)

    system(player, string.format('The gong sounds. %s %s against %s. Confirm the result with %s within 3 days: %d experience and %d jettons.',
        match.allyName, xi.pankration.resultName[result], match.foeText or match.foeName, match.cage.registrar, exp, exp))

    if note then
        system(player, note)
    end

    if skillNote then
        system(player, skillNote)
    end

    for _, line in ipairs(ladderNotes) do
        system(player, line)
    end

    if player:getZoneID() == xi.zone.THE_COLOSSEUM then
        local exit = xi.pankration.cageExit(player, match.cage)
        player:setPos(exit[1], exit[2], exit[3], exit[4])
    end
end

-- The rival's side of a co-op match, after the gong: the result to confirm, what their orders taught their monster,
-- its skills, and back to the exit.
xi.pankration.finishRival = function(match, result)
    local rival = GetPlayerByID(match.rivalId)
    if not rival then
        return
    end

    local theirs    = xi.pankration.otherResult(result)
    local note      = xi.pankration.trainFromOrders(rival, match.rivalTraining, match.foeName)
    local skillNote = xi.pankration.growReflectorSkills(rival, match.foeName, match.bare and xi.pankration.INNATE_SLOT or nil)
    local exp       = xi.pankration.matchExp(match.foeLevel, match.allyLevel, theirs)
    local expires   = os.time() + xi.pankration.CONFIRM_SECONDS
    rival:setCharVar(xi.pankration.vars.BOOKED, 0)
    rival:setCharVar(xi.pankration.vars.RESULT, theirs, expires)
    rival:setCharVar(xi.pankration.vars.EXP, exp, expires)
    if xi.pankration.saveSnapshot then
        xi.pankration.saveSnapshot(rival)
    end

    if xi.pankration.markSeen then
        xi.pankration.markSeen(rival)
    end

    system(rival, string.format('The gong sounds. %s %s against %s. Confirm the result with %s within 3 days: %d experience and %d jettons.',
        match.foeName, xi.pankration.resultName[theirs], match.allyText or match.allyName, match.cage.registrar, exp, exp))

    for _, line in ipairs({ note, skillNote }) do
        system(rival, line)
    end

    if rival:getZoneID() == xi.zone.THE_COLOSSEUM then
        local exit = xi.pankration.cageExit(rival, match.cage, true)
        rival:setPos(exit[1], exit[2], exit[3], exit[4])
    end
end

-- The special ladder's bare hands weeks (pankration_special.lua): only the innate feral skill comes onto the field.
local function innateOnly(data)
    local copy = {}
    for key, value in pairs(data) do
        copy[key] = value
    end

    copy.feralSkills = {}
    for slot = 1, xi.pankration.FERAL_SLOTS do
        local skill = (data.feralSkills or {})[slot]
        if slot == xi.pankration.INNATE_SLOT and skill then
            copy.feralSkills[slot] = skill
        else
            copy.feralSkills[slot] = { skillId = 0, level = 0 }
        end
    end

    return copy
end

-- The death listeners, the one-minute warning (to every trainer in it) and the gong for a match kept under key.
local function armMatch(key, match, ally, foe)
    local serial = match.serial
    ally:removeListener('PANKRATION_DEATH')
    foe:removeListener('PANKRATION_DEATH')
    ally:addListener('DEATH', 'PANKRATION_DEATH', function(mob)
        local current = xi.pankration.matches[key]
        if current and current.serial == serial then
            xi.pankration.endMatch(key, 'ally')
        end
    end)
    foe:addListener('DEATH', 'PANKRATION_DEATH', function(mob)
        local current = xi.pankration.matches[key]
        if current and current.serial == serial then
            xi.pankration.endMatch(key, 'foe')
        end
    end)

    local roundMs   = xi.pankration.ROUND_SECONDS * 1000
    local warningMs = (xi.pankration.ROUND_SECONDS - xi.pankration.WARNING_SECONDS) * 1000
    foe:timer(warningMs, function(mob)
        local current = xi.pankration.matches[key]
        if current and current.serial == serial then
            for _, id in ipairs({ key, current.rivalId }) do
                local trainer = GetPlayerByID(id)
                if trainer then
                    system(trainer, 'One minute to the gong.')
                end
            end
        end
    end)
    ally:timer(roundMs, function(mob)
        local current = xi.pankration.matches[key]
        if current and current.serial == serial then
            xi.pankration.endMatch(key, nil)
        end
    end)
end

local function startMatch(player, npc, cage)
    local _, data = officialData(player)
    if not data then
        say(player, npc, 'Your official soul reflector has gone missing. Sign up again with it at the registration desk.')
        player:setCharVar(xi.pankration.vars.BOOKED, 0)
        return
    end

    local busy = xi.pankration.cageBusy(cage.key)
    if busy == 'exhibition' then
        say(player, npc, 'An exhibition match is on in this cage. Ask me again after its gong.')
        return
    elseif busy then
        say(player, npc, 'Another match is on in this cage. Ask me again after its gong.')
        return
    end

    -- A booked ladder challenge brings that trainer's monster (pankration_ladder.lua); otherwise a bot trainer near
    -- your monster's level, or the computer's monster.
    local opponent, challenge
    if player:getCharVar(xi.pankration.vars.CHALLENGE) ~= 0 and xi.pankration.ladderOpponent then
        local problem, keep
        opponent, challenge, problem, keep = xi.pankration.ladderOpponent(player, cage, data)
        if not opponent then
            say(player, npc, problem or 'That challenge can\'t go ahead now. Book it again with the registrar.')
            -- Kept when the other trainer was asked to come and fight it out live (pankration_coop.lua).
            if not keep then
                player:setCharVar(xi.pankration.vars.BOOKED, 0)
                player:setCharVar(xi.pankration.vars.CHALLENGE, 0)
            end

            return
        end

        -- This week's special ladder rules (pankration_special.lua).
        if challenge.rules and challenge.rules.bare then
            data = innateOnly(data)
        end
    else
        opponent = xi.pankration.chooseOpponent(data.level)
    end

    local zone     = player:getZone()
    local ally, foe = freeSlots(zone)
    if not opponent or not ally then
        say(player, npc, 'Every cage is in use. Please wait a moment and ask me again.')
        return
    end

    local allySide =
    {
        poolId     = data.poolId,
        level      = data.level,
        name       = monsterName(data),
        spot       = cage.ally,
        allegiance = xi.allegiance.PLAYER,
    }
    local foeSide =
    {
        poolId     = opponent.poolId,
        level      = opponent.level,
        name       = monsterName(opponent),
        spot       = cage.foe,
        allegiance = xi.allegiance.MOB,
    }

    if not setUpMonster(zone, ally, allySide) then
        say(player, npc, 'Your monster\'s image won\'t come up on the field. This reflector can\'t fight here yet.')
        return
    end

    if not setUpMonster(zone, foe, foeSide) then
        despawnIfUp(ally:getID())
        say(player, npc, 'The other trainer\'s monster won\'t come up. Please ask me again.')
        return
    end

    local playerId = player:getID()
    xi.pankration.matchSerial = xi.pankration.matchSerial + 1
    local serial = xi.pankration.matchSerial
    xi.pankration.matches[playerId] =
    {
        serial    = serial,
        cage      = cage,
        allyId    = ally:getID(),
        foeId     = foe:getID(),
        allyLevel = allySide.level,
        foeLevel  = foeSide.level,
        allyName  = allySide.name,
        foeName   = foeSide.name,
        challenge = challenge,
        startedAt = os.time(),
        bare      = challenge and challenge.rules and challenge.rules.bare or nil,
        silent    = challenge and challenge.rules and challenge.rules.silent or nil,
    }

    armMatch(playerId, xi.pankration.matches[playerId], ally, foe)

    say(player, npc, 'Your opponent is ready. To the command platform!')
    local platform = cage.platform
    player:setPos(platform[1], platform[2], platform[3], platform[4])

    ally:addEnmity(foe, 1, 1)
    foe:addEnmity(ally, 1, 1)
    xi.pankration.onMatchStart(playerId, xi.pankration.matches[playerId], data, opponent)
    xi.pankration.onSkillsStart(xi.pankration.matches[playerId], data, opponent)
    local ok, err = pcall(xi.pankration.onBotMatchStart, playerId, xi.pankration.matches[playerId], opponent)
    if not ok then
        print(string.format('[Pankration] bot trainer\'s orders: %s', tostring(err)))
    end

    local foeText = foeSide.name
    if opponent.trainerName then
        foeText = string.format('%s\'s %s', opponent.trainerName, foeSide.name)
    end

    xi.pankration.matches[playerId].foeText = foeText

    local what = challenge and challenge.title or (cage.name .. ' cage')
    local talk = xi.pankration.matches[playerId].silent and 'No orders this week.' or 'Talk to a speaking tube to give orders.'
    system(player, string.format('%s: %s (level %d) against %s (level %d). Three minutes, starting now. %s',
        what, allySide.name, allySide.level, foeText, foeSide.level, talk))
end

-----------------------------------
-- A co-op match (phase 5 part 4): two trainers who are both here, each giving orders to their own monster
-----------------------------------
-- The rival stands by the same speaking tubes, a little way along the platform.
local function rivalSpot(cage)
    local platform = cage.platform
    local step     = platform[3] > 0 and -4 or 4
    return { platform[1], platform[2], platform[3] + step, platform[4] }
end

-- Starts a match in this cage between the host's monster (the ally side) and the rival's (the foe side). challenge
-- is a ladder challenge, or nil for a friendly match. Returns true, or false and why.
xi.pankration.startCoopMatch = function(host, rival, cage, challenge)
    local _, hostData  = officialData(host)
    local _, rivalData = officialData(rival)
    if not hostData or not rivalData then
        return false, 'Both trainers need an official soul reflector with a monster in it.'
    end

    if not xi.pankration.pools[hostData.poolId] or not xi.pankration.pools[rivalData.poolId] then
        return false, 'One of the monsters\' images can\'t come onto the field yet.'
    end

    if xi.pankration.cageBusy(cage.key) then
        return false, string.format('The %s cage is in use. Try again after its gong.', cage.name)
    end

    local rules = challenge and challenge.rules or {}
    if rules.bare then
        hostData  = innateOnly(hostData)
        rivalData = innateOnly(rivalData)
    end

    local zone      = host:getZone()
    local ally, foe = freeSlots(zone)
    if not ally then
        return false, 'Every cage is in use. Try again in a moment.'
    end

    local allySide =
    {
        poolId     = hostData.poolId,
        level      = hostData.level,
        name       = monsterName(hostData),
        spot       = cage.ally,
        allegiance = xi.allegiance.PLAYER,
    }
    local foeSide =
    {
        poolId     = rivalData.poolId,
        level      = rivalData.level,
        name       = monsterName(rivalData),
        spot       = cage.foe,
        allegiance = xi.allegiance.MOB,
    }

    if not setUpMonster(zone, ally, allySide) then
        return false, string.format('%s\'s image won\'t come up on the field.', allySide.name)
    end

    if not setUpMonster(zone, foe, foeSide) then
        despawnIfUp(ally:getID())
        return false, string.format('%s\'s image won\'t come up on the field.', foeSide.name)
    end

    local hostId  = host:getID()
    local rivalId = rival:getID()
    xi.pankration.matchSerial = xi.pankration.matchSerial + 1
    local match =
    {
        serial    = xi.pankration.matchSerial,
        cage      = cage,
        allyId    = ally:getID(),
        foeId     = foe:getID(),
        allyLevel = allySide.level,
        foeLevel  = foeSide.level,
        allyName  = allySide.name,
        foeName   = foeSide.name,
        allyText  = string.format('%s\'s %s', host:getName(), allySide.name),
        foeText   = string.format('%s\'s %s', rival:getName(), foeSide.name),
        challenge = challenge,
        startedAt = os.time(),
        rivalId   = rivalId,
        bare      = rules.bare or nil,
        silent    = rules.silent or nil,
    }
    xi.pankration.matches[hostId]  = match
    xi.pankration.matches[rivalId] = match

    armMatch(hostId, match, ally, foe)

    local platform = cage.platform
    local spot     = rivalSpot(cage)
    host:setPos(platform[1], platform[2], platform[3], platform[4])
    rival:setPos(spot[1], spot[2], spot[3], spot[4])

    ally:addEnmity(foe, 1, 1)
    foe:addEnmity(ally, 1, 1)
    xi.pankration.onMatchStart(hostId, match, hostData, rivalData)
    match.rivalTraining =
    {
        discipline  = rivalData.discipline or 0,
        orders      = 0,
        temper      = 0,
        aggro       = 0,
        nextOrderAt = 0,
    }
    xi.pankration.onSkillsStart(match, hostData, rivalData)

    local what = challenge and challenge.title or (cage.name .. ' cage, a match between trainers')
    local talk = match.silent and 'No orders this week.' or 'Talk to a speaking tube to give orders.'
    system(host, string.format('%s: %s (level %d) against %s (level %d). Three minutes, starting now. %s',
        what, allySide.name, allySide.level, match.foeText, foeSide.level, talk))
    system(rival, string.format('%s: %s (level %d) against %s (level %d). Three minutes, starting now. %s',
        what, foeSide.name, foeSide.level, match.allyText, allySide.level, talk))
    return true
end

-----------------------------------
-- Confirming a result at the registration officer
-----------------------------------
local function confirmResult(player, npc)
    local item, data = officialData(player)
    if not item then
        say(player, npc, 'Bring your official soul reflector, and I\'ll enter your result on it.')
        return
    end

    local result  = player:getCharVar(xi.pankration.vars.RESULT)
    local gained  = player:getCharVar(xi.pankration.vars.EXP)
    local level, exp, levelsGained = xi.pankration.gainExp(data.level, data.exp or 0, gained)

    item:setExData({ level = level, exp = exp })

    local jettons = math.min(gained, math.max(0, xi.pankration.JETTON_LIMIT - player:getCurrency('jetton')))
    if jettons > 0 then
        player:addCurrency('jetton', jettons)
    end

    player:setCharVar(xi.pankration.vars.RESULT, 0)
    player:setCharVar(xi.pankration.vars.EXP, 0)

    say(player, npc, string.format('You %s. %s gains %d experience, and here are %d jettons.',
        xi.pankration.resultName[result] or 'fought', monsterName(data), gained, jettons))

    -- Confirmed wins count toward Zandjarl's skill rings (pankration_rings.lua).
    if result == xi.pankration.result.WIN then
        player:setCharVar(xi.pankration.vars.WINS, player:getCharVar(xi.pankration.vars.WINS) + 1)
        system(player, string.format('Pit wins so far: %d.', player:getCharVar(xi.pankration.vars.WINS)))
    end

    if levelsGained > 0 then
        system(player, string.format('%s is now level %d.', monsterName(data), level))
    elseif level >= xi.pankration.LEVEL_CAP then
        system(player, string.format('%s is at level %d, the highest a Pit monster reaches.', monsterName(data), level))
    else
        system(player, string.format('%s: %d of %d experience to level %d.', monsterName(data), exp, xi.pankration.expToNextLevel(level), level + 1))
    end
end

-----------------------------------
-- Registration officers and cage officials
-----------------------------------
for _, cage in pairs(xi.pankration.cages) do
    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrigger', cage.registrar), function(player, npc)
        if xi.pankration.startProbe(player) then
            return
        end

        if player:getCharVar(xi.pankration.vars.RESULT) ~= xi.pankration.result.NONE then
            confirmResult(player, npc)
            return
        end

        local booked = xi.pankration.cageByNumber(player:getCharVar(xi.pankration.vars.BOOKED))
        if booked then
            say(player, npc, string.format('Your match in %s is booked. %s will take you to the command platform.', booked.name, booked.official))
            return
        end

        say(player, npc, string.format('Welcome to the %s cage. Hand me your official soul reflector to sign up for a match.', cage.name))
        -- The ladders, the standings and the Diablo champion (pankration_ladder.lua).
        if xi.pankration.registrarMenu then
            xi.pankration.registrarMenu(player, cage)
        end
    end)

    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrade', cage.registrar), function(player, npc, trade)
        if trade:getItemCount() ~= 1 or not trade:hasItemQty(xi.item.OFFICIAL_SOUL_REFLECTOR, 1) then
            say(player, npc, 'Only an official soul reflector, please.')
            return
        end

        if player:getCharVar(xi.pankration.vars.RESULT) ~= xi.pankration.result.NONE then
            say(player, npc, 'Your last match still needs confirming. Talk to me first.')
            return
        end

        local _, data = officialData(player)
        if not data then
            say(player, npc, 'There\'s no monster in this reflector.')
            return
        end

        if not xi.pankration.pools[data.poolId] then
            say(player, npc, 'I can\'t bring this monster\'s image onto the field. It can\'t fight here yet.')
            return
        end

        player:setCharVar(xi.pankration.vars.BOOKED, cage.number)
        player:setCharVar(xi.pankration.vars.CHALLENGE, 0)
        say(player, npc, string.format('%s, level %d, is signed up. Talk to %s when you\'re ready.', monsterName(data), data.level, cage.official))
    end)

    m:addOverride(string.format('xi.zones.The_Colosseum.npcs.%s.onTrigger', cage.official), function(player, npc)
        if xi.pankration.startProbe(player) then
            return
        end

        if xi.pankration.matches[player:getID()] then
            say(player, npc, 'Your match is under way. Back to the command platform with you!')
            return
        end

        local booked = xi.pankration.cageByNumber(player:getCharVar(xi.pankration.vars.BOOKED))
        if not booked then
            say(player, npc, string.format('Sign up with %s first, then I\'ll send you to the command platform.', cage.registrar))
            return
        end

        if booked ~= cage then
            say(player, npc, string.format('Your match is booked in the %s cage. %s will take you there.', booked.name, booked.official))
            return
        end

        startMatch(player, npc, cage)
    end)

    addProbeEvents(cage.registrar)
    addProbeEvents(cage.official)
end

return m
