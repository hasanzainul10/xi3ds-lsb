-- Run with LuaJIT from the server root. No server or database.
local checks = 0
local function check(condition, label)
    assert(condition, label)
    checks = checks + 1
end

package.loaded['modules/module_utils'] = true
Module =
{
    new = function()
        return { addOverride = function() end }
    end,
}
xi =
{
    weather = { HOT_SPELL = 1 },
    objType = { PC = 1, TRUST = 2 },
    petId = { WYVERN = 3 },
    module = { registerCommand = function() end },
}
local card, ownerId = 72, 12
xi.recruits =
{
    mateOf = function(id)
        return id == 16000001 and card or nil
    end,
    ownerOf = function(id)
        return id == 16000001 and ownerId or nil
    end,
}
dofile('modules/custom/v2/member.lua')
dofile('modules/custom/lua/wyvern_looks.lua')
local vars = { ['[Wyv]C72'] = 4, ['[Wyv]N72'] = 21, ['[Wyv]C0'] = 7 }
local player, body, pet = {}, {}, {}
function player:getID()
    return 12
end

function player:getCharVar(key)
    return vars[key] or 0
end

function player:setCharVar(key, value)
    vars[key] = value
end

function player:getPartyWithTrusts()
    return { self, body }
end

function player:getWeather()
    return 1
end

function player:getPet()
    return nil
end

function body:getID()
    return 16000001
end

function body:getObjType()
    return xi.objType.PC
end

function body:getPet()
    return pet
end

function pet:getPetID()
    return xi.petId.WYVERN
end

function GetPlayerByID(id)
    return id == 12 and player or nil
end

xi.xifoWyverns.count(player)
check(vars['[Wyv]K1'] == 1, 'an owned V2 wyvern counts towards its owner weather unlock')
local look = SquadWyvernLook(body:getID())
check(look.colour == 4 and look.nameId == 21, 'V2 reads the card on the owner')
vars['[Wyv]C72'] = 3
check(SquadWyvernLook(body:getID()).colour == 3, 'a recall reads the current selection')
check(SquadWyvernLook(player:getID()) == nil, 'a human keeps the normal path')
check(SquadWyvernLook(16000002) == nil, 'a free bot has no squad look')
ownerId = 99
xi.xifoWyverns.count(player)
check(vars['[Wyv]K1'] == 1, 'another player body does not count')
check(SquadWyvernLook(body:getID()) == nil, 'absent owner')
ownerId, card = 12, 0
check(SquadWyvernLook(body:getID()) == nil, 'a missing card never borrows slot zero')
xi.v2.member = nil
check(SquadWyvernLook(body:getID()) == nil, 'an older server can omit the member service')
print(string.format('V2 wyvern checks passed: %d', checks))
