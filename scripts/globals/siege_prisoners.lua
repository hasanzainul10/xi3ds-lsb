-----------------------------------
-- The prisoners of Besieged: who can be taken, the cells, and the way home
-- See modules/besieged/README.md. LSB has the prisoners as NPCs without a place in Mamook, Halvung and Arrapago Reef.
-- Sources: wiki.ffo.jp, wikiwiki.jp/ffxi, the 2007 Besieged wiki on atwiki.jp, BG-Wiki, and the client's own lines.
-- Adapted from Ranyxia's solo Besieged.
-----------------------------------
require('scripts/globals/appraisal')
require('scripts/globals/besieged')
require('scripts/globals/npc_util')
-----------------------------------
xi = xi or {}
xi.siege = xi.siege or {}
xi.siege.prisoners = xi.siege.prisoners or {}

local prisoners  = xi.siege.prisoners
local stronghold = xi.besieged.stronghold
local city       = xi.zone.AL_ZAHBI
local boxOrigin  = 91 -- free in LSB's list. 92 is Hishahma's

-- npc, others: numbers in Al Zahbi. others go missing too, because their service depends on the prisoner (BG-Wiki, wiki.ffo.jp).
-- lines: the first of the client's lines in the cells (Mamook, Halvung, Arrapago), the thanks there, the thanks in town
-- The order is that of LSB's NPCs in the strongholds. Generals: the bit of LSB's GeneralsCaptured
local list =
{
    { name = 'Kahah Hobichai', npc = 480, others = { 485 },           lines = { 0, 3, 4 } },       -- Smiths' Guild
    { name = 'Allard',         npc = 479, others = { 483 },           lines = { 6, 9, 10 } },      -- Weavers' Guild
    { name = 'Zafif',          npc = 481, others = { 484 },           lines = { 12, 15, 16 } },    -- Goldsmiths' Guild
    { name = 'Chayaya',        npc = 478, others = { 486 },           lines = { 18, 21, 22 } },    -- Carpenters' Guild
    { name = 'Dahaaba',        npc = 507, others = { 508 },           lines = { 24, 27, 28 } },    -- her chocobo
    { name = 'Chochoroon',     npc = 500, others = { 559 },           lines = { 30, 33, 34 } },    -- donations
    { name = 'Shihu-Danhu',    npc = 509, others = {},                lines = { 35, 38, 39 } },
    { name = 'Suldiran',       npc = 510, others = {},                lines = { 40, 43, 44 } },
    { name = 'Djinabaha',      npc = 498, others = { 493, 494, 495 }, lines = { 45, 48, 49 } },    -- auction counters
    { name = 'Dabigo',         npc = 499, others = { 496, 497 },      lines = { 51, 54, 55 } },    -- deliveries
    { name = 'Rughadjeen',     npc = 501, others = {},                lines = { 57, 60, 61 }, bit = 0 },
    { name = 'Gadalar',        npc = 502, others = {},                lines = { 68, 71, 72 }, bit = 1 },
    { name = 'Mihli Aliapoh',  npc = 503, others = {},                lines = { 79, 82, 83 }, bit = 2 },
    { name = 'Zazarg',         npc = 504, others = {},                lines = { 91, 94, 95 }, bit = 3 },
    { name = 'Najelith',       npc = 505, others = {},                lines = { 102, 105, 106 }, bit = 4 },
}

-- 2220: Lamian Bone Key, without a name in LSB's list.
-- from, to: the cells. first: Kahah Hobichai's NPC there. key: the cells' key, drops in the stronghold
local places =
{
    [stronghold.MAMOOK  ] = { zone = xi.zone.MAMOOK, name = 'Mamook', from = 501, to = 516, first = 517, text = 7366, key = xi.item.MAMOOK_BLACKSCALE_KEY },
    [stronghold.HALVUNG ] = { zone = xi.zone.HALVUNG, name = 'Halvung', from = 466, to = 485, first = 527, text = 7265, key = xi.item.HALVUNG_BRASS_KEY },
    [stronghold.ARRAPAGO] = { zone = xi.zone.ARRAPAGO_REEF, name = 'Arrapago Reef', from = 550, to = 567, first = 574, text = 7366, key = 2220 },
}

local cityText = 7634

-- The client's lines at the cells, counted from "text"
local line =
{
    LOCKED     = 113,
    NOT_NEEDED = 117,
    OPENED     = 119,
    FAILED     = 120,
    TRAP       = 121,
    WEAK       = 124,
    CLOSER     = 125,
    FREE       = 126,
}

-- wikiwiki.jp: chance to open, chance of a trap, minutes of weakness. Thieves only
local tools =
{
    { item = xi.item.SKELETON_KEY,        open = 50, trap = 20, minutes = 20 },
    { item = xi.item.LIVING_KEY,          open = 40, trap = 40, minutes = 10 },
    { item = xi.item.SET_OF_THIEFS_TOOLS, open = 10, trap = 50, minutes = 5 },
}

-- wiki.ffo.jp, since September 2011
local standing = { general = 3000, other = 1500 }

-- wikiwiki.jp: what Chochoroon makes of the ??? Box. The shares are a GUESS. Two lubricants and one oil on the wiki aren't clear, so they are missing
xi.appraisal.appraisalItems[xi.item.UNAPPRAISED_BOX][boxOrigin] =
{
    items =
    {
        { 10, xi.item.FLASHBULB               },
        { 10, xi.item.STROBE                  },
        { 10, xi.item.SCANNER                 },
        { 10, xi.item.ANALYZER                },
        { 10, xi.item.HEAT_SEEKER             },
        { 10, xi.item.HEATSINK                },
        { 10, xi.item.HI_POTION_P1            },
        { 10, xi.item.ETHER_P1                },
        { 10, xi.item.HI_RERAISER             },
        { 10, 1882                            }, -- flaxseed oil
        { 10, xi.item.IRON_SHEET              },
        { 10, xi.item.STEEL_INGOT             },
        { 10, xi.item.LUMP_OF_TAMA_HAGANE     },
        { 10, xi.item.PINCH_OF_DRIED_MUGWORT  },
        { 10, xi.item.PHILOSOPHERS_STONE      },
        { 10, xi.item.JAR_OF_FIRESAND         },
        { 10, xi.item.BROKEN_SINGLE_HOOK_FISHING_ROD },
    },
}

-----------------------------------
-- Who is where
-- Captor: the army. Cell: the number of the door. Back: when somebody freed is home again
-----------------------------------
-- Only this event owns [Siege] in a single-map world. The core's regular
-- GetServerVariable runs a query every time, including in the combat loop.
-- Keep these private keys together and persist changes immediately.
xi.siege.values = xi.siege.values or {}
local values = xi.siege.values

local function get(name)
    if values[name] == nil then
        values[name] = GetServerVariable(string.format('[Siege]%s', name))
    end

    return values[name]
end

local function set(name, value)
    SetServerVariable(string.format('[Siege]%s', name), value)
    values[name] = value
end

xi.siege.get = get
xi.siege.set = set

local function idOf(zoneId, number)
    return bit.bor(0x1000000, bit.lshift(zoneId, 12), number)
end

prisoners.isCaptive = function(index)
    return get('Captor' .. index) > 0
end

-- A prisoner, or still on the way home
prisoners.isAway = function(index)
    return prisoners.isCaptive(index) or get('Back' .. index) > 0
end

-- The number in the list for a general, by LSB's bit
prisoners.ofGeneral = function(generalBit)
    return 11 + generalBit
end

prisoners.count = function(army)
    local count = 0
    for index = 1, #list do
        if get('Captor' .. index) == army then
            count = count + 1
        end
    end

    return count
end

-- LSB's scenes read this one
local function tellScenes()
    local mask = 0
    for index, person in ipairs(list) do
        if person.bit and prisoners.isAway(index) then
            mask = mask + bit.lshift(1, person.bit)
        end
    end

    SetVolatileServerVariable('[Besieged]GeneralsCaptured', mask)
end

-- Everybody else who isn't fighting. The game says that they leave when a battle starts. Doors, home points and the moogle stay
local bystanders = {}
for _, range in ipairs({ { 478, 515 }, { 552, 552 }, { 558, 579 }, { 582, 583 } }) do
    for number = range[1], range[2] do
        table.insert(bystanders, number)
    end
end

local function clearStreets(fighting)
    if fighting and not prisoners.before then
        prisoners.before = {}
        for _, number in ipairs(bystanders) do
            local npc = GetNPCByID(idOf(city, number))
            if npc then
                prisoners.before[number] = npc:getStatus()
                npc:setStatus(xi.status.DISAPPEAR)
            end
        end
    elseif not fighting and prisoners.before then
        for number, status in pairs(prisoners.before) do
            local npc = GetNPCByID(idOf(city, number))
            if npc then
                npc:setStatus(status)
            end
        end

        prisoners.before = nil
    end
end

local function show(number, visible)
    local npc = GetNPCByID(idOf(city, number))
    if npc then
        npc:setStatus(visible and xi.status.NORMAL or xi.status.DISAPPEAR)
    end
end

-- wikiwiki.jp: guilds, auction house, deliveries and the warp are closed during the battle
prisoners.refresh = function()
    local fighting = xi.siege.battle ~= nil
    clearStreets(fighting)

    for index, person in ipairs(list) do
        local here = not fighting and not prisoners.isAway(index)
        show(person.npc, here)
        for _, number in ipairs(person.others) do
            show(number, here)
        end

        for army, place in pairs(places) do
            local npc = GetNPCByID(idOf(place.zone, place.first + index - 1))
            if npc then
                local held = get('Captor' .. index) == army
                if held then
                    local door = GetNPCByID(idOf(place.zone, get('Cell' .. index)))
                    if door then
                        npc:setPos(door:getXPos(), door:getYPos() + 1.4, door:getZPos(), 0)
                    end
                end

                npc:setStatus(held and xi.status.NORMAL or xi.status.DISAPPEAR)
            end
        end
    end

    tellScenes()
end

prisoners.capture = function(index, army)
    if not list[index] or not places[army] or prisoners.isAway(index) then
        return false
    end

    -- An empty cell
    local place, taken = places[army], {}
    for other = 1, #list do
        if get('Captor' .. other) == army then
            taken[get('Cell' .. other)] = true
        end
    end

    local free = {}
    for number = place.from, place.to do
        if not taken[number] then
            table.insert(free, number)
        end
    end

    set('Cell' .. index, utils.randomEntry(free))
    set('Captor' .. index, army)
    if list[index].npc == 500 then
        SetServerVariable('[Besieged]ChochoroonCaptured', 1)
    end
    prisoners.refresh()

    return true
end

prisoners.release = function(index, atOnce)
    set('Captor' .. index, 0)
    set('Cell' .. index, 0)
    set('Back' .. index, atOnce and 0 or GetSystemTime() + 3456) -- one day in Vana'diel (wiki.ffo.jp)
    if atOnce then
        if list[index].npc == 500 then
            SetServerVariable('[Besieged]ChochoroonCaptured', 0)
        end

        prisoners.refresh()
    else
        tellScenes()
    end
end

-- Every ten seconds
prisoners.homecoming = function()
    local now, changed = GetSystemTime(), false
    for index = 1, #list do
        local back = get('Back' .. index)
        if back > 0 and now >= back then
            set('Back' .. index, 0)
            if list[index].npc == 500 then
                SetServerVariable('[Besieged]ChochoroonCaptured', 0)
            end

            changed = true
        end
    end

    if changed then
        prisoners.refresh()
    end
end

-----------------------------------
-- The cells
-----------------------------------
local function whoIsIn(door)
    local zoneId = door:getZoneID()
    for index = 1, #list do
        local army = get('Captor' .. index)
        if army > 0 and places[army].zone == zoneId and door:getID() == idOf(zoneId, get('Cell' .. index)) then
            return index, places[army]
        end
    end

    for _, place in pairs(places) do
        if place.zone == zoneId then
            return nil, place
        end
    end
end

prisoners.onDoorTrigger = function(player, door)
    local index, place = whoIsIn(door)
    if not place then
        return
    end

    if index then
        local army = get('Captor' .. index)
        player:messageSpecial(place.text + list[index].lines[1] + army - 1)
    end

    player:messageSpecial(place.text + line.LOCKED, place.key)
end

local function free(player, door, index, place)
    local person = list[index]
    door:openDoor(10)
    prisoners.release(index)
    player:addCurrency('imperial_standing', person.bit and standing.general or standing.other)
    player:messageSpecial(place.text + person.lines[2])
    player:messageSpecial(place.text + line.FREE)
    player:setCharVar('[Siege]Thanks' .. index, 1)

    door:timer(8000, function()
        prisoners.refresh()
    end)
end

prisoners.onDoorTrade = function(player, door, trade)
    local index, place = whoIsIn(door)
    if not place then
        return
    end

    if not index then
        player:messageSpecial(place.text + line.NOT_NEEDED)
        return
    elseif player:hasStatusEffect(xi.effect.WEAKNESS) then
        player:messageSpecial(place.text + line.WEAK)
        return
    elseif player:checkDistance(door) > 6 then
        player:messageSpecial(place.text + line.CLOSER)
        return
    end

    if npcUtil.tradeHasExactly(trade, { { place.key, 1 } }) then
        if player:confirmTrade() then
            free(player, door, index, place)
        end

        return
    end

    if player:getMainJob() ~= xi.job.THF and player:getSubJob() ~= xi.job.THF then
        return
    end

    for _, tool in ipairs(tools) do
        if npcUtil.tradeHasExactly(trade, { { tool.item, 1 } }) then
            if not player:confirmTrade() then
                return
            end

            local roll = math.randomInt(1, 100)
            if roll <= tool.open then
                player:messageName(place.text + line.OPENED, player, tool.item)
                free(player, door, index, place)
            elseif roll <= tool.open + tool.trap then
                player:messageName(place.text + line.TRAP, player, tool.item)
                player:addStatusEffect(xi.effect.WEAKNESS, { power = 1, duration = tool.minutes * 60, origin = player })
            else
                player:messageName(place.text + line.FAILED, player, tool.item)
            end

            return
        end
    end
end

-- Whoever opened the cell gets a ??? Box in town, one from each
local function onTownTrigger(player, npc)
    if xi.siege.battle then
        return
    end

    for index, person in ipairs(list) do
        if npc:getID() == idOf(city, person.npc) and not prisoners.isAway(index) and player:getCharVar('[Siege]Thanks' .. index) == 1 then
            local ID = zones[city]
            if player:getFreeSlotsCount() == 0 or not player:addItem({ id = xi.item.UNAPPRAISED_BOX, appraisal = boxOrigin }) then
                player:messageSpecial(ID.text.ITEM_CANNOT_BE_OBTAINED, xi.item.UNAPPRAISED_BOX)
                return
            end

            player:setCharVar('[Siege]Thanks' .. index, 0)
            player:showText(npc, cityText + person.lines[3])
            player:messageSpecial(ID.text.ITEM_OBTAINED, xi.item.UNAPPRAISED_BOX)
        end
    end
end

prisoners.prepare = function()
    for _, person in ipairs(list) do
        local npc = GetNPCByID(idOf(city, person.npc))
        if npc then
            npc:removeListener('SIEGE_THANKS')
            npc:addListener('ON_TRIGGER', 'SIEGE_THANKS', onTownTrigger)
        end
    end

    prisoners.refresh()
end

prisoners.onTownTrigger = onTownTrigger
prisoners.list          = list
prisoners.places        = places
