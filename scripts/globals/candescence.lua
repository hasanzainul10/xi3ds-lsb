-----------------------------------
-- The Astral Candescence in beastman hands, and the three battles that bring it back:
-- Mamook Incursion, Halvung Invasion, Lamia Reprisal
-- A lost Besieged (siege.lua) or !candescence hands the Candescence over.
-- Sources: BG-Wiki, ffxiclopedia, wiki.ffo.jp, wikiwiki.jp/ffxi, and the client's own texts and scenes.
-----------------------------------
require('scripts/globals/battlefield')
require('scripts/globals/besieged')
require('scripts/globals/npc_util')
require('scripts/mixins/job_special')
-----------------------------------
xi = xi or {}
xi.candescence = xi.candescence or {}

local stronghold = xi.besieged.stronghold
local holderVar  = '[Besieged]Candescence'

-- wikiwiki.jp: 1,000. A note on Gamer Escape from 2012 says about 10,000
local reward = 1000

-- How often a beastman leaves one of the two key items. Not known, the wikis only say "sometimes". A GUESS
local keyItemChance = 10

-- HP left in percent for whoever was beaten or hurt in a lost battle. wiki.ffo.jp and wikiwiki.jp: at least 40. FFXIclopedia: 33
local hpAfterRetreat = 40

-- BG-Wiki, wikiwiki.jp. The first key item opens the way, both open the battle
local places =
{
    [xi.zone.MAMOOK] =
    {
        holder   = stronghold.MAMOOK,
        inside   = { 420, 20.8, 527, 192 },
        outside  = { -60, 5, -7, 64 },
        keyItems = { xi.keyItem.RED_BELL, xi.keyItem.BLUE_BELL },
        bearers  = { { '^Mamool_Ja', 1, 2 } },
        locked   = 7497, -- a red bell-type symbol ...
        opening  = 8023, -- You ring the red bell and the blue bell together ...
        noEntry  = 8022,
        credits  = 8014,
        returned = 8159, -- Al Zahbi has recovered the Astral Candescence.
    },

    [xi.zone.HALVUNG] =
    {
        holder   = stronghold.HALVUNG,
        inside   = { 646, 0, 180, 0 },
        outside  = { 354, -0.8, 300, 128 },
        keyItems = { xi.keyItem.MUSICAL_SCORE_1ST_PAGE, xi.keyItem.MUSICAL_SCORE_2ND_PAGE },
        bearers  = { { '^Troll_', 1, 2 } },
        locked   = 7398,
        opening  = 7915,
        noEntry  = 7914,
        credits  = 7906,
        returned = 7977,
    },

    [xi.zone.ARRAPAGO_REEF] =
    {
        holder   = stronghold.ARRAPAGO,
        inside   = { 140, -8.1, 70, 64 },
        outside  = { 140, -8.2, 82, 192 },
        keyItems = { xi.keyItem.MERROW_HOMUNCULUS, xi.keyItem.LAMIA_HOMUNCULUS },
        bearers  = { { '^Merrow_', 1, 1 }, { '^Nix_', 1, 1 }, { '^Lamia_', 2, 2 }, { '^Lamie_', 2, 2 } },
        locked   = 7501,
        opening  = 8016,
        noEntry  = 8015,
        credits  = 8007,
        returned = 8524,
    },
}

-----------------------------------
-- Who has it
-----------------------------------
xi.candescence.getHolder = function()
    return GetServerVariable(holderVar)
end

local function hpVar(zoneId, index)
    return string.format('[Besieged]HP%d_%d', zoneId, index)
end

xi.candescence.setHolder = function(holder)
    SetServerVariable(holderVar, holder)

    for zoneId, _ in pairs(places) do
        for index = 1, 3 do
            SetServerVariable(hpVar(zoneId, index), 0)
            SetServerVariable(hpVar(zoneId, index) .. 'TP', 0)
        end
    end
end

-----------------------------------
-- Key items
-----------------------------------
local function dropsHere(place, name)
    for _, bearer in ipairs(place.bearers) do
        if string.find(name, bearer[1]) then
            return math.randomInt(bearer[2], bearer[3])
        end
    end
end

-- One find is for the whole group
xi.candescence.onBeastmanDeath = function(mob, player)
    local place = places[mob:getZoneID()]
    if
        not place or
        not player or
        not player:isPC() or
        place.holder ~= xi.candescence.getHolder() or
        mob:getBattlefield()
    then
        return
    end

    -- Called once for every member. Only the first call rolls
    local found = mob:getLocalVar('[Candescence]Roll')
    if found == 0 then
        found = 1
        if math.randomInt(1, 100) <= keyItemChance then
            found = 1 + (dropsHere(place, mob:getName()) or 0)
        end

        mob:setLocalVar('[Candescence]Roll', found)
    end

    local keyItem = place.keyItems[found - 1]
    if keyItem and not player:hasKeyItem(keyItem) then
        npcUtil.giveKeyItem(player, keyItem)
    end
end

-- They vanish with the next zone or login
xi.candescence.removeKeyItems = function(player)
    for _, place in pairs(places) do
        for _, keyItem in ipairs(place.keyItems) do
            if player:hasKeyItem(keyItem) then
                player:delKeyItem(keyItem)
            end
        end
    end
end

-----------------------------------
-- The gates before the battle
-----------------------------------
-- The client asks whether to use the key item (206) or to leave (207) and fades out
xi.candescence.gateTrigger = function(player, npc, isInside)
    local place = places[player:getZoneID()]
    if isInside then
        player:startEvent(207)
    elseif
        player:hasKeyItem(place.keyItems[1]) and
        xi.candescence.getHolder() == place.holder
    then
        player:startEvent(206)
    else
        player:messageSpecial(place.locked)
    end
end

-- The door of the battle, for whoever can't go in
xi.candescence.doorTrigger = function(player, npc)
    if not player:getBattlefield() then
        player:messageSpecial(places[player:getZoneID()].noEntry)
    end
end

xi.candescence.gateFinish = function(player, csid, option)
    if option ~= 1 then
        return
    end

    local place = places[player:getZoneID()]
    if not place then
        return
    end

    if
        csid == 206 and
        player:hasKeyItem(place.keyItems[1]) and
        xi.candescence.getHolder() == place.holder
    then
        player:setPos(unpack(place.inside))
    elseif csid == 207 then
        player:setPos(unpack(place.outside))
    end
end

-----------------------------------
-- The battles
-----------------------------------
-- params: name, battlefieldId, zoneId, entryNpc, exitNpc, title, mobs (the leader first)
xi.candescence.battle = function(params)
    local place = places[params.zoneId]

    local content = Battlefield:new({
        zoneId           = params.zoneId,
        battlefieldId    = params.battlefieldId,
        maxPlayers       = 6,
        timeLimit        = utils.minutes(30),
        index            = 0,
        area             = 1,
        entryNpc         = params.entryNpc,
        exitNpc          = params.exitNpc,
        requiredKeyItems = place.keyItems,
        canLoseExp       = false,
        allowTrusts      = true, -- since December 2024
        title            = params.title,
    })

    content.groups =
    {
        {
            mobIds    = params.mobs,
            superlink = true,
            death = function(battlefield, mob)
                for index, id in ipairs(params.mobs) do
                    if mob:getID() == id then
                        battlefield:setLocalVar(string.format('hp%d', index), 0)
                        battlefield:setLocalVar(string.format('tp%d', index), 0)
                        battlefield:setLocalVar(string.format('defeated%d', index), 1)
                        break
                    end
                end
            end,
        },
    }

    -- One and the same point leads in and out. In LSB the way out would replace the way in
    content.onExitTrigger = function(player, npc)
        -- Mamook's Jade Sepulcher exit and a Halvung prison cell share these scripts.
        if not content:isValidEntry(player, npc) then
            return
        end

        if player:getBattlefield() then
            return Battlefield.onExitTrigger(player, npc)
        end

        return Battlefield.onEntryTrigger(player, npc)
    end

    function content:entryRequirement(player, npc, isRegistrant, trade)
        return xi.candescence.getHolder() == place.holder
    end

    function content:isValidEntry(player, npc)
        return Battlefield.isValidEntry(self, player, npc) and npc:checkDistance({ x = params.door[1], y = params.door[2], z = params.door[3] }) < 5
    end

    function content:onBattlefieldInitialize(battlefield)
        xi.candescence.activeBattle = params.battlefieldId

        -- The job special mixin must see PRESPAWN, before addGroups spawns the guards.
        for _, mobId in ipairs(params.mobs) do
            local mob = GetMobByID(mobId)
            if mob then
                g_mixins.job_special(mob)
            end
        end

        Battlefield.onBattlefieldInitialize(self, battlefield)
    end

    -- What a group before this one did stays done
    function content:setupBattlefield(battlefield)
        for index, mobId in ipairs(params.mobs) do
            local mob  = GetMobByID(mobId)
            local left = GetServerVariable(hpVar(params.zoneId, index))
            battlefield:setLocalVar('hp' .. index, left > 0 and left or 100)
            battlefield:setLocalVar('tp' .. index, GetServerVariable(hpVar(params.zoneId, index) .. 'TP'))

            if mob then
                for _, immunity in ipairs(params.immunities[index] or {}) do
                    mob:addImmunity(immunity)
                end

                mob:setMobMod(xi.mobMod.NO_REST, 1)

                -- A move of its own that isn't in LSB's list for its kind, now and then
                if index == 1 and params.ownMove then
                    mob:addListener('COMBAT_TICK', 'CANDESCENCE_MOVE', function(mobArg)
                        local now = GetSystemTime()
                        if mobArg:getLocalVar('ownMove') == 0 then
                            mobArg:setLocalVar('ownMove', now + math.randomInt(20, 40))
                        elseif now >= mobArg:getLocalVar('ownMove') and not xi.combat.behavior.isEntityBusy(mobArg) then
                            mobArg:setLocalVar('ownMove', now + math.randomInt(45, 75))
                            mobArg:useMobAbility(params.ownMove)
                        end
                    end)
                end

                mob:setTP(battlefield:getLocalVar('tp' .. index)) -- wikiwiki.jp: their TP stays as well

                if left > 0 then
                    mob:setHP(math.ceil(mob:getMaxHP() * left / 100))
                end
            end
        end
    end

    function content:onBattlefieldTick(battlefield, tick)
        Battlefield.onBattlefieldTick(self, battlefield, tick)

        for index, mobId in ipairs(params.mobs) do
            local mob = GetMobByID(mobId)
            if mob and mob:isSpawned() then
                battlefield:setLocalVar('hp' .. index, mob:isAlive() and math.max(1, mob:getHPP()) or 0)
                battlefield:setLocalVar('tp' .. index, mob:isAlive() and mob:getTP() or 0)
            end
        end
    end

    function content:onBattlefieldEnter(player, battlefield)
        Battlefield.onBattlefieldEnter(self, player, battlefield)
        player:messageSpecial(place.opening)
    end

    function content:onBattlefieldDestroy(battlefield)
        -- Another stronghold can start while the previous zone finishes its exit events.
        if xi.candescence.activeBattle == params.battlefieldId then
            xi.candescence.activeBattle = nil
        end

        if xi.candescence.getHolder() ~= place.holder then
            return
        end

        for index = 1, #params.mobs do
            SetServerVariable(hpVar(params.zoneId, index), math.max(hpAfterRetreat, battlefield:getLocalVar('hp' .. index)))
            SetServerVariable(hpVar(params.zoneId, index) .. 'TP', battlefield:getLocalVar('tp' .. index))
        end
    end

    content:register()
    -- These battles require key items only. Let trades reach Halvung's shared prisoner script.
    content.sections[1][params.zoneId][params.entryNpc].onTrade = nil
    return content
end

-- Beating them isn't enough: the Candescence has to be taken from its plinth within the time limit
xi.candescence.plinthTrigger = function(player, npc)
    local place       = places[player:getZoneID()]
    local battlefield = player:getBattlefield()
    if
        not place or
        not battlefield or
        battlefield:getID() ~= xi.candescence.activeBattle or
        battlefield:getStatus() >= xi.battlefield.status.WON or
        battlefield:getRemainingTime() == 0 or
        xi.candescence.getHolder() ~= place.holder
    then
        return
    end

    for index = 1, 3 do
        if battlefield:getLocalVar(string.format('defeated%d', index)) == 0 then
            player:printToPlayer('The Astral Candescence is still guarded.', xi.msg.channel.SYSTEM_3, '')
            return
        end
    end

    if not battlefield:setStatus(xi.battlefield.status.WON) then
        return
    end

    xi.candescence.setHolder(stronghold.AL_ZAHBI)

    for _, member in pairs(battlefield:getPlayers()) do
        member:addCurrency('imperial_standing', reward)
        member:messageSpecial(place.credits, reward)
    end

    for _, somebody in pairs(player:getZone():getPlayers()) do
        somebody:messageSpecial(place.returned)
    end
end

-- For the command and the tests
xi.candescence.places = places
