-----------------------------------
-- Spire home points and repeat entry with five existing BST jugs.
-- BotCreateSquad leaves synthetic accounts. Use a fresh, disposable test database.
-----------------------------------
if os.getenv('XI_TEST_DISPOSABLE_SPIRE') ~= '1' then
    return
end

describe('Squad members created at the Spire of Holla', function()
    local leader
    local ids
    local created
    local zone = xi.zone.SPIRE_OF_HOLLA
    local web  = { x = 0, y = -3.812, z = -243.992 }
    local job  = xi.job.BST
    local run  = 0

    local function mission(player)
        player:addMission(xi.mission.log_id.COP, xi.mission.id.cop.THE_MOTHERCRYSTALS)
    end

    before_each(function()
        ids = {}
        created = {}
        run = run + 1
        xi.test.world:setSetting('main.NEW_CHARACTER_CUTSCENE', 0)
        leader = xi.test.world:spawnPlayer({ zone = zone, job = xi.job.WAR, level = 30 })
        assert(leader:getID() >= 20000000 and leader:getID() < 21000000, 'expected a test character')
        xi.v2.pace.placed[leader:getID()] = nil
        leader:setPos(web.x, web.y, web.z, 0)
        mission(leader)
    end)

    after_each(function()
        for _, id in ipairs(ids) do
            local bot = GetPlayerByID(id)
            if bot and bot:getBattlefield() then
                bot:leaveBattlefield(xi.battlefield.leaveCode.EXIT)
            end

            xi.recruits.dismiss(leader, tostring(id), true, 'player')
            BotLogout(id)
        end

        if leader and leader:getBattlefield() then
            leader:leaveBattlefield(xi.battlefield.leaveCode.EXIT)
        end

        xi.test.world:tick()
        xi.test.world:skipTime(11)
        xi.test.world:tick()
        -- Other tests reuse these owner IDs. Remove only the cards made by this case.
        if leader and next(created) then
            local owner = leader:getID()
            local cards = GetSquad(owner)
            for i = #cards, 1, -1 do
                local card = cards[i]
                if card.id and created[card.slot] == card.id then
                    DeleteSquadMate(owner, card.slot)
                end
            end
        end

        xi.recruits.forgetState()
    end)

    local function login(id)
        local ok, reason = BotLogin(id)
        assert(ok, tostring(reason))
        local bot   = assert(GetPlayerByID(id))
        local state = assert(xi.bots.state(id))
        assert(bot:getZoneID() == zone, 'login changed the current zone')
        return bot, state
    end

    local function recruit(nation)
        local owner = leader:getID()
        local cards = GetSquad(owner)
        local slot  = (#cards > 0 and cards[#cards].slot or 0) + 1
        assert(slot < 255, 'use a fresh database')
        local name = 'Spire' .. string.char(97 + run, 97 + owner % 26, 97 + math.floor(slot / 26), 97 + slot % 26)
        local mate = SaveSquadMate(owner, slot, { name = name, race = xi.race.HUME_M, mjob = job })
        assert(mate and mate > 0)
        created[slot] = mate
        SetSquadJob(mate, job, 30, 0)
        local row =
        {
            owner = owner, mate = mate, name = name, mn = name, on = leader:getName(),
            at = os.time(), seen = os.time(), out = 1, mj = job, ml = 30,
        }
        local id, message = BotCreateSquad(name, xi.race.HUME_M, 0, job, nation or xi.nation.SANDORIA, zone, web.x + #ids + 1, web.y, web.z, row)
        assert(id and id > 0, tostring(message))
        table.insert(ids, id)
        xi.recruits.forgetState()
        local bot, state = login(id)
        bot:unlockJob(job)
        if bot:getMainJob() ~= job then
            bot:changeJob(job)
        end

        bot:setLevel(30)
        mission(bot)
        return bot, state
    end

    local function join(bot)
        local id, owner = bot:getID(), leader:getID()
        if not BotJoinParty(id, owner) then
            error(string.format('join failed at party size %d (%s)', leader:getPartySize(), BotJoinPartyWhy(id, owner)))
        end
    end

    local function dieAndReturn(bot, town, x, z)
        local id = bot:getID()
        join(bot)
        bot:setHP(0)
        xi.test.world:tick(xi.tick.ZONE)
        assert(bot:isDead(), 'the member must have fallen')
        -- Drive the normal release path. Calling BotHomepoint directly skips
        -- the fall record and return deadline, so a recruit can follow at once.
        local state = assert(xi.bots.state(id))
        state.releaseNow = true
        local lastZone
        for _ = 1, 15 do
            xi.test.world:skipTime(1)
            xi.test.world:tick()
            local returned = GetPlayerByID(id)
            lastZone = returned and returned:getZoneID() or lastZone
            if returned and returned:isAlive() and lastZone == town then
                assert(math.abs(returned:getXPos() - x) < 1 and math.abs(returned:getZPos() - z) < 1)
                return
            end
        end

        error(string.format('expected town %d after defeat, last observed zone %s', town, tostring(lastZone)))
    end

    it('leaves a new body at the web and sends it to town after defeat', function()
        assert(xi.settings.main.NEW_CHARACTER_CUTSCENE == 0, 'use the kit opening cutscene setting')
        xi.test.world:spawnPlayer({ zone = xi.zone.PORT_SAN_DORIA })
        local bot = recruit()
        assert(bot:checkDistance(leader) < 10 and bot:getCharVar('[Bot]Started') == 1)
        dieAndReturn(bot, xi.zone.PORT_SAN_DORIA, -66, -105)
    end)

    it('sends a Bastokan recruit to Bastok Mines after defeat', function()
        xi.test.world:spawnPlayer({ zone = xi.zone.BASTOK_MINES })
        dieAndReturn(recruit(xi.nation.BASTOK), xi.zone.BASTOK_MINES, 39, -43)
    end)

    it('sends a Windurstian recruit to Windurst Woods after defeat', function()
        xi.test.world:spawnPlayer({ zone = xi.zone.WINDURST_WOODS })
        dieAndReturn(recruit(xi.nation.WINDURST), xi.zone.WINDURST_WOODS, 9, 0)
    end)

    it('repairs a pre-existing Spire bind when the body logs back in', function()
        xi.test.world:spawnPlayer({ zone = xi.zone.PORT_SAN_DORIA })
        local bot = recruit()
        local id  = bot:getID()
        bot:setHomePoint() -- reproduce a body saved on the old build
        BotLogout(id)
        bot = login(id)
        dieAndReturn(bot, xi.zone.PORT_SAN_DORIA, -66, -105)
    end)

    it('keeps the same five jug pets with their owners for two entries and exits', function()
        local members = {}
        for i = 1, 5 do
            local bot, state = recruit()
            -- Drive only the arena checks for the five live BSTs.
            state.token, state.thoughtAt = nil, nil
            join(bot)
            bot:spawnPet(xi.petId.TIGER_FAMILIAR)
            local pet = assert(bot:getPet())
            members[i] = { bot = bot, state = state, petId = pet:getID() }
        end

        local function check(field)
            for _, member in ipairs(members) do
                local bot = member.bot
                xi.v2.arena.tick(bot, member.state, leader)
                local pet = assert(bot:getPet())
                assert(pet:isJugPet() and pet:isAlive() and pet:getID() == member.petId)
                assert(pet:getMaster():getID() == bot:getID())
                assert(bot:checkDistance(leader) < xi.v2.arena.BESIDE and pet:checkDistance(bot) < xi.v2.arena.BESIDE)
                for _, entity in ipairs({ bot, pet }) do
                    local room = entity:getBattlefield()
                    if field then
                        assert(room and room:getID() == field:getID() and room:getArea() == field:getArea())
                    else
                        assert(not room, 'battlefield membership survived an exit')
                    end
                end
            end
        end

        for _ = 1, 2 do
            leader.bcnm:enter('_0h0', xi.battlefield.id.ANCIENT_FLAMES_BECKON_SPIRE_OF_HOLLA)
            local field = assert(leader:getBattlefield())
            local boss  = assert(GetMobByID(zones[zone].mob.WREAKER + field:getArea() - 1))
            -- xi_test has no graphical client to send the event-end position.
            leader:setPos(boss:getXPos(), boss:getYPos(), boss:getZPos() - 22, 0)
            check(field)
            assert(field:getPlayerCount() == 6)
            leader:leaveBattlefield(xi.battlefield.leaveCode.EXIT)
            leader:setPos(web.x, web.y, web.z, 0)
            check(nil)
            xi.test.world:skipTime(11)
            xi.test.world:tick()
            check(nil)
        end
    end)
end)
