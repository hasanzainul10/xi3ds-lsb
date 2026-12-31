-----------------------------------
-- The bot queues run on the map thread. Simulate elapsed time without
-- sleeping or changing any live bot, item or global clock.
-----------------------------------
local upkeep = require('modules/custom/lua/bots_bag_upkeep')

local function fixture(count, cost)
    local state =
    {
        now = 1000, elapsed = 0, roster = {}, players = {}, calls = {}, logs = {},
        modes = { keep = 'on', inventory = 'on' },
    }
    local live = { dressQueue = {} }
    local inv = { learnQueue = {} }
    local api = { os = {}, xi = { bots = {} } }

    for id = 1, count do
        state.roster[id] = { online = true }
        local bot = { id = id, dead = false, engaged = false }
        function bot:isDead()
            return self.dead
        end

        function bot:isEngaged()
            return self.engaged
        end

        state.players[id] = bot
        live.dressQueue[id] = state.now
        inv.learnQueue[id] = state.now
    end

    function api.GetSystemTime()
        return state.now
    end

    function api.BotElapsedSeconds()
        return state.elapsed
    end

    function api.BotList()
        state.elapsed = state.elapsed + (state.snapshotCost or 0)
        return state.roster
    end

    function api.BotIsOnline(id)
        return state.roster[id].online and not state.roster[id].zoning
    end

    function api.GetPlayerByID(id)
        return state.players[id]
    end

    function api.BotWorkingOn(id)
        state.subject = id
    end

    function live.mode(feature)
        return state.modes[feature]
    end

    function live.log(channel, message)
        table.insert(state.logs, message)
    end

    local function record(kind, bot)
        table.insert(state.calls, { kind = kind, id = bot.id, subject = state.subject })
        state.elapsed = state.elapsed + cost
    end

    function live.dress(bot)
        record('dress', bot)
    end

    function inv.learnNow(bot)
        record('learn', bot)
    end

    function api.xi.bots.learnDice(bot)
        state.dice = (state.dice or 0) + 1
    end

    state.tick = upkeep.new(live, inv, function(id, bot)
        record('field', bot)
    end, api)

    return state, live, inv, api
end

describe('Periodic bot inventory', function()
    it('installs a single scheduler with the bot modules enabled', function()
        local live = xi.botsLive
        assert(live and live.inventoryInstalled and live.keepInstalled)
        local parts = live.extended[xi.bots].onTick.parts
        local count = 0
        for _, part in ipairs(parts) do
            if part.name == 'inventory' then
                count = count + 1
            end

            assert(part.name ~= 'keep', 'a second worker still drains all gear')
        end

        assert(count == 1)
    end)

    it('has one deadline for gear, learning and field work and rotates after a slow operation', function()
        local s = fixture(3, 0.2)
        for n = 1, 9 do
            s.tick()
            assert(#s.calls == n, 'started another operation after an overrun')
        end

        local seen = {}
        for n, call in ipairs(s.calls) do
            assert(call.subject == call.id)
            local key = string.format('%s:%d', call.kind, call.id)
            assert(not seen[key], key)
            seen[key] = true
            if n > 1 then
                assert(s.calls[n - 1].kind ~= call.kind)
            end
        end

        assert(#s.logs == 1 and s.dice == 3)
    end)

    it('accounts for roster construction and resumes without rebuilding the list', function()
        local s = fixture(2, 0)
        s.snapshotCost = 1
        s.tick()
        assert(#s.calls == 0)
        s.tick()
        assert(#s.calls == 6 and s.elapsed == 1)
    end)

    it('services a full synchronized roster before the ten minute expiry at 10ms per job', function()
        local s, live, inv = fixture(1500, 0.010)
        local seen = { dress = {}, learn = {}, field = {} }
        for second = 1, 599 do
            local previous = #s.calls
            s.tick()
            assert(#s.calls - previous <= 8, 'too much work in one tick')
            s.now = s.now + 1
            if #s.calls >= 4500 then
                break
            end
        end

        for _, call in ipairs(s.calls) do
            local group = seen[call.kind]
            group[call.id] = (group[call.id] or 0) + 1
        end

        for id = 1, 1500 do
            assert(seen.dress[id] == 1 and seen.learn[id] == 1 and seen.field[id] == 1, id)
        end

        assert(s.dice == 1500 and not next(live.dressQueue) and not next(inv.learnQueue))
    end)

    it('spreads cheap work with a stationary clock and finishes every queued ID', function()
        local s, live, inv = fixture(120, 0)
        for second = 1, 8 do
            local previous = #s.calls
            s.tick()
            assert(#s.calls - previous <= 24 + 16 + 16)
            s.now = s.now + 1
        end

        assert(not next(live.dressQueue) and not next(inv.learnQueue))
        assert(s.dice == 120)
        local seen = {}
        for _, call in ipairs(s.calls) do
            if call.kind ~= 'field' then
                local key = string.format('%s:%d', call.kind, call.id)
                assert(not seen[key], key)
                seen[key] = true
            end
        end
    end)

    it('rechecks zone, life and combat at execution and retries after recovery', function()
        local s, live, inv = fixture(4, 0)
        s.roster[1].zoning = true
        s.players[2].dead = true
        s.players[3].engaged = true
        s.roster[4].online = false
        s.tick()
        s.tick()
        for _, call in ipairs(s.calls) do
            -- The field callback can track level changes before checking combat.
            assert(call.id == 3 and call.kind == 'field')
        end

        s.roster[1].zoning = false
        s.players[2].dead = false
        s.players[3].engaged = false
        s.roster[4].online = true
        s.now = s.now + 5
        s.tick()
        s.tick()
        assert(not next(live.dressQueue) and not next(inv.learnQueue) and s.dice == 4)
    end)

    it('preserves a new request issued during a callback and isolates errors', function()
        local s, live, inv = fixture(2, 0)
        local original = live.dress
        function live.dress(bot)
            if bot.id == 1 then
                live.dressQueue[1] = s.now
                error('test failure')
            end

            original(bot)
        end

        s.tick()
        assert(live.dressQueue[1] == s.now and not live.dressQueue[2])
        assert(#s.logs == 1 and not next(inv.learnQueue) and s.dice == 2)
        live.dress = original
        s.now = s.now + 5
        s.tick()
        assert(not next(live.dressQueue))
    end)

    it('drops stale work and respects independent keep and inventory switches', function()
        local s, live, inv = fixture(2, 0)
        live.dressQueue[1] = s.now - 601
        s.modes.inventory = 'off'
        s.tick()
        assert(#s.calls == 1 and s.calls[1].kind == 'dress' and s.calls[1].id == 2)
        s.now = s.now + 5
        s.modes.inventory = 'watch'
        s.modes.keep = 'off'
        live.dressQueue[1] = s.now
        inv.learnQueue[1] = s.now
        s.tick()
        assert(not next(live.dressQueue) and not next(inv.learnQueue))
        assert(#s.calls == 3 and not s.dice)
    end)

    it('still changes gear when the inventory module is absent', function()
        local s, live, _, api = fixture(1, 0)
        local tick = upkeep.new(live, nil, nil, api)
        tick()
        assert(#s.calls == 1 and s.calls[1].kind == 'dress')
    end)
end)
