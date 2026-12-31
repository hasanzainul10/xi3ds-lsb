-----------------------------------
-- The tutorial, XI: Forever Offline's way (2026-11-29, the user)
-----------------------------------
-- The retail tutorial (Phoenix's scripts/quests/hiddenQuests/Tutorial_Quest.lua) with Alaune (Southern San d'Oria),
-- Gulldago (Bastok Markets) and Selele (Windurst Woods). The era game files already hold its cutscenes; the NPCs were
-- only hidden as Wings of the Goddess content (modules/custom/data/zones/<zone>/npcs.yaml now shows those three).
-- Changed here, because this server has no Records of Eminence, no Trust quests and no A.M.A.N. vendors:
--   * Step 5 (the Memorandoll from Records of Eminence) is gone: talking to the NPC again moves on.
--   * Step 8 (the Trust permit) becomes "call your first squad mate"; no Warp Ring.
--   * Step 9 (touch two Survival Guides) counts as done when Survival Guide teleports are off (no guides then).
--   * Level 18: 10,000 gil and 12 Potions instead of the Copper A.M.A.N. voucher.
--   * The end: the Forever Ring (item 15840, modules/custom/lua/forever_ring.lua) instead of the Echad Ring, with the
--     12 chocopasses. A character that already has a Forever Ring gets the chocopasses only.
--   * The Conquest Promotion Voucher (the auction house step) buys one free experience band: exp_band.lua.
-- What the NPCs say about these steps is rewritten in the game's text files by the launcher
-- (client-patches\tutorial_text.json). Existing characters can do it too.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('tutorial_forever')

local QUEST_FILE   = 'scripts/quests/hiddenQuests/Tutorial_Quest'
local FOREVER_RING = 15840

-- [step section] = { [zone] = { npc, reward csid, waiting csid } }
local NPCS =
{
    [xi.zone.BASTOK_MARKETS]     = 'Gulldago',
    [xi.zone.SOUTHERN_SAN_DORIA] = 'Alaune',
    [xi.zone.WINDURST_WOODS]     = 'Selele',
}
local STEP5  = { [xi.zone.BASTOK_MARKETS] = 705, [xi.zone.SOUTHERN_SAN_DORIA] = 3648, [xi.zone.WINDURST_WOODS] = 996 }
local STEP8  = { [xi.zone.BASTOK_MARKETS] = { 711, 710 }, [xi.zone.SOUTHERN_SAN_DORIA] = { 3654, 3653 }, [xi.zone.WINDURST_WOODS] = { 1002, 1001 } }
local STEP10 = { [xi.zone.BASTOK_MARKETS] = 715, [xi.zone.SOUTHERN_SAN_DORIA] = 3658, [xi.zone.WINDURST_WOODS] = 1006 }
local STEP11 = { [xi.zone.BASTOK_MARKETS] = 717, [xi.zone.SOUTHERN_SAN_DORIA] = 3660, [xi.zone.WINDURST_WOODS] = 1008 }

local function hasSquadMate(player)
    -- (2026-12-13, Discord Ryusajin) a mate that is out as a character (New) counts too; an invited bot does not
    if xi.squad and type(xi.squad.bodies) == 'function' then
        local okB, bodies = pcall(xi.squad.bodies, player)
        if okB and type(bodies) == 'table' and #bodies > 0 then
            return true
        end
    end

    local ok, party = pcall(function()
        return player:getPartyWithTrusts()
    end)
    if not ok or type(party) ~= 'table' then
        return false
    end

    for _, member in pairs(party) do
        if member and member:getObjType() == xi.objType.TRUST then
            return true
        end
    end

    return false
end

local function apply(quest)
    local s = quest.sections

    -- Step 5: no Memorandoll needed (s[6] is step 5: the list starts at step 0)
    for zone, npc in pairs(NPCS) do
        local csid = STEP5[zone]
        s[6][zone][npc] =
        {
            onTrigger = function(player, n)
                return quest:progressEvent(csid)
            end,
        }
    end

    -- Step 8: a squad mate at your side instead of the Trust permit; no Warp Ring
    for zone, npc in pairs(NPCS) do
        local done, waiting = STEP8[zone][1], STEP8[zone][2]
        s[9][zone][npc] =
        {
            onTrigger = function(player, n)
                if hasSquadMate(player) then
                    return quest:progressEvent(done)
                end

                return quest:event(waiting)
            end,
        }
        s[9][zone].onEventFinish[done] = function(player, csid, option, n)
            quest:setVar(player, 'Prog', 9)
        end
    end

    -- Step 9 (2026-12-10, Hexblood, krazy): with Survival Guide teleports off (fast travel off, Iron/Steel/Silver) the
    -- guides are not in the world, so the step "touch the guide in town, then the one at the outpost" cannot be done and
    -- the tutorial (and its Forever Ring) stopped there. Then talking to the NPC counts the two guides as touched.
    for zone, npc in pairs(NPCS) do
        local entry = s[10][zone] and s[10][zone][npc]
        local original = entry and entry.onTrigger
        if original then
            entry.onTrigger = function(player, n)
                if xi.settings.main.ENABLE_SURVIVAL_GUIDE == 0 and player:getCharVar('TutorialBypass') < 2 then
                    player:setCharVar('TutorialBypass', 2)
                end

                return original(player, n)
            end
        end
    end

    -- Level 18: 10,000 gil and 12 Potions instead of the Copper A.M.A.N. voucher
    for zone, _ in pairs(NPCS) do
        s[11][zone].onEventFinish[STEP10[zone]] = function(player, csid, option, n)
            if npcUtil.giveItem(player, { { xi.item.POTION, 12 } }) then
                npcUtil.giveCurrency(player, 'gil', 10000)
                quest:setVar(player, 'Prog', 11)
            end
        end
    end

    -- The end: the Forever Ring instead of the Echad Ring
    for zone, _ in pairs(NPCS) do
        s[12][zone].onEventFinish[STEP11[zone]] = function(player, csid, option, n)
            local gifts = { { xi.item.FREE_CHOCOPASS, 12 } }
            if not player:hasItem(FOREVER_RING) then
                table.insert(gifts, { FOREVER_RING, 1 })
            end

            if npcUtil.giveItem(player, gifts) then
                quest:setVar(player, 'Prog', 12)
            end
        end
    end
end

m:addOverride('xi.server.onServerStart', function()
    super()

    xi.module.modifyInteractionEntry(QUEST_FILE, function(quest)
        local ok, problem = pcall(apply, quest)
        if not ok then
            print('[tutorial_forever] could not change the tutorial: ' .. tostring(problem))
        end
    end)
end)

return m
