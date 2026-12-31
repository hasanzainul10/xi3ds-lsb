-----------------------------------
-- ID: 6536
-- Item: New Year's Pouch
-- Holds the gil Chacharoon wrapped in it (XI: Forever Offline, modules/custom/lua/new_year_towns.lua: the amount is
-- in the first four exdata bytes, the maker's name is the signature). Retail 2018 on: the maker can't open it; any
-- other character who opens it gets the gil.
-----------------------------------
---@type TItem
local itemObject = {}

local function amount(item)
    local ok, raw = pcall(function()
        return item:getExDataRaw()
    end)
    if not ok or type(raw) ~= 'table' then
        return 0
    end

    return (raw[0] or 0) + (raw[1] or 0) * 256 + (raw[2] or 0) * 65536 + (raw[3] or 0) * 16777216
end

itemObject.onItemCheck = function(target, item, caster)
    local okSig, signature = pcall(function()
        return item:getSignature()
    end)
    if okSig and signature ~= nil and signature ~= '' and signature == target:getName() then
        return xi.msg.basic.ITEM_UNABLE_TO_USE
    end

    if amount(item) <= 0 then
        return xi.msg.basic.ITEM_UNABLE_TO_USE
    end

    return 0
end

itemObject.onItemUse = function(target, user, item, action)
    local gil = amount(item)
    target:addGil(gil)
    target:printToPlayer(string.format('You open the New Year\'s Pouch: %d gil! Happy New Year!', gil), xi.msg.channel.SYSTEM_3)
end

return itemObject
