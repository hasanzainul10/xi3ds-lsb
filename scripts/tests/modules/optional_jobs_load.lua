-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: Scholar and Dancer (main.ENABLE_SCH_DNC), Geomancer and Rune Fencer
-- (main.ENABLE_GEO_RUN), each pair without its expansion.
--
-- What is loaded is decided when the server starts, so this file is run several times with different settings
-- (xi_test with XI_MAIN_ENABLE_SCH_DNC and XI_MAIN_ENABLE_GEO_RUN set to 0 or 1 in the environment; the era settings: RESTRICT_CONTENT 1,
-- Wings of the Goddess, Abyssea and Seekers of Adoulin off). Each test reads the settings and expects what they say.
-----------------------------------
local function on(key)
    local v = xi.settings.main[key]
    return v == true or (type(v) == 'number' and v ~= 0)
end

local function loaded(id)
    local ok, a = pcall(GetAbility, id)
    return ok and a ~= nil
end

local ja, sp = xi.jobAbility, xi.magic.spell

-- job -> its own abilities that must be there with the switch on, and the ones that stay with their expansion
local PAIRS =
{
    {
        setting = 'ENABLE_SCH_DNC', name = 'Scholar and Dancer',
        open    =
        {
            ja.TRANCE, ja.DRAIN_SAMBA, ja.DRAIN_SAMBA_III, ja.HASTE_SAMBA, ja.CURING_WALTZ, ja.CURING_WALTZ_III, ja.CURING_WALTZ_IV,
            ja.DIVINE_WALTZ, ja.HEALING_WALTZ, ja.QUICKSTEP, ja.BOX_STEP, ja.STUTTER_STEP, ja.REVERSE_FLOURISH, ja.SABER_DANCE,
            ja.FAN_DANCE, ja.TABULA_RASA, ja.LIGHT_ARTS, ja.DARK_ARTS, ja.ADDENDUM_WHITE, ja.ADDENDUM_BLACK, ja.SUBLIMATION,
            ja.ACCESSION, ja.MANIFESTATION, ja.RAPTURE, ja.EBULLIENCE, ja.MODUS_VERITAS, ja.ENLIGHTENMENT,
        },
        closed  = { ja.PRESTO, ja.CLIMACTIC_FLOURISH, ja.CURING_WALTZ_V, ja.CONTRADANCE, ja.LIBRA, ja.PERPETUANCE, ja.IMMANENCE },
    },
    {
        setting = 'ENABLE_GEO_RUN', name = 'Geomancer and Rune Fencer',
        open    =
        {
            ja.BOLSTER, ja.FULL_CIRCLE, ja.LASTING_EMANATION, ja.ECLIPTIC_ATTRITION, ja.LIFE_CYCLE, ja.BLAZE_OF_GLORY, ja.DEMATERIALIZE,
            ja.ENTRUST, ja.ELEMENTAL_SFORZO, ja.IGNIS, ja.TENEBRAE, ja.VALLATION, ja.SWORDPLAY, ja.SWIPE, ja.LUNGE, ja.PFLUG,
            ja.VALIANCE, ja.EMBOLDEN, ja.VIVACIOUS_PULSE, ja.GAMBIT, ja.RAYKE, ja.BATTUTA,
        },
        closed  = { ja.THEURGIC_FOCUS, ja.CONCENTRIC_PULSE, ja.WIDENED_COMPASS, ja.LIEMENT, ja.ONE_FOR_ALL, ja.ODYLLIC_SUBTERFUGE },
    },
}

describe('Optional jobs: what the server loads', function()
    for _, pair in ipairs(PAIRS) do
        it(pair.name .. ': their abilities follow the switch', function()
            local want = on(pair.setting)
            local wrong = {}
            for _, id in ipairs(pair.open) do
                if loaded(id) ~= want then
                    wrong[#wrong + 1] = tostring(id)
                end
            end

            assert(#wrong == 0, string.format('%s is %s, yet these abilities are %s: %s', pair.setting, want and 'on' or 'off',
                want and 'missing' or 'loaded', table.concat(wrong, ', ')))
        end)

        it(pair.name .. ': abilities above level 75 or of Abyssea stay off', function()
            local wrong = {}
            for _, id in ipairs(pair.closed) do
                if loaded(id) then
                    wrong[#wrong + 1] = tostring(id)
                end
            end

            assert(#wrong == 0, 'loaded although they belong to a switched-off expansion: ' .. table.concat(wrong, ', '))
        end)
    end

    it('the era itself is untouched: no ability of Wings of the Goddess for the old jobs', function()
        -- (these came with the same expansions for the 18 jobs of the era: the switches must not open them)
        local wrong = {}
        for _, id in ipairs({ ja.RETALIATION, ja.FOOTWORK, ja.AFFLATUS_SOLACE, ja.COMPOSURE, ja.VELOCITY_SHOT, ja.SEKKANOKI, ja.YONIN }) do
            if loaded(id) then
                wrong[#wrong + 1] = tostring(id)
            end
        end

        assert(#wrong == 0, 'loaded: ' .. table.concat(wrong, ', '))
    end)
end)

describe('Optional jobs: a level 75 character of the job', function()
    local player

    before_each(function()
        player = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = xi.job.WAR, level = 75, race = xi.race.HUME_M })
    end)

    local function become(job, level)
        player:unlockJob(job)
        player:changeJob(job)
        player:setLevel(level or 75)
        player:capAllSkills()
        player:setTP(3000)
        player:setMP(player:getMaxMP())
    end

    -- 0 = it can learn the spell now (the right job and level). A spell's content tag is not asked here: the server
    -- keeps a learned spell of switched-off content out of the character's list when the character is loaded
    -- (charutils::LoadFromCharSpellsSQL), which a test cannot see. So for spells only "on" is checked.
    local function knows(spell)
        return player:canLearnSpell(spell) == 0
    end

    it('Dancer: traits, a samba, and Curing Waltz III from level 50', function()
        become(xi.job.DNC)
        local want = on('ENABLE_SCH_DNC')
        assert(player:hasTrait(xi.trait.EVASION_BONUS) == want, 'Evasion Bonus: ' .. tostring(player:hasTrait(xi.trait.EVASION_BONUS)))
        -- (Dual Wield for Dancer came with Abyssea: it stays off either way)
        assert(not player:hasTrait(xi.trait.DUAL_WIELD), 'a Dancer has Dual Wield')

        player.actions:useAbility(player, ja.HASTE_SAMBA)
        xi.test.world:tick()
        assert(player:hasStatusEffect(xi.effect.HASTE_SAMBA) == want, 'Haste Samba: ' .. tostring(player:hasStatusEffect(xi.effect.HASTE_SAMBA)))

        if want then
            -- Curing Waltz III: not at 49, from 50 (the era's level; 45 only from December 2010)
            local function waltzHeals(level)
                player:setLevel(level)
                player:setTP(3000)
                player:setHP(50)
                player.actions:useAbility(player, ja.CURING_WALTZ_III)
                xi.test.world:tick()
                return player:getHP() > 50
            end

            assert(not waltzHeals(49), 'Curing Waltz III works at level 49')
            assert(waltzHeals(50), 'Curing Waltz III does not work at level 50')
        end
    end)

    it('Scholar: Light Arts and its Regen bonus, Klimaform, no Embrava', function()
        become(xi.job.SCH)
        local want = on('ENABLE_SCH_DNC')
        player.actions:useAbility(player, ja.LIGHT_ARTS)
        xi.test.world:tick()
        assert(player:hasStatusEffect(xi.effect.LIGHT_ARTS) == want, 'Light Arts: ' .. tostring(player:hasStatusEffect(xi.effect.LIGHT_ARTS)))
        assert(not want or knows(sp.KLIMAFORM), 'Klimaform cannot be learned')
        assert(not knows(sp.EMBRAVA) and not knows(sp.KAUSTRA), 'Embrava or Kaustra can be learned')
        if want then
            -- 1 per ten levels at the level 75 cap: 6 (the core value is 18)
            assert(player:getMod(xi.mod.LIGHT_ARTS_REGEN) == 6, 'Light Arts Regen bonus is ' .. player:getMod(xi.mod.LIGHT_ARTS_REGEN))
            assert(player:getMod(xi.mod.REGEN_DURATION) == 12, 'Light Arts Regen duration bonus is ' .. player:getMod(xi.mod.REGEN_DURATION))
        end
    end)

    it('Geomancer: its spells, Frailty and Malaise below the cap, no Haste', function()
        become(xi.job.GEO)
        local want = on('ENABLE_GEO_RUN')
        for _, spell in ipairs({ sp.INDI_REGEN, sp.GEO_REFRESH, sp.INDI_FURY, sp.GEO_FURY, sp.INDI_FRAILTY, sp.GEO_FRAILTY, sp.INDI_MALAISE, sp.GEO_MALAISE, sp.FIRA, sp.THUNDARA }) do
            assert(not want or knows(spell), string.format('spell %d cannot be learned', spell))
        end

        assert(not knows(sp.INDI_HASTE) and not knows(sp.GEO_HASTE) and not knows(sp.INDI_WILT), 'a spell above the cap can be learned')
    end)

    it('Rune Fencer: runes, Foil, and Swordplay gives evasion', function()
        become(xi.job.RUN)
        local want = on('ENABLE_GEO_RUN')
        assert(not want or knows(sp.FOIL), 'Foil cannot be learned')
        assert(not knows(sp.CRUSADE), 'Crusade can be learned at 75')
        for _ = 1, 3 do
            player.actions:useAbility(player, ja.IGNIS)
            xi.test.world:tick()
            xi.test.world:skipTime(6)
        end

        assert((player:getActiveRuneCount() == 3) == want, 'runes: ' .. player:getActiveRuneCount())

        local before = player:getMod(xi.mod.EVA)
        player.actions:useAbility(player, ja.SWORDPLAY)
        xi.test.world:tick()
        assert(player:hasStatusEffect(xi.effect.SWORDPLAY) == want, 'Swordplay: ' .. tostring(player:hasStatusEffect(xi.effect.SWORDPLAY)))
        if want then
            -- (it was xi.mod.EVASION, which does not exist: no evasion at the start)
            assert(player:getMod(xi.mod.EVA) == before + 3, string.format('Swordplay evasion: %d -> %d', before, player:getMod(xi.mod.EVA)))
            player:delStatusEffect(xi.effect.SWORDPLAY)
            assert(player:getMod(xi.mod.EVA) == before, string.format('after Swordplay: %d, before %d', player:getMod(xi.mod.EVA), before))
        end
    end)
end)
