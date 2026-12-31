-----------------------------------
-- Squad "smart" spell picks (XI: Forever Offline, 2026-12-09; Discord blitz: Smart Heal, Smart Status Removal).
--
-- Rule Set actions whose spell is chosen when the rule fires, by what the target needs:
--   { 'curefit' }        "Cure to fit": the Cure tier that fits what the target is missing, from the caster's real cure
--                        power (so gear, buffs and Level Sync are followed by themselves)
--   { 'cleanse', mask }  "Remove ailment": the spell that removes one of the ticked ailments the target has, in a fixed
--                        order. Who gets it is the rule's target (Mage, Party, Tank ...); nothing is guessed by job.
--   { 'erase', mask }    "Erase": Erase when the target has one of the ticked erasable effects (2026-12-10)
--   { 'keepbuffs', mask } "Keep buffs up": the first ticked buff the target is missing (2026-12-26)
--   { 'regenfit' }       "Regen to fit": the Regen tier that fits what the target is missing (2026-12-26)
--   { 'curagafit', n }   "Curaga to fit": the Curaga tier that n hurt members around the target need in full (2026-12-26)
--   { 'weaken', value }  "Weaken enemy": the first ticked enfeeble that is not on the enemy (2026-12-26)
--
-- The map server (gambits_container.cpp SquadPickSpell, G_SELECT::SQUAD_PICK) asks S.spell(caster, target, arg, n) for the
-- n-th candidate (0 = no more) and casts the first one it has the MP for and that is not on recast. It does not look at
-- whether the member has the spell at all, so S.spell leaves out what it cannot cast (S.castable). The rule's own
-- conditions still decide whether it runs at all. arg = kind * 65536 + value (S.KIND).
-- This file defines no globals; squad.lua loads it with require and exposes S.spell as xi.squad.smartSpell.
-----------------------------------
local S = {}

-- (4-6 and 8 are read by gambits_container.cpp too: PickKindBuffs, PickKindWeaken, PickKindBuffsEarly, PickKindCuragaFit)
S.KIND = { CUREFIT = 1, CLEANSE = 2, ERASE = 3, BUFFS = 4, WEAKEN = 5, BUFFS_EARLY = 6, REGENFIT = 7, CURAGAFIT = 8 }

function S.arg(kind, value)
    return kind * 65536 + (value or 0)
end

function S.split(arg)
    arg = tonumber(arg) or 0
    return math.floor(arg / 65536), arg % 65536
end

-- ---------------------------------------------------------------- Cure to fit
-- The constants of scripts/actions/spells/white/cure.lua ... cure_vi.lua (the formula used when
-- main.USE_OLD_CURE_FORMULA is off): for a cure power below `under`, base = (power - base) / div + const,
-- never less than `min`. A copy: modules/custom/tests/test_squad_smart.lua reads those scripts and fails when they differ.
S.CURE_TIERS =
{
    { spell = 'CURE',     min = 10,  steps = { { 20, 4, 10, 0 }, { 40, 1.3333, 15, 20 }, { 125, 8.5, 30, 40 }, { 200, 15, 40, 125 }, { 600, 20, 40, 200 } }, top = 65 },
    { spell = 'CURE_II',  min = 60,  steps = { { 70, 1, 60, 40 }, { 125, 5.5, 90, 70 }, { 200, 7.5, 100, 125 }, { 400, 10, 110, 200 }, { 700, 20, 130, 400 } }, top = 145 },
    { spell = 'CURE_III', min = 130, steps = { { 125, 2.2, 130, 70 }, { 200, 75 / 65, 155, 125 }, { 300, 2.5, 220, 200 }, { 700, 5, 260, 300 } }, top = 340 },
    { spell = 'CURE_IV',  min = 270, steps = { { 200, 1, 270, 70 }, { 300, 2, 400, 200 }, { 400, 10 / 7, 450, 300 }, { 700, 2.5, 520, 400 } }, top = 640 },
    { spell = 'CURE_V',   min = 450, steps = { { 150, 0.70, 450, 80 }, { 190, 1.25, 550, 150 }, { 260, 70 / 38, 582, 190 }, { 300, 2, 620, 260 }, { 500, 2.5, 640, 300 }, { 700, 10 / 3, 720, 500 } }, top = 780 },
    { spell = 'CURE_VI',  min = 600, steps = { { 210, 1.5, 600, 90 }, { 300, 0.9, 680, 210 }, { 400, 10 / 7, 780, 300 }, { 500, 2.5, 850, 400 }, { 700, 5 / 3, 890, 500 } }, top = 1010 },
}

-- Classic Cure I through V use the first row whose threshold the power exceeds.
-- Each row holds the threshold, divisor and constant from the corresponding spell.
-- Cure VI always uses the newer table for healing players.
local classicCures =
{
    CURE     = { { 100, 57, 29.125 },      {  60, 2, 5 },     { 0, 1, -10 } },
    CURE_II  = { { 170, 35.6666, 87.62 },  { 110, 2, 47.5 },  { 0, 1, 20 } },
    CURE_III = { { 300, 15.6666, 180.43 }, { 180, 2, 115 },   { 0, 1, 70 } },
    CURE_IV  = { { 460, 6.5, 354.6666 },   { 220, 2, 275 },   { 0, 0.6666, 165 } },
    CURE_V   = { { 560, 2.8333, 591.2 },   { 320, 1, 410 },   { 0, 0.6666, 330 } },
}

local function classicBase(tier, power)
    for _, step in ipairs(tier.rows or classicCures[tier.spell]) do
        if power > step[1] then
            return math.max(power / 2 / step[2] + step[3], tier.min)
        end
    end

    return tier.min
end

-- How far past the missing HP a tier may go and still "fit" (10 %: a Cure that tops the target off is not waste)
S.FIT_SLACK = 1.10

-- the base healing of one tier for a cure power (before potency): the spell script's own table
function S.baseCure(tier, power)
    local base = tier.top
    for _, step in ipairs(tier.steps) do
        if power < step[1] then
            base = (power - step[4]) / step[2] + step[3]
            break
        end
    end

    return math.max(base, tier.min)
end

-- the caster's cure power, as scripts/globals/magic.lua getCurePower and getCurePowerOld
function S.curePower(caster)
    local mnd, vit = caster:getStat(xi.mod.MND), caster:getStat(xi.mod.VIT)
    local skill = caster:getSkillLevel(xi.skill.HEALING_MAGIC)
    return math.floor(mnd / 2) + math.floor(vit / 4) + skill, 3 * mnd + vit + 3 * math.floor(skill / 5)
end

-- (2026-12-26) Curaga I to V: the rows of scripts/actions/spells/white/curaga*.lua, read like classicCures. They have only the
-- classic formula, whatever main.USE_OLD_CURE_FORMULA says. test_squad_smart_fit.lua compares them with those scripts.
S.CURAGA_TIERS =
{
    { spell = 'CURAGA',     min = 60,  rows = { { 170, 35.6666, 87.62 },  { 110, 2, 47.5 }, { 0, 1, 20 } } },
    { spell = 'CURAGA_II',  min = 130, rows = { { 300, 15.6666, 180.43 }, { 180, 2, 115 },  { 0, 1, 70 } } },
    { spell = 'CURAGA_III', min = 270, rows = { { 460, 6.5, 354.6666 },   { 220, 2, 275 },  { 0, 0.6666, 165 } } },
    { spell = 'CURAGA_IV',  min = 450, rows = { { 560, 2.8333, 591.2 },   { 320, 1, 410 },  { 0, 0.6666, 330 } } },
    { spell = 'CURAGA_V',   min = 600, rows = { { 780, 2.667, 814 },      { 0, 1, 570 } } },
}

-- what multiplies the base: cure potency (capped as getCureFinal caps it), Divine Seal, the server's CURE_POWER and the
-- target's "cure potency received". Day and weather are left out (a few percent either way).
function S.cureFactor(caster, target)
    local pot  = math.min(caster:getMod(xi.mod.CURE_POTENCY) or 0, 50) / 100
    local pot2 = xi.mod.CURE_POTENCY_II and math.min(caster:getMod(xi.mod.CURE_POTENCY_II) or 0, 30) / 100 or 0
    local seal = (xi.effect.DIVINE_SEAL and caster:hasStatusEffect(xi.effect.DIVINE_SEAL)) and 2 or 1
    local rcvd = xi.mod.CURE_POTENCY_RCVD and (target:getMod(xi.mod.CURE_POTENCY_RCVD) or 0) / 100 or 0
    local server = (xi.settings and xi.settings.main and tonumber(xi.settings.main.CURE_POWER)) or 1
    local potency = 1 + pot + pot2
    return potency * seal * (1 + rcvd) * server, potency, seal, rcvd, server
end

-- one tier of the classic formula, in the spell's own order: getCureFinal floors the base, potency and Divine Seal in turn, then
-- the spell adds the received bonus (final + final * rcvd) and multiplies by the server setting. Folding these into one factor
-- rounds differently (180 * 2.3 is 206.999..., the spell heals 207).
local function classicHeals(tier, power, potency, seal, rcvd, server)
    local final = math.floor(classicBase(tier, power))
    final = math.floor(final * potency)
    final = math.floor(final * seal)
    final = final + final * rcvd
    return final * server
end

-- { { id = spell id, heals = estimate }, ... } for every tier, lowest first
function S.cureEstimates(caster, target)
    local out = {}
    local classic = xi.settings and xi.settings.main and xi.settings.main.USE_OLD_CURE_FORMULA
    local power, classicPower = S.curePower(caster)
    local factor, potency, seal, rcvd, server = S.cureFactor(caster, target)
    for _, tier in ipairs(S.CURE_TIERS) do
        local id = xi.magic.spell[tier.spell]
        if id ~= nil then
            local heals
            if classic and classicCures[tier.spell] then
                heals = classicHeals(tier, classicPower, potency, seal, rcvd, server)
            else
                heals = S.baseCure(tier, power) * factor
            end

            out[#out + 1] = { id = id, heals = math.floor(heals) }
        end
    end

    return out
end

-- the candidates, best first: the tiers that fit the missing HP, highest first. Nothing when even the lowest tier
-- would heal more than is missing (plus the slack): the rule then does not act.
local function fitting(estimates, missing)
    local list = {}
    if missing > 0 then
        for i = #estimates, 1, -1 do
            if estimates[i].heals <= missing * S.FIT_SLACK then
                list[#list + 1] = estimates[i].id
            end
        end
    end

    return list
end

function S.cureFit(caster, target)
    local missing = target:getMaxHP() - target:getHP()
    return missing > 0 and fitting(S.cureEstimates(caster, target), missing) or {}
end

-- ---------------------------------------------------------------- Curaga to fit (2026-12-26, Discord blitz)
-- { 'curagafit', n }: the highest Curaga that n members around the target need in full, so the wound that counts is the n-th
-- largest one: a single badly hurt member does not bring a big Curaga for the others. The target is the middle of the spell.
S.CURAGA_LEAST, S.CURAGA_MOST = 2, 6

function S.validHurt(n)
    return type(n) == 'number' and n == math.floor(n) and n >= S.CURAGA_LEAST and n <= S.CURAGA_MOST
end

function S.curagaEstimates(caster, target)
    local out = {}
    local _, power = S.curePower(caster)
    local _, potency, seal, rcvd, server = S.cureFactor(caster, target)
    for _, tier in ipairs(S.CURAGA_TIERS) do
        local id = xi.magic.spell[tier.spell]
        if id ~= nil then
            out[#out + 1] = { id = id, heals = math.floor(classicHeals(tier, power, potency, seal, rcvd, server)) }
        end
    end

    return out
end

-- a cure does nothing for somebody under a zombie curse (CURSE_II)
local function healable(member)
    return member:getHP() > 0 and not member:hasStatusEffect(xi.effect.CURSE_II)
end

-- the members the spell reaches around the target, the largest wound first: { member =, missing = }
function S.woundsAround(caster, target)
    local spell = GetSpell(xi.magic.spell.CURAGA)
    local radius = spell ~= nil and spell:getRadius() or 10
    local wounds = {}
    for _, member in pairs(caster:getPartyWithTrusts() or {}) do
        if
            member:getZoneID() == target:getZoneID() and
            healable(member) and
            (member:getID() == target:getID() or target:checkDistance(member) <= radius)
        then
            wounds[#wounds + 1] = { member = member, missing = member:getMaxHP() - member:getHP() }
        end
    end

    table.sort(wounds, function(a, b)
        return a.missing > b.missing
    end)
    return wounds
end

function S.curagaFit(caster, target, hurt)
    if not S.validHurt(hurt) or target:isMob() then
        return {}
    end

    local last = S.woundsAround(caster, target)[hurt]
    if last == nil or last.missing <= 0 then
        return {}
    end

    return fitting(S.curagaEstimates(caster, last.member), last.missing)
end

-- ---------------------------------------------------------------- Regen to fit (2026-12-26, Discord blitz)
-- { 'regenfit' }: the highest Regen that does not give (much) more in its whole time than the target is missing. The power and the
-- time come from the spell's own functions (scripts/globals/spells/enhancing_spell.lua): gear, merits, Light Arts and Composure
-- count by themselves. Somebody who has Regen is left alone.
S.REGEN_TIERS = { 'REGEN', 'REGEN_II', 'REGEN_III', 'REGEN_IV', 'REGEN_V' }
S.REGEN_TICK  = 3 -- seconds

function S.regenEstimates(caster, target)
    local out, E = {}, xi.spells.enhancing
    for tier, name in ipairs(S.REGEN_TIERS) do
        local id = xi.magic.spell[name]
        local spell = id ~= nil and GetSpell(id) or nil
        if spell ~= nil then
            local group, effect = spell:getSpellGroup(), xi.effect.REGEN
            local base  = E.calculateEnhancingBasePower(caster, target, spell, id, effect)
            local power = E.calculateEnhancingFinalPower(caster, target, spell, base, group, tier, effect)
            local time  = E.calculateEnhancingDuration(caster, target, spell, id, group, effect)
            out[#out + 1] = { id = id, heals = math.floor(power * math.floor(time / S.REGEN_TICK)) }
        end
    end

    return out
end

-- ---------------------------------------------------------------- Remove ailment
-- In this order. bit = the tick in the rule's mask; effects = any of these on the target; spell = what removes it.
-- "Sleep" is woken with Cure (the lowest tier: it is the wake-up that counts).
S.AILMENTS =
{
    { bit = 1,   name = 'PETRIFICATION', effects = { 'PETRIFICATION' },               spell = 'STONA' },
    { bit = 2,   name = 'SLEEP',         effects = { 'SLEEP_I', 'SLEEP_II', 'LULLABY' }, spell = 'CURE' },
    { bit = 4,   name = 'SILENCE',       effects = { 'SILENCE' },                     spell = 'SILENA' },
    { bit = 8,   name = 'PARALYSIS',     effects = { 'PARALYSIS' },                   spell = 'PARALYNA' },
    { bit = 16,  name = 'CURSE',         effects = { 'DOOM', 'CURSE_I', 'CURSE_II', 'BANE' }, spell = 'CURSNA' },
    { bit = 32,  name = 'BLINDNESS',     effects = { 'BLINDNESS' },                   spell = 'BLINDNA' },
    { bit = 64,  name = 'POISON',        effects = { 'POISON' },                      spell = 'POISONA' },
    { bit = 128, name = 'DISEASE',       effects = { 'DISEASE', 'PLAGUE' },           spell = 'VIRUNA' },
    { bit = 256, name = 'OTHER',         erasable = true,                             spell = 'ERASE' },
}
S.MASK_ALL       = 511
S.MASK_DANGEROUS = 31 -- Petrification, Sleep, Silence, Paralysis, Doom / Curse

local function hasBit(mask, bit)
    return math.floor(mask / bit) % 2 == 1
end

function S.validMask(mask)
    return type(mask) == 'number' and mask == math.floor(mask) and mask >= 1 and mask <= S.MASK_ALL
end

local function hasAny(target, names)
    for _, name in ipairs(names) do
        local id = xi.effect[name]
        if id ~= nil and target:hasStatusEffect(id) then
            return true
        end
    end

    return false
end

-- something Erase can remove now: the Erasable flag and a duration, as the map server's own check (HasErasableEffect). The flag alone
-- (before 2026-12-26) also counted a permanent effect, which Erase never removes: it was cast again and again
local function anyErasable(target)
    local flag = xi.effectFlag ~= nil and xi.effectFlag.ERASABLE or nil
    if flag == nil or not target:hasStatusEffectByFlag(flag) then
        return false
    end

    local effects = type(target.getStatusEffects) == 'function' and target:getStatusEffects() or nil
    if type(effects) ~= 'table' then
        return true -- (no way to ask the effects themselves)
    end

    for _, effect in pairs(effects) do
        if effect:hasEffectFlag(flag) and (tonumber(effect:getDuration()) or 1) > 0 then
            return true
        end
    end

    return false
end

-- the candidates, in the fixed order: one spell per ticked ailment the target has
function S.cleanse(caster, target, mask)
    local list = {}
    if not S.validMask(mask) then
        return list
    end

    -- (2026-12-26, Discord blitz) Doom kills: before every other ailment, with the tick it shares with Curse. A member with
    -- Doom also goes before the others: gambits_container.cpp DoomedFirst
    if hasBit(mask, 16) and hasAny(target, { 'DOOM' }) then
        list[1] = xi.magic.spell.CURSNA
    end

    for _, a in ipairs(S.AILMENTS) do
        if hasBit(mask, a.bit) then
            local has
            if a.erasable then
                has = anyErasable(target)
            else
                has = hasAny(target, a.effects)
            end

            local id = has and xi.magic.spell[a.spell] or nil
            if id ~= nil and id ~= list[1] then -- (not Cursna twice)
                list[#list + 1] = id
            end
        end
    end

    return list
end

-- ---------------------------------------------------------------- Erase (2026-12-10, the owner: Erase on its own, with
-- its own ticks)
-- { 'erase', mask }: Erase when the target has one of the ticked effects AND Erase can remove that effect now (the
-- Erasable flag and a duration, as the server's own check). The ticks only decide WHEN: Erase itself removes one erasable
-- effect at random, so with a ticked Slow and an unticked Dia on the target it may take the Dia and is cast again.
S.ERASABLES =
{
    { bit = 1,     name = 'SLOW',      effects = { 'SLOW' } },
    { bit = 2,     name = 'BIND',      effects = { 'BIND' } },
    { bit = 4,     name = 'WEIGHT',    effects = { 'WEIGHT' } },
    { bit = 8,     name = 'ELEGY',     effects = { 'ELEGY' } },
    { bit = 16,    name = 'ADDLE',     effects = { 'ADDLE', 'NOCTURNE' } },
    { bit = 32,    name = 'MAXDOWN',   effects = { 'MAX_HP_DOWN', 'MAX_MP_DOWN', 'MAX_TP_DOWN' } },
    { bit = 64,    name = 'BIO',       effects = { 'BIO' } },
    { bit = 128,   name = 'DIA',       effects = { 'DIA' } },
    { bit = 256,   name = 'REQUIEM',   effects = { 'REQUIEM' } },
    { bit = 512,   name = 'ELEMENTAL', effects = { 'BURN', 'FROST', 'CHOKE', 'RASP', 'SHOCK', 'DROWN', 'HELIX' } },
    { bit = 1024,  name = 'ATKDEF',    effects = { 'ATTACK_DOWN', 'DEFENSE_DOWN' } },
    { bit = 2048,  name = 'ACCEVA',    effects = { 'ACCURACY_DOWN', 'EVASION_DOWN' } },
    { bit = 4096,  name = 'MAGIC',     effects = { 'MAGIC_ATK_DOWN', 'MAGIC_DEF_DOWN', 'MAGIC_ACC_DOWN', 'MAGIC_EVASION_DOWN' } },
    { bit = 8192,  name = 'STATS',     effects = { 'STR_DOWN', 'DEX_DOWN', 'VIT_DOWN', 'AGI_DOWN', 'INT_DOWN', 'MND_DOWN', 'CHR_DOWN' } },
    { bit = 16384, name = 'OTHER',     any = true }, -- anything else Erase can remove now
}
S.ERASE_ALL       = 32767
S.ERASE_DANGEROUS = 63 -- Slow, Bind, Weight, Elegy, Addle / Nocturne, Max HP / MP / TP down

function S.validEraseMask(mask)
    return type(mask) == 'number' and mask == math.floor(mask) and mask >= 1 and mask <= S.ERASE_ALL
end

-- the target has this effect and Erase can remove it now
local function erasableNow(target, name)
    local id = xi.effect[name]
    if id == nil or not target:hasStatusEffect(id) then
        return false
    end

    local flag = xi.effectFlag ~= nil and xi.effectFlag.ERASABLE or nil
    local effect = type(target.getStatusEffect) == 'function' and target:getStatusEffect(id) or nil
    if flag == nil or effect == nil or type(effect.hasEffectFlag) ~= 'function' then
        return flag ~= nil and target:hasStatusEffectByFlag(flag) -- (no way to ask the effect itself: any erasable one)
    end

    local duration = type(effect.getDuration) == 'function' and tonumber(effect:getDuration()) or 1
    return effect:hasEffectFlag(flag) and (duration or 1) > 0
end

-- the candidates: Erase, or nothing
function S.erase(caster, target, mask)
    local list = {}
    local id = xi.magic.spell.ERASE
    if id == nil or not S.validEraseMask(mask) or not anyErasable(target) then
        return list
    end

    for _, group in ipairs(S.ERASABLES) do
        if hasBit(mask, group.bit) then
            local has = group.any == true -- (the target has an erasable effect: checked above)
            for _, name in ipairs(group.effects or {}) do
                has = has or erasableNow(target, name)
            end

            if has then
                list[1] = id
                break
            end
        end
    end

    return list
end

-- ---------------------------------------------------------------- Keep buffs up (2026-12-26, the owner)
-- { 'keepbuffs', mask }: the first ticked buff the target is missing, in this order, at the highest tier the caster knows.
-- bit = the tick; effects = any of these on the target means it has the buff; spells = highest tier first; own = works on the
-- caster alone (Protectra, Shellra and Auspice reach the party around it), so only a rule for Self casts it; mp = not for a
-- member without MP; white = a Scholar needs Addendum: White. The area spells stand before Protect and Shell: with both
-- ticked one cast covers the party. The bits are saved in Rule Sets and share codes: never change them.
S.BUFFS =
{
    { bit = 1,     name = 'HASTE',      effects = { 'HASTE' },      spells = { 'HASTE_II', 'HASTE' } },
    { bit = 2,     name = 'REFRESH',    effects = { 'REFRESH', 'SUBLIMATION_ACTIVATED', 'SUBLIMATION_COMPLETE' }, spells = { 'REFRESH_III', 'REFRESH_II', 'REFRESH' }, mp = true },
    { bit = 32,    name = 'PROTECTRA',  effects = { 'PROTECT' },    spells = { 'PROTECTRA_V', 'PROTECTRA_IV', 'PROTECTRA_III', 'PROTECTRA_II', 'PROTECTRA' }, own = true },
    { bit = 64,    name = 'SHELLRA',    effects = { 'SHELL' },      spells = { 'SHELLRA_V', 'SHELLRA_IV', 'SHELLRA_III', 'SHELLRA_II', 'SHELLRA' }, own = true },
    { bit = 4,     name = 'PROTECT',    effects = { 'PROTECT' },    spells = { 'PROTECT_V', 'PROTECT_IV', 'PROTECT_III', 'PROTECT_II', 'PROTECT' } },
    { bit = 8,     name = 'SHELL',      effects = { 'SHELL' },      spells = { 'SHELL_V', 'SHELL_IV', 'SHELL_III', 'SHELL_II', 'SHELL' } },
    { bit = 16,    name = 'REGEN',      effects = { 'REGEN' },      spells = { 'REGEN_V', 'REGEN_IV', 'REGEN_III', 'REGEN_II', 'REGEN' } },
    { bit = 128,   name = 'AUSPICE',    effects = { 'AUSPICE' },    spells = { 'AUSPICE' }, own = true },
    { bit = 256,   name = 'PHALANX',    effects = { 'PHALANX' },    spells = { 'PHALANX' }, own = true },
    { bit = 512,   name = 'STONESKIN',  effects = { 'STONESKIN' },  spells = { 'STONESKIN' }, own = true },
    { bit = 1024,  name = 'BLINK',      effects = { 'BLINK', 'COPY_IMAGE' }, spells = { 'BLINK' }, own = true },
    { bit = 2048,  name = 'AQUAVEIL',   effects = { 'AQUAVEIL' },   spells = { 'AQUAVEIL' }, own = true },
    { bit = 4096,  name = 'ICE_SPIKES', effects = { 'BLAZE_SPIKES', 'ICE_SPIKES', 'SHOCK_SPIKES', 'DREAD_SPIKES' }, spells = { 'ICE_SPIKES' }, own = true },
    { bit = 8192,  name = 'KLIMAFORM',  effects = { 'KLIMAFORM' },  spells = { 'KLIMAFORM' }, own = true },
    -- (one storm at a time: another storm on the target counts, or two storm rules would take turns for ever)
    { bit = 16384, name = 'FIRESTORM',  effects = { 'FIRESTORM', 'SANDSTORM', 'RAINSTORM', 'WINDSTORM', 'HAILSTORM', 'THUNDERSTORM', 'AURORASTORM', 'VOIDSTORM' }, spells = { 'FIRESTORM' }, own = true },
    { bit = 32768, name = 'RERAISE',    effects = { 'RERAISE' },    spells = { 'RERAISE_IV', 'RERAISE_III', 'RERAISE_II', 'RERAISE' }, own = true, white = true },
}
S.BUFFS_ALL  = 65535
S.BUFFS_WIDE = 13  -- Haste, Protect, Shell: the ones the game lets reach another party of the alliance
S.EARLY_MS   = 2000 -- "Refresh early": the cast time and this much before the effect ends (gambits_container.cpp RefreshEarlyWindow)
S.BUFF_WAIT  = 30   -- seconds a buff that did not take on somebody (something stronger is in its way) is left alone there

function S.validBuffMask(mask)
    return type(mask) == 'number' and mask == math.floor(mask) and mask >= 1 and mask <= S.BUFFS_ALL
end

-- a ticked buff that works on others (a rule for anyone but Self needs one)
function S.buffsForOthers(mask)
    for _, b in ipairs(S.BUFFS) do
        if not b.own and hasBit(mask, b.bit) then
            return true
        end
    end

    return false
end

-- ---------------------------------------------------------------- Weaken enemy (2026-12-26, the owner)
-- { 'weaken', value }: the first ticked spell that is not on the enemy, in this order, at the highest tier the caster knows.
-- value = the ticks (S.WEAKEN bits) + 128 x what to do about resists (S.RESIST). tiers = the effect tier each spell's script
-- gives (scripts/globals/spells/enfeebling_spell.lua, dia*.lua, bio*.lua): one of a higher tier on the enemy stops it.
-- hurts = deals damage and so wakes a sleeping monster. Dia and Bio replace each other: only one of them can be ticked.
S.WEAKEN =
{
    { bit = 1,  name = 'DIA',      effect = 'DIA',       spells = { 'DIA_III', 'DIA_II', 'DIA' },   tiers = { 5, 3, 1 }, hurts = true },
    { bit = 2,  name = 'BIO',      effect = 'BIO',       spells = { 'BIO_III', 'BIO_II', 'BIO' },   tiers = { 6, 4, 2 }, hurts = true },
    { bit = 4,  name = 'SLOW',     effect = 'SLOW',      spells = { 'SLOW_II', 'SLOW' },            tiers = { 7, 3 } },
    { bit = 8,  name = 'PARALYZE', effect = 'PARALYSIS', spells = { 'PARALYZE_II', 'PARALYZE' },    tiers = { 3, 1 } },
    { bit = 16, name = 'BLIND',    effect = 'BLINDNESS', spells = { 'BLIND_II', 'BLIND' },          tiers = { 3, 1 } },
    { bit = 32, name = 'GRAVITY',  effect = 'WEIGHT',    spells = { 'GRAVITY_II', 'GRAVITY' },      tiers = { 2, 1 } },
    { bit = 64, name = 'POISON',   effect = 'POISON',    spells = { 'POISON_III', 'POISON_II', 'POISON' }, tiers = { 3, 2, 1 }, hurts = true },
}
S.WEAKEN_ALL   = 127
S.RESIST       = { PAUSE = 0, KEEP = 1, LEAVE = 2 }
S.RESIST_MOST  = 2   -- resists in a row before a spell is paused or left
S.RESIST_PAUSE = 60  -- seconds
S.FIGHT_GAP    = 15  -- seconds a monster has fought nobody before what it resisted is forgotten
S.NEVER_RANK   = 11  -- the resistance rank at which an effect never lands (scripts/combat/basic/magic_hit_rate.lua)

function S.weakenValue(mask, mode)
    return mask + 128 * (mode or 0)
end

function S.validWeaken(value)
    if type(value) ~= 'number' or value ~= math.floor(value) or value < 1 or value > 383 then
        return false
    end

    local mask = value % 128
    return mask >= 1 and not (hasBit(mask, 1) and hasBit(mask, 2))
end

-- What did not take, by who cast it: S.resists[monster][caster][bit] = { count, at } and S.untaken[caster][member][bit] = time.
-- Written when the cast lands (S.watch). Forgotten when the monster dies, comes back or has fought nobody for a while.
S.resists = S.resists or {}
S.untaken = S.untaken or {}

local function now()
    return os.time()
end

local byId = nil -- spell id -> its entry in S.BUFFS or S.WEAKEN
local function entryOf(spellId)
    if byId == nil then
        byId = {}
        for _, list in ipairs({ S.BUFFS, S.WEAKEN }) do
            for _, entry in ipairs(list) do
                for _, name in ipairs(entry.spells) do
                    if xi.magic.spell[name] ~= nil then
                        byId[xi.magic.spell[name]] = entry
                    end
                end
            end
        end
    end

    return byId[spellId]
end

-- the resists on this monster in this fight, or nil
local function fightOf(target)
    local fight = S.resists[target:getID()]
    if fight ~= nil and fight.ended ~= nil then
        if now() - fight.ended >= S.FIGHT_GAP then
            S.resists[target:getID()] = nil
            return nil
        elseif target:isEngaged() then
            fight.ended = nil
        end
    end

    return fight
end

local function newFight(target)
    local id = target:getID()
    local fight = { by = {} }
    S.resists[id] = fight
    local function forget()
        S.resists[id] = nil
    end

    target:addListener('DEATH', 'SMART_WEAKEN_DEATH', forget)
    target:addListener('SPAWN', 'SMART_WEAKEN_SPAWN', forget)
    target:addListener('DESPAWN', 'SMART_WEAKEN_DESPAWN', forget)
    -- (a monster also disengages for a moment when the one it fights falls: only a real pause ends the fight, fightOf)
    target:addListener('DISENGAGE', 'SMART_WEAKEN_DISENGAGE', function()
        if S.resists[id] ~= nil then
            S.resists[id].ended = now()
        end
    end)

    return fight
end

-- a finished cast: did the effect take? (by the effect itself, not by the message: Dia and Bio always say their damage)
function S.landed(caster, target, spellId)
    local entry = entryOf(spellId)
    if entry == nil or target == nil then
        return
    end

    local who = caster:getID()
    if entry.effect ~= nil then
        if not target:isMob() then
            return
        end

        local fight = fightOf(target)
        if target:hasStatusEffect(xi.effect[entry.effect]) then
            if fight ~= nil and fight.by[who] ~= nil then
                fight.by[who][entry.bit] = nil
            end
        elseif target:getHP() > 0 then
            fight = fight or newFight(target)
            fight.by[who] = fight.by[who] or {}
            local count = fight.by[who][entry.bit] and fight.by[who][entry.bit].count or 0
            fight.by[who][entry.bit] = { count = count + 1, at = now() }
        end
    else
        S.untaken[who] = S.untaken[who] or {}
        local member = S.untaken[who][target:getID()] or {}
        S.untaken[who][target:getID()] = member
        member[entry.bit] = not hasAny(target, entry.effects) and now() or nil
    end
end

-- the caster tells how its casts end, from the first time one of the two actions looks for a spell
local function watch(caster)
    if caster:getLocalVar('SMART_WATCH') ~= 0 then
        return
    end

    caster:setLocalVar('SMART_WATCH', 1)
    caster:addListener('MAGIC_USE', 'SMART_LANDED', function(who, target, spell)
        local ok, problem = pcall(function()
            S.landed(who, target, spell:getID())
        end)
        if not ok then
            print('[squad] smart pick: ' .. tostring(problem))
        end
    end)
end

-- may this spell be tried on the enemy now, after what it resisted?
function S.mayWeaken(caster, target, entry, mode)
    local fight = mode ~= S.RESIST.KEEP and fightOf(target) or nil
    local tried = fight ~= nil and fight.by[caster:getID()] ~= nil and fight.by[caster:getID()][entry.bit] or nil
    if tried == nil or tried.count < S.RESIST_MOST then
        return true
    end

    -- (paused: one try after it, and the next resist pauses it again, for the count stays until the spell lands)
    return mode == S.RESIST.PAUSE and now() - tried.at >= S.RESIST_PAUSE
end

-- the effect can never take on this monster (its immunity, or a resistance rank at which every cast fails), or something of
-- the same or a higher tier on it stops it (a mob's Haste a Slow, a stronger Bio a Dia)
function S.neverLands(target, entry, spellId, tier)
    local data, effect = xi.data and xi.data.statusEffect or nil, xi.effect[entry.effect]
    if data == nil then
        return false
    end

    local spell = GetSpell(spellId)
    local element = spell ~= nil and spell:getElement() or 0
    if data.isTargetImmune(target, effect, element) or data.isEffectNullified(target, effect, tier) then
        return true
    end

    if entry.name == 'DIA' or entry.name == 'BIO' or (xi.settings and xi.settings.main and xi.settings.main.ENABLE_IMMUNOBREAK) then
        return false -- (their effect never asks the resistance; an immunobreak can lower it)
    end

    local rankMod = data.getAssociatedResistanceRankModifier(effect, element) or 0
    return rankMod ~= 0 and target:getMod(rankMod) >= S.NEVER_RANK
end

-- ---------------------------------------------------------------- what the caster has
-- (2026-12-14, Discord Syfin: a Red Mage stopped curing at very low HP) the candidates were every tier that fits, so Cure VI
-- or Cure V came first for one that has neither: the cast was refused and the next tier never tried. Learned (a character;
-- a Trust has no list of its own), and high enough in the main or the support job. A Scholar's status removals and Erase
-- need Addendum: White (of the buffs and enfeebles above only Reraise).
local function castable(caster, id)
    if caster:getObjType() == xi.objType.PC and not caster:hasSpell(id) then
        return false
    end

    local spell = GetSpell(id)
    if spell == nil then
        return false
    end

    local function by(job, level)
        local need = (job ~= nil and job ~= 0) and spell:getLevel(job) or 0
        if need == 0 or need >= 255 or level < need then
            return false
        end

        local entry = entryOf(id)
        return job ~= xi.job.SCH or id <= xi.magic.spell.CURE_VI or (entry ~= nil and not entry.white) or
            caster:hasStatusEffect(xi.effect.ADDENDUM_WHITE) or caster:hasStatusEffect(xi.effect.ENLIGHTENMENT)
    end

    return by(caster:getMainJob(), caster:getMainLvl()) or by(caster:getSubJob(), caster:getSubLvl())
end

-- (when it cannot be told the spell stays: the map server refuses it, as before)
function S.castable(caster, id)
    local ok, can = pcall(castable, caster, id)
    return not ok or can
end

-- the highest tier the caster has: its id and its place in the list. Only that one: while it is on recast the next ticked
-- spell is cast, not a lower tier (five Protects in a row went down a tier with every member)
local function highest(caster, names)
    for i, name in ipairs(names) do
        local id = xi.magic.spell[name]
        if id ~= nil and S.castable(caster, id) then
            return id, i
        end
    end

    return nil
end

-- the target has the buff, and (early) not only for the moment a new cast takes
local function hasBuff(target, names, spellId, early)
    local has = false
    for _, name in ipairs(names) do
        local id = xi.effect[name]
        if id ~= nil and target:hasStatusEffect(id) then
            has = true
            local effect = early and target:getStatusEffect(id) or nil
            if effect == nil or effect:getDuration() == 0 then
                return true -- (without a duration it does not run out)
            end

            local spell = GetSpell(spellId)
            if effect:getTimeRemaining() > (spell ~= nil and spell:getCastTime() or 0) + S.EARLY_MS then
                return true
            end
        end
    end

    return has and not early
end

-- the candidates of Keep buffs up, in the fixed order: one spell per ticked buff the target is missing
function S.keepBuffs(caster, target, mask, early)
    local list = {}
    if not S.validBuffMask(mask) or target:isMob() then
        return list
    end

    watch(caster)
    local onSelf = caster:getID() == target:getID()
    local untaken = (S.untaken[caster:getID()] or {})[target:getID()] or {}
    for _, b in ipairs(S.BUFFS) do
        if hasBit(mask, b.bit) and (onSelf or not b.own) and (not b.mp or target:getMaxMP() > 0) then
            local waits = untaken[b.bit] ~= nil and now() - untaken[b.bit] < S.BUFF_WAIT
            local id = not waits and highest(caster, b.spells) or nil
            if id ~= nil and not hasBuff(target, b.effects, id, early) then
                list[#list + 1] = id
            end
        end
    end

    return list
end

-- the candidates of Regen to fit: the tiers that fit, highest first. One that did not take on somebody waits, as in Keep buffs up
function S.regenFit(caster, target)
    if target:isMob() or not healable(target) or target:hasStatusEffect(xi.effect.REGEN) then
        return {}
    end

    local missing = target:getMaxHP() - target:getHP()
    if missing <= 0 then
        return {}
    end

    watch(caster)
    local at = ((S.untaken[caster:getID()] or {})[target:getID()] or {})[entryOf(xi.magic.spell.REGEN).bit]
    if at ~= nil and now() - at < S.BUFF_WAIT then
        return {}
    end

    return fitting(S.regenEstimates(caster, target), missing)
end

-- the candidates of Weaken enemy, in the fixed order: one spell per ticked effect that is not on the enemy
function S.weaken(caster, target, value)
    local list = {}
    if not S.validWeaken(value) or not target:isMob() then
        return list
    end

    watch(caster)
    local mask, mode = value % 128, math.floor(value / 128)
    local asleep = hasAny(target, { 'SLEEP_I', 'SLEEP_II', 'LULLABY' })
    for _, w in ipairs(S.WEAKEN) do
        if
            hasBit(mask, w.bit) and
            not target:hasStatusEffect(xi.effect[w.effect]) and
            not (asleep and w.hurts) and
            S.mayWeaken(caster, target, w, mode)
        then
            local id, place = highest(caster, w.spells)
            if id ~= nil and not S.neverLands(target, w, id, w.tiers[place]) then
                list[#list + 1] = id
            end
        end
    end

    return list
end

-- ---------------------------------------------------------------- the map server's question
-- n = 1 works the list out; n > 1 reads the list made for the same caster, target and arg (the map server asks
-- 1, 2, 3 ... in one go until one can be cast)
S.last = S.last or {}

function S.spell(caster, target, arg, n)
    local ok, id = pcall(function()
        if caster == nil or target == nil then
            return 0
        end

        n = tonumber(n) or 1
        local key = caster:getID()
        local kept = S.last[key]
        if n == 1 or kept == nil or kept.target ~= target:getID() or kept.arg ~= arg then
            local kind, value = S.split(arg)
            local list = {}
            if kind == S.KIND.CUREFIT then
                list = S.cureFit(caster, target)
            elseif kind == S.KIND.CLEANSE then
                list = S.cleanse(caster, target, value)
            elseif kind == S.KIND.ERASE then
                list = S.erase(caster, target, value)
            elseif kind == S.KIND.BUFFS or kind == S.KIND.BUFFS_EARLY then
                list = S.keepBuffs(caster, target, value, kind == S.KIND.BUFFS_EARLY)
            elseif kind == S.KIND.WEAKEN then
                list = S.weaken(caster, target, value)
            elseif kind == S.KIND.REGENFIT then
                list = S.regenFit(caster, target)
            elseif kind == S.KIND.CURAGAFIT then
                list = S.curagaFit(caster, target, value)
            end

            local has = {}
            for _, spellId in ipairs(list) do
                if S.castable(caster, spellId) then
                    has[#has + 1] = spellId
                end
            end

            kept = { target = target:getID(), arg = arg, list = has }
            S.last[key] = kept
        end

        return kept.list[n] or 0
    end)

    if not ok then
        print('[squad] smart pick failed: ' .. tostring(id))
        return 0
    end

    return id or 0
end

return S
