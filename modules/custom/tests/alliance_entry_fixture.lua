-- Shared stand-ins for test_alliance_entry_*.lua (not a test itself): the engine's globals, characters with a bag, key
-- items and gil, an alliance as alliance.lua describes it (INTERFACE.md section 3), and custom/lua/alliance_entry.lua
-- loaded as the map server loads it (its overrides wired over their base functions).
--   local F = dofile(root .. '/modules/custom/tests/alliance_entry_fixture.lua')(root)
return function(root)
    local F = { root = root, passed = 0, failed = 0, now = 1000000, serverVars = {}, chars = {}, used = {}, stopped = {}, printed = {} }

    function F.check(ok, label)
        if ok then
            F.passed = F.passed + 1
        else
            F.failed = F.failed + 1
            io.write('FAIL: ', label, '\n')
        end
    end

    function F.finish(name)
        io.write(string.format('%s: %d passed, %d failed\n', name, F.passed, F.failed))
        os.exit(F.failed == 0 and 0 or 1)
    end

    function F.readAll(path)
        local f = assert(io.open(path, 'rb'))
        local text = f:read('*a')
        f:close()

        return (text:gsub('\r\n', '\n'))
    end

    -- the text from the first match of `from` to the end of the first match of `to` after it
    function F.cut(text, from, to, name)
        local a = assert(text:find(from), name .. ': start not found')
        local _, b = text:find(to, a)
        assert(b, name .. ': end not found')

        return text:sub(a, b)
    end

    -- an enum that gives every name asked for its own number
    local function enum(first)
        local n = first or 0
        return setmetatable({}, { __index = function(t, k)
            n = n + 1
            rawset(t, k, n)
            return n
        end })
    end

    -----------------------------------
    -- the engine
    -----------------------------------
    function GetSystemTime() return F.now end
    function GetServerVariable(name) return F.serverVars[name] or 0 end
    function SetServerVariable(name, value) F.serverVars[name] = value end
    function GetPlayerByID(id) return F.chars[id] end
    function BotIsBot(id) return F.chars[id] ~= nil and F.chars[id].bot == true end
    function BotStop(id) F.stopped[#F.stopped + 1] = id end
    function BotAttackOff(id) F.chars[id].engaged = false end
    function BotUseItem(id, bag, slot)
        F.used[#F.used + 1] = { id = id, bag = bag, slot = slot }
        return true, ''
    end

    print = function(text) F.printed[#F.printed + 1] = text end
    utils =
    {
        contains = function(value, list)
            for _, listed in ipairs(list) do
                if listed == value then
                    return true
                end
            end

            return false
        end,
    }

    xi =
    {
        zone = enum(1000), item = enum(4000), keyItem = enum(), effect = enum(), title = enum(), recast = enum(),
        msg = { channel = enum(), basic = enum() },
        inv = { INVENTORY = 0, MOGSAFE = 1 },
        objType = { PC = 1, MOB = 4, TRUST = 8 },
        settings = { main = { COSMO_CLEANSE_BASE_COST = 30000, COSMO_CLEANSE_WAIT_HOURS = 71 } },
        battlefield = { contents = {}, status = { OPEN = 0, LOCKED = 1 } },
        dynamis = { debugPrint = function() end, isValidDynamisZone = function() return false end },
    }
    -- (zone_config.lua writes the areas players are sent into as numbers)
    xi.zone.DYNAMIS_BASTOK, xi.zone.BASTOK_MINES, xi.zone.PORT_JEUNO = 186, 234, 246
    zones = setmetatable({}, { __index = function(t, k)
        local zone = { text = setmetatable({}, { __index = function() return 1000 end }) }
        rawset(t, k, zone)
        return zone
    end })

    -----------------------------------
    -- characters
    -----------------------------------
    local accounts = {}
    local nextId = 0

    -- opts: name, bot, zone, level, slots (bag size), gil, pos = { x, y, z }, party, job, spells = { [id] = true }
    function F.char(opts)
        nextId = nextId + 1
        local c = { id = (opts.bot and 16000000 or 100) + nextId, name = opts.name, bot = opts.bot == true, zone = opts.zone,
            level = opts.level or 75, slots = opts.slots or 30, gil = opts.gil or 0, alive = true, vars = {}, keys = {}, effects = {},
            items = {}, lines = {}, moved = {}, pos = opts.pos or { x = 0, y = 0, z = 0 }, party = opts.party or 1,
            job = opts.job or 1, spells = opts.spells or {}, mp = 500 }
        accounts[c.id] = {}
        F.chars[c.id] = c

        function c:getID() return self.id end
        function c:getName() return self.name end
        function c:getObjType() return xi.objType.PC end
        function c:getZoneID() return self.zone end
        function c:getMainLvl() return self.level end
        function c:getMainJob() return self.job end
        function c:getMP() return self.mp end
        function c:hasSpell(id) return self.spells[id] == true end
        function c:hasRecast() return false end
        function c:isAlive() return self.alive end
        function c:isDead() return not self.alive end
        function c:isEngaged() return self.engaged == true end
        function c:isInEvent() return self.inEvent == true end
        function c:getVisibleGMLevel() return 0 end
        function c:getCurrentRegion() return 0 end
        function c:getCharVar(name) return self.vars[name] or 0 end
        function c:setCharVar(name, value) self.vars[name] = value end
        function c:getLocalVar(name) return self.vars['local:' .. name] or 0 end
        function c:setLocalVar(name, value) self.vars['local:' .. name] = value end
        function c:getAccountVar(name) return accounts[self.id][name] or 0 end
        function c:setAccountVar(name, value) accounts[self.id][name] = value end
        function c:hasKeyItem(id) return self.keys[id] == true end
        function c:addKeyItem(id) self.keys[id] = true end
        function c:delKeyItem(id) self.keys[id] = nil end
        function c:hasStatusEffect(id) return self.effects[id] == true end
        function c:getGil() return self.gil end
        function c:delGil(amount)
            if amount > self.gil then
                return false
            end

            self.gil = self.gil - amount
            return true
        end

        function c:printToPlayer(text) self.lines[#self.lines + 1] = text end
        function c:messageSpecial() end
        function c:getBattlefield() return self.battlefield end
        function c:getPos() return { x = self.pos.x, y = self.pos.y, z = self.pos.z, rot = 0 } end
        function c:checkDistance(other)
            return math.sqrt((self.pos.x - other.pos.x) ^ 2 + (self.pos.y - other.pos.y) ^ 2 + (self.pos.z - other.pos.z) ^ 2)
        end

        function c:setPos(x, y, z, rot, zone)
            self.pos = { x = x, y = y, z = z }
            self.zone = zone or self.zone
            self.moved[#self.moved + 1] = { x = x, y = y, z = z, zone = zone }
        end

        function c:getTrade() return self.trade end
        function c:getFreeSlotsCount()
            local held = 0
            for _ in pairs(self.items) do
                held = held + 1
            end

            return self.slots - held
        end

        -- the bag: [slot] = item
        function c:addItem(what)
            if self:getFreeSlotsCount() < 1 then
                return false
            end

            local slot = 1
            while self.items[slot] ~= nil do
                slot = slot + 1
            end

            local item = { id = type(what) == 'table' and what.id or what, exdata = type(what) == 'table' and what.exdata or nil, slot = slot }
            function item:getID() return self.id end
            function item:getExData() return self.exdata end
            function item:setExData(data) self.exdata = data end
            function item:getSlotID() return self.slot end
            function item:getLocationID() return xi.inv.INVENTORY end
            self.items[slot] = item

            return true
        end

        function c:findItems(id)
            local found = {}
            for slot = 1, self.slots do
                if self.items[slot] ~= nil and self.items[slot].id == id then
                    found[#found + 1] = self.items[slot]
                end
            end

            return found
        end

        function c:hasItem(id) return #self:findItems(id) > 0 end
        function c:delItemAt(id, _, _, slot)
            if self.items[slot] ~= nil and self.items[slot].id == id then
                self.items[slot] = nil
                return true
            end

            return false
        end

        function c:getParty()
            local out = {}
            for _, other in ipairs(self.group or { self }) do
                if other.party == self.party then
                    out[#out + 1] = other
                end
            end

            return out
        end

        function c:getAlliance() return self.group or { self } end
        function c:getPartyWithTrusts() return self.group or { self } end
        function c:timer(_, fn) fn(self) end
        function c:getCurrentAction() return 0 end

        return c
    end

    -----------------------------------
    -- the alliance (alliance.lua as INTERFACE.md section 3 describes it): one controller, members with a party number
    -----------------------------------
    -- controller: a character; members: characters with .party set; isFormed: an alliance (2+ parties) exists
    function F.alliance(controller, members, isFormed)
        local group = { controller }
        for _, member in ipairs(members) do
            group[#group + 1] = member
            member.controller = controller
        end

        for _, c in ipairs(group) do
            c.group = group
        end

        F.answers = {}
        F.calls = {}
        xi.alliance =
        {
            entry = F.entry,
            POSITION = { to = true, layout = true, away = true, side = true, spread = true, stack = true, bring = true },
            formed = function(c) return isFormed and c == controller end,
            all = function(c) return c == controller and members or {} end,
            controllerOf = function(member) return member.controller end,
            controls = function(c, member) return member.controller == c end,
            partyOf = function(member) return member.party end,
            call = function(member, key) return (F.calls[member.id] or {})[key] end,
            answer = function(c, who, line) F.answers[#F.answers + 1] = { who = who, line = line } end,
            members = function(c, who)
                local out = {}
                for _, member in ipairs(c == controller and members or {}) do
                    if member.party == who[1].party then
                        out[#out + 1] = member
                    end
                end

                return out
            end,
        }
    end

    -----------------------------------
    -- the files alliance_entry.lua wraps, and the module itself
    -----------------------------------
    F.watched = {}
    F.arenaTicks = {}
    xi.navguard =
    {
        watch = function(unit, opts)
            F.watched[#F.watched + 1] = { unit = unit, follow = opts and opts.follow }
            return false
        end,
        setPos = function(unit, x, y, z) unit:setPos(x, y, z) end,
    }
    -- (custom/v2/member.lua, the real one: the entry waivers per preset, a GM's own setting from the server variable
    -- '[V2]Perk_<name>' (F.waive); the world's preset from the launcher stood in: F.preset = 'normal' for "Normal rules")
    F.preset = 'comforts'
    xi.v2 = { arena = { BESIDE = 10, LOST = 45 } }
    dofile(root .. '/modules/custom/v2/member.lua')
    xi.v2.member.preset = function() return F.preset end
    F.member = xi.v2.member

    -- a GM's own setting for one waiver: true (waived), false (not waived), nil (the preset)
    function F.waive(name, waived)
        F.serverVars[string.format('%s%s', F.member.PERK_VAR, name)] = (waived == true and 1) or (waived == false and 2) or 0
        F.member.forget()
    end

    -- (custom/v2/pace.lua: a free place beside the leader; here the spot next to it)
    xi.v2.pace = { beside = function(bot, leader) local pos = leader:getPos() return pos.x + 1, pos.y, pos.z + 1 end }
    xi.v2.arena.tick = function(bot, st, leader)
        F.arenaTicks[#F.arenaTicks + 1] = { bot = bot, lost = xi.v2.arena.LOST }
        if F.arenaError then
            error('arena broke')
        end

        -- (arena.lua's "it waits outside", as AR.tick says it: F.outsideWhy set)
        if F.outsideWhy ~= nil and type(xi.v2.arena.tellOutside) == 'function' then
            xi.v2.arena.tellOutside(leader, bot, F.outsideWhy)
            return true
        end

        return false
    end

    xi.bots =
    {
        backReady = function(bot) return bot.backOk ~= false end,
        isCasting = function(bot) return bot.casting == true end,
    }

    local overrides = {}
    package.preload['modules/module_utils'] = function()
        Module = {}
        function Module:new()
            return { addOverride = function(_, target, fn) overrides[target] = fn end }
        end

        return true
    end

    -- base: [override target] = the function it wraps. -> the overrides, each wired over its base
    function F.load(base)
        package.loaded['modules/module_utils'] = nil
        xi.alliance = rawget(xi, 'alliance') or {} -- (2026-12-14: what alliance.lua sets up with alliances switched on)
        dofile(root .. '/modules/custom/lua/alliance_entry.lua')
        F.entry = xi.alliance.entry
        F.entry.SPELLS_FILE = root .. '/data/spells.yaml'
        for target, fn in pairs(overrides) do
            setfenv(fn, setmetatable({ super = base[target] or function() end }, { __index = _G }))
        end

        return overrides
    end

    return F
end
