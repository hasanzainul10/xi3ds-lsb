-----------------------------------
-- Wyvern names and colours (XI: Forever Offline, 2026-11-30; the user, from Harley's suggestion)
--
-- Fouvia in Norg (the game's wyvern name changer) serves every job now, and for your squad too:
--   * Talk to her: pick a wyvern (your own, or a squad mate's), then "A new name" or "A new colour". 9,800 gil each.
--   * A new name: talk to her once more and pick it from the game's list of wyvern names (the retail menu).
--   * A new colour: one of the colours you have unlocked. It shows the next time that wyvern is called.
-- Eight colours, one per weather: water is the game's own blue (always yours); fire red, ice white, wind green,
-- earth gold, thunder purple, light pearl and dark black each unlock after 50 monsters defeated in that weather
-- (either strength of it) while your wyvern or a squad mate's wyvern is out. !wyvern shows what you have.
--
-- Saved in your char vars: [Wyv]C<n> colour (1-7, 0 = blue), [Wyv]N<n> a squad mate's wyvern name (a pet_name id;
-- your own wyvern's name stays the game's own record), n = 0 for yours or the squad mate's id. [Wyv]U = unlocked
-- colours (bits 1-7), [Wyv]K<1-7> = defeats counted. The map server applies them when a wyvern appears
-- (src/map/utils/petutils.cpp applyWyvernLook); the colours themselves are model copies the launcher puts in the game
-- (wyvern_colours.py in the kit), so the order below must match both.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('xifo_wyvern_looks')

local PRICE      = 9800
local KILLS      = 50
local RENAME_VAR = 'WyvRename' -- local var: the wyvern the next name is for (+1), armed by the menu
local RENAME_AT  = 'WyvRenameAt'

-- index = the colour number the map server uses
local COLOURS =
{
    [1] = { name = 'red',    element = 'fire',    weathers = { xi.weather.HOT_SPELL, xi.weather.HEAT_WAVE } },
    [2] = { name = 'white',  element = 'ice',     weathers = { xi.weather.SNOW, xi.weather.BLIZZARDS } },
    [3] = { name = 'green',  element = 'wind',    weathers = { xi.weather.WIND, xi.weather.GALES } },
    [4] = { name = 'gold',   element = 'earth',   weathers = { xi.weather.DUST_STORM, xi.weather.SAND_STORM } },
    [5] = { name = 'purple', element = 'thunder', weathers = { xi.weather.THUNDER, xi.weather.THUNDERSTORMS } },
    [6] = { name = 'pearl',  element = 'light',   weathers = { xi.weather.AURORAS, xi.weather.STELLAR_GLARE } },
    [7] = { name = 'black',  element = 'dark',    weathers = { xi.weather.GLOOM, xi.weather.DARKNESS } },
}

local BY_WEATHER = {}
for index, colour in ipairs(COLOURS) do
    for _, weather in ipairs(colour.weathers) do
        BY_WEATHER[weather] = index
    end
end

local W = {}
xi.xifoWyverns = W

-- (2026-12-04, Birkin07: his gold wyvern came out as another monster) the colours this PC's game really has. The
-- launcher writes wyvern_colours_config.lua at every PLAY after putting them in; the map server (petutils.cpp
-- applyWyvernLook) shows a colour only when W.ready[colour] is true, else the game's own blue. No file (an older
-- launcher, or a server started by hand): every colour counts as there, as before.
W.ready = nil
do
    local chunk = loadfile('modules/custom/lua/wyvern_colours_config.lua')
    local ok, cfg = false, nil
    if chunk then
        ok, cfg = pcall(chunk)
    end

    if ok and type(cfg) == 'table' and type(cfg.ready) == 'table' then
        W.ready = {}
        for index = 1, 7 do
            W.ready[index] = cfg.ready[index] == true
        end
    end
end

local function say(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function fouvia(player, text)
    player:printToPlayer('Fouvia : ' .. text, xi.msg.channel.NS_SAY)
end

local function isBot(player)
    if player:getCharVar('[Bot]Started') ~= 0 then
        return true
    end

    return BotIsBot ~= nil and BotIsBot(player:getID()) and true or false
end

W.unlocked = function(player, index)
    return index == 0 or math.floor(player:getCharVar('[Wyv]U') / 2 ^ index) % 2 == 1
end

W.colourName = function(index)
    return index == 0 and 'blue' or (COLOURS[index] and COLOURS[index].name or 'blue')
end

-- your squad mates: { { id, name, job } }
local function mates(player)
    local out = {}
    if type(GetSquad) ~= 'function' then
        return out
    end

    local ok, squad = pcall(GetSquad, player:getID())
    if ok and type(squad) == 'table' then
        for _, mate in ipairs(squad) do
            if mate.id and mate.name then
                table.insert(out, { id = mate.id, name = mate.name, job = mate.mjob })
            end
        end
    end

    return out
end

local function whoText(player, target)
    if target == 0 then
        return 'your wyvern'
    end

    for _, mate in ipairs(mates(player)) do
        if mate.id == target then
            return mate.name .. "'s wyvern"
        end
    end

    return 'that wyvern'
end

-----------------------------------
-- menus (the server's chat menus: a new menu is sent a moment after the old one closes)
-----------------------------------
local function sendLater(player, menu)
    player:timer(50, function(p)
        p:customMenu(menu)
    end)
end

local function pay(player)
    if player:getGil() < PRICE then
        fouvia(player, string.format("Yeh need %d gil fer that. Come back when yeh 'ave it.", PRICE))
        return false
    end

    player:delGil(PRICE)
    return true
end

local function colourMenu(player, target)
    local current = player:getCharVar('[Wyv]C' .. target)
    local options = {}
    for index = 0, #COLOURS do
        if W.unlocked(player, index) then
            local label = W.colourName(index) .. (index == current and ' (now)' or '')
            table.insert(options, { label, function(p)
                if index == current then
                    fouvia(p, "It's already that colour, innit.")
                    return
                end

                if not pay(p) then
                    return
                end

                p:setCharVar('[Wyv]C' .. target, index)
                fouvia(p, string.format('There. %s is %s now. Call it again an\' see.', whoText(p, target), W.colourName(index)))
            end })
        end
    end

    table.insert(options, { 'Never mind', function(p) end })
    return { title = string.format('A new colour for %s (%d gil)', whoText(player, target), PRICE), options = options }
end

local function whatMenu(player, target)
    return
    {
        title = 'Fouvia: what for ' .. whoText(player, target) .. '?',
        options =
        {
            { string.format('A new name (%d gil)', PRICE), function(p)
                if p:getGil() < PRICE then
                    fouvia(p, string.format("Yeh need %d gil fer that. Come back when yeh 'ave it.", PRICE))
                    return
                end

                p:setLocalVar(RENAME_VAR, target + 1)
                p:setLocalVar(RENAME_AT, os.time())
                fouvia(p, string.format('Righ\'. Talk to me again an\' pick a name fer %s.', whoText(p, target)))
            end },
            { string.format('A new colour (%d gil)', PRICE), function(p)
                sendLater(p, colourMenu(p, target))
            end },
            { 'Never mind', function(p) end },
        },
    }
end

local function whoMenu(list, page)
    -- CHAT_STD carries 150 bytes including the quotes around each choice.
    -- Keep the roster stable between pages. The client echoes the label, not the card id.
    local perPage = 4
    local pages = math.max(1, math.ceil(#list / perPage))
    local options = {}
    if page == 1 then
        table.insert(options, { 'My wyvern', function(p)
            sendLater(p, whatMenu(p, 0))
        end })
    else
        table.insert(options, { 'Back', function(p)
            sendLater(p, whoMenu(list, page - 1))
        end })
    end

    local first = (page - 1) * perPage + 1
    for i = first, math.min(#list, first + perPage - 1) do
        local mate = list[i]
        local name = string.gsub(mate.name, '[%c"]', '?')
        table.insert(options, { string.format('%d. %.15s', i, name), function(p)
            sendLater(p, whatMenu(p, mate.id))
        end })
    end

    if page < pages then
        table.insert(options, { 'Next', function(p)
            sendLater(p, whoMenu(list, page + 1))
        end })
    end

    table.insert(options, { 'Colours', function(p)
        W.tell(p)
    end })
    return { title = string.format('Which wyvern? (%d/%d)', page, pages), options = options }
end

-----------------------------------
-- Fouvia: every job; the retail name list when a rename was chosen in the menu
-----------------------------------
local function renameArmed(player)
    local target = player:getLocalVar(RENAME_VAR)
    if target > 0 and os.time() - player:getLocalVar(RENAME_AT) <= 300 then
        return target - 1
    end

    return nil
end

m:addOverride('xi.zones.Norg.npcs.Fouvia.onTrigger', function(player, npc)
    if renameArmed(player) ~= nil then
        if player:getGil() < PRICE then
            player:setLocalVar(RENAME_VAR, 0)
            player:showText(npc, zones[xi.zone.NORG].text.FOUIVA_DIALOG + 9) -- You don't 'av enough gil.
            return
        end

        player:startEvent(130, 0, 0, 0, 0, 0, 0, player:getCharVar('ChangedWyvernName'))
        return
    end

    player:customMenu(whoMenu(mates(player), 1))
end)

m:addOverride('xi.zones.Norg.npcs.Fouvia.onEventFinish', function(player, csid, option, npc)
    if csid ~= 130 then
        return super(player, csid, option, npc)
    end

    local target = renameArmed(player)
    player:setLocalVar(RENAME_VAR, 0)
    if option == nil or option == utils.EVENT_CANCELLED_OPTION or option < 0 then
        return
    end

    if target == nil or not pay(player) then
        return
    end

    player:setCharVar('ChangedWyvernName', 1)
    if target == 0 then
        player:setPetName(xi.petType.WYVERN, option + 1)
    else
        player:setCharVar('[Wyv]N' .. target, option + 1)
    end

    fouvia(player, string.format("Done. %s answers to its new name the nex' time it's called.", whoText(player, target)))
end)

-----------------------------------
-- unlocking: defeats in each weather with a wyvern out
-----------------------------------
local function bodyCard(entity)
    local member = xi.v2 and xi.v2.member
    if member and type(member.cardOf) == 'function' then
        return member.cardOf(entity)
    end

    return nil
end

-- petutils.cpp asks at spawn. Fouvia saves the selection on the owner under the squad card ID.
function SquadWyvernLook(charId)
    local mate, ownerId = bodyCard(charId)
    local owner = mate and ownerId and GetPlayerByID(ownerId) or nil
    if not owner then
        return nil
    end

    return
    {
        colour = owner:getCharVar(string.format('[Wyv]C%d', mate)),
        nameId = owner:getCharVar(string.format('[Wyv]N%d', mate)),
    }
end

local function wyvernOut(player)
    local pet = player:getPet()
    if pet ~= nil and pet:getPetID() == xi.petId.WYVERN then
        return true
    end

    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        local ok, out = pcall(function()
            if member:getObjType() ~= xi.objType.TRUST then
                local mate, ownerId = bodyCard(member)
                if not mate or ownerId ~= player:getID() then
                    return false
                end
            end

            local matePet = member:getPet()
            return matePet ~= nil and matePet:getPetID() == xi.petId.WYVERN
        end)
        if ok and out then
            return true
        end
    end

    return false
end

W.count = function(player)
    local index = BY_WEATHER[player:getWeather()]
    if index == nil or W.unlocked(player, index) or not wyvernOut(player) then
        return
    end

    local kills = player:getCharVar('[Wyv]K' .. index) + 1
    player:setCharVar('[Wyv]K' .. index, kills)
    local colour = COLOURS[index]
    if kills >= KILLS then
        player:setCharVar('[Wyv]U', player:getCharVar('[Wyv]U') + 2 ^ index)
        say(player, string.format('Your wyverns can be %s now (%s weather). Fouvia in Norg will paint them: yours and your squad\'s.',
            colour.name, colour.element))
    elseif kills == math.floor(KILLS / 2) then
        say(player, string.format('Wyvern colour %s (%s weather): %d of %d.', colour.name, colour.element, kills, KILLS))
    end
end

m:addOverride('xi.mob.onMobDeathEx', function(mob, player, isKiller, isWeaponSkillKill)
    super(mob, player, isKiller, isWeaponSkillKill)

    if player == nil or not player:isPC() or mob:getMaster() ~= nil or isBot(player) then
        return
    end

    local ok, err = pcall(W.count, player)
    if not ok then
        print('[wyvern_looks] ' .. tostring(err))
    end
end)

W.tell = function(player)
    local parts = { 'blue (water: always)' }
    for index, colour in ipairs(COLOURS) do
        if W.unlocked(player, index) then
            table.insert(parts, colour.name .. ' (' .. colour.element .. ')')
        else
            table.insert(parts, string.format('%s (%s weather %d/%d)', colour.name, colour.element,
                player:getCharVar('[Wyv]K' .. index), KILLS))
        end
    end

    -- (2026-12-02, Harley: the line stopped at "purple") a chat line is cut after about 150 characters: one colour a line
    say(player, 'Wyvern colours:')
    for _, part in ipairs(parts) do
        say(player, '  ' .. part)
    end
    say(player, 'A colour unlocks after ' .. KILLS .. ' defeats in its weather with your wyvern or a squad mate\'s wyvern out.')
    say(player, 'Fouvia in Norg names and paints wyverns (' .. PRICE .. ' gil), for every job.')
end

local command = {}
command.cmdprops = { permission = 0, parameters = '' }
command.onTrigger = function(player)
    W.tell(player)
end

xi.module.registerCommand('wyvern', command)

return m
