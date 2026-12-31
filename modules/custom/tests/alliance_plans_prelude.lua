-- Stand-ins for the test_alliance_plans_*.lua files: a small xi.alliance (the interface alliance.lua gives), players and
-- members, and files kept in memory. The real alliance_plans.lua is loaded on top; no server, nothing written to disk.
--   local T = dofile(root .. '/modules/custom/tests/alliance_plans_prelude.lua')(root)
return function(root)
    local T = { passed = 0, failed = 0 }

    T.check = function(ok, label)
        if ok then
            T.passed = T.passed + 1
        else
            T.failed = T.failed + 1
            io.write('FAIL: ', label, '\n')
        end
    end

    T.done = function()
        -- (2026-12-16, review) a step the plans run protected (the log in, a listener, a timer) that failed is an error here: it
        -- was written to the server log only (plans.oops), and a swallowed error must not let a test pass
        local errors = T.plans ~= nil and T.plans.errors or 0
        if errors > 0 then
            T.failed = T.failed + 1
            io.write(string.format('FAIL: %d protected steps of the plans failed (see the [alliance] plans: ... failed lines)\n', errors))
        end

        io.write(string.format('\n%d passed, %d failed\n', T.passed, T.failed))
        if T.failed > 0 then
            os.exit(1)
        end
    end

    -- files in memory, with the functions of squad_rulesets_store.lua's St.fs
    T.disk = {}
    T.fs =
    {
        exists = function(path)
            return T.disk[path] ~= nil
        end,
        read = function(path)
            return T.disk[path]
        end,
        write = function(path, text)
            if T.failWrite and path:find(T.failWrite, 1, true) then
                return false, 'the disk is full'
            end

            T.disk[path] = text
            return true
        end,
        rename = function(from, to)
            T.disk[to], T.disk[from] = T.disk[from], nil
            return true
        end,
        remove = function(path)
            T.disk[path] = nil
            return true
        end,
        replace = function(from, to)
            T.disk[to], T.disk[from] = T.disk[from], nil
            return true
        end,
    }

    -- the engine's globals
    T.now = 1765600000
    GetSystemTime = function()
        return T.now
    end

    -- a module keeps the overrides it asks for: T.overrides['xi.player.onGameIn'](player, firstLogin, zoning)
    T.overrides = {}
    Module =
    {
        new = function()
            return
            {
                addOverride = function(_, name, fn)
                    T.overrides[name] = fn
                end,
            }
        end,
    }

    -- what an override calls for the function it stands in front of
    super = function()
        return 'super'
    end

    package.preload['modules/module_utils'] = function() return true end
    -- (2026-12-14) squad.alliancesOn: alliances switched on (squad.lua's switch)
    xi = { job = {}, objType = { PC = 1, MOB = 4 }, immunity = { STUN = 8 }, effect = { WEAKNESS = 1 },
        squad = { alliancesOn = function() return true end,
            -- (2026-12-16) plans for this player (squad.lua: the switch on and New squadmates); T.plansOn = false: a Classic player
            plansOn = function() return T.plansOn ~= false end, plansClassic = function() return 'Plans need New squadmates.' end, howNew = function() return 'how' end } }
    local jobs = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP', 'DNC', 'SCH', 'GEO', 'RUN' }
    for id, name in ipairs(jobs) do
        xi.job[name] = id
    end

    BotIsBot = function(id)
        return id >= 21000000
    end

    T.squad = {}
    GetSquad = function()
        return T.squad
    end

    -- a character: T.entity({ id, name, job = 'WHM', sub = 'BLM', zone, hpp, mpp, tp, speed, immune })
    T.entity = function(e)
        e.lines = {}
        e.vars = e.vars or {}
        function e:getCharVar(var) return self.vars[var] or 0 end
        function e:setCharVar(var, v) self.vars[var] = v ~= 0 and v or nil end
        function e:getID() return self.id end
        function e:hasStatusEffect(effect) return self.effects ~= nil and self.effects[effect] == true end
        function e:getName() return self.name end
        function e:getMainJob() return xi.job[self.job] or 0 end
        function e:getSubJob() return xi.job[self.sub] or 0 end
        function e:getMainLvl() return self.level or 75 end
        function e:getZoneID() return self.zone or 7 end
        function e:getHPP() return self.hpp or 100 end
        function e:getMPP() return self.mpp or 100 end
        function e:getMaxMP() return self.maxMp or 500 end
        function e:getTP() return self.tp or 0 end
        function e:getSpeed() return self.speed or 50 end
        function e:getBaseSpeed() return 50 end
        function e:getObjType() return self.mob and xi.objType.MOB or xi.objType.PC end
        function e:hasImmunity(which) return self.immune == which end
        function e:getCursorTarget() return self.target end
        function e:getParty() return self.party or { self } end
        function e:getAlliance() return self.alliance or self:getParty() end
        function e:getPartyWithTrusts() return self:getParty() end
        function e:printToPlayer(text) self.lines[#self.lines + 1] = text end
        function e:timer(ms, fn) T.timers[#T.timers + 1] = { at = T.now + ms / 1000, who = self, fn = fn } end
        return e
    end

    -- the game's timers: T.runTimers() runs those whose time has come (T.now is the clock), T.timers = {} drops them
    -- as a character that leaves an area does
    T.timers = {}
    T.runTimers = function()
        local waiting, due = {}, {}
        for _, timer in ipairs(T.timers) do
            local list = timer.at <= T.now and due or waiting
            list[#list + 1] = timer
        end

        T.timers = waiting
        for _, timer in ipairs(due) do
            timer.fn(timer.who)
        end

        return #due
    end

    -- xi.alliance as INTERFACE.md section 3 describes it, as far as plans use it
    local A = { records = {}, listeners = {}, used = 0 }
    T.A = A
    xi.alliance = A
    A.ensure = function(controller)
        A.records[controller:getID()] = A.records[controller:getID()] or { id = controller:getID(), dirty = false, out = {}, calls = {},
            tactics = { default = {}, party = {}, member = {} } }
        return A.records[controller:getID()]
    end

    A.record = function(controller)
        return A.records[controller:getID()]
    end

    -- (as alliance.lua's does for a name nobody out has: a character's name starts with a capital)
    A.shownName = function(controller, name)
        name = tostring(name or '')
        return string.format('%s%s', string.upper(string.sub(name, 1, 1)), string.sub(name, 2))
    end

    -- (the real one, cut from alliance.lua: a number a player typed is finite and in range)
    local source = T.readAll and T.readAll(root .. '/modules/custom/lua/alliance.lua') or nil
    if source == nil then
        local f = assert(io.open(root .. '/modules/custom/lua/alliance.lua', 'rb'))
        source = f:read('*a'):gsub('\r\n', '\n')
        f:close()
    end

    local body = assert(source:match('\nfunction A%.number%(text, min, max%)\n(.-)\nend\n'), 'alliance.lua: A.number was not found')
    A.number = assert(loadstring(string.format('return function(text, min, max)\n%s\nend', body)))()

    A.plan = function(controller)
        local c = A.ensure(controller)
        c.plan = c.plan or { lineup = { {}, {}, {} }, roles = {}, zones = {} }   -- (fewer tables than a plan has: plans.working adds them)
        return c.plan
    end

    -- (as alliance.lua does: the table is kept, and the changed flag is cleared)
    A.usePlan = function(controller, plan)
        A.ensure(controller).plan = plan
        A.ensure(controller).dirty = false
        A.used = A.used + 1
        A.fire('plan', controller)
    end

    A.touch = function(controller)
        A.ensure(controller).dirty = true
        A.fire('plan', controller)
    end

    A.listen = function(event, fn, key)
        A.listeners[event] = A.listeners[event] or {}
        A.listeners[event][assert(key, 'a listener needs a key')] = fn
    end

    A.fire = function(event, controller)
        for _, fn in pairs(A.listeners[event] or {}) do
            fn(controller)
        end
    end

    -- (the readers make no record, as alliance.lua's do: A.all, A.formed, A.tacticsList and A.killTarget read A.records)
    A.all = function(controller)
        local c = A.record(controller)
        return c ~= nil and c.out or {}
    end

    A.partyOf = function(member)
        return member.pt or 1
    end

    A.formed = function(controller)
        local c = A.record(controller)
        return c ~= nil and c.formed == true
    end

    A.controls = function(controller, member)
        return member.owner == controller:getID()
    end

    A.partyName = function(_, n)
        return string.format('pt%d', n)
    end

    A.partyWord = function(_, word)
        return tonumber(tostring(word):match('^pt([123])$'))
    end

    A.nameProblem = function(_, name)
        if name == 'burn' then
            return 'burn is a spell'
        end

        return nil
    end

    -- (reads, as alliance.lua's does: no record is made)
    A.role = function(controller, role)
        local out = {}
        local c = A.record(controller)
        for _, name in ipairs(c and c.plan and c.plan.roles and c.plan.roles[role] or {}) do
            for _, member in ipairs(A.all(controller)) do
                if member:getName():lower() == name then
                    out[#out + 1] = member
                end
            end
        end

        return out
    end

    -- (alliance.lua A.endPlaces: positions end at a log in; the plans' log in calls it after the plan in use is back)
    A.ended = {}
    A.endPlaces = function(controller)
        A.ended[#A.ended + 1] = controller:getID()
    end

    A.tacticsOf = function(member)
        return member.tactics or {}
    end

    A.playerTactics = A.tacticsOf
    A.builtinTactics = function()
        return {}
    end

    -- (2026-12-16) a sleeper is a member whose rules hold a sleep row (alliance.lua A.ableTo): here member.sleepRow
    A.ableTo = function(member, role)
        return role == 'sleepers' and member.sleepRow == true
    end

    A.describe = { to = function(mark) return 'at ' .. mark end }
    A.tacticsList = function(controller)
        local c = A.record(controller)
        return c ~= nil and c.tacticsOn or {}
    end

    A.killTarget = function(controller)
        local c = A.record(controller)
        return c ~= nil and c.killTarget or nil
    end

    -- the real file
    local chunk = assert(loadfile(root .. '/modules/custom/lua/alliance_plans.lua'))
    chunk()
    T.plans = assert(xi.alliance.plans, 'alliance_plans.lua did not set xi.alliance.plans')
    T.plans.files = function()
        return T.fs
    end

    -- a controller with members out: T.world({ { name = 'Oriel', job = 'PLD', sub = 'WAR', pt = 1 }, ... })
    T.world = function(members)
        local player = T.entity({ id = 4, name = 'Leader', job = 'RDM', sub = 'WHM' })
        local c = A.ensure(player)
        c.out, c.plan, c.dirty, c.formed, c.calls = {}, nil, false, false, {}
        T.timers = {}
        for _, key in ipairs({ 'unwritten', 'written', 'looked', 'restored', 'pointed', 'unread' }) do
            T.plans[key][player:getID()] = nil
        end

        for i, one in ipairs(members or {}) do
            one.id = one.id or 21000000 + i
            one.owner = player:getID()
            c.out[#c.out + 1] = T.entity(one)
        end

        return player, c
    end

    T.said = function(player, pattern)
        for _, line in ipairs(player.lines) do
            if line:find(pattern) then
                return line
            end
        end

        return nil
    end

    return T
end
