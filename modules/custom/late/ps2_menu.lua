-----------------------------------
-- Console-friendly XIFO controls. The menu is available to any client.
-----------------------------------
require('modules/module_utils')
local chat = require('modules/custom/lua/ps2_chat')
local squad = require('modules/custom/lua/ps2_squad')
local m = Module:new('xifo_ps2_menu')
local ui = { gambits = require('modules/custom/lua/ps2_gambits') }
local generation = 'XifoMenuPage'

function ui.say(player, text)
    player:printToPlayer(string.format('[XIFO] %s', text), xi.msg.channel.SYSTEM_3)
end

-- Check again on selection in case a command changed after opening the prompt.
function ui.command(name)
    local cmd = xi.commands and xi.commands[name]
    if
        type(cmd) == 'table' and
        type(cmd.cmdprops) == 'table' and
        cmd.cmdprops.permission == 0 and
        type(cmd.onTrigger) == 'function'
    then
        return cmd.onTrigger
    end

    return nil
end

local function dispatch(player, action, ...)
    if player:isJailed() or (BotIsBot and BotIsBot(player:getID())) then
        return
    end

    -- A command error can fall through to normal chat. Consume errors here
    -- and never log the arguments to a chat command.
    if not pcall(action, player, ...) then
        ui.say(player, 'Action unavailable. Reopen with !ps2 and try again.')
        print('[xifo_ps2_menu] action failed')
    end
end

local function cancel(player)
    player:setLocalVar(generation, player:getLocalVar(generation) + 1)
end

local function button(label, action, expected)
    return { label, function(player)
        if player:getLocalVar(generation) == expected then
            cancel(player)
            dispatch(player, action)
        end
    end }
end

-- Legacy prompts must fit in 150 bytes, including quotes. Four entries
-- of at most 22 bytes leave room for the title and three navigation buttons.
function ui.menu(player, title, options, page)
    if player:isInEvent() then
        ui.say(player, 'Finish your event before opening the menu.')
        return
    end

    local size = #title + 8
    assert(#title <= 22 and not title:find('"'))
    for _, entry in ipairs(options) do
        assert(#entry[1] <= 22 and not entry[1]:find('"'))
        size = size + #entry[1] + 2
    end

    cancel(player)
    local expected = player:getLocalVar(generation)
    local zone = player:getZoneID()
    local choices = {}
    local perPage = (#options > 6 or size > 140) and 4 or 6
    page = page or 1
    local first = 1 + (page - 1) * perPage
    for index = first, math.min(#options, first + perPage - 1) do
        local entry = options[index]
        table.insert(choices, button(entry[1], entry[2], expected))
    end

    if page > 1 then
        table.insert(choices, button('Prev', function(p)
            ui.menu(p, title, options, page - 1)
        end, expected))
    end

    if first + perPage <= #options then
        table.insert(choices, button('Next', function(p)
            ui.menu(p, title, options, page + 1)
        end, expected))
    end

    table.insert(choices, { 'Exit', cancel })
    -- The engine clears the previous callback after it returns. Open a
    -- submenu on a later tick, unless superseded by another menu or zone.
    player:timer(100, function(p)
        if
            p:getZoneID() == zone and
            p:getLocalVar(generation) == expected and
            not p:isJailed() and
            not p:isInEvent()
        then
            p:customMenu({ title = title, options = choices })
        end
    end)
end

local function openSquad(player)
    squad.open(player, ui)
end

local function openGambits(player)
    ui.gambits.open(player, ui)
end

local function pairApp(player)
    local pair = ui.command('app')
    if not pair then
        ui.say(player, 'App pairing is unavailable on this world.')
        return
    end

    ui.say(player, 'In the XIFO companion app open Me, enter your code and choose Pair. Keep the code private.')
    pair(player)
end

local function publicNotice(player)
    ui.say(player, 'Public across worlds, the app, web and Discord. Send only what you want everyone to see.')
end

local function confirmJoin(player)
    publicNotice(player)
    ui.menu(player, 'Join StinkShell?',
    {
        { 'Join public chat', chat.join },
        { 'Back', ui.chat },
    })
end

local function quickMessages(player)
    local options = {}
    for _, message in ipairs({ 'Hello!', 'Looking for a party!', 'Thank you!', 'See you later!' }) do
        local text = message
        local function sendMessage(sender)
            chat.submit(sender, text)
        end

        table.insert(options, { text, function(p)
            ui.menu(p, text,
            {
                { 'Send publicly', sendMessage },
                { 'Back', quickMessages },
            })
        end })
    end

    table.insert(options, { 'Back', ui.chat })
    ui.menu(player, 'Quick messages', options)
end

function ui.chat(player)
    local status = chat.status(player)
    local options = {}
    if status == 'joined' then
        ui.say(player, 'Public chat is on. Type /say !sl your message or pick a quick message.')
        table.insert(options, { 'Quick messages', quickMessages })
        table.insert(options, { 'Who is online', chat.submit })
        table.insert(options, { 'Leave chat', chat.leave })
    elseif status == 'joining' then
        ui.say(player, 'Connecting to public chat. Wait for your screen name.')
        table.insert(options, { 'Check again', ui.chat })
        table.insert(options, { 'Cancel join', chat.leave })
    elseif status == 'available' then
        table.insert(options, { 'Join StinkShell', confirmJoin })
    else
        ui.say(player, 'StinkShell bridge offline. Squad management still works.')
        table.insert(options, { 'Check again', ui.chat })
    end

    table.insert(options, { 'Back', ui.home })
    ui.menu(player, 'StinkShell', options)
end

local function help(player)
    ui.say(player, 'Save /say !ps2 as a macro. Shortcuts: !ps2 squad and !ps2 chat. For text orders use !squad.')
    ui.say(player, 'Pair the companion app with !ps2 app. Open !ps2 gambits for your own settings or a squad mate.')
    squad.hints(player, ui)
    publicNotice(player)
    ui.say(player, 'Join with !ps2 join public. Once connected use !sl message, !sl who or !sl leave.')
end

function ui.home(player)
    ui.menu(player, 'XI Forever',
    {
        { 'StinkShell', ui.chat },
        { 'Squad management', openSquad },
        { 'Gambits', openGambits },
        { 'Pair companion app', pairApp },
        { 'Help', help },
    })
end

local function handle(player, line, short)
    line = (line or ''):match('^ *(.-) *$')
    local key = line:lower()
    if key == '' then
        if short then
            ui.chat(player)
        else
            ui.home(player)
        end
    elseif key == 'join' then
        confirmJoin(player)
    elseif key == 'join public' then
        publicNotice(player)
        chat.join(player)
    elseif key == 'leave' then
        chat.leave(player)
    elseif key == 'who' then
        chat.submit(player)
    elseif key == 'help' then
        help(player)
    elseif short then
        chat.submit(player, line)
    elseif key == 'chat' then
        ui.chat(player)
    elseif key == 'squad' then
        openSquad(player)
    elseif key == 'gambits' then
        openGambits(player)
    elseif key == 'app' then
        pairApp(player)
    elseif key:sub(1, 4) == 'say ' then
        chat.submit(player, line:sub(5))
    else
        local words = {}
        for word in line:gmatch('%S+') do
            table.insert(words, word)
        end

        local action = (words[1] or ''):lower()
        if action == 'gambits' or action == 'ruleset' or action == 'apply' then
            ui.gambits.shortcut(player, ui, action, words)
        elseif
            action == 'new' or
            action == 'job' or
            action == 'sub' or
            action == 'rename'
        then
            squad.edit(player, ui, action, words)
        else
            help(player)
        end
    end
end

local function command(short)
    return
    {
        cmdprops = { permission = 0, parameters = 's' },
        onTrigger = function(player, line)
            dispatch(player, handle, line, short)
        end,
    }
end

xi.module.registerCommand('ps2', command(false))
xi.module.registerCommand('xifops2', command(false))
xi.module.registerCommand('xifo', command(false))
xi.module.registerCommand('sl', command(true))

m:addOverride('xi.server.onTimeServerTick', function(...)
    local result = super(...)
    if not pcall(chat.tick) then
        print('[xifo_ps2_menu] chat tick failed')
    end

    return result
end)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)
    if not zoning then
        chat.login(player)
    end
end)

return m
