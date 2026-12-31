-----------------------------------
-- Chocobo Companion (XI: Forever Offline, v0.3.15, 2026-11-28)
-----------------------------------
-- Your own chocobo walks with you, and you can ride it by talking to it.
-- Built on top of Phoenix's era Chocobo Raising (scripts/globals/hobbies/chocobo_raising): it only READS your
-- chocobo from it (name, color, stage) and never changes raising, the trainers, the cards or the whistle.
-- Idea and the first follow / ride code: Dallan (his single-player chocobo system, adapted here).
--
-- Which chocobo comes along:
--  * Your registered chocobo (raised, retired, its VCS Registration Card registered at the stables: the one your
--    Chocobo Whistle calls). Adult, in its own color. Talk to it to ride it (level 20, Chocobo License, a place
--    where chocobos are allowed, no monster after you: the whistle's own rules, and the ride lasts as long as a
--    whistle ride). You need the whistle in your bags, but riding this way uses none of its charges.
--  * The chocobo you are raising at a stable right now (chick, adolescent or adult). It walks with you, but it
--    cannot be ridden until it is registered, as in the era game.
--
-- Command (players). Not !chocobo: that is LSB's GM command that registers a chocobo look (it would replace yours).
--   !choco          call your chocobo, or send it home if it is already out (registered one first)
--   !choco ride     call your registered chocobo        !choco stable   call the one you are raising
--   !choco home     send it home                        !choco looks    show the chick / adolescent models
-- Talking to it: Ride / Wait here (Follow me) / Send it home.
--
-- Where: towns and the open field. Not in dungeons, battlefields, instances or Dynamis (it waits at home and comes
-- back when you leave). It hides while you ride (any chocobo) and comes back beside you when you get off.
-- It stays called across zoning and logging out (char var [Choco]Out) until you send it home.
--
-- Names: a registered chocobo's name is only on its card, so it is saved when you register the card (char vars
-- [Choco]Name1 / [Choco]Name2, index into xi.chocoboNames + 1). One registered before this file shows as "Chocobo";
-- register the card again (250 gil) to give it its name.
--
-- NOT CHECKED IN GAME YET: the chick / adolescent model ids (MODEL below, Dallan's 1997-2002; check with !choco
-- looks) and the follow spot behind you. Lua only: no rebuild, a server restart is enough.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/hobbies/chocobo_raising/whistle')
require('scripts/globals/hobbies/chocobo_raising/names')
pcall(require, 'modules/custom/lua/nav_guard')
-----------------------------------
local m = Module:new('chocobo_companion')

local ENABLED   = true
local TICK_MS   = 500  -- follow check
local START_AT  = 3.0  -- yalms from you before it starts to walk after you
local BEHIND    = 1.8  -- yalms behind you where it walks to
local JUMP_AT   = 35   -- further than this (or out of sight): it is put next to you
local MENU_ROOM = 125

local VAR_OUT   = '[Choco]Out'   -- 0 home, 1 registered chocobo, 2 the one at the stable
local VAR_WAIT  = '[Choco]Wait'  -- local var on the player: 1 = it waits where it is
local VAR_NAME1 = '[Choco]Name1'
local VAR_NAME2 = '[Choco]Name2'

local OUT_NONE, OUT_RIDE, OUT_STABLE = 0, 1, 2

local stage = xi.chocoboRaising.stage

-- Adult looks by color (xi.chocoboRaising.color: 0 yellow, 1 black, 2 blue, 3 red, 4 green); type 7 = chocobo.
local ADULT_LOOK =
{
    [0] = '0x0700200000000000000000000000000000000000',
    [1] = '0x0700210000000000000000000000000000000000',
    [2] = '0x0700220000000000000000000000000000000000',
    [3] = '0x0700230000000000000000000000000000000000',
    [4] = '0x0700240000000000000000000000000000000000',
}

-- Model ids from Dallan's system (not checked in game yet: !choco looks).
local MODEL =
{
    chick = 1997,
    teen  = { [0] = 1998, [1] = 1999, [2] = 2000, [3] = 2001, [4] = 2002 },
}

local NO_ZONE = bit.bor(xi.zoneType.DUNGEON, xi.zoneType.INSTANCED, xi.zoneType.DYNAMIS)

-- [zoneId][charId] = { id = npc id, key = look .. name }  (dynamic NPCs are kept and shown again, not made anew)
local npcs   = {}
-- [charId] = number: a new call stops the old follow loop
local gen    = {}
local serial = 0

-----------------------------------
-- Helpers
-----------------------------------
local function sys(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function say(player, who, text)
    player:printToPlayer(text, xi.msg.channel.NS_SAY, who)
end

local function sendMenu(player, menu)
    player:timer(50, function(p)
        p:customMenu(menu)
    end)
end

local function isBot(player)
    if player:getCharVar('[Bot]Started') ~= 0 then
        return true
    end

    return BotIsBot ~= nil and BotIsBot(player:getID()) and true or false
end

local function nameFromIndexes(i1, i2)
    local first = i1 > 0 and xi.chocoboNames and xi.chocoboNames[i1 - 1] or nil
    local last  = i2 > 0 and xi.chocoboNames and xi.chocoboNames[i2 - 1] or nil
    return first, last
end

-- An NPC name has little room: "First Last" when it fits, else the first name.
local function shortName(first, last, fallback)
    first = first ~= '' and first or nil
    last  = last ~= '' and last or nil
    if first and last and #first + #last + 1 <= 15 then
        return first .. ' ' .. last
    end

    return first or last or fallback
end

local function nameIndex(word)
    if not xi.chocoboNames or not word or word == '' then
        return 0
    end

    for idx, name in pairs(xi.chocoboNames) do
        if name == word then
            return idx + 1
        end
    end

    return 0
end

-- The trainer and XIFO stable must update the same companion name. A VCS
-- card may contain a single joined name. Resolve it against the game's menu.
xi.chocoCompanion = xi.chocoCompanion or {}
xi.chocoCompanion.rememberName = function(player, first, last)
    if first and not last then
        local joined = first
        first, last = string.match(joined, '^(%S+)%s+(%S+)$')
        if not first then
            first = joined
            for split = 1, #joined - 1 do
                local left  = joined:sub(1, split)
                local right = joined:sub(split + 1)
                if nameIndex(left) > 0 and nameIndex(right) > 0 then
                    first, last = left, right
                    break
                end
            end
        end
    end

    player:setCharVar(VAR_NAME1, nameIndex(first))
    player:setCharVar(VAR_NAME2, nameIndex(last))
end

-- The chocobo the player has for this kind, or nil and why not.
local function chocoboFor(player, kind)
    if kind == OUT_RIDE then
        local field = player:getFieldChocobo()
        if not field then
            return nil, 'You have no registered chocobo yet. Raise one, then register its VCS Registration Card at a stable.'
        end

        local first, last = nameFromIndexes(player:getCharVar(VAR_NAME1), player:getCharVar(VAR_NAME2))
        return
        {
            kind     = OUT_RIDE,
            name     = shortName(first or '', last or '', 'Chocobo'),
            look     = ADULT_LOOK[field.color] or ADULT_LOOK[0],
            adult    = true,
            rideable = true,
        }
    end

    local info = player:getChocoboRaisingInfo()
    if not info or not info.stage then
        return nil, 'You are not raising a chocobo right now.'
    end

    if info.stage == stage.EGG then
        return nil, 'Your chocobo has not hatched yet. It is still an egg at the stable!'
    end

    local color = info.color or 0
    local look, adult, fallback
    if info.stage == stage.CHICK then
        look, fallback = MODEL.chick, 'Chocobo Chick'
    elseif info.stage == stage.ADOLESCENT then
        look, fallback = MODEL.teen[color] or MODEL.teen[0], 'Young Chocobo'
    else
        look, adult, fallback = ADULT_LOOK[color] or ADULT_LOOK[0], true, 'Chocobo'
    end

    return
    {
        kind     = OUT_STABLE,
        name     = shortName(info.first_name or '', info.last_name or '', fallback),
        look     = look,
        adult    = adult or false,
        rideable = false,
    }
end

-- nil when it may come here, or the reason it waits at home.
local function placeProblem(player)
    local zone = player:getZone()
    if not zone then
        return 'here'
    end

    if bit.band(zone:getTypeMask(), NO_ZONE) ~= 0 then
        return 'dungeon'
    end

    if player:getBattlefield() ~= nil then
        return 'battlefield'
    end

    return nil
end

local function behind(player, dist)
    local p   = player:getPos()
    local rad = (p.rot or 0) * 2 * math.pi / 256
    -- the facing direction is (cos, -sin) in x/z; behind and a little to the side
    local x   = p.x - math.cos(rad) * dist + math.sin(rad) * 0.6
    local z   = p.z + math.sin(rad) * dist + math.cos(rad) * 0.6
    return x, p.y, z
end

local function putBeside(npc, player)
    local x, y, z = behind(player, BEHIND)
    local rot     = player:getPos().rot or 0
    if xi.navguard then
        xi.navguard.setPos(npc, x, y, z, rot, nil, player:getPos())
    else
        npc:setPos(x, y, z, rot)
    end
end

local function hide(npc)
    if npc and npc:getStatus() ~= xi.status.DISAPPEAR then
        npc:clearPath()
        npc:setStatus(xi.status.DISAPPEAR)
    end
end

local function currentNpc(player)
    local list = npcs[player:getZoneID()]
    local rec  = list and list[player:getID()]
    return rec and GetNPCByID(rec.id) or nil
end

-----------------------------------
-- Talking to it
-----------------------------------
local stopFollow -- forward
local onChocobo   -- forward

local function ride(player, npc)
    local who = npc:getPacketName()
    if npc:getLocalVar('rideable') ~= 1 then
        say(player, who, 'Kweh?')
        sys(player, 'Only your registered chocobo can carry you. Retire this one when it is grown and register its card at a stable.')
        return
    end

    if not player:canUseMisc(xi.zoneMisc.MOUNT) then
        sys(player, 'You cannot ride a chocobo here.')
    elseif player:getMainLvl() < 20 then
        sys(player, 'You need to be at least level 20 to ride your chocobo.')
    elseif not player:hasKeyItem(xi.keyItem.CHOCOBO_LICENSE) then
        sys(player, 'You need a Chocobo License to ride.')
    elseif player:hasEnmity() then
        sys(player, 'You cannot get on while monsters are after you.')
    elseif not player:hasItem(xi.item.CHOCOBO_WHISTLE) then
        sys(player, 'Your chocobo only answers to its Chocobo Whistle. Carry the whistle to ride.')
    elseif player:hasStatusEffect(xi.effect.MOUNTED) then
        sys(player, 'You are already riding.')
    else
        local r = xi.chocoboRaising.whistle.ride(player)
        if not r then
            sys(player, 'You have no registered chocobo.')
            return
        end

        hide(npc) -- you are on it now; it comes back beside you when you get off
        player:addStatusEffect(xi.effect.MOUNTED,
        {
            power    = xi.mount.CHOCOBO,
            duration = r.seconds,
            origin   = player,
            subPower = xi.chocoboRaising.personalChocoboFlag,
            silent   = true,
        })
    end
end

onChocobo = function(player, npc)
    local who = npc:getPacketName()
    if npc:getLocalVar('ownerID') ~= player:getID() then
        say(player, who, 'Kweh...?')
        sys(player, 'This chocobo does not seem to know you.')
        return
    end

    if npc:getLocalVar('adult') ~= 1 then
        npc:independentAnimation(npc, 251, 4) -- little hearts
    end

    local waiting = player:getLocalVar(VAR_WAIT) == 1
    local options = {}
    if npc:getLocalVar('rideable') == 1 then
        table.insert(options, { 'Ride', function(p)
            ride(p, npc)
        end })
    end

    table.insert(options, { waiting and 'Follow me' or 'Wait here', function(p)
        p:setLocalVar(VAR_WAIT, waiting and 0 or 1)
        say(p, who, waiting and 'Kweh!' or 'Kweh.')
    end })
    table.insert(options, { 'Send it home', function(p)
        stopFollow(p, true)
    end })
    table.insert(options, { 'Never mind', function(p)
    end })

    sendMenu(player, { title = who .. ' looks at you happily.', options = options })
end

-----------------------------------
-- Following
-----------------------------------
-- The loop runs on the player (an NPC that is hidden may not get its timers run).
local function tick(owner, npcId, myGen, charId)
    if gen[charId] ~= myGen then
        return
    end

    local npc = GetNPCByID(npcId)
    if not npc then
        return
    end

    if owner:getZoneID() ~= npc:getZoneID() then
        hide(npc) -- zoned; zoning in calls it again
        return
    end

    local busy = owner:hasStatusEffect(xi.effect.MOUNTED) or owner:isInEvent() or not owner:isAlive()
    if busy then
        hide(npc)
    elseif npc:getStatus() == xi.status.DISAPPEAR then
        putBeside(npc, owner)
        npc:setStatus(xi.status.NORMAL)
    elseif owner:getLocalVar(VAR_WAIT) ~= 1 then
        local d = npc:checkDistance(owner)
        if d > JUMP_AT or math.abs(npc:getYPos() - owner:getYPos()) > 10 then
            npc:clearPath()
            putBeside(npc, owner)
        elseif d > START_AT then
            npc:setBaseSpeed(math.max(owner:getSpeed(), 25))
            local x, y, z = behind(owner, BEHIND)
            if xi.navguard then
                xi.navguard.pathTo(npc, x, y, z, xi.pathflag.RUN)
            else
                npc:pathTo(x, y, z, xi.pathflag.RUN)
            end
        elseif not npc:isFollowingPath() then
            local idle = npc:getLocalVar('idle') + 1
            npc:setLocalVar('idle', idle)
            if idle % 4 == 1 then
                npc:lookAt(owner:getPos())
            end

            -- now and then, when you stand still, a little sign of affection
            if npc:getLocalVar('adult') ~= 1 and math.random(1, 160) == 1 then
                npc:independentAnimation(npc, 251, 4)
            end
        end
    end

    owner:timer(TICK_MS, function(p)
        tick(p, npcId, myGen, charId)
    end)
end

local function spawnFor(player, kind, quiet)
    local choco, why = chocoboFor(player, kind)
    if not choco then
        if not quiet then
            sys(player, why)
        end

        return false
    end

    local problem = placeProblem(player)
    if problem then
        if not quiet then
            sys(player, choco.name .. ' will wait at home until you are back out in the open.')
        end

        player:setCharVar(VAR_OUT, kind) -- still called: it comes along when you leave
        return true
    end

    local zone   = player:getZone()
    local zoneId = player:getZoneID()
    local charId = player:getID()
    npcs[zoneId] = npcs[zoneId] or {}

    -- hide the one already out (in this zone) first
    local old = currentNpc(player)
    if old then
        hide(old)
    end

    local key = tostring(choco.look) .. '|' .. choco.name
    local rec = npcs[zoneId][charId]
    local npc = rec and rec.key == key and GetNPCByID(rec.id) or nil

    if not npc then
        serial = serial + 1
        local x, y, z = behind(player, BEHIND)
        npc = zone:insertDynamicEntity({
            objtype    = xi.objType.NPC,
            name       = 'ChocoCompanion' .. serial,
            packetName = choco.name,
            look       = choco.look,
            x          = x,
            y          = y,
            z          = z,
            rotation   = player:getPos().rot or 0,
            widescan   = 0,
            onTrigger  = function(p, n)
                onChocobo(p, n)
            end,
        })
        if not npc then
            sys(player, 'Your chocobo could not come here (no room for it in this area).')
            return false
        end

        npc:initNpcAi() -- lets it walk (pathTo)
        npcs[zoneId][charId] = { id = npc:getID(), key = key }
    end

    npc:setLocalVar('ownerID', charId)
    npc:setLocalVar('rideable', choco.rideable and 1 or 0)
    npc:setLocalVar('adult', choco.adult and 1 or 0)
    putBeside(npc, player)
    npc:setStatus(xi.status.NORMAL)

    player:setCharVar(VAR_OUT, kind)
    player:setLocalVar(VAR_WAIT, 0)

    gen[charId] = (gen[charId] or 0) + 1
    local myGen = gen[charId]
    local npcId = npc:getID()
    player:timer(TICK_MS, function(p)
        tick(p, npcId, myGen, charId)
    end)

    if not quiet then
        say(player, choco.name, 'Kweh!')
        sys(player, choco.rideable and (choco.name .. ' comes running. Talk to it to ride.') or (choco.name .. ' comes running to walk with you.'))
    end

    return true
end

stopFollow = function(player, tell)
    local npc = currentNpc(player)
    gen[player:getID()] = (gen[player:getID()] or 0) + 1
    if npc then
        hide(npc)
    end

    player:setCharVar(VAR_OUT, OUT_NONE)
    player:setLocalVar(VAR_WAIT, 0)
    if tell then
        sys(player, 'Your chocobo trots back home.')
    end
end

-----------------------------------
-- !choco looks: the chick and adolescent models in a row for 60 s, to check them in game
-----------------------------------
local function showLooks(player)
    local zone = player:getZone()
    if not zone then
        return
    end

    local list =
    {
        { MODEL.chick, 'Chick 1997' },
        { MODEL.teen[0], 'Teen yellow' },
        { MODEL.teen[1], 'Teen black' },
        { MODEL.teen[2], 'Teen blue' },
        { MODEL.teen[3], 'Teen red' },
        { MODEL.teen[4], 'Teen green' },
    }

    local p   = player:getPos()
    local rad = (p.rot or 0) * 2 * math.pi / 256
    for i, entry in ipairs(list) do
        serial = serial + 1
        local side = (i - 3.5) * 1.6
        local npc = zone:insertDynamicEntity({
            objtype    = xi.objType.NPC,
            name       = 'ChocoLook' .. serial,
            packetName = entry[2],
            look       = entry[1],
            x          = p.x + math.cos(rad) * 4 + math.sin(rad) * side,
            y          = p.y,
            z          = p.z - math.sin(rad) * 4 + math.cos(rad) * side,
            rotation   = ((p.rot or 0) + 128) % 256,
        })
        if npc then
            npc:setStatus(xi.status.NORMAL)
            local id = npc:getID()
            player:timer(60000, function()
                local n = GetNPCByID(id)
                if n then
                    n:setStatus(xi.status.DISAPPEAR)
                end
            end)
        end
    end

    sys(player, 'Six chocobo models in front of you for 60 seconds. Tell the team which ones look wrong (and how).')
end

-----------------------------------
-- !choco
-----------------------------------
local cmd = {}
cmd.cmdprops = { permission = 0, parameters = 's' }

cmd.onTrigger = function(player, action)
    local raising = xi.settings.main.ENABLE_CHOCOBO_RAISING
    if not ENABLED or not raising or raising == 0 then
        sys(player, 'The chocobo companion is turned off.')
        return
    end

    action = string.lower(action or '')

    if action == 'home' or action == 'off' or action == 'dismiss' then
        stopFollow(player, true)
    elseif action == 'ride' then
        spawnFor(player, OUT_RIDE)
    elseif action == 'stable' or action == 'chick' then
        spawnFor(player, OUT_STABLE)
    elseif action == 'looks' then
        showLooks(player)
    elseif action == '' then
        if player:getCharVar(VAR_OUT) ~= OUT_NONE then
            stopFollow(player, true)
        elseif player:getFieldChocobo() then
            spawnFor(player, OUT_RIDE)
        elseif chocoboFor(player, OUT_STABLE) then
            spawnFor(player, OUT_STABLE)
        else
            sys(player, 'You have no chocobo to call. Raise one at a stable (Hantileon, Zopago or Pulonono) first.')
        end
    else
        sys(player, '!choco (call / send home) | !choco ride | !choco stable | !choco home | !choco looks')
    end
end

xi.module.registerCommand('choco', cmd)

-----------------------------------
-- Hooks
-----------------------------------
-- It comes along when you zone in or log in, if it was called.
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if not ENABLED or isBot(player) then
        return result
    end

    local kind = player:getCharVar(VAR_OUT)
    if kind ~= OUT_NONE then
        player:timer(2000, function(p)
            if p:getCharVar(VAR_OUT) == kind and not spawnFor(p, kind, true) then
                -- that chocobo is gone (retired, or a new one registered elsewhere): back home
                p:setCharVar(VAR_OUT, OUT_NONE)
            end
        end)
    end

    return result
end)

-- Logging out leaves no player to run the follow loop: hide a chocobo whose owner is gone or in another area.
m:addOverride('xi.server.onTimeServerTick', function()
    super()

    for zoneId, list in pairs(npcs) do
        for charId, rec in pairs(list) do
            local npc = GetNPCByID(rec.id)
            if npc and npc:getStatus() ~= xi.status.DISAPPEAR then
                local owner = GetPlayerByID(charId)
                if not owner or owner:getZoneID() ~= zoneId then
                    hide(npc)
                end
            end
        end
    end
end)

-- Keep the registered chocobo's name: it is only on the card, read when the card is registered.
m:addOverride('xi.chocoboRaising.whistle.onEventFinish', function(player, csid, option)
    local whistle = xi.chocoboRaising.whistle
    local events  = whistle.events[player:getZoneID()]
    local cardName
    if events and csid == events.card and option == whistle.option.REGISTER then
        local trade = player:getTrade()
        for slot = 0, 7 do
            local item = trade and trade:getItem(slot)
            if item and item:getID() == xi.item.VCS_REGISTRATION_CARD then
                cardName = item:getExData().name
                break
            end
        end
    end

    local gilBefore = player:getGil()
    local result    = super(player, csid, option)

    if cardName and player:getGil() <= gilBefore - whistle.registrationPrice then
        xi.chocoCompanion.rememberName(player, cardName)
    end

    return result
end)

return m
