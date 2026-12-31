-----------------------------------
-- The map calls the bots once a second. Share that time between the
-- roster, equipment changes and scrolls. Keep only IDs between ticks.
-----------------------------------
local upkeep = {}

local interval = 5
local budget = 0.075 -- elapsed seconds, checked between complete operations
local maxQueued = 16 -- per kind per tick, even with a coarse clock

local function visit(api, live, inv, fieldBot, kind, id, now)
    local queue
    if kind == 'dress' then
        queue = live.dressQueue
    elseif kind == 'learn' then
        queue = inv.learnQueue
    end

    if queue then
        local at = queue[id]
        if not at or now - at > 600 then
            queue[id] = nil
            return
        end
    end

    -- BotList can still say online while a bot changes zones.
    if type(api.BotIsOnline) == 'function' and not api.BotIsOnline(id) then
        return
    end

    local bot = api.GetPlayerByID(id)
    if not bot or bot:isDead() then
        return
    end

    if kind == 'field' then
        fieldBot(id, bot)
    elseif not bot:isEngaged() then
        -- Consume before calling out. A new request during this call survives.
        if kind == 'dress' then
            queue[id] = nil
            if type(live.timed) == 'function' then
                live.timed('dress', live.dress, bot)
            else
                live.dress(bot)
            end
        elseif type(inv.learnNow) == 'function' then
            queue[id] = nil
            inv.DRY = false
            pcall(inv.learnNow, bot)
            if type(api.xi.bots.learnDice) == 'function' then
                api.xi.bots.learnDice(bot)
            end
        end
    end
end

function upkeep.new(live, inv, fieldBot, api)
    api = api or _G
    local clock = api.BotElapsedSeconds or api.os.clock
    local groups =
    {
        { kind = 'dress', ids = {}, first = 1, due = 0 },
        { kind = 'learn', ids = {}, first = 1, due = 0 },
        { kind = 'field', ids = {}, first = 1, due = 0 },
    }
    local cursor = 1
    local nextLog = 0

    return function()
        local deadline = clock() + budget
        local now = api.GetSystemTime()
        local inventory = inv and live.mode('inventory') ~= 'off' and type(api.BotList) == 'function'
        for _, group in ipairs(groups) do
            local field = group.kind == 'field'
            local queue
            local enabled = inventory
            if group.kind == 'dress' then
                queue = live.dressQueue
                enabled = live.mode('keep') == 'on'
            elseif group.kind == 'learn' then
                queue = inv and inv.learnQueue
                enabled = inventory and live.mode('inventory') == 'on'
            end

            if not enabled then
                if queue and (group.kind == 'dress' or inventory) then
                    for id in pairs(queue) do
                        queue[id] = nil
                    end
                end

                group.ids, group.first, group.due = {}, 1, 0
            elseif
                not group.ids[group.first] and
                now >= group.due and
                (field or (queue and next(queue)))
            then
                local ids = {}
                for id, row in pairs(field and (api.BotList() or {}) or queue) do
                    if not field or row.online then
                        ids[#ids + 1] = id
                    end
                end

                group.ids, group.first, group.due = ids, 1, now + interval
            end

            -- Spread even a fast pass over the five scheduled ticks. Let
            -- small parties finish promptly and limit bursts after a sync.
            group.left = math.max(2, math.ceil(#group.ids / interval))
            if not field then
                group.left = math.min(group.left, maxQueued)
            end
        end

        local idle = 0
        local before = clock()
        while idle < #groups and before < deadline do
            local group = groups[cursor]
            cursor = cursor % #groups + 1
            local id = group.ids[group.first]
            if id and group.left > 0 then
                idle = 0
                group.first = group.first + 1
                group.left = group.left - 1
                if api.BotWorkingOn then
                    api.BotWorkingOn(id)
                end

                local ok, err = pcall(visit, api, live, inv, fieldBot, group.kind, id, now)
                local after = clock()
                if (not ok or after - before >= 0.15) and now >= nextLog then
                    nextLog = now + 30
                    live.log('upkeep', string.format('%s char=%d elapsed=%.1fms %s', group.kind, id,
                        (after - before) * 1000, ok and 'slow' or tostring(err)))
                end

                before = after
            else
                idle = idle + 1
            end
        end
    end
end

function upkeep.install(live, inv, fieldBot)
    local tick = upkeep.new(live, inv, fieldBot)
    live.extend(xi.bots, 'onTick', 'inventory', function(onTick, ...)
        if BotInventoryProgress then
            BotInventoryProgress(true)
        end

        local ok, err = pcall(tick)
        if BotWorkingOn then
            BotWorkingOn(0)
        end

        if BotInventoryProgress then
            BotInventoryProgress(false)
        end

        if not ok then
            error(err, 0) -- live.extend logs the fault and continues the chain
        end

        if inv and next(inv.learning or {}) and type(inv.checkLearning) == 'function' then
            pcall(inv.checkLearning)
        end

        return onTick(...)
    end)
end

return upkeep
