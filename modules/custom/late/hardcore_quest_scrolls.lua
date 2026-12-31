-----------------------------------
-- Iron, Steel and Silver: a second copy of a quest's spell scroll (XI: Forever Offline, 2026-12-05)
--
-- Akiraheaven, Zerikferil ("Hardcore change" in #suggestions), Hurami: "drop 2 for all spell quests, for silver and
-- steel only", "give it retroactively for players that have finished quests". Steel and Silver characters have no
-- auction house, bazaar or trades, so a spell scroll that only a quest gives was one copy: you or your squad, never
-- both. Now such a character gets a second copy of it, once per quest, to learn or to trade to a squad mate.
--
-- How: at log in and at every area change, every quest below that the character has finished and not been paid for
-- yet hands out the second copy. That covers the quests finished before this existed, and a quest finished now pays at
-- the next area change. A scroll that is Rare (Retrace) and still held, or bags that are full: the squad learns the
-- spell straight away instead (as a scroll traded to a mate does), and you are told. Randomized and normal characters
-- are not touched (Randomized has its own auction house).
-- (2026-12-05, Hurami) Iron too: it has the same blocks (no auction house, bazaar or trades). Finished quests pay at the
-- next log in or area change, as for Steel and Silver.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('hardcore_quest_scrolls')

local VAR = '[HCScroll]'          -- .. item id: 1 once the second copy (or the squad's spell) was given
local SPELL_KEY = 60000           -- squad.lua SQUAD_SPELL_KEY: a learned spell in squad_unlock

-- { quest log, quest id table, quest, scroll item id, spell id }: every quest whose reward is a spell scroll
-- Include legacy NPC rewards too. Eperdur and Rauteinot grant their scrolls
-- directly from onEventFinish, outside the quest.reward tables.
local QUESTS =
{
    { 'BASTOK',      'bastok',     'ALTANAS_SORROW',                4731, 123 }, -- Teleport-Dem
    { 'BASTOK',      'bastok',     'MEAN_MACHINE',                  4869, 261 }, -- Warp
    { 'CRYSTAL_WAR', 'crystalWar', 'EVIL_AT_THE_INLET',             4687, 81  }, -- Recall-Jugner
    { 'CRYSTAL_WAR', 'crystalWar', 'REQUIEM_FOR_THE_DEPARTED',      4689, 83  }, -- Recall-Meriph
    { 'CRYSTAL_WAR', 'crystalWar', 'THE_FUMBLING_FRIAR',            4688, 82  }, -- Recall-Pashh
    { 'CRYSTAL_WAR', 'crystalWar', 'THE_LOST_BOOK',                 4873, 241 }, -- Retrace (Rare)
    { 'JEUNO',       'jeuno',      'SEARCHING_FOR_THE_RIGHT_WORDS', 4882, 274 }, -- Sleepga II
    { 'OUTLANDS',    'outlands',   'ITS_NOT_YOUR_VAULT',            4961, 353 }, -- Tonko: Ichi
    { 'OUTLANDS',    'outlands',   'LIKE_A_SHINING_SUBLIGAR',       4955, 347 }, -- Kurayami: Ichi
    { 'OUTLANDS',    'outlands',   'LIKE_SHINING_LEGGINGS',         4958, 350 }, -- Dokumori: Ichi
    { 'OUTLANDS',    'outlands',   'MISSIONARY_MAN',                4728, 120 }, -- Teleport-Yhoat
    { 'OUTLANDS',    'outlands',   'SECRET_OF_THE_DAMP_SCROLL',     4949, 341 }, -- Jubaku: Ichi
    { 'OUTLANDS',    'outlands',   'STOP_YOUR_WHINING',             4952, 344 }, -- Hojo: Ichi
    { 'OUTLANDS',    'outlands',   'THE_MISSING_PIECE',             4729, 121 }, -- Teleport-Altep
    { 'OUTLANDS',    'outlands',   'THE_SAHAGINS_STASH',            4946, 338 }, -- Utsusemi: Ichi
    { 'SANDORIA',    'sandoria',   'HEALING_THE_LAND',              4730, 122 }, -- Teleport-Holla
    { 'SANDORIA',    'sandoria',   'INTERMEDIATE_TEAMWORK',         4994, 386 }, -- Mage's Ballad
    { 'SANDORIA',    'sandoria',   'SORCERY_OF_THE_NORTH',          4747, 139 }, -- Teleport-Vahzl
    { 'SANDORIA',    'sandoria',   'THE_RUMOR',                     4853, 245 }, -- Drain
    { 'WINDURST',    'windurst',   'ACTING_IN_GOOD_FAITH',          4732, 124 }, -- Teleport-Mea
    { 'WINDURST',    'windurst',   'CURSES_FOILED_A_GOLEM',         4870, 262 }, -- Warp II
    { 'WINDURST',    'windurst',   'KNOW_ONES_ONIONS',              4857, 249 }, -- Blaze Spikes
    { 'WINDURST',    'windurst',   'MAKING_THE_GRADE',              4855, 247 }, -- Aspir
}

local function hardcoreCharacter(player)
    local H = xi.hardcore
    if H == nil or type(H.mode) ~= 'function' then
        return false
    end

    local ok, mode = pcall(H.mode, player)
    return ok and (mode == H.IRON or mode == H.STEEL or mode == H.SILVER)
end

local function isBot(player)
    return type(BotIsBot) == 'function' and BotIsBot(player:getID())
end

local function tell(player, text)
    player:printToPlayer(text, xi.msg.channel.SYSTEM_3)
end

local function finished(player, row)
    local log = xi.questLog[row[1]]
    local ids = xi.quest.id[row[2]]
    local quest = ids and ids[row[3]]
    if log == nil or quest == nil then
        return false
    end

    local ok, done = pcall(function()
        return player:hasCompletedQuest(log, quest)
    end)
    return ok and done == true
end

-- A previous trade may already have taught the squad. Keep the personal
-- scroll pending if the character has neither learned nor kept a copy.
local function squadLearns(player, itemId, spellId)
    if type(GetSquadUnlocks) ~= 'function' then
        return false
    end

    local key = SPELL_KEY + spellId
    local unlocks = GetSquadUnlocks(player:getID())
    if not unlocks then
        return false
    elseif unlocks[key] then
        return player:hasSpell(spellId) or player:hasItem(itemId)
    elseif type(UnlockSquadItem) ~= 'function' then
        return false
    end

    -- UnlockSquadItem has no success result. Verify the insert before
    -- writing the one-time marker so a failed insert retries next zone.
    local ok = pcall(UnlockSquadItem, player:getID(), key)
    local after = ok and GetSquadUnlocks(player:getID())
    return after and after[key] == true
end

local function payOut(player)
    if isBot(player) or not hardcoreCharacter(player) then
        return
    end

    for _, row in ipairs(QUESTS) do
        local itemId, spellId = row[4], row[5]
        if player:getCharVar(VAR .. itemId) == 0 and finished(player, row) then
            local name = (GetItemByID(itemId) and GetItemByID(itemId):getName() or ('scroll ' .. itemId)):gsub('_', ' ')
            if npcUtil.giveItem(player, itemId) then
                player:setCharVar(VAR .. itemId, 1)
                tell(player, string.format('A second %s for your squad (no auction house on this character): learn it, or trade it to a squad mate.', name))
            elseif squadLearns(player, itemId, spellId) then
                player:setCharVar(VAR .. itemId, 1)
                tell(player, string.format('Your squad learned the spell of the %s (no room for a second copy).', name))
            end
        end
    end
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)

    player:timer(5000, function(p)
        local ok, err = pcall(payOut, p)
        if not ok then
            print('[hardcore_quest_scrolls] ' .. tostring(err))
        end
    end)
end)

return m
