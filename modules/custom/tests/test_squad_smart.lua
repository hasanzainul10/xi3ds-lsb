-- "Cure to fit", "Remove ailment" (squad_smart.lua) and a mate's preferred weapon skills (squad_ws_pref.lua), 2026-12-09.
-- No game, no database: the two modules are loaded with small stand-ins, and the Cure constants are compared with the
-- spell scripts they were copied from.
--   luajit modules/custom/tests/test_squad_smart.lua <server root>
local ROOT = arg and arg[1] or '.'
local passed, failed = 0, 0
local function check(c, label)
    if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end
end
local function section(name) io.write('\n== ', name, '\n') end
local function readAll(path)
    local f = io.open(path, 'rb')
    if not f then return nil end
    local s = f:read('*a')
    f:close()
    return (s:gsub('\r\n', '\n'))
end

-- ---------------------------------------------------------------- stand-ins
xi = {
    mod = { MND = 1, VIT = 2, CURE_POTENCY = 3, CURE_POTENCY_II = 4, CURE_POTENCY_RCVD = 5 },
    skill = { HEALING_MAGIC = 33 },
    effect = { DIVINE_SEAL = 78, PETRIFICATION = 7, SLEEP_I = 2, SLEEP_II = 19, LULLABY = 193, SILENCE = 6, PARALYSIS = 4, DOOM = 15,
               ADDENDUM_WHITE = 401, ENLIGHTENMENT = 416, CURSE_I = 9, CURSE_II = 20, BANE = 30, BLINDNESS = 5, POISON = 3, DISEASE = 8, PLAGUE = 31,
               -- (2026-12-10) the effects of the Erase action
               SLOW = 13, BIND = 11, WEIGHT = 12, ELEGY = 194, ADDLE = 21, NOCTURNE = 223, MAX_HP_DOWN = 144, MAX_MP_DOWN = 145,
               MAX_TP_DOWN = 189, BIO = 135, DIA = 134, REQUIEM = 192, BURN = 128, FROST = 129, CHOKE = 130, RASP = 131, SHOCK = 132,
               DROWN = 133, HELIX = 186, ATTACK_DOWN = 147, DEFENSE_DOWN = 149, ACCURACY_DOWN = 146, EVASION_DOWN = 148,
               MAGIC_ATK_DOWN = 175, MAGIC_DEF_DOWN = 167, MAGIC_ACC_DOWN = 174, MAGIC_EVASION_DOWN = 404, STR_DOWN = 136,
               DEX_DOWN = 137, VIT_DOWN = 138, AGI_DOWN = 139, INT_DOWN = 140, MND_DOWN = 141, CHR_DOWN = 142 },
    effectFlag = { ERASABLE = 2 },
    magic = { spell = { CURE = 1, CURE_II = 2, CURE_III = 3, CURE_IV = 4, CURE_V = 5, CURE_VI = 6, POISONA = 14, PARALYNA = 15,
                        BLINDNA = 16, SILENA = 17, STONA = 18, VIRUNA = 19, CURSNA = 20, ERASE = 143 } },
    settings = { main = { CURE_POWER = 1, USE_OLD_CURE_FORMULA = false } },
    weaponskill = { RAGING_AXE = 34, SMASH_AXE = 33, GALE_AXE = 35, TACHI_ENPI = 144, TACHI_GEKKO = 149, TACHI_YUKIKAZE = 148 },
    objType = { PC = 1 },
    job = { SCH = 20 },
}

local function entity(t)
    t = t or {}
    local e = { id = t.id or 1, stats = t.stats or {}, mods = t.mods or {}, effects = t.effects or {}, flags = t.flags or {},
                hp = t.hp or 1000, maxhp = t.maxhp or 1000, skill = t.skill or 0, vars = {}, locals = {} }
    function e:getID() return self.id end
    function e:getStat(m) return self.stats[m] or 0 end
    function e:getMod(m) return self.mods[m] or 0 end
    function e:getSkillLevel() return self.skill end
    function e:hasStatusEffect(id) return self.effects[id] == true end
    function e:hasStatusEffectByFlag(flag) return self.flags[flag] == true end
    function e:getHP() return self.hp end
    function e:getMaxHP() return self.maxhp end
    function e:getCharVar(name) return self.vars[name] or 0 end
    function e:setCharVar(name, value) self.vars[name] = value end
    function e:getLocalVar(name) return self.locals[name] or 0 end
    function e:setLocalVar(name, value) self.locals[name] = value end
    return e
end

local S = dofile(ROOT .. '/modules/custom/lua/squad_smart.lua')
local P = dofile(ROOT .. '/modules/custom/lua/squad_ws_pref.lua')

-- ---------------------------------------------------------------- the Cure constants are the spell scripts'
section('Cure to fit: the tier table is the one in scripts/actions/spells/white/cure*.lua')
do
    local files = { 'cure', 'cure_ii', 'cure_iii', 'cure_iv', 'cure_v', 'cure_vi' }
    for index, name in ipairs(files) do
        local text = readAll(ROOT .. '/scripts/actions/spells/white/' .. name .. '.lua')
        local tier = S.CURE_TIERS[index]
        check(text ~= nil, name .. '.lua is there')
        text = text or ''
        check(tonumber(text:match('local minCure = (%d+)')) == tier.min, name .. ': minCure ' .. tostring(tier.min))
        -- the block of the newer formula: from "power = getCurePower(caster)" to its closing "end"
        -- (Cure VI has only the newer formula, so its block is not inside an if / else: read up to the heal itself)
        local block = text:match('power = getCurePower%(caster%)\n(.-)\n%s*if isValidHealTarget') or ''
        local steps, top = {}, nil
        for cond, body in (block .. '\n        else'):gmatch('(power < %d+ then)(.-)\n%s+else') do -- (any indentation: Cure VI's block is not nested)
            local under = tonumber(cond:match('(%d+)'))
            local function num(key)
                local expr = body:match(key .. '%s*=%s*([%d%./ ]+)')
                return expr and assert(loadstring('return ' .. expr))() or nil
            end
            steps[#steps + 1] = { under, num('divisor'), num('constant'), num('basepower') }
        end
        top = tonumber(block:match('else\n%s*divisor = 999999\n%s*constant = (%d+)'))
        check(#steps == #tier.steps, string.format('%s: %d steps (the table has %d)', name, #steps, #tier.steps))
        local same = #steps == #tier.steps
        for i, st in ipairs(steps) do
            local mine = tier.steps[i] or {}
            same = same and st[1] == mine[1] and math.abs((st[2] or -1) - (mine[2] or -2)) < 1e-9 and st[3] == mine[3] and st[4] == mine[4]
        end
        check(same, name .. ': every step (under, divisor, constant, base power) is the script\'s')
        check(top == tier.top, name .. ': the top value ' .. tostring(tier.top) .. ' (script: ' .. tostring(top) .. ')')
    end

    local magic = readAll(ROOT .. '/scripts/globals/magic.lua') or ''
    check(magic:find('local power = math.floor(mnd / 2) + math.floor(vit / 4) + skill', 1, true) ~= nil,
        'magic.lua getCurePower is still MND / 2 + VIT / 4 + Healing skill (S.curePower copies it)')
    check(magic:find('math.min(caster:getMod(xi.mod.CURE_POTENCY), 50) / 100', 1, true) ~= nil
        and magic:find('math.min(caster:getMod(xi.mod.CURE_POTENCY_II), 30) / 100', 1, true) ~= nil,
        'magic.lua getCureFinal still caps cure potency at 50 % and II at 30 % (S.cureFactor copies it)')
end

-- ---------------------------------------------------------------- Cure to fit: the estimate and the choice
section('Cure to fit: estimates and candidates')
do
    -- a level 75 White Mage: MND 90, VIT 60, Healing 256 -> power 45 + 15 + 256 = 316
    local whm = entity({ id = 10, stats = { [1] = 90, [2] = 60 }, skill = 256 })
    check(S.curePower(whm) == 316, 'cure power 316')
    local target = entity({ id = 20, hp = 400, maxhp = 1400 })
    local est = S.cureEstimates(whm, target)
    check(#est == 6 and est[1].id == 1 and est[6].id == 6, 'six tiers, lowest first')
    -- Cure III at power 316: (316 - 300) / 5 + 260 = 263.2 ; Cure IV: (316 - 300) / (10 / 7) + 450 = 461.2 ; Cure V: 646.4
    check(est[3].heals == 263 and est[4].heals == 461 and est[5].heals == 646, 'Cure III 263, IV 461, V 646 at power 316: '
        .. est[3].heals .. ' ' .. est[4].heals .. ' ' .. est[5].heals)
    -- Cure: (316 - 200) / 20 + 40 = 45.8 ; Cure II: (316 - 200) / 10 + 110 = 121.6
    check(est[1].heals == 45 and est[2].heals == 121, 'Cure 45, Cure II 121 at power 316: ' .. est[1].heals .. ' / ' .. est[2].heals)

    local function ids(list) return table.concat(list, ' ') end
    target.hp = 400 -- missing 1000
    check(ids(S.cureFit(whm, target)) == '6 5 4 3 2 1' or ids(S.cureFit(whm, target)) == '5 4 3 2 1',
        'missing 1000: the big tiers that fit, highest first - ' .. ids(S.cureFit(whm, target)))
    target.hp = 1400 - 500 -- missing 500: Cure IV (461) fits, Cure V (646) does not (646 > 550)
    check(ids(S.cureFit(whm, target)) == '4 3 2 1', 'missing 500: Cure IV first - ' .. ids(S.cureFit(whm, target)))
    target.hp = 1400 - 600 -- missing 600: Cure V 646 <= 660 fits (the 10 % slack)
    check(S.cureFit(whm, target)[1] == 5, 'missing 600: Cure V (646) fits within the 10 % slack')
    target.hp = 1400 - 280 -- Cure III 263
    check(S.cureFit(whm, target)[1] == 3, 'missing 280: Cure III first')
    target.hp = 1400 - 30
    check(#S.cureFit(whm, target) == 0, 'missing 30: even Cure would overheal - nothing')
    target.hp = 1400
    check(#S.cureFit(whm, target) == 0, 'full HP: nothing')

    -- cure potency and Divine Seal raise the estimate
    local geared = entity({ id = 11, stats = { [1] = 90, [2] = 60 }, skill = 256, mods = { [3] = 20 } })
    check(S.cureEstimates(geared, target)[4].heals == math.floor(461.2 * 1.2), 'cure potency +20 %: Cure IV ' .. S.cureEstimates(geared, target)[4].heals)
    geared.mods[3] = 80
    check(S.cureEstimates(geared, target)[4].heals == math.floor(461.2 * 1.5), 'cure potency is capped at 50 %')
    geared.mods[3] = 0
    geared.effects[78] = true
    check(S.cureEstimates(geared, target)[4].heals == math.floor(461.2 * 2), 'Divine Seal doubles it')
    geared.effects[78] = nil
    xi.settings.main.CURE_POWER = 1.5
    check(S.cureEstimates(geared, target)[4].heals == math.floor(461.2 * 1.5), 'the server\'s CURE_POWER setting counts')
    xi.settings.main.CURE_POWER = 1

    -- a low level healer: power 30 -> Cure (30 - 20) / 1.3333 + 15 = 22.5
    local low = entity({ id = 12, stats = { [1] = 20, [2] = 16 }, skill = 16 })
    check(S.curePower(low) == 30 and S.cureEstimates(low, target)[1].heals == 22, 'a level 10 healer: Cure heals 22')

    xi.settings.main.USE_OLD_CURE_FORMULA = true
    local classic = S.cureEstimates(whm, target)
    check(classic[1].heals == 33 and classic[2].heals == 94 and classic[3].heals == 195 and
        classic[4].heals == 391 and classic[5].heals == 651, 'classic Cure I through V at power 483')
    check(classic[6].heals == est[6].heals, 'Cure VI keeps the newer formula')
    target.hp = 1400 - 30
    check(ids(S.cureFit(whm, target)) == '1', 'classic Cure fits exactly at the 10 percent allowance')
    target.hp = 1400 - 29
    check(#S.cureFit(whm, target) == 0, 'classic Cure would overheal')
    local healer = entity({ stats = { [1] = 34, [2] = 39 }, skill = 97 })
    target.hp = 1400 - 82
    check(S.cureEstimates(healer, target)[2].heals == 90, 'classic Cure II at 97 skill')
    check(ids(S.cureFit(healer, target)) == '2 1', 'classic Cure II first when 82 HP are missing')
    healer.mods[3] = 20
    healer.effects[78] = true
    check(S.cureEstimates(healer, target)[2].heals == 216, 'classic potency and Divine Seal')
    -- (2026-12-22) the received bonus comes after Divine Seal, in the spell's own order: 90, sealed 180, +15% = 207
    -- (one folded factor gave 180 * 2.3 = 206.999... and an estimate of 206)
    healer.mods[3] = 0
    target.mods[5] = 15
    check(S.cureEstimates(healer, target)[2].heals == 207, 'classic Cure II with Divine Seal and +15% received heals 207')
    target.hp = 1400 - 188
    check(ids(S.cureFit(healer, target)) == '1', 'with 188 missing, 207 is over the 10 percent allowance (206.8): only Cure')
    target.hp = 1400 - 189
    check(ids(S.cureFit(healer, target)) == '2 1', 'with 189 missing, 207 fits within 207.9')
    target.mods[5] = nil
    healer.effects[78] = nil
    xi.settings.main.USE_OLD_CURE_FORMULA = false
end

-- ---------------------------------------------------------------- Erase (2026-12-10)
section('Erase: only for a ticked effect that Erase can remove now')
do
    local caster = entity({ id = 31 })
    local function ids(list) return table.concat(list, ' ') end
    -- an effect object as the server gives it (hasEffectFlag, getDuration)
    local function withEffects(id, list)
        local e = entity({ id = id })
        e.objs = {}
        for effect, spec in pairs(list) do
            e.effects[effect] = true
            e.objs[effect] = { hasEffectFlag = function(_, flag) return spec.erasable == true and flag == 2 end,
                               getDuration = function() return spec.duration or 60 end }
            if spec.erasable and (spec.duration or 60) > 0 then e.flags[2] = true end
        end
        function e:getStatusEffect(effect) return self.objs[effect] end
        return e
    end

    check(S.KIND.ERASE == 3 and S.ERASE_ALL == 32767 and S.ERASE_DANGEROUS == 63, 'kind 3, All 32767, Dangerous 63')
    local sum, seen = 0, {}
    for _, g in ipairs(S.ERASABLES) do
        sum = sum + g.bit
        for _, name in ipairs(g.effects or {}) do
            check(xi.effect[name] ~= nil, 'the effect exists: ' .. name)
            check(not seen[name], 'listed once: ' .. name)
            seen[name] = true
        end
    end
    check(sum == S.ERASE_ALL, 'the bits add up to All')

    local slowed = withEffects(50, { [xi.effect.SLOW] = { erasable = true } })
    check(ids(S.erase(caster, slowed, 1)) == '143', 'Slow ticked, Slow on the target: Erase')
    check(ids(S.erase(caster, slowed, 2)) == '', 'only Bind ticked: nothing')
    check(ids(S.erase(caster, slowed, S.ERASE_DANGEROUS)) == '143', 'Dangerous covers Slow')
    check(ids(S.erase(caster, slowed, 16384)) == '143', '"Anything else": any erasable effect')
    local dia = withEffects(51, { [xi.effect.DIA] = { erasable = true } })
    check(ids(S.erase(caster, dia, S.ERASE_DANGEROUS)) == '' and ids(S.erase(caster, dia, 128)) == '143', 'Dia is not dangerous; ticked: Erase')
    local stuck = withEffects(52, { [xi.effect.BIND] = { erasable = false } })
    check(ids(S.erase(caster, stuck, 2)) == '', 'a Bind that Erase cannot remove: no cast')
    local forever = withEffects(53, { [xi.effect.SLOW] = { erasable = true, duration = 0 } })
    check(ids(S.erase(caster, forever, 1)) == '', 'a permanent Slow: no cast (Erase would do nothing)')
    local mixed = withEffects(54, { [xi.effect.BIND] = { erasable = false }, [xi.effect.DIA] = { erasable = true } })
    check(ids(S.erase(caster, mixed, 2)) == '', 'a stuck Bind (ticked) beside an erasable Dia (not ticked): no cast')
    check(ids(S.erase(caster, entity({ id = 55 }), S.ERASE_ALL)) == '', 'a clean target: nothing')
    check(#S.erase(caster, slowed, 0) == 0 and #S.erase(caster, slowed, 32768) == 0 and #S.erase(caster, slowed, 1.5) == 0, 'a mask outside 1-32767 gives nothing')
    check(S.spell(caster, slowed, S.arg(S.KIND.ERASE, 1), 1) == 143 and S.spell(caster, slowed, S.arg(S.KIND.ERASE, 1), 2) == 0,
        'the map server\'s question: Erase, then no more')
end

-- ---------------------------------------------------------------- Remove ailment
section('Remove ailment: the mask, the fixed order, only what the target has')
do
    local caster = entity({ id = 30 })
    local function ids(list) return table.concat(list, ' ') end
    local t = entity({ id = 40 })
    check(ids(S.cleanse(caster, t, 511)) == '', 'a clean target: nothing')
    t.effects[xi.effect.POISON] = true
    t.effects[xi.effect.SILENCE] = true
    t.effects[xi.effect.PETRIFICATION] = true
    check(ids(S.cleanse(caster, t, 511)) == '18 17 14', 'Petrification, then Silence, then Poison: Stona Silena Poisona - ' .. ids(S.cleanse(caster, t, 511)))
    check(ids(S.cleanse(caster, t, S.MASK_DANGEROUS)) == '18 17', 'Dangerous only: no Poisona')
    check(ids(S.cleanse(caster, t, 64)) == '14', 'only Poison ticked: Poisona')
    check(ids(S.cleanse(caster, t, 4)) == '17', 'only Silence ticked (a rule for Mages): Silena')
    check(ids(S.cleanse(caster, t, 32)) == '', 'only Blindness ticked: nothing to do')
    local sleeper = entity({ id = 41, effects = { [xi.effect.LULLABY] = true } })
    check(ids(S.cleanse(caster, sleeper, 2)) == '1', 'Sleep (Lullaby): Cure')
    local doomed = entity({ id = 42, effects = { [xi.effect.DOOM] = true, [xi.effect.PLAGUE] = true } })
    check(ids(S.cleanse(caster, doomed, 511)) == '20 19', 'Doom then Plague: Cursna Viruna')
    -- (2026-12-26, Discord blitz) Doom goes before what stands above Curse in the list, and one Cursna does for both
    doomed.effects[xi.effect.PARALYSIS] = true
    doomed.effects[xi.effect.PETRIFICATION] = true
    doomed.effects[xi.effect.CURSE_I] = true
    check(ids(S.cleanse(caster, doomed, 511)) == '20 18 ' .. xi.magic.spell.PARALYNA .. ' 19', 'Doom before Petrification and Paralysis, Cursna once: ' .. ids(S.cleanse(caster, doomed, 511)))
    check(ids(S.cleanse(caster, doomed, 511 - 16)) == '18 ' .. xi.magic.spell.PARALYNA .. ' 19', 'Doom / Curse not ticked: no Cursna')
    doomed.effects[xi.effect.DOOM] = nil
    check(ids(S.cleanse(caster, doomed, 511)) == '18 ' .. xi.magic.spell.PARALYNA .. ' 20 19', 'Curse alone keeps its place')
    local slowed = entity({ id = 43, flags = { [2] = true } })
    check(ids(S.cleanse(caster, slowed, 511)) == '143' and ids(S.cleanse(caster, slowed, 255)) == '', 'another erasable effect: Erase, only when "the rest" is ticked')
    check(#S.cleanse(caster, t, 0) == 0 and #S.cleanse(caster, t, 512) == 0 and #S.cleanse(caster, t, 1.5) == 0, 'a mask outside 1-511 gives nothing')
    check(S.MASK_ALL == 511 and S.MASK_DANGEROUS == 31, 'All = 511, Dangerous = 31')
    local sum = 0
    for i, a in ipairs(S.AILMENTS) do
        sum = sum + a.bit
        check(a.bit == 2 ^ (i - 1) and xi.magic.spell[a.spell] ~= nil, 'ailment ' .. a.name .. ': bit ' .. a.bit .. ', spell ' .. a.spell)
    end
    check(sum == 511, 'the bits add up to 511')
end

-- ---------------------------------------------------------------- the map server's question
section('S.spell: the n-th candidate, and the argument')
do
    local caster = entity({ id = 50, stats = { [1] = 90, [2] = 60 }, skill = 256 })
    local t = entity({ id = 60, hp = 900, maxhp = 1400 })
    local arg = S.arg(S.KIND.CUREFIT, 0)
    check(arg == 65536, 'Cure to fit = 65536')
    check(S.arg(S.KIND.CLEANSE, 31) == 131103, 'Remove ailment, dangerous = 131072 + 31')
    local k, v = S.split(131103)
    check(k == 2 and v == 31, 'split gives the kind and the mask back')
    check(S.spell(caster, t, arg, 1) == 4 and S.spell(caster, t, arg, 2) == 3 and S.spell(caster, t, arg, 5) == 0,
        'missing 500: candidate 1 Cure IV, 2 Cure III, 5 none')
    t.hp = 1400 - 280
    check(S.spell(caster, t, arg, 2) == 3, 'asking for n = 2 without n = 1 reads the kept list (the map server always starts at 1)')
    check(S.spell(caster, t, arg, 1) == 3, 'n = 1 works the list out again: Cure III now')
    check(S.spell(nil, t, arg, 1) == 0 and S.spell(caster, nil, arg, 1) == 0, 'no caster or no target: 0')
    check(S.spell(caster, t, 99 * 65536, 1) == 0, 'an unknown kind: 0')
    local broken = { getID = function() error('gone') end }
    check(S.spell(broken, t, arg, 1) == 0, 'an error inside is caught: 0 (the rule does not act)')
end

-- ---------------------------------------------------------------- what the caster has (2026-12-14, Discord Syfin)
section('Only spells the caster has')
do
    -- job -> level, as data/spells.yaml (WHM 3, RDM 5, PLD 7, SCH 20)
    local levels = { [1] = { [3] = 1, [5] = 3, [7] = 5, [20] = 5 }, [2] = { [3] = 11, [5] = 14, [7] = 17, [20] = 17 },
        [3] = { [3] = 21, [5] = 26, [7] = 30, [20] = 30 }, [4] = { [3] = 41, [5] = 48, [7] = 55, [20] = 55 }, [5] = { [3] = 61 },
        [6] = { [3] = 80 }, [14] = { [3] = 6, [20] = 10 }, [15] = { [3] = 9, [20] = 12 }, [143] = { [3] = 32, [20] = 39 } }
    GetSpell = function(id) return { getLevel = function(_, job) return (levels[id] or {})[job] or 0 end } end
    local function healer(main, mlvl, sub, slvl, unlearned)
        local e = entity({ id = 70, stats = { [1] = 80, [2] = 60 }, skill = 200 })
        function e:getObjType() return unlearned and 1 or 2 end
        function e:hasSpell(id) assert(unlearned, 'a Trust has no list') return not unlearned[id] end
        function e:getMainJob() return main end
        function e:getMainLvl() return mlvl end
        function e:getSubJob() return sub end
        function e:getSubLvl() return slvl end
        return e
    end
    local t = entity({ id = 71, hp = 32, maxhp = 1205 })
    local function list(caster, arg)
        local out = {}
        for n = 1, 12 do out[#out + 1] = S.spell(caster, t, arg, n) ~= 0 and S.spell(caster, t, arg, n) or nil end
        return table.concat(out, ' ')
    end
    local fit, all = S.arg(S.KIND.CUREFIT, 0), S.arg(S.KIND.CLEANSE, S.MASK_ALL)
    check(list(healer(5, 75, 4, 37, {}), fit) == '4 3 2 1', '32 of 1205 HP, a Red Mage: Cure IV, not VI')
    check(list(healer(3, 75, 4, 37, {}), fit) == '5 4 3 2 1', 'a White Mage 75: Cure V')
    check(list(healer(3, 60, 4, 30, {}), fit) == '4 3 2 1', 'a White Mage 60: Cure IV')
    check(list(healer(3, 75, 4, 37, { [5] = true }), fit) == '4 3 2 1', 'Cure V not learned: Cure IV')
    check(list(healer(5, 75, 4, 37), fit) == '4 3 2 1', 'a Trust: by its level, no list is asked')
    check(list(healer(1, 75, 3, 37, {}), fit) == '3 2 1', 'support job White Mage 37: Cure III')
    check(list(healer(1, 75, 4, 37, {}), fit) == '', 'no healer: nothing')
    t.effects = { [4] = true, [3] = true }
    check(list(healer(3, 8, 4, 4, {}), all) == '14', 'Remove ailment without Paralyna: the next one it can, Poisona')
    local sch = healer(20, 75, 5, 37, {})
    check(list(sch, all) == '' and list(sch, fit) == '4 3 2 1', 'a Scholar without Addendum: White: cures only')
    sch.effects[401] = true
    check(list(sch, all) == '15 14', 'with it: Paralyna, Poisona')
    GetSpell = nil
end

-- ---------------------------------------------------------------- preferred weapon skills
section('Preferred weapon skills: stored per mate and job, checked, put on the mate')
do
    local player = entity({ id = 100 })
    check(P.varName(7, 12, 1) == 'SQUAD_WSP_7_12_1', 'the stored name')
    check(#P.get(player, 7, 12) == 0, 'nothing stored: an empty list')
    check(P.set(player, 7, 12, { 149, 148, 144 }) == true, 'three known weapon skills are stored')
    check(table.concat(P.get(player, 7, 12), ' ') == '149 148 144', 'and read back in order')
    check(#P.get(player, 7, 6) == 0 and #P.get(player, 8, 12) == 0, 'another job or another mate has its own list')
    check(P.set(player, 7, 12, { 148 }) == true and table.concat(P.get(player, 7, 12), ' ') == '148', 'a shorter list replaces it (the rest is cleared)')
    local ok, why = P.set(player, 7, 12, { 148, 148 })
    check(ok == false and why:find('twice', 1, true) ~= nil, 'the same weapon skill twice is refused')
    ok, why = P.set(player, 7, 12, { 9999 })
    check(ok == false and why:find('not a weapon skill', 1, true) ~= nil, 'an id that is no weapon skill is refused')
    ok = P.set(player, 7, 12, { 33, 34, 35, 144, 148, 149, 33 })
    check(ok == false, 'more than ' .. P.MAX .. ' is refused')
    check(table.concat(P.get(player, 7, 12), ' ') == '148', 'a refused list changes nothing')
    check(P.set(player, 7, 12, {}) == true and #P.get(player, 7, 12) == 0, 'an empty list clears it')
    check(P.name(149) == 'TACHI_GEKKO' and P.name(4242) == 'WS_4242', 'names for the editor')

    -- apply: with and without the map server's function
    local trust = entity({ id = 200 })
    SquadPreferWeaponSkills = nil
    P.set(player, 7, 12, { 149, 148 })
    local used, listed = P.apply(player, trust, 7, 12)
    check(used == 0 and listed == 2 and not P.engineReady(), 'an older map server: stored, not applied')
    local got = nil
    SquadPreferWeaponSkills = function(mate, ids) got = ids return 1 end
    used, listed = P.apply(player, trust, 7, 12)
    check(P.engineReady() and used == 1 and listed == 2 and got[1] == 149 and got[2] == 148, 'the list goes to the map server in its order; it says 1 is usable')
    check(trust.locals.SQUAD_WSP_USED == 1 and trust.locals.SQUAD_WSP_LISTED == 2, 'the mate remembers used / listed for the editor')
    P.set(player, 7, 12, {})
    got = nil
    used, listed = P.apply(player, trust, 7, 12)
    check(type(got) == 'table' and #got == 0 and used == 1 and listed == 0, 'an empty list is still sent (the mate\'s full list is built again)')
    SquadPreferWeaponSkills = function() error('boom') end
    used = P.apply(player, trust, 7, 12)
    check(used == 0, 'an error in the map server call is caught')
    SquadPreferWeaponSkills = nil
end

-- ---------------------------------------------------------------- the wiring (source checks)
section('Wiring: engine, squad.lua, Rule Set checks, the editor protocol')
do
    local gc = readAll(ROOT .. '/src/map/ai/helpers/gambits_container.cpp') or ''
    local gh = readAll(ROOT .. '/src/map/ai/helpers/gambits_container.h') or ''
    check(gh:find('SQUAD_PICK          = 21,', 1, true) ~= nil, 'G_SELECT::SQUAD_PICK = 21')
    check(gc:find('return SquadPickSpell(resolvedTarget, action.select_arg);', 1, true) ~= nil
        and gc:find('luautils::callGlobal<uint32>("xi.squad.smartSpell", POwner, target, arg, n)', 1, true) ~= nil
        and gc:find('Spells()->GetAvailable(static_cast<xi::Spell>(id))', 1, true) ~= nil,
        'the engine asks xi.squad.smartSpell for candidates and takes the first it can cast')
    local gl = readAll(ROOT .. '/scripts/globals/gambits.lua') or ''
    check(gl:find('SQUAD_PICK          = 21,', 1, true) ~= nil, 'gambits.lua: ai.s.SQUAD_PICK = 21')
    local cpp = readAll(ROOT .. '/modules/custom/cpp/squad.cpp') or ''
    check(cpp:find('"SquadSmartPickEngine"', 1, true) ~= nil and cpp:find('::lua.set_function("SquadPreferWeaponSkills", squadPreferWeaponSkills);', 1, true) ~= nil,
        'xi_map registers SquadSmartPickEngine and SquadPreferWeaponSkills')
    check(cpp:find('for (auto it = wanted.rbegin(); it != wanted.rend(); ++it)', 1, true) ~= nil and cpp:find('skills = listed;', 1, true) ~= nil,
        'the preferred list is put in with the most preferred last (the engine\'s ties and opening pick fall there)')
    local sq = readAll(ROOT .. '/modules/custom/lua/squad.lua') or ''
    check(sq:find("xi.squad.smartSpell = smartPick.spell", 1, true) ~= nil, 'squad.lua exposes xi.squad.smartSpell')
    check(sq:find("return { ai.r.MA, ai.s.SQUAD_PICK, smart.arg(kind == 'curefit' and smart.KIND.CUREFIT or smart.KIND.CLEANSE, mask) }", 1, true) ~= nil,
        'squad.lua maps curefit and cleanse to SQUAD_PICK')
    check(sq:find("local used, listed = pref.apply(player, trust, mate.id, trust:getMainJob())", 1, true) ~= nil
        and sq:find("mob:setLocalVar('SQUAD_WSP_PENDING', 1)", 1, true) ~= nil,
        'squad.lua marks the preferred list when a mate\'s rules are put in and puts it on after the call (2026-12-11)')
    local rs = readAll(ROOT .. '/modules/custom/lua/squad_rulesets.lua') or ''
    check(rs:find("curefit = false, cleanse = 'mask',", 1, true) ~= nil and rs:find('function R.smartReady()', 1, true) ~= nil,
        'squad_rulesets.lua knows the two actions')
    -- (2026-12-10) Erase with its own ticks
    check(rs:find("erase = 'emask' }", 1, true) ~= nil and rs:find("elseif not isWhole(action[2], 1, 32767) then", 1, true) ~= nil,
        'squad_rulesets.lua knows erase and checks its mask 1-32767')
    check(sq:find("return { ai.r.MA, ai.s.SQUAD_PICK, smart.arg(smart.KIND.ERASE, mask) }", 1, true) ~= nil, 'squad.lua maps erase to SQUAD_PICK')
    local gs2 = readAll(ROOT .. '/modules/custom/lua/gambits_squad.lua') or ''
    check(gs2:find("z = 'erase'", 1, true) ~= nil and gs2:find("erase = 'z'", 1, true) ~= nil and gs2:find("words[#words + 1] = 'smart2'", 1, true) ~= nil,
        'the editor protocol: kind z, cap smart2')
    -- (2026-12-10, Discord blitz: "Preferred List is not available for player gambits") the list for a character the engine runs
    local cc = readAll(ROOT .. '/src/map/ai/controllers/gambit_char_controller.cpp') or ''
    check(cpp:find('if (auto* PChar = mate != nullptr ? dynamic_cast<CCharEntity*>(mate->GetBaseEntity()) : nullptr; PChar != nullptr)', 1, true) ~= nil
        and cpp:find('PChar->SetLocalVar("SQUAD_WSP_REV", PChar->GetLocalVar("SQUAD_WSP_REV") + 1);', 1, true) ~= nil
        and cpp:find('::lua.set_function("SquadPreferWeaponSkillsChar"', 1, true) ~= nil,
        'SquadPreferWeaponSkills takes a character: the list on it, the counter up, the marker')
    -- (2026-12-26, optional jobs) the list's counter is no longer the last thing the controller compares: a Scholar's
    -- Addendum follows it (grimoire), so the line does not end there
    check(cc:find('m_PChar->GetLocalVar("SQUAD_WSP_REV"), grimoire);', 1, true) ~= nil and cc:find('for (auto it = kPlaces.rbegin(); it != kPlaces.rend(); ++it)', 1, true) ~= nil
        and cc:find('put(container.tp_skills, listed.empty() ? usable : listed);', 1, true) ~= nil
        and cc:find('put(container.usable_skills, usable);', 1, true) ~= nil,
        'the character controller builds its weapon skills again when the list changes, the most preferred last, all of them when none is usable')
    local gmem = readAll(ROOT .. '/modules/custom/lua/gambits_member.lua') or ''
    check(gmem:find('P.apply(leader, member, M.memberId(member, leader), member:getMainJob())', 1, true) ~= nil,
        'gambits_member.lua puts the list on the character when its rules go in')
    check(sq:find("if type(mob) ~= 'userdata' or prefOwner == nil or mob:getLocalVar('SQUAD_ID') == 0", 1, true) ~= nil, 'squad.lua leaves a character\'s proxy to gambits_member.lua')
    check(gs2:find("words[#words + 1] = 'wspref2'", 1, true) ~= nil, 'the editor protocol: cap wspref2')
    local ds = readAll(ROOT .. '/modules/custom/lua/squad_default_sets.lua') or ''
    check(ds:find("target = 'SELF', conds = { { 'MB_AVAILABLE', of = 'ENEMY' } }, action = { 'ja', 'ELEMENTAL_SEAL' }", 1, true) ~= nil,
        'Stock BLM: the Elemental Seal row reads the enemy\'s skillchain (it read the mate\'s own)')
    local gs = readAll(ROOT .. '/modules/custom/lua/gambits_squad.lua') or ''
    check(gs:find("h = 'curefit', a = 'cleanse'", 1, true) ~= nil and gs:find("words[#words + 1] = 'smart1'", 1, true) ~= nil
        and gs:find("words[#words + 1] = 'wspref1'", 1, true) ~= nil and gs:find('requests.wpg = function', 1, true) ~= nil
        and gs:find('requests.wps = function', 1, true) ~= nil, 'the editor protocol: kinds h / a, caps smart1 / wspref1, requests wpg / wps')
end

io.write(string.format('\ntest_squad_smart: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
