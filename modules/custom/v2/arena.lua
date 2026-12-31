-----------------------------------
-- Squadmates V2 (2026-12-12, Discord blitz: "mates do not engage or heal in a BCNM"): the characters in your party in a battlefield.
--
-- At the circle the game clears your whole party for the fight, but each member enters through its own menu, and a bot has no
-- client to open one. It stood in the arena without being in the fight: when the fight began it lost its clearance, and the game
-- refused every attack and every cure.
--
-- The owner's choice (2026-12-12): they enter as any player does.
--   * Each takes a place. The places of the real players of your party in the area are kept for them; who finds no room waits where
--     it stands, and you are told.
--   * They enter while the fight has not begun. Once it has, nobody comes in, also a mate you call or one that fell and went home.
--   * The level cap, the support job rule, the record and a wipe count for them as for you.
--   * They leave when you leave.
-- Autonomous bot parties have their own way in (bots_bcnm.lua: st.bf); this keeps off those.
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.arena = xi.v2.arena or {}
local AR = xi.v2.arena

AR.BESIDE = 10 -- yalms: just in or just out and further away than this, it is put beside you (your client was moved, it was not)
AR.WAS_IN = '[Squad]In' -- the instance's local variable, with the bot's id: this one was inside
AR.LOST   = 45 -- yalms: inside the same fight but this far away (a later phase in another room): put beside you

local function isBot(id)
    return type(BotIsBot) == 'function' and BotIsBot(id) == true
end

local function same(a, b)
    return a:getID() == b:getID() and a:getArea() == b:getArea()
end

-- places left for bots: the real players of the party who are in the area and not inside yet come first
function AR.room(leader, battlefield)
    local waiting = 0
    for _, member in pairs(leader:getAlliance() or {}) do
        if not isBot(member:getID()) and member:getZoneID() == leader:getZoneID() and not member:getBattlefield() then
            waiting = waiting + 1
        end
    end

    return battlefield:getMaxParticipants() - battlefield:getPlayerCount() - waiting
end

-- why a bot cannot come to its leader now: 'begun', 'full', 'instance' (only who was at the entrance when it was made may enter;
-- id: this one was in it, so the game lets it back in), or nil (it can)
function AR.closed(leader, id)
    local battlefield = leader and leader:getBattlefield() or nil
    if not battlefield then
        local instance = leader and leader:getInstance() or nil
        return instance and (id == nil or instance:getLocalVar(AR.WAS_IN .. id) == 0) and 'instance' or nil
    elseif battlefield:getStatus() ~= xi.battlefield.status.OPEN then
        return 'begun'
    end

    return AR.room(leader, battlefield) < 1 and 'full' or nil
end

AR.WHY =
{
    begun    = 'the fight has begun, nobody can enter any more',
    full     = 'there is no room for more in this battlefield',
    instance = 'nobody can enter this area after its party did',
}

-- the calls the circle's own menu makes. -> true when it is inside
local function enter(bot, leader, battlefield)
    local id      = battlefield:getID()
    local content = (xi.battlefield.contents or {})[id]
    local effect  = leader:getStatusEffect(xi.effect.BATTLEFIELD)
    if not content or not effect then
        return false
    end

    local initiator = battlefield:getInitiator() -- (its id, its name)
    for try = 1, 2 do
        if not bot:hasStatusEffect(xi.effect.BATTLEFIELD) then
            bot:copyStatusEffect(effect)
        end

        if bot:registerBattlefield(id, battlefield:getArea(), initiator, content) == xi.battlefield.returnCode.CUTSCENE then
            break
        elseif try == 1 then
            bot:delStatusEffectSilent(xi.effect.BATTLEFIELD) -- (clearance left from an earlier fight)
        else
            return false
        end
    end

    if not bot:enterBattlefield() then
        return false
    end

    bot:setEnteredBattlefield(true)
    return bot:getBattlefield() ~= nil
end

local function beside(bot, leader)
    local pos = leader:getPos()
    -- (2026-12-15) with alliances switched off, the release's move
    if not (type(xi.v2.party) == 'table' and xi.v2.party.alliancesOn()) then
        BotStop(bot:getID())
        if xi.navguard then
            xi.navguard.setPos(bot, pos.x + 1, pos.y, pos.z + 1, pos.rot, nil, pos)
        else
            bot:setPos(pos.x + 1, pos.y, pos.z + 1, pos.rot)
        end

        return
    end

    -- (alliances) each on a free place of its own: up to 17 come in with you (pace.lua)
    local x, y, z = xi.v2.pace.beside(bot, leader)
    BotStop(bot:getID())
    bot:setPos(x, y, z, pos.rot)
end

-- Move only mobile, persistent player pets. A charmed enemy, a Luopan
-- or a one-action summon must not be carried between rooms.
local function followsOwner(pet)
    if pet:getObjType() ~= xi.objType.PET then
        return false
    end

    if pet:isJugPet() or pet:isAutomaton() then
        return true
    end

    local id = pet:getPetID()
    if id == xi.petId.WYVERN or (id >= xi.petId.FIRE_SPIRIT and id <= xi.petId.DARK_SPIRIT) then
        return true
    end

    return pet:isAvatar() and id ~= xi.petId.ALEXANDER and id ~= xi.petId.ODIN and id ~= xi.petId.ATOMOS
end

local function still(bot)
    if bot:isEngaged() then
        BotAttackOff(bot:getID())
    end

    BotStop(bot:getID())
end

-- "it waits outside" said to its player. (alliances) alliance_entry.lua says it in one line for many members of a formed alliance
AR.tellOutside = function(leader, bot, why)
    leader:printToPlayer(string.format('[Squad] %s waits outside: %s.', bot:getName(), why))
end

-- one turn of a living bot (bots.lua think). leader: the player it is with, or nil. -> true: it does nothing else this turn
function AR.tick(bot, st, leader)
    if st.bf then
        return false -- (its own run: bots_bcnm.lua)
    end

    local instance = bot:getInstance()
    if instance then
        instance:setLocalVar(AR.WAS_IN .. bot:getID(), 1)
    end

    local mine   = bot:getBattlefield()
    local yours  = leader and leader:getZoneID() == bot:getZoneID() and leader:getBattlefield() or nil
    -- The member may already be inside when its brain starts. Remember this before
    -- either the engine or the exit below removes it, so it can rejoin at the circle.
    if mine then
        if not st.inArena then
            st.arenaPetCheck = true
        end

        st.inArena, st.arenaZone = true, bot:getZoneID()
    end

    if mine and (not yours or not same(mine, yours)) then
        bot:leaveBattlefield(1)
        mine = nil
        if bot:getBattlefield() then
            return true
        end
    end

    if st.inArena and not mine then
        -- (out: you were moved to the circle, it was not. Realistic travel: one that fell and rose at its Home Point walks from there)
        local real = xi.callTimer ~= nil and xi.callTimer.realistic() ~= nil
        st.inArena, st.arenaPlace = nil, not real or (st.arenaZone or bot:getZoneID()) == bot:getZoneID() or nil
    end

    if not leader or leader:getZoneID() ~= bot:getZoneID() then
        st.arenaPlace, st.arenaTold, st.arenaPetCheck = nil, nil, nil
        return false
    end

    if yours and not mine then
        local why = AR.closed(leader)
        if not why and enter(bot, leader, yours) then
            mine = bot:getBattlefield()
            st.inArena, st.arenaPlace, st.arenaTold = true, true, nil
        else
            why = why or 'failed'
            if not st.arenaTold then -- (once per fight)
                st.arenaTold = why
                AR.tellOutside(leader, bot, AR.WHY[why] or 'it could not enter')
            end

            still(bot)
            return true
        end
    elseif not yours then
        st.arenaTold = nil
    end

    -- your cutscene (going in, coming out, between two phases): it waits
    if (mine or st.arenaPlace) and leader:isInEvent() then
        still(bot)
        return true
    end

    if st.arenaPlace or mine then
        local far = bot:checkDistance(leader)
        -- (alliances) one that holds a mark, kites or brings a monster is where you sent it (alliance_marks.lua st.markHold);
        -- it is still put beside you when you have just entered or left
        local move = far > (st.arenaPlace and AR.BESIDE or AR.LOST) and (st.arenaPlace or not st.markHold)
        if move then
            beside(bot, leader)
        end

        -- A client moves its pet in 0x05C. A bot has no client and setPos only moves the bot.
        if move or st.arenaPlace or (st.arenaPetCheck and not st.markHold) then
            local pet = bot:getPet()
            if
                pet and followsOwner(pet) and pet:isAlive() and not pet:isEngaged() and
                pet:getZoneID() == bot:getZoneID() and pet:checkDistance(bot) > AR.BESIDE
            then
                local master = pet:getMaster()
                local field = pet:getBattlefield()
                if
                    master and master:getID() == bot:getID() and
                    ((mine and field and same(mine, field)) or (not mine and not field))
                then
                    local pos = bot:getPos()
                    pet:clearPath()
                    pet:setPos(pos.x, pos.y, pos.z, pos.rot)
                end
            end
        end

        st.arenaPlace, st.arenaPetCheck = nil, nil
    end

    return false
end

return AR
