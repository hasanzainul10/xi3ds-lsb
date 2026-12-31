-----------------------------------
-- Crafting torques from high-level battlefields (XI: Forever Offline, 2026-12-12; suggested by Pochy, placed by Hurami:
-- "make them all rare drops on BCNMs ... 5% is perfect")
--
-- The eight crafting torques (+2 to their craft, level 70) and the Fisher's Torque (+2 fishing; level 75 in this
-- world: house_rules.py and fishers_torque.py in the kit) came from treasure caskets on retail, long after the era.
-- Here each one is a 5% drop from one fight that fits its craft. A fight gets one more loot group (95% nothing, 5% the
-- torque), so nothing it already gives changes. The torques are Rare and Exclusive: they go to the treasure pool as
-- any other drop of the fight.
-- Loaded from custom/late (the last line of modules/init.txt), after every module that changes these fights.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('crafting_torques')

local CHANCE = 500 -- of 10000: 5%

-- { battlefield (xi.battlefield.id), torque (xi.item) }
local PLACES =
{
    { 'COME_INTO_MY_PARLOR',     'WEAVERS_TORQUE'     }, -- Qu'Bia Arena, 30 seals: spiders (silk)
    { 'E_VASE_IVE_ACTION',       'ALCHEMISTS_TORQUE'  }, -- Qu'Bia Arena, 30 seals: magic pots
    { 'CACTUAR_SUAVE',           'CARVERS_TORQUE'     }, -- Chamber of Oracles, 30 seals: cactuars
    { 'SCARLET_KING',            'GOLDSMITHS_TORQUE'  }, -- Chamber of Oracles, 30 seals: Purson
    { 'COMPLIMENTS_TO_THE_CHEF', 'CULINARIANS_TORQUE' }, -- Talacca Cove, Secret Imperial Order
    { 'HOLY_COW',                'TANNERS_TORQUE'     }, -- Bearclaw Pinnacle ENM: Apis (hide)
    { 'SHELL_WE_DANCE',          'BONEWORKERS_TORQUE' }, -- Boneyard Gully ENM: shells
    { 'BIONIC_BUG',              'SMITHYS_TORQUE'     }, -- Mine Shaft 2716 ENM
    { 'HAPPY_CASTER',            'FISHERS_TORQUE'     }, -- Navukgo Execution Chamber, Secret Imperial Order
}

xi.craftingTorques = xi.craftingTorques or {}

-- Adds the torque's loot group to one fight. Returns 'added', 'there' (already has it) or nil with a reason.
function xi.craftingTorques.place(battlefieldName, itemName)
    local battlefieldId = xi.battlefield.id[battlefieldName]
    local itemId        = xi.item[itemName]
    if battlefieldId == nil or itemId == nil then
        return nil, 'unknown name'
    end

    local content = xi.battlefield.contents[battlefieldId]
    if content == nil or type(content.loot) ~= 'table' then
        return nil, 'the fight is not loaded'
    end

    for _, group in ipairs(content.loot) do
        for _, entry in pairs(group) do
            if type(entry) == 'table' and entry.itemId == itemId then
                return 'there'
            end
        end
    end

    content.loot[#content.loot + 1] =
    {
        { itemId = xi.item.NONE, weight = 10000 - CHANCE },
        { itemId = itemId,       weight = CHANCE },
    }

    return 'added'
end

m:addOverride('xi.server.onServerStart', function()
    super()

    local added, missing = 0, {}
    for _, row in ipairs(PLACES) do
        local ok, result, why = pcall(xi.craftingTorques.place, row[1], row[2])
        if ok and result ~= nil then
            added = added + (result == 'added' and 1 or 0)
        else
            missing[#missing + 1] = row[1] .. ' (' .. tostring(ok and why or result) .. ')'
        end
    end

    print(string.format('[crafting_torques] %d of %d fights drop their torque (5%%)%s', added, #PLACES,
        #missing > 0 and ('; left out: ' .. table.concat(missing, ', ')) or ''))
end)

return m
