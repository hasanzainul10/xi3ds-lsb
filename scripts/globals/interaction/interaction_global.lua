-----------------------------------
require('scripts/globals/interaction/interaction_lookup')
-----------------------------------

-- Used by core to call into the loaded interaction handlers
InteractionGlobal = InteractionGlobal or {}
InteractionGlobal.lookup = InteractionGlobal.lookup or InteractionLookup:new()
InteractionGlobal.zones = InteractionGlobal.zones or {}

-----------------------------------
-- Called during server and test init:
-- [C++] do_init()
-- [C++] luautils::InitInteractionGlobal()
-- [Lua] InteractionGlobal.initZones(zoneMapping)
-----------------------------------
function InteractionGlobal.initZones(zoneMapping)
    -- Add the given zones to the zones table
    for zoneId, zoneName in pairs(zoneMapping) do
        InteractionGlobal.zones[zoneId] = zoneName
    end

    -- Lite card: a zone's handlers load with the zone (loadZone).
    local ok, index = pcall(require, 'scripts/globals/interaction/container_index')
    if ok and type(index) == 'table' then
        InteractionGlobal.index = index
        InteractionGlobal.zonesLoaded = {}
        InteractionGlobal.fileUses = {}
        local containers = {}
        for i, path in ipairs(index.always) do
            containers[i] = utils.prequire(path)
            containers[i].filename = path
        end

        InteractionGlobal.lookup:addContainers(containers)
        return
    end

    if not ok and not tostring(index):find('not found', 1, true) then
        printf('container_index failed, loading every zone at start: %s', tostring(index))
    end

    InteractionGlobal.loadDefaultActions(false)
    InteractionGlobal.loadContainers(false)
end

-- Lite card: load the default actions and containers of one zone, once.
function InteractionGlobal.loadZone(zoneId)
    local index = InteractionGlobal.index
    if not index or InteractionGlobal.zonesLoaded[zoneId] then
        return
    end

    InteractionGlobal.zonesLoaded[zoneId] = true
    InteractionGlobal.loadDefaultActionsForZone(zoneId, false)
    local uses = InteractionGlobal.fileUses
    for _, path in ipairs(index.zones[zoneId] or {}) do
        -- A file something else loaded first is not ours to unload.
        if uses[path] or package.loaded[path] == nil then
            uses[path] = (uses[path] or 0) + 1
        end

        local container = utils.prequire(path)
        container.filename = path
        InteractionGlobal.lookup:addContainerForZone(container, zoneId)
    end
end

-- Lite card: drop what loadZone loaded for a zone that is going away.
-- Containers that a module changed stay, as a fresh copy would lose that.
function InteractionGlobal.unloadZone(zoneId)
    local index = InteractionGlobal.index
    if not index or not InteractionGlobal.zonesLoaded[zoneId] then
        return
    end

    InteractionGlobal.zonesLoaded[zoneId] = nil
    local lookup = InteractionGlobal.lookup
    lookup:removeZone(zoneId)
    package.loaded[string.format('scripts/zones/%s/DefaultActions', InteractionGlobal.zones[zoneId])] = nil

    local uses = InteractionGlobal.fileUses
    for _, path in ipairs(index.zones[zoneId] or {}) do
        if uses[path] then
            uses[path] = uses[path] > 1 and uses[path] - 1 or nil
            local container = package.loaded[path]
            if
                not uses[path] and
                type(container) == 'table' and
                container.id and
                not lookup.everywhere[container.id]
            then
                package.loaded[path] = nil
                lookup.containers[container.id] = nil
            end
        end
    end
end

-- Add container handlers found for the added zones
function InteractionGlobal.loadContainers(shouldReloadRequires)
    -- Convert from zero-index to one-index
    local zoneIds = {}
    for zoneId, _ in pairs(InteractionGlobal.zones) do
        zoneIds[#zoneIds + 1] = zoneId
    end

    local interactionContainersPath = 'scripts/globals/interaction_containers'
    if shouldReloadRequires then
        package.loaded[interactionContainersPath] = nil
    end

    local containerFiles = GetContainerFilenamesList()
    local containers = {}
    for i = 1, #containerFiles do
        containers[i] = utils.prequire(containerFiles[i])
        containers[i].filename = containerFiles[i]
    end

    InteractionGlobal.lookup:addContainers(containers, zoneIds)
end

-- Load default actions in added zones
function InteractionGlobal.loadDefaultActions(shouldReloadRequires)
    for zoneId, _ in pairs(InteractionGlobal.zones) do
        InteractionGlobal.loadDefaultActionsForZone(zoneId, shouldReloadRequires)
    end
end

local function fileExists(path)
    local f = io.open(path, 'r')
    return f ~= nil and io.close(f)
end

-- Load default actions for a specific zone
function InteractionGlobal.loadDefaultActionsForZone(zoneId, shouldReloadRequires)
    local zoneName = InteractionGlobal.zones[zoneId]
    if not zoneName then
        printf('Unable to load default actions for zone %d, since it hasn\'t been initialized.', zoneId)
        return
    end

    -- Path to zone-specific default actions
    local defaultActionPath = string.format('scripts/zones/%s/DefaultActions', zoneName)
    if shouldReloadRequires then
        package.loaded[defaultActionPath] = nil
    end

    -- Only add default handlers if DefaultActions file is found in zone directory
    if fileExists(defaultActionPath .. '.lua') then
        local ok, res = pcall(require, defaultActionPath)
        if ok then
            InteractionGlobal.lookup:addDefaultHandlers(zoneId, res)
        else
            printf('Error while loading default actions for %s: %s', zoneName, res)
            return
        end
    end
end

-- Reloads the framework which is useful during development
function InteractionGlobal.reload(shouldReloadData)
    if shouldReloadData then
        InteractionGlobal.lookup = InteractionLookup:new()
        InteractionGlobal.loadDefaultActions(true)
        InteractionGlobal.loadContainers(true)
    else
        InteractionGlobal.lookup = InteractionLookup:new(InteractionGlobal.lookup)
    end
end

function InteractionGlobal.afterZoneIn(player, fallbackFn)
    return InteractionGlobal.lookup:afterZoneIn(player, fallbackFn)
end

function InteractionGlobal.onSteal(player, mob, ability, action, fallbackFn)
    return InteractionGlobal.lookup:onSteal(player, mob, ability, action, fallbackFn)
end

function InteractionGlobal.onTrigger(player, npc, fallbackFn)
    return InteractionGlobal.lookup:onTrigger(player, npc, fallbackFn)
end

function InteractionGlobal.onTrade(player, npc, trade, fallbackFn)
    return InteractionGlobal.lookup:onTrade(player, npc, trade, fallbackFn)
end

function InteractionGlobal.onMobDeath(mob, player, optParams, fallbackFn)
    return InteractionGlobal.lookup:onMobDeath(mob, player, optParams, fallbackFn)
end

function InteractionGlobal.onZoneIn(player, prevZone, fallbackFn)
    return InteractionGlobal.lookup:onZoneIn(player, prevZone, fallbackFn)
end

function InteractionGlobal.onZoneOut(player, fallbackFn)
    return InteractionGlobal.lookup:onZoneOut(player, fallbackFn)
end

function InteractionGlobal.onTriggerAreaEnter(player, triggerArea, instance, fallbackFn)
    return InteractionGlobal.lookup:onTriggerAreaEnter(player, triggerArea, instance, fallbackFn)
end

function InteractionGlobal.onTriggerAreaLeave(player, triggerArea, instance, fallbackFn)
    return InteractionGlobal.lookup:onTriggerAreaLeave(player, triggerArea, instance, fallbackFn)
end

function InteractionGlobal.onEventFinish(player, csid, option, npc, fallbackFn)
    return InteractionGlobal.lookup:onEventFinish(player, csid, option, npc, fallbackFn)
end

function InteractionGlobal.onEventUpdate(player, csid, option, npc, fallbackFn)
    return InteractionGlobal.lookup:onEventUpdate(player, csid, option, npc, fallbackFn)
end

function InteractionGlobal.onFishingCheck(player, areaId)
    return InteractionGlobal.lookup:onFishingCheck(player, areaId)
end

function InteractionGlobal.onFurniturePlaced(player, item, fallbackFn)
    return InteractionGlobal.lookup:onFurniturePlaced(player, item, fallbackFn)
end

function InteractionGlobal.onFurnitureRemoved(player, item, fallbackFn)
    return InteractionGlobal.lookup:onFurnitureRemoved(player, item, fallbackFn)
end

return InteractionGlobal
