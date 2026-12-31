-----------------------------------
-- Added effects of weapons that had none (XI: Forever Offline, 2026-12-12, the owner)
-- 44 weapons below level 75 promise an "Additional effect" in the game's own text, but the server did nothing: no effect
-- data, a chance of 0, or marked as scripted with no script. Here are the 43 without a script; Raifu has one
-- (scripts/items/raifu.lua) and only missed its mark. modules/custom/sql/weapon_added_effects.sql marks all 44
-- (ITEM_ADDEFFECT_SCRIPTED); without that SQL nothing here is ever called.
--
-- THE NUMBERS ARE NOT CAPTURED. `seen`: what players wrote about this weapon on FFXIclopedia or BG-wiki (read 2026-12-12;
-- mostly small samples and impressions, one of them 100 counted throws). The rest, and every weapon with only `as`, is
-- taken from a working weapon of the same kind and level, named in `as`.
-- The rest is the map server's, as for every weapon: not below the weapon's level, not while an Enspell is on (melee),
-- never from a weapon skill. Players, bots and squad mates alike.
--
-- A row: the weapon's name in item_basic = { id, kind, ... , chance = %, only = who it works on }. The chance may change:
--   day, dayChance        the chance on that day of the week
--   night                 only from 18:00 to 06:00
--   perLevel, least       so much less for each level the enemy is above the wielder, never below `least`
--   after, afterChance    the chance for so many seconds after it has worked once
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('weapon_added_effects')

-- who an effect "vs. ..." works on
local function ecosystem(wanted)
    return function(target)
        return target:isMob() and target:getEcosystem() == wanted
    end
end

local function family(wanted)
    return function(target)
        return target:isMob() and target:getFamily() == wanted
    end
end

local function chanceNow(name, w, actor, target)
    if w.night and VanadielHour() >= 6 and VanadielHour() < 18 then
        return 0
    end

    if w.day ~= nil and VanadielDayOfTheWeek() == w.day then
        return w.dayChance
    end

    if w.after ~= nil and actor:getLocalVar('[AddedEffect]' .. name) > GetSystemTime() then
        return w.afterChance
    end

    if w.perLevel ~= nil then
        local above = math.max(0, target:getMainLvl() - actor:getMainLvl())
        return math.max(w.least, w.chance - w.perLevel * above)
    end

    return w.chance
end

local kinds = {}

-- elemental damage: element, min, max, lowest (the lowest resist state that still hits)
kinds.damage = function(actor, target, w, chance)
    return xi.combat.action.executeAddEffectDamage(actor, target, {
        chance         = chance,
        basePower      = math.randomInt(w.min, w.max),
        attackType     = xi.attackType.MAGICAL,
        magicalElement = w.element,
        canMAB         = false,
        canResist      = true,
        lowestResist   = w.lowest,
        ignoreEnSpell  = w.ranged,
    })
end

-- HP drain: min, max; not from the undead
kinds.hpDrain = function(actor, target, w, chance)
    return xi.combat.action.executeAddEffectDamage(actor, target, {
        chance          = chance,
        basePower       = math.randomInt(w.min, w.max),
        attackType      = xi.attackType.PHYSICAL,
        physicalElement = w.damageType,
        magicalElement  = xi.element.DARK,
        canResist       = true,
        lowestResist    = 0.5,
        limitUndead     = true,
        drainHP         = true,
    })
end

-- MP drain. Not executeAddEffectDamage's drainMP: that one takes the amount from the enemy's HP and leaves its MP.
-- Nothing happens when the enemy has no MP, or is undead.
kinds.mpDrain = function(actor, target, w, chance)
    if math.randomInt(1, 100) > chance or target:isUndead() or target:getMP() <= 0 then
        return 0, 0, 0
    end

    local resist = xi.combat.magicHitRate.calculateResistRate(actor, target, {
        magicalElement = xi.element.DARK,
        actorStat      = xi.mod.INT,
        targetStat     = xi.mod.INT,
        skillRank      = xi.skillRank.A_PLUS,
        bonusMacc      = 0,
    })
    if resist < 0.5 then
        return 0, 0, 0
    end

    local amount = math.min(math.floor(math.randomInt(w.min, w.max) * resist), target:getMP())
    if amount <= 0 then
        return 0, 0, 0
    end

    target:addMP(-amount)
    actor:addMP(amount)

    return xi.subEffect.MP_DRAIN, xi.msg.basic.ADD_EFFECT_MP_DRAIN, amount
end

-- restores the wielder's HP: not a drain, so it works on the undead too
kinds.heal = function(actor, target, w, chance)
    if math.randomInt(1, 100) > chance or actor:getHP() >= actor:getMaxHP() then
        return 0, 0, 0
    end

    local amount = math.min(w.power, actor:getMaxHP() - actor:getHP())
    actor:addHP(amount)

    return xi.subEffect.LIGHT_DAMAGE, xi.msg.basic.ADD_EFFECT_HP_HEAL, amount
end

-- a status on the enemy: effect, power, duration, tick
kinds.status = function(actor, target, w, chance)
    return xi.combat.action.executeAddEffectEnfeeblement(actor, target, {
        chance    = chance,
        isRanged  = w.ranged,
        effectId  = w.effect,
        power     = w.power,
        duration  = w.duration,
        tick      = w.tick,
        actorStat = xi.mod.INT,
        skillRank = xi.skillRank.A,
    })
end

-- a status on the wielder; not again while it is on. silent: no line in the chat log (Power Staff)
kinds.buff = function(actor, target, w, chance)
    if actor:hasStatusEffect(w.effect) then
        return 0, 0, 0
    end

    local animation, message, param = xi.combat.action.executeAddEffectEnhancement(actor, target, {
        aeTarget  = actor,
        chance    = chance,
        effectId  = w.effect,
        power     = w.max and math.randomInt(w.power, w.max) or w.power,
        duration  = w.duration,
        animation = w.animation,
        message   = xi.msg.basic.ADD_EFFECT_SELFBUFF,
    })
    if w.silent then
        return 0, 0, 0
    end

    return animation, message, param
end

local element, effect, damageType = xi.element, xi.effect, xi.damageType

local function poison(id, power, as, seen)
    return { id = id, kind = 'status', effect = effect.POISON, power = power, duration = 30, tick = 3, chance = 10, as = as, seen = seen }
end

local function paralysis(id, as)
    return { id = id, kind = 'status', effect = effect.PARALYSIS, power = 10, duration = 30, chance = 10, as = as }
end

local function weight(id, only)
    return { id = id, kind = 'status', effect = effect.WEIGHT, power = 25, duration = 30, chance = 10, only = only, as = 'monster skills (power), Shiva\'s Claws (chance)' }
end

local function mpDrain(id)
    return { id = id, kind = 'mpDrain', min = 6, max = 10, chance = 10, as = 'Pestle' }
end

local function hpDrain(id, min, max, chance, seen)
    return { id = id, kind = 'hpDrain', damageType = damageType.BLUNT, min = min, max = max, chance = chance, seen = seen }
end

local weapons =
{
    -- damage
    inferno_sword  = { id = 16594, kind = 'damage', element = element.FIRE,  min =  3, max =  5, chance =  5, lowest = 0.5, as = 'Hellfire Sword' },
    ['yagudo_freezer'] = { id = 17293, kind = 'damage', element = element.ICE, min = 9, max = 12, chance = 25, lowest = 0.5, ranged = true, only = family(xi.mobFamily.YAGUDO), seen = '25 of 100 throws, 253 damage in all' },
    ['galkan_dagger'] = { id = 19114, kind = 'damage', element = element.EARTH, min = 14, max = 16, chance = 40, lowest = 0.5, seen = '30-50 %, 14-16 damage' },
    earth_staff    = { id = 17551, kind = 'damage', element = element.EARTH, min = 12, max = 16, chance = 15, as = 'Ice Staff' },
    terras_staff   = { id = 17552, kind = 'damage', element = element.EARTH, min = 25, max = 34, chance = 25, as = 'Aquilo\'s Staff' },
    ['shiranui'] = { id = 17774, kind = 'damage', element = element.LIGHT, min = 9, max = 12, chance = 30, lowest = 0.5, night = true, seen = 'only at night, about 30 %, 9-12 damage' },

    -- HP and MP
    ['revenging_staff'] = hpDrain(17561, 10, 60, 25, '20-30 %, 10-60 HP'),
    ['revenging_staff_+1'] = hpDrain(17562, 10, 60, 25, '20-30 %, 10-60 HP (Revenging Staff)'),
    ['grim_staff'] = hpDrain(17576, 10, 50, 15, '10-15 %, up to 50 HP'),
    ['kerykeion'] = hpDrain(18859, 1, 30, 30, 'about 30 %, 1-30 HP'),
    ['liliths_rod'] = { id = 17072, kind = 'mpDrain', min = 5, max = 25, chance = 25, seen = '20-30 %, up to 25 MP' },
    ['fey_wand']           = mpDrain(17430),
    ['archalauss_pole']    = mpDrain(17574),
    ['leech_scimitar']     = mpDrain(17718),
    ['havoc_scythe']       = mpDrain(18047),
    ['naigama']            = mpDrain(18941),
    ['naigama_+1']         = mpDrain(18942),
    ['enforcer']           = mpDrain(18948),
    ['dominion_mace'] = { id = 17429, kind = 'heal', power = 16, chance = 10, day = xi.day.LIGHTSDAY, dayChance = 50, as = 'Mjollnir (MP), Custodes (its day)', seen = 'much more often on Lightsday' },

    -- a status on the enemy
    ['caduceus']       = { id = 17058, kind = 'status', effect = effect.BIND,   power = 1,    duration = 20, chance = 10, only = ecosystem(xi.ecosystem.ARCANA),   as = 'Kageboshi' },
    ['plantreaper']    = { id = 16783, kind = 'status', effect = effect.BIND,   power = 1,    duration = 20, chance = 10, only = ecosystem(xi.ecosystem.PLANTOID), as = 'Kageboshi' },
    ['webcutter'] = { id = 18040, kind = 'status', effect = effect.STUN, power = 1, duration = 5, chance = 5, only = ecosystem(xi.ecosystem.VERMIN), as = 'Stun Knife', seen = 'about 1 % with low INT (one player)' },
    ['harvester']      = weight(16785, ecosystem(xi.ecosystem.PLANTOID)),
    ['heavy_lance']    = weight(18096),
    ['magnet_knife'] = { id = 18026, kind = 'status', effect = effect.WEIGHT, power = 25, duration = 30, chance = 10, perLevel = 2, least = 2, as = 'monster skills (power)', seen = '10 % on weaker enemies, about 2 % on Very Tough and up' },
    ['emeth_pick'] = { id = 16674, kind = 'status', effect = effect.DEFENSE_DOWN, power = 12, duration = 60, chance = 10, only = family(xi.mobFamily.DOLL), as = 'Acid Knife', seen = '12.5 % defense' },
    ['arcana_breaker'] = { id = 17416, kind = 'status', effect = effect.DEFENSE_DOWN, power = 12, duration = 60, chance = 10, only = ecosystem(xi.ecosystem.ARCANA), as = 'Acid Baselard' },
    ['guespiere'] = { id = 17694, kind = 'status', effect = effect.DEFENSE_DOWN, power = 12, duration = 60, chance = 10, as = 'Acid Baselard', seen = 'slightly over 10 % defense' },
    ['dreizack']       = { id = 18088, kind = 'status', effect = effect.ATTACK_DOWN,  power = 10, duration = 60, chance = 10, as = 'Amanomurakumo' },
    ['kabrakans_axe'] = { id = 16684, kind = 'status', effect = effect.SLOW, power = 1000, duration = 30, chance = 4, day = xi.day.EARTHSDAY, dayChance = 50, after = 150, afterChance = 12, as = 'Slow (10 %)', seen = '3-5 %, 10-15 % for 2-3 minutes after it has worked, about 50 % on Earthsday' },
    ['somnus_signa'] = { id = 17575, kind = 'status', effect = effect.SLEEP_I, power = 1, duration = 25, chance = 5, as = 'Hypno Staff (time)', seen = 'very low chance' },
    ['custodes'] = { id = 18762, kind = 'status', effect = effect.PARALYSIS, power = 10, duration = 30, chance = 10, day = xi.day.ICEDAY, dayChance = 50, as = 'Shiva\'s Claws', seen = 'about 10 %, almost every other hit on Iceday' },
    ['dragvandil'] = { id = 17648, kind = 'status', effect = effect.PARALYSIS, power = 10, duration = 30, chance = 10, day = xi.day.ICEDAY, dayChance = 50, as = 'Shiva\'s Claws, Custodes (its day)', seen = 'much more often on Iceday' },
    ['corsairs_scimitar'] = paralysis(17737, 'Shiva\'s Claws'),
    ['gawains_axe']       = paralysis(18211, 'Shiva\'s Claws'),
    ['wasp_fleuret']      = poison(17634, 17, 'Hornet Fleuret'),
    ['kororito_+1']       = poison(17769, 10, 'Kororito'),
    ['venom_kukri_+1']    = poison(17604, 12, 'Venom Kukri'),
    ['leopard_axe'] = poison(17937, 4, 'Mandau (chance)', '4 HP a tick'),
    ['combat_casters_arrow'] = { id = 18740, kind = 'status', effect = effect.PARALYSIS, power = 10, duration = 30, chance = 95, ranged = true, as = 'Demon Arrow (chance)' },
    ['paralysis_arrow'] = { id = 18696, kind = 'status', effect = effect.PARALYSIS, power = 10, duration = 30, chance = 95, ranged = true, as = 'Kabura Arrow (chance)', seen = 'almost always' },

    -- on the wielder
    ['power_staff'] = { id = 17563, kind = 'buff', effect = effect.STR_BOOST, power = 4, max = 7, duration = 60, chance = 10, silent = true, animation = xi.subEffect.HASTE, as = 'chance and time: a guess', seen = 'STR +4 to +7, no line in the chat log' },
    ['cocytus_pole'] = { id = 17564, kind = 'buff', effect = effect.ICE_SPIKES, power = 10, duration = 60, chance = 10, animation = xi.subEffect.HASTE, as = 'Frost Armor (power); chance: a guess', seen = 'lasts a little over a minute' },
}

for name, w in pairs(weapons) do
    xi.module.ensureTable('xi.items.' .. name)
    m:addOverride('xi.items.' .. name .. '.onItemAdditionalEffect', function(actor, target, baseAttackDamage, item)
        if w.only ~= nil and not w.only(target) then
            return 0, 0, 0
        end

        local animation, message, param = kinds[w.kind](actor, target, w, chanceNow(name, w, actor, target))
        if w.after ~= nil and message ~= 0 then
            actor:setLocalVar('[AddedEffect]' .. name, GetSystemTime() + w.after)
        end

        return animation, message, param
    end)
end

m.weapons = weapons -- (read by the test)

return m