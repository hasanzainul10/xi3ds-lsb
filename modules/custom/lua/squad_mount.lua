-----------------------------------
-- Squad mates and mounts (XI: Forever Offline, 2026-11-30; Tetsu: "Having squad members run on foot behind a mount
-- looks kind of wacky ... squads dismissing when mounted and recalling when dismounted is more visually appealing")
--
-- When you get on a chocobo or a mount, the squad mates who are out wait (they leave the party), and when you get off
-- they come back by themselves, in their usual order and with no call timer. It works like the town wait: if you get
-- off in your Mog House, or in a town while the squad waits outside towns, they keep waiting and rejoin you when you
-- leave.
-- (2026-12-03, the user) This is now the choice !squad mount wait (char var SQUAD_MOUNT_WAIT = 1). By default the mates
-- ride along on chocobos (mounts.lua rideLoop) and nothing here happens.
-- (2026-12-12, Discord blitz) A mate that is out as a character waits too: it goes home and is called again. It comes back
-- in a town as well, where the characters follow you, unless you chose !squad town on (squad_town.lua).
-- With realistic travel nobody waits: they ride along (xi.squad.alwaysAlong).
-- Needs squad.lua (xi.squad.callMate and the rest, set at its end); without it nothing changes.
-----------------------------------
require('modules/module_utils')

local m = Module:new('squad_mount')

local riding = {} -- [player id] = { mate ids in their order, body = { [mate id] = true } }: who waits for you to get off
local BACK_AFTER_MS = 1500

local function ready()
    return xi.squad and type(xi.squad.callMate) == 'function' and type(xi.squad.squadTrusts) == 'function' and
        type(SquadDismissMate) == 'function'
end

local function wanted(target)
    return target ~= nil and target:isPC() and target:getCharVar('SQUAD_MOUNT_WAIT') == 1 and
        not xi.squad.alwaysAlong() and not (BotIsBot and BotIsBot(target:getID()))
end

local function onMount(player)
    local out = {}
    for _, trust in ipairs(xi.squad.squadTrusts(player) or {}) do
        local id = trust:getLocalVar('SQUAD_ID')
        if id > 0 and SquadDismissMate(trust) then
            out[id] = true
        end
    end

    local body = {}
    local recruits = rawget(xi, 'recruits')
    if xi.squad.bodies and type(recruits) == 'table' and type(recruits.dismissMate) == 'function' then
        local byId = {}
        for _, mate in ipairs(GetSquad(player:getID()) or {}) do
            byId[mate.id] = mate
        end

        for _, b in ipairs(xi.squad.bodies(player)) do
            if byId[b.mateId] and recruits.dismissMate(player, byId[b.mateId], 'mount') then
                out[b.mateId], body[b.mateId] = true, true
            end
        end
    end

    if next(out) == nil then
        return
    end

    -- in their usual order (the "call all" order), so they come back the same way
    local order = {}
    for _, mate in ipairs(xi.squad.orderedSquad(player, GetSquad(player:getID())) or {}) do
        if out[mate.id] then
            order[#order + 1] = mate.id
        end
    end

    order.body = body
    riding[player:getID()] = order

    -- not "seen out" any more: changing areas while you ride must not call them in the next area
    local seen = xi.squad.zoneOut and xi.squad.zoneOut[player:getID()]
    if seen then
        for id in pairs(out) do
            seen[id] = nil
        end
    end

    xi.squad.say(player, 'Your squad waits while you ride. They come back when you get off (!squad mount ride: they ride along).')
end

local function onDismount(player)
    local order = riding[player:getID()]
    riding[player:getID()] = nil
    if order == nil or #order == 0 then
        return
    end

    player:timer(BACK_AFTER_MS, function(entity)
        local list = {}
        local byId = {}
        for _, mate in ipairs(GetSquad(entity:getID()) or {}) do
            byId[mate.id] = mate
        end

        for _, id in ipairs(order) do
            if byId[id] then
                list[#list + 1] = byId[id]
            end
        end

        -- off in your Mog House, or in a town while the squad waits outside towns: they wait with the others
        local waitTown = entity:getCharVar('SQUAD_TOWN_FOLLOW') == 0 and type(squadInTown) == 'function' and squadInTown(entity)
        if entity:inMogHouse() or waitTown then
            local zoneOut = xi.squad.zoneOut
            if zoneOut then
                zoneOut[entity:getID()] = zoneOut[entity:getID()] or {}
                local seen = zoneOut[entity:getID()]
                for _, mate in ipairs(list) do
                    if entity:inMogHouse() or not order.body[mate.id] then
                        seen[mate.id] = os.time()
                    end
                end

                seen.mh = true
            end

            if entity:inMogHouse() then
                return
            end

            -- (in a town: only the characters come back now; with !squad town on chosen they wait outside too)
            local keepOut = xi.squad.townKeepsOut and xi.squad.townKeepsOut(entity)
            for i = #list, 1, -1 do
                if not order.body[list[i].id] then
                    table.remove(list, i)
                elseif keepOut then
                    xi.squad.townHold(entity, list[i].id)
                    table.remove(list, i)
                end
            end
        end

        for index, mate in ipairs(list) do
            entity:timer((index - 1) * (xi.squad.CALL_GAP_MS or 1500), function(e)
                if not e:inMogHouse() and not e:hasStatusEffect(xi.effect.MOUNTED) and not xi.squad.isSummoned(e, mate.id) then
                    xi.squad.callMate(e, mate)
                end
            end)
        end
    end)
end

m:addOverride('xi.effects.mounted.onEffectGain', function(target, effect)
    super(target, effect)
    if ready() and wanted(target) then
        local ok, err = pcall(onMount, target)
        if not ok then
            print('[squad_mount] ' .. tostring(err))
        end
    end
end)

m:addOverride('xi.effects.mounted.onEffectLose', function(target, effect)
    super(target, effect)
    if ready() and target ~= nil and target:isPC() then
        local ok, err = pcall(onDismount, target)
        if not ok then
            print('[squad_mount] ' .. tostring(err))
        end
    end
end)

return m
