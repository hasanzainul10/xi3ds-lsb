-----------------------------------
-- XI: Forever Offline: squad bags (2026-12-03; squad-bags-design-2026-12-03.md)
--
-- (2026-12-03 evening, the owner: squad-bags-levels-plan-2026-12-03.md) Squad bags are LEVEL 3 of a choice made in the
-- launcher for the whole world: 1 = no trove, 2 = trove, 3 = trove + squad bags. The server setting is
-- XITROVE_SQUAD_BAGS (main.lua); the launcher writes it true only together with XITROVE_ENABLED. There is no choice per
-- character any more (the old `!squad bags on|off` and its char var SQUAD_BAGS are gone; a SQUAD_BAGS left on a
-- character is ignored).
-- Level 3: every squad mate has a bag of its own (up to 150 stacks, kept by XITrove beside the account's trove) and eats,
-- drinks and takes medicine ONLY out of that bag. Every use takes one item away; nothing is free: no free food, no
-- "unlimited juice". A mate whose bag has none of what it needs goes without.
-- Levels 1 and 2 (also: level 3 asked for while the trove is off, D1): everything exactly as before, and the bags are not
-- shown anywhere (D15). What is in them stays untouched until the world is at level 3 again.
--
-- This file is the squad scripts' one way to the bags. It decides nothing about items or storage: the C++ module
-- (modules/custom/cpp/xitrove.cpp, the XiTroveBag* functions) does. While the bags cannot be reached at level 3 (the bag
-- table missing, XITrove halted), mates use nothing and say why once.
--
--   !squad bags          (level 3 only) how full each mate's bag is
-- The old counters (the medicines and juices traded to a mate at levels 1-2, or on the co-op Hub) are put into that
-- mate's bag as real items every time the mate is called at level 3 and a counter is not empty (B.convert, D16).
-- Items get into a bag by trading them to the mate (medicines, juices, food, as before) or with the bag window
-- (Squads menu -> Bag: your inventory, the trove and the bags).
-- A mate cannot be deleted while its bag holds anything (B.deleteBlock).
--
-- Kept on the character: SQUAD_BAGS_EVER = 1 once one of its mates was called at level 3 (its bags may hold something).
-- A library: no globals, registers nothing. squad.lua, squad_meds.lua and squad_juice.lua require it.
-----------------------------------
local B = {}

B.VAR      = 'SQUAD_BAGS'      -- (the old per-character switch: only read by B.deleteBlock, as "may have bags")
B.EVER_VAR = 'SQUAD_BAGS_EVER'

local function backend(name)
    local fn = rawget(_G, name)
    return type(fn) == 'function' and fn or nil
end

local function channel()
    return (xi and xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0
end

local function tell(player, text)
    player:printToPlayer(text, channel())
end

-- is this world at level 3? (XITROVE_SQUAD_BAGS and XITROVE_ENABLED both true; says nothing about whether the bags can
-- be reached right now)
function B.worldOn()
    local main = xi and xi.settings and xi.settings.main
    if main == nil then
        return false
    end

    return main.XITROVE_SQUAD_BAGS == true and main.XITROVE_ENABLED == true
end

-- do this character's mates use their bags? (level 3; the same for every character of the world)
function B.mode(owner)
    return owner ~= nil and B.worldOn()
end

-- can bags be used in this world right now? (XITrove on, its bag table there, nothing halted)
function B.ready()
    local fn = backend('XiTroveBagsAvailable')
    if fn == nil then
        return false
    end

    local ok, v = pcall(fn)
    return ok and v == true
end

-- What a mate's bag holds: { [itemId] = quantity } and the item ids in the order of each item's first stack.
-- nil when the bag cannot be read (the mate then uses nothing).
function B.stock(owner, mateId)
    local fn = backend('XiTroveBagStock')
    if fn == nil or mateId == nil or mateId == 0 then
        return nil
    end

    local ok, r = pcall(fn, owner, mateId)
    if not ok or type(r) ~= 'table' or r.ok ~= true then
        return nil
    end

    local have, order = {}, {}
    for _, one in ipairs(r.items or {}) do
        have[one.item] = one.qty
        order[#order + 1] = one.item
    end

    -- (2026-12-11, recruits' bags) an enlisted mate at level 3 carries its things in its character's own bags
    -- (squad_recruits.lua R.bagOf): those count too, first (what the Gear view offers it, what it wears)
    local R = xi and xi.recruits
    local own = backend('XiTroveRecruitStock')
    if own and type(R) == 'table' and type(R.bagOf) == 'function' then
        local okB, botId = pcall(R.bagOf, owner:getID(), mateId)
        local okS, s = false, nil
        if okB and botId then
            okS, s = pcall(own, owner, botId)
        end

        if okS and type(s) == 'table' and s.ok == true then
            local merged, seen = {}, {}
            for _, one in ipairs(s.items or {}) do
                have[one.item] = (have[one.item] or 0) + one.qty
                if not seen[one.item] then
                    seen[one.item], merged[#merged + 1] = true, one.item
                end
            end

            for _, item in ipairs(order) do
                if not seen[item] then
                    seen[item], merged[#merged + 1] = true, item
                end
            end

            order = merged
        end
    end

    return have, order
end

-- Takes one of an item out of a mate's bag. true + how many are left, or false + the refusal: then the mate did NOT
-- get the item and must not act as if it had.
function B.use(owner, mateId, itemId)
    local fn = backend('XiTroveBagUse')
    if fn == nil then
        return false, 'nobags'
    end

    local ok, r = pcall(fn, owner, mateId, itemId)
    if not ok or type(r) ~= 'table' then
        return false, 'server'
    end

    if r.ok ~= true then
        return false, tostring(r.code)
    end

    return true, tonumber(r.left) or 0
end

-- Puts plain pieces of an item into a mate's bag (see apiBagAdd in xitrove.cpp). true, or false + the refusal.
function B.add(owner, mateId, itemId, qty, why, var)
    local fn = backend('XiTroveBagAdd')
    if fn == nil then
        return false, 'nobags'
    end

    local ok, r = pcall(fn, owner, mateId, itemId, qty, why, var)
    if not ok or type(r) ~= 'table' then
        return false, 'server'
    end

    if r.ok ~= true then
        return false, tostring(r.code)
    end

    return true
end

-- stacks in a mate's bag and its limit, or nil when the bag cannot be read
function B.used(owner, mateId)
    local fn = backend('XiTroveBagInfo')
    if fn == nil then
        return nil
    end

    local ok, r = pcall(fn, owner, mateId)
    if not ok or type(r) ~= 'table' or r.ok ~= true then
        return nil
    end

    return tonumber(r.used) or 0, tonumber(r.capacity) or 0
end

local REASONS =
{
    full     = 'its bag is full',
    nobags   = 'squad bags are not available in this world (Trove is off, or its bag table is missing)',
    disabled = 'Trove is switched off in this world',
    nomate   = 'that mate is not yours',
    worn     = 'the mate wears it; take it off first',
    restored = 'your trove is locked: a restored character or world has to be checked first (see the launcher)',
    owner    = 'your trove is locked (see the launcher)',
    halted   = 'Trove has stopped itself after a fault: restart the game servers',
    script   = 'that item cannot be stored',
    exdata   = 'that item cannot be stored',
    unknown  = 'this server does not know that item',
}

function B.reason(code)
    return REASONS[code] or ('it was refused (' .. tostring(code) .. ')')
end

-- Once per call of a mate and reason: why it uses nothing (so a fight is not filled with the same line).
function B.complain(owner, mob, code)
    local key = 'SQUAD_BAG_TOLD_' .. tostring(code)
    if mob:getLocalVar(key) == 1 then
        return
    end

    mob:setLocalVar(key, 1)
    tell(owner, string.format('%s cannot use its bag: %s.', mob:getPacketName(), B.reason(code)))
end

-- A medicine, juice or food traded to a mate while its owner is in bag mode: it goes into that mate's bag.
-- offer = { itemId, slot, quantity }; name = the item's name for the messages. Always true (handled).
function B.onTrade(player, owner, trust, offer, name, say)
    local mateId = trust:getLocalVar('SQUAD_ID')
    local count = math.max(1, tonumber(offer.quantity) or 1)
    if mateId == 0 then
        say('failed')
        return true
    end

    local used, capacity = B.used(owner, mateId)
    if not B.ready() or used == nil then
        tell(player, string.format('%s keeps nothing right now: %s. Your %s stays with you.', trust:getPacketName(), B.reason('nobags'), name))
        return true
    end

    if used >= capacity then
        tell(player, string.format('%s\'s bag is full (%d of %d). Your %s stays with you.', trust:getPacketName(), used, capacity, name))
        return true
    end

    -- the stack leaves your inventory first; if the bag then refuses it, it is handed straight back
    if not player:delItemAt(offer.itemId, count, xi.inv.INVENTORY, offer.slot) then
        say('failed')
        return true
    end

    local ok, code = B.add(owner, mateId, offer.itemId, count, 'trade')
    if not ok then
        local back = pcall(function() return player:addItem(offer.itemId, count) end)
        print(string.format('[squad_bags] %s: %d x item %d traded to mate %d was refused (%s); handed back: %s',
            player:getName(), count, offer.itemId, mateId, tostring(code), tostring(back)))
        tell(player, string.format('%s could not take your %s: %s. It is back in your inventory.', trust:getPacketName(), name, B.reason(code)))
        return true
    end

    local have = B.stock(owner, mateId) or {}
    say('thanks', { item = name })
    tell(player, string.format('%s now has %d %s in its bag.', trust:getPacketName(), have[offer.itemId] or count, name))
    return true
end

-- The food a mate in bag mode eats next: the one it was told to eat if its bag has it, otherwise the first food in
-- the bag. A meal table as squad_food.lua's (name, id, duration, mods), or nil: nothing to eat.
-- food = squad_food.lua's table; meals = squad_meals.lua's (or nil).
local foodKnown = {} -- item id -> meal table, or false (not a food): the item's script is read once
local function mealOf(food, meals, itemId)
    if foodKnown[itemId] == nil then
        local meal = nil
        for _, listed in pairs(food.foods or {}) do
            if listed.id == itemId then
                meal = listed
            end
        end

        if meal == nil and meals and meals.foodScript then
            local name, duration = meals.foodScript(itemId)
            if name then
                meal = { name = name, id = itemId, duration = duration, kind = 'given', price = 0, mods = {} }
            end
        end

        foodKnown[itemId] = meal or false
    end

    return foodKnown[itemId] or nil
end

B.mealOf = mealOf

-- (2026-12-04, D11) the mate's food mode (squad_meals.lua M.MODE_*, local var SQUAD_FOOD_MODE): 0 = the chosen food,
-- else whatever is in the bag; 1 = only the chosen food (nothing when it runs out; said once); 2 = eat nothing.
function B.pickFood(owner, mob, food, meals)
    local mode = mob:getLocalVar('SQUAD_FOOD_MODE')
    if mode == 2 then
        return nil
    end

    local have, order = B.stock(owner, mob:getLocalVar('SQUAD_ID'))
    if have == nil then
        return nil, 'nobags'
    end

    local chosen = mob:getLocalVar('SQUAD_FOOD_PICK')
    if chosen ~= 0 and (have[chosen] or 0) > 0 then
        local meal = mealOf(food, meals, chosen)
        if meal then
            return meal
        end
    end

    if chosen ~= 0 and mode == 1 then
        if mob:getLocalVar('SQUAD_FOOD_OUTTOLD') == 0 then
            mob:setLocalVar('SQUAD_FOOD_OUTTOLD', 1)
            local meal = mealOf(food, meals, chosen)
            tell(owner, string.format('%s has no %s left in its bag and eats nothing (its food is set to only this one).',
                mob:getPacketName(), meal and meal.name or 'food of the kind you chose'))
        end

        return nil
    end

    for _, itemId in ipairs(order) do
        if (have[itemId] or 0) > 0 then
            local meal = mealOf(food, meals, itemId)
            if meal then
                return meal
            end
        end
    end

    return nil
end

-- Why a mate may not be deleted (a line for the player), or nil. In bag mode - or once it was ever on - a mate may
-- have things in its bag; it is deleted only when the bag is known to be empty.
function B.deleteBlock(player, mate)
    local ever = false
    pcall(function() ever = player:getCharVar(B.EVER_VAR) == 1 or player:getCharVar(B.VAR) == 1 end)
    if not ever then
        return nil
    end

    -- (levels 1-2) the bag cannot be opened there (D15), so a mate whose bag may hold something is kept until it can
    if not B.worldOn() then
        local usedHere = B.ready() and B.used(player, mate.id) or nil
        if usedHere == 0 then
            return nil
        end

        return string.format('%s may still hold items from squad bags (level 3 in the launcher). It is not deleted: switch the'
            .. ' world to level 3, empty its bag, then delete it.', mate.name)
    end

    local used = B.used(player, mate.id)
    if used == nil then
        return string.format('%s may have things in its bag, and the bags cannot be read right now (%s). It is not deleted.',
            mate.name, B.reason('nobags'))
    end

    if used > 0 then
        return string.format('%s still has %d stack%s in its bag. Take them out first (Squads menu -> Bag); then it can be deleted.',
            mate.name, used, used == 1 and '' or 's')
    end

    return nil
end

-- (D16) At level 3, what a mate carries in the old counters (medicines and juices traded to it at levels 1-2, or on the
-- co-op Hub) becomes real items in its bag, every time it is called and a counter is not empty; the counter is emptied
-- by the C++ module in the same step (apiBagAdd with `var`). counters = { { var = function(mateId, itemId),
-- items = { [itemId] = { name = ... } } }, ... } (squad_meds.lua and squad_juice.lua). Returns how many items moved.
-- Nothing happens below level 3 or while the bags cannot be reached (the counters then stay as they are).
function B.convert(player, mate, counters, say)
    if not B.mode(player) or mate == nil or (mate.id or 0) == 0 then
        return 0
    end

    pcall(function()
        if player:getCharVar(B.EVER_VAR) ~= 1 then
            player:setCharVar(B.EVER_VAR, 1)
        end
    end)

    if not B.ready() then
        return 0
    end

    local moved = 0
    for _, counter in ipairs(counters or {}) do
        for itemId, info in pairs(counter.items or {}) do
            local var = counter.var(mate.id, itemId)
            local n = player:getCharVar(var)
            if n > 0 then
                local ok, code = B.add(player, mate.id, itemId, n, 'migrate', var)
                if ok then
                    moved = moved + n
                elseif say then
                    say(player, string.format('%s kept %d %s outside its bag: %s.', mate.name, n, info.name or 'item', B.reason(code)))
                end
            end
        end
    end

    if moved > 0 and say then
        say(player, string.format('%s put %d medicine%s and juice%s it carried into its bag.', mate.name, moved,
            moved == 1 and '' or 's', moved == 1 and '' or 's'))
    end

    return moved
end

-- !squad bags (level 3 only; squad.lua does not route the word to here below level 3, D15). deps = { say = ... }.
function B.command(player, squad, word, deps)
    local say = deps.say

    -- stacks of a mate that no longer exists (deleted outside the game) go to the trove: nothing is left ownerless
    local rescue = backend('XiTroveBagRescue')
    if rescue and B.ready() then
        local okRescue, moved = pcall(rescue, player)
        if okRescue and type(moved) == 'table' and moved.ok == true and (tonumber(moved.stacks) or 0) > 0 then
            say(player, string.format('%d stack(s) of a squad mate that is gone were moved to your trove.', moved.stacks))
        end
    end

    if not B.ready() then
        return say(player, 'Squad bags cannot be read right now: ' .. B.reason('nobags') .. '.')
    end

    say(player, 'Squad bags: your mates eat, drink and take medicine only out of their own bags. Squads menu -> Bag opens one.')
    for _, mate in ipairs(squad) do
        local used, capacity = B.used(player, mate.id)
        if used ~= nil then
            say(player, string.format('  %d %s: %d of %d stacks', mate.slot, mate.name, used, capacity))
        end
    end
end

return B
