-----------------------------------
-- Optional jobs (2026-12-26): artifact armour +1 from Limbus for Dancer, Scholar, Geomancer and Rune Fencer.
--
-- The owner: the +1 "from Limbus, as for the others".
--  * Materials. Apollyon and Temenos carry the materials of Dancer (Square of Filet Lace, Gold Stud) and Scholar (Square
--    of Brilliantine, Electrum Stud) as commented-out rows. With a switch on, the rows are put back into the loot groups
--    they sit in (optional_jobs_limbus_data.lua, made from those very rows). Geomancer uses the Scholar's materials and
--    Rune Fencer the Dancer's, so either switch opens all four.
--  * Sagheera (Port Jeuno) already knows the Dancer's and Scholar's trades. The Geomancer's and Rune Fencer's pieces are
--    new items her menu does not know, so their trade is handled here: the artifact piece, the two materials, the crafted
--    material and the Ancient Beastcoins she holds for you, as the Scholar's / Dancer's piece of the same slot asks. She
--    hands the +1 over at once (her wait is tied to that menu).
-----------------------------------
require('modules/module_utils')
-----------------------------------
local optionalJobs = require('modules/custom/lua/squad_optional_jobs')

local m = Module:new('optional_jobs_limbus')

xi = xi or {}
xi.optionalLimbus = xi.optionalLimbus or {}

local function anyOpen()
    return optionalJobs.open(xi.job.DNC) or optionalJobs.open(xi.job.GEO)
end

-----------------------------------
-- Materials
-----------------------------------
local function groupKey(group)
    local ids = {}
    for _, entry in ipairs(group) do
        if type(entry) == 'table' and entry.itemId ~= nil and entry.itemId ~= xi.item.NONE then
            ids[#ids + 1] = entry.itemId
        end
    end

    table.sort(ids)

    return table.concat(ids, ',')
end

local function dataKey(names)
    local ids = {}
    for _, name in ipairs(names) do
        ids[#ids + 1] = xi.item[name]
    end

    table.sort(ids)

    return table.concat(ids, ',')
end

-- Puts the rows back. Returns how many rows were added.
xi.optionalLimbus.openMaterials = function()
    local data  = require('modules/custom/lua/optional_jobs_limbus_data')
    local added = 0
    for name, groups in pairs(data) do
        local content = xi.battlefield.contents[xi.battlefield.id[name]]
        local wanted  = {}
        for _, group in ipairs(groups) do
            wanted[dataKey(group.items)] = group.add
        end

        for _, crate in pairs(content and content.loot or {}) do
            for _, group in ipairs(crate) do
                local add = type(group) == 'table' and wanted[groupKey(group)] or nil
                for _, row in ipairs(add or {}) do
                    group[#group + 1] = { itemId = xi.item[row[1]], weight = row[2] }
                    added = added + 1
                end
            end
        end
    end

    return added
end

m:addOverride('xi.server.onServerStart', function(...)
    local okStart, result = pcall(super, ...)
    if not okStart then
        print('[optional_jobs_limbus] an earlier server-start step failed: ' .. tostring(result))
        result = nil
    end

    if anyOpen() then
        local ok, added = pcall(xi.optionalLimbus.openMaterials)
        print(string.format('[optional_jobs_limbus] %s', ok and (added .. ' material rows opened in Apollyon and Temenos') or tostring(added)))
    end

    return result
end)

-----------------------------------
-- Sagheera: Geomancer and Rune Fencer
-----------------------------------
local LACE, GOLD, BRILLIANTINE, ELECTRUM = xi.item.SQUARE_OF_FILET_LACE, xi.item.GOLD_STUD, xi.item.SQUARE_OF_BRILLIANTINE, xi.item.ELECTRUM_STUD

-- { artifact piece, Temenos material, Apollyon material, crafted material }, Ancient Beastcoins, the +1
xi.optionalLimbus.TRADES =
{
    -- Geomancer: as the Scholar's piece of the same slot
    { trade = { 24350, BRILLIANTINE, ELECTRUM, 2536 }, abc = 20, reward = 24360 }, -- Galero
    { trade = { 24352, BRILLIANTINE, ELECTRUM, 2530 }, abc = 40, reward = 24362 }, -- Tunic
    { trade = { 24348, BRILLIANTINE, ELECTRUM, 2530 }, abc = 25, reward = 24358 }, -- Mitaines
    { trade = { 24351, BRILLIANTINE, ELECTRUM, 1993 }, abc = 25, reward = 24361 }, -- Pants
    { trade = { 24349, BRILLIANTINE, ELECTRUM, 2288 }, abc = 25, reward = 24359 }, -- Sandals
    -- Rune Fencer: as the Dancer's piece of the same slot
    { trade = { 24364, LACE, GOLD,  745 }, abc = 30, reward = 24374 }, -- Bandeau
    { trade = { 24367, LACE, GOLD, 1699 }, abc = 35, reward = 24377 }, -- Coat
    { trade = { 24363, LACE, GOLD,  745 }, abc = 25, reward = 24373 }, -- Mitons
    { trade = { 24366, LACE, GOLD, 2737 }, abc = 25, reward = 24376 }, -- Trousers
    { trade = { 24365, LACE, GOLD, 2737 }, abc = 20, reward = 24375 }, -- Bottes
}

-- (2026-12-26, the owner: relic +1 for all four) Relic +1, as her own trades for the Dancer's and the Scholar's: the
-- relic piece, a -1 piece, an ingredient and Dynamis currency. Geomancer and Rune Fencer have no -1 pieces of their own:
-- a Lodestone piece takes the Argute -1 of its slot, a Sigil piece the Etoile -1, with that piece's ingredient and currency.
-- { relic piece, -1 piece, ingredient, { currency, how many } }, the +1
local BYNE, BRONZEPIECE = xi.item.ONE_BYNE_BILL, xi.item.ORDELLE_BRONZEPIECE -- (as her Argute and Etoile rows)
xi.optionalLimbus.RELIC_TRADES =
{
    -- Geomancer (Lodestone), as Argute
    { trade = { 24357, xi.item.ARGUTE_MORTARBOARD_M1,  746, { BYNE, 28 } }, reward = 24382 }, -- Galero
    { trade = { 24356, xi.item.ARGUTE_GOWN_M1,        1699, { BYNE, 28 } }, reward = 24381 }, -- Tunic
    { trade = { 24353, xi.item.ARGUTE_BRACERS_M1,     2530, { BYNE, 28 } }, reward = 24378 }, -- Mitaines
    { trade = { 24355, xi.item.ARGUTE_PANTS_M1,       1993, { BYNE, 28 } }, reward = 24380 }, -- Pants
    { trade = { 24354, xi.item.ARGUTE_LOAFERS_M1,     2424, { BYNE, 28 } }, reward = 24379 }, -- Sandals
    -- Rune Fencer (Sigil), as Etoile
    { trade = { 24369, xi.item.ETOILE_TIARA_M1,        745, { BRONZEPIECE, 30 } }, reward = 24384 }, -- Bandeau
    { trade = { 24372, xi.item.ETOILE_CASAQUE_M1,     2537, { BRONZEPIECE, 30 } }, reward = 24387 }, -- Coat
    { trade = { 24368, xi.item.ETOILE_BANGLES_M1,      745, { BRONZEPIECE, 30 } }, reward = 24383 }, -- Mitons
    { trade = { 24371, xi.item.ETOILE_TIGHTS_M1,      1702, { BRONZEPIECE, 30 } }, reward = 24386 }, -- Trousers
    { trade = { 24370, xi.item.ETOILE_TOE_SHOES_M1,   1992, { BRONZEPIECE, 30 } }, reward = 24385 }, -- Bottes
}

m:addOverride('xi.zones.Port_Jeuno.npcs.Sagheera.onTrade', function(player, npc, trade)
    if
        optionalJobs.open(xi.job.GEO) and
        player:getCurrentMission(xi.mission.log_id.COP) >= xi.mission.id.cop.GARDEN_OF_ANTIQUITY and
        player:getCharVar('AFupgrade') == 0
    then
        for _, row in ipairs(xi.optionalLimbus.RELIC_TRADES) do
            if npcUtil.tradeHasExactly(trade, row.trade) then
                if npcUtil.giveItem(player, row.reward) then
                    player:confirmTrade()
                end

                return
            end
        end
    end

    if
        optionalJobs.open(xi.job.GEO) and
        player:getCurrentMission(xi.mission.log_id.COP) >= xi.mission.id.cop.GARDEN_OF_ANTIQUITY and
        player:getCharVar('AFupgrade') == 0
    then
        for _, row in ipairs(xi.optionalLimbus.TRADES) do
            if npcUtil.tradeHasExactly(trade, row.trade) then
                local ID = zones[xi.zone.PORT_JEUNO]
                if player:getCurrency('ancient_beastcoin') < row.abc then
                    player:messageSpecial(ID.text.SAGHEERA_LACK_ABCS)
                elseif npcUtil.giveItem(player, row.reward) then
                    player:delCurrency('ancient_beastcoin', row.abc)
                    player:confirmTrade()
                end

                return
            end
        end
    end

    return super(player, npc, trade)
end)

return m