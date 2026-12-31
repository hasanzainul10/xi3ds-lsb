-----------------------------------
-- The game, as far as modules/custom/lua/alliance_marks.lua asks it: stand-in characters, monsters, parties, an area with a
-- walking map, and the bot movement functions of bots.cpp (they record what they are told). The real alliance.lua and
-- alliance_marks.lua are loaded on top. Used by test_alliance_marks_*.lua:
--   local F = dofile(root .. '/modules/custom/tests/alliance_marks_fixture.lua')(root)
-----------------------------------
return function(root)
    local F = { passed = 0, failed = 0, clock = 1000, world = {}, mobs = {}, bots = {}, said = {}, moves = {}, follows = {},
                moving = {}, stops = {}, attacks = {}, timers = {}, casting = {} }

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
        if F.failed > 0 then
            error(name .. ' failed')
        end
    end

    package.path = root .. '/?.lua;' .. package.path
    os.time = function()
        return F.clock
    end

    local PC, NPC, MOB = 1, 2, 4
    xi =
    {
        objType = { PC = PC, NPC = NPC, MOB = MOB },
        msg = { channel = { SYSTEM_3 = 121 } },
        job = { WAR = 1, MNK = 2, WHM = 3, BLM = 4, RDM = 5, THF = 6, PLD = 7, DRK = 8, BRD = 10, RNG = 11, NIN = 13 },
        effect = { WEAKNESS = 1, BIND = 11, WEIGHT = 12, RERAISE = 113 },
        recast = { ABILITY = 1 },
        recastID = { SPECIAL = 0 },
        magic = { spell = { BURN = 235, METEOR = 218, THUNDER = 164, GRAVITY = 216, BIND = 258 } },
        jobAbility = { PROVOKE = 35 },
        item = { ETHER = 4128 },
        bots = { CASTER = { tolerance = 4, rows = { [3] = { 15, 8 }, [4] = { 15, 8 }, [5] = { 9, 6 } }, default = { 14, 8 } } },
        squad = {},
        recruits = { ownerOf = function()
            return nil
        end },
    }

    xi.bots.isCasting = function(bot)
        return F.casting[bot:getID()] == true
    end

    xi.bots.answer = function(id, kind, text)
        F.said[#F.said + 1] = { id = id, kind = kind, text = text }
    end

    xi.squad.say = function(player, text)
        player.told[#player.told + 1] = text
    end

    function GetSystemTime()
        return F.clock
    end

    function BotIsBot(id)
        return F.bots[id] == true
    end

    function GetPlayerByID(id)
        return F.world[id]
    end

    function GetMobByID(id)
        return F.mobs[id]
    end

    GetEntityByID = GetMobByID
    function GetItemIDByName()
        return 0
    end

    function BotChat(id, kind, text)
        F.said[#F.said + 1] = { id = id, kind = kind, text = text }
    end

    -- bots.cpp: where it was told to walk, whom to follow; F.noWay[id] makes the walk fail
    F.noWay = {}
    function BotMoveTo(id, x, y, z)
        if F.noWay[id] then
            return false
        end

        F.moves[id] = { x = x, y = y, z = z, n = (F.moves[id] and F.moves[id].n or 0) + 1 }
        F.follows[id] = nil
        F.moving[id] = true
        return true
    end

    BotCombatMoveTo = BotMoveTo
    function BotFollow(id, target, dist)
        F.follows[id] = { target = target, dist = dist }
        F.moves[id] = nil
        return true
    end

    function BotStop(id)
        F.stops[id] = (F.stops[id] or 0) + 1
        F.moving[id] = false
        F.moves[id], F.follows[id] = nil, nil
    end

    function BotIsMoving(id)
        return F.moving[id] == true
    end

    function BotAttack(id, target)
        F.attacks[id] = target
        F.world[id].engaged, F.world[id].target = true, target
        return true
    end

    function BotHeal()
        return true
    end

    -- the attack of bots.lua itself (xi.bots.attackTurn)
    local f = assert(io.open(string.format('%s/modules/custom/lua/bots.lua', root), 'rb'))
    local brain = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local from = assert(brain:find('xi.bots.ENGAGE_REACH = ', 1, true), 'bots.lua: xi.bots.attackTurn')
    assert(loadstring(brain:sub(from, select(2, brain:find('\nend\n', from, true)))))()

    -- the area: everything is walkable unless F.walkable says no; F.blocked(a, b) cuts a way
    F.zone = { id = 100, name = 'Test_Zone' }
    F.walkable = function()
        return true
    end

    F.blocked = function()
        return false
    end

    function F.zone:getName()
        return self.name
    end

    function F.zone:findClosestNavPoint(pos)
        if not F.walkable(pos) then
            return nil
        end

        return { x = pos.x, y = pos.y, z = pos.z }
    end

    function F.zone:canReach(a, b)
        return not F.blocked(a, b)
    end

    function F.zone:getPlayers()
        local out = {}
        for _, e in pairs(F.world) do
            out[#out + 1] = e
        end

        return out
    end

    function F.zone:getMobs()
        local out = {}
        for _, e in pairs(F.mobs) do
            if e.kind == MOB then
                out[#out + 1] = e
            end
        end

        return out
    end

    function F.zone:getNPCs()
        local out = {}
        for _, e in pairs(F.mobs) do
            if e.kind == NPC then
                out[#out + 1] = e
            end
        end

        return out
    end

    local function entity(id, name, kind)
        local e = { id = id, name = name, kind = kind, vars = {}, charVars = {}, zone = 100, alive = true, told = {}, effects = {},
                    x = 0, y = 0, z = 0, rot = 0, hpp = 100, mpp = 100, maxMp = 0, job = 1, sub = 0, level = 75, subLevel = 37,
                    spells = {}, recasts = {}, looks = 0 }
        function e:getID()
            return self.id
        end

        function e:getName()
            return self.name
        end

        function e:getPacketName()
            return self.shown or self.name
        end

        function e:getObjType()
            return self.kind
        end

        function e:getMainJob()
            return self.job
        end

        function e:getSubJob()
            return self.sub
        end

        function e:getMainLvl()
            return self.level
        end

        function e:getSubLvl()
            return self.subLevel
        end

        function e:getZoneID()
            return self.zone
        end

        function e:getZone()
            return F.zone
        end

        function e:getInstance()
            return nil
        end

        function e:isAlive()
            return self.alive
        end

        function e:isDead()
            return not self.alive
        end

        function e:isSpawned()
            return self.alive
        end

        function e:isEngaged()
            return self.engaged == true
        end

        function e:getTarget()
            return self.target
        end

        function e:getCursorTarget()
            return self.cursor
        end

        function e:getLocalVar(key)
            return self.vars[key] or 0
        end

        function e:setLocalVar(key, value)
            self.vars[key] = value
        end

        function e:getCharVar(key)
            return self.charVars[key] or 0
        end

        function e:setCharVar(key, value)
            self.charVars[key] = value
        end

        function e:printToPlayer(text)
            self.told[#self.told + 1] = text
        end

        function e:getPos()
            return { x = self.x, y = self.y, z = self.z, rot = self.rot }
        end

        function e:hasPreventActionEffect()
            return self.stunned == true
        end

        function e:checkDistance(other)
            return math.sqrt((self.x - other.x) ^ 2 + (self.z - other.z) ^ 2)
        end

        function e:getUntargetable()
            return self.untargetable == true
        end

        function e:lookAt()
            self.looks = self.looks + 1
        end

        function e:getHPP()
            return self.hpp
        end

        function e:getMPP()
            return self.mpp
        end

        function e:getMaxMP()
            return self.maxMp
        end

        function e:getHitboxSize()
            return self.hitbox or 1
        end

        function e:getMeleeRange()
            return 3
        end

        function e:hasStatusEffect(effect)
            return self.effects[effect] == true
        end

        function e:hasRecast(_, recastId)
            return self.recasts[recastId] == true
        end

        function e:hasSpell(spell)
            return self.spells[spell] == true
        end

        function e:timer(ms, fn)
            F.timers[#F.timers + 1] = { at = ms, fn = fn, who = self }
        end

        function e:getParty()
            return self.party and self.party.members or { self }
        end

        function e:getPartyLeader()
            return self.party and self.party.leader or nil
        end

        function e:getPartyWithTrusts()
            return self.party and self.party.members or { self }
        end

        function e:getAlliance()
            if self.party == nil then
                return { self }
            end

            local out = {}
            for _, p in ipairs(self.party.alliance or { self.party }) do
                for _, member in ipairs(p.members) do
                    out[#out + 1] = member
                end
            end

            return out
        end

        return e
    end

    function F.character(id, name, job, isBot)
        local e = entity(id, name, PC)
        e.job = job
        F.bots[id] = isBot or nil
        F.world[id] = e
        return e
    end

    function F.monster(id, name, kind)
        local e = entity(id, name, kind or MOB)
        F.mobs[id] = e
        return e
    end

    function F.party(leader, ...)
        local p = { leader = leader, members = { leader, ... } }
        for _, member in ipairs(p.members) do
            member.party = p
        end

        return p
    end

    function F.ally(...)
        local list = { ... }
        for _, p in ipairs(list) do
            p.alliance = list
        end
    end

    function F.put(e, x, z, y)
        e.x, e.z, e.y = x, z, y or 0
    end

    -- the last line the player was told, and whether any line holds the text
    function F.last(player)
        return player.told[#player.told] or ''
    end

    function F.heard(text)
        for _, line in ipairs(F.said) do
            if string.find(line.text, text, 1, true) then
                return true
            end
        end

        return false
    end

    -- bots_party.lua: who stays back is the test's choice (e.back)
    package.loaded['modules/custom/lua/bots_party'] =
    {
        stayBack = function(bot)
            return bot.back == true
        end,

        standOff = function(bot)
            return bot.standOff
        end,

        act = function()
            return true
        end,
    }

    xi.squad = rawget(xi, 'squad') or {}
    xi.squad.alliancesOn = function() return true end -- (2026-12-14: alliances switched on, squad.lua's switch)
    dofile(root .. '/modules/custom/lua/alliance.lua')
    dofile(root .. '/modules/custom/lua/alliance_marks.lua')
    F.A, F.M = xi.alliance, xi.alliance.marks

    return F
end
