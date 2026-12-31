-- Run from the server root with LuaJIT. No database, game, or external modules needed.
local hooks = {}
local roster = {}
local vars = {}
local state = {}
local gil = 50000
local menu
local longest = 0
local player = {}
package.loaded['modules/module_utils'] = true
Module = {}
xi = { weather = {}, module = {}, msg = { channel = { SYSTEM_3 = 1, NS_SAY = 2 } } }
utils = { EVENT_CANCELLED_OPTION = 1073741824 }

function xi.module.registerCommand()
end

function Module:new()
    return self
end

function Module:addOverride(key, callback)
    hooks[key] = callback
end

function GetSquad()
    return roster
end

function player:getID()
    return 1
end

function player:getCharVar(key)
    return vars[key] or 0
end

function player:setCharVar(key, value)
    vars[key] = value
end

function player:getLocalVar(key)
    return state[key] or 0
end

function player:setLocalVar(key, value)
    state[key] = value
end

function player:getGil()
    return gil
end

function player:delGil(amount)
    assert(amount == 9800 and gil >= amount)
    gil = gil - amount
end

function player:timer(ms, callback)
    assert(ms == 50)
    callback(self)
end

function player:printToPlayer()
end

function player:startEvent(id)
    state.event = id
end

function player:customMenu(data)
    menu = {}
    local length = #data.title + 2
    for _, option in ipairs(data.options) do
        local text = option[1]
        assert(not menu[text] and not text:find('[%c"]'))
        menu[text] = option[2]
        length = length + #text + 2
    end

    assert(length < 150, string.format('%s uses %d bytes', data.title, length))
    longest = math.max(length, longest)
end

dofile('modules/custom/lua/wyvern_looks.lua')
local talk = hooks['xi.zones.Norg.npcs.Fouvia.onTrigger']
local finish = hooks['xi.zones.Norg.npcs.Fouvia.onEventFinish']

local function choose(text)
    local callback = assert(menu[text], text)
    menu = nil
    callback(player)
end

-- Equal names are intentional. The client sends back the displayed label.
local name = string.rep('W', 15)
for size = 0, 64 do
    if size > 0 then
        roster[size] = { id = 7 * size, name = name }
    end

    talk(player)
    local pages = math.max(1, math.ceil(size / 4))
    for page = 1, pages do
        assert(menu['Colours'])
        assert((menu['My wyvern'] ~= nil) == (page == 1))
        assert((menu['Back'] ~= nil) == (page > 1))
        assert((menu['Next'] ~= nil) == (page < pages))
        for i = 4 * page - 3, math.min(size, 4 * page) do
            assert(menu[string.format('%d. %s', i, name)])
        end

        if page < pages then
            choose('Next')
        end
    end

    for _ = pages, 2, -1 do
        choose('Back')
    end

    choose('My wyvern')
    choose('A new colour (9800 gil)')
    assert(menu['blue (now)'] and not menu['black'])
    choose('Never mind')
    assert(gil == 50000)
end

local function sixth()
    talk(player)
    choose('Next')
    choose('6. ' .. name)
end

vars['[Wyv]U'] = 254
talk(player)
roster[6], roster[7] = roster[7], roster[6]
choose('Next')
choose('6. ' .. name)
choose('A new colour (9800 gil)')
choose('black')
assert(vars['[Wyv]C42'] == 7 and not vars['[Wyv]C49'] and not vars['[Wyv]C0'] and gil == 40200)
roster[6], roster[7] = roster[7], roster[6]
sixth()
choose('A new colour (9800 gil)')
choose('black (now)')
assert(gil == 40200)
sixth()
choose('A new name (9800 gil)')
talk(player)
assert(state.event == 130 and gil == 40200)
finish(player, 130, utils.EVENT_CANCELLED_OPTION)
assert(not vars['[Wyv]N42'] and gil == 40200)
sixth()
choose('A new name (9800 gil)')
talk(player)
finish(player, 130, 10)
finish(player, 130, 11)
assert(vars['[Wyv]N42'] == 11 and gil == 30400)
gil = 9799
sixth()
choose('A new colour (9800 gil)')
choose('red')
assert(gil == 9799 and vars['[Wyv]C42'] == 7)
print(string.format('PASS: 65 roster sizes, colours, names, fees. Longest quoted menu: %d bytes.', longest))
