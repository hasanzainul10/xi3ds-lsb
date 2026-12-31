-----------------------------------
-- Optional jobs (2026-12-26): the relic weapons of the Geomancer (Idris) and the Rune Fencer (Epeolatry), "the same
-- way as the relics" (the owner, after Discord: "if geo doesn't have their bell they're worthless", "+10 would
-- probably be broken at 75 cap", "+1 or +2"; then "and the RUN weapon").
--
-- The game has both chains already, five weapons in a row each:
--   Geomancer:   Trial Wand (21066), three Nodal Wands (21067-21069), Idris (21070)          - after Mjollnir
--   Rune Fencer: Trial Blade (20749), three Lexeme Blades (20750-20752), Epeolatry (20753)   - after Ragnarok
-- On this server they are level 75 (optional_jobs_gear.sql) and go the relic weapons' way, with the demands of the
-- era's club and great sword:
--   1. The first one: a rare drop in Dynamis (optional_jobs_relic.lua), where its model drops: the Trial Wand in
--      Dynamis - Windurst (Relic Maul), the Trial Blade in Dynamis - Bastok (Relic Blade).
--   2-4. Switchstix (Castle Zvahl Baileys): the weapon and what goes with it; then the currency; a wait; the next one.
--   5. The ??? where the model is finished (Mjollnir: the Sanctuary of Zi'Tah; Ragnarok: Beaucedine Glacier): the
--      fourth weapon, a Ranperre Goldpiece, the fragment and a Shard of Necropsyche; the weapon and 30 Montiont
--      Silverpieces back.
-- The waits are the relic weapons' (era, or the short ones of quest_waits_config.lua).
--
-- Switchstix's own scenes live in the game's files with one number per relic weapon, and there is no seventeenth: for
-- these weapons he answers in plain chat lines. His pause until the conquest tally is left out. A commission of his own
-- (RELIC_IN_PROGRESS) and one of these never run together, and he holds one of these at a time.
-- Nothing here runs for a job that is switched off (main.ENABLE_GEO_RUN).
-----------------------------------
require('modules/module_utils')
-----------------------------------
local optionalJobs = require('modules/custom/lua/squad_optional_jobs')

local m = Module:new('optional_jobs_relic_weapon')

xi = xi or {}
xi.optionalRelicWeapon = xi.optionalRelicWeapon or {}

local W = xi.optionalRelicWeapon

W.VAR_ITEM = 'OptRelicWeapon'    -- the weapon Switchstix holds, 0 when none
W.VAR_DUE  = 'OptRelicWeaponDue' -- when it is ready; 0 while he still waits for the currency

-- the weapon traded -> its job, what goes with it, the currency he asks for afterwards, the stage (for the wait)
W.STAGES =
{
    -- Idris, with Mjollnir's demands
    [21066] =
    {
        job = xi.job.GEO, stage = 1, name = 'Trial Wand',
        items = { xi.item.WOOTZ_INGOT, xi.item.PLATINUM_INGOT, xi.item.SQUARE_OF_RAINBOW_CLOTH },
        words = 'a Wootz Ingot, a Platinum Ingot and a Square of Rainbow Cloth',
        currency = xi.item.MONTIONT_SILVERPIECE, amount = 5, currencyWords = '5 Montiont Silverpieces',
    },
    [21067] =
    {
        job = xi.job.GEO, stage = 2, name = 'Nodal Wand',
        items = { xi.item.WARHAMMER, xi.item.HOLY_MAUL, xi.item.BRASS_HAMMER },
        words = 'a Warhammer, a Holy Maul and a Brass Hammer',
        currency = xi.item.ONE_HUNDRED_BYNE_BILL, amount = 16, currencyWords = '16 One Hundred Byne Bills',
    },
    [21068] =
    {
        job = xi.job.GEO, stage = 3, name = 'Nodal Wand',
        items = { xi.item.ATTESTATION_OF_SACRIFICE },
        words = 'an Attestation of Sacrifice',
        currency = xi.item.LUNGO_NANGO_JADESHELL, amount = 62, currencyWords = '62 Lungo-Nango Jadeshells',
    },

    -- Epeolatry, with Ragnarok's demands
    [20749] =
    {
        job = xi.job.RUN, stage = 1, name = 'Trial Blade',
        items = { xi.item.SQUARE_OF_GRIFFON_LEATHER, xi.item.ADAMAN_INGOT, xi.item.PLATINUM_INGOT },
        words = 'a Square of Griffon Leather, an Adaman Ingot and a Platinum Ingot',
        currency = xi.item.MONTIONT_SILVERPIECE, amount = 4, currencyWords = '4 Montiont Silverpieces',
    },
    [20750] =
    {
        job = xi.job.RUN, stage = 2, name = 'Lexeme Blade',
        items = { xi.item.CLAYMORE, xi.item.MYTHRIL_CLAYMORE, xi.item.DARKSTEEL_CLAYMORE },
        words = 'a Claymore, a Mythril Claymore and a Darksteel Claymore',
        currency = xi.item.LUNGO_NANGO_JADESHELL, amount = 16, currencyWords = '16 Lungo-Nango Jadeshells',
    },
    [20751] =
    {
        job = xi.job.RUN, stage = 3, name = 'Lexeme Blade',
        items = { xi.item.ATTESTATION_OF_RIGHTEOUSNESS },
        words = 'an Attestation of Righteousness',
        currency = xi.item.ONE_HUNDRED_BYNE_BILL, amount = 61, currencyWords = '61 One Hundred Byne Bills',
    },
}

-- the fourth weapon -> the last step, at the ??? where its model is finished
W.FINALS =
{
    [21069] =
    {
        job = xi.job.GEO, name = 'Nodal Wand', reward = 21070, rewardName = 'Idris',
        npc   = 'xi.zones.The_Sanctuary_of_ZiTah.npcs.relic_mjollnir',
        place = 'the Sanctuary of Zi\'Tah, where the hammer of thunder is finished',
        with  = { xi.item.RANPERRE_GOLDPIECE, xi.item.HEAVENLY_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE },
        words = 'a Ranperre Goldpiece, a Heavenly Fragment and a Shard of Necropsyche',
    },
    [20752] =
    {
        job = xi.job.RUN, name = 'Lexeme Blade', reward = 20753, rewardName = 'Epeolatry',
        npc   = 'xi.zones.Beaucedine_Glacier.npcs.relic',
        place = 'Beaucedine Glacier, where the blade of the end is finished',
        with  = { xi.item.RANPERRE_GOLDPIECE, xi.item.INTRICATE_FRAGMENT, xi.item.SHARD_OF_NECROPSYCHE },
        words = 'a Ranperre Goldpiece, an Intricate Fragment and a Shard of Necropsyche',
    },
}

-- for the player's status (!af): job -> the first weapon, the last, where the last step is
W.CHAINS =
{
    [xi.job.GEO] = { first = 'Trial Wand', last = 'Idris', place = 'the ??? of Mjollnir in the Sanctuary of Zi\'Tah' },
    [xi.job.RUN] = { first = 'Trial Blade', last = 'Epeolatry', place = 'the ??? of Ragnarok in Beaucedine Glacier' },
}

local ERA_WAIT = { [2] = 604800, [3] = 302400 } -- 7 days, 84 hours (modules/era/lua/.../switchstix.lua)

local function shortWaits()
    package.loaded['modules/custom/lua/quest_waits_config'] = nil
    local ok, cfg = pcall(require, 'modules/custom/lua/quest_waits_config')
    if ok and type(cfg) == 'table' and cfg.short ~= nil then
        return cfg.short == true
    end

    return true -- (no file yet: the default, as quest_waits.lua has it)
end

-- when a weapon of that stage is ready, as a time stamp
W.dueAt = function(stage)
    local now  = GetSystemTime()
    local main = xi.settings and xi.settings.main or {}
    if shortWaits() then
        if stage == 2 then
            return now + (tonumber(main.RELIC_2ND_UPGRADE_WAIT_TIME) or 7200)
        elseif stage == 3 then
            return now + (tonumber(main.RELIC_3RD_UPGRADE_WAIT_TIME) or 3600)
        end

        local ok, midnight = pcall(getVanaMidnight)
        return ok and tonumber(midnight) and math.max(now, midnight) or now + 3456
    end

    if ERA_WAIT[stage] then
        return now + ERA_WAIT[stage]
    end

    local ok, midnight = pcall(JstMidnight)
    return ok and tonumber(midnight) and math.max(now, midnight) or now + 86400
end

local function waitWords(seconds)
    if seconds >= 2 * 86400 then
        return string.format('about %d days', math.floor(seconds / 86400 + 0.5))
    elseif seconds >= 2 * 3600 then
        return string.format('about %d hours', math.floor(seconds / 3600 + 0.5))
    elseif seconds > 90 then
        return string.format('about %d minutes', math.floor(seconds / 60 + 0.5))
    end

    return 'about a minute'
end

local function say(player, text)
    player:printToPlayer('Switchstix : ' .. text, xi.msg.channel.SYSTEM_3)
end

-- the weapon and what goes with it, as npcUtil.tradeHasExactly wants it
local function withItems(itemId, items)
    local list = { itemId }
    for _, item in ipairs(items) do
        list[#list + 1] = item
    end

    return list
end

-- what he says the weapon he hands over needs next
local function nextWords(itemId)
    local stage, final = W.STAGES[itemId], W.FINALS[itemId]
    if stage ~= nil then
        return string.format('Done. For the next step bring it back with %s.', stage.words)
    end

    return string.format('Done. I can do no more for it. Take it to %s, with %s.', final.place, final.words)
end

-- Switchstix, a trade. true: the trade was one of these weapons' (taken or answered), the caller stops there.
W.onSwitchstixTrade = function(player, trade)
    local held = player:getCharVar(W.VAR_ITEM)
    if held == 0 then
        for itemId, row in pairs(W.STAGES) do
            if optionalJobs.open(row.job) and npcUtil.tradeHasExactly(trade, withItems(itemId, row.items)) then
                if player:getCharVar('RELIC_IN_PROGRESS') ~= 0 then
                    say(player, 'One job at a time. Come back when the other weapon is done.')
                    return true
                end

                player:confirmTrade()
                player:setCharVar(W.VAR_ITEM, itemId)
                player:setCharVar(W.VAR_DUE, 0)
                say(player, string.format('A %s. Odd work, but work. Bring me %s and I start.', row.name, row.currencyWords))
                return true
            end
        end

        return false
    end

    local row = W.STAGES[held]
    if row ~= nil and player:getCharVar(W.VAR_DUE) == 0 and npcUtil.tradeHasExactly(trade, { { row.currency, row.amount } }) then
        player:confirmTrade()
        local due = W.dueAt(row.stage)
        player:setCharVar(W.VAR_DUE, due)
        say(player, string.format('Paid. It is ready in %s.', waitWords(due - GetSystemTime())))
        return true
    end

    return false
end

-- Switchstix, a talk. true: he spoke about the weapon he holds and the caller stops there. (A weapon he holds is handed
-- back even when its job was switched off meanwhile.)
W.onSwitchstixTrigger = function(player)
    local held = player:getCharVar(W.VAR_ITEM)
    local row  = W.STAGES[held]
    if row ~= nil then
        local due = player:getCharVar(W.VAR_DUE)
        if due == 0 then
            say(player, string.format('I hold your %s. Bring me %s and I start.', row.name, row.currencyWords))
        elseif due > GetSystemTime() then
            say(player, string.format('Not done. Come back in %s.', waitWords(due - GetSystemTime())))
        elseif npcUtil.giveItem(player, held + 1) then
            player:setCharVar(W.VAR_ITEM, 0)
            player:setCharVar(W.VAR_DUE, 0)
            say(player, nextWords(held + 1))
        end

        return true
    end

    return false
end

-- Switchstix, a talk with nothing in his hands: what he wants for a weapon the player carries. Said before his own words.
W.hint = function(player)
    if player:getCharVar('RELIC_IN_PROGRESS') ~= 0 then
        return
    end

    for _, itemId in ipairs({ 21068, 21067, 21066, 20751, 20750, 20749 }) do
        local row = W.STAGES[itemId]
        if optionalJobs.open(row.job) and player:hasItem(itemId) then
            say(player, string.format('That %s of yours: trade it to me with %s.', row.name, row.words))
            return
        end
    end

    for _, itemId in ipairs({ 21069, 20752 }) do
        local final = W.FINALS[itemId]
        if optionalJobs.open(final.job) and player:hasItem(itemId) then
            say(player, string.format('That %s needs no more of my work. Take it to %s, with %s.', final.name, final.place, final.words))
            return
        end
    end
end

m:addOverride('xi.zones.Castle_Zvahl_Baileys.npcs.Switchstix.onTrade', function(player, npc, trade)
    local ok, done = pcall(W.onSwitchstixTrade, player, trade)
    if not ok then
        print('[optional_jobs_relic_weapon] ' .. tostring(done))
    elseif done then
        return
    end

    return super(player, npc, trade)
end)

m:addOverride('xi.zones.Castle_Zvahl_Baileys.npcs.Switchstix.onTrigger', function(player, npc)
    local ok, done = pcall(W.onSwitchstixTrigger, player)
    if not ok then
        print('[optional_jobs_relic_weapon] ' .. tostring(done))
    elseif done then
        return
    end

    local okHint, err = pcall(W.hint, player)
    if not okHint then
        print('[optional_jobs_relic_weapon] ' .. tostring(err))
    end

    return super(player, npc)
end)

-- The last step, at the ??? named by npc. true: the trade was the weapon's.
W.onFinalTrade = function(player, trade, npc)
    for itemId, final in pairs(W.FINALS) do
        if final.npc == npc and optionalJobs.open(final.job) and npcUtil.tradeHasExactly(trade, withItems(itemId, final.with)) then
            if npcUtil.giveItem(player, { final.reward, { xi.item.MONTIONT_SILVERPIECE, 30 } }) then
                player:confirmTrade()
            end

            return true
        end
    end

    return false
end

for _, final in pairs(W.FINALS) do
    local npc = final.npc
    m:addOverride(npc .. '.onTrade', function(player, npcEntity, trade)
        local ok, done = pcall(W.onFinalTrade, player, trade, npc)
        if not ok then
            print('[optional_jobs_relic_weapon] ' .. tostring(done))
        elseif done then
            return
        end

        return super(player, npcEntity, trade)
    end)
end

return m
