-----------------------------------
-- New Year (XI: Forever Offline seasonal event)
-----------------------------------
-- The retail New Year event (2003 on): each New Year a lucky creature and its family wander the outdoor zones, and
-- trading it anything gives a buff or a prize. Built in phases (the plan: "New Year for XI: Forever Offline: review
-- and plan"):
--   phase 0 (this file): the dates, the switches, the year's animal and !newyear
--   phase 1 (new_year_creatures.lua): the lucky creature families in the 25 field zones and their trades
--   phase 2 (new_year_gifts.lua): New Year's Gift, the children (Bunta, Jeanparmand, Pyru-Copyru) and Dilauriome's Hoary Spire
--   phase 3 (new_year_cards.lua): the Tenshodo card hunt (Overturned Soil and Goblin Riders, already in the zone data)
--   phase 4 (new_year_towns.lua): the towns (stall, Ake and Ome, Chacharoon's New Year's Pouch, Macchi Gazlitah)
--   phase 5 (new_year_world.lua): the world joins in (town talk, bot players, squad mates, festival_now.txt, a package)
--   phase 6 (new_year_extras.lua): the town decorations (!newyear peek), the Snake's tokens; Chacharoon's daily key
--     and voucher (new_year_towns.lua); using a New Year's Gift yourself (scripts/items/new_years_gift.lua)
--
-- The owner's choices (2026-12-18, "use the defaults"): retail dates by the PC's date; the creature follows the
-- real zodiac year and rotates through all 12 retail families; later years' prizes on (like Starlight and the Egg
-- Hunt); one family per zone, on wide scan; squad mates share trade buffs and count for the card hunt; no petrify;
-- a duplicate card gives no card instead of taking one; mounts in their years; the New Year's Pouch at Chacharoon.
--
-- Dates: December 31 to January 16 (the owner's pick, 2026-12-19; retail ran e.g. 2026: Dec 31 - Jan 12, 2025:
-- Dec 31 - Jan 15), the PC's local date, plus the one-off days in EXTRA, unless the launcher's Seasonal events setting
-- is Always on or Off (events_mode.lua), and never while its own New Year switch is off.
--
-- The year's animal: the event is named for the year it runs into (Dec 31, 2026 is already the 2027 event), and the
-- animal follows the Chinese zodiac by calendar year, as retail did (2027 = Sheep, like the very first event in 2003).
--
-- !newyear (your own character may use it, like !dollpeek):
--   !newyear                  is it on, why, the dates and this year's animal
--   !newyear on|off|auto      force the event on or off until the server restarts (auto = back to the dates)
--   !newyear animal <name>    try another year's family until the server restarts (!newyear animal auto = back)
--   !newyear where | route    phase 1: the family in this zone, and its route (new_year_creatures.lua)
--   !newyear soil [n]         phase 3: the card hunt's soil spots here (new_year_cards.lua)
--
-- NOT FROM RETAIL CAPTURES: the notice text is our own, in the chat log.
-----------------------------------
require('modules/module_utils')

local m = Module:new('new_year')

xi = xi or {}
xi.newYear = xi.newYear or {}
local N = xi.newYear

-- month * 100 + day, inclusive; the window runs over the turn of the year
N.START  = 1231
N.FINISH = 116

-- one-off extra days, yyyymmdd inclusive
N.EXTRA = {}

-- launcher switch name in events_config.lua
N.SWITCH = 'new_year'

-- The 12 zodiac animals, from the Rat (2020) on, each with the retail family that phase 1 uses.
-- years = the retail New Years that family appeared in; family = its names on the retail pages (leader first).
N.ANIMALS =
{
    { key = 'rat',     name = 'Rat',     years = { 2008 },       family = { 'Lucky Mouse', 'Lucky Rat' } },
    { key = 'ox',      name = 'Ox',      years = { 2009, 2021 }, family = { 'Felific Buffalo' } },
    { key = 'tiger',   name = 'Tiger',   years = { 2022 },       family = { 'Waghoba' } },
    { key = 'rabbit',  name = 'Rabbit',  years = { 2011, 2023 }, family = { 'Celebratory Coney', 'Harbinger Hare', 'Revelry Rarab', 'Bountiful Bunny', 'Rejoicing Rabbit' } },
    { key = 'dragon',  name = 'Dragon',  years = { 2012, 2024 }, family = { 'Dragatama', 'Wassailer Whitby', 'Lucky Ladon', 'Delightful Drake', 'Auspicious Ajattara' } },
    { key = 'snake',   name = 'Snake',   years = { 2013, 2025 }, family = { 'Fortuitous Leviathan', 'Gleeful Gukumatz', 'Celebratory Kukulkan' } },
    { key = 'horse',   name = 'Horse',   years = { 2014, 2026 }, family = { 'Mirthful Ixion', 'Gleeful Alicorn' } },
    { key = 'sheep',   name = 'Sheep',   years = { 2003, 2015 }, family = { 'Fortune Ram', 'Bless Ewe', 'Merry Mary', 'Happy Baabaa', 'Lucky Lamb' } },
    { key = 'monkey',  name = 'Monkey',  years = { 2004 },       family = { 'Papa Monkey', 'Mama Monkey', 'See-No-Evil', 'Hear-No-Evil', 'Speak-No-Evil' } },
    { key = 'rooster', name = 'Rooster', years = { 2005, 2017 }, family = { 'Smiling Chocobo', 'Felicitous Chocobo', 'Elated Cockatrice', 'Mirthful Hatchling' } },
    { key = 'dog',     name = 'Dog',     years = { 2006, 2018 }, family = { 'Festive Fenrir' } },
    { key = 'boar',    name = 'Boar',    years = { 2007, 2019 }, family = { 'Wood Bugard', 'Fire Bugard', 'Earth Bugard', 'Gold Bugard', 'Water Bugard' } },
}

local BY_KEY = {}
for _, a in ipairs(N.ANIMALS) do
    BY_KEY[a.key] = a
end

local state =
{
    active  = nil,
    force   = nil, -- nil = the dates (and the launcher), true / false = !newyear on / off
    animal  = nil, -- nil = the zodiac, or an animal key from !newyear animal
    lastDay = nil, -- the PC's date at the last check (yyyymmdd)
}
N.state = state

-----------------------------------
-- small helpers
-----------------------------------
local function channel(name, fallback)
    return (xi.msg and xi.msg.channel and xi.msg.channel[name]) or fallback
end

local SYS = channel('SYSTEM_3', 29)

local function tell(player, text)
    player:printToPlayer(text, SYS)
end

local function isBot(entity)
    return BotIsBot ~= nil and entity ~= nil and BotIsBot(entity:getID()) == true
end

local function today(t)
    return tonumber(os.date('%Y%m%d', t)) or 0
end

-----------------------------------
-- dates and the year's animal
-----------------------------------
N.inDates = function(t)
    local d  = os.date('*t', t)
    local md = d.month * 100 + d.day
    if md >= N.START or md <= N.FINISH then
        return true
    end

    local ymd = d.year * 10000 + md
    for _, e in ipairs(N.EXTRA) do
        if ymd >= e.start and ymd <= e.finish then
            return true
        end
    end

    return false
end

-- the year the event belongs to: late December already counts as the coming year
N.eventYear = function(t)
    local d = os.date('*t', t)
    if d.month == 12 and d.month * 100 + d.day >= N.START then
        return d.year + 1
    end

    return d.year
end

N.zodiac = function(year)
    return N.ANIMALS[((year - 2020) % 12) + 1]
end

N.animal = function(t)
    if state.animal and BY_KEY[state.animal] then
        return BY_KEY[state.animal]
    end

    return N.zodiac(N.eventYear(t))
end

-- on or off, and why (for !newyear)
N.check = function(t)
    if state.force ~= nil then
        return state.force, state.force and 'forced on with !newyear' or 'forced off with !newyear'
    end

    local mode = 'date'
    if xi.eventsMode and xi.eventsMode.get then
        mode = xi.eventsMode.get()
    end

    if mode == 'off' then
        return false, 'the launcher\'s Seasonal events setting is Off'
    elseif xi.eventsMode and xi.eventsMode.allowed and not xi.eventsMode.allowed(N.SWITCH) then
        return false, 'the launcher\'s New Year switch is off'
    elseif mode == 'on' then
        return true, 'the launcher\'s Seasonal events setting is Always on'
    end

    if N.inDates(t) then
        return true, 'it is between December 31 and January 16'
    end

    return false, 'it runs December 31 to January 16'
end

N.isActive = function(t)
    local on = N.check(t)
    return on
end

-- later phases hook in here: fn(on) runs whenever the event turns on or off (and once at server start)
N.listeners = N.listeners or {}
N.onChange = function(fn)
    table.insert(N.listeners, fn)
end

local function refresh(force)
    state.lastDay = today()
    local on = N.isActive()
    if on == state.active and not force then
        return
    end

    state.active = on
    local a = N.animal()
    print(string.format('[new_year] The New Year celebration is %s (%d, the Year of the %s)', on and 'on' or 'off', N.eventYear(), a.name))
    for _, fn in ipairs(N.listeners) do
        local ok, err = pcall(fn, on)
        if not ok then
            print('[new_year] ' .. tostring(err))
        end
    end
end

N.refresh = refresh

-----------------------------------
-- !newyear
-----------------------------------
local function familyText(a)
    return table.concat(a.family, ', ')
end

local function yearsText(a)
    local out = {}
    for _, y in ipairs(a.years) do
        table.insert(out, tostring(y))
    end

    return table.concat(out, ' and ')
end

N.command = function(player, a1, a2, a3)
    a1 = a1 and string.lower(a1) or nil
    a2 = a2 and string.lower(a2) or nil

    if a1 == 'on' or a1 == 'off' or a1 == 'auto' then
        if a1 == 'auto' then
            state.force = nil
        else
            state.force = (a1 == 'on')
        end

        refresh(true)
        local on, why = N.check()
        tell(player, string.format('The New Year celebration is now %s (%s). This lasts until the server restarts.', on and 'on' or 'off', why))
        return
    end

    if a1 == 'animal' then
        if a2 == nil or a2 == 'auto' then
            state.animal = nil
        elseif BY_KEY[a2] then
            state.animal = a2
        else
            local names = {}
            for _, a in ipairs(N.ANIMALS) do
                table.insert(names, a.key)
            end

            tell(player, 'Usage: !newyear animal <' .. table.concat(names, '|') .. '|auto>')
            return
        end

        refresh(true)
        local a = N.animal()
        tell(player, string.format('This New Year now uses the %s family (%s, from retail %s). This lasts until the server restarts.', a.name, familyText(a), yearsText(a)))
        return
    end

    -- later phases add their own words (phase 1: where, route)
    if a1 ~= nil and N.extraCommands and N.extraCommands[a1] then
        N.extraCommands[a1](player, a2, a3)
        return
    end

    if a1 ~= nil then
        local extra = {}
        for k in pairs(N.extraCommands or {}) do
            table.insert(extra, k)
        end

        table.sort(extra)
        tell(player, 'Usage: !newyear [on | off | auto | animal <name|auto>' .. (#extra > 0 and (' | ' .. table.concat(extra, ' | ')) or '') .. ']')
        return
    end

    local on, why = N.check()
    local a = N.animal()
    tell(player, string.format('The New Year celebration is %s: %s.', on and 'on' or 'off', why))
    tell(player, string.format('New Year %d is the Year of the %s%s: %s (from retail %s).', N.eventYear(), a.name,
        state.animal and ' (picked with !newyear animal)' or '', familyText(a), yearsText(a)))
end

xi.module.registerCommand('newyear', {
    cmdprops  = { permission = 0, parameters = 'sss' },
    onTrigger = function(player, a1, a2, a3)
        N.command(player, a1, a2, a3)
    end,
})

-----------------------------------
-- hooks
-----------------------------------
m:addOverride('xi.server.onServerStart', function()
    super()
    refresh(true)
end)

m:addOverride('xi.server.onJSTMidnight', function()
    super()
    refresh(false)
end)

-- the dates follow the PC's own midnight, so look again when the PC's date changes
m:addOverride('xi.server.onTimeServerTick', function()
    super()
    if state.lastDay ~= today() then
        refresh(false)
    end
end)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)
    if not state.active or isBot(player) then
        return
    end

    local day = today()
    if player:getCharVar('[NewYear]Notice') ~= day then
        player:setCharVar('[NewYear]Notice', day)
        local a = N.animal()
        tell(player, string.format('Happy New Year! Vana\'diel is welcoming the Year of the %s.', a.name))
    end
end)

return m
