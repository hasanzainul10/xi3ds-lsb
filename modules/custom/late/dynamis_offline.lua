-----------------------------------
-- Dynamis in a one-player world (XI: Forever Offline, 2026-12-03; Bukk's bug report and map-server.log)
--
-- Phoenix's era Dynamis (scripts/globals/dynamis/*.lua) is written for a full server. For one player and a squad:
--
-- 1. The 3-minute reservation. A registered run nobody has entered is thrown away after
--    xi.dynamis.settings.RESERVATION_TIMEOUT (180 s). Nothing held it between "the Perpetual Hourglass was accepted"
--    and "the zone sees the player", so a player who came back near the 3-minute mark was let in while the run was
--    cleaned up under him: no monsters, then "You no longer have clearance" (Bukk, Dynamis - Jeuno: registered
--    13:58:29, inside 14:01:39). Here an accepted Perpetual Hourglass holds the reservation while the entry scene
--    plays, and "ready" holds it while the zone loads. A run nobody comes back to is still thrown away.
--
-- 2. Gil. onSharedInitialize sets GIL_BONUS -100 for "no gil", but with "every monster gives gil"
--    (map.ALL_MOBS_GIL_BONUS above 0, this kit's default) the engine still went into DistributeGil, and the negative
--    amount became about two billion gil the player could not be given: an error line for every kill (734 in Bukk's
--    log). GIL_MAX -1 is the engine's own "this monster has no gil".
--
-- 3. A death nobody owns. Every death handler stops unless optParams.isKiller. A monster that dies with no owner (a
--    damage-over-time tick or a mate's pet on a monster whose claim lapsed) reaches Lua with noKiller instead, and
--    then counts for nothing: no time extension, no "this NM is dead", no Mega Boss that waits for it. With other
--    players around that is rare and somebody's next kill covers it; alone it is not covered. Here such a death
--    counts for the run. (What the kill gives - items, experience - is the engine's business and is not changed.)
--    Not proven to be why Bukk's Mega Boss stayed away in Bastok and Windurst: see 4.
--
-- 4. A few lines in map-server.log ("[dynamis] ..."): each NM that a spawn waits for, when it dies and what is still
--    missing; a hold on a reservation; a run being cleaned up. A player's log then says why a boss did not come.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('dynamis_offline')

local HOLD_SCENE = 180 -- seconds an accepted Perpetual Hourglass holds the reservation (the entry scene)
local HOLD_LOAD  = 120 -- seconds "ready" holds it (the zone loading)

local function note(text)
    print('[dynamis] ' .. text)
end

-----------------------------------
-- 1. the reservation
-----------------------------------
-- Only a run that is still a reservation (nobody inside yet: the zone keeps the time it runs out) is held, and never
-- made shorter. True when the time was moved.
local function holdReservation(dynaZoneId, seconds)
    local zone = dynaZoneId and GetZone(dynaZoneId)
    if not zone then
        return false
    end

    local var     = string.format('[DYNA]ReservationExpires_%s', dynaZoneId)
    local expires = zone:getLocalVar(var)
    local wanted  = GetSystemTime() + seconds
    if expires > 0 and expires < wanted then
        zone:setLocalVar(var, wanted)
        return true
    end

    return false
end

local function entryInfoFor(zoneId)
    local info = xi.dynamis.entryInfoEra and xi.dynamis.entryInfoEra[zoneId]
    if info and info.enabled then
        return info
    end
end

m:addOverride('xi.dynamis.entryNpcOnTrade', function(player, npc, trade)
    super(player, npc, trade)

    local zoneId = npc:getZoneID()
    local info   = entryInfoFor(zoneId)
    if
        not info or
        not trade or
        trade:getSlotCount() ~= 1 or
        trade:getItemQty(xi.item.PERPETUAL_HOURGLASS) < 1
    then
        return
    end

    -- the same check the entry itself makes: this hourglass belongs to the run that is registered now
    local result = xi.dynamis.verifyTradeHourglass(player, zoneId, trade:getItem())
    if
        result ~= xi.dynamis.hourglassTradeResult.INVALID and
        holdReservation(info.dynaZone, HOLD_SCENE)
    then
        note(string.format('%s: hourglass accepted, the reservation is held %d s more for the entry scene (zone %d)',
            player:getName(), HOLD_SCENE, info.dynaZone))
    end
end)

m:addOverride('xi.dynamis.entryNpcOnEventFinishEra', function(player, csid, option)
    local info = entryInfoFor(player:getZoneID())
    if info and csid == info.csDyna and option == 0 then
        holdReservation(info.dynaZone, HOLD_LOAD)
    end

    return super(player, csid, option)
end)

-----------------------------------
-- 2. no gil, the engine's way
-----------------------------------
m:addOverride('xi.dynamis.onSharedInitialize', function(mob)
    super(mob)
    mob:setMobMod(xi.mobMod.GIL_MAX, -1)
end)

-----------------------------------
-- 3. a death nobody owns still counts for the run
-----------------------------------
local function ownerless(optParams)
    return type(optParams) == 'table' and optParams.noKiller == true and not optParams.isKiller
end

local function counted(optParams)
    local copy = {}
    for key, value in pairs(optParams) do
        copy[key] = value
    end

    copy.isKiller            = true
    copy.countedWithoutOwner = true

    return copy
end

local function forTheRun(optParams)
    if ownerless(optParams) then
        return counted(optParams)
    end

    return optParams
end

-- (three separate functions on purpose: each one gets its own "super")
m:addOverride('xi.dynamis.onMobDeath', function(mob, player, optParams)
    return super(mob, player, forTheRun(optParams))
end)

m:addOverride('xi.dynamis.onStatueDeath', function(mob, player, optParams)
    return super(mob, player, forTheRun(optParams))
end)

-- (2026-12-18, Discord Birkin07: "Dynamis Beaucedine, Attestation Mob Dagourmarche left the mission KI ??? on the
-- ground when he died") Phoenix's onBossDeath puts the area's win ??? where the monster fell, and it is the death
-- handler of every monster its Dynamis module lists as a boss: the five attestation NMs of Beaucedine, the Animated
-- weapons of Xarcabard, the dragons of Buburimu, three more in Qufim. Any of them left the ??? that gives the win key
-- item and title, with the area's real boss still alive. Only the Mega Boss leaves it now; the others' deaths do
-- everything else they did (the time they add, "this NM is dead", what waits for them).
local MEGA_BOSS =
{
    Overlords_Tombstone = true, GuDha_Effigy = true, Tzee_Xicu_Idol = true, Goblin_Golem = true,     -- the four cities
    Angra_Mainyu = true, Dynamis_Lord = true,                                                        -- Beaucedine, Xarcabard
    Cirrate_Christelle = true, Apocalyptic_Beast = true, Antaeus = true,                             -- Valkurm, Buburimu, Qufim
}

m:addOverride('xi.dynamis.onBossDeath', function(mob, player, optParams)
    local params = forTheRun(optParams)
    if MEGA_BOSS[mob:getName()] then
        return super(mob, player, params)
    end

    -- (as Phoenix's handler: the killer's call only, once per monster)
    if not params.isKiller or mob:getLocalVar('deathTriggered') == 1 then
        return
    end

    mob:setLocalVar('deathTriggered', 1)
    return xi.dynamis.onMobDeath(mob, player, params)
end)

-----------------------------------
-- 4. what the log says
-----------------------------------
local function waitingFor(zone, check)
    local missing = {}
    for _, need in ipairs(check.requiredVars or {}) do
        if zone:getLocalVar(need) ~= 1 then
            missing[#missing + 1] = need
        end
    end

    return missing
end

m:addOverride('xi.dynamis.onNMDeath', function(mob, player, optParams)
    local zoneId = mob:getZoneID()
    local zone   = mob:getZone()
    local vars   = xi.dynamis.deathVarByMob and xi.dynamis.deathVarByMob[zoneId]
    local var    = vars and vars[mob:getID()]
    local checks = var and xi.dynamis.spawnCheck and xi.dynamis.spawnCheck[zoneId] or {}
    local before = {}
    for i, check in ipairs(checks) do
        before[i] = check.spawnedVar and zone:getLocalVar(check.spawnedVar) or 0
    end

    super(mob, player, optParams)

    if not var or not (optParams and optParams.isKiller) then
        return
    end

    local parts = {}
    for i, check in ipairs(checks) do
        local name = check.spawnedVar or '?'
        local now  = check.spawnedVar and zone:getLocalVar(check.spawnedVar) or 0
        if now == 1 and before[i] ~= 1 then
            parts[#parts + 1] = name .. ': spawned now'
        elseif now ~= 1 then
            parts[#parts + 1] = name .. ': waits for ' .. table.concat(waitingFor(zone, check), ', ')
        end
    end

    note(string.format('%s: %s (%d) died%s, %s = %d. %s', mob:getZoneName(), mob:getName(), mob:getID(),
        optParams.countedWithoutOwner and ' with no owner (counted anyway)' or '', var, zone:getLocalVar(var),
        table.concat(parts, '; ')))
end)

m:addOverride('xi.dynamis.cleanupDynamis', function(zone)
    note(string.format('zone %d: the run is cleaned up (players inside: %d)', zone:getID(), #zone:getPlayers()))

    return super(zone)
end)

return m
