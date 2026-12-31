-----------------------------------
-- Optional jobs (2026-12-25): a Rule Set for each of the four jobs in its usual role, as the tests use them. A first
-- draft of what their Stock Rule Sets could be (the kit's editor holds the real ones: squad_editor.lua STOCK_TEMPLATES).
--   Dancer: melee with Haste Samba, a waltz for a hurt member, Box Step, weapon skills
--   Scholar: healer under Light Arts and Addendum: White
--   Geomancer: Geo-Frailty on the enemy, Indi-Fury around itself
--   Rune Fencer: tank with water runes, Vallation, Flash, Foil, Swordplay
-----------------------------------
local function ws(tp)
    return { on = true, target = 'SELF', cond = { 'TP_GTE', tp or 1000 }, action = { 'ws', 'BEST' } }
end

return
{
    DNC =
    {
        { on = true, target = 'PARTY', conds = { { 'HPP_LT', 50 }, { 'TP_GTE', 500, of = 'SELF' } }, action = { 'ja', 'CURING_WALTZ_III' } },
        { on = true, target = 'SELF', conds = { { 'NO_SAMBA' }, { 'TP_GTE', 350 } }, action = { 'ja', 'HASTE_SAMBA' } },
        ws(1000),
        { on = true, target = 'TARGET', conds = { { 'TP_GTE', 300, of = 'SELF' } }, action = { 'ja', 'BOX_STEP' }, retry = 30 },
    },
    SCH =
    {
        { on = true, target = 'SELF', conds = { { 'NOT_STATUS', 'LIGHT_ARTS' }, { 'NOT_STATUS', 'ADDENDUM_WHITE' } }, action = { 'ja', 'LIGHT_ARTS' } },
        { on = true, target = 'SELF', cond = { 'STATUS', 'LIGHT_ARTS' }, action = { 'ja', 'ADDENDUM_WHITE' } },
        { on = true, target = 'PARTY', cond = { 'HPP_LT', 40 }, action = { 'family', 'CURE' } },
        { on = true, target = 'PARTY', cond = { 'HPP_LT', 75 }, action = { 'curefit' } },
        { on = true, target = 'PARTY', conds = { { 'HPP_LT', 90 }, { 'NOT_STATUS', 'REGEN' } }, action = { 'spell', 'REGEN_III' } },
        { on = true, target = 'PARTY', cond = { 'ERASABLE' }, action = { 'spell', 'ERASE' } },
    },
    GEO =
    {
        { on = true, target = 'TARGET', conds = { { 'NOT_HAS_PET', of = 'SELF' } }, action = { 'spell', 'GEO_FRAILTY' } },
        { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'COLURE_ACTIVE' }, action = { 'spell', 'INDI_FURY' } },
    },
    RUN =
    {
        { on = true, target = 'SELF', cond = { 'NO_MAX_RUNE' }, action = { 'ja', 'UNDA' } },
        { on = true, target = 'TARGET', cond = { 'NOT_HAS_TOP_ENMITY' }, action = { 'ja', 'PROVOKE' } },
        { on = true, target = 'TARGET', cond = { 'NOT_STATUS', 'FLASH' }, action = { 'spell', 'FLASH' } },
        { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'FOIL' }, action = { 'spell', 'FOIL' } },
        { on = true, target = 'SELF', conds = { { 'HAS_RUNES' }, { 'NOT_STATUS', 'VALLATION' } }, action = { 'ja', 'VALLATION' } },
        { on = true, target = 'SELF', cond = { 'NOT_STATUS', 'SWORDPLAY' }, action = { 'ja', 'SWORDPLAY' } },
        { on = true, target = 'SELF', cond = { 'HPP_LT', 60 }, action = { 'ja', 'VIVACIOUS_PULSE' } },
        ws(1000),
    },
}
