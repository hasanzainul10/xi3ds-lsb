-----------------------------------
-- FFXI Offline: Fields of Valor / Grounds of Valor without the buffs.
--
-- Pages, tabs, gil and the experience reward work as normal, and so do the book's teleports
-- (Repatriation, Homing Instinct) and Cancel regime.
-- Turned off:
--   * Field Support buffs bought with tabs: Circumspection (sneak/invisible), Reraise I-III, Regen, Refresh,
--     Protect, Shell, Haste and the food options.
--   * Trust cipher purchases (Koru-Moru, Sakura): Trusts are not part of this server.
--   * The random Grounds of Valor prowess buffs (casket rate, skill-up rate, crystal yield, treasure hunter,
--     attack speed, HP/MP, accuracy, attack, magic, cure potency, weapon skill damage, killer) and their lines.
--   * (2026-12-01, silenthill27) the "Prowess" repeat-clear counter too, and with it the page reward raised up to
--     double: all of it came with the December 2011 Grounds of Valor update (99 era), so pages pay the era reward.
-- Page exp: multiplied by "Experience from Fields/Grounds pages" on the launcher's Rates tab (0.125 = 1/8),
-- then capped like one era kill (200 up to level 50, 250 at 51-60, 300 at 61-75).
-- Squad mates out with you get the page's exp too (capped for their level); needs squad.lua 1.7+ (xi.squad.grantExp).
-- Picking a turned-off option in the book costs nothing and says so.
-- (2026-11-28) The launcher's "Field Support" switch (main.ENABLE_FIELD_SUPPORT) turns the Field Support buffs and food back on.
-- (2026-12-09, Hurami for a player: "the normal FoV/GoV experience rates, rather than the kill-based caps") The launcher's
-- "Retail page EXP" switch (main.FOV_RETAIL_EXP, off by default): a finished page gives its full experience reward as on
-- retail (the page's reward, times the page rate only when that is above 1), with no one-kill cap. Iron, Steel and
-- Silver characters keep the era cap. A page rate of 0 still means no page exp.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/regimes')
-----------------------------------
local m = Module:new('fov_no_buffs')

-- book menu option numbers (from scripts/globals/regimes.lua) that are turned off
local blocked =
{
    [xi.regime.type.FIELDS] =
    {
        [ 37] = true, [ 53] = true, [ 69] = true, [ 85] = true, [101] = true,  -- reraise, regen, refresh, protect, shell
        [117] = true, [133] = true, [149] = true, [165] = true,               -- food
        [181] = true, [197] = true,                                           -- trust ciphers
    },
    [xi.regime.type.GROUNDS] =
    {
        [ 36] = true,                                                         -- circumspection
        [ 68] = true, [ 84] = true, [100] = true,                             -- reraise I-III
        [116] = true, [132] = true, [148] = true, [164] = true, [180] = true, -- regen, refresh, protect, shell, haste
        [196] = true, [212] = true, [228] = true, [244] = true, [260] = true, [276] = true, -- food
        [292] = true, [308] = true,                                           -- trust ciphers
    },
}

local trustCipher =
{
    [xi.regime.type.FIELDS]  = { [181] = true, [197] = true },
    [xi.regime.type.GROUNDS] = { [292] = true, [308] = true },
}

local prowessEffects =
{
    'PROWESS_CASKET_RATE', 'PROWESS_SKILL_RATE', 'PROWESS_CRYSTAL_YIELD', 'PROWESS_TH', 'PROWESS_ATTACK_SPEED',
    'PROWESS_HP_MP', 'PROWESS_ACC_RACC', 'PROWESS_ATT_RATT', 'PROWESS_MACC_MATK', 'PROWESS_CURE_POTENCY',
    'PROWESS_WS_DMG', 'PROWESS_KILLER',
}

m:addOverride('xi.regime.bookOnEventFinish', function(player, option, regimeType)
    local opt  = bit.band(option, 0x7FFFFFFF)
    local list = blocked[regimeType]
    -- (2026-11-28, RoflPidgey) the launcher's "Field Support" switch (main.ENABLE_FIELD_SUPPORT, off by default) lets the
    -- buffs and food be bought again; the trust ciphers stay off (no Trusts here)
    if list and list[opt] and (tonumber(xi.settings.main.ENABLE_FIELD_SUPPORT) or 0) == 1 and not trustCipher[regimeType][opt] then
        return super(player, option, regimeType)
    end

    if list and list[opt] then
        player:printToPlayer('That option is turned off on this server. No tabs were spent.', xi.msg.channel.SYSTEM_3)
        return
    end

    return super(player, option, regimeType)
end)

-- Era cap for one page's exp: the same as the era cap for one monster (era_exp.lua): 200 / 250 / 300.
-- (2026-11-20, Ricc: "pages only give 200 with the page rate at x3") a monster's exp is capped first and multiplied by its
-- rate afterwards; a page was multiplied first and capped afterwards, so a page rate above 1 did nothing once the cap
-- was reached. The cap now rises with the page rate when that is above 1 (x3: 600 / 750 / 900); at 1 or below it is
-- the same as before.
local function eraCap(level)
    local rate = math.max(1, tonumber(xi.settings.main.BOOK_EXP_RATE) or 1)
    local cap  = 300
    if level <= 50 then
        cap = 200
    elseif level <= 60 then
        cap = 250
    end

    return math.floor(cap * rate)
end

-- (2026-12-09) "Retail page EXP": the page's own reward (regimes.lua gave reward x BOOK_EXP_RATE), times the rate
-- only when that is above 1, and no cap. Off, or for a hardcore or Era character, the era cap above.
local function retailOn(player)
    if (tonumber(xi.settings.main.FOV_RETAIL_EXP) or 0) ~= 1 then
        return false
    end

    local mode = player and player.getCharVar and player:getCharVar('[HC]Mode') or 0
    return not ((mode >= 1 and mode <= 3) or (xi.hardcore and mode == xi.hardcore.ERA))
end

local function pageGain(player, pageExp, level)
    if retailOn(player) then
        local rate = tonumber(xi.settings.main.BOOK_EXP_RATE) or 1
        if rate <= 0 then
            return 0
        end

        return math.floor(pageExp / rate * math.max(1, rate) + 0.5)
    end

    return math.min(pageExp, eraCap(level))
end

local prowessBuff, prowessMessage = {}, {}
for _, name in ipairs(prowessEffects) do
    local effect = xi.effect[name]
    if effect then
        prowessBuff[effect]          = true
        prowessMessage[effect - 168] = true -- the game's "prowess" line for that buff (see regimes.lua)
    end
end

-- (2026-12-01) the repeat-clear counter: never given, so regimes.lua never raises the reward for repeat clears
-- (no line of its own, so it is not in prowessMessage)
if xi.effect.PROWESS then
    prowessBuff[xi.effect.PROWESS] = true
end

-- The page code is run with a stand-in for the player that forwards everything to the real one, except:
--   addExp:          held back, then capped and given to you and your squad mates below
--   addStatusEffect: the random Grounds prowess buffs and the repeat-clear counter are not given
--   messageBasic:    their "prowess" lines are not shown
-- The stand-in must never reach the engine itself: arguments that are the stand-in (or a table whose origin is the
-- stand-in, e.g. the Grounds repeat-clear counter's { power = n, origin = player }) are swapped for the real player.
-- Before this the counter's addStatusEffect failed and the page stopped right after "completed": no reward, and the
-- page stayed full and never finished.
local function realArgs(proxy, player, ...)
    -- LuaJIT (the map server): no table.pack / table.unpack, so select('#') and the global unpack
    local args = { n = select('#', ...), ... }
    for i = 1, args.n do
        local a = args[i]
        if rawequal(a, proxy) then
            args[i] = player
        elseif type(a) == 'table' and getmetatable(a) == nil and rawequal(a.origin, proxy) then
            local copy = {}
            for k, v in pairs(a) do
                copy[k] = v
            end

            copy.origin = player
            args[i] = copy
        end
    end

    return (unpack or table.unpack)(args, 1, args.n)
end

local function standIn(player, held)
    local proxy = {}
    return setmetatable(proxy, {
        __index = function(_, key)
            if key == 'addExp' then
                return function(_, amount)
                    held.exp = (held.exp or 0) + (tonumber(amount) or 0)
                end
            elseif key == 'addStatusEffect' then
                return function(_, effect, ...)
                    if prowessBuff[effect] then
                        return false
                    end

                    return player:addStatusEffect(effect, realArgs(proxy, player, ...))
                end
            elseif key == 'messageBasic' then
                return function(_, msg, ...)
                    if prowessMessage[msg] then
                        return
                    end

                    return player:messageBasic(msg, realArgs(proxy, player, ...))
                end
            end

            local value = player[key]
            if type(value) == 'function' then
                return function(_, ...)
                    return value(player, realArgs(proxy, player, ...))
                end
            end

            return value
        end,
    })
end

m:addOverride('xi.regime.checkRegime', function(player, mob, regimeId, index, regimeType)
    if not player then
        return super(player, mob, regimeId, index, regimeType)
    end

    -- (2026-12-01) a repeat-clear counter from before this change would still raise this page's pay: clear it first
    if regimeType == xi.regime.type.GROUNDS and xi.effect.PROWESS and player:hasStatusEffect(xi.effect.PROWESS) then
        player:delStatusEffectSilent(xi.effect.PROWESS)
    end

    local held = {}
    super(standIn(player, held), mob, regimeId, index, regimeType)

    -- belt and braces: no random prowess buff stays on
    if regimeType == xi.regime.type.GROUNDS then
        for effect in pairs(prowessBuff) do
            if player:hasStatusEffect(effect) then
                player:delStatusEffectSilent(effect)
            end
        end
    end

    -- the page's exp (already x "Experience from Fields/Grounds pages"), capped like one era kill (or, with
    -- "Retail page EXP" on, the full page reward)
    local pageExp = math.floor(held.exp or 0)
    if pageExp <= 0 then
        return
    end

    local mine = pageGain(player, pageExp, player:getMainLvl())
    if mine > 0 then
        player:addExp(mine)
    end

    -- squad mates out with you get the page's exp too, capped for their own level
    if xi.squad and xi.squad.activeMates and xi.squad.grantExp then
        local ok, mates = pcall(xi.squad.activeMates, player)
        if ok and type(mates) == 'table' then
            local names = {}
            for _, entry in ipairs(mates) do
                local gain = pageGain(player, pageExp, entry.mate:getMainLvl())
                local done = pcall(xi.squad.grantExp, player, entry.mate, entry.squadId, gain)
                if done then
                    table.insert(names, string.format('%s %d', entry.mate:getPacketName(), gain))
                end
            end

            -- (2026-12-12, Discord blitz) and the mates who are out as characters (modules/custom/v2/body.lua)
            local page = xi.v2 and xi.v2.body and xi.v2.body.page
            for _, b in ipairs(page and xi.squad.bodies and xi.squad.bodies(player) or {}) do
                local gain = pageGain(player, pageExp, b.entity:getMainLvl())
                local okP, paid = pcall(page, player, b.entity, b.mateId, gain)
                if okP and paid then
                    table.insert(names, string.format('%s %d', b.entity:getName(), gain))
                elseif not okP then
                    print('[fov] page exp for a squad mate: ' .. tostring(paid))
                end
            end

            if #names > 0 then
                player:printToPlayer('Page exp for your squad: ' .. table.concat(names, ', ') .. '.', xi.msg.channel.SYSTEM_3)
            end
        end
    end
end)

return m
