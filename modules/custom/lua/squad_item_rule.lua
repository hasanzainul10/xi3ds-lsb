-----------------------------------
-- XI: Forever Offline: the Gambit action "Use item" (squad-bags-levels-plan-2026-12-03.md, step 5, D14).
--
-- A Rule Set rule { target = 'SELF', conds = ..., action = { 'item', 'ECHO_DROPS' } } makes the squad mate use that item on
-- itself when the rule's conditions hold, e.g. "Self: Silence -> Use item Echo Drops". At every level:
--   * level 3 (squad bags): the item comes out of the mate's own bag;
--   * levels 1 and 2: out of what was traded to the mate (the old medicine and juice counters); nothing is free.
-- The items: the medicines (squad_meds.lua) and the juices (squad_juice.lua), with the same effects as the automatic
-- routines (the item's own script for a medicine, Refresh for a juice). A medicine is not used when the mate has none of
-- the statuses it removes, a juice not while Refresh is on, so a broad rule does not waste the stock.
-- (2026-12-04, D25) Also Potion / Hi-Potion / X-Potion, Ether / Hi-Ether / Super Ether, Elixir / Hi-Elixir (squad_meds.lua
-- `restores`): their own item script, used only while the mate misses HP (or MP); the rule's condition (HP < 50% ...)
-- says when. Levels 1-2 keep them in the medicine counters ([SqM], filled by trading), level 3 in the bag.
-- The map server (gambits_container.cpp, G_REACTION::ITEM) asks through the listener SQUAD_ITEM_REQUEST; the answer is the
-- mate's local var SQUAD_ITEM_USED (1 = used). A library: squad.lua requires it.
-----------------------------------
local U = {}

local meds  = require('modules/custom/lua/squad_meds')
local juice = require('modules/custom/lua/squad_juice')
local bags  = require('modules/custom/lua/squad_bags')

-- NAME -> item id, and back (ECHO_DROPS, HOLY_WATER, ORANGE_JUICE, YAGUDO_DRINK ...)
U.BY_NAME = {}
U.NAME_OF = {}
local function key(name)
    return (string.gsub(string.upper(name), '[^%w]+', '_'))
end

for itemId, info in pairs(meds.items) do
    U.BY_NAME[key(info.name)], U.NAME_OF[itemId] = itemId, key(info.name)
end

for itemId, info in pairs(juice.items) do
    U.BY_NAME[key(info.name)], U.NAME_OF[itemId] = itemId, key(info.name)
end

-- (Squadmates V2, 2026-12-12) any other usable item that can be unlocked for the squad, by its xi.item name
-- (BOTTLE_OF_PSYCHOANIMA): a squad mate's body uses it (custom/v2/items.lua, gambits_member.lua); a Classic squad mate
-- keeps the lists above (U.use answers 'unknown' for anything else)
function U.itemId(name)
    local id = U.BY_NAME[name]
    if id == nil then
        local v2 = rawget(xi, 'v2')
        local IT = type(v2) == 'table' and rawget(v2, 'items') or nil
        local other = type(IT) == 'table' and IT.idOf(name) or nil
        if other and IT.why(other) == nil then
            id = other
        end
    end

    return id
end

-- the names a rule may use, sorted (the editor's list: squad_rulesets.lua, gambits_squad.lua)
function U.names()
    local out = {}
    for name in pairs(U.BY_NAME) do
        out[#out + 1] = name
    end

    table.sort(out)
    return out
end

local function label(itemId)
    local info = meds.items[itemId] or juice.items[itemId]
    return info and info.name or tostring(itemId)
end

local function hasAny(mob, names)
    for _, name in ipairs(names) do
        local id = xi.effect and xi.effect[name]
        if id ~= nil and mob:hasStatusEffect(id) then
            return true
        end
    end

    return false
end

-- would the item do anything now? (a medicine: one of its statuses is on; a juice: no Refresh yet)
function U.useful(mob, itemId)
    local med = meds.items[itemId]
    if med and med.restores then
        -- (2026-12-04, D25) Potion / Ether / Elixir: only while the mate misses what it restores
        local missesHP = mob:getHP() < mob:getMaxHP()
        local missesMP = mob:getMaxMP() > 0 and mob:getMP() < mob:getMaxMP()
        return (med.restores:find('HP', 1, true) ~= nil and missesHP) or (med.restores:find('MP', 1, true) ~= nil and missesMP)
    end

    if med then
        return hasAny(mob, med.cures)
    end

    if juice.items[itemId] then
        return mob:getMaxMP() > 0 and not mob:hasStatusEffect(xi.effect.REFRESH)
    end

    return false
end

-- Uses the item on the mate. true = used (gone from its stock), false + why.
-- deps (tests only) = { script = function(itemId) -> table with onItemUse }
function U.use(mob, itemId, deps)
    deps = deps or {}
    local owner = mob:getMaster()
    local mateId = mob:getLocalVar('SQUAD_ID')
    if owner == nil or mateId == 0 or not mob:isAlive() then
        return false, 'nomate'
    end

    local med, drink = meds.items[itemId], juice.items[itemId]
    if med == nil and drink == nil then
        return false, 'unknown'
    end

    if hasAny(mob, meds.blocksItems) then
        return false, 'blocked'
    end

    if not U.useful(mob, itemId) then
        return false, 'useless'
    end

    local stock = med and meds.stock(owner, mateId) or juice.stock(owner, mateId)
    if (stock[itemId] or 0) <= 0 then
        local text = string.format('%s has no %s %s.', mob:getPacketName(), label(itemId),
            bags.mode(owner) and 'in its bag' or 'left (trade it some)')
        if mob:getLocalVar('SQUAD_ITEM_TOLD_' .. itemId) == 0 then
            mob:setLocalVar('SQUAD_ITEM_TOLD_' .. itemId, 1)
            owner:printToPlayer(text, xi.msg.channel.SYSTEM_3)
        end

        return false, 'none'
    end

    local script = nil
    if med then
        script = deps.script and deps.script(itemId)
        if script == nil then
            local ok, obj = pcall(require, 'scripts/items/' .. med.script)
            script = ok and type(obj) == 'table' and type(obj.onItemUse) == 'function' and obj or nil
        end

        if script == nil then
            return false, 'script'
        end
    end

    -- out of the stock first: level 3 the bag (a refusal means the mate has not used anything), else the counter
    local left
    if bags.mode(owner) then
        local took, n = bags.use(owner, mateId, itemId)
        if not took then
            bags.complain(owner, mob, n)
            return false, 'bag'
        end

        left = n
    else
        local var = med and meds.varName(mateId, itemId) or juice.varName(mateId, itemId)
        left = math.max(0, owner:getCharVar(var) - 1)
        owner:setCharVar(var, left)
    end

    if med then
        pcall(script.onItemUse, mob)
    else
        juice.applyEffect(mob, drink)
    end

    mob:setLocalVar('SQUAD_ITEM_TOLD_' .. itemId, 0)
    local text
    if left == 0 then
        text = string.format('*uses %s* That was my last one.', label(itemId))
    else
        text = string.format('*uses %s* (%d left)', label(itemId), left)
    end

    owner:printToPlayer(text, 4, mob:getPacketName())
    return true
end

-- the listener the map server triggers (squad.lua registers it on every squad mate)
function U.onRequest(mob, itemId)
    local ok, used = pcall(U.use, mob, itemId)
    mob:setLocalVar('SQUAD_ITEM_USED', (ok and used == true) and 1 or 0)
    if not ok then
        print('[squad_item_rule] ' .. tostring(used))
    end
end

return U
