-----------------------------------
-- XI: Forever Offline: land kings on a timer (sparkiie, 2026-11-22)
--
-- main.LAND_KINGS_TIMED = 0 (the default): nothing changes. Fafnir / Nidhogg, Adamantoise / Aspidochelone and
-- Behemoth / King Behemoth are called at their ??? with the item, as they have been on this server.
--
-- 1: the era's way, which modules/era/lua/globals/era_hnm_system.lua does (it reads the same setting): the ??? is
-- gone, a king appears by itself 21 to 24 hours after the last one fell (the first one within a day), and from the
-- fourth kill in a row the big one can come in its place. The time is kept as a date in the server's variables, so
-- hours with the servers off count too.
--
-- This file adds the one thing that module leaves out: the kings' scripts tell them to leave after 90 seconds
-- without a fight, which is right for a king called at a ??? and wrong for one that has to stand and wait for you.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local function timed()
    local v = xi.settings and xi.settings.main and xi.settings.main.LAND_KINGS_TIMED
    return v == true or (type(v) == 'number' and v ~= 0)
end

local m = Module:new('xifo_land_kings', timed())

local kings =
{
    'xi.zones.Dragons_Aery.mobs.Fafnir',
    'xi.zones.Dragons_Aery.mobs.Nidhogg',
    'xi.zones.Valley_of_Sorrows.mobs.Adamantoise',
    'xi.zones.Valley_of_Sorrows.mobs.Aspidochelone',
    'xi.zones.Behemoths_Dominion.mobs.Behemoth',
    'xi.zones.Behemoths_Dominion.mobs.King_Behemoth',
}

for _, king in ipairs(kings) do
    m:addOverride(king .. '.onMobInitialize', function(mob)
        super(mob)
        mob:setMobMod(xi.mobMod.IDLE_DESPAWN, 0) -- stays until someone comes for it
    end)
end

-- (2026-12-02, Phenomffxi: Behemoth and King Behemoth both up, Adamantoise and Aspidochelone too) the era module picks
-- which king of a pair comes next and gives only that one a timer, but it never switches off the one it did not pick:
-- a king the game had given a respawn wait came back by itself as well (both about a day later at Timed NM wait 1, both
-- within the hour at 0.05). When a king appears, both of its pair stop respawning by themselves; when it falls, the era
-- module's timer brings back only the one it picked.
local pairOf =
{
    { zone = 'DRAGONS_AERY', path = 'Dragons_Aery', names = { 'Fafnir', 'Nidhogg' }, ids = { 'FAFNIR', 'NIDHOGG' } },
    { zone = 'VALLEY_OF_SORROWS', path = 'Valley_of_Sorrows', names = { 'Adamantoise', 'Aspidochelone' },
        ids = { 'ADAMANTOISE', 'ASPIDOCHELONE' } },
    { zone = 'BEHEMOTHS_DOMINION', path = 'Behemoths_Dominion', names = { 'Behemoth', 'King_Behemoth' },
        ids = { 'BEHEMOTH', 'KING_BEHEMOTH' } },
}

for _, pair in ipairs(pairOf) do
    for _, name in ipairs(pair.names) do
        m:addOverride('xi.zones.' .. pair.path .. '.mobs.' .. name .. '.onMobSpawn', function(mob)
            super(mob)
            pcall(function()
                local ID = zones[xi.zone[pair.zone]]
                for _, key in ipairs(pair.ids) do
                    if ID and ID.mob and ID.mob[key] then
                        DisallowRespawn(ID.mob[key], true)
                    end
                end
            end)
        end)
    end
end

-- (2026-12-03, Phenomffxi: "the ??? is still there and functional") the era module hides each king's ??? when the
-- zone starts, but Phoenix's npc_visibility.lua (phoenix/lua, loaded after era/lua) puts any hidden ??? it lists back,
-- qm_fafnir, qm_adamantoise and qm_behemoth included. This file loads after both, so it hides them again.
local qmOf =
{
    { path = 'Dragons_Aery',       zone = 'DRAGONS_AERY',       key = 'FAFNIR_QM',      var = '[HNM]Fafnir' },
    { path = 'Valley_of_Sorrows',  zone = 'VALLEY_OF_SORROWS',  key = 'ADAMANTOISE_QM', var = '[HNM]Adamantoise' },
    { path = 'Behemoths_Dominion', zone = 'BEHEMOTHS_DOMINION', key = 'BEHEMOTH_QM',    var = '[HNM]Behemoth' },
}

-- (2026-12-14, Torvo: "over the last 5 days I would return after 5-6 hours, and it would never be up") the era module
-- keeps a king's next appearance as a date, 21 to 24 hours after the kill, and the map server shortens the wait it is
-- given by "Timed NM wait" (main.NM_TIMED_RESPAWN). But the date itself stayed unshortened: at every server start (every
-- PLAY) the time still left to that far date was shortened again, so at 0.05 a king always came about an hour after the
-- start, however long ago it fell. Now the date is the shortened one: "[HNM]<king>_R" keeps Timed NM wait x 1000 it was
-- made with (0 = a date from before this, made at 1), and a change of the setting rescales the time left.
local function timedRate()
    local rate = tonumber(xi.settings and xi.settings.main and xi.settings.main.NM_TIMED_RESPAWN) or 1
    return rate > 0 and rate or 1
end

local function savedRate(var)
    local r = GetServerVariable(var .. '_R')
    return (r and r > 0) and (r / 1000) or 1
end

-- the date the king is due at under the setting now, saved with the setting it was made with
local function shortenDate(var)
    local due, now, rate = GetServerVariable(var), GetSystemTime(), timedRate()
    if due > now then
        local left = math.floor((due - now) * rate / savedRate(var))
        due = now + math.max(left, 60)
        SetServerVariable(var, due)
    end
    SetServerVariable(var .. '_R', math.floor(rate * 1000 + 0.5))
    return due
end

m.shortenDate = shortenDate

for _, entry in ipairs(qmOf) do
    local base = entry.var:sub(6)          -- Fafnir, Adamantoise, Behemoth
    for _, pair in ipairs(pairOf) do
        if pair.path == entry.path then
            for _, name in ipairs(pair.names) do
                -- the era module saves the long date after the kill: shorten it at once
                m:addOverride('xi.zones.' .. pair.path .. '.mobs.' .. name .. '.onMobDespawn', function(mob)
                    SetServerVariable(entry.var .. '_R', 0)   -- the era module's date is made at 1
                    super(mob)
                    pcall(shortenDate, entry.var)
                end)
            end
        end
    end
    entry.base = base
end

for _, entry in ipairs(qmOf) do
    m:addOverride('xi.zones.' .. entry.path .. '.Zone.onInitialize', function(zone)
        -- the era module gives the king (var - now) and the map server shortens that by Timed NM wait: hand it the
        -- time left as it was before shortening, then put the short date back
        local due
        local ok = pcall(function()
            if GetServerVariable(entry.var) ~= 0 then
                due = shortenDate(entry.var)
                local now = GetSystemTime()
                if due > now then
                    SetServerVariable(entry.var, now + math.ceil((due - now) / timedRate()))
                end
            end
        end)
        super(zone)
        if ok and due then
            pcall(SetServerVariable, entry.var, due)
        end
        pcall(function()
            local ID = zones[xi.zone[entry.zone]]
            local qm = ID and ID.npc and ID.npc[entry.key] and GetNPCByID(ID.npc[entry.key])
            if qm then
                qm:setStatus(xi.status.DISAPPEAR)
            end
        end)
    end)
end

return m
