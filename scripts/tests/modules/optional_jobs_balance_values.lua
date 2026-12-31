-----------------------------------
-- XI: Forever Offline (2026-12-25) optional jobs: the level-75 balance values, measured on real characters.
--
-- Run with both switches on (run-tests.ps1 -File optional_jobs_balance_values). Each test prints a line that starts
-- with BALANCE (result.ps1 shows them) and checks the values this world sets:
--   Scholar    Light Arts Regen bonus 6 (core 18): Regen III 26 a tick for 72 s
--   Geomancer  Regen and Poison 10 a tick, Refresh 2 at 450 combined skill; Blaze of Glory + Ecliptic Attrition x 1.75
--   Rune Fencer Valiance 10 % per rune for the others (15 % for itself); Lunge and Swipe as in the core
-- Report: the balance report of 2026-12-25 (not in the repository)
-----------------------------------
local ja, sp, fx = xi.jobAbility, xi.magic.spell, xi.effect

local note = require('modules/custom/tests/lib_optional_fight').line
local needs = require('modules/custom/tests/lib_optional_switch').needs

local function spawn(job, level, zone)
    local p = xi.test.world:spawnPlayer({ zone = zone or xi.zone.WEST_RONFAURE, job = job, level = level or 75, race = xi.race.HUME_M })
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
end

-- cast and let the spell finish
local function cast(p, target, spell, seconds)
    p:addSpell(spell)
    xi.test.world:skipTime(4) -- (the wait after its last action)
    p:setMP(p:getMaxMP())
    p:resetRecasts()
    p.actions:useSpell(target, spell)
    xi.test.world:skipTime(seconds or 8)
    xi.test.world:tick()
end

-- a Wild Rabbit with a big HP pool that does not die, and the character next to it
local function dummy(p)
    local mob = p.entities:get('Wild_Rabbit')
    mob:respawn()
    xi.test.world:tick()
    mob:setMobMod(xi.mobMod.NO_MOVE, 1)
    mob:setUnkillable(true)
    mob:setMod(xi.mod.HP, 30000)
    mob:updateHealth()
    mob:setHP(30000)
    p.entities:moveTo(mob)
    xi.test.world:tick()
    return mob
end

local function use(p, target, ability)
    p:resetRecasts()
    p.actions:useAbility(target, ability)
    xi.test.world:tick()
end

describe('Optional jobs balance: Scholar', function()
    local it = needs(it, 'SCH')
    it('Regen III: a White Mage 20 for 60 s, a Scholar under Light Arts 26 for 72 s', function()
        local whm = spawn(xi.job.WHM)
        cast(whm, whm, sp.REGEN_III)
        local w = whm:getStatusEffect(fx.REGEN)
        assert(w, 'the White Mage has no Regen')

        local sch = spawn(xi.job.SCH)
        use(sch, sch, ja.LIGHT_ARTS)
        assert(sch:hasStatusEffect(fx.LIGHT_ARTS), 'no Light Arts: is main.ENABLE_SCH_DNC on?')
        cast(sch, sch, sp.REGEN_III)
        local s = sch:getStatusEffect(fx.REGEN)
        assert(s, 'the Scholar has no Regen')

        note('Regen III  WHM %d HP/tick for %d s  |  SCH (Light Arts) %d HP/tick for %d s', w:getPower(), w:getDuration() / 1000,
            s:getPower(), s:getDuration() / 1000)
        assert(w:getPower() == 20, 'White Mage Regen III is ' .. w:getPower())
        assert(s:getPower() == 26, 'Scholar Regen III is ' .. s:getPower())
        assert(math.abs(s:getDuration() / 1000 - 72) <= 1, 'Scholar Regen III lasts ' .. s:getDuration() / 1000)
    end)

    it('Dark Arts: a helix and Thunder IV against a Black Mage', function()
        stub('xi.combat.magicHitRate.calculateResistRate', 1.0)
        local function nuke(job, arts, spell)
            local p = spawn(job)
            local mob = dummy(p)
            if arts then
                use(p, p, ja.DARK_ARTS)
                use(p, p, ja.ADDENDUM_BLACK)
            end

            local before = mob:getHP()
            cast(p, mob, spell, 10)
            return before - mob:getHP()
        end

        local blm = nuke(xi.job.BLM, false, sp.THUNDER_IV)
        local sch = nuke(xi.job.SCH, true, sp.THUNDER_IV)
        local helix = nuke(xi.job.SCH, true, sp.IONOHELIX)
        note('Thunder IV on a Wild Rabbit  BLM %d  |  SCH (Dark Arts, Addendum: Black) %d  |  Ionohelix first hit %d', blm, sch, helix)
        assert(blm > 0 and sch > 0, 'a nuke did no damage')
        assert(sch <= blm, 'a Scholar out-nukes a Black Mage with the same spell')
    end)
end)

describe('Optional jobs balance: Geomancer', function()
    local it = needs(it, 'GEO')
    local geo

    before_each(function()
        geo = spawn(xi.job.GEO)
        wear(geo, xi.item.MATRE_BELL, xi.slot.RANGED)
    end)

    local function aura(entity)
        local e = entity:getStatusEffect(fx.COLURE_ACTIVE)
        return e and e:getSubPower() or -1
    end

    it('Indi auras at 450 combined skill: Regen 10, Poison 10, Refresh 2', function()
        local skill = geo:getSkillLevel(xi.skill.GEOMANCY) + geo:getSkillLevel(xi.skill.HANDBELL)
        local got = {}
        for _, row in ipairs({ { 'Regen', sp.INDI_REGEN }, { 'Poison', sp.INDI_POISON }, { 'Refresh', sp.INDI_REFRESH }, { 'Fury', sp.INDI_FURY },
            { 'Barrier', sp.INDI_BARRIER }, { 'Precision', sp.INDI_PRECISION }, { 'Acumen', sp.INDI_ACUMEN }, { 'Frailty', sp.INDI_FRAILTY },
            { 'Malaise', sp.INDI_MALAISE }, { 'Torpor', sp.INDI_TORPOR } }) do
            geo:delStatusEffect(fx.COLURE_ACTIVE)
            xi.test.world:skipTime(4)
            cast(geo, geo, row[2], 8)
            got[row[1]] = aura(geo)
            if got[row[1]] < 0 then
                note('(debug) Indi-%s did not land: MP %d, has the spell %s, casting %s', row[1], geo:getMP(),
                    tostring(geo:hasSpell(row[2])), tostring(geo:getCurrentAction()))
            end
        end

        note('GEO Indi at combined skill %d  Regen %d  Poison %d  Refresh %d  Fury %d%%  Barrier %d%%  Precision %d  Acumen %d  Frailty %d%%  Malaise %d  Torpor %d',
            skill, got.Regen, got.Poison, got.Refresh, got.Fury, got.Barrier, got.Precision, got.Acumen, got.Frailty, got.Malaise, got.Torpor)
        assert(skill == 450, 'combined skill is ' .. skill .. ': is the bell on?')
        assert(got.Regen == 10, 'Indi-Regen is ' .. got.Regen)
        assert(got.Poison == 10, 'Indi-Poison is ' .. got.Poison)
        assert(got.Refresh == 2, 'Indi-Refresh is ' .. got.Refresh)
        assert(got.Fury == 19, 'Indi-Fury is ' .. got.Fury .. ' (not changed: 19)')
        assert(got.Frailty >= 8, 'Indi-Frailty is ' .. got.Frailty .. ': it should be castable at 75')
        assert(got.Malaise >= 9, 'Indi-Malaise is ' .. got.Malaise .. ': it should be castable at 75')
    end)

    it('Bolster doubles an Indi aura', function()
        use(geo, geo, ja.BOLSTER)
        cast(geo, geo, sp.INDI_FURY, 6)
        note('GEO Indi-Fury under Bolster %d%%', aura(geo))
        assert(aura(geo) == 39 or aura(geo) == 38, 'Indi-Fury under Bolster is ' .. aura(geo))
    end)

    it('Geo-Fury: Blaze of Glory x 1.5, then Ecliptic Attrition to x 1.75 (not x 1.875)', function()
        cast(geo, geo, sp.GEO_FURY, 8)
        local luopan = geo:getPet()
        assert(luopan, 'no luopan')
        local base = aura(luopan)
        note('(debug) before Full Circle: luopan %.1f yalms away, HP %d', geo:checkDistance(luopan), luopan:getHP())
        xi.test.world:skipTime(3)
        use(geo, geo, ja.FULL_CIRCLE)
        for _ = 1, 5 do
            xi.test.world:skipTime(2)
        end

        assert(not geo:hasPet(), 'Full Circle did not take the luopan away')
        use(geo, geo, ja.BLAZE_OF_GLORY)
        assert(geo:hasStatusEffect(fx.BLAZE_OF_GLORY), 'no Blaze of Glory')
        cast(geo, geo, sp.GEO_FURY, 8)
        luopan = geo:getPet()
        assert(luopan, 'no luopan after Blaze of Glory')
        local blaze = aura(luopan)
        xi.test.world:skipTime(4)
        use(geo, geo, ja.ECLIPTIC_ATTRITION)
        xi.test.world:skipTime(2)
        local both = aura(luopan)
        note('(debug) Ecliptic Attrition used: %s', tostring(luopan:getLocalVar('eclipticAttrition')))

        note('GEO Geo-Fury  plain %d%%  Blaze of Glory %d%%  + Ecliptic Attrition %d%%  (multiplied would be %d%%)', base, blaze, both,
            math.floor(blaze * 1.25))
        assert(blaze == math.floor(base * 1.5) or blaze == math.floor(19.65 * 1.5), 'Blaze of Glory gave ' .. blaze .. ' from ' .. base)
        assert(both == math.floor(blaze * 1.75 / 1.5), 'both together gave ' .. both)
        assert(both < math.floor(blaze * 1.25), 'the two bonuses still multiply')
    end)

    it('the luopan stands where the spell was aimed, not at 0, 0, 0', function()
        cast(geo, geo, sp.GEO_REFRESH, 8)
        local luopan = geo:getPet()
        assert(luopan, 'no luopan')
        local p = luopan:getPos()
        note('GEO luopan at %.1f %.1f %.1f, the Geomancer at %.1f %.1f %.1f', p.x, p.y, p.z, geo:getXPos(), geo:getYPos(), geo:getZPos())
        assert(geo:checkDistance(luopan) < 12, 'the luopan is ' .. geo:checkDistance(luopan) .. ' yalms away')
    end)

    -- (2026-12-27, the review of the four jobs)
    it('an aura goes back to its own strength when Bolster ends', function()
        use(geo, geo, ja.BOLSTER)
        cast(geo, geo, sp.INDI_FURY, 6)
        local doubled = aura(geo)
        geo:delStatusEffect(fx.BOLSTER)
        xi.test.world:tick()
        note('GEO Indi-Fury under Bolster %d%%, after Bolster %d%%', doubled, aura(geo))
        assert(doubled == 38, 'Indi-Fury under Bolster is ' .. doubled)
        assert(aura(geo) == 19, 'Indi-Fury after Bolster is ' .. aura(geo) .. ' (it stayed doubled before the fix)')
    end)

    it('Lasting Emanation counts once for a luopan', function()
        cast(geo, geo, sp.GEO_FURY, 8)
        local luopan = geo:getPet()
        assert(luopan, 'no luopan')
        local plain = luopan:getMod(xi.mod.REGEN_DOWN)
        xi.test.world:skipTime(3) -- (the wait after the cast)
        use(geo, geo, ja.LASTING_EMANATION)
        xi.test.world:skipTime(2)
        local once = luopan:getMod(xi.mod.REGEN_DOWN)
        use(geo, geo, ja.LASTING_EMANATION)
        xi.test.world:skipTime(2)
        note('GEO luopan HP loss a tick: %d, with Lasting Emanation %d, used again %d', plain, once, luopan:getMod(xi.mod.REGEN_DOWN))
        assert(once == plain - math.floor(luopan:getMainLvl() / 14), 'Lasting Emanation took ' .. (plain - once))
        assert(luopan:getMod(xi.mod.REGEN_DOWN) == once, 'a second use took more off')
    end)

    it('Idris: its luopan takes 15 % less on top of the 50 %, outside the damage taken cap', function()
        cast(geo, geo, sp.GEO_FURY, 8)
        local luopan = geo:getPet()
        assert(luopan, 'no luopan')
        assert(luopan:getMod(xi.mod.DMG) == -5000 and luopan:getMod(xi.mod.UDMGPHYS) == 0, 'a plain luopan: DMG ' .. luopan:getMod(xi.mod.DMG)
            .. ', UDMGPHYS ' .. luopan:getMod(xi.mod.UDMGPHYS))
        xi.test.world:skipTime(3) -- (the wait after the cast)
        use(geo, geo, ja.FULL_CIRCLE)
        for _ = 1, 5 do
            xi.test.world:skipTime(2)
        end

        assert(not geo:hasPet(), 'Full Circle did not take the first luopan away')

        wear(geo, 21070, xi.slot.MAIN)
        assert(geo:getEquipID(xi.slot.MAIN) == 21070, 'Idris is not worn')
        cast(geo, geo, sp.GEO_FURY, 8)
        luopan = geo:getPet()
        assert(luopan, 'no luopan with Idris')
        note('GEO luopan with Idris: DMG %d, UDMGPHYS %d, UDMGMAGIC %d, UDMGRANGE %d, UDMGBREATH %d', luopan:getMod(xi.mod.DMG),
            luopan:getMod(xi.mod.UDMGPHYS), luopan:getMod(xi.mod.UDMGMAGIC), luopan:getMod(xi.mod.UDMGRANGE), luopan:getMod(xi.mod.UDMGBREATH))
        assert(luopan:getMod(xi.mod.DMG) == -5000, 'DMG is ' .. luopan:getMod(xi.mod.DMG))
        assert(luopan:getMod(xi.mod.UDMGPHYS) == -1500 and luopan:getMod(xi.mod.UDMGMAGIC) == -1500 and luopan:getMod(xi.mod.UDMGRANGE) == -1500
            and luopan:getMod(xi.mod.UDMGBREATH) == -1500, 'the uncapped modifiers are not -1500')
    end)

    it('the -ra spells against a Black Mage\'s -ga', function()
        stub('xi.combat.magicHitRate.calculateResistRate', 1.0)
        local function nuke(p, spell)
            local mob = dummy(p)
            local before = mob:getHP()
            cast(p, mob, spell, 14)
            return before - mob:getHP()
        end

        local blm = spawn(xi.job.BLM)
        local ga2, ga3 = nuke(blm, sp.THUNDAGA_II), nuke(blm, sp.THUNDAGA_III)
        local ra, ra2 = nuke(geo, sp.THUNDARA), nuke(geo, sp.WATERA_II)
        note('area nukes on a Wild Rabbit  BLM Thundaga II %d (200 MP, 4 s cast)  Thundaga III %d  |  GEO Thundara %d (123 MP, 1.5 s cast)  Watera II %d',
            ga2, ga3, ra, ra2)
        assert(ra > 0 and ga2 > 0, 'a nuke did no damage')
    end)
end)

describe('Optional jobs balance: Rune Fencer', function()
    local it = needs(it, 'RUN')
    local run

    before_each(function()
        run = spawn(xi.job.RUN)
        wear(run, xi.item.SOWILO_CLAYMORE, xi.slot.MAIN)
    end)

    local function runes(ability, count)
        for _ = 1, count do
            use(run, run, ability)
        end

        assert(run:getActiveRuneCount() == count, 'runes: ' .. run:getActiveRuneCount() .. ': is main.ENABLE_GEO_RUN on?')
    end

    local SDT = { xi.mod.FIRE_SDT, xi.mod.ICE_SDT, xi.mod.WIND_SDT, xi.mod.EARTH_SDT, xi.mod.THUNDER_SDT, xi.mod.WATER_SDT, xi.mod.LIGHT_SDT, xi.mod.DARK_SDT }
    local function sdtSum(entity)
        local sum = 0
        for _, mod in ipairs(SDT) do
            sum = sum + entity:getMod(mod)
        end

        return sum
    end

    it('Valiance with three runes: 45 % for the Rune Fencer, 30 % for the others', function()
        local friend = spawn(xi.job.WAR)
        run.actions:inviteToParty(friend)
        friend.actions:acceptPartyInvite()
        xi.test.world:tick()
        friend:setPos(run:getXPos(), run:getYPos(), run:getZPos(), 0)
        xi.test.world:tick()

        runes(ja.IGNIS, 3)
        local selfBefore, friendBefore = sdtSum(run), sdtSum(friend)
        use(run, run, ja.VALIANCE)
        local own, theirs = selfBefore - sdtSum(run), friendBefore - sdtSum(friend)
        note('RUN Valiance, three Ignis  the Rune Fencer -%d %%  a party member -%d %%', own / 100, theirs / 100)
        assert(own == 4500, 'the Rune Fencer got ' .. own)
        assert(theirs == 3000, 'the party member got ' .. theirs)
    end)

    it('Lunge and Swipe keep the core values', function()
        stub('xi.combat.magicHitRate.calculateResistRate', 1.0)
        stub('xi.spells.damage.calculateDayAndWeather', 1.0) -- (the day's element now and then takes a tenth off a hit)
        local mob = dummy(run)
        -- Lunge and Swipe need the weapon drawn
        for _ = 1, 6 do
            if run:isEngaged() then
                break
            end

            run.entities:moveTo(mob)
            run.actions:engage(mob)
            xi.test.world:skipTime(1)
        end

        note('(debug) engaged %s, animation %d, %.1f yalms from the rabbit, rabbit alive %s', tostring(run:isEngaged()), run:getAnimation(), run:checkDistance(mob), tostring(mob:isAlive()))
        assert(run:isEngaged(), 'the Rune Fencer did not draw its weapon')

        -- the ability goes out between two swings: asked again until its runes are gone
        local function strike(ability, count)
            runes(ja.IGNIS, count)
            mob:setHP(mob:getMaxHP())
            local before, dealt = mob:getHP(), 0
            run:addListener('ABILITY_USE', 'TEST_STRIKE', function(_, _, used)
                if used:getID() == ability then
                    dealt = before - mob:getHP()
                end
            end)
            for _ = 1, 25 do -- (8 tries were too few now and then: the swing timing decides)
                -- (2026-12-26: the rabbit comes back at one of several places and the Rune Fencer was now and then 7-16 yalms
                -- away, out of reach of the ability: it stands at the rabbit for every try)
                if run:checkDistance(mob) > 2 then
                    run:setPos(mob:getXPos() + 1, mob:getYPos(), mob:getZPos(), 0)
                    xi.test.world:tick()
                end

                before = mob:getHP()
                use(run, mob, ability)
                xi.test.world:skipTime(1)
                if run:getActiveRuneCount() == 0 then
                    break
                end
            end

            run:removeListener('TEST_STRIKE')
            assert(run:getActiveRuneCount() == 0, string.format('the ability was never used (ability %d, runes left %d, engaged %s, %.1f yalms, facing %s, rabbit HP %d, alive %s, animation %d, target %s)',
                ability, run:getActiveRuneCount(), tostring(run:isEngaged()), run:checkDistance(mob), tostring(run:isFacing(mob)), mob:getHP(), tostring(mob:isAlive()), run:getAnimation(),
                tostring(run:getTarget() and run:getTarget():getName())))
            return dealt
        end

        run:setDelay(60000) -- (its own swings out of the way: only the ability is measured)
        local lunge = strike(ja.LUNGE, 3)
        local swipe = strike(ja.SWIPE, 1)

        note('RUN on a Wild Rabbit  Lunge (three Ignis) %d  Swipe %d  great sword skill %d  (recast 180 s and 90 s)', lunge, swipe,
            run:getSkillLevel(xi.skill.GREAT_SWORD))
        -- great sword A+ (276): 3 x floor(276 x 1.25) = 1035 and floor(276 x 0.75) = 207
        assert(lunge == 1035 and swipe == 207, string.format('Lunge %d, Swipe %d', lunge, swipe))
    end)
end)

describe('Optional jobs balance: Dancer', function()
    local it = needs(it, 'DNC')
    it('Curing Waltz III and IV on a hurt party member', function()
        local dnc = spawn(xi.job.DNC)
        local function waltz(ability)
            dnc:setTP(3000)
            dnc:setHP(1)
            use(dnc, dnc, ability)
            return dnc:getHP() - 1
        end

        local three, four = waltz(ja.CURING_WALTZ_III), waltz(ja.CURING_WALTZ_IV)
        note('DNC Curing Waltz III %d HP for 500 TP  |  IV %d HP for 650 TP  (CHR %d, VIT %d)', three, four, dnc:getStat(xi.mod.CHR), dnc:getStat(xi.mod.VIT))
        assert(three > 0 and four > three, 'the waltzes healed ' .. three .. ' and ' .. four)
    end)
end)
