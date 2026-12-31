-----------------------------------
-- Realistic travel: a player's access as the route finder's ctx
--
-- A member in a player's party shares that player's access: the fast travel the player may use
-- (Home Point and Survival Guide teleports with the points the player touched or registered, outposts, the Lower Jeuno
-- warper), the passes, tickets, key items, missions and scripted checks the route's doors and gated lines need, mounts and
-- the world's speeds. Only the level is the member's own. Read once per trip by the caller (travel_route.lua header: the
-- ctx fields), and kept per player for C.KEEP_S seconds so a call of many members reads the player once.
--   local access = require('modules/custom/lua/travel_ctx')
--   local ctx = access.forPlayer(player, memberLevel)          -- the player's access, the member's level
--   ctx = access.stricter(ctx, access.forPlayer(other, level)) -- co-op: only what both players may use
-- ctx.key: a short text that is the same for two ctx that give the same routes (bot_travel.lua's route cache).
-- No game call is made outside forPlayer, so the tests give stand-ins for the player and the settings.
-----------------------------------
local route = require('modules/custom/lua/travel_route')

local access = {}

access.KEEP_S = 2 -- seconds a player's access is kept: one call of many members. A Home Point touched counts for the next call

local kept = {} -- [player id] = { at, ctx }: the player's access without the member's level

-- the fields that are sets, in the order of ctx.key
local setFields = { 'homepoints', 'guides', 'outposts', 'teleports', 'keyItems', 'missions', 'access' }
local flagFields = { 'homepointWarp', 'guideWarp', 'jeunoWarper', 'airshipPass', 'kazhamPass', 'chocoboLicense', 'mounts' }

-- a world setting from xi.settings, or nil
local function setting(group, name)
    local settings = rawget(xi, 'settings')
    local tbl = type(settings) == 'table' and settings[group] or nil
    return type(tbl) == 'table' and tbl[name] or nil
end

-- a switch on for this character: its own Hardcore or Era row first (late/hardcore.lua H.rateFor), else the world's,
-- else `default` (a missing setting)
local function switchOn(player, name, default)
    local hardcore = rawget(xi, 'hardcore')
    local value = nil
    if type(hardcore) == 'table' and type(hardcore.rateFor) == 'function' then
        local ok, own = pcall(hardcore.rateFor, player, string.format('main.%s', name))
        value = ok and own or nil
    end

    if value == nil then
        value = setting('main', name)
    end

    if value == nil then
        return default == true
    end

    return value == true or (tonumber(value) or 0) ~= 0
end

-- the Home Points the player touched and the Survival Guides it registered (homepoint.lua, survival_guide.lua bits)
local function teleports(player, data, out)
    local kinds = rawget(xi, 'teleport')
    local types = type(kinds) == 'table' and kinds.type or nil
    if type(types) ~= 'table' then
        return
    end

    for index in pairs(data.homepoints or {}) do
        local ok, has = pcall(player.hasTeleport, player, types.HOMEPOINT, index % 32, math.floor(index / 32))
        if ok and has then
            out.homepoints[index] = true
        end
    end

    for index, g in pairs(data.guides or {}) do
        local ok, has = pcall(player.hasTeleport, player, types.SURVIVAL, g.index - 1, g.group - 1)
        if ok and has then
            out.guides[index] = true
        end
    end
end

-- the areas of an expansion this world has off (ctx.contentOff): as the server gates their NPCs (luautils.cpp
-- IsContentEnabled: main.RESTRICT_CONTENT on and ENABLE_<TAG> off). nil: nothing is off
local function contentOff(data)
    local function on(value)
        return value == true or (tonumber(value) or 0) ~= 0
    end

    if not on(setting('main', 'RESTRICT_CONTENT')) then
        return nil
    end

    local off = nil
    for id, zone in pairs(data.zones or {}) do
        if zone.content and not on(setting('main', string.format('ENABLE_%s', string.upper(zone.content)))) then
            off = off or {}
            off[id] = true
        end
    end

    return off
end

-- the scripted Chateau d'Oraguille gate (scripts/zones/Northern_San_dOria/Zone.lua, trigger area 1)
local function chateauOpen(player)
    local nation = player:getNation()
    local current = player:getCurrentMission(nation)
    local sandoria = xi.mission.id.sandoria
    if
        nation == xi.nation.SANDORIA and
        current == sandoria.THE_HEIR_TO_THE_LIGHT and
        player:getMissionStatus(nation) == 0
    then
        return false
    end

    local rank = player:getRank(nation)
    if
        (nation == xi.nation.SANDORIA and rank >= 2) or
        (nation ~= xi.nation.SANDORIA and player:hasCompletedMission(nation, 5))
    then
        return true
    end

    return (current >= 5 and current <= 9) or rank >= 3
end

-- The Immortals in front of the field lines into the Alzadaal Undersea Ruins let a
-- player with a Remnants Permit or a Captain Wildcat Badge pass (an Imperial Silver Piece, used up per entry, not counted)
local function alzadaalOpen(player)
    return player:hasKeyItem(xi.keyItem.REMNANTS_PERMIT) or player:hasKeyItem(xi.keyItem.CAPTAIN_WILDCAT_BADGE)
end

-- The unstable displacements of the Riverne Sites open for a Giant Scale: a player who carries one, or who is there (it
-- opened them, or somebody did)
local function giantScaleOpen(player)
    local zone = player:getZoneID()
    return zone == xi.zone.RIVERNE_SITE_A01 or zone == xi.zone.RIVERNE_SITE_B01 or player:hasItem(xi.item.GIANT_SCALE)
end

-- the Runic Portal in Whitegate to a staging point: the player has registered that portal (access runic_<name>:
-- xi.teleport.runic_portal AZOUPH, DVUCCA, MAMOOL, HALVUNG, ILRUSI, NYZUL)
local function runicOpen(player, name)
    local portal = xi.teleport.runic_portal[name:sub(7):upper()]
    return portal ~= nil and xi.besieged.hasRunicPortal(player, portal)
end

-- how far the player is in a Chains of Promathia mission (its Status): 0 when it is not under way
local function copStage(player, name)
    return xi.mission.getVar(player, xi.mission.log_id.COP, xi.mission.id.cop[name], 'Status')
end

-- The Chains of Promathia doors that open while their mission is under way, from the stage on (scripts/missions/cop:
-- 4_3 _0p8, 8_1 _0x0, 5_2 _i99; The_Garden_of_RuHmet/npcs/_0zs.lua), and for good once it is done
local copDoors =
{
    sacrarium   = { mission = 'THE_SECRETS_OF_WORSHIP', stage = 1 },
    huxzoi      = { mission = 'GARDEN_OF_ANTIQUITY', stage = 2 },
    vahzl       = { mission = 'DESIRES_OF_EMPTINESS', stage = 0 },
    ruhmet_back = { mission = 'WHEN_ANGELS_FALL', stage = 6 },
}

local function copDoorOpen(player, name)
    local door = copDoors[name]
    local cop = xi.mission.log_id.COP
    local id = xi.mission.id.cop[door.mission]
    return player:hasCompletedMission(cop, id) or
        (player:getCurrentMission(cop) == id and copStage(player, door.mission) >= door.stage)
end

-- A crag's Shattered Telepoint (missions/cop/helpers.lua shatteredTelepointOnTrigger): from Below the Arks on, unless the
-- player holds another Promyvion's memory; every one of them once The Mothercrystals is done
local crags = { telepoint_holla = 1, telepoint_dem = 2, telepoint_mea = 3 }

local function telepointOpen(player, name)
    local cop, id = xi.mission.log_id.COP, xi.mission.id.cop
    local current = player:getCurrentMission(cop)
    if player:hasCompletedMission(cop, id.THE_MOTHERCRYSTALS) then
        return true
    elseif
        current ~= id.THE_MOTHERCRYSTALS and
        (current ~= id.BELOW_THE_ARKS or copStage(player, 'BELOW_THE_ARKS') ~= 1)
    then
        return false
    end

    local lights = 0
    for crag = 1, 3 do
        lights = lights + (player:hasKeyItem(xi.keyItem.LIGHT_OF_HOLLA + crag - 1) and 1 or 0)
    end

    local memory = xi.mission.getVar(player, cop, current, 'Option')
    return memory == 0 or memory == crags[name] or lights == 2 or
        player:hasKeyItem(xi.keyItem.LIGHT_OF_HOLLA + crags[name] - 1)
end

-- the scripted checks by access name (route.needsList().access)
local accessChecks = { chateau = chateauOpen, alzadaal = alzadaalOpen, giant_scale = giantScaleOpen }
for name in pairs(copDoors) do
    accessChecks[name] = copDoorOpen
end

for name in pairs(crags) do
    accessChecks[name] = telepointOpen
end

-- the key items, missions and scripted checks the route's doors and gated lines need, and the tickets of its ships
local function needs(player, out)
    local list = route.needsList()
    local names = {}
    for _, name in ipairs(list.keyItems) do
        names[#names + 1] = name
    end

    for _, tickets in pairs(route.TICKETS) do
        for _, name in ipairs(tickets) do
            names[#names + 1] = name
        end
    end

    for _, name in ipairs(names) do
        local id = xi.keyItem[name]
        if id ~= nil and player:hasKeyItem(id) then
            out.keyItems[name] = true
        end
    end

    for _, step in ipairs(list.missions) do
        local logName, idName = step:match('^([%w_]+)%.([%w_]+)$')
        local log = logName and xi.mission.log_id[logName]
        local area = log and xi.mission.area[log]
        local id = area and xi.mission.id[area] and xi.mission.id[area][idName]
        if id ~= nil and player:hasCompletedMission(log, id) then
            out.missions[step] = true
        end
    end

    for _, name in ipairs(list.access) do
        local check = accessChecks[name] or (name:match('^runic_') and runicOpen)
        if check then
            local ok, open = pcall(check, player, name)
            out.access[name] = ok and open or nil
        end
    end
end

-- the short text that names everything a route depends on, but the level and the battlefield
local function keyOf(ctx)
    local parts = { tostring(ctx.nation or -1) }
    for _, field in ipairs(flagFields) do
        parts[#parts + 1] = ctx[field] and '1' or '0'
    end

    for _, field in ipairs(setFields) do
        local items = {}
        for k in pairs(ctx[field] or {}) do
            items[#items + 1] = tostring(k)
        end

        table.sort(items)
        parts[#parts + 1] = table.concat(items, ',')
    end

    parts[#parts + 1] = string.format('%.2f/%.2f', ctx.runSpeed or 0, ctx.rideSpeed or 0)
    return table.concat(parts, '|')
end

-- the route cache's key
local function setKey(ctx)
    ctx.key = string.format('%d%s|%s', ctx.level or 0, ctx.inBattlefield and 'bf' or '', ctx.accessKey)
end

-- a copy of the player's access with the member's level, the time of the ships and whether the player is in a battlefield now
local function finish(base, level, now, inBattlefield)
    local ctx = {}
    for k, v in pairs(base) do
        ctx[k] = v
    end

    ctx.level = level
    ctx.now = now
    ctx.inBattlefield = inBattlefield
    setKey(ctx)
    return ctx
end

-- the player's access, read from the game (no level, no ships' time, no battlefield)
local function read(player)
    local data = require('modules/custom/lua/travel_data')
    local ctx =
    {
        homepoints = {},
        guides     = {},
        outposts   = {},
        teleports  = {},
        keyItems   = {},
        missions   = {},
        access     = {},
    }

    local hardcore = rawget(xi, 'hardcore')
    local noFast = false
    if type(hardcore) == 'table' and type(hardcore.noFastTravel) == 'function' then
        local ok, no = pcall(hardcore.noFastTravel, player)
        noFast = ok and no == true
    end

    ctx.homepointWarp = (tonumber(setting('main', 'HOMEPOINT_TELEPORT')) or 0) == 1 and not noFast
    ctx.guideWarp = switchOn(player, 'ENABLE_SURVIVAL_GUIDE') and not noFast
    teleports(player, data, ctx)
    -- the Teleport spells, by the gate crystals the player holds (with the Home Points off too). Steel and Silver ([HC]Mode 2,
    -- 3) know no teleports
    local okM, mode = pcall(player.getCharVar, player, '[HC]Mode')
    mode = okM and tonumber(mode) or 0
    for spell, t in pairs(mode ~= 2 and mode ~= 3 and data.teleports or {}) do
        if player:hasKeyItem(xi.keyItem[t.needs]) then
            ctx.teleports[spell] = true
        end
    end

    ctx.nation = player:getNation()
    local conquest = rawget(xi, 'conquest')
    if
        type(conquest) == 'table' and
        type(conquest.canTeleportToOutpost) == 'function'
    then
        for region in pairs(data.outposts or {}) do
            local ok, can = pcall(conquest.canTeleportToOutpost, player, region)
            if ok and can then
                ctx.outposts[region] = true
            end
        end
    end

    local warper = setting('main', 'JEUNO_OP_WARP')
    ctx.jeunoWarper = warper == true or (tonumber(warper) or 0) ~= 0
    ctx.airshipPass = player:hasKeyItem(xi.keyItem.AIRSHIP_PASS)
    ctx.kazhamPass = player:hasKeyItem(xi.keyItem.AIRSHIP_PASS_FOR_KAZHAM)
    ctx.chocoboLicense = player:hasKeyItem(xi.keyItem.CHOCOBO_LICENSE)
    ctx.mounts = switchOn(player, 'MOUNTS', true) -- (mounts.lua: a missing setting counts as on)
    ctx.runSpeed = (tonumber(setting('map', 'BASE_SPEED')) or route.RUN_SPEED * 10) / 10
    ctx.rideSpeed = (tonumber(setting('map', 'MOUNT_SPEED')) or route.RIDE_SPEED * 10) / 10
    ctx.contentOff = contentOff(data)
    needs(player, ctx)
    ctx.accessKey = keyOf(ctx)
    return ctx
end

-- The player's access for a member of this level (see the header). now: the clock of the ships (VanadielTime(), Earth
-- seconds since 1009810800); nil reads it. clock: the caller's os seconds for the keeping (nil: no keeping)
function access.forPlayer(player, level, now, clock)
    if now == nil and type(VanadielTime) == 'function' then
        now = VanadielTime()
    end

    local id = player:getID()
    local entry = kept[id]
    if
        clock == nil or
        entry == nil or
        clock < entry.at or
        clock - entry.at >= access.KEEP_S
    then
        entry = { at = clock or 0, ctx = read(player) }
        if clock ~= nil then
            kept[id] = entry
        end
    end

    return finish(entry.ctx, level, now, player:getBattlefield() ~= nil or nil)
end

-- this ctx (of forPlayer or stricter) for a way that ends outside the battlefield the player is in
function access.inTheOpen(ctx)
    ctx.inBattlefield = nil
    setKey(ctx)
end

-- this ctx for a way made without a mount
function access.unmounted(ctx)
    ctx.mounts, ctx.chocoboLicense = nil, nil
    ctx.accessKey = keyOf(ctx)
    setKey(ctx)
end

-- (tests, a change the player made: a Home Point touched, a key item) read the player again at the next look
function access.forget(id)
    if id == nil then
        kept = {}
        return
    end

    kept[id] = nil
end

-- Co-op: only what both players may use (the stricter of the two). Switches and passes both on, sets in both, the slower
-- speeds; the nation and its outposts are a's (the player the member goes to), kept only where b may warp too; a's
-- battlefield only (the member goes to a).
function access.stricter(a, b)
    if b == nil then
        return a
    end

    local ctx = {}
    for k, v in pairs(a) do
        ctx[k] = v
    end

    for _, field in ipairs(flagFields) do
        ctx[field] = (a[field] and b[field]) and true or false
    end

    for _, field in ipairs(setFields) do
        local both = {}
        for k in pairs(a[field] or {}) do
            if (b[field] or {})[k] then
                both[k] = true
            end
        end

        ctx[field] = both
    end

    ctx.runSpeed = math.min(a.runSpeed or route.RUN_SPEED, b.runSpeed or route.RUN_SPEED)
    ctx.rideSpeed = math.min(a.rideSpeed or route.RIDE_SPEED, b.rideSpeed or route.RIDE_SPEED)
    ctx.inBattlefield = a.inBattlefield -- (the player it goes to: the other one's battlefield is not where it goes)
    ctx.accessKey = string.format('%s&%s', a.accessKey, b.accessKey)
    setKey(ctx)
    return ctx
end

return access
