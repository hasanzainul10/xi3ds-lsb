-----------------------------------
-- Squadmates V2 (2026-12-11, Gambits on bot bodies B): a squad mate's WS gear set on its body
--
-- The WS gear set of a card (Gambits, the weapon skill section; squad_wsset.lua: char vars on the player,
-- SQUAD_WSX_<card id>_<job>_<slot>) is worn by the body the way a player wears one: the pieces are really put on right
-- before the weapon skill and the outfit is put back once its damage is done. A Classic squad mate gets the same
-- set's modifiers swapped in by the map server (squad_wsset.h); a body is a character, so it changes gear.
--   * where the pieces come from: what the body carries. At bag levels 1-2 the kit issues them together with the outfit
--     (squad_recruit_kit.lua K.outfit), at level 3 they are in its bags when they were in the mate's bag.
--   * when: the gambit engine calls xi.v2.wsset.before right before the body's weapon skill (gambit_char_controller.cpp
--     CharHost::WeaponSkill), .after when the weapon skill was refused there; the WEAPONSKILL_USE listener calls .after
--     once the damage is done; bots.lua's think calls .tick, which takes it off after HOLD_SECONDS at the latest (a
--     weapon skill that was interrupted).
--   * what: armor and accessories only (slots 4-15, as for a mate); a piece it cannot wear now (job, level) or does not
--     carry is left out and that slot keeps its outfit piece. A piece it does not carry at all is named to its player
--     once per stay.
-- The set is read under the bot's settings id (xi.v2.member.settingsId): a mate-body's card, or an invited bot's own
-- character id (owner 12-11: invited bots have the same Gambits functions as a mate-body; the editor offers it with the
-- server capability botsec1). An invited bot is issued nothing: it wears what it carries. A bot nobody gave a set has
-- none, so nothing changes for it. Only bots: the player's own character (!gambits) is never dressed by the server.
-----------------------------------
require('modules/custom/v2/member')
pcall(require, 'modules/custom/v2/gearswap') -- (2026-12-14, gear swaps stage 3: the layers; see WS.tick)

xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.wsset = xi.v2.wsset or {}
local WS = xi.v2.wsset

WS.FIRST_SLOT, WS.LAST_SLOT = 4, 15
WS.HOLD_SECONDS = 4 -- the longest a set stays on when its weapon skill never finished
WS.LISTENER = 'V2_WSSET_BACK'

local worn = {} -- [bot id] = { at = os.time(), back = { [slot] = the outfit piece (0: none) } }
local told = {} -- [bot id .. ':' .. item id] = true: its player was told it does not carry this piece

local function leaderOf(bot)
    local id = bot:getLocalVar('GAMBIT_LEADER')
    if id == 0 or id == bot:getID() or (type(BotIsBot) == 'function' and BotIsBot(id)) or type(GetPlayerByID) ~= 'function' then
        return nil
    end

    return GetPlayerByID(id)
end

-- the container of a copy it carries that is not worn, or nil
local function carried(bot, itemId)
    local ok, items = pcall(bot.findItems, bot, itemId)
    for _, it in ipairs((ok and type(items) == 'table') and items or {}) do
        local okL, loc, state = pcall(function()
            return it:getLocationID(), it:state()
        end)

        if okL and state ~= (xi.itemState and xi.itemState.EQUIPPED) then
            return loc
        end
    end

    return nil
end

local function itemName(itemId)
    local ok, name = pcall(function()
        return GetReadOnlyItem(itemId):getName()
    end)

    return (ok and name) and string.gsub(tostring(name), '_', ' ') or tostring(itemId)
end

-- the stored set for this body: { [slot] = item id }, empty for anyone else
function WS.setOf(bot, leader)
    local okW, W = pcall(require, 'modules/custom/lua/squad_wsset')
    if not okW or type(W) ~= 'table' or type(W.get) ~= 'function' then
        return {}
    end

    local id = xi.v2.member.settingsId(bot, leader)
    return W.get(leader, id, bot:getMainJob())
end

-- right before its weapon skill: the set's pieces on, the outfit pieces they replace remembered
function WS.before(bot, _)
    if type(BotIsBot) ~= 'function' or not BotIsBot(bot:getID()) then
        return
    end

    WS.after(bot) -- (never stacked: a set still on from before comes off first)
    local leader = leaderOf(bot)
    if leader == nil then
        return
    end

    local set = WS.setOf(bot, leader)
    if next(set) == nil then
        return
    end

    local back = {}
    for slot = WS.FIRST_SLOT, WS.LAST_SLOT do
        local want = set[slot]
        local prev = bot:getEquipID(slot)
        if want ~= nil and want ~= prev then
            local okE, may = pcall(bot.canEquipItem, bot, want, true)
            local loc = (okE and may) and carried(bot, want) or nil
            if loc ~= nil then
                pcall(bot.equipItem, bot, want, loc, slot)
                if bot:getEquipID(slot) == want then
                    back[slot] = prev
                end
            elseif okE and may and (tonumber(bot:getItemCount(want)) or 0) == 0 then
                local key = bot:getID() .. ':' .. want
                if not told[key] then
                    told[key] = true
                    pcall(leader.printToPlayer, leader, string.format('%s does not carry %s of its WS gear set: that slot keeps its outfit.',
                        bot:getName(), itemName(want)), xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3 or 0)
                end
            end
        end
    end

    if next(back) == nil then
        return
    end

    worn[bot:getID()] = { at = os.time(), back = back }
    pcall(function()
        bot:removeListener(WS.LISTENER)
        bot:addListener('WEAPONSKILL_USE', WS.LISTENER, function(b)
            WS.after(b)
        end)
    end)
end

-- the outfit back on (its weapon skill's damage is done, or it was refused): true when a set was on
function WS.after(bot)
    local id = bot:getID()
    local r = worn[id]
    if r == nil then
        return false
    end

    worn[id] = nil
    for slot = WS.LAST_SLOT, WS.FIRST_SLOT, -1 do
        local prev = r.back[slot]
        if prev ~= nil then
            if prev == 0 then
                pcall(bot.unequipItem, bot, slot)
            else
                local loc = carried(bot, prev)
                if loc ~= nil then
                    pcall(bot.equipItem, bot, prev, loc, slot)
                end
            end
        end
    end

    return true
end

-- every think (bots.lua): a set still on after HOLD_SECONDS comes off (its weapon skill was interrupted)
function WS.tick(bot)
    local r = worn[bot:getID()]
    if r ~= nil and os.time() - r.at >= WS.HOLD_SECONDS then
        WS.after(bot)
    end

    -- (2026-12-14, gear swaps stage 3) a squad mate's body: a rule's gear set comes off when its action is over, and its
    -- mode's set (Fighting, Idle, Resting) goes on when the mode changes: modules/custom/v2/gearswap.lua
    local swap = rawget(xi.v2, 'gearswap')
    if type(swap) == 'table' and type(swap.tick) == 'function' then
        local okS, whyS = pcall(swap.tick, bot)
        if not okS then
            print('[gearswap] tick: ' .. tostring(whyS))
        end
    end
end

-- true while a set is on (tests, and the kit: it does not redress a body in the middle of its weapon skill)
function WS.wearing(bot)
    return worn[bot:getID()] ~= nil
end

-- a new stay: the pieces it did not carry are named again
function WS.forget(botId)
    worn[botId] = nil
    for key in pairs(told) do
        if string.match(key, '^(%d+):') == tostring(botId) then
            told[key] = nil
        end
    end
end

return WS
