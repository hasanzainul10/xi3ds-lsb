-----------------------------------
-- XI: Forever Offline (2026-12-26) optional jobs: where the artifact armour comes from. Borghertz's hands by a hidden
-- quest (Guslam, Old Gauntlets, Borghertz) and the other four pieces from coffers: modules/custom/lua/optional_jobs_artifact.lua.
-- Each test reads the switches and expects what they say.
-- Run: xi_test --file optional_jobs_artifact
-----------------------------------
local A = require('modules/custom/lua/optional_jobs_artifact')

local function on(key)
    local v = xi.settings.main[key]
    return v == true or (type(v) == 'number' and v ~= 0)
end

local JOBS =
{
    { job = xi.job.DNC, name = 'Dancer',     setting = 'ENABLE_SCH_DNC' },
    { job = xi.job.SCH, name = 'Scholar',    setting = 'ENABLE_SCH_DNC' },
    { job = xi.job.GEO, name = 'Geomancer',  setting = 'ENABLE_GEO_RUN' },
    { job = xi.job.RUN, name = 'RuneFencer', setting = 'ENABLE_GEO_RUN' },
}

local function var(j, name)
    return 'HQuest[OptionalHands' .. j.name .. ']' .. name
end

-- the coffer key of a zone, as scripts/globals/treasure.lua has it
local KEYS =
{
    [xi.zone.GARLAIGE_CITADEL]       = xi.item.GARLAIGE_COFFER_KEY,
    [xi.zone.THE_ELDIEME_NECROPOLIS] = xi.item.ELDIEME_COFFER_KEY,
    [xi.zone.CRAWLERS_NEST]          = xi.item.NEST_COFFER_KEY,
    [xi.zone.CASTLE_OZTROJA]         = xi.item.OZTROJA_COFFER_KEY,
    [xi.zone.BEADEAUX]               = xi.item.BEADEAUX_COFFER_KEY,
}

local function openCoffer(player, zone)
    -- (skipTime ticks once after the jump: the first call fires the coffer's brief hide, the second outlasts it)
    xi.test.world:skipTime(10)
    xi.test.world:skipTime(10)
    -- (an earlier test of this run may have opened the zone's coffer: closed and in sight again)
    for _, npc in ipairs(player:getZone():queryEntitiesByName('Treasure_Coffer')) do
        npc:setLocalVar('opened', 0)
        npc:setLocalVar('traded', 0)
        npc:setLocalVar('illusionCooldown', 0)
        npc:setStatus(xi.status.NORMAL)
    end

    player:addItem(KEYS[zone])
    player.actions:tradeNpc('Treasure_Coffer', { { itemId = KEYS[zone], quantity = 1 } })
    xi.test.world:skipTime(6)
end

describe('Optional jobs: artifact armour sources', function()
    for _, j in ipairs(JOBS) do
        it(j.name .. ': Guslam gives the quest at level 50 with the switch on, and not below 50', function()
            local low = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = j.job, level = 49 })
            pcall(function()
                low.entities:gotoAndTrigger('Guslam')
            end)
            assert(low:getCharVar(var(j, 'Stage')) == 0, 'a level 49 character got the quest')

            local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = j.job, level = 60 })
            if on(j.setting) then
                if A.JOBS[j.job].weapon ~= nil then
                    -- the first word gives the artifact weapon (level 40), the next the task
                    player.entities:gotoAndTrigger('Guslam')
                    assert(player:hasItem(A.itemOf(A.JOBS[j.job].weapon, player)), 'no artifact weapon')
                    assert(player:getCharVar(var(j, 'Weapon')) == 1, 'the weapon is not marked')
                end

                player.entities:gotoAndTrigger('Guslam', { eventId = 155 })
                assert(player:getCharVar(var(j, 'Stage')) == 1, 'the quest is not taken: stage ' .. player:getCharVar(var(j, 'Stage')))
            else
                pcall(function()
                    player.entities:gotoAndTrigger('Guslam')
                end)
                assert(player:getCharVar(var(j, 'Stage')) == 0, 'the quest was taken with the switch off')
            end
        end)

        it(j.name .. ': the Old Gauntlets come from its coffer', function()
            local zone = A.JOBS[j.job].gauntlets
            local player = xi.test.world:spawnPlayer({ zone = zone, job = j.job, level = 60 })
            player:setCharVar(var(j, 'Stage'), 1)
            openCoffer(player, zone)
            assert(player:hasKeyItem(xi.keyItem.OLD_GAUNTLETS) == on(j.setting),
                'Old Gauntlets: ' .. tostring(player:hasKeyItem(xi.keyItem.OLD_GAUNTLETS)))
        end)

        it(j.name .. ': the first coffer piece, once', function()
            local coffer = A.JOBS[j.job].coffers[1]
            local player = xi.test.world:spawnPlayer({ zone = coffer[1], job = j.job, level = 60 })
            local item = A.itemOf(coffer[2], player)
            player:setCharVar(var(j, 'Stage'), 1)
            openCoffer(player, coffer[1])
            assert(player:hasItem(item) == on(j.setting), string.format('item %d: %s', item, tostring(player:hasItem(item))))
            if on(j.setting) then
                assert(player:getCharVar(var(j, 'Coffers')) == 2, 'the coffer is not marked: ' .. player:getCharVar(var(j, 'Coffers')))
            end
        end)
    end

    it('another job gets nothing from a Geomancer coffer', function()
        local coffer = A.JOBS[xi.job.GEO].coffers[1]
        local player = xi.test.world:spawnPlayer({ zone = coffer[1], job = xi.job.WAR, level = 60 })
        player:setCharVar(var(JOBS[3], 'Stage'), 1)
        openCoffer(player, coffer[1])
        assert(not player:hasItem(coffer[2]), 'a Warrior got the Geomancer piece')
    end)
end)

describe('Optional jobs: relic armour from Dynamis', function()
    local function ids(zoneId)
        local found = {}
        for _, row in ipairs(xi.optionalRelic.piecesFor(zoneId)) do
            found[row.item] = true
        end

        return found
    end

    it('each area holds the pieces of the jobs that are switched on, and no others', function()
        local jeuno = ids(xi.zone.DYNAMIS_JEUNO)
        assert((jeuno[xi.item.ETOILE_TOE_SHOES] == true) == on('ENABLE_SCH_DNC'), 'Etoile Toe Shoes in Dynamis - Jeuno')
        assert((jeuno[24370] == true) == on('ENABLE_GEO_RUN'), 'Sigil Bottes in Dynamis - Jeuno')

        local xarca = ids(xi.zone.DYNAMIS_XARCABARD)
        assert((xarca[xi.item.ETOILE_CASAQUE] == true) == on('ENABLE_SCH_DNC'), 'Etoile Casaque in Dynamis - Xarcabard')
        assert((xarca[xi.item.ARGUTE_MORTARBOARD] == true) == on('ENABLE_SCH_DNC'), 'Argute Mortarboard in Dynamis - Xarcabard')
        assert((xarca[24372] == true) == on('ENABLE_GEO_RUN'), 'Sigil Coat in Dynamis - Xarcabard')
        assert((xarca[24357] == true) == on('ENABLE_GEO_RUN'), 'Lodestone Galero in Dynamis - Xarcabard')

        assert(#xi.optionalRelic.piecesFor(xi.zone.CASTLE_OZTROJA) == 0, 'relic outside Dynamis')
    end)

    it('every piece of the four sets has an area', function()
        local all = {}
        for _, zoneId in ipairs({ xi.zone.DYNAMIS_BASTOK, xi.zone.DYNAMIS_SAN_DORIA, xi.zone.DYNAMIS_WINDURST, xi.zone.DYNAMIS_JEUNO,
                                  xi.zone.DYNAMIS_BEAUCEDINE, xi.zone.DYNAMIS_XARCABARD }) do
            for item in pairs(ids(zoneId)) do
                all[item] = true
            end
        end

        local n = 0
        for _ in pairs(all) do
            n = n + 1
        end

        local want = (on('ENABLE_SCH_DNC') and 10 or 0) + (on('ENABLE_GEO_RUN') and 10 or 0)
        assert(n == want, string.format('%d pieces in the six city and northland areas, expected %d', n, want))
    end)

    it('a monster of Dynamis gets one extra roll of 1 %', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.DYNAMIS_JEUNO, job = xi.job.WAR, level = 75 })
        local mob
        for _, entity in ipairs(player:getZone():getMobs()) do
            mob = entity
            break
        end

        assert(mob, 'no monster in Dynamis - Jeuno')
        local rolls = {}
        xi.optionalRelic.onItemDrops(mob, { addGroupFixed = function(_, rate, list)
            rolls[#rolls + 1] = { rate, #list }
        end })

        if on('ENABLE_SCH_DNC') or on('ENABLE_GEO_RUN') then
            assert(#rolls == 1 and rolls[1][1] == 10, 'no roll of 1 %')
            assert(rolls[1][2] == (on('ENABLE_SCH_DNC') and 1 or 0) + (on('ENABLE_GEO_RUN') and 1 or 0), 'pieces in the roll: ' .. rolls[1][2])
        else
            assert(#rolls == 0, 'a roll with both switches off')
        end
    end)
end)

describe('Optional jobs: artifact armour +1 from Limbus', function()
    local function holds(name, item)
        local content = xi.battlefield.contents[xi.battlefield.id[name]]
        local n = 0
        for _, crate in pairs(content and content.loot or {}) do
            for _, group in ipairs(crate) do
                for _, entry in ipairs(type(group) == 'table' and group or {}) do
                    if type(entry) == 'table' and entry.itemId == item then
                        n = n + 1
                    end
                end
            end
        end

        return n
    end

    it('Apollyon and Temenos hold the four materials while a switch is on', function()
        local open = on('ENABLE_SCH_DNC') or on('ENABLE_GEO_RUN')
        local found =
        {
            holds('NE_APOLLYON', xi.item.GOLD_STUD), holds('NE_APOLLYON', xi.item.ELECTRUM_STUD),
            holds('TEMENOS_NORTHERN_TOWER', xi.item.SQUARE_OF_FILET_LACE), holds('TEMENOS_NORTHERN_TOWER', xi.item.SQUARE_OF_BRILLIANTINE),
        }
        for i, n in ipairs(found) do
            assert((n > 0) == open, string.format('material %d: %d rows with the switches %s', i, n, open and 'on' or 'off'))
        end

        -- every row of the data is in the loot once: 69 in all
        local total = 0
        for name in pairs(require('modules/custom/lua/optional_jobs_limbus_data')) do
            for _, item in ipairs({ xi.item.GOLD_STUD, xi.item.ELECTRUM_STUD, xi.item.SQUARE_OF_FILET_LACE, xi.item.SQUARE_OF_BRILLIANTINE }) do
                total = total + holds(name, item)
            end
        end

        assert(total == (open and 69 or 0), 'material rows in the loot: ' .. total)
    end)

    it('Sagheera makes a Rune Fencer piece +1 for the materials and the beastcoins', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.PORT_JEUNO, job = xi.job.RUN, level = 75 })
        player:setMissionStatus(xi.mission.log_id.COP, 0)
        pcall(function()
            player:addMission(xi.mission.log_id.COP, xi.mission.id.cop.GARDEN_OF_ANTIQUITY)
        end)
        assert(player:getCurrentMission(xi.mission.log_id.COP) >= xi.mission.id.cop.GARDEN_OF_ANTIQUITY, 'the test could not set the mission')

        local row = xi.optionalLimbus.TRADES[10] -- Runeist's Bottes
        local trade = {}
        for _, item in ipairs(row.trade) do
            player:addItem(item)
            trade[#trade + 1] = { itemId = item, quantity = 1 }
        end

        -- without the beastcoins: nothing is taken
        player.actions:tradeNpc('Sagheera', trade)
        xi.test.world:tick()
        assert(not player:hasItem(row.reward) and player:hasItem(row.trade[1]), 'a +1 without the beastcoins')

        player:addCurrency('ancient_beastcoin', row.abc)
        player.actions:tradeNpc('Sagheera', trade)
        xi.test.world:tick()
        if on('ENABLE_GEO_RUN') then
            assert(player:hasItem(row.reward), 'no +1')
            assert(not player:hasItem(row.trade[1]) and not player:hasItem(row.trade[2]), 'the trade was not taken')
            assert(player:getCurrency('ancient_beastcoin') == 0, 'beastcoins left: ' .. player:getCurrency('ancient_beastcoin'))
        else
            assert(not player:hasItem(row.reward), 'a +1 with the switch off')
        end
    end)
end)

describe('Optional jobs: !af tells where the armour comes from', function()
    local note = require('modules/custom/tests/lib_optional_fight').line

    local function text(player)
        local lines = xi.optionalAf.lines(player)
        for _, line in ipairs(lines) do
            assert(#line <= 122, 'a line of ' .. #line .. ' bytes: ' .. line)
        end

        return table.concat(lines, '\n')
    end

    for _, j in ipairs(JOBS) do
        it(j.name .. ': each step of the way has its line', function()
            local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = j.job, level = 49 })
            if not on(j.setting) then
                -- (with the other pair switched on, the answer is how to become one of those)
                assert(not text(player):find('armour:', 1, true), 'a status with the switch off: ' .. text(player))
                return
            end

            local row = A.JOBS[j.job]
            assert(text(player):find('reach level 50', 1, true), 'below 50: ' .. text(player))
            player:setLevel(60)
            assert(text(player):find('Hands: talk to Guslam', 1, true), 'at 60: ' .. text(player))

            player:setCharVar(var(j, 'Stage'), 1)
            local taken = text(player)
            assert(taken:find('Old Gauntlets in a treasure coffer in ' .. A.ZONE_NAMES[row.gauntlets], 1, true), 'taken: ' .. taken)
            for n, coffer in ipairs(row.coffers) do
                assert(taken:find(A.COFFER_SLOTS[n] .. ' ' .. A.ZONE_NAMES[coffer[1]], 1, true), 'coffer ' .. n .. ' is not named: ' .. taken)
            end

            for _, line in ipairs(xi.optionalAf.lines(player)) do
                note('!af %-11s %s', j.name, line)
            end

            player:addKeyItem(xi.keyItem.OLD_GAUNTLETS)
            assert(text(player):find('show Guslam', 1, true), 'with the gauntlets')
            player:setCharVar(var(j, 'Prog'), 3)
            assert(text(player):find('Borghertz waits', 1, true), 'prog 3')
            player:setCharVar(var(j, 'Prog'), 4)
            assert(text(player):find('defeat the Dark Spark', 1, true), 'prog 4')
            player:setCharVar(var(j, 'Prog'), 5)
            assert(text(player):find('Torch in Castle Zvahl Baileys again', 1, true), 'prog 5')
            player:addKeyItem(xi.keyItem.SHADOW_FLAMES)
            assert(text(player):find('bring the Shadow Flames', 1, true), 'with the flames')

            player:setCharVar(var(j, 'Stage'), 2)
            player:setCharVar(var(j, 'Coffers'), 2 + 8) -- feet and legs found
            local done = text(player)
            assert(done:find('you have them from Borghertz', 1, true), 'done: ' .. done)
            assert(done:find('Found already: feet, legs', 1, true), 'found: ' .. done)
            assert(not done:find('feet ' .. A.ZONE_NAMES[row.coffers[1][1]], 1, true), 'a found piece is still listed')
            assert(done:find('Relic armour', 1, true) and done:find('Sagheera', 1, true), 'relic and +1: ' .. done)
        end)
    end

    it('another job is told who !af is for, or how to become one', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.WAR, level = 75 })
        local open = on('ENABLE_SCH_DNC') or on('ENABLE_GEO_RUN')
        assert(text(player):find(open and 'To become a' or '!af is for', 1, true), 'a Warrior got: ' .. text(player))
    end)
end)

describe('Optional jobs: becoming one of the jobs, and its spells', function()
    for _, row in ipairs(xi.optionalUnlock.JOBS) do
        it(row.title .. ': Guslam gives the job for his trade at level 30', function()
            local open = require('modules/custom/lua/squad_optional_jobs').open(row.job)
            local function hand(level)
                local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.WAR, level = level })
                local trade = {}
                for _, item in ipairs(row.trade) do
                    player:addItem(item[1], item[2])
                    trade[#trade + 1] = { itemId = item[1], quantity = item[2] }
                end

                player.actions:tradeNpc('Guslam', trade)
                xi.test.world:tick()
                return player
            end

            local young = hand(29)
            assert(not young:hasJob(row.job), 'the job at level 29')
            assert(young:hasItem(row.trade[1][1]), 'the trade was taken at level 29')

            local player = hand(30)
            assert(player:hasJob(row.job) == open, 'has the job: ' .. tostring(player:hasJob(row.job)))
            assert(player:hasItem(row.trade[1][1]) == not open, 'the trade: ' .. tostring(player:hasItem(row.trade[1][1])))
            if row.gift ~= nil then
                assert(player:hasItem(row.gift) == open, 'the gift')
            end
        end)
    end

    it('a Scholar and a Geomancer learn their own spells at their level', function()
        local sch = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.SCH, level = 30 })
        local new = xi.optionalUnlock.teach(sch, true)
        if on('ENABLE_SCH_DNC') then
            assert(new == 7, 'a level 30 Scholar learned ' .. new) -- the helices of level 18-30
            assert(sch:hasSpell(xi.magic.spell.GEOHELIX) and not sch:hasSpell(xi.magic.spell.LUMINOHELIX), 'the helices')
            assert(xi.optionalUnlock.teach(sch, true) == 0, 'learned twice')
        else
            assert(new == 0, 'spells with the switch off')
        end

        -- a support job's spells, up to the support job's level
        local whm = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.WHM, level = 60 })
        whm:unlockJob(xi.job.SCH)
        whm:changesJob(xi.job.SCH)
        whm:setsLevel(30)
        xi.optionalUnlock.teach(whm, true)
        if whm:getSubJob() == xi.job.SCH then
            assert(whm:hasSpell(xi.magic.spell.GEOHELIX) == on('ENABLE_SCH_DNC'), 'a /SCH and Geohelix: sub level ' .. whm:getSubLvl())
            assert(not whm:hasSpell(xi.magic.spell.SANDSTORM), 'a /SCH of level ' .. whm:getSubLvl() .. ' learned Sandstorm (41)')
        end

        local geo = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.GEO, level = 34 })
        xi.optionalUnlock.teach(geo, true)
        assert(geo:hasSpell(xi.magic.spell.INDI_FURY) == on('ENABLE_GEO_RUN'), 'Indi-Fury at 34')
        assert(not geo:hasSpell(xi.magic.spell.GEO_FRAILTY), 'Geo-Frailty at 34')
    end)
end)

describe('Optional jobs: the artifact weapons', function()
    it('Beorc Sword and Dowser\'s Wand are level 40 weapons here', function()
        local run = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.RUN, level = 39 })
        run:addItem(xi.item.BEORC_SWORD)
        run:equipItem(xi.item.BEORC_SWORD, nil, xi.slot.MAIN)
        xi.test.world:tick()
        assert(run:getEquipID(xi.slot.MAIN) ~= xi.item.BEORC_SWORD, 'worn at level 39')
        run:setLevel(40)
        local evasion, mab = run:getMod(xi.mod.EVA), run:getMod(xi.mod.MATT)
        run:equipItem(xi.item.BEORC_SWORD, nil, xi.slot.MAIN)
        xi.test.world:tick()
        assert(run:getEquipID(xi.slot.MAIN) == xi.item.BEORC_SWORD, 'not worn at level 40')
        assert(run:getMod(xi.mod.EVA) - evasion == 4 and run:getMod(xi.mod.MATT) - mab == 2, 'its values')
        assert(run:getWeaponDmg() == 52, 'damage ' .. run:getWeaponDmg())

        local geo = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.GEO, level = 40 })
        local int = geo:getStat(xi.mod.INT)
        geo:addItem(21124)
        geo:equipItem(21124, nil, xi.slot.MAIN)
        xi.test.world:tick()
        assert(geo:getEquipID(xi.slot.MAIN) == 21124, 'the wand is not worn at level 40')
        assert(geo:getStat(xi.mod.INT) - int == 2, 'INT ' .. (geo:getStat(xi.mod.INT) - int))
    end)
end)

describe('Optional jobs: relic +1', function()
    it('the dreamland monsters that hold a -1 piece hold the Etoile and Argute ones too', function()
        local open = on('ENABLE_SCH_DNC') or on('ENABLE_GEO_RUN')
        local rate, list = xi.optionalRelic.minusFor(xi.zone.DYNAMIS_VALKURM, 'Nightmare_Sheep')
        if open then
            assert(rate == 50 and #list == 2, 'Nightmare Sheep: ' .. tostring(rate))
            assert(list[1].item == xi.item.ETOILE_TIARA_M1 and list[2].item == xi.item.ARGUTE_MORTARBOARD_M1, 'the head pieces')
            local _, tav = xi.optionalRelic.minusFor(xi.zone.DYNAMIS_TAVNAZIA, 'Nightmare_Worm')
            assert(tav == nil or #tav == 4, 'Tavnazia: legs and body')
        else
            assert(rate == nil, 'a -1 roll with both switches off')
        end

        assert(xi.optionalRelic.minusFor(xi.zone.DYNAMIS_VALKURM, 'No_Such_Monster') == nil, 'a monster that holds none')
        assert(xi.optionalRelic.minusFor(xi.zone.DYNAMIS_JEUNO, 'Nightmare_Sheep') == nil, 'outside the dreamlands')
    end)

    it('Sagheera makes a Geomancer relic piece +1 for the Argute -1 piece, the ingredient and the bills', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.PORT_JEUNO, job = xi.job.GEO, level = 75 })
        pcall(function()
            player:addMission(xi.mission.log_id.COP, xi.mission.id.cop.GARDEN_OF_ANTIQUITY)
        end)

        local row = xi.optionalLimbus.RELIC_TRADES[1] -- Lodestone Galero
        local trade = {}
        for _, item in ipairs(row.trade) do
            local id, n = type(item) == 'table' and item[1] or item, type(item) == 'table' and item[2] or 1
            player:addItem(id, n)
            trade[#trade + 1] = { itemId = id, quantity = n }
        end

        player.actions:tradeNpc('Sagheera', trade)
        xi.test.world:tick()
        assert(player:hasItem(row.reward) == on('ENABLE_GEO_RUN'), 'the +1: ' .. tostring(player:hasItem(row.reward)))
        if on('ENABLE_GEO_RUN') then
            assert(not player:hasItem(row.trade[1]) and not player:hasItem(row.trade[2]), 'the trade was not taken')
        end
    end)

    it('the four moved Geomancy spells cost what their new level costs', function()
        for spell, cost in pairs({ [xi.magic.spell.INDI_FRAILTY] = 136, [xi.magic.spell.GEO_FRAILTY] = 273,
                                   [xi.magic.spell.INDI_MALAISE] = 140, [xi.magic.spell.GEO_MALAISE] = 276 }) do
            local s = GetSpell(spell)
            if on('ENABLE_GEO_RUN') then
                assert(s ~= nil and s:getMPCost() == cost, string.format('spell %d costs %s', spell, tostring(s and s:getMPCost())))
            end
        end
    end)
end)

describe('Optional jobs: a Dancer piece for the other cut', function()
    it('Guslam changes a piece for its twin, and back', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.WAR, level = 75 })
        local women, men = xi.item.DANCERS_TIARA_F, xi.item.DANCERS_TIARA_F - 1
        player:addItem(women)
        player.actions:tradeNpc('Guslam', { { itemId = women, quantity = 1 } })
        xi.test.world:tick()
        if on('ENABLE_SCH_DNC') then
            assert(player:hasItem(men) and not player:hasItem(women), 'the men\'s piece for the women\'s')
            player.actions:tradeNpc('Guslam', { { itemId = men, quantity = 1 } })
            xi.test.world:tick()
            assert(player:hasItem(women) and not player:hasItem(men), 'and back')

            local plus = xi.item.DANCERS_CASAQUE_F_P1
            player:addItem(plus - 1)
            player.actions:tradeNpc('Guslam', { { itemId = plus - 1, quantity = 1 } })
            xi.test.world:tick()
            assert(player:hasItem(plus) and not player:hasItem(plus - 1), 'the +1 piece')
        else
            assert(player:hasItem(women) and not player:hasItem(men), 'a change with the switch off')
        end
    end)
end)

describe('Optional jobs: the Geomancer\'s relic weapon', function()
    it('Trial Wand, the Nodal Wands and Idris are level 75 clubs for a Geomancer here', function()
        local geo = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.GEO, level = 74 })
        geo:addItem(21070)
        geo:equipItem(21070, nil, xi.slot.MAIN)
        xi.test.world:tick()
        assert(geo:getEquipID(xi.slot.MAIN) ~= 21070, 'Idris worn at level 74')
        geo:setLevel(75)
        local int, mnd = geo:getStat(xi.mod.INT), geo:getStat(xi.mod.MND)
        local macc     = geo:getMod(xi.mod.MACC)
        geo:equipItem(21070, nil, xi.slot.MAIN)
        xi.test.world:tick()
        assert(geo:getEquipID(xi.slot.MAIN) == 21070, 'Idris not worn at level 75')
        assert(geo:getStat(xi.mod.INT) - int == 5 and geo:getStat(xi.mod.MND) - mnd == 5, 'INT and MND +5')
        assert(geo:getMod(xi.mod.MACC) - macc == 5, 'Magic Accuracy ' .. (geo:getMod(xi.mod.MACC) - macc))
        assert(geo:getMaxGearMod(xi.mod.GEOMANCY_BONUS) == 2, 'Geomancy +' .. geo:getMaxGearMod(xi.mod.GEOMANCY_BONUS))
        assert(geo:getWeaponDmg() == 40, 'damage ' .. geo:getWeaponDmg())

        local whm = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.WHM, level = 75 })
        whm:addItem(21070)
        whm:equipItem(21070, nil, xi.slot.MAIN)
        xi.test.world:tick()
        assert(whm:getEquipID(xi.slot.MAIN) ~= 21070, 'a White Mage wears Idris')
    end)

    it('the way to it is loaded with the switch', function()
        local W = xi.optionalRelicWeapon
        assert(type(W) == 'table' and W.STAGES[21066].amount == 5 and W.STAGES[21068].amount == 62, 'the steps at Switchstix')
        local first = xi.optionalRelic.WEAPONS
        assert(first[1].item == 21066 and first[1].zone == xi.zone.DYNAMIS_WINDURST, 'the Trial Wand in Dynamis - Windurst')
        assert(first[2].item == 20749 and first[2].zone == xi.zone.DYNAMIS_BASTOK, 'the Trial Blade in Dynamis - Bastok')
        assert(W.STAGES[20751].amount == 61 and W.FINALS[20752].reward == 20753, 'the Rune Fencer\'s steps')

        local geo = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.GEO, level = 75 })
        local lines = table.concat(xi.optionalAf.lines(geo) or {}, ' ')
        assert((lines:find('Idris', 1, true) ~= nil) == on('ENABLE_GEO_RUN'), 'the status command names Idris only with the switch on')
    end)
end)

describe('Optional jobs: the Rune Fencer\'s relic weapon, the Geomancer\'s bell, the Geomancer\'s merits', function()
    it('Epeolatry is a level 75 great sword for a Rune Fencer here', function()
        local run = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.RUN, level = 74 })
        run:addItem(20753)
        run:equipItem(20753, nil, xi.slot.MAIN)
        xi.test.world:tick()
        assert(run:getEquipID(xi.slot.MAIN) ~= 20753, 'Epeolatry worn at level 74')
        run:setLevel(75)
        local enmity, taken = run:getMod(xi.mod.ENMITY), run:getMod(xi.mod.DMGPHYS)
        run:equipItem(20753, nil, xi.slot.MAIN)
        xi.test.world:tick()
        assert(run:getEquipID(xi.slot.MAIN) == 20753, 'Epeolatry not worn at level 75')
        assert(run:getMod(xi.mod.ENMITY) - enmity == 5, 'Enmity ' .. (run:getMod(xi.mod.ENMITY) - enmity))
        assert(run:getMod(xi.mod.DMGPHYS) - taken == -500, 'physical damage taken ' .. (run:getMod(xi.mod.DMGPHYS) - taken))
        assert(run:getWeaponDmg() == 90, 'damage ' .. run:getWeaponDmg())
    end)

    it('Guslam hands a Geomancer of level 70 the Filiae Bell, once', function()
        if not on('ENABLE_GEO_RUN') then
            return
        end

        local low = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.GEO, level = 69 })
        low.entities:gotoAndTrigger('Guslam')
        low.entities:gotoAndTrigger('Guslam')
        assert(not low:hasItem(21461), 'a bell at level 69')

        local geo = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.GEO, level = 70 })
        geo.entities:gotoAndTrigger('Guslam') -- (the artifact weapon first)
        geo.entities:gotoAndTrigger('Guslam')
        assert(geo:hasItem(21461), 'no Filiae Bell at level 70')
        assert(geo:getCharVar('HQuest[OptionalHandsGeomancer]Bell') == 1, 'the bell is not marked')
        local mp = geo:getMaxMP()
        geo:equipItem(21461, nil, xi.slot.RANGED)
        xi.test.world:tick()
        assert(geo:getEquipID(xi.slot.RANGED) == 21461, 'the bell is not worn at level 70')
        assert(geo:getMaxMP() - mp == 30, 'MP ' .. (geo:getMaxMP() - mp))
    end)

    it('Primeval Zeal: Collimated Fervor casts elemental magic faster by its merits', function()
        local geo = xi.test.world:spawnPlayer({ zone = xi.zone.UPPER_JEUNO, job = xi.job.GEO, level = 75 })
        local before = geo:getMod(xi.mod.ELEMENTAL_CELERITY)
        xi.job_utils.geomancer.collimatedFervor(geo, geo, nil)
        assert(geo:hasStatusEffect(xi.effect.COLLIMATED_FERVOR), 'no Collimated Fervor')
        assert(geo:getMod(xi.mod.ELEMENTAL_CELERITY) == before, 'faster casting without the merit')
        geo:delStatusEffect(xi.effect.COLLIMATED_FERVOR)
        geo:addStatusEffect(xi.effect.COLLIMATED_FERVOR, { duration = 60, origin = geo, subPower = 30 }) -- (three merits)
        assert(geo:getMod(xi.mod.ELEMENTAL_CELERITY) - before == 30, 'three merits: ' .. (geo:getMod(xi.mod.ELEMENTAL_CELERITY) - before))
        geo:delStatusEffect(xi.effect.COLLIMATED_FERVOR)
        assert(geo:getMod(xi.mod.ELEMENTAL_CELERITY) == before, 'the faster casting stays after the effect')
    end)

    it('a Geomancer mate needs the merit for Mending Halation and Radial Arcana', function()
        package.loaded['modules/custom/lua/squad_ja_jobs_data'] = nil
        local data = require('modules/custom/lua/squad_optional_jobs').patchAbilities(require('modules/custom/lua/squad_ja_jobs_data'))
        assert(data.abilities[354].merit == xi.merit.MENDING_HALATION and data.abilities[355].merit == xi.merit.RADIAL_ARCANA, 'the merit ids')
    end)
end)
