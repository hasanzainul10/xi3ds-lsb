-----------------------------------
-- New Year: Phoenix's 2007 event, run by the launcher's switches (XI: Forever Offline)
-----------------------------------
-- (2026-12-23, Hurami: "replace our New Year event with Phoenix's") Phoenix's own New Year event
-- (modules/phoenix/lua/events/new_year_2007.lua, Kipling) replaces ours (custom/lua/new_year*.lua, switched off in
-- init.txt). Phoenix's event runs while xi.settings.main.NEW_YEAR_YEAR is 2007, from January 1 00:00 to January 15
-- 17:00 Japan time, or all year while NEW_YEAR_YEAR_ROUND is 1. This file sets those two from the launcher, before
-- Phoenix's own check on every time tick:
--   Seasonal events Off, or the launcher's New Year switch off  -> not running
--   Seasonal events Always on                                   -> running all year
--   Seasonal events On their dates (default)                    -> Phoenix's dates
--
-- !newyear (your own character, like !dollpeek):
--   !newyear              is it on, and why
--   !newyear on|off|auto  force it on or off until the server restarts (auto = back to the launcher's settings)
-----------------------------------
require('modules/module_utils')

local m = Module:new('new_year_phoenix')

xi = xi or {}
xi.newYearPhoenix = xi.newYearPhoenix or {}
local N = xi.newYearPhoenix

N.YEAR   = 2007          -- the only year Phoenix's event knows
N.SWITCH = 'new_year'    -- the launcher's switch in events_config.lua
N.READ_EVERY = 60        -- seconds between reads of the launcher's events_config.lua

local state = { force = nil, readAt = nil, year = 0, round = 0, why = '' }

-- (year, round, why) for the launcher's settings, or a !newyear force
N.decide = function()
    if state.force ~= nil then
        if state.force then
            return N.YEAR, 1, 'forced on with !newyear'
        end

        return 0, 0, 'forced off with !newyear'
    end

    local mode = 'date'
    if xi.eventsMode and xi.eventsMode.get then
        mode = xi.eventsMode.get()
    end

    if mode == 'off' then
        return 0, 0, 'the launcher\'s Seasonal events setting is Off'
    elseif xi.eventsMode and xi.eventsMode.allowed and not xi.eventsMode.allowed(N.SWITCH) then
        return 0, 0, 'the launcher\'s New Year switch is off'
    elseif mode == 'on' then
        return N.YEAR, 1, 'the launcher\'s Seasonal events setting is Always on'
    end

    return N.YEAR, 0, 'it runs January 1 00:00 to January 15 17:00, Japan time'
end

-- writes the two settings Phoenix's event reads; the launcher's file is read again at most once a minute
N.apply = function(now)
    now = now or os.time()
    if state.readAt == nil or now - state.readAt >= N.READ_EVERY then
        state.readAt = now
        state.year, state.round, state.why = N.decide()
    end

    xi.settings = xi.settings or {}
    xi.settings.main = xi.settings.main or {}
    xi.settings.main.NEW_YEAR_YEAR       = state.year
    xi.settings.main.NEW_YEAR_YEAR_ROUND = state.round
end

-- is the event running now (Phoenix's own dates, in Japan time)
N.running = function()
    if state.year ~= N.YEAR then
        return false
    end

    if state.round == 1 then
        return true
    end

    local month = JstMonth and JstMonth() or nil
    local day   = JstDayOfTheMonth and JstDayOfTheMonth() or nil
    local hour  = JstHour and JstHour() or nil
    if month == nil or day == nil or hour == nil then
        return false
    end

    return month == 1 and (day < 15 or (day == 15 and hour < 17))
end

local function tell(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

N.command = function(player, a1)
    a1 = a1 and string.lower(a1) or nil

    if a1 == 'on' or a1 == 'off' or a1 == 'auto' then
        if a1 == 'auto' then
            state.force = nil
        else
            state.force = (a1 == 'on')
        end

        state.readAt = nil
        N.apply()
        tell(player, string.format('The New Year celebration is now %s (%s). It changes within a few seconds and lasts until the server restarts.',
            N.running() and 'on' or 'off', state.why))
        return
    end

    if a1 ~= nil then
        tell(player, 'Usage: !newyear [on | off | auto]')
        return
    end

    state.readAt = nil
    N.apply()
    tell(player, string.format('The New Year celebration (the Year of the Sheep) is %s: %s.', N.running() and 'on' or 'off', state.why))
end

xi.module.registerCommand('newyear', {
    cmdprops  = { permission = 0, parameters = 's' },
    onTrigger = function(player, a1)
        N.command(player, a1)
    end,
})

-- custom/late loads after phoenix/lua, so these run before Phoenix's own overrides (super)
m:addOverride('xi.server.onServerStart', function()
    N.apply()
    super()
end)

m:addOverride('xi.server.onTimeServerTick', function()
    N.apply()
    super()
end)

return m
