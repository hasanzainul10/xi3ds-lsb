-----------------------------------
-- Squad mate food choice (2026-11-22; Altair's suggestion, the user's rule). Used by squad.lua.
--
-- !squad food <slot> opens a menu for that mate: "As it comes" (the mate picks by job and level, as before) or a food
-- of your choosing. A food has to be unlocked first, once per character, for what one costs on the auction house on
-- average (squad_food.lua's price x the launcher's "Auction house prices" rule). Unlocked foods are free from then on,
-- for every mate, like the food they always ate.
--   !squad food <slot> auto   back to the mate's own pick, without the menu
-- Kept on your character: SQUAD_FOOD_<mate id> = the item id it was told to eat (0 = its own pick),
-- SQUAD_FOODU_<item id> = 1 once that food is unlocked.
-----------------------------------
local M = {}

local PER_PAGE = 2 -- the menu box shows a title and three lines: two foods and "More..." / "Back."

M.pickVar = function(mateId)
    return 'SQUAD_FOOD_' .. tostring(mateId)
end

M.unlockVar = function(itemId)
    return 'SQUAD_FOODU_' .. tostring(itemId)
end

-----------------------------------
-- (2026-12-04, squad bags step 6; D11) at level 3 (squad bags) a mate eats only out of its own bag, and its food has a
-- mode: 0 = the food it was told to eat, else whatever food is in its bag (what level 3 did from the start);
-- 1 = only that food (it goes without when that runs out, and says so once); 2 = it eats nothing.
-- Kept on your character: SQUAD_FOODM_<mate id> = the mode (levels 1 and 2 do not read it), SQUAD_FOODL_<mate id> =
-- the food it ate last (every level; the Food tab shows it).
-----------------------------------
M.MODE_ELSE, M.MODE_ONLY, M.MODE_NOTHING = 0, 1, 2

M.modeVar = function(mateId)
    return 'SQUAD_FOODM_' .. tostring(mateId)
end

M.lastVar = function(mateId)
    return 'SQUAD_FOODL_' .. tostring(mateId)
end

-- the squad bags (level 3); nil when squad_bags.lua is not there
local okBags, bags = pcall(require, 'modules/custom/lua/squad_bags')
if not okBags or type(bags) ~= 'table' then
    bags = nil
end

local function bagMode(player)
    return bags ~= nil and player ~= nil and bags.mode(player) == true
end

M.bagMode = bagMode

-----------------------------------
-- (2026-11-23, FalconX51; the user: yes) any food can join the menu: trade one to a mate and it is unlocked for the whole
-- squad (the traded one is the price), listed under "Foods you gave". It is eaten as the real item (its own script's
-- stats and length, scripts/items/<name>.lua). Kept on your character: SQUAD_FOODX_<n> = item id (n = 1..EXTRA_MAX),
-- SQUAD_FOODD_<item id> = its length in seconds. A listed food traded the same way is unlocked without the gil.
-----------------------------------
-- (2026-12-10, Discord Jaymz "Squad food limit") 60 (was 30), and a food you gave can be forgotten (M.forget: !squad food
-- forget <item>, the Food tab's Forget button) to make room for a better one
M.EXTRA_MAX = 60

local function pretty(name)
    return (tostring(name or '?'):gsub('_', ' '):gsub('(%a)([%w\']*)', function(a, b)
        return a:upper() .. b
    end))
end

-- the item's own food script: its name and how long the food lasts, or nil when it is not a food
M.foodScript = function(itemId)
    local okItem, item = pcall(function()
        return GetReadOnlyItem and GetReadOnlyItem(itemId)
    end)
    local name = okItem and item and item:getName() or nil
    if not name or name == '' then
        return nil
    end

    local f = io.open('scripts/items/' .. string.lower(name) .. '.lua', 'r')
    if not f then
        return nil
    end

    local text = f:read('*a')
    f:close()
    if not text:find('addStatusEffect(xi.effect.FOOD', 1, true) then
        return nil
    end

    -- (2026-12-15, Discord Jaymz) used on an enemy only (Bottle of Yellow Liquid, on a Mammet): no food. The game's targets
    -- from bots.cpp BotItemUseInfo; without them, as before.
    if type(rawget(_G, 'BotItemUseInfo')) == 'function' then
        local okInfo, info = pcall(BotItemUseInfo, itemId)
        local self = (xi.targetType and xi.targetType.SELF) or 1
        if okInfo and type(info) == 'table' and info.targets and bit.band(info.targets, self) == 0 then
            return nil
        end
    end

    local duration = tonumber(text:match('xi%.effect%.FOOD%s*,%s*{[^}]-duration%s*=%s*(%d+)'))
    if not duration or duration <= 0 then
        return nil
    end

    return pretty(name), duration
end

M.extraMeal = function(player, itemId)
    if player == nil or itemId == nil or itemId == 0 then
        return nil
    end

    local duration = player:getCharVar('SQUAD_FOODD_' .. tostring(itemId))
    if duration <= 0 then
        return nil
    end

    local name = M.foodScript(itemId) or ('Item ' .. tostring(itemId))
    return { name = name, id = itemId, duration = duration, kind = 'given', price = 0, mods = {} }
end

M.extras = function(player)
    local list = {}
    for i = 1, M.EXTRA_MAX do
        local meal = M.extraMeal(player, player:getCharVar('SQUAD_FOODX_' .. i))
        if meal then
            list[#list + 1] = meal
        end
    end

    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

M.byId = function(food, itemId, player)
    for key, meal in pairs(food.foods or {}) do
        if meal.id == itemId then
            return meal, key
        end
    end

    return M.extraMeal(player, itemId)
end

-- A food traded to a mate (squad.lua xi.squad.onTrade). True when the item was a food (taken, or told why not).
M.giveFood = function(player, owner, offer, food, say)
    local listed = nil
    for _, meal in pairs(food.foods or {}) do
        if meal.id == offer.itemId then
            listed = meal
        end
    end

    local name, duration = M.foodScript(offer.itemId)
    if listed == nil and name == nil then
        return false
    end

    local unlockedVar = M.unlockVar(offer.itemId)
    if owner:getCharVar(unlockedVar) == 1 or (listed == nil and owner:getCharVar('SQUAD_FOODD_' .. offer.itemId) > 0) then
        say('alreadyhave', { item = listed and listed.name or name })
        return true
    end

    local free = nil
    if listed == nil then
        for i = 1, M.EXTRA_MAX do
            if owner:getCharVar('SQUAD_FOODX_' .. i) == 0 then
                free = i
                break
            end
        end

        if free == nil then
            player:printToPlayer(string.format('Your squad already knows %d foods of its own: that is all it can keep. Forget one first (!squad food forget <food>, or Forget in the Food tab).', M.EXTRA_MAX), xi.msg.channel.SYSTEM_3)
            return true
        end
    end

    if not player:delItemAt(offer.itemId, 1, xi.inv.INVENTORY, offer.slot) then
        say('failed')
        return true
    end

    if listed then
        owner:setCharVar(unlockedVar, 1)
    else
        owner:setCharVar('SQUAD_FOODX_' .. free, offer.itemId)
        owner:setCharVar('SQUAD_FOODD_' .. offer.itemId, duration)
    end

    say('thanks', { item = listed and listed.name or name })
    player:printToPlayer(string.format('%s is unlocked for your squad: choose it with !squad food <slot>%s.', listed and listed.name or name,
        listed and '' or ' (under "Foods you gave")'), xi.msg.channel.SYSTEM_3)
    return true
end

-- (2026-12-10, Discord Jaymz) the food you gave that `what` names: its item id or its name ("Sole Sushi", "sole_sushi",
-- case and spaces do not matter); nil when no food you gave is called that
M.givenId = function(player, what)
    local id = tonumber(what)
    local key = string.lower((tostring(what or ''):gsub('[%s_]+', '')))
    for _, meal in ipairs(M.extras(player)) do
        if (id ~= nil and meal.id == id) or (id == nil and key ~= '' and string.lower((meal.name:gsub('[%s_]+', ''))) == key) then
            return meal.id, meal.name
        end
    end

    return nil
end

-- (2026-12-10) forgets a food you gave: its slot is free again. A mate told to eat it goes back to its own pick (levels
-- 1-2; at level 3 the bag decides). Nothing is given back: the traded food was the price. Returns ok, words.
M.forget = function(player, squad, itemId, deps)
    local id, name = M.givenId(player, itemId)
    if id == nil then
        return false, 'That is not one of the foods you gave.'
    end

    for i = 1, M.EXTRA_MAX do
        if player:getCharVar('SQUAD_FOODX_' .. i) == id then
            player:setCharVar('SQUAD_FOODX_' .. i, 0)
        end
    end

    player:setCharVar('SQUAD_FOODD_' .. id, 0)
    local moved = {}
    for _, mate in ipairs(squad or {}) do
        if player:getCharVar(M.pickVar(mate.id)) == id and not bagMode(player) then
            M.set(player, mate, 0, deps)
            moved[#moved + 1] = mate.name
        end
    end

    return true, string.format('Your squad forgot %s.%s', name,
        #moved > 0 and string.format(' %s pick%s its own food again.', table.concat(moved, ', '), #moved == 1 and 's' or '') or '')
end

-- what unlocking a food costs: its average auction house price, moved by the launcher's price rule
M.price = function(meal)
    local rate = tonumber(xi and xi.settings and xi.settings.main and xi.settings.main.AH_PRICE_RATE) or 1
    if rate <= 0 then
        rate = 1
    end

    return math.max(1, math.floor((meal.price or 1000) * rate + 0.5))
end

M.unlocked = function(player, meal)
    return meal.kind == 'given' or player:getCharVar(M.unlockVar(meal.id)) == 1
end

-- the foods of one kind, cheapest first
M.ofKind = function(food, kind)
    local list = {}
    for _, meal in pairs(food.foods or {}) do
        if meal.kind == kind then
            list[#list + 1] = meal
        end
    end

    table.sort(list, function(a, b)
        if (a.price or 0) ~= (b.price or 0) then
            return (a.price or 0) < (b.price or 0)
        end

        return a.name < b.name
    end)

    return list
end

-- the food a mate that is out was told to eat (nil = its own pick)
M.chosen = function(mob, food)
    local id = mob:getLocalVar('SQUAD_FOOD_PICK')
    if id == nil or id == 0 then
        return nil
    end

    return (M.byId(food, id, mob:getMaster()))
end

M.onSpawn = function(player, trust, mate)
    trust:setLocalVar('SQUAD_FOOD_PICK', player:getCharVar(M.pickVar(mate.id)))
    trust:setLocalVar('SQUAD_FOOD_MODE', player:getCharVar(M.modeVar(mate.id))) -- (2026-12-04) level 3 only
end

local function commas(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub('(%d%d%d)', '%1,'):reverse()
    return (out:gsub('^,', ''))
end

M.commas = commas

-- Tells the mate (and the one out with you, if it is) what to eat. itemId 0 = its own pick.
M.set = function(player, mate, itemId, deps)
    player:setCharVar(M.pickVar(mate.id), itemId)
    for _, trust in ipairs(deps.trusts or {}) do
        if trust:getLocalVar('SQUAD_ID') == mate.id then
            trust:setLocalVar('SQUAD_FOOD_PICK', itemId)
            -- the meal it has now ends, so the new one is eaten when the next fight starts
            if trust:getLocalVar('SQUAD_FOOD_ID') ~= 0 and trust:getLocalVar('SQUAD_FOOD_ID') ~= itemId then
                pcall(function()
                    if trust:getLocalVar('SQUAD_FOOD_FX') == 1 then
                        trust:delStatusEffect(xi.effect.FOOD)
                    end
                end)
                trust:setLocalVar('SQUAD_FOOD_UNTIL', 0)
            end
        end
    end
end

-- (2026-12-04) level 3: how the mate keeps to its food (M.MODE_*), on your character and on the mate that is out
M.setMode = function(player, mate, mode, deps)
    player:setCharVar(M.modeVar(mate.id), mode)
    for _, trust in ipairs(deps.trusts or {}) do
        if trust:getLocalVar('SQUAD_ID') == mate.id then
            trust:setLocalVar('SQUAD_FOOD_MODE', mode)
            trust:setLocalVar('SQUAD_FOOD_OUTTOLD', 0)
        end
    end
end

-- (2026-12-04) a mate has eaten (squad.lua eatIfNeeded): kept for the Food tab, and "none left" may be said again
M.ate = function(mob, meal)
    local owner = mob:getMaster()
    if owner ~= nil and meal ~= nil and mob:getLocalVar('SQUAD_ID') ~= 0 then
        owner:setCharVar(M.lastVar(mob:getLocalVar('SQUAD_ID')), meal.id)
    end

    mob:setLocalVar('SQUAD_FOOD_OUTTOLD', 0)
end

local function later(player, func)
    player:timer(250, function(entity)
        func(entity)
    end)
end

local function menu(player, title, options, back)
    player:setFreezeFlag(true)
    player:customMenu({
        title = title,
        options = options,
        onCancelled = function(playerArg)
            if back then
                later(playerArg, back)
            else
                playerArg:setFreezeFlag(false)
            end
        end,
        onEnd = function(playerArg)
            playerArg:setFreezeFlag(false)
        end,
    })
end

local function paged(player, title, entries, page, back)
    local pages = math.max(1, math.ceil(#entries / PER_PAGE))
    page = math.max(1, math.min(page, pages))
    local options = {}
    for i = (page - 1) * PER_PAGE + 1, math.min(#entries, page * PER_PAGE) do
        options[#options + 1] = { entries[i].label, entries[i].run }
    end

    if page < pages then
        options[#options + 1] = { 'More...', function(playerArg)
            later(playerArg, function(entity)
                paged(entity, title, entries, page + 1, back)
            end)
        end }
    elseif back then
        options[#options + 1] = { 'Back.', function(playerArg)
            later(playerArg, back)
        end }
    end

    menu(player, pages > 1 and string.format('%s %d/%d', title, page, pages) or title, options, back)
end

local function choose(player, mate, meal, deps)
    M.set(player, mate, meal.id, deps)
    deps.say(player, string.format('%s eats %s from now on (when the next fight starts).', mate.name, meal.name))
end

local function askUnlock(player, mate, meal, deps, back)
    local cost = M.price(meal)
    menu(player, string.format('Unlock %s for %s gil?', meal.name, commas(cost)),
    {
        { 'Yes, unlock it.', function(playerArg)
            if M.unlocked(playerArg, meal) then
                choose(playerArg, mate, meal, deps)
            elseif playerArg:getGil() < cost then
                deps.say(playerArg, string.format('%s costs %s gil to unlock and you have %s.', meal.name, commas(cost), commas(playerArg:getGil())))
            else
                playerArg:delGil(cost)
                playerArg:setCharVar(M.unlockVar(meal.id), 1)
                deps.say(playerArg, string.format('%s is unlocked for your squad (%s gil). It is free from now on.', meal.name, commas(cost)))
                choose(playerArg, mate, meal, deps)
            end
        end },
        { 'No.', function(playerArg)
            if back then
                later(playerArg, back)
            end
        end },
    }, back)
end

local function kindMenu(player, mate, kind, deps, back)
    local entries = {}
    for _, meal in ipairs(kind == 'given' and M.extras(player) or M.ofKind(deps.food, kind)) do
        local mine = M.unlocked(player, meal)
        entries[#entries + 1] =
        {
            label = mine and (meal.name .. ' (unlocked)') or string.format('%s - %s gil', meal.name, commas(M.price(meal))),
            run = function(playerArg)
                if M.unlocked(playerArg, meal) then
                    choose(playerArg, mate, meal, deps)
                else
                    later(playerArg, function(entity)
                        askUnlock(entity, mate, meal, deps, function(e)
                            kindMenu(e, mate, kind, deps, back)
                        end)
                    end)
                end
            end,
        }
    end

    paged(player, kind == 'given' and 'Foods you gave' or (deps.food.kindNames and deps.food.kindNames[kind]) or kind, entries, 1, back)
end

-- (2026-12-04) what a mode means, said after a change
M.modeText = function(name, mode, mealName)
    if mode == M.MODE_NOTHING then
        return string.format('%s eats nothing until you choose a food again.', name)
    elseif mode == M.MODE_ONLY then
        return string.format('%s eats only %s, and nothing when that runs out.', name, mealName or 'the food you chose')
    end

    return string.format('%s eats %s, else whatever food is in its bag.', name, mealName or 'the food you chose')
end

-- the foods in a mate's bag, in the bag's order: { { meal, count } ... }, or nil when the bag cannot be read
M.bagFoods = function(player, mate, food)
    local have, order = bags.stock(player, mate.id)
    if have == nil then
        return nil
    end

    local out, seen = {}, {}
    for _, itemId in ipairs(order or {}) do
        if not seen[itemId] and (have[itemId] or 0) > 0 then
            seen[itemId] = true
            local meal = bags.mealOf(food, M, itemId)
            if meal then
                out[#out + 1] = { meal = meal, count = have[itemId] }
            end
        end
    end

    return out
end

-- (2026-12-04, D11) level 3: the chat menu lists the foods in the mate's own bag (no unlocking, no gil)
M.openBag = function(player, mate, deps)
    local list = M.bagFoods(player, mate, deps.food)
    if list == nil then
        deps.say(player, string.format('%s\'s bag cannot be read right now: %s.', mate.name, bags.reason('nobags')))
        return
    end

    local entries =
    {
        {
            label = 'Whatever is in its bag',
            run = function(playerArg)
                M.set(playerArg, mate, 0, deps)
                M.setMode(playerArg, mate, M.MODE_ELSE, deps)
                deps.say(playerArg, string.format('%s eats whatever food is in its bag.', mate.name))
            end,
        },
    }
    for _, one in ipairs(list) do
        local meal = one.meal
        entries[#entries + 1] =
        {
            label = string.format('%s (%d)', meal.name, one.count),
            run = function(playerArg)
                M.set(playerArg, mate, meal.id, deps)
                local mode = playerArg:getCharVar(M.modeVar(mate.id))
                if mode == M.MODE_NOTHING then
                    mode = M.MODE_ELSE
                    M.setMode(playerArg, mate, mode, deps)
                end

                deps.say(playerArg, M.modeText(mate.name, mode, meal.name) .. ' (From the next fight.)')
            end,
        }
    end

    entries[#entries + 1] =
    {
        label = 'Eat nothing',
        run = function(playerArg)
            M.setMode(playerArg, mate, M.MODE_NOTHING, deps)
            deps.say(playerArg, M.modeText(mate.name, M.MODE_NOTHING))
        end,
    }

    local pick, mode = player:getCharVar(M.pickVar(mate.id)), player:getCharVar(M.modeVar(mate.id))
    local now = pick ~= 0 and bags.mealOf(deps.food, M, pick) or nil
    local title = 'whatever is in its bag'
    if mode == M.MODE_NOTHING then
        title = 'nothing'
    elseif now then
        title = now.name .. (mode == M.MODE_ONLY and ' only' or '')
    end

    paged(player, string.format('%s eats: %s', mate.name, title), entries, 1, nil)
end

-- The first menu: the mate's own pick, then the kinds of food (the kind its job usually eats first).
M.open = function(player, mate, deps)
    if bagMode(player) then
        return M.openBag(player, mate, deps)
    end

    local food = deps.food
    local now = M.byId(food, player:getCharVar(M.pickVar(mate.id)), player)
    local own = food.roleByJob and food.roleByJob[mate.mjob]
    local kinds = {}
    if own then
        kinds[#kinds + 1] = own
    end

    for _, kind in ipairs(food.kinds or {}) do
        if kind ~= own then
            kinds[#kinds + 1] = kind
        end
    end

    local function top(entity)
        M.open(entity, mate, deps)
    end

    local entries =
    {
        {
            label = 'As it comes (by job and level)',
            run = function(playerArg)
                M.set(playerArg, mate, 0, deps)
                deps.say(playerArg, string.format('%s picks its own food again.', mate.name))
            end,
        },
    }
    if #M.extras(player) > 0 then
        kinds[#kinds + 1] = 'given'
    end

    for _, kind in ipairs(kinds) do
        entries[#entries + 1] =
        {
            label = kind == 'given' and 'Foods you gave' or (food.kindNames and food.kindNames[kind]) or kind,
            run = function(playerArg)
                later(playerArg, function(entity)
                    kindMenu(entity, mate, kind, deps, top)
                end)
            end,
        }
    end

    paged(player, string.format('%s eats: %s', mate.name, now and now.name or 'as it comes'), entries, 1, nil)
end

-- !squad food <slot> [auto]. Returns true when it handled the command.
M.command = function(player, squad, arg1, arg2, deps)
    -- (2026-12-10) !squad food forget <food>: a food you gave, by name or item id (the rest of the words)
    if string.lower(tostring(arg1 or '')) == 'forget' then
        if arg2 == nil or arg2 == '' then
            local names = {}
            for _, meal in ipairs(M.extras(player)) do
                names[#names + 1] = meal.name
            end

            deps.say(player, #names > 0 and ('!squad food forget <food>. Foods you gave: ' .. table.concat(names, ', ')) or 'You have given your squad no food of its own.')
            return true
        end

        local _, words = M.forget(player, squad, arg2, deps)
        deps.say(player, words)
        return true
    end

    local slot = tonumber(arg1)
    if slot == nil then
        return false
    end

    local mate
    for _, m in ipairs(squad or {}) do
        if m.slot == slot then
            mate = m
        end
    end

    if mate == nil then
        deps.say(player, string.format('You have no squad mate in slot %d.', slot))
        return true
    end

    local word = string.lower(tostring(arg2 or ''))
    if word == 'auto' or word == 'off' or word == 'none' then
        M.set(player, mate, 0, deps)
        if bagMode(player) then
            M.setMode(player, mate, M.MODE_ELSE, deps)
            deps.say(player, string.format('%s eats whatever food is in its bag.', mate.name))
        else
            deps.say(player, string.format('%s picks its own food again.', mate.name))
        end

        return true
    end

    -- (2026-12-04, D11) level 3: !squad food <slot> only | else | nothing
    if word == 'only' or word == 'else' or word == 'nothing' then
        if not bagMode(player) then
            deps.say(player, 'Only, else and nothing are not used in this world: !squad food <slot> chooses a food.')
            return true
        end

        local mode = (word == 'only' and M.MODE_ONLY) or (word == 'nothing' and M.MODE_NOTHING) or M.MODE_ELSE
        M.setMode(player, mate, mode, deps)
        local pick = player:getCharVar(M.pickVar(mate.id))
        local meal = pick ~= 0 and bags.mealOf(deps.food, M, pick) or nil
        deps.say(player, M.modeText(mate.name, mode, meal and meal.name or nil))
        return true
    end

    M.open(player, mate, deps)
    return true
end

-----------------------------------
-- (2026-12-04, squad bags step 6; D12) the Food tab of the Squads menu's profile window (servermenu 1.55, cap food1):
-- !squad food ui <slot> [change] answers on squadfood: lines, which the menu keeps out of the chat log. The menu asks
-- only while the tab is shown, and the answer is short: item ids only (the menu reads names, icons and stats from the
-- game), several foods per line.
--   squadfood:slot|<slot>
--   squadfood:hdr|<l3>|<pick>|<mode>|<gil>|<min level>|<level>|<auto>|<eating>|<left>|<last>|<lasts>|<on>
--       l3 = 1 at level 3 (squad bags); pick = the food it was told to eat (0 = as it comes / whatever is in its bag);
--       mode = M.MODE_* (level 3); auto = what it eats as it comes (levels 1-2; 0 = nothing for its job at its level);
--       eating = the food on it now (0 = none), left = its seconds left (-1 = the mate is not out); last = the food it
--       ate last, lasts = how long one of that food lasts (seconds); on = squad food is switched on
--   squadfood:k|<kind>|<id>.<price>.<1 = unlocked>,...   levels 1-2: the foods of one kind (kind 'given' = foods you gave)
--   squadfood:b|<id>.<count>,...                         level 3: the foods in its bag (b|- = it has none; no b line:
--                                                        the bag cannot be read)
--   squadfood:note|<ok or bad>|<words>                    the answer to a change
--   squadfood:end
-- A change: pick <id> | auto | unlock <id> (levels 1-2: pays the gil) | mode <0-2> (level 3) | (2026-12-10) forget <id>
-- (a food you gave; cap3 foodforget).
-- deps = { food, say, trusts, chooseFood }
-----------------------------------
M.LINE_MAX = 140 -- the game cuts a chat line after 150 bytes

-- several parts on lines of at most M.LINE_MAX bytes, each line starting with head
local function packed(out, head, parts)
    local line, n = head, 0
    for _, part in ipairs(parts) do
        if n > 0 and #line + 1 + #part > M.LINE_MAX then
            out[#out + 1] = line
            line, n = head, 0
        end

        line = line .. (n > 0 and ',' or '') .. part
        n = n + 1
    end

    if n > 0 then
        out[#out + 1] = line
    end
end

M.packed = packed

local function mealFor(player, food, itemId)
    if itemId == nil or itemId == 0 then
        return nil
    end

    return M.byId(food, itemId, player) or (bags and bags.mealOf(food, M, itemId)) or nil
end

-- one change from the Food tab: ok (true / false) and the words for the tab
M.uiChange = function(player, mate, word, value, deps, l3)
    local food = deps.food
    local id = tonumber(value)
    if word == 'auto' then
        M.set(player, mate, 0, deps)
        if l3 then
            if player:getCharVar(M.modeVar(mate.id)) ~= M.MODE_ELSE then
                M.setMode(player, mate, M.MODE_ELSE, deps)
            end

            return true, string.format('%s eats whatever food is in its bag.', mate.name)
        end

        return true, string.format('%s picks its own food again.', mate.name)
    end

    if word == 'mode' then
        if not l3 then
            return false, 'That choice is not used in this world.'
        end

        if id == nil or id < M.MODE_ELSE or id > M.MODE_NOTHING then
            return false, 'Unknown choice.'
        end

        M.setMode(player, mate, id, deps)
        local meal = mealFor(player, food, player:getCharVar(M.pickVar(mate.id)))
        return true, M.modeText(mate.name, id, meal and meal.name or nil)
    end

    if word == 'pick' then
        if l3 then
            local meal = id and bags.mealOf(food, M, id) or nil
            if meal == nil then
                return false, 'That is not a food.'
            end

            local have = bags.stock(player, mate.id)
            if have == nil then
                return false, string.format('%s\'s bag cannot be read right now.', mate.name)
            end

            if (have[id] or 0) <= 0 then
                return false, string.format('%s has no %s in its bag: trade it some, or use its Bag.', mate.name, meal.name)
            end

            M.set(player, mate, id, deps)
            local mode = player:getCharVar(M.modeVar(mate.id))
            if mode == M.MODE_NOTHING then
                mode = M.MODE_ELSE
                M.setMode(player, mate, mode, deps)
            end

            return true, M.modeText(mate.name, mode, meal.name) .. ' (From the next fight.)'
        end

        local meal = id and M.byId(food, id, player) or nil
        if meal == nil then
            return false, 'That food is not on the list.'
        end

        if not M.unlocked(player, meal) then
            return false, string.format('%s is not unlocked yet.', meal.name)
        end

        M.set(player, mate, id, deps)
        return true, string.format('%s eats %s from now on (when the next fight starts).', mate.name, meal.name)
    end

    if word == 'unlock' then
        if l3 then
            return false, string.format('Foods are not unlocked in this world: put the food in %s\'s bag.', mate.name)
        end

        local meal = id and M.byId(food, id, player) or nil
        if meal == nil or meal.kind == 'given' then
            return false, 'That food cannot be unlocked.'
        end

        if not M.unlocked(player, meal) then
            local cost = M.price(meal)
            if player:getGil() < cost then
                return false, string.format('%s costs %s gil to unlock and you have %s.', meal.name, commas(cost), commas(player:getGil()))
            end

            player:delGil(cost)
            player:setCharVar(M.unlockVar(meal.id), 1)
            M.set(player, mate, meal.id, deps)
            return true, string.format('%s is unlocked for your squad (%s gil) and %s eats it from now on.', meal.name, commas(cost), mate.name)
        end

        M.set(player, mate, meal.id, deps)
        return true, string.format('%s eats %s from now on (when the next fight starts).', mate.name, meal.name)
    end

    return false, 'Unknown food change.'
end

-- the lines of the Food tab for one mate (and the answer to a change)
M.uiLines = function(player, squad, slotArg, word, value, deps)
    local out = {}
    local slot = tonumber(slotArg) or 0
    out[#out + 1] = 'squadfood:slot|' .. slot
    local mate = nil
    for _, m in ipairs(squad or {}) do
        if m.slot == slot then
            mate = m
        end
    end

    if mate == nil then
        out[#out + 1] = string.format('squadfood:note|bad|You have no squad mate in slot %d.', slot)
        out[#out + 1] = 'squadfood:end'
        return out
    end

    local food = deps.food
    local l3 = bagMode(player)
    local ok, words = nil, nil
    word = string.lower(tostring(word or ''))
    if word ~= '' then
        if word == 'forget' then -- (2026-12-10) the Forget button of a food you gave (any mate's tab)
            ok, words = M.forget(player, squad, value, deps)
        elseif food.enabled then
            ok, words = M.uiChange(player, mate, word, value, deps, l3)
        else
            ok, words = false, 'Squad food is switched off.'
        end
    end

    local level = (mate.jobs and mate.jobs[mate.mjob] and mate.jobs[mate.mjob].level) or 1
    local auto = deps.chooseFood and deps.chooseFood(mate.mjob, level) or nil
    local eating, left = 0, -1
    for _, trust in ipairs(deps.trusts or {}) do
        if trust:getLocalVar('SQUAD_ID') == mate.id then
            eating = trust:getLocalVar('SQUAD_FOOD_ID')
            left = eating ~= 0 and math.max(0, trust:getLocalVar('SQUAD_FOOD_UNTIL') - GetSystemTime()) or 0
            if eating ~= 0 and left == 0 then
                eating = 0
            end
        end
    end

    local last = player:getCharVar(M.lastVar(mate.id))
    local lastMeal = mealFor(player, food, last)
    out[#out + 1] = string.format('squadfood:hdr|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d', l3 and 1 or 0,
        player:getCharVar(M.pickVar(mate.id)), player:getCharVar(M.modeVar(mate.id)), player:getGil(), food.minLevel or 10,
        level, auto and auto.id or 0, eating, left, last, lastMeal and lastMeal.duration or 0, food.enabled and 1 or 0)

    if food.enabled then
        if l3 then
            local list = M.bagFoods(player, mate, food)
            if list ~= nil then
                local parts = {}
                for _, one in ipairs(list) do
                    parts[#parts + 1] = string.format('%d.%d', one.meal.id, one.count)
                end

                if #parts == 0 then
                    out[#out + 1] = 'squadfood:b|-'
                else
                    packed(out, 'squadfood:b|', parts)
                end
            end
        else
            local own = food.roleByJob and food.roleByJob[mate.mjob]
            local kinds = { own }
            for _, kind in ipairs(food.kinds or {}) do
                if kind ~= own then
                    kinds[#kinds + 1] = kind
                end
            end

            for _, kind in ipairs(kinds) do
                local parts = {}
                for _, meal in ipairs(M.ofKind(food, kind)) do
                    local mine = M.unlocked(player, meal)
                    parts[#parts + 1] = string.format('%d.%d.%d', meal.id, mine and 0 or M.price(meal), mine and 1 or 0)
                end

                packed(out, 'squadfood:k|' .. kind .. '|', parts)
            end

            local given = {}
            for _, meal in ipairs(M.extras(player)) do
                given[#given + 1] = string.format('%d.0.1', meal.id)
            end

            packed(out, 'squadfood:k|given|', given)
        end
    end

    if words ~= nil then
        out[#out + 1] = string.format('squadfood:note|%s|%s', ok and 'ok' or 'bad', (tostring(words):gsub('|', '/')))
    end

    out[#out + 1] = 'squadfood:end'
    return out
end

-- !squad food ui <slot> [change]: the lines, each sent as its own chat line
M.ui = function(player, squad, slotArg, word, value, deps)
    for _, line in ipairs(M.uiLines(player, squad, slotArg, word, value, deps)) do
        deps.say(player, line)
    end
end

return M
