-----------------------------------
-- Quest waits (XI: Forever Offline, 2026-11-18; Frost, Miniberg, Yache asked)
--
-- A launcher switch (CONFIG > Rates, "Short quest waits", on by default) shortens waits that only make sense on a
-- busy retail server. Off = the era waits again. The launcher writes modules/custom/lua/quest_waits_config.lua.
--   * Chocobo's Wounds: era = one Vana'diel day between feedings (about 58 minutes, six times); short = 1 minute.
--   * The Fanged One (RNG): era = the old tiger wanders for about 3.5 minutes before it dies; short = about 1 minute.
--   * Forge Your Destiny (SAM, Mumeito): era = three Vana'diel days at the forge (about 2.9 hours); short = 1 hour.
--   * Yomi Okuri (SAM AF2, 2026-12-04): era = the next Japanese midnight after The Sacred Katana; short = a zone.
--   * Relic weapons (Switchstix, 2026-12-04): era = Japanese midnight / 7 days / 84 hours; short = under an hour / 2 h / 1 h.
--     His pause after handing back a second or third stage weapon (2026-12-24, Zellious): era = until the next conquest
--     tally; short = an hour. He says how long it is either way.
--   * ENMs (2026-12-05, Phenomffxi): era = 5 days before the same key item again (Monarch Beard, Censers, Zephyr Fan,
--     Miasma Filter, Astral Covenant, Gate Dial / Operating Lever); short = 1 hour.
--   * A Thief in Norg!? (SAM AF3, 2026-12-07, Jaymz): era = the helm is repaired at Japanese midnight; short = 1 minute.
--   * Chasing Quotas (DRG AF2, 2026-12-11, Minx): era = Ceraulian waits for Japanese midnight; short = 1 minute.
--   * Smoke on the Mountain (2026-12-11, koaka_koala): era = the meat cooks for a Vana'diel day; short = 1 minute.
--   * Sin Hunting (RNG AF1, 2026-12-12, Minx): era = the ??? in Jugner Forest only answers on a full moon; short = a
--     Vana'diel hour after Alexius sends you there (a full moon still works at once).
--   * Enveloped in Darkness (RDM AF2, 2026-12-06, Josh): era = the buried boots wait for Japanese midnight; short = 30 s.
--   * Missionary Man and The Missing Piece (2026-12-17, mark devlin): era = Mulaujeant's statue and Charlaimagnat's
--     study of the tablet wait for Japanese midnight; short = 1 minute.
--   * 18 more quests that wait for Japanese midnight (2026-12-17, Meli's list; Hurami: "make them all an hour"):
--     short = an hour. The list and how it is done are at HOUR_WAIT_FILES below.
--   * Requiem of Sin (2026-12-05, Phenomffxi): era = the next conquest tally for a new letter; short = about an hour
--     (checked at log in and at each zone change).
--   * Cosmo-Cleanse (2026-12-21, Sethy): era = 71 hours between two Limbus entries (as Phoenix); short = 1 hour, the
--     same as Rhapsody in Mauve gives. Sagheera and the alliance entry ask xi.questWaits.cosmoCleanseHours().
--   * Lamian Fang Key (2026-12-23, Trinn, FalconX51, Albe; Hurami: yes): era = one key from the ??? in Caedarva Mire
--     per conquest tally; short = one per Vana'diel day, the wait retail has had since March 2012.
-- Both store the wait as a real time (seconds), so switching mid-quest never leaves anyone stuck.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('quest_waits')

local function shortWaits()
    package.loaded['modules/custom/lua/quest_waits_config'] = nil
    local ok, cfg = pcall(require, 'modules/custom/lua/quest_waits_config')
    if ok and type(cfg) == 'table' and cfg.short ~= nil then
        return cfg.short == true
    end

    return true -- (no file yet: the default)
end

-- (2026-12-21, Sethy) Cosmo-Cleanse: hours between two cleanses with short waits on, nil with them off (then the
-- caller keeps main.COSMO_CLEANSE_WAIT_HOURS). The wait is counted from the last cleanse's time, so the switch applies
-- at once either way.
xi.questWaits = xi.questWaits or {}
xi.questWaits.cosmoCleanseHours = function()
    if shortWaits() then
        return 1
    end

    return nil
end

-- seconds until the next Vana'diel day starts (a Vana'diel hour = 144 s, a minute = 2.4 s)
local function toNextVanaDay()
    return math.max(60, math.floor((24 - VanadielHour()) * 144 - VanadielMinute() * 2.4))
end

-- [jst-short begin]
-- (2026-12-17, mark devlin, Meli; Hurami: "add them to the short quest waits, make them all an hour") The era modules
-- of these 18 quests make an NPC wait for the next Japanese midnight (up to a day; retail made most of them a minute in
-- 2014-2016). Each one asks JstMidnight() for the time at the moment its wait starts, so with short waits those files
-- get "an hour from now" (never later than the real midnight). Every other caller gets the real time, and with short
-- waits off nothing changes. A wait that was already running keeps the time it was given (the next midnight at most).
local HOUR_WAIT_FILES =
{
    'ahturhgan/delivering_the_goods',
    'ahturhgan/got_it_all',
    'ahturhgan/vanishing_act',
    'hiddenquests/crafted_corsair_artifact',
    'hiddenquests/crafted_magus_artifact',
    'hiddenquests/crafted_puppetry_artifact',
    'jeuno/apocalypse_nigh',
    'jeuno/shadows_of_the_departed',
    'jeuno/storms_of_fate',
    'jeuno/the_circle_of_time',
    'jeuno/your_crystal_ball',
    'otherareas/better_the_demon_you_know',
    'otherareas/give_a_moogle_a_break',
    'otherareas/its_raining_mannequins',
    'otherareas/moogles_in_the_wild',
    'otherareas/the_moogles_picnic',
    'windurst/a_greeting_cardian',
    'windurst/blue_ribbon_blues',
}
local SHORT_JST_WAIT = 3600

-- is the function `level` steps up the call stack in one of those files?
local function jstCallerIsHourWait(level)
    local info   = debug and debug.getinfo and debug.getinfo(level, 'S')
    local source = info and type(info.source) == 'string' and info.source:gsub('\\', '/'):lower() or ''
    for _, name in ipairs(HOUR_WAIT_FILES) do
        if source:find('modules/era/lua/quests/' .. name .. '.lua', 1, true) then
            return true
        end
    end

    return false
end

-- the game's own JstMidnight, kept once (so loading this file again never wraps our own wrapper)
QW_REAL_JST_MIDNIGHT = QW_REAL_JST_MIDNIGHT or JstMidnight
if type(QW_REAL_JST_MIDNIGHT) == 'function' then
    JstMidnight = function(...)
        local midnight = QW_REAL_JST_MIDNIGHT(...)
        local okShort, short = pcall(shortWaits)
        -- 3 = whoever called JstMidnight (1 is jstCallerIsHourWait, 2 is this function)
        if okShort and short and type(midnight) == 'number' and jstCallerIsHourWait(3) then
            return math.min(midnight, GetSystemTime() + SHORT_JST_WAIT)
        end

        return midnight
    end
end
-- [jst-short end]

-- every handler of another copy of the same quest (same id), so only `keep` answers; returns how many were taken out
local function dropOtherCopies(keep)
    local lookup = InteractionGlobal and InteractionGlobal.lookup
    if not (lookup and type(lookup.data) == 'table' and keep and keep.id) then
        return 0
    end

    local dropped = 0
    for _, zoneData in pairs(lookup.data) do
        for _, byName in pairs(zoneData) do
            if type(byName) == 'table' then
                for _, entries in pairs(byName) do
                    if type(entries) == 'table' then
                        for i = #entries, 1, -1 do
                            local entry = entries[i]
                            if type(entry) == 'table' and type(entry.container) == 'table' and entry.container ~= keep and
                                entry.container.id == keep.id then
                                table.remove(entries, i)
                                dropped = dropped + 1
                            end
                        end
                    end
                end
            end
        end
    end

    return dropped
end

m:addOverride('xi.server.onServerStart', function()
    -- (2026-11-30, Kroked's log) an earlier module's failing start step no longer skips this one; it is logged
    local okStart, result = pcall(super)
    if not okStart then
        print('[quest_waits] an earlier server-start step failed: ' .. tostring(result))
        result = nil
    end

    local short = shortWaits()
    local ourChocobosWounds = nil

    -- Chocobo's Wounds: take the retail quest (real-time Timer) and set the wait after each feeding ourselves. The era
    -- module had replaced it with a Vana'diel day check; this keeps that wait in era mode, measured in real seconds.
    -- modifyInteractionEntry loads the quest file again, so the era module's feeding check goes with its copy of the
    -- quest: the feeding is the game's own, which reads Timer as a real time, and a Timer the era module wrote before
    -- (a Vana'diel day number) counts as over.
    -- (2026-11-27, Tetsu, Neet, Josh; 2026-11-26, Quaiton: the era waits again, or "it ain't hungry" for good, with
    -- short waits on) Nothing here was wrong. From 2026-11-25 this was the 100th override of xi.server.onServerStart:
    -- it stopped at its first global ("loop in gettable" in the map log), so the era module's quest stayed and Forge
    -- Your Destiny kept its long wait too. Fixed in modules/module_utils.lua (applyOverride); the copy of the feeding
    -- added here on 2026-11-26 never ran and was not needed, so it is gone again.
    local okC, errC = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/jeuno/Chocobos_Wounds', function(quest)
        ourChocobosWounds = quest
        local finish = quest.sections[2][xi.zone.UPPER_JEUNO].onEventFinish
        for _, csid in ipairs({ 57, 58, 59, 60, 99 }) do
            local original = finish[csid]
            if original then
                finish[csid] = function(player, ...)
                    original(player, ...)
                    quest:setVar(player, 'Timer', GetSystemTime() + (short and 60 or toNextVanaDay()))
                end
            end
        end
    end)
    if not okC then
        print('[quest_waits] Chocobo\'s Wounds not changed: ' .. tostring(errC))
    elseif ourChocobosWounds then
        -- (2026-11-30, Gael, Red: still "not hungry" with short waits) modifyInteractionEntry adds its copy of a quest but
        -- never takes out the copy loaded before it (it looks for the new table, not the old one), so the game's own
        -- quest and the era module's copy kept answering too, and every copy's handlers run. The era copy compares
        -- this real-time Timer with a Vana'diel day number, so it always said "not hungry". Ours does both waits.
        local dropped = dropOtherCopies(ourChocobosWounds)
        print(string.format('[quest_waits] Chocobo\'s Wounds: %d handlers of older copies taken out', dropped))
    end

    -- Forge Your Destiny: the forging wait after trading the Bomb Steel and Sacred Branch
    local okF, errF = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/outlands/Forge_Your_Destiny', function(quest)
        for _, section in ipairs(quest.sections) do
            for _, zoneTable in pairs(section) do
                if type(zoneTable) == 'table' and type(zoneTable.onEventFinish) == 'table' and zoneTable.onEventFinish[27] and
                    zoneTable['Jaucribaix'] then
                    local original = zoneTable.onEventFinish[27]
                    zoneTable.onEventFinish[27] = function(player, ...)
                        original(player, ...)
                        if short then
                            quest:setVar(player, 'waitTime', GetSystemTime() + 3600)
                        end
                    end
                end
            end
        end
    end)
    if not okF then
        print('[quest_waits] Forge Your Destiny not changed: ' .. tostring(errF))
    end

    -- (2026-12-04, Zenshin: SAM AF2 would not start) Yomi Okuri: after The Sacred Katana the era module makes Jaucribaix
    -- wait for the next Japanese midnight (and a zone). With short waits only the zone is left.
    if short then
        local ourYomi = nil
        local okY, errY = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/outlands/SAM_AF2_Yomi_Okuri', function(quest)
            ourYomi = quest
            local norg = quest.sections[1][xi.zone.NORG]
            local base = norg['Jaucribaix'].onTrigger
            norg['Jaucribaix'].onTrigger = function(player, npc)
                if quest:getVar(player, 'Timer') > GetSystemTime() then
                    quest:setVar(player, 'Timer', 0)
                end

                return base(player, npc)
            end
        end)
        if not okY then
            print('[quest_waits] Yomi Okuri not changed: ' .. tostring(errY))
        elseif ourYomi then
            dropOtherCopies(ourYomi) -- (the copy loaded before would still answer with its wait: see Chocobo's Wounds)
        end
    end

    -- (2026-12-06, Josh) Enveloped in Darkness (RDM AF2): the era module makes the buried boots wait for the next
    -- Japanese midnight. With short waits it is the game's own 30 seconds again (the quest file loaded fresh here has
    -- that wait), and boots already buried on the era clock are ready at once.
    if short then
        local ourEnv = nil
        local okE, errE = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/sandoria/RDM_AF2_Enveloped_in_Darkness', function(quest)
            ourEnv = quest
            local nest = quest.sections[2][xi.zone.CRAWLERS_NEST]
            local base = nest['qm8'].onTrigger
            nest['qm8'].onTrigger = function(player, npc)
                if quest:getVar(player, 'Time') > GetSystemTime() + 30 then
                    quest:setVar(player, 'Time', GetSystemTime())
                end

                return base(player, npc)
            end
        end)
        if not okE then
            print('[quest_waits] Enveloped in Darkness not changed: ' .. tostring(errE))
        elseif ourEnv then
            dropOtherCopies(ourEnv) -- (the era copy would still bury the boots until Japanese midnight)
        end
    end

    -- (2026-12-07, Jaymz) A Thief in Norg!? (SAM AF3): the era module makes Jaucribaix repair the charred helm at the
    -- next Japanese midnight. With short waits it is the game's own minute again (and a zone), and a helm already
    -- waiting on the era clock is ready at once.
    if short then
        local ourThief = nil
        local okT, errT = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/outlands/SAM_AF3_A_Thief_in_Norg', function(quest)
            ourThief = quest
            local norg = quest.sections[2][xi.zone.NORG]
            local base = norg['Jaucribaix'].onTrigger
            norg['Jaucribaix'].onTrigger = function(player, npc)
                if quest:getVar(player, 'Wait') > GetSystemTime() + 60 then
                    quest:setVar(player, 'Wait', GetSystemTime())
                end

                return base(player, npc)
            end
        end)
        if not okT then
            print('[quest_waits] A Thief in Norg not changed: ' .. tostring(errT))
        elseif ourThief then
            dropOtherCopies(ourThief)
        end
    end

    -- (2026-12-11, Minx) Chasing Quotas (DRG AF2): the era module makes Ceraulian wait for the next Japanese midnight
    -- after the Gold Hairpin is traded (retail has waited a minute since February 2015). With short waits it is the
    -- minute again, and a wait already running on the era clock is over at once. Only touched with short waits:
    -- loading the quest again here replaces the era copy.
    if short then
        local ourQuotas = nil
        local okQ, errQ = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/sandoria/Chasing_Quotas', function(quest)
            ourQuotas = quest
            local port = quest.sections[2][xi.zone.PORT_SAN_DORIA]
            local base = port['Ceraulian'].onTrigger
            port['Ceraulian'].onTrigger = function(player, npc)
                if quest:getVar(player, 'Prog') == 1 and quest:getVar(player, 'Wait') > GetSystemTime() + 60 then
                    quest:setVar(player, 'Wait', GetSystemTime())
                end

                return base(player, npc)
            end
        end)
        if not okQ then
            print('[quest_waits] Chasing Quotas not changed: ' .. tostring(errQ))
        elseif ourQuotas then
            dropOtherCopies(ourQuotas)
        end
    end

    -- (2026-12-12, Minx; Hurami: "put that on the short quest waits, make it an in game hour instead") Sin Hunting
    -- (RNG AF1): the era module lets the ??? in Jugner Forest answer only on a full moon, which can be days away (retail
    -- dropped that in June 2014). With short waits the ??? also answers once a Vana'diel hour (144 seconds) has passed
    -- since Alexius sent you to it; a full moon still works at once. A quest already waiting for the moon when this
    -- arrives has no time saved, so it is ready. Only touched with short waits: loading the quest again here replaces
    -- the era copy.
    if short then
        local ourSin = nil
        local okS, errS = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/windurst/RNG_AF1_Sin_Hunting', function(quest)
            ourSin = quest
            local jugner     = quest.sections[2][xi.zone.JUGNER_FOREST]
            local baseFinish = jugner.onEventFinish[10]
            jugner.onEventFinish[10] = function(player, csid, option, npc)
                baseFinish(player, csid, option, npc)
                if quest:getVar(player, 'Prog') == 3 then
                    quest:setVar(player, 'Wait', GetSystemTime() + 144)
                end
            end

            local baseTrigger = jugner['qm2'].onTrigger
            jugner['qm2'].onTrigger = function(player, npc)
                if
                    getVanadielMoonCycle() == xi.moonCycle.FULL_MOON or
                    quest:getVar(player, 'Wait') <= GetSystemTime()
                then
                    return baseTrigger(player, npc)
                end
            end
        end)
        if not okS then
            print('[quest_waits] Sin Hunting not changed: ' .. tostring(errS))
        elseif ourSin then
            dropOtherCopies(ourSin) -- (the era copy would still ask for a full moon)
        end
    end

    -- (2026-11-28, arioch) The Road to Aht Urhgan: after paying for or trading for the Boarding Permit the game waits
    -- for the next Vana'diel day (up to about an hour) AND a zone. With short waits only the zone is left: the day set as
    -- the Timer is brought back to today right after the game sets it.
    local okR, errR = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/jeuno/The_Road_to_Aht_Urhgan', function(quest)
        for _, section in ipairs(quest.sections) do
            for _, zoneTable in pairs(section) do
                if type(zoneTable) == 'table' and type(zoneTable.onEventFinish) == 'table' then
                    for csid, original in pairs(zoneTable.onEventFinish) do
                        if type(original) == 'function' then
                            zoneTable.onEventFinish[csid] = function(player, ...)
                                local result = original(player, ...)
                                if short and quest:getVar(player, 'Timer') > VanadielUniqueDay() then
                                    quest:setVar(player, 'Timer', VanadielUniqueDay())
                                end

                                return result
                            end
                        end
                    end
                end
            end
        end
    end)
    if not okR then
        print('[quest_waits] The Road to Aht Urhgan not changed: ' .. tostring(errR))
    end

    -- (2026-11-29, Stalwart Shield) Navigating the Unfriendly Seas (COR AF2): the era module makes the Leypoint wait for
    -- the next Japanese midnight after the hydrogauge is placed (retail has waited a minute since June 2016). With short
    -- waits it is the minute again. Only touched with short waits: loading the quest again here replaces the era copy.
    if short then
        local okN, errN = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/ahtUrhgan/COR_AF2_Navigating_the_Unfriendly_Seas', function(quest)
            local wajaom = quest.sections[2][xi.zone.WAJAOM_WOODLANDS]
            local baseTrade = wajaom['Leypoint'].onTrade
            wajaom['Leypoint'].onTrade = function(player, npc, trade)
                local action = baseTrade(player, npc, trade)
                if action then
                    quest:setVar(player, 'Wait', GetSystemTime() + 60)
                end

                return action
            end
        end)
        if not okN then
            print('[quest_waits] Navigating the Unfriendly Seas not changed: ' .. tostring(errN))
        end
    end

    -- (2026-12-17, mark devlin) The Missing Piece: the era module makes Charlaimagnat study the tablet until the next
    -- Japanese midnight (retail has waited a minute since July 2014). With short waits it is the minute again, and a
    -- wait already running on the era clock is over the next time he is spoken to. Only touched with short waits:
    -- loading the quest again here replaces the era copy.
    if short then
        local ourPiece = nil
        local okP, errP = pcall(xi.module.modifyInteractionEntry, 'scripts/quests/outlands/The_Missing_Piece', function(quest)
            ourPiece = quest
            local sandoria = quest.sections[2][xi.zone.NORTHERN_SAN_DORIA]
            local base = sandoria['Charlaimagnat'].onTrigger
            sandoria['Charlaimagnat'].onTrigger = function(player, npc)
                if quest:getVar(player, 'Prog') == 3 and quest:getVar(player, 'Wait') > GetSystemTime() + 60 then
                    quest:setVar(player, 'Wait', GetSystemTime())
                end

                return base(player, npc)
            end
        end)
        if not okP then
            print('[quest_waits] The Missing Piece not changed: ' .. tostring(errP))
        elseif ourPiece then
            dropOtherCopies(ourPiece)
        end
    end

    print(string.format('[quest_waits] %s waits (Chocobo\'s Wounds, Forge Your Destiny, The Road to Aht Urhgan, Navigating the Unfriendly Seas)', short and 'short' or 'era'))
end)

-- The Fanged One (2026-11-19, Yache: "it takes minutes, players may think the quest is stuck"): the old tiger walks the
-- same path with short stops and its poison finishes it in about a minute instead of 3.5. Still: don't attack it.
local FANGED_PATH =
{
    { x = 653.744, y =  -9.640, z = -328.601, rotation = 146, wait =  6000 },
    { x = 659.830, y = -10.235, z = -331.406, rotation = 017, wait =  2000 },
    { x = 666.793, y = -10.053, z = -338.386, rotation = 032, wait =  3000 },
    { x = 671.675, y =  -9.494, z = -346.934, rotation = 042, wait =  3000 },
    { x = 675.301, y = -10.208, z = -356.221, rotation = 063               },
    { x = 677.547, y = -10.064, z = -361.535, rotation = 075               },
    { x = 667.100, y =  -9.474, z = -378.066, rotation = 086, wait = 100000 }, -- resting place
}

-- (2026-11-28, Dream) Puppetmaster attachments at Ghatsad (Upgrading Your Automaton): after the materials are traded
-- the game waits one or more Vana'diel days per piece. With short waits the piece is ready the next time you talk to him.
-- (2026-11-30, Quaiton) The era module (modules/era/lua/zones/aht_urhgan_whitegate/npcs/ghatsad.lua) adds its own
-- waits on top: a frame is done only after the next Japanese midnight, a head needs a coffee and a midnight per day.
-- With short waits those go too, so the second frame is not held until 7 AM Pacific. Off = the era waits again.
local function pupReadyNow(player)
    if not shortWaits() then
        return
    end

    if player:getCharVar('PUP_AttachmentReady') > VanadielUniqueDay() then
        player:setCharVar('PUP_AttachmentReady', VanadielUniqueDay())
    end

    player:setCharVar('[PUP]FrameCompletion', 0)
    player:setCharVar('[PUP]HeadDaysRemaining', 0)
    player:setCharVar('[PUP]HeadFueled', 0)
end

-- custom/late loads after era/lua, so this runs before the era module's own check
m:addOverride('xi.zones.Aht_Urhgan_Whitegate.npcs.Ghatsad.onTrigger', function(player, npc)
    pcall(pupReadyNow, player)
    return super(player, npc)
end)

m:addOverride('xi.zones.Aht_Urhgan_Whitegate.npcs.Ghatsad.onTrade', function(player, npc, trade)
    local result = super(player, npc, trade)
    pcall(pupReadyNow, player)
    return result
end)

m:addOverride('xi.zones.Aht_Urhgan_Whitegate.npcs.Ghatsad.onEventFinish', function(player, csid, option, npc)
    local result = super(player, csid, option, npc)
    pcall(pupReadyNow, player)
    return result
end)

-- (2026-12-11, koaka_koala, ticket 75) Smoke on the Mountain: the era module (modules/era/lua/zones/south_gustaberg/
-- npcs/qm2.lua) makes the meat on the South Gustaberg campfire cook for a full Vana'diel day (about 58 minutes; retail
-- has cooked it in about a minute since June 2016). With short waits it is a minute again, and meat already cooking on
-- the era clock is done the next time the fire is looked at. custom/late loads after era/lua, so super() is the era copy.
local CAMPFIRE = 'SouthGustabergCampfire'

m:addOverride('xi.zones.South_Gustaberg.npcs.qm2.onTrade', function(player, npc, trade)
    local result = super(player, npc, trade)
    if shortWaits() and player:getCharVar(CAMPFIRE) > GetSystemTime() + 60 then
        player:setCharVar(CAMPFIRE, GetSystemTime() + 60)
    end

    return result
end)

m:addOverride('xi.zones.South_Gustaberg.npcs.qm2.onTrigger', function(player, npc)
    if shortWaits() and player:getCharVar(CAMPFIRE) > GetSystemTime() + 60 then
        player:setCharVar(CAMPFIRE, GetSystemTime())
    end

    return super(player, npc)
end)

-- (2026-12-23, Trinn, FalconX51, Albe; Hurami: yes) Lamian Fang Key: the era module (modules/era/lua/zones/
-- caedarva_mire/npcs/qm8.lua) gives one key per conquest tally: a flag of 1 that expires at the tally. With short waits
-- it is one key per Vana'diel day, as on retail since March 2012: a flag left by an earlier day is cleared before the
-- era copy looks at it, and the day a key was taken is kept beside it. Off, the flag stands and the era wait holds.
-- custom/late loads after era/lua, so super() is the era copy.
local LAMIAN_FLAG, LAMIAN_DAY = '[TIMER]Lamian_Fang_Key', '[QW]Lamian_Fang_Key'

m:addOverride('xi.zones.Caedarva_Mire.npcs.qm8.onTrigger', function(player, npc)
    if not shortWaits() then
        return super(player, npc)
    end

    local today = VanadielUniqueDay()
    if player:getCharVar(LAMIAN_FLAG) ~= 0 and player:getCharVar(LAMIAN_DAY) ~= today then
        player:setCharVar(LAMIAN_FLAG, 0)
    end

    local before = player:getCharVar(LAMIAN_FLAG)
    local result = super(player, npc)
    if before == 0 and player:getCharVar(LAMIAN_FLAG) ~= 0 then
        player:setCharVar(LAMIAN_DAY, today) -- (a key was given just now)
    end

    return result
end)

-- (2026-12-17, mark devlin) Missionary Man: the era module (modules/era/lua/zones/northern_san_doria/npcs/
-- mulaujeant.lua) makes Mulaujeant carve the statue until the next Japanese midnight (retail has waited a minute since
-- September 2014). With short waits it is the minute again, and a statue already waiting on the era clock is done the
-- next time he is spoken to. custom/late loads after era/lua, so super() is the era copy.
m:addOverride('xi.zones.Northern_San_dOria.npcs.Mulaujeant.onEventFinish', function(player, csid, option, npc)
    super(player, csid, option, npc)
    if csid == 698 and shortWaits() then
        player:setCharVar('MissionaryMan_date', GetSystemTime() + 60)
    end
end)

m:addOverride('xi.zones.Northern_San_dOria.npcs.Mulaujeant.onTrigger', function(player, npc)
    if shortWaits() and player:getCharVar('MissionaryManVar') == 3 and
        player:getCharVar('MissionaryMan_date') > GetSystemTime() + 60 then
        player:setCharVar('MissionaryMan_date', GetSystemTime())
    end

    return super(player, npc)
end)

-- (2026-12-04, Hurami: "use the short quest wait and throw the relics into that one"; Bukk, Pochy, Migrain, Redacted)
-- Relic weapons at Switchstix. Era (modules/era/lua/.../switchstix.lua): the first upgrade is ready at the next
-- Japanese midnight, the second after 7 days, the third after 84 hours. With short waits they are today's retail
-- waits instead: the next Vana'diel midnight (under an hour), 2 hours, 1 hour (settings RELIC_2ND/3RD_UPGRADE_WAIT_TIME).
-- custom/late loads after era/lua, so this wraps the era module's trade and sets the wait again after it.
local RELIC_SHORT_MAX = 7200 -- the longest short wait (the second upgrade)

local function relicShortWait(eraSeconds)
    local main = xi.settings and xi.settings.main or {}
    if eraSeconds > 400000 then                                      -- the era's 7 days: the second upgrade
        return tonumber(main.RELIC_2ND_UPGRADE_WAIT_TIME) or 7200
    elseif eraSeconds > 200000 then                                  -- the era's 84 hours: the third upgrade
        return tonumber(main.RELIC_3RD_UPGRADE_WAIT_TIME) or 3600
    end

    local ok, midnight = pcall(getVanaMidnight)                      -- the first upgrade: the next Vana'diel midnight
    return ok and tonumber(midnight) and math.max(0, midnight - GetSystemTime()) or 3456
end

m:addOverride('xi.zones.Castle_Zvahl_Baileys.npcs.Switchstix.onTrade', function(player, npc, trade)
    local before = player:getCharVar('RELIC_DUE_AT')
    local result = super(player, npc, trade)

    if shortWaits() then
        pcall(function()
            local due = player:getCharVar('RELIC_DUE_AT')
            if due ~= before and due > GetSystemTime() then
                player:setCharVar('RELIC_DUE_AT', GetSystemTime() + relicShortWait(due - GetSystemTime()))
            end
        end)
    end

    return result
end)

-- (2026-12-24, Zellious, shamwow_guy: "can't get the cs to start", "locked out for all final upgrades") After
-- Switchstix hands back a second or third stage weapon he takes no new commission, for any relic weapon, until the
-- next conquest tally (RELIC_CONQUEST_WAIT): up to a week in which he only says his usual line. With short waits the
-- upgrade took an hour or two and then he seemed to stop working for days. With short waits that pause is an hour,
-- like the other tally waits in this file, and one already running on the era clock ends at the next talk. Either way
-- he now says how long it is: his own words give no sign of it.
local RELIC_TALLY_SHORT = 3600

local function relicPauseWords(seconds)
    if seconds >= 2 * 86400 then
        return string.format('about %d days', math.floor(seconds / 86400 + 0.5))
    elseif seconds >= 2 * 3600 then
        return string.format('about %d hours', math.floor(seconds / 3600 + 0.5))
    elseif seconds > 90 then
        return string.format('about %d minutes', math.floor(seconds / 60 + 0.5))
    end

    return 'about a minute'
end

-- a weapon already waiting on the era clock when short waits are on: anything more than the longest short wait
-- away is ready now (it has already waited longer than a short wait would have asked)
m:addOverride('xi.zones.Castle_Zvahl_Baileys.npcs.Switchstix.onTrigger', function(player, npc)
    local short = shortWaits()
    if short then
        pcall(function()
            if player:getCharVar('RELIC_DUE_AT') > GetSystemTime() + RELIC_SHORT_MAX then
                player:setCharVar('RELIC_DUE_AT', GetSystemTime())
            end

            if player:getCharVar('RELIC_CONQUEST_WAIT') > GetSystemTime() + RELIC_TALLY_SHORT then
                player:setCharVar('RELIC_CONQUEST_WAIT', GetSystemTime())
            end
        end)
    end

    local result = super(player, npc)

    pcall(function()
        local left = player:getCharVar('RELIC_CONQUEST_WAIT') - GetSystemTime()
        if left > 0 and player:getCharVar('RELIC_IN_PROGRESS') == 0 then
            local channel = (xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 0
            player:printToPlayer(string.format('Switchstix takes his next relic weapon %sin %s.',
                short and '' or 'after the next conquest tally, ', relicPauseWords(left)), channel)
        end
    end)

    return result
end)

m:addOverride('xi.zones.Castle_Zvahl_Baileys.npcs.Switchstix.onEventFinish', function(player, csid, option, npc)
    local before = player:getCharVar('RELIC_CONQUEST_WAIT')
    local result = super(player, csid, option, npc)

    if shortWaits() then
        pcall(function()
            local wait = player:getCharVar('RELIC_CONQUEST_WAIT')
            if wait ~= before and wait > GetSystemTime() + RELIC_TALLY_SHORT then
                player:setCharVar('RELIC_CONQUEST_WAIT', GetSystemTime() + RELIC_TALLY_SHORT)
            end
        end)
    end

    return result
end)

m:addOverride('xi.zones.Sauromugue_Champaign.mobs.Old_Sabertooth.onMobSpawn', function(mob)
    super(mob)

    if not shortWaits() then
        return
    end

    local ok, problem = pcall(function()
        mob:delStatusEffectSilent(xi.effect.POISON)
        -- poison ticks every 3 seconds: a twentieth of its HP each tick = about 60 seconds
        mob:addStatusEffect(xi.effect.POISON, { power = math.max(1, math.ceil(mob:getHP() / 20)), duration = 1800, origin = mob })
        mob:pathThrough(FANGED_PATH, xi.path.flag.COORDS)
    end)
    if not ok then
        print('[quest_waits] The Fanged One not shortened: ' .. tostring(problem))
    end
end)

-- (2026-11-21, PTgamerguy) Aht Urhgan missions: with short waits, the waits between missions are about a minute too.
-- Two kinds share the names Mission[4][<n>]Timer: the game's own "next Vana'diel day" (the value is the day to wait
-- for) and the era module's "next Japanese midnight" (a 1 that expires then). A minute after a timer appears, a
-- check that runs while you play clears it. You still have to zone once where the mission asks it.
local TOAU_TIMER_CHECK_MS = 20000
local TOAU_SHORT_WAIT_S   = 60

local function toauWaits(player)
    if player == nil or not shortWaits() then
        return
    end

    local t = os.time()
    player:setLocalVar('QW_TOAU_RUN', t)
    for n = 1, 48 do
        local name  = string.format('Mission[%d][%d]Timer', xi.mission.log_id.TOAU, n)
        local value = player:getCharVar(name)
        local seen  = 'QW_TOAU_' .. n
        if value == 0 then
            player:setLocalVar(seen, 0)
        elseif player:getLocalVar(seen) == 0 then
            player:setLocalVar(seen, t)
        elseif t - player:getLocalVar(seen) >= TOAU_SHORT_WAIT_S then
            if value == 1 then
                player:setCharVar(name, 0)                    -- (era: the Japanese-midnight flag)
            elseif value > VanadielUniqueDay() then
                player:setCharVar(name, VanadielUniqueDay())  -- (game: the day it waits for is today)
            end

            player:setLocalVar(seen, 0)
        end
    end

    player:timer(TOAU_TIMER_CHECK_MS, toauWaits)
end

-- (2026-12-05, Phenomffxi) ENM key items and the once-a-tally Requiem of Sin letter
local SHORT_WAIT = 3600
local ENM_VARS = { '[ENM]MiasmaFilter', '[ENM]AstralCovenant', '[ENM]OperatingLever', '[ENM]GateDial', '[ENM]MonarchBeard',
    '[ENM]ZephyrFan', '[ENM]abandonmentTimer', '[ENM]antipathyTimer', '[ENM]animusTimer', '[ENM]acrimonyTimer' }
local TALLY_VARS = { 'ShikareeBattleWait' }   -- (Requiem of Sin: ready once the var is below the next tally)

local ERA_ENM_COOLDOWN = nil

local function shortenEnmAndTally(player)
    -- the NPCs give the next key item ENM_COOLDOWN hours later (main.lua: 120); a wait already running is cut too
    if ERA_ENM_COOLDOWN == nil then
        ERA_ENM_COOLDOWN = xi.settings.main.ENM_COOLDOWN or 120
    end

    if not shortWaits() then
        xi.settings.main.ENM_COOLDOWN = ERA_ENM_COOLDOWN
        return
    end

    xi.settings.main.ENM_COOLDOWN = 1
    local vnow = VanadielTime()
    for _, name in ipairs(ENM_VARS) do
        if player:getCharVar(name) > vnow + SHORT_WAIT then
            player:setCharVar(name, vnow + SHORT_WAIT)
        end
    end

    local nextTally, now = NextConquestTally(), os.time()
    for _, name in ipairs(TALLY_VARS) do
        local wait, seenName = player:getCharVar(name), '[QW]' .. name
        if wait ~= 0 and wait >= nextTally then
            local seen = player:getCharVar(seenName)
            if seen == 0 then
                player:setCharVar(seenName, now)
            elseif now - seen >= SHORT_WAIT then
                player:setCharVar(name, 0)
                player:setCharVar(seenName, 0)
            end
        elseif player:getCharVar(seenName) ~= 0 then
            player:setCharVar(seenName, 0)
        end
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)

    local okE, errE = pcall(shortenEnmAndTally, player)
    if not okE then
        print('[quest_waits] ENM / tally waits: ' .. tostring(errE))
    end

    -- one running check (started again after a zone change if that stopped it)
    if os.time() - player:getLocalVar('QW_TOAU_RUN') > TOAU_TIMER_CHECK_MS / 1000 + 10 then
        player:timer(TOAU_TIMER_CHECK_MS, toauWaits)
    end
end)

return m
