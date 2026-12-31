-----------------------------------
-- XI: Forever Offline (2026-12-08, Hurami: "I accidentally put on give all gear for my squads, I turned it off but
-- it's still unlocked"): !squadgearfix
-- With RULES > Squad "Squad gets all gear" on, squad mates may wear and show (lockstyle) any era piece, given or not.
-- Turning the switch off stops new picks, but what the mates already wear stays on them. This takes off every piece a
-- mate wears or shows that was never given to the squad (!squad give), so the squad is back to "given gear only".
--   !squadgearfix         lists what would come off
--   !squadgearfix yes     takes it off (call the squad again to see it)
-- Does nothing while "Squad gets all gear" is on, or on bag-gear worlds (level 3: mates wear what is in their own bag).
-- Gear given to the squad, starter gear and the hidden "starter gear given" marker (slot 255) are never touched.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = {} -- (a plain table: this file overrides nothing, and a Module:new with no overrides logs "No overrides declared" as an error at every server start)

local SLOTS = 15          -- equipment slots 0-15
local LOOK_SLOTS = { 0, 1, 2, 4, 5, 6, 7, 8 }

local function say(player, text)
    player:printToPlayer('[Squad] ' .. text, xi.msg.channel.SYSTEM_3)
end

local function itemName(itemId)
    if type(GetSquadItemInfo) == 'function' then
        local ok, info = pcall(GetSquadItemInfo, itemId)
        if ok and type(info) == 'table' and info.name then
            return info.name
        end
    end

    return 'item ' .. tostring(itemId)
end

local function blocked(player)
    if type(GetSquad) ~= 'function' or type(GetSquadUnlocks) ~= 'function' or type(SetSquadEquip) ~= 'function' then
        return 'the squad module is not loaded'
    end

    if type(squadAllGear) == 'function' then
        local ok, on = pcall(squadAllGear)
        if ok and on then
            return '"Squad gets all gear" is still on (RULES > Squad): switch it off and press PLAY first'
        end
    end

    local squad = xi and xi.squad or nil
    if squad and type(squad.bagGear) == 'table' and type(squad.bagGear.on) == 'function' then
        local ok, on = pcall(squad.bagGear.on, player)
        if ok and on then
            return 'your world uses bag gear (mates wear what is in their own bags), so there is nothing to take off'
        end
    end

    return nil
end

-- { { mate, kind = 'wear' | 'look', job, slot, item } ... } for everything not given to the squad
local function findStray(player)
    local unlocks = GetSquadUnlocks(player:getID()) or {}
    local out = {}
    for _, mate in pairs(GetSquad(player:getID()) or {}) do
        for job, slots in pairs(mate.equip or {}) do
            if type(slots) == 'table' then
                for slot, itemId in pairs(slots) do
                    if slot >= 0 and slot <= SLOTS and itemId and itemId > 0 and not unlocks[itemId] then
                        out[#out + 1] = { mate = mate, kind = 'wear', job = job, slot = slot, item = itemId }
                    end
                end
            end
        end

        for _, slot in ipairs(LOOK_SLOTS) do
            local itemId = player:getCharVar(string.format('SQUAD_LS_%d_%d', mate.id, slot))
            if itemId > 0 and not unlocks[itemId] then
                out[#out + 1] = { mate = mate, kind = 'look', slot = slot, item = itemId }
            end
        end
    end

    return out
end

local command = {}
command.cmdprops = { permission = 0, parameters = 's' } -- every player, on their own squad

command.onTrigger = function(player, text)
    local why = blocked(player)
    if why then
        say(player, 'Nothing to do: ' .. why .. '.')
        return
    end

    local stray = findStray(player)
    if #stray == 0 then
        say(player, 'Your squad only wears and shows gear given to it. Nothing to take off.')
        return
    end

    local apply = string.lower(string.match(text or '', '^%s*(%S*)') or '') == 'yes'
    if not apply then
        local shown = {}
        for i = 1, math.min(8, #stray) do
            local s = stray[i]
            shown[i] = string.format('%s: %s%s', s.mate.name, itemName(s.item), s.kind == 'look' and ' (look)' or '')
        end

        say(player, string.format('%d piece(s) your squad wears or shows were never given to it: %s%s', #stray,
            table.concat(shown, ', '), #stray > 8 and ' ...' or ''))
        say(player, 'Type !squadgearfix yes to take them off (given gear stays). Then call your squad again.')
        return
    end

    local done = 0
    for _, s in ipairs(stray) do
        local ok = pcall(function()
            if s.kind == 'wear' then
                SetSquadEquip(s.mate.id, s.job, s.slot, 0)
            else
                player:setCharVar(string.format('SQUAD_LS_%d_%d', s.mate.id, s.slot), 0)
            end
        end)
        if ok then
            done = done + 1
        end
    end

    say(player, string.format('Took off %d piece(s) that were never given to your squad. Call your squad again to see it.', done))
end

xi.module.registerCommand('squadgearfix', command)

return m
