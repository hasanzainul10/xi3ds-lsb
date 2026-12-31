-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: Geomancer's and Rune Fencer's level 75 gear (artifact, +1, relic).
-- The list is modules/custom/tests/optional_jobs_gear_data.lua, made with the SQL from one file
-- (modules/custom/tools/gen_optional_jobs_gear.py), so this test checks what the database gives a character, not a copy.
--
-- Every piece: its job at its level wears it and gets exactly its values, one level lower does not wear it, another job
-- does not wear it. Then the pieces whose value is an ability: that the ability really changes.
-- Run: xi_test --file optional_jobs_gear
-----------------------------------
local GEAR = require('modules/custom/tests/optional_jobs_gear_data')
local note = require('modules/custom/tests/lib_optional_fight').line
local needs = require('modules/custom/tests/lib_optional_switch').needs

local JOB  = { GEO = xi.job.GEO, RUN = xi.job.RUN }
local SLOT = { head = xi.slot.HEAD, body = xi.slot.BODY, hands = xi.slot.HANDS, legs = xi.slot.LEGS, feet = xi.slot.FEET }
local ja, sp, fx = xi.jobAbility, xi.magic.spell, xi.effect

local function spawn(job, level)
    local p = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE, job = job, level = level or 75, race = xi.race.HUME_M })
    p:capAllSkills()
    p:setMP(p:getMaxMP())
    return p
end

local function wear(p, item, slot)
    if not p:hasItem(item) then
        p:addItem(item)
    end

    p:equipItem(item, nil, slot)
    xi.test.world:tick()
    return p:getEquipID(slot) == item
end

local function byKey(key)
    for _, row in ipairs(GEAR) do
        if row.key == key then
            return row
        end
    end

    error('no piece ' .. key)
end

describe('Optional jobs gear: every piece', function()
    it('is worn by its job at its level and gives its values', function()
        local wrong, checked = {}, 0
        for _, row in ipairs(GEAR) do
            local p = spawn(JOB[row.job], row.level)
            local before = {}
            for mod in pairs(row.mods) do
                before[mod] = p:getMod(xi.mod[mod])
            end

            if not wear(p, row.id, SLOT[row.slot]) then
                wrong[#wrong + 1] = row.name .. ': not worn at level ' .. row.level
            else
                for mod, value in pairs(row.mods) do
                    local got = p:getMod(xi.mod[mod]) - before[mod]
                    checked = checked + 1
                    if got ~= value then
                        wrong[#wrong + 1] = string.format('%s: %s %d, should be %d', row.name, mod, got, value)
                    end
                end
            end
        end

        note('gear: %d pieces, %d values checked on a character, %d wrong', #GEAR, checked, #wrong)
        assert(#wrong == 0, table.concat(wrong, '; '))
    end)

    it('is not worn one level too low', function()
        local wrong = {}
        for _, row in ipairs(GEAR) do
            local p = spawn(JOB[row.job], row.level - 1)
            if wear(p, row.id, SLOT[row.slot]) then
                wrong[#wrong + 1] = row.name .. ' at level ' .. (row.level - 1)
            end
        end

        assert(#wrong == 0, 'worn too early: ' .. table.concat(wrong, ', '))
    end)

    it('is not worn by another job', function()
        local wrong = {}
        local war, other = spawn(xi.job.WAR, 75), nil
        for _, row in ipairs(GEAR) do
            other = other or {}
            local otherJob = row.job == 'GEO' and xi.job.RUN or xi.job.GEO
            other[otherJob] = other[otherJob] or spawn(otherJob, 75)
            if wear(war, row.id, SLOT[row.slot]) then
                wrong[#wrong + 1] = row.name .. ' by a Warrior'
            end

            if wear(other[otherJob], row.id, SLOT[row.slot]) then
                wrong[#wrong + 1] = row.name .. ' by the other job'
            end
        end

        assert(#wrong == 0, 'worn by the wrong job: ' .. table.concat(wrong, ', '))
    end)
end)

describe('Optional jobs gear: the pieces that change an ability #exhaustive', function()
    local it = needs(it, 'GEO', 'RUN')

    local function use(p, target, ability)
        p:resetRecasts()
        p.actions:useAbility(target, ability)
        xi.test.world:tick()
    end

    local function cast(p, target, spell, seconds)
        p:addSpell(spell)
        xi.test.world:skipTime(4)
        p:setMP(p:getMaxMP())
        p:resetRecasts()
        p.actions:useSpell(target, spell)
        xi.test.world:skipTime(seconds or 8)
        xi.test.world:tick()
    end

    local function seconds(effect)
        return effect and math.floor(effect:getDuration() / 1000 + 0.5) or -1
    end

    it('Runeist\'s Coat: Vallation 130 s (120 s without), the +1 132 s', function()
        local function vallation(item)
            local run = spawn(xi.job.RUN)
            if item then
                assert(wear(run, item, xi.slot.BODY), 'the coat is not worn')
            end

            use(run, run, ja.IGNIS)
            use(run, run, ja.VALLATION)
            return seconds(run:getStatusEffect(fx.VALLATION))
        end

        local plain, af, plus = vallation(nil), vallation(byKey('runeists_coat').id), vallation(byKey('runeists_coat_+1').id)
        note('gear: Vallation %d s, with Runeist\'s Coat %d s, with the +1 %d s', plain, af, plus)
        assert(plain == 120 and af == 130 and plus == 132, string.format('Vallation lasts %d / %d / %d s', plain, af, plus))
    end)

    it('Sigil Mitons: Swordplay starts at 6 (3 without)', function()
        local function swordplay(item)
            local run = spawn(xi.job.RUN)
            if item then
                assert(wear(run, item, xi.slot.HANDS), 'the mitons are not worn')
            end

            use(run, run, ja.SWORDPLAY)
            local effect = run:getStatusEffect(fx.SWORDPLAY)
            return effect and effect:getPower() or -1
        end

        local plain, relic = swordplay(nil), swordplay(byKey('sigil_mitons').id)
        note('gear: Swordplay starts at %d, with Sigil Mitons at %d', plain, relic)
        assert(plain == 3 and relic == 6, string.format('Swordplay starts at %d / %d', plain, relic))
    end)

    it('Lodestone Galero: Bolster 270 s (240 s without)', function()
        local function bolster(item)
            local geo = spawn(xi.job.GEO)
            if item then
                assert(wear(geo, item, xi.slot.HEAD), 'the galero is not worn')
            end

            use(geo, geo, ja.BOLSTER)
            return seconds(geo:getStatusEffect(fx.BOLSTER))
        end

        local plain, relic = bolster(nil), bolster(byKey('lodestone_galero').id)
        note('gear: Bolster %d s, with Lodestone Galero %d s', plain, relic)
        assert(plain == 240 and relic == 270, string.format('Bolster lasts %d / %d s', plain, relic))
    end)

    it('Lodestone Pants: an Indi spell lasts 195 s (180 s without)', function()
        local function indi(item)
            local geo = spawn(xi.job.GEO)
            if item then
                assert(wear(geo, item, xi.slot.LEGS), 'the pants are not worn')
            end

            cast(geo, geo, sp.INDI_FURY, 6)
            local effect = geo:getStatusEffect(fx.COLURE_ACTIVE)
            -- (asked a few seconds after the cast: the time it was given is what counts)
            return effect and math.floor((effect:getDuration()) / 1000 + 0.5) or -1
        end

        local plain, relic = indi(nil), indi(byKey('lodestone_pants').id)
        note('gear: Indi-Fury lasts %d s, with Lodestone Pants %d s', plain, relic)
        assert(plain == 180 and relic == 195, string.format('Indi-Fury lasts %d / %d s', plain, relic))
    end)

    it('Runeist\'s Bottes: Pflug 20 (15 without), the +1 22', function()
        local function pflug(item)
            local run = spawn(xi.job.RUN)
            if item then
                assert(wear(run, item, xi.slot.FEET), 'the bottes are not worn')
            end

            use(run, run, ja.IGNIS)
            use(run, run, ja.PFLUG)
            local effect = run:getStatusEffect(fx.PFLUG)
            return effect and effect:getPower() or -1
        end

        local plain, af, plus = pflug(nil), pflug(byKey('runeists_bottes').id), pflug(byKey('runeists_bottes_+1').id)
        note('gear: Pflug %d, with Runeist\'s Bottes %d, with the +1 %d', plain, af, plus)
        assert(plain == 15 and af == 20 and plus == 22, string.format('Pflug is %d / %d / %d', plain, af, plus))
    end)

    it('Geomancer\'s Tunic: Life Cycle gives the luopan a fifth more', function()
        local function lifeCycle(item)
            local geo = spawn(xi.job.GEO)
            if item then
                assert(wear(geo, item, xi.slot.BODY), 'the tunic is not worn')
            end

            cast(geo, geo, sp.GEO_FURY, 8)
            local luopan = geo:getPet()
            assert(luopan, 'no luopan')
            xi.test.world:skipTime(3)
            geo:setHP(1000)
            luopan:setHP(100)
            use(geo, geo, ja.LIFE_CYCLE)
            xi.test.world:tick()
            return luopan:getHP() - 100, 1000 - geo:getHP()
        end

        local plain, cost = lifeCycle(nil)
        local af = lifeCycle(byKey('geomancers_tunic').id)
        local plus = lifeCycle(byKey('geomancers_tunic_+1').id)
        note('gear: Life Cycle gives the luopan %d HP for %d of the Geomancer\'s, with Geomancer\'s Tunic %d, with the +1 %d', plain, cost, af, plus)
        assert(plain > 0 and af > plain and plus > af, string.format('Life Cycle gave %d / %d / %d', plain, af, plus))
    end)

    it('Lodestone Mitaines: Full Circle gives back more MP', function()
        local function fullCircle(item)
            local geo = spawn(xi.job.GEO)
            if item then
                assert(wear(geo, item, xi.slot.HANDS), 'the mitaines are not worn')
            end

            cast(geo, geo, sp.GEO_FURY, 8)
            assert(geo:hasPet(), 'no luopan')
            xi.test.world:skipTime(3)
            geo:setMP(0)
            use(geo, geo, ja.FULL_CIRCLE)
            xi.test.world:skipTime(2)
            return geo:getMP()
        end

        local plain, relic = fullCircle(nil), fullCircle(byKey('lodestone_mitaines').id)
        note('gear: Full Circle gives back %d MP, with Lodestone Mitaines %d MP (Geo-Fury costs 140)', plain, relic)
        assert(plain > 0 and relic > plain, string.format('Full Circle gave back %d / %d MP', plain, relic))
    end)
end)
