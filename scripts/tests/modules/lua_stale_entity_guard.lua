-----------------------------------
-- XI: Forever Offline: a Lua handle to an entity that has been deleted (map.LUA_STALE_ENTITY_GUARD, lua_base_entity.cpp).
--
-- R0 reports (2026-11-29/30, Neet): the map server went down in getMainLvl, called from a queued Lua action on an entity
-- that no longer existed. Every entity method now checks CBaseEntity::isLive first; a dead handle gets an empty value
-- (0, false, nil, nothing) and a warning with the Lua stack instead of reading freed memory.
--
-- A squad mate is the entity used here: it is deleted when it is dismissed, like a character that zones or logs out.
-----------------------------------
local squadSlot = 0
local createdCard

local function squadApi(name)
    local fn = rawget(_G, name)
    assert(type(fn) == 'function', 'the squad module function ' .. name .. ' is missing')
    return fn
end

local function spawnPlayer()
    local player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75, race = xi.race.HUME_M })
    player:setUnkillable(true)
    return player
end

local function spawnMate(player)
    squadSlot = squadSlot + 1
    local id = squadApi('SaveSquadMate')(player:getID(), squadSlot, { name = 'Stale' .. squadSlot, race = xi.race.HUME_M, face = 0, nation = 0, mjob = xi.job.WAR, sjob = 0, template = 0 })
    assert(id ~= nil and id > 0, 'no squad record')
    createdCard = { owner = player:getID(), slot = squadSlot, id = id }
    local mate = squadApi('SpawnSquadMate')(player, { id = id, mjob = xi.job.WAR, sjob = 0, mlevel = 75, slevel = 0, template = 0, race = xi.race.HUME_M, face = 0, equip = {} })
    assert(mate ~= nil, 'the squad mate was not spawned')
    mate:setLocalVar('SQUAD_ID', id)
    xi.test.world:tickEntity(player)
    xi.test.world:skipTime(2)
    return mate
end

-- dismiss every mate and let the server delete them
local function deleteMates(player)
    player:clearTrusts()
    for _ = 1, 5 do
        xi.test.world:tickEntity(player)
        xi.test.world:skipTime(2)
    end
end

describe('Stale Lua entity handles', function()
    after_each(function()
        if createdCard then
            for _, mate in ipairs(GetSquad(createdCard.owner)) do
                if mate.slot == createdCard.slot and mate.id == createdCard.id then
                    DeleteSquadMate(createdCard.owner, createdCard.slot)
                    break
                end
            end

            createdCard = nil
        end
    end)

    it('a live handle answers as before', function()
        local player = spawnPlayer()
        local mate   = spawnMate(player)

        assert(mate:getMainLvl() == 75, 'level ' .. tostring(mate:getMainLvl()))
        assert(mate:getMainJob() == xi.job.WAR, 'job ' .. tostring(mate:getMainJob()))
        assert(mate:isAlive() == true, 'not alive')
        assert(mate:getName() ~= '', 'no name')
    end)

    it('a deleted entity: getters return empty values instead of reading freed memory', function()
        local player = spawnPlayer()
        local mate   = spawnMate(player)
        local before = #(player:getPartyWithTrusts() or {})

        deleteMates(player)

        assert(#(player:getPartyWithTrusts() or {}) < before, 'the mate was not removed from the party')
        -- (each would read the deleted entity without the guard)
        assert(mate:getMainLvl() == 0, 'getMainLvl on a deleted entity: ' .. tostring(mate:getMainLvl()))
        assert(mate:getMainJob() == 0, 'getMainJob on a deleted entity: ' .. tostring(mate:getMainJob()))
        assert(mate:isAlive() == false, 'isAlive on a deleted entity')
        assert(mate:isEngaged() == false, 'isEngaged on a deleted entity')
        assert(mate:getTarget() == nil, 'getTarget on a deleted entity')
        assert(mate:getMaster() == nil, 'getMaster on a deleted entity')
        mate:setLocalVar('X', 1) -- (a setter is skipped too)
        assert(mate:getLocalVar('X') == 0, 'getLocalVar on a deleted entity')
    end)

    it('a queued action that kept a deleted entity runs without taking the server down', function()
        local player = spawnPlayer()
        local mate   = spawnMate(player)
        local ran, level = false, -1

        -- the shape of the crash: a timer on a living entity, a closure holding another one
        player:timer(20000, function(p)
            ran   = true
            level = mate:getMainLvl()
        end)

        deleteMates(player) -- (10 s: the mate is gone well before the timer runs)
        assert(not ran, 'the timer ran before the mate was deleted')
        xi.test.world:skipTime(12)
        xi.test.world:tickEntity(player)

        assert(ran, 'the timer did not run')
        assert(level == 0, 'level read from a deleted entity: ' .. tostring(level))
        assert(player:getMainLvl() == 75, 'the living entity is affected')
    end)
end)
