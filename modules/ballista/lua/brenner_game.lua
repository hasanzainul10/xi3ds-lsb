-----------------------------------
-- XI: Forever Offline: Brenner on demand, the game itself (2026-12-21), on Abdhaljs Isle-Purgonorgo.
-- Each side has burners, half of them lit. Beat down a lit burner of the other side and its flame lies open: take it,
-- carry it to a cold burner of your own and light it. All of yours lit for three minutes wins, or the most points when
-- time runs out. A Posten guards each burner. Petras found with /quarry repair a burner of your side.
--
-- It runs on the same match engine as Ballista (sides, revival, level cap, scoreboard), without rooks and Gate Breach.
-- The rules follow the update notes of February 2006 and the players' guides; what they leave open is in
-- brenner_data.lua.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('brenner_game')

xi = xi or {}
xi.ballista = xi.ballista or {}

local rule      = xi.ballista.brennerConfig
local fieldZone = xi.zone.ABDHALJS_ISLE_PURGONORGO

-- (2026-12-27) the burner and its guard by their templates in the zone's mobs.yaml
-- (data/zones/abdhaljs_isle_purgonorgo/mobs.yaml; mob groups 1443 and 1444 of the zone in the mob tables before)
local templateZone   = xi.zone.ABDHALJS_ISLE_PURGONORGO
local burnerTemplate = 'Flammen-Brenner'
local guardTemplate  = 'Posten'
local burnerLook = 1314 -- the same model, for the burner that is not lit

local game =
{
    name  = 'Brenner',
    zone  = fieldZone,
    camps = xi.ballista.brennerCamps,
}

xi.ballista.games.brenner = game

local purseVar = '[Brenner]Marks'

game.purse =
{
    name = 'Brenner Marks',

    get = function(player)
        return player:getCharVar(purseVar)
    end,

    add = function(player, amount)
        player:setCharVar(purseVar, math.min(player:getCharVar(purseVar) + amount, rule.purseCap))
    end,

    take = function(player, amount)
        player:setCharVar(purseVar, math.max(0, player:getCharVar(purseVar) - amount))
    end,
}

local sideName = { [0] = 'Wyvern', [1] = 'Griffon' }

-- A burner: LIT holds its flame, OPEN has it bare, COLD has none.
local state =
{
    COLD = 0,
    LIT  = 1,
    OPEN = 2,
}

game.state = state

-- The burners and their guards are made once and used again by every match.
xi.ballista.brennerSites = xi.ballista.brennerSites or {}

local function tellAll(match, text)
    local line = string.format('[Brenner] %s', text)
    for id in pairs(match.players) do
        local player = GetPlayerByID(id)
        if player then
            xi.ballista.say(player, line)
        end
    end
end

local function memberOf(match, id)
    return match.players[id] or match.bots[id]
end

local function credit(match, id, amount)
    local member = memberOf(match, id)
    if member then
        member.deeds = (member.deeds or 0) + amount
    end
end

local function sitesOf(match, teamIdx, wanted)
    local list = {}
    for _, site in ipairs(match.sites) do
        if site.team == teamIdx and (wanted == nil or site.state == wanted) then
            table.insert(list, site)
        end
    end

    return list
end

game.sitesOf = sitesOf

-----------------------------------
-- Burners and guards
-----------------------------------
local function toSite(entity, site)
    local pos = entity:getPos()

    return math.sqrt((pos.x - site.x) ^ 2 + (pos.z - site.z) ^ 2)
end

game.distanceTo = toSite

local function makeMob(zone, site, name, template, at)
    local mob = zone:insertDynamicEntity({
        objtype      = xi.objType.MOB,
        allegiance   = xi.allegiance.WYVERNS + site.team,
        name         = string.format('Brenner_%s_%d', name, site.number),
        packetName   = string.format('%s %s', sideName[site.team], name),
        x            = at.x,
        y            = at.y,
        z            = at.z,
        rotation     = site.team == 0 and 0 or 128,
        template     = template,
        templateZone = templateZone,
    })

    if not mob then
        return nil
    end

    mob:setSpawn(at.x, at.y, at.z, site.team == 0 and 0 or 128)
    DisallowRespawn(mob:getID(), true)

    return mob:getID()
end

-- A mob comes up like any other of its kind: the settings that make it a burner or a guard are put on each time.
local function raise(mob, level, health)
    mob:spawn()
    mob:setMobLevel(level)
    mob:setMobMod(xi.mobMod.NO_DROPS, 1)
    mob:setMobMod(xi.mobMod.EXP_BONUS, -100)
    mob:setMobMod(xi.mobMod.GIL_MAX, -1)
    mob:setMobMod(xi.mobMod.NO_AGGRO, 1)
    mob:setMobMod(xi.mobMod.NO_LINK, 1)
    mob:setMobMod(xi.mobMod.NO_REST, 1)
    mob:setMobMod(xi.mobMod.IDLE_DESPAWN, 0)
    mob:setMobMod(xi.mobMod.CLAIM_TYPE, xi.claimType.NON_EXCLUSIVE)
    mob:setMobAbilityEnabled(false)
    mob:setMod(xi.mod.HP, 0)
    mob:updateHealth()
    mob:setMod(xi.mod.HP, health - mob:getMaxHP())
    mob:updateHealth()
    mob:setHP(mob:getMaxHP())
end

local function burnerHealth(match)
    local level = match.level
    local more  = 1 + math.max(0, match.fill - 3) * rule.healthEach

    return math.floor((rule.healthBase + level * level * rule.healthLevel) * more)
end

-- Ground a bot can walk to: what stands beside the walking map is out of their reach.
local function groundAt(zone, x, z)
    return zone:findClosestNavPoint({ x = x, y = -3, z = z }) or { x = x, y = -3, z = z }
end

local onUse

local function makeSite(zone, index, teamIdx)
    local spot   = xi.ballista.brennerSpots[index]
    local x      = teamIdx == 0 and spot.x or 2 * xi.ballista.brennerMirror - spot.x
    local ground = groundAt(zone, x, spot.z)
    local site   =
    {
        index  = index,
        number = teamIdx * 10 + index,
        team   = teamIdx,
        x      = ground.x,
        y      = ground.y,
        z      = ground.z,
    }

    local beside = groundAt(zone, x + (teamIdx == 0 and 4 or -4), spot.z + 3)
    site.mobId   = makeMob(zone, site, 'Flame', burnerTemplate, ground)
    site.guardId = makeMob(zone, site, 'Posten', guardTemplate, beside)

    local npc = zone:insertDynamicEntity({
        objtype    = xi.objType.NPC,
        name       = string.format('Brenner_Burner_%d', site.number),
        packetName = string.format('%s Burner', sideName[teamIdx]),
        look       = burnerLook,
        x          = site.x,
        y          = site.y,
        z          = site.z,
        rotation   = teamIdx == 0 and 0 or 128,
        widescan   = 1,

        onTrigger = function(player, clicked)
            onUse(player, site)
        end,
    })

    if not site.mobId or not site.guardId or not npc then
        return nil
    end

    npc:setStatus(xi.status.DISAPPEAR)
    site.npcId = npc:getID()

    return site
end

-- The burner without its flame, or with the flame bare, is something to use. The lit one is something to beat down.
local function showUsable(site, isShown)
    local npc = GetNPCByID(site.npcId)
    if not npc then
        return
    end

    npc:renameEntity(site.state == state.OPEN and 'Open Flame' or string.format('%s Burner', sideName[site.team]), true)
    npc:setStatus(isShown and xi.status.NORMAL or xi.status.DISAPPEAR)
end

local function burnerMob(site)
    local mob = GetMobByID(site.mobId)

    return mob and mob:isSpawned() and mob or nil
end

game.burnerMob = burnerMob

local function lightUp(match, site, percent)
    local mob = GetMobByID(site.mobId)
    if not mob then
        return
    end

    site.state   = state.LIT
    site.hitAt   = 0
    site.openAt  = nil
    site.lightAt = GetSystemTime()

    raise(mob, math.max(1, match.level - rule.levelsUnder), burnerHealth(match))
    mob:setMobMod(xi.mobMod.NO_MOVE, 1)
    mob:setMod(xi.mod.DEFP, rule.defence)
    mob:setAutoAttackEnabled(false)
    mob:setMagicCastingEnabled(false)
    -- It opens at 1 HP instead of dying, so it leaves no body behind.
    mob:setUnkillable(true)
    mob:setAllegiance(xi.allegiance.WYVERNS + site.team)
    mob:setHP(math.max(2, math.floor(mob:getMaxHP() * percent / 100)))
    site.health = mob:getHP()

    showUsable(site, false)
end

-- Its own side can close it again by now.
game.canClose = function(site)
    return site.state == state.OPEN and GetSystemTime() - site.openAt >= rule.closeAfter
end

local function putOut(site, newState)
    site.state = newState

    if burnerMob(site) then
        DespawnMob(site.mobId)
    end

    showUsable(site, true)
end

local function raiseGuard(match, site)
    local guard = GetMobByID(site.guardId)
    if not guard or guard:isSpawned() then
        return
    end

    local level = math.max(1, match.level - rule.guardLevelsUnder)
    raise(guard, level, 60 + math.floor(level * level * 0.45))
    guard:setMobMod(xi.mobMod.ROAM_DISTANCE, 1)
    guard:setSpellList(xi.mobSpellList.BEASTMEN_BLM)
    guard:setAllegiance(xi.allegiance.WYVERNS + site.team)
    site.guardDownAt = nil
end

-----------------------------------
-- Flames
-----------------------------------
local function dropCarry(match, id)
    local carry = match.carriers[id]
    match.carriers[id] = nil

    local carrier = GetPlayerByID(id)
    if carrier then
        carrier:delStatusEffectSilent(xi.effect.WEIGHT)
    end

    return carry
end

-- A flame that does not reach a burner goes back to the side it came from.
local function sendBack(match, id)
    local carry = dropCarry(match, id)
    local home  = carry.site
    if home.state ~= state.COLD then
        home = sitesOf(match, carry.site.team, state.COLD)[1] or sitesOf(match, 1 - carry.site.team, state.COLD)[1]
    end

    if home then
        lightUp(match, home, rule.relitHealth)
    end
end

local function use(match, player, site)
    local id     = player:getID()
    local member = memberOf(match, id)
    local t      = GetSystemTime()
    local name   = player:getName()

    if site.state == state.OPEN and member.team == site.team then
        local wait = rule.closeAfter - (t - site.openAt)
        if wait > 0 then
            return string.format('The burner is too hot to close. %d seconds.', wait)
        end

        lightUp(match, site, rule.relitHealth)
        credit(match, id, rule.markDefend)
        tellAll(match, string.format('%s saved a %s flame.', name, sideName[site.team]))
        return nil
    elseif site.state == state.OPEN then
        if match.carriers[id] then
            return 'You already carry a flame. Light a burner of your own side with it first.'
        end

        putOut(site, state.COLD)
        match.carriers[id] = { site = site, team = member.team, since = t }
        player:delStatusEffectSilent(xi.effect.SPRINT)
        player:delStatusEffectSilent(xi.effect.INVISIBLE)
        player:addStatusEffect(xi.effect.WEIGHT, { power = rule.carrySlow, duration = 1800, origin = player })

        match.conflict:addTeamScore(member.team, rule.scoreSeize)
        credit(match, id, rule.markSeize)
        tellAll(match, string.format('%s of the %s took a %s flame!', name, xi.ballista.teamName[member.team], sideName[site.team]))

        return 'You have the flame! Run to a cold burner of your own side. No /sprint while you carry it.'
    elseif site.state == state.COLD and member.team == site.team then
        if not match.carriers[id] then
            return 'This burner is cold. Beat down a lit one of the other side and bring its flame here.'
        end

        dropCarry(match, id)
        lightUp(match, site, 100)
        match.conflict:addTeamScore(member.team, rule.scoreLight)
        credit(match, id, rule.markLight)

        local lit = #sitesOf(match, member.team, state.LIT)
        tellAll(match, string.format('%s lit a burner. The %s have %d of %d.', name, xi.ballista.teamName[member.team], lit, #sitesOf(match, member.team)))
        return nil
    elseif site.state == state.COLD then
        return 'This burner of the other side is cold.'
    end

    return nil
end

onUse = function(player, site)
    local match    = xi.ballista.match
    local conflict = player:getConflictEntry() and player:getConflictEntry():getConflict() or nil
    if
        not match or
        match.game ~= game or
        not conflict or
        not conflict:isCombatEnabled() or
        not memberOf(match, player:getID()) or
        player:isDead()
    then
        return
    end

    if toSite(player, site) > rule.useReach then
        xi.ballista.say(player, '[Brenner] Step closer to the burner.')
        return
    end

    match.conflict = conflict
    local answer   = use(match, player, site)
    if answer then
        xi.ballista.say(player, string.format('[Brenner] %s', answer))
    end
end

-----------------------------------
-- Once a second
-----------------------------------
local function repairWithPetra(match, site, mob, t)
    if
        mob:getHPP() > 100 - rule.petraHealth or
        t < (site.petraAt or 0) or
        (site.petras or 0) >= rule.petraLimit
    then
        return
    end

    for _, entry in ipairs(match.conflict:getEntries()) do
        local player = entry:getPlayer()
        if
            player and
            entry:getTeamIndex() == site.team and
            entry:getHeldPetras() > 0 and
            player:isAlive() and
            toSite(player, site) <= rule.petraReach
        then
            entry:addPetras(-1)
            site.petras  = (site.petras or 0) + 1
            site.petraAt = t + rule.petraEvery
            mob:setHP(math.min(mob:getMaxHP(), mob:getHP() + math.floor(mob:getMaxHP() * rule.petraHealth / 100)))
            credit(match, player:getID(), 1)
            xi.ballista.say(player, string.format('[Brenner] The burner takes your petra. It is at %d%%.', mob:getHPP()))
            return
        end
    end
end

local function tickBurner(match, site, t)
    if site.state == state.OPEN then
        if t - site.openAt >= rule.exposedFor then
            lightUp(match, site, rule.relitHealth)
        end

        return
    end

    if site.state ~= state.LIT then
        return
    end

    local mob = burnerMob(site)
    if not mob then
        -- Gone by some other way than being beaten: it comes back.
        if t - site.lightAt > 3 then
            lightUp(match, site, rule.relitHealth)
        end

        return
    end

    local health = mob:getHP()
    if health <= 1 then
        putOut(site, state.OPEN)
        site.openAt = t
        tellAll(match, string.format('A %s burner is open! The flame can be taken for %d seconds.', sideName[site.team], rule.exposedFor))
        return
    end

    if health < site.health then
        site.hitAt = t
    end

    repairWithPetra(match, site, mob, t)

    if t - site.hitAt > rule.healAfter and mob:getHPP() < 100 then
        mob:setHP(math.min(mob:getMaxHP(), mob:getHP() + math.ceil(mob:getMaxHP() * rule.healPercent / 100)))
    end

    site.health = mob:getHP()
end

local function tickGuard(match, site, t)
    local guard = GetMobByID(site.guardId)
    if not guard then
        return
    end

    if not guard:isSpawned() or guard:isDead() then
        site.guardDownAt = site.guardDownAt or t
        if not guard:isSpawned() and t - site.guardDownAt >= rule.guardBackAfter then
            raiseGuard(match, site)
        end

        return
    end

    local target = guard:isEngaged() and guard:getTarget() or nil
    if target then
        if toSite(guard, site) > rule.guardLeash or target:isDead() then
            guard:resetEnmity(target)
            guard:disengage()
        end

        return
    end

    for _, entry in ipairs(match.conflict:getEntries()) do
        local foe = entry:getPlayer()
        if
            foe and
            entry:getTeamIndex() ~= site.team and
            foe:isAlive() and
            not foe:hasStatusEffect(xi.effect.INVISIBLE) and
            toSite(foe, site) <= rule.guardReach
        then
            guard:addEnmity(foe, 1, 60)
            guard:updateEnmity(foe)
            return
        end
    end
end

local function tickCarriers(match)
    for id in pairs(match.carriers) do
        local carrier = GetPlayerByID(id)
        if
            not carrier or
            carrier:isDead() or
            carrier:getZoneID() ~= fieldZone or
            not carrier:getConflictEntry()
        then
            if carrier and carrier:isDead() then
                tellAll(match, string.format('%s fell, and the flame flew back.', carrier:getName()))
            end

            sendBack(match, id)
        end
    end
end

local function conclude(match, conflict, winner)
    if match.isOver then
        return
    end

    match.isOver = true

    local score = {}
    score[0], score[1] = conflict:getTeamScores()
    if winner == nil and score[0] ~= score[1] then
        winner = score[0] > score[1] and 0 or 1
    end

    match.winner = winner

    for id in pairs(match.carriers) do
        dropCarry(match, id)
    end

    if winner then
        conflict:addTeamRoundWon(winner)
        tellAll(match, string.format('The %s win, %d to %d!', xi.ballista.teamName[winner], score[winner], score[1 - winner]))
    else
        tellAll(match, string.format('It is a draw, %d to %d.', score[0], score[1]))
    end

    conflict:setCombatEnabled(false)
    conflict:setState(xi.conflictState.POST_GAME)

    for id, member in pairs(match.players) do
        local player = GetPlayerByID(id)
        if player and winner then
            player:independentAnimation(player, member.team == winner and xi.conflict.playerAnimation.VICTORY or xi.conflict.playerAnimation.DEFEAT, 0)
        end
    end
end

local holdCalls = { 120, 60, 30, 10 }

local function tickHold(match, conflict, t)
    for teamIdx = 0, 1 do
        local isComplete = #sitesOf(match, teamIdx, state.LIT) == #sitesOf(match, teamIdx)
        local since      = match.completeSince[teamIdx]
        if isComplete and not since then
            match.completeSince[teamIdx] = t
            match.holdCall = 1
            tellAll(match, string.format('The %s have all their burners lit! They win in %d seconds unless one is opened.', xi.ballista.teamName[teamIdx], rule.holdSeconds))
        elseif since and not isComplete then
            match.completeSince[teamIdx] = nil
            tellAll(match, string.format('The %s lost their hold.', xi.ballista.teamName[teamIdx]))
        elseif since then
            local left = rule.holdSeconds - (t - since)
            if left <= 0 then
                conflict:addTeamScore(teamIdx, rule.scoreHold)
                conclude(match, conflict, teamIdx)
                return
            end

            local call = holdCalls[match.holdCall]
            if call and left <= call then
                match.holdCall = match.holdCall + 1
                tellAll(match, string.format('%d seconds until the %s win.', left, xi.ballista.teamName[teamIdx]))
            end
        end
    end
end

-- Whoever left camp during the briefing starts from it like everyone else.
local function backToCamp(match)
    for _, members in ipairs({ match.players, match.bots }) do
        for id, member in pairs(members) do
            local player = GetPlayerByID(id)
            local camp   = game.camps[member.team]
            if player and player:getZoneID() == fieldZone and toSite(player, camp) > 25 then
                xi.ballista.sendToCamp(player, member.team, member.place)
            end
        end
    end
end

local function startFight(match, conflict, t)
    match.isFighting = true
    match.endsAt     = t + match.minutes * 60
    match.timeCall   = match.minutes * 60

    backToCamp(match)

    for _, site in ipairs(match.sites) do
        if site.isLit then
            lightUp(match, site, 100)
        else
            putOut(site, state.COLD)
        end

        raiseGuard(match, site)
    end

    conflict:setState(xi.conflictState.ACTIVE)
    conflict:setCombatEnabled(true)

    for id in pairs(match.players) do
        local player = GetPlayerByID(id)
        if player then
            player:independentAnimation(player, xi.conflict.playerAnimation.MATCH_START, 0)
        end
    end

    tellAll(match, 'Let the games begin!')
end

game.tick = function(match, conflict, t)
    match.conflict = conflict

    if match.isOver then
        return
    end

    if not match.isFighting then
        if t >= match.fightAt then
            startFight(match, conflict, t)
        end

        return
    end

    tickCarriers(match)

    for _, site in ipairs(match.sites) do
        tickBurner(match, site, t)
        tickGuard(match, site, t)
    end

    tickHold(match, conflict, t)
    if match.isOver then
        return
    end

    local left = match.endsAt - t
    if left <= 0 then
        conclude(match, conflict)
        return
    end

    for _, call in ipairs({ 300, 60 }) do
        if left <= call and match.timeCall > call then
            match.timeCall = call
            tellAll(match, string.format('%d %s left.', call / 60, call == 60 and 'minute' or 'minutes'))
        end
    end
end

-----------------------------------
-- What the match flow asks of a game
-----------------------------------
game.whyClosed = function()
    local zone = GetZone(fieldZone)
    if not zone then
        return 'the field is closed (Abdhaljs Isle-Purgonorgo is not running on this server)'
    end

    if zone:getConflict() and xi.conflict.isMatchUnderway(zone) then
        return 'another match is using the field'
    end

    return nil
end

game.open = function(match)
    local zone  = GetZone(fieldZone)
    local sites = {}
    for teamIdx = 0, 1 do
        for index = 1, match.fill <= rule.smallMatch and 2 or 4 do
            local key  = teamIdx * 10 + index
            local site = xi.ballista.brennerSites[key] or makeSite(zone, index, teamIdx)
            if not site then
                return false
            end

            xi.ballista.brennerSites[key] = site
            site.isLit = xi.ballista.brennerSpots[index].isLit
            site.state = state.COLD
            site.petras, site.petraAt, site.guardDownAt, site.openAt = 0, 0, nil, nil
            table.insert(sites, site)
        end
    end

    local isCreated = zone:initializeConflict({
        team1            = xi.allegiance.WYVERNS,
        team2            = xi.allegiance.GRIFFONS,
        type             = xi.conflictType.ALL_OR_NOTHING,
        levelCap         = match.cap,
        restrictItems    = false,
        tempItemSize     = 10,
        initialTempItems = true,
        paysRewards      = false,
        usesGateBreach   = false,
        -- Longer than any match, so the engine never clears it away in the middle of one.
        length           = 2 * xi.conflict.vanaTime.MINUTES_PER_DAY,
    })

    if not isCreated then
        return false
    end

    zone:getConflict():setSignupState(xi.conflictSignupState.NATIONS)

    match.sites         = sites
    match.carriers      = {}
    match.completeSince = {}

    return true
end

game.begin = function(match, conflict)
    if #conflict:getEntries() == 0 then
        return false
    end

    match.conflict = conflict
    match.fightAt  = GetSystemTime() + rule.briefingSeconds

    conflict:configureGameSetup(match.fill, 0)
    conflict:setState(xi.conflictState.PREPARING)
    conflict:setLevelRestrictionEnabled(true)

    tellAll(match, string.format('The fight starts in %d seconds. Each side has %d burners, and half of them are lit.', rule.briefingSeconds, #match.sites / 2))
    tellAll(match, 'Beat down a lit burner of the other side, take the open flame, and light a cold one of your own with it.')
    tellAll(match, string.format('All of yours lit for %d minutes wins. /quarry finds petras: carry one near a damaged burner of yours to repair it.', rule.holdSeconds / 60))

    return true
end

game.isOver = function(match)
    return match.isOver == true
end

game.winner = function(match)
    return match.winner
end

game.conclude = function(match, conflict)
    conclude(match, conflict)
end

game.close = function(match)
    for _, site in ipairs(match.sites) do
        for _, mobId in ipairs({ site.mobId, site.guardId }) do
            local mob = GetMobByID(mobId)
            if mob and mob:isSpawned() then
                DespawnMob(mobId)
            end
        end

        site.state = state.COLD
        showUsable(site, false)
    end
end

-- One line for each side, for !pvp.
game.status = function(match)
    local lines = {}
    for teamIdx = 0, 1 do
        table.insert(lines, string.format('%s %d/%d lit', xi.ballista.teamName[teamIdx], #sitesOf(match, teamIdx, state.LIT), #sitesOf(match, teamIdx)))
    end

    return table.concat(lines, ', ')
end

-----------------------------------
-- Hooks
-----------------------------------
local function isBrenner(player)
    return player:getZoneID() == fieldZone and player:getConflictEntry() ~= nil
end

-- A find goes straight into the temporary bag. The questions Ballista asks are events its own fields have.
local function keepFind(player, find)
    local entry = player:getConflictEntry()
    if not entry or not xi.conflict.canKeepFind(player) then
        return
    end

    if find == 'petra' then
        xi.ballista.say(player, string.format('[Brenner] You found a petra. You hold %d.', entry:addPetras(1)))
    elseif find == nil then
        xi.ballista.say(player, '[Brenner] You found nothing.')
    elseif player:hasItem(find, xi.inv.TEMP_ITEMS) then
        xi.ballista.say(player, '[Brenner] You found something you already carry, and left it.')
    elseif player:getFreeSlotsCount(xi.inv.TEMP_ITEMS) == 0 then
        xi.ballista.say(player, '[Brenner] You found something, but your temporary bag is full.')
    else
        player:addTempItem(find)
        xi.ballista.say(player, '[Brenner] You found a temporary item.')
    end
end

m:addOverride('xi.conflict.onConflictQuarry', function(player)
    if not isBrenner(player) then
        super(player)
        return
    end

    local roll = math.randomInt(1, 100)
    local find = nil
    if roll > rule.missChance + rule.petraChance then
        find = xi.conflict.determineQuarryItem(player:getConflictEntry():getConflict():getLevelCap())
    elseif roll > rule.missChance then
        find = 'petra'
    end

    player:setAnimation(xi.conflict.quarryAnimation)
    player:timer(3000, function(timed)
        timed:setAnimation(xi.animation.NONE)
        keepFind(timed, find)
    end)
end)

m:addOverride('xi.conflict.distributeInitialItems', function(player)
    if not isBrenner(player) then
        return super(player)
    end

    local cap = player:getConflictEntry():getConflict():getLevelCap()
    player:addTempItem((cap == 0 or cap == 50 or cap == 60) and xi.item.X_POTION or xi.item.HI_POTION)
    player:addTempItem(xi.item.REMEDY)
    player:addTempItem(xi.item.BOTTLE_OF_CATHOLICON)

    return true
end)

m:addOverride('xi.conflict.onReturnToCamp', function(player)
    if not isBrenner(player) then
        super(player)
        return
    end

    local match  = xi.ballista.match
    local member = match and memberOf(match, player:getID())
    if member then
        xi.ballista.sendToCamp(player, member.team, member.place)
    end
end)

return m
