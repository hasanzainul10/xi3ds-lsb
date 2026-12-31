-----------------------------------
-- HELM skills (modules/custom/late/helm_skills.lua, helm_areas.lua and helm_shop.lua) on the real server: on by default, the
-- skill gate, a find through the game's own scene, a point that holds four finds, the points in an area that has none of its own,
-- the head start, the shop with its menus as the client gets and answers them, and !helmspots.
--
-- The chances and the tables have their own test: luajit modules/custom/tests/test_helm_skills.lua
-----------------------------------
local ffi = require('ffi')

describe('Module: helm_skills', function()
    local player

    local chatStd  = 0x017 -- GP_SERV_COMMAND_CHAT_STD: Kind at 4, Mes at 23
    local chatName = 0x0B6 -- GP_CLI_COMMAND_CHAT_NAME: 3 at 4, sName at 6, Mes at 21
    local gmPrompt = 12    -- MESSAGE_GMPROMPT, the kind a menu travels as
    local menuBytes = 150  -- Mes[150]

    local masterHelm      = 11485
    local fishermansSmock = 11337

    local function textOf(pkt)
        local line = {}
        for i = 23, pkt.size - 1 do
            local byte = pkt.data[i]
            if byte == nil or byte == 0 then
                break
            end

            table.insert(line, string.char(byte))
        end

        return table.concat(line)
    end

    -- The menu the server sent last, as the client reads it: { title, choices, bytes }
    local function menuSent()
        local menu = nil
        for _, pkt in pairs(player.packets:getIncoming()) do
            if pkt.type == chatStd and pkt.data[4] == gmPrompt then
                local text = textOf(pkt)
                menu = { choices = {}, bytes = #text }
                for quoted in string.gmatch(text, '%b""') do
                    local part = string.sub(quoted, 2, -2)
                    if not menu.title then
                        menu.title = part
                    else
                        table.insert(menu.choices, part)
                    end
                end
            end
        end

        return menu
    end

    -- Answers a menu the way the client does, with a tell to _CUSTOM_MENU, and returns the menu that follows. Without a
    -- label the menu is closed, as with Escape. The server keeps an open menu's table until its answer comes.
    local function choose(menu, label)
        assert(menu and (not label or utils.contains(label, menu.choices)), string.format('"%s" is not on the menu "%s"', label, menu and menu.title or 'none'))
        local text   = string.format('GMTELL(_CUSTOM_MENU): Question(%s): Result (%s)', menu.title, label or 'Canceled.')
        local size   = math.ceil((21 + #text + 1) / 4) * 4
        local packet = ffi.new('uint8_t[?]', size)
        packet[4] = 3
        ffi.copy(packet + 6, '_CUSTOM_MENU', 12)
        ffi.copy(packet + 21, text, #text)
        player.packets:clear()
        player.packets:send(chatName, packet, size)
        xi.test.world:skipTime(1)
        xi.test.world:tick()

        return menuSent()
    end

    -- The text of every CHAT_STD (0x017) message the server sent the player, as in test_npcs_in_gm_home.lua
    local function said(text)
        for _, pkt in pairs(player.packets:getIncoming()) do
            if pkt.type == chatStd and string.find(textOf(pkt), text, 1, true) then
                return true
            end
        end

        return false
    end

    -- one swing with a pickaxe at a point, through the trade packet
    local function swing(point, event)
        if not player:hasItem(xi.item.PICKAXE) then
            player:addItem(xi.item.PICKAXE, 12)
        end

        player:setLocalVar('HelmNextSwing', 0) -- skipTime does not move the clock that GetSystemTime reads
        player.actions:tradeNpc(point:getID(), { xi.item.PICKAXE }, event)
        xi.test.world:skipTime(4)
        xi.test.world:tick()
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.ZERUHN_MINES, job = xi.job.WAR, level = 75 })
    end)

    it('is on by default', function()
        assert(xi.settings.main.HELM_SKILLS == 1, 'the default')
        assert(xi.helmSkills.isFor(player), 'a character gathers by skill')
        xi.test.world:spawnPlayer({ zone = xi.zone.GUSTAV_TUNNEL, job = xi.job.WAR, level = 75 }) -- an area opens when its zone loads
        assert(xi.helm.dataTable[xi.helmType.MINING].zone[xi.zone.GUSTAV_TUNNEL] ~= nil, 'the new areas are open')
    end)

    it('keeps the era\'s gathering with the switch off', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 0)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.ZERUHN_MINES, job = xi.job.WAR, level = 75 })
        local point = player.entities:get(zones[xi.zone.ZERUHN_MINES].npc.MINING[1])
        for _ = 1, 5 do
            point:setStatus(xi.status.NORMAL)
            swing(point, { eventId = 165 })
        end

        assert(not xi.helmSkills.isFor(player), 'no character gathers by skill')
        assert(player:getCharVar('HelmSkill[Mining]') == 0, 'no skill')
        assert(player:getCharVar('HelmSkill[Points]') == 0, 'no points')
    end)

    it('turns a low skill away and keeps the tool', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.PALBOROUGH_MINES, job = xi.job.WAR, level = 75 })
        local point = player.entities:get(zones[xi.zone.PALBOROUGH_MINES].npc.MINING[1])
        point:setStatus(xi.status.NORMAL)
        player.packets:clear()
        swing(point)
        assert(not player:isInEvent(), 'no scene')
        assert(said('You need Mining 20 to gather in Palborough Mines. Yours is 0.0.'), 'the reason')
        assert(player:hasItem(xi.item.PICKAXE), 'the pickaxe')
    end)

    it('finds items, raises the skill and moves an empty point', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        local points = zones[xi.zone.ZERUHN_MINES].npc.MINING
        local point  = player.entities:get(points[1])
        for _, npcId in ipairs(points) do
            player.entities:get(npcId):setStatus(xi.status.NORMAL)
        end

        local before = point:getPos()
        local swings = 0
        while point:getStatus() == xi.status.NORMAL and swings < 60 do
            swing(point, { eventId = 165 })
            swings = swings + 1
        end

        assert(swings >= 4 and point:getStatus() == xi.status.DISAPPEAR, string.format('the point is used up after four finds (%d swings)', swings))
        assert(player:getCharVar('HelmSkill[Points]') >= 20, string.format('5 HELM points for each find (got %d)', player:getCharVar('HelmSkill[Points]')))
        xi.test.world:skipTime(61)
        xi.test.world:tick()
        xi.test.world:tick()
        local after = point:getPos()
        assert(point:getStatus() == xi.status.NORMAL, 'it is back after a minute')
        assert(before.x ~= after.x or before.z ~= after.z, 'somewhere else')

        -- a point with no end, for the skill
        for _ = 1, 120 do
            point:setStatus(xi.status.NORMAL)
            point:setLocalVar('[HELM]PositionIndex', point:getLocalVar('[HELM]PositionIndex') % 18 + 1)
            player:delContainerItems(xi.inv.INVENTORY)
            swing(point, { eventId = 165 })
        end

        assert(player:getCharVar('HelmSkill[Mining]') > 20, string.format('the skill rises (got %d)', player:getCharVar('HelmSkill[Mining]')))
        assert(said('Your Mining skill rises'), 'and the chat says so')
        assert(player:getCharVar('HelmSkill[Logging]') == 0, 'one skill at a time')
    end)

    it('plays a visitor of The Hub at the gathering rate it brought from home', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        local point = player.entities:get(zones[xi.zone.ZERUHN_MINES].npc.MINING[1])

        -- the first rise of a skill that starts at 0, in tenths, at a point with no end
        local function firstRise()
            player:setCharVar('HelmSkill[Mining]', 0)
            for _ = 1, 80 do
                point:setStatus(xi.status.NORMAL)
                point:setLocalVar('[HELM]PositionIndex', point:getLocalVar('[HELM]PositionIndex') % 18 + 1)
                player:delContainerItems(xi.inv.INVENTORY)
                swing(point, { eventId = 165 })
                if player:getCharVar('HelmSkill[Mining]') > 0 then
                    break
                end
            end

            return player:getCharVar('HelmSkill[Mining]')
        end

        -- 20x, as the visitor's launcher writes it into the passport: the rate times 1000, plus 1
        player:setCharVar('[HR]main.HELM_SKILL_RATE', 20001)
        local atHome = firstRise()
        assert(atHome >= 1 and atHome <= 4, string.format('only The Hub reads it: 0.1 to 0.4 in any other world (got %d)', atHome))

        local visitorRates = xi.hardcore.visitorRates
        xi.hardcore.visitorRates = true
        local isOk, err = pcall(function()
            local onHub = firstRise()
            assert(onHub >= 20 and onHub <= 80 and onHub % 20 == 0, string.format('20 times as much on The Hub: 2.0 to 8.0 (got %d)', onHub))
            player:setCharVar('[HR]main.HELM_SKILL_RATE', 0)
            local plain = firstRise()
            assert(plain >= 1 and plain <= 4, string.format('a visitor that brought no rate plays at the world\'s (got %d)', plain))
        end)

        xi.hardcore.visitorRates = visitorRates
        assert(isOk, err)
    end)

    it('gives an area without points its own', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.GUSTAV_TUNNEL, job = xi.job.WAR, level = 75 })
        xi.helmSkills.openArea(player:getZone())
        local placed = xi.helmSkills.placed[xi.helmType.MINING][xi.zone.GUSTAV_TUNNEL]
        assert(#placed == 5, 'five points stand')
        local point = player.entities:get(placed[1])
        assert(point:getPacketName() == 'Mining Spot', 'with a name')

        player.packets:clear()
        player.entities:gotoAndTrigger(point:getID())
        assert(said('Gustav Tunnel asks for Mining 40. Yours is 0.0.'), 'it says what it needs')

        player:setCharVar('HelmSkill[Mining]', 400)
        local finds = 0
        for _ = 1, 40 do
            point:setStatus(xi.status.NORMAL)
            point:setLocalVar('[HELM]PositionIndex', point:getLocalVar('[HELM]PositionIndex') % 15 + 1)
            player:delContainerItems(xi.inv.INVENTORY)
            player:addItem(xi.item.PICKAXE, 12)
            swing(point)
            assert(not player:isInEvent(), 'no scene holds the player')
            for _, drop in ipairs(xi.helm.dataTable[xi.helmType.MINING].zone[xi.zone.GUSTAV_TUNNEL].drops) do
                if player:hasItem(drop[2]) then
                    finds = finds + 1
                    break
                end
            end
        end

        assert(finds > 5, string.format('ore goes into the bag (%d finds in 40 swings)', finds))
        assert(said('You find nothing'), 'and an empty swing is told')
        assert(player:getCharVar('HelmSkill[Points]') >= finds * 15, '15 HELM points a find')
    end)

    it('leaves a Hardcore, Randomized or Era character the era\'s rules', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.PALBOROUGH_MINES, job = xi.job.WAR, level = 75 })
        player:setCharVar('[HC]Mode', 1)
        local point = player.entities:get(zones[xi.zone.PALBOROUGH_MINES].npc.MINING[1])
        point:setStatus(xi.status.NORMAL)
        swing(point, { eventId = 120 })
        assert(player:getCharVar('HelmSkill[Mining]') == 0 and player:getCharVar('HelmSkill[Points]') == 0, 'no skill and no points')
        player:setCharVar('[HC]Mode', 0)
    end)

    it('gives an older character a head start, once', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        player:setCharVar('HelmSkill[Start]', 0)
        xi.player.onGameIn(player, false, false)
        assert(player:getCharVar('HelmSkill[Mining]') == 600 and player:getCharVar('HelmSkill[Logging]') == 600, 'level 75 starts at 60')
        player:setCharVar('HelmSkill[Mining]', 100)
        xi.player.onGameIn(player, false, false)
        assert(player:getCharVar('HelmSkill[Mining]') == 100, 'once')
    end)

    it('sells gear and looks in Lower Jeuno', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.LOWER_JEUNO, job = xi.job.WAR, level = 75 })
        xi.helmSkills.openShop(player:getZone())
        player.packets:clear()
        player.entities:gotoAndTrigger('DE_HelmShop')
        assert(said('Every find earns you points.'), 'Pickett talks')

        -- every item on the shelves exists and fits a bag, and the looks can be worn
        for _, shelf in ipairs(xi.helmSkills.stock) do
            for _, row in ipairs(shelf.goods) do
                player:delContainerItems(xi.inv.INVENTORY)
                for _, itemId in pairs({ row.item, row.women }) do
                    assert(player:addItem({ id = itemId, quantity = row.count or 1 }), string.format('%s (%d)', row.name, itemId))
                end
            end
        end

        for _, itemId in ipairs(xi.helmSkills.cosmetics()) do
            assert(GetReadOnlyItem(itemId):getReqLvl() == 1, string.format('look %d is for every level', itemId))
        end
    end)

    it('opens every shelf in menus that fit their packet, without the Pankration module', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.LOWER_JEUNO, job = xi.job.WAR, level = 75 })
        xi.helmSkills.openShop(player:getZone())
        player:setCharVar('HelmSkill[Points]', 10000)

        -- Pankration has a helper for long menus, and a player can switch that module off: the shop must not ask for it.
        local fitMenu = xi.pankration and xi.pankration.fitMenu
        if xi.pankration then
            xi.pankration.fitMenu = nil
        end

        local open = nil -- the menu the client has open
        local isOk, err = pcall(function()
            local function shelves()
                if open then
                    choose(open)
                end

                player.packets:clear()
                player.entities:gotoAndTrigger('DE_HelmShop')
                xi.test.world:skipTime(1)
                xi.test.world:tick()
                open = menuSent()

                return open
            end

            local function pick(menu, label)
                open = choose(menu, label)

                return open
            end

            local first = shelves()
            assert(first and first.title == 'HELM points: 10000' and first.bytes <= menuBytes, 'the first menu')
            for _, shelf in ipairs(xi.helmSkills.stock) do
                local page, rows = pick(shelves(), shelf.name), 0
                while true do
                    assert(page and page.bytes <= menuBytes, string.format('%s: a page of %d bytes', shelf.name, page and page.bytes or 0))
                    assert(page.choices[#page.choices] == 'Back', string.format('%s: a page without Back', shelf.name))
                    rows = rows + #page.choices - 1
                    if not utils.contains('More', page.choices) then
                        break
                    end

                    rows = rows - 1
                    page = pick(page, 'More')
                end

                assert(rows == #shelf.goods, string.format('%s: %d of %d rows reach the client', shelf.name, rows, #shelf.goods))
            end

            -- a row on a later page, bought through the menus
            local page = pick(shelves(), 'Guild smocks')
            assert(not utils.contains('Fisherman\'s Smock: 3000', page.choices), 'ten smocks are more than a page')
            while not utils.contains('Fisherman\'s Smock: 3000', page.choices) do
                page = pick(page, 'More')
            end

            local question = pick(page, 'Fisherman\'s Smock: 3000')
            assert(question.title == 'Fisherman\'s Smock for 3000 points?' and question.bytes <= menuBytes, 'the question')
            page = pick(question, 'Buy')
            assert(player:hasItem(fishermansSmock) and player:getCharVar('HelmSkill[Points]') == 7000, 'bought for 3000 points')
            assert(said('Here you go: Fisherman\'s Smock. You have 7000 points left.'), 'Pickett says so')
            assert(page.title == 'Guild smocks (you have 7000)' and utils.contains('Fisherman\'s Smock: 3000', page.choices), 'and the shelf is open where it was')
            question = pick(page, 'Fisherman\'s Smock: 3000')
            page = pick(question, 'Buy')
            assert(player:getCharVar('HelmSkill[Points]') == 7000 and said('You already have one.'), 'a look is bought once')
            page = pick(pick(page, 'Back'), 'Nothing today')
            assert(page == nil and said('Good digging out there.'), 'and the shop closes')
        end)

        if xi.pankration then
            xi.pankration.fitMenu = fitMenu
        end

        if not isOk and open then
            pcall(choose, open)
        end

        assert(isOk, err)
    end)

    it('gives the helm for all four skills at 100', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.LOWER_JEUNO, job = xi.job.WAR, level = 75, gmLevel = 1 })
        xi.helmSkills.openShop(player:getZone())
        player:setGMLevel(1)
        for _, name in ipairs({ 'mining', 'logging', 'harvesting', 'excavation' }) do
            xi.commands.helm.onTrigger(player, 'set', name, 100)
        end

        assert(player:getCharVar('HelmSkill[Master]') == 1, 'a master')
        player.entities:gotoAndTrigger('DE_HelmShop')
        assert(player:hasItem(masterHelm) and player:getCharVar('HelmSkill[Master]') == 2, 'with the helm')
    end)

    it('walks a GM through the places', function()
        xi.test.world:setSetting('main.HELM_SKILLS', 1)
        player = xi.test.world:spawnPlayer({ zone = xi.zone.CRAWLERS_NEST, job = xi.job.WAR, level = 75 })
        player.packets:clear()
        xi.commands.helmspots.onTrigger(player, 'logging', 2)
        assert(said('Crawlers\' Nest, logging 2.'), 'it names the place')
        local place  = require('modules/custom/lua/helm_spots_data')[xi.helmType.LOGGING][xi.zone.CRAWLERS_NEST][2]
        local marker = player.entities:get('DE_HelmSpotCheck3')
        assert(math.abs(marker:getXPos() - place[1]) < 0.01 and math.abs(marker:getZPos() - place[3]) < 0.01, 'a point stands there')
        assert(player:checkDistance(marker) < 4, 'and the GM next to it')
    end)
end)
