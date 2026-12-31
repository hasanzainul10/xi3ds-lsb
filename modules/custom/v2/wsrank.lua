-----------------------------------
-- Squadmates V2 (2026-12-16, Discord Yurial; the owner: no separate "Most damage", "Best" itself goes by damage): the
-- damage a squad mate's body would do with each of its weapon skills
--
-- The gambit engine's "Best" weapon skill is the LAST usable one of the body's list (gambits_container.cpp
-- OpeningWeaponSkill; at an open skillchain the highest chain level wins and, among equal ones, again the last). The map
-- server builds that list (gambit_char_controller.cpp RefreshWeaponSkills): it was sorted by skill level only. For a bot
-- it now asks W.score for each usable weapon skill and sorts by it, the most damage last; equal scores keep the skill
-- order. The player's preferred list (SQUAD_WSP_1..6) still replaces the list after that, as before. A score of 0 (no
-- data for that weapon skill) makes the map server keep the old skill order for the whole list.
--
-- The estimate, at 1000 TP, from what the body holds and its stats now (defense, pDIF, criticals, accuracy and gear
-- bonuses are left out: it only has to put its weapon skills in a sensible order):
--   physical, ranged   (D + sum wsc * stat) * (fTP + (hits - 1) * (fTP when multiHitfTP, else 1))
--                      D = the main weapon's damage (hand-to-hand: + skill * 0.11 + 3) or the ranged weapon's; as in
--                      xi.weaponskills.calculateRawWSDmg every hit adds the stat share, only the first has the fTP
--   magical            (D + level + sum wsc * stat) * fTP   (rough; D of the ranged weapon for archery / marksmanship)
--   hp                 HP * fTP (Spirits Within)
--   none               no damage (Starlight, Moonlight, Energy Drain ...): the lowest score
-- The numbers come from modules/custom/lua/squad_ws_data.lua (tools/core_files/gen_squad_ws_data.py); a weapon skill's
-- era override is used when the server runs it (xi.pre for its expansion).
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.wsrank = xi.v2.wsrank or {}
local W = xi.v2.wsrank

local okData, data = pcall(require, 'modules/custom/lua/squad_ws_data')
W.data = (okData and type(data) == 'table') and data or { WS = {} }

local STAT_MOD = { str = 8, dex = 9, vit = 10, agi = 11, int = 12, mnd = 13, chr = 14 } -- (xi.mod; used when xi.mod is not loaded)
local HAND_TO_HAND = 1

local function call(entity, method, ...)
    local fn = entity[method]
    if type(fn) ~= 'function' then
        return 0
    end

    local ok, value = pcall(fn, entity, ...)
    return (ok and tonumber(value)) or 0
end

-- the numbers in effect for a weapon skill: its era override when the server runs that, else the script's
function W.entry(id)
    local ws = W.data.WS[id]
    if ws == nil then
        return nil
    end

    local era = ws.era
    if era ~= nil and type(xi.pre) == 'function' and type(xi.expansion) == 'table' and xi.expansion[era.tag] ~= nil then
        local ok, pre = pcall(xi.pre, xi.expansion[era.tag])
        if ok and pre then
            return era
        end
    end

    return ws
end

-- what the estimate needs from a body: { main, ranged, level, hp, stats = { str = .., ... } }
function W.body(entity)
    local stats = {}
    for stat, fallback in pairs(STAT_MOD) do
        local mod = (type(xi.mod) == 'table' and xi.mod[string.upper(stat)]) or fallback
        stats[stat] = call(entity, 'getStat', mod)
    end

    local main = call(entity, 'getWeaponDmg')
    local mainSlot = (type(xi.slot) == 'table' and xi.slot.MAIN) or 0
    local h2h = (type(xi.skill) == 'table' and xi.skill.HAND_TO_HAND) or HAND_TO_HAND
    local skillType = call(entity, 'getWeaponSkillType', mainSlot)
    if skillType == h2h or skillType == 0 then
        main = main + call(entity, 'getSkillLevel', h2h) * 0.11 + 3
    end

    return { main = main, ranged = call(entity, 'getRangedDmg'), level = call(entity, 'getMainLvl'), hp = call(entity, 'getHP'), stats = stats }
end

-- the estimated damage of one weapon skill entry (W.entry) for a body (W.body) at 1000 TP; nil for no entry
function W.estimate(entry, body)
    if entry == nil then
        return nil
    end

    local ftp = (entry.ftp and entry.ftp[1]) or 1
    local share = 0
    for stat, wsc in pairs(entry.wsc or {}) do
        share = share + wsc * (body.stats[stat] or 0)
    end

    if entry.kind == 'physical' or entry.kind == 'ranged' then
        local d = entry.kind == 'ranged' and body.ranged or body.main
        local hits = math.max(1, entry.hits or 1)
        return (d + share) * (ftp + (hits - 1) * (entry.multi and ftp or 1))
    elseif entry.kind == 'magical' then
        local d = entry.slot == 'ranged' and body.ranged or body.main
        return (d + body.level + share) * ftp
    elseif entry.kind == 'hp' then
        return body.hp * ftp
    end

    return 0
end

-- Called by the map server (gambit_char_controller.cpp RefreshWeaponSkills) for each weapon skill a bot can use now:
-- the estimated damage, at least 1; 0 when there is no data for it (the map server then keeps its skill order).
function W.score(entity, id, body)
    local entry = W.entry(id)
    if entry == nil or entity == nil then
        return 0
    end

    local value = W.estimate(entry, body or W.body(entity))
    return math.max(1, math.floor(tonumber(value) or 0))
end

return W
