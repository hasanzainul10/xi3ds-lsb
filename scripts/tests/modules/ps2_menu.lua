-----------------------------------
-- Native prompt and reply packets. Never join a real chat room.
-----------------------------------
local ffi = require('ffi')
local reader = require('scripts.tests.helpers.packet_reader')
local chat = require('modules/custom/lua/ps2_chat')
local rules = require('modules/custom/lua/squad_rulesets')

describe('XI Forever console menus', function()
    local player
    local roster
    local orders
    local title
    local saved
    local originalRoster
    local originalCommand
    local originalApp
    local originalGambits
    local originalSquad
    local originalLoad
    local paired
    local personal
    local card
    local state
    local sent

    local function draw(expected)
        xi.test.world:skipTime(1)
        xi.test.world:tick()
        title = nil
        for _, packet in ipairs(player.packets:getIncoming()) do
            if packet.type == 0x017 and packet.data[4] == 12 then
                local line = reader.readString(packet.data, 23, math.min(150, packet.size - 23))
                assert(not title, 'multiple prompts')
                title = line:match('^"(.-)"')
                assert(#line < 150 and line:sub(-6) == '"Exit"', line)
                assert(title == expected, line)
                return line
            end
        end

        assert(expected == nil, string.format('missing prompt %s', tostring(expected)))
    end

    local function open(name, line, expected)
        player.packets:clear()
        local cmd = assert(xi.commands[name], name)
        assert(cmd.cmdprops.permission == 0 and cmd.cmdprops.parameters == 's')
        cmd.onTrigger(player, line)
        return draw(expected)
    end

    local function pick(label, expected)
        local text = string.format('GMTELL(_CUSTOM_MENU): Question(%s): Result (%s)', title, label)
        local size = math.ceil((21 + #text + 1) / 4) * 4
        local reply = ffi.new('uint8_t[?]', size)
        reply[4] = 3
        ffi.copy(reply + 6, '_CUSTOM_MENU', 12)
        ffi.copy(reply + 21, text, #text)
        player.packets:clear()
        player.packets:send(0x0B6, reply, size)
        return draw(expected)
    end

    local function say(text, expected)
        local packet = ffi.new('uint8_t[134]')
        ffi.copy(packet + 6, text)
        player.packets:clear()
        player.packets:send(0x0B5, packet, ffi.sizeof(packet))
        return draw(expected)
    end

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.GM_HOME })
        roster = { { id = 1001, slot = 2, name = 'Mira', mjob = xi.job.WHM } }
        orders = {}
        sent = {}
        state = 'offline'
        originalRoster = rawget(_G, 'GetSquad')
        originalCommand = xi.squad.command
        originalApp = xi.commands.app
        originalGambits = xi.commands.gambits
        originalSquad = xi.commands.squad
        originalLoad = rules.load
        paired = 0
        personal = {}
        card = nil
        rawset(_G, 'GetSquad', function(id)
            assert(id == player:getID())
            return roster
        end)

        xi.squad.command = function(p, action, argument, value, level)
            assert(p:getID() == player:getID())
            table.insert(orders, table.concat({ action, argument or '', value, level }, ' '))
        end

        saved = { status = chat.status, join = chat.join, leave = chat.leave, submit = chat.submit }
        chat.status = function()
            return state
        end

        chat.join = function()
            state = 'joining'
        end

        chat.leave = function()
            state = 'available'
        end

        chat.submit = function(_, text)
            table.insert(sent, text or 'who')
        end
    end)

    after_each(function()
        rawset(_G, 'GetSquad', originalRoster)
        xi.squad.command = originalCommand
        xi.commands.app = originalApp
        xi.commands.gambits = originalGambits
        xi.commands.squad = originalSquad
        rules.load = originalLoad
        for key, value in pairs(saved) do
            chat[key] = value
        end

        if card then
            for _, mate in ipairs(GetSquad(player:getID())) do
                if mate.slot == 1 and mate.id == card then
                    DeleteSquadMate(player:getID(), 1)
                end
            end
        end
    end)

    -- Replace these handlers only for tests that need them. Never issue a
    -- real app pairing code, edit the global store or turn on combat AI.
    local function fakeControls()
        xi.commands.app =
        {
            cmdprops = { permission = 0 },
            onTrigger = function(p)
                assert(p:getID() == player:getID())
                paired = paired + 1
            end,
        }

        xi.commands.gambits =
        {
            cmdprops = { permission = 0 },
            onTrigger = function(p, line)
                assert(p:getID() == player:getID())
                table.insert(personal, line)
            end,
        }

        local job = rules.jobName(player:getMainJob())
        local list =
        {
            { num = 1, id = 'global', name = 'Stock', job = job },
            { num = 2, id = 'other', name = 'Private', job = job, owner = player:getID() + 1 },
            { num = 3, id = 'mine', name = 'Focus', job = job, owner = player:getID() },
            { num = 4, id = 'wrong', name = 'Mismatch', job = 'OTHER' },
        }
        roster[1].mjob = player:getMainJob()
        rules.load = function()
            return { list = list, byNum = list, problems = {} }
        end

        return list
    end

    it('pairs from home or a shortcut and respects current command permissions', function()
        fakeControls()
        say('!ps2', 'XI Forever')
        pick('Pair companion app')
        open('xifops2', 'app')
        assert(paired == 2 and #sent == 0)
        open('ps2', '', 'XI Forever')
        xi.commands.app.cmdprops.permission = 1
        pick('Pair companion app')
        xi.commands.gambits.cmdprops.permission = 1
        open('ps2', 'gambits on')
        xi.commands.squad = { cmdprops = { permission = 1 }, onTrigger = originalSquad.onTrigger }
        open('ps2', 'job 2 WAR')
        assert(paired == 2 and #personal == 0 and #orders == 0)
    end)

    it('routes only whitelisted edits through the squad handler', function()
        say('!ps2 new Mira whm 5')
        open('ps2', 'job 2 war')
        open('ps2', 'sub 2 none')
        open('ps2', 'rename 2 Lio')
        assert(orders[1] == 'new Mira WHM 5' and orders[2] == 'job 2 WAR')
        assert(orders[3] == 'sub 2 none' and orders[4] == 'rename 2 Lio')
        open('ps2', 'new M WHM')
        open('ps2', 'new Mira WHM 13')
        open('ps2', 'delete 2')
        open('ps2', 'job 1 WAR')
        open('ps2', 'job all WAR')
        open('ps2', 'rename 2 M!ra')
        open('ps2', 'sub 2 WAR extra')
        open('ps2', 'apply all')
        assert(#orders == 4)
    end)

    it('confirms self automation and limits choices to visible job sets', function()
        local list = fakeControls()
        player:setCharVar('GAMBITS_ON', 0)
        open('ps2', '', 'XI Forever')
        pick('Gambits', 'Gambits')
        pick('Enable mine', 'Enable my gambits?')
        assert(#personal == 0)
        pick('Enable')
        open('ps2', 'gambits', 'Gambits')
        local prompt = string.format('%s rule sets', rules.jobName(player:getMainJob()))
        local menu = pick('My rule set', prompt)
        assert(menu:find('1 Stock') and menu:find('3 Focus'))
        assert(not menu:find('Private') and not menu:find('Mismatch'))
        pick('3 Focus')
        open('ps2', 'gambits set 2')
        open('ps2', 'gambits set 4')
        open('ps2', 'gambits set 3 extra')
        open('ps2', 'gambits', 'Gambits')
        pick('My rule set', prompt)
        list[3].id = 'replacement'
        pick('3 Focus')
        open('ps2', 'gambits set off')
        open('ps2', 'gambits off')
        assert(table.concat(personal, ',') == 'on,set 3,set off,off')
    end)

    it('routes mate choices and rejects replaced slots and revoked access', function()
        local list = fakeControls()
        local prompt = string.format('%s rule sets', rules.jobName(player:getMainJob()))
        open('ps2', 'gambits', 'Gambits')
        pick('Squad mates', 'Squad members')
        pick('2 Mira', 'Mate gambits')
        pick('Choose rule set', prompt)
        pick('3 Focus')
        assert(orders[1] == 'ruleset 2 3')
        open('ps2', 'ruleset 2 2')
        open('ps2', 'ruleset 2 off')
        assert(orders[2] == 'ruleset 2 off')
        open('ps2', 'squad', 'Squad')
        pick('Members', 'Squad members')
        pick('2 Mira', '2 Mira')
        pick('Gambits', 'Mate gambits')
        pick('Choose rule set', prompt)
        list[3].owner = player:getID() + 1
        pick('3 Focus')
        open('ps2', 'gambits', 'Gambits')
        pick('Squad mates', 'Squad members')
        pick('2 Mira', 'Mate gambits')
        pick('Apply now', 'Reapply gambits?')
        roster[1].id = 9999
        pick('Apply now')
        assert(#orders == 2 and #personal == 0)
    end)

    it('opens all aliases, navigates offline and exits', function()
        for _, name in ipairs({ 'ps2', 'xifops2', 'xifo' }) do
            open(name, nil, 'XI Forever')
            local menu = pick('StinkShell', 'StinkShell')
            assert(menu:find('"Check again"', 1, true) and not menu:find('Join'))
            pick('Back', 'XI Forever')
            pick('Exit')
        end

        assert(#sent == 0 and state == 'offline')
    end)

    it('reads a native Say command and checks a real empty roster', function()
        rawset(_G, 'GetSquad', originalRoster)
        xi.squad.command = originalCommand
        say('!ps2', 'XI Forever')
        pick('Squad management', 'XI Forever')
        pick('Exit')
        assert(#GetSquad(player:getID()) == 0)
    end)

    it('preserves case and spaces from a native Say packet', function()
        state = 'joined'
        say('!sl A Multi Word Line')
        assert(#sent == 1 and sent[1] == 'A Multi Word Line')
    end)

    -- A synthetic squad card is saved only on an isolated test database.
    if os.getenv('XI_TEST_DISPOSABLE_ALLIANCE') == '1' then
        it('displays a saved mate and changes follow distance using the live command handler', function()
            rawset(_G, 'GetSquad', originalRoster)
            xi.squad.command = originalCommand
            local id = player:getID()
            assert(id >= 20000000 and id < 21000000 and #GetSquad(id) == 0)
            card = SaveSquadMate(id, 1, { name = 'Menusample', race = xi.race.HUME_M, face = 0, mjob = xi.job.WAR })
            assert(card and card > 0)
            SetSquadJob(card, xi.job.WAR, 12, 0)
            say('!xifops2 squad', 'Squad')
            pick('Members', 'Squad members')
            pick('1 Menusample', '1 Menusample')
            pick('Levels')
            local found = false
            for _, packet in ipairs(player.packets:getIncoming()) do
                if packet.type == 0x017 then
                    local line = reader.readString(packet.data, 23, packet.size - 23)
                    found = found or line:find('Menusample - job levels', 1, true)
                end
            end

            assert(found, 'No job levels returned')
            player:setCharVar('SQUAD_FOLLOW', 0)
            open('ps2', 'squad', 'Squad')
            pick('Orders', 'Squad orders')
            pick('Follow far')
            if xi.squad.plansOn(player) then
                local far = false
                for _, row in ipairs(xi.alliance.plan(player).defaultCalls or {}) do
                    far = far or row == 'follow far'
                end

                assert(far, 'Missing follow far in plan defaults')
                xi.squad.command(player, 'follow', 'normal')
            else
                assert(player:getCharVar('SQUAD_FOLLOW') == 2)
                player:setCharVar('SQUAD_FOLLOW', 0)
            end
        end)
    end

    it('uses the normal handler and confirms group dismissal', function()
        open('ps2', nil, 'XI Forever')
        pick('Squad management', 'Squad')
        pick('Members', 'Squad members')
        pick('2 Mira', '2 Mira')
        pick('Call')
        assert(orders[1] == 'call 2')
        open('ps2', 'squad', 'Squad')
        pick('Orders', 'Squad orders')
        pick('Follow far')
        assert(orders[2] == 'follow far')
        open('ps2', 'squad', 'Squad')
        pick('Dismiss all', 'Dismiss all mates?')
        pick('Back', 'Squad')
        assert(#orders == 2)
        pick('Dismiss all', 'Dismiss all mates?')
        pick('Confirm')
        assert(orders[3] == 'dismiss all')
    end)

    it('pages a full roster, rejects replaced slots and handles empty squads', function()
        for index = 1, 18 do
            roster[index] = { id = 1000 + index, slot = index, name = 'Abcdefghijklmno' }
        end

        open('xifo', 'squad', 'Squad')
        pick('Members', 'Squad members')
        pick('Next', 'Squad members')
        pick('Prev', 'Squad members')
        for _ = 1, 4 do
            pick('Next', 'Squad members')
        end

        pick('18 Abcdefghijklmno', '18 Abcdefghijklmno')
        roster[18].id = 9999
        pick('Dismiss')
        assert(#orders == 0)
        roster = {}
        open('ps2', 'squad', 'XI Forever')
        pick('Exit')
    end)

    it('requires confirmation for joining and quick messages', function()
        state = 'available'
        open('ps2', 'chat', 'StinkShell')
        pick('Join StinkShell', 'Join StinkShell?')
        pick('Back', 'StinkShell')
        assert(state == 'available')
        pick('Join StinkShell', 'Join StinkShell?')
        pick('Join public chat')
        assert(state == 'joining')
        open('sl', '', 'StinkShell')
        pick('Cancel join')
        assert(state == 'available')
        state = 'joined'
        open('sl', nil, 'StinkShell')
        pick('Quick messages', 'Quick messages')
        pick('Hello!', 'Hello!')
        assert(#sent == 0)
        pick('Send publicly')
        assert(sent[1] == 'Hello!')
        open('sl', 'Two Words')
        open('ps2', 'say leave')
        open('sl', 'who')
        open('sl', 'leave')
        assert(sent[2] == 'Two Words' and sent[3] == 'leave' and sent[4] == 'who')
        assert(#sent == 4 and state == 'available')
    end)
end)
