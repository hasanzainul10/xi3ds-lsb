-----------------------------------
-- XI: Forever Offline (2026-11-25, the user: "a launcher switch"): timed NMs keep their timers between play sessions
--
-- The game rolls a fresh timer for every timed NM each time the server starts, so a world that is only on for short
-- sessions could go days without seeing Argus or Leaping Lizzy's timed cousins. main.NM_TIMER_MODE (RULES):
--   0 = the game's own: fresh timers at every start (what it always did)
--   1 = paused (default): a timer stops while your server is off and goes on where it was at the next start
--   2 = real time: a timer keeps running while your server is off (one that came due while you were away is up
--       shortly after the start)
--
-- Which NMs: notorious monsters in every area, except
--   * lottery NMs (they share a spawn slot with their placeholders: the RULES lottery settings cover those)
--   * the Land Kings' areas (Dragon's Aery, Valley of Sorrows, Behemoth's Dominion: era_hnm_system / land_kings keep them)
--   * an NM is only followed once it has had a real timer (5 minutes or more), so monsters that only appear from a
--     ???, a battlefield or a quest are never touched
--
-- Saved in server variables "[NMT]<mob id>": > 0 = when it is due (os.time), -1 = defeated and waiting for something
-- else (its partner, as Argus and Leech King take turns), -2 = up. "[NMT]beat" = when they were last saved (once a
-- minute), so paused mode knows how long the server was off. Only changes are written.
-- "[NMT]rate" = Timed NM wait (main.NM_TIMED_RESPAWN) times 1000 when they were last saved.
--
-- (2026-12-03, Phenomffxi: "Xolotl ... doesn't look like he is spawning at all", Timed NM wait 0.05) Two things kept
-- an NM like Xolotl away for good:
--   * A timer that runs out while the NM cannot come yet (Xolotl and Citipati wait for night, others for their weather)
--     has no time left and is not up, which was saved as -1, "waiting for its partner". At the next start any other NM
--     with a running timer in the same area (Tiamat, in Attohwa Chasm) then switched it off like a partner. Now only an
--     NM its area itself switches on and off (DisallowRespawn) is held back; any other -1 is a timer that ran out: due.
--   * A timer keeps the length it was made with. One made at Timed NM wait 1 stayed 21 to 24 hours of play after the
--     setting went to 0.05. The setting is saved with the timers now, and a restore under another setting scales the
--     time left to match (a save from before this had no setting with it: taken as 1).
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('nm_timers')

local PREFIX       = '[NMT]'
local BEAT         = '[NMT]beat'
local RATE         = '[NMT]rate' -- Timed NM wait x 1000 at the last save (0 = a save from before 2026-12-03: taken as 1)
local SAVE_EVERY   = 60  -- seconds between saves
local MIN_TIMER    = 300 -- an NM is followed once it has had a timer at least this long
local SOON         = 10  -- seconds: "due now" (or up when the server stopped) comes back this soon after the start
local MAX_ZONE     = 300

-- (2026-11-28, krazy, JustiaTIA: Argus and Leech King never came) NMs that take turns (Argus / Leech King) are switched
-- with DisallowRespawn, which a script can't read back. The restore set the timers without it: the one the area had
-- switched off got a running timer it could never use, and the one it had switched on was set to wait, so neither ever
-- came. Every DisallowRespawn is followed here, so a save knows who is waiting and a restore switches them to match.
local disallowed = {} -- [mob id] = true / false, as the last DisallowRespawn left it
if type(DisallowRespawn) == 'function' and not rawget(_G, 'NMT_DISALLOW_WRAPPED') then
    local original = DisallowRespawn
    NMT_ORIGINAL_DISALLOW = original
    DisallowRespawn = function(mobId, disallow)
        disallowed[tonumber(mobId) or mobId] = disallow and true or false
        return original(mobId, disallow)
    end
    NMT_DISALLOW_WRAPPED = true
end

local function setAllowed(id, allow)
    local fn = rawget(_G, 'NMT_ORIGINAL_DISALLOW') or DisallowRespawn
    disallowed[id] = not allow
    pcall(fn, id, not allow)
end

local candidates = nil -- { [mob id] = true }: NMs that may be followed
local written    = {}  -- [mob id] = the value last saved
local followed   = {}  -- [mob id] = true: has a saved state (read once at the start, then kept here)
local nextSave   = 0

local function mode()
    local main = xi.settings and xi.settings.main
    local value = main and tonumber(main.NM_TIMER_MODE)
    if value == nil then
        return 1
    end

    return value
end

local function skipZones()
    local out = {}
    for _, key in ipairs({ 'DRAGONS_AERY', 'VALLEY_OF_SORROWS', 'BEHEMOTHS_DOMINION' }) do
        local id = xi.zone and xi.zone[key]
        if id then
            out[id] = true
        end
    end

    return out
end

-- every NM that could be followed, found once after the areas are loaded
local function collect()
    candidates = {}
    local skip = skipZones()
    for zoneId = 0, MAX_ZONE do
        if not skip[zoneId] then
            local okZone, zone = pcall(GetZone, zoneId)
            if okZone and zone ~= nil then
                local okMobs, mobs = pcall(function()
                    return zone:getMobs()
                end)

                for _, mob in ipairs(okMobs and mobs or {}) do
                    -- (2026-12-01, Gael) a newer map server also counts NMs the zone data doesn't mark notorious
                    -- (an hour or more between spawns, like Orcish Barricader): mob:isTimedNM()
                    local okNm, isNm = pcall(function()
                        return mob:isTimedNM()
                    end)
                    if not okNm then -- (an older map server)
                        okNm, isNm = pcall(function()
                            return mob:isNM()
                        end)
                    end

                    if okNm and isNm then
                        local okSlot, slot = pcall(function()
                            return mob:getSpawnSlotMobs()
                        end)

                        if not okSlot or slot == nil or #slot <= 1 then
                            candidates[mob:getID()] = true
                        end
                    end
                end
            end
        end
    end
end

local function saved(id)
    return GetServerVariable(PREFIX .. id)
end

-- Timed NM wait (main.NM_TIMED_RESPAWN) as the map server reads it: above 0, else 1
local function timedRate()
    local rate = tonumber(xi.settings and xi.settings.main and xi.settings.main.NM_TIMED_RESPAWN) or 1
    return rate > 0 and rate or 1
end

-- the time left of a timer saved under `savedRate` (x 1000; 0 = unknown, taken as 1), under today's Timed NM wait
m.rescale = function(left, savedRate, rate)
    local was = (tonumber(savedRate) or 0) > 0 and (savedRate / 1000) or 1
    if left <= 0 or math.abs(was - rate) < 0.0005 then
        return left
    end

    return math.floor(left * rate / was)
end

-- the NMs' timers back as they were at the last save
local function restore()
    local now = os.time()
    local beat = GetServerVariable(BEAT)
    local offFor = (beat > 0 and now > beat) and (now - beat) or 0
    local back, up, waiting, due = 0, 0, 0, 0
    local savedRate, rateNow = GetServerVariable(RATE), timedRate()
    local switchedOn, zoneWaiting = {}, {} -- [zone] = true: an NM the area had switched off is back on; [zone] = { id }
    for id in pairs(candidates) do
        local value = saved(id)
        if value ~= 0 then
            followed[id] = true
        end

        local mob = value ~= 0 and GetMobByID(id) or nil
        if mob ~= nil then
            written[id] = value
            if value > 0 then
                -- paused: the time the server was off doesn't count; real time: it does
                local left = (mode() == 1) and (value - beat) or (value - now)
                if beat <= 0 then
                    left = value - now
                end

                left = m.rescale(left, savedRate, rateNow) -- (made under another Timed NM wait: see the top)

                if not mob:isSpawned() then
                    if disallowed[id] ~= false then -- (switched off, or not seen: allowing an allowed NM changes nothing)
                        setAllowed(id, true)
                        switchedOn[mob:getZoneID()] = true
                    end

                    -- Knight Crabs use the normal monster cutoff. Dividing a saved
                    -- remainder by the rate can put it on the wrong side of one hour.
                    if mob.restoreRespawnTime and mob:getZoneID() == xi.zone.JUGNER_FOREST and mob:getName() == 'Knight_Crab' then
                        mob:restoreRespawnTime(math.max(left, SOON))
                    else
                        local rate = tonumber(xi.settings.main.NM_TIMED_RESPAWN) or 1
                        mob:setRespawnTime(math.max(math.floor(left / ((rate > 0 and rate ~= 1) and rate or 1)), SOON))
                    end
                    back = back + 1
                end

                -- the save to come writes its new due time
                written[id] = nil
            elseif value == -2 then
                if not mob:isSpawned() then
                    if disallowed[id] ~= false then -- (switched off, or not seen: allowing an allowed NM changes nothing)
                        setAllowed(id, true)
                        switchedOn[mob:getZoneID()] = true
                    end

                    mob:setRespawnTime(SOON)
                    up = up + 1
                end

                written[id] = nil
            elseif value == -1 then
                if not mob:isSpawned() and disallowed[id] == nil then
                    -- (2026-12-03) not an NM its area switches on and off: its timer had run out while it could not come
                    -- (night, weather). When the area gave it a timer of its own at this start, it is due instead.
                    local okFresh, fresh = pcall(function()
                        return mob:getRespawnTime()
                    end)
                    if okFresh and type(fresh) == 'number' and fresh > SOON then
                        mob:setRespawnTime(SOON)
                        due = due + 1
                    end

                    written[id] = nil
                elseif not mob:isSpawned() then
                    -- waiting for its partner: only held back when the partner is the one back on (below); otherwise
                    -- the area's own choice at the start stands, so a pair can never end up with both waiting
                    local z = mob:getZoneID()
                    zoneWaiting[z] = zoneWaiting[z] or {}
                    table.insert(zoneWaiting[z], id)
                    waiting = waiting + 1
                end
            end
        end
    end

    for zoneId, ids in pairs(zoneWaiting) do
        if switchedOn[zoneId] then
            for _, id in ipairs(ids) do
                local mob = GetMobByID(id)
                if mob ~= nil and not mob:isSpawned() then
                    setAllowed(id, false)
                    mob:setRespawnTime(0)
                end
            end
        end
    end

    print(string.format('[nm_timers] %s: %d timers back, %d NMs that were up, %d waiting their turn, %d due that waited for their hour or weather (the server was off %d minutes)',
        mode() == 1 and 'paused timers' or 'real-time timers', back, up, waiting, due, math.floor(offFor / 60)))
    if (savedRate > 0 and math.abs(savedRate / 1000 - rateNow) >= 0.0005) or (savedRate <= 0 and math.abs(1 - rateNow) >= 0.0005 and back > 0) then
        print(string.format('[nm_timers] Timed NM wait is %.3f now (the timers were saved at %.3f): the time left was scaled to match',
            rateNow, savedRate > 0 and savedRate / 1000 or 1))
    end

    SetServerVariable(RATE, math.floor(rateNow * 1000 + 0.5))
end

local function save()
    local now = os.time()
    for id in pairs(candidates) do
        local mob = GetMobByID(id)
        if mob ~= nil then
            local value
            local isFollowed = followed[id] == true
            if mob:isSpawned() then
                value = isFollowed and -2 or nil
            elseif disallowed[id] == true then
                -- switched off by its area (its partner's turn): waiting, whatever its old timer says
                value = (isFollowed or mob:getRespawnTime() >= MIN_TIMER) and -1 or nil
            else
                local left = mob:getRespawnTime()
                if left > 0 and (isFollowed or left >= MIN_TIMER) then
                    value = now + left
                elseif isFollowed then
                    value = -1
                end
            end

            if value ~= nil then
                local before = written[id]
                local changed = before == nil or (value > 0) ~= (before > 0) or (value <= 0 and value ~= before) or
                    (value > 0 and math.abs(value - before) > 45)
                if changed then
                    SetServerVariable(PREFIX .. id, value)
                    written[id] = value
                    followed[id] = true
                end
            end
        end
    end

    SetServerVariable(BEAT, now)
    local rate = math.floor(timedRate() * 1000 + 0.5)
    if m.rateWritten ~= rate then
        SetServerVariable(RATE, rate)
        m.rateWritten = rate
    end
end

m:addOverride('xi.server.onServerStart', function(...)
    -- (2026-11-30, Kroked's log) an earlier module's failing start step no longer skips this one; it is logged
    local okStart, result = pcall(super, ...)
    if not okStart then
        print('[nm_timers] an earlier server-start step failed: ' .. tostring(result))
        result = nil
    end
    if mode() == 0 then
        return result
    end

    local ok, err = pcall(function()
        collect()
        restore()
    end)

    if not ok then
        print('[nm_timers] could not restore the timers: ' .. tostring(err))
        candidates = nil
    end

    nextSave = os.time() + SAVE_EVERY
    return result
end)

m:addOverride('xi.server.onTimeServerTick', function(...)
    local result = super(...)
    if candidates ~= nil and mode() ~= 0 and os.time() >= nextSave then
        nextSave = os.time() + SAVE_EVERY
        local ok, err = pcall(save)
        if not ok then
            print('[nm_timers] could not save the timers: ' .. tostring(err))
        end
    end

    return result
end)

return m
